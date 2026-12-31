# Scraped by the cluster's Prometheus over the lab VLAN.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  site = import ./site.nix;
  lab = site.vlans.${site.cluster.vlan};
  exporters = [
    "node"
    "dnsmasq"
    "chrony"
    "wireguard"
    "frr"
    "smokeping"
  ];
  blockyPort = 4000;
  ports = map (e: toString config.services.prometheus.exporters.${e}.port) exporters ++ [
    (toString blockyPort)
    (toString config.services.comin.exporter.port)
  ];

  # Unanchored regexes: a trailing `$` would be expanded by systemd's ExecStart parsing.
  physical = "^(wan|trunk)";

  # The exporter reads peer names from `# friendly_name=` comments in a wg-quick
  # style file. Only public keys: networkd holds the real config.
  wgNames = pkgs.writeText "wg0-names.conf" (
    lib.concatStrings (
      lib.mapAttrsToList (name: peer: ''
        [Peer]
        # friendly_name=${name}
        PublicKey = ${peer.publicKey}
        AllowedIPs = ${lib.concatStringsSep ", " peer.allowedIPs}

      '') site.wireguard.peers
    )
  );

  # The modem separates a coax/DOCSIS problem from an ISP one.
  # protocol "udp" is an unprivileged ICMP ping socket (net.ipv4.ping_group_range,
  # open to all by NixOS), so the prober needs no CAP_NET_RAW.
  smokepingTargets = {
    targets = map (t: t // { protocol = "udp"; }) [
      {
        hosts = [ site.wan.modem ];
        network = "ip4";
        labels.target = "modem";
      }
      {
        hosts = [ "1.1.1.1" ];
        network = "ip4";
        labels.target = "cloudflare";
      }
      {
        hosts = [ "9.9.9.9" ];
        network = "ip4";
        labels.target = "quad9";
      }
      {
        hosts = [ "2606:4700:4700::1111" ];
        network = "ip6";
        labels.target = "cloudflare";
      }
      {
        hosts = [ "2620:fe::fe" ];
        network = "ip6";
        labels.target = "quad9";
      }
    ];
  };

  # The nixpkgs exporter units set no syscall filter.
  syscallFilter = {
    SystemCallFilter = [
      "@system-service"
      "~@privileged"
    ];
    SystemCallErrorNumber = "EPERM";
  };
in
{
  services.prometheus.exporters = {
    node = {
      enable = true;
      enabledCollectors = [
        "systemd"
        # CAKE on wan: drops, backlog, overlimits.
        "qdisc"
        # NIC driver counters: CRC errors, missed and dropped frames.
        "ethtool"
        # node_network_route_info: the default routes and the BGP ECMP nexthops.
        "network_route"
      ];
      extraFlags = [
        "--collector.systemd.enable-restarts-metrics"
        "--collector.systemd.enable-start-time-metrics"
        "--collector.qdisc.device-include=${physical}"
        "--collector.ethtool.device-include=${physical}"
      ];
    };
    dnsmasq = {
      enable = true;
      dnsmasqListenAddress = "127.0.0.1:1053";
      # Per-lease dnsmasq_lease_expiry{ip_addr,mac_addr,computer_name}, for per-VLAN pool usage.
      extraFlags = [ "-expose_leases" ];
    };
    chrony = {
      enable = true;
      # UDP allows monitoring only. The default unix socket allows full control.
      chronyServerAddress = "127.0.0.1:323";
      # Unset, it would run as the static chrony user.
      user = "chrony-exporter";
      group = "chrony-exporter";
      # Not serverstats or ntpdata: those need the unix socket.
      enabledCollectors = [
        "tracking"
        "sources"
      ];
    };
    wireguard = {
      enable = true;
      latestHandshakeDelay = true;
      wireguardConfig = wgNames;
    };
    frr = {
      enable = true;
      enabledCollectors = [ "bgp6" ];
      # Neither daemon runs; they'd only report scrape errors.
      disabledCollectors = [
        "bfd"
        "ospf"
      ];
    };
    smokeping = {
      enable = true;
      # Targets come from the config file, which can label them.
      hosts = [ ];
      extraFlags = [
        "--config.file=${pkgs.writeText "smokeping.yaml" (builtins.toJSON smokepingTargets)}"
      ];
    };
  };

  # The REST API shares this listener; blocky can't split them (upstream #1109).
  services.blocky.settings = {
    ports.http = [
      "127.0.0.1:${toString blockyPort}"
      "${lab.v4.router}:${toString blockyPort}"
    ];
    prometheus.enable = true;
  };

  networking.nftables.tables.edge.content = lib.mkBefore ''
    define metrics_ports = { ${lib.concatStringsSep ", " ports} }
  '';

  # Not listenAddress: the VLAN may not be up when the exporters start.
  systemd.services =
    lib.genAttrs [ "prometheus-wireguard-exporter" "prometheus-frr-exporter" ] (_: {
      serviceConfig = syscallFilter // {
        RestrictNetworkInterfaces = [ lab.iface ];
      };
    })
    // lib.genAttrs [ "prometheus-dnsmasq-exporter" "prometheus-chrony-exporter" ] (_: {
      serviceConfig = syscallFilter // {
        RestrictNetworkInterfaces = [
          "lo"
          lab.iface
        ];
      };
    })
    // {
      prometheus-node-exporter.serviceConfig = syscallFilter // {
        # The timex collector reads the clock state with adjtimex (in @privileged);
        # without CAP_SYS_TIME it can't set it.
        SystemCallFilter = syscallFilter.SystemCallFilter ++ [ "adjtimex" ];
        RestrictNetworkInterfaces = [ lab.iface ];
      };
      # A pinger exits for good on its first send error, so wait for the WAN routes.
      prometheus-smokeping-exporter.path = [ pkgs.iproute2 ];
      prometheus-smokeping-exporter.serviceConfig = syscallFilter // {
        # "+": netlink is outside the exporter's address-family sandbox.
        ExecStartPre = "+${pkgs.writeShellScript "wait-for-wan" ''
          for _ in {1..60}; do
            ip -4 route show default dev wan | grep -q . &&
              ip -6 route show default dev wan | grep -q . && break
            sleep 1
          done
        ''}";
        # Ping sockets need no capability (see smokepingTargets).
        AmbientCapabilities = lib.mkForce [ ];
        CapabilityBoundingSet = lib.mkForce [ "" ];
        # The probes go out the WAN, so only these addresses get through.
        RestrictNetworkInterfaces = [
          "lo" # smokeping-watchdog
          "wan"
          lab.iface
        ];
        IPAddressDeny = "any";
        IPAddressAllow = [ lab.v4.subnet ] ++ lib.concatMap (t: t.hosts) smokepingTargets.targets;
      };
      # WAN outages kill pingers too. Live ones send every second.
      smokeping-watchdog = {
        startAt = "*:0/5";
        path = [ pkgs.curl ];
        script = ''
          sent() { curl -s http://${lab.v4.router}:9374/metrics | grep ^smokeping_requests_total | sort; }
          before=$(sent)
          sleep 5
          if sent | comm -12 - <(echo "$before") | grep -q .; then
            systemctl try-restart prometheus-smokeping-exporter
          fi
        '';
      };
    };
}
