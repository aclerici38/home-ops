# Blocky serves clients. Dnsmasq does DHCP and home names, and answers only blocky.
{ lib, pkgs, ... }:
let
  # Upstream's static release binary. Renovate bumps both values.
  version = "v0.39.0";
  sha256 = "0d749543d2f62945042122216f567f89b81edeb67859181c0567d87205e84d31";
  blocky = pkgs.fetchurl {
    url = "https://github.com/0xERR0R/blocky/releases/download/${version}/blocky_${version}_Linux_x86_64.tar.gz";
    inherit sha256;
  };

  site = import ./site.nix;
  inherit (site) cluster wireguard;
  vlans = lib.attrValues site.vlans;
  withIPv6 = lib.filter (v: v.ipv6) vlans;

  dnsmasq = "127.0.0.1:1053";

  hosts = lib.concatLists (
    lib.mapAttrsToList (
      vlan:
      lib.mapAttrsToList (
        name: spec:
        let
          v = site.vlans.${vlan};
          fields = lib.splitString " " spec;
        in
        {
          inherit name;
          fqdn = "${name}.${v.domain}";
          ip = "${v.v4.prefix}.${lib.head fields}";
          ids = lib.tail fields;
        }
      )
    ) (import ./reservations.nix)
  );

  cidrs = v: [ v.v4.subnet ] ++ lib.optional v.ipv6 v.ula.subnet;
  offline = lib.filter (v: !v.internet) vlans;
  ntpHosts = [
    "pool.ntp.org" # Blocky also matches numbered and vendor subdomains.
    "time.apple.com"
    "time.cloudflare.com"
    "time.google.com"
    "time.android.com"
    "time.windows.com"
    "time.nist.gov"
    "time.aws.com"
    "ntp.ubuntu.com"
  ]
  ++ map (n: "time${toString n}.google.com") (lib.range 1 4);

  blocklistGroups = lib.listToAttrs (
    lib.concatMap (
      v:
      map (
        cidr:
        lib.nameValuePair cidr [
          v.blocklist
          "security"
        ]
      ) (cidrs v)
    ) (lib.filter (v: v.blocklist != null) vlans)
  );
in
{
  networking.nameservers = [ "127.0.0.1" ];
  services.resolved.enable = false;

  services.blocky = {
    enable = true;
    package = pkgs.runCommand "blocky-${version}" { meta.mainProgram = "blocky"; } ''
      mkdir -p $out/bin
      tar -xzf ${blocky} -C $out/bin blocky
    '';
    settings = {
      ports = {
        dns = [
          "127.0.0.1:53"
          "${wireguard.router}:53"
        ]
        ++ map (v: "${v.v4.router}:53") vlans
        ++ map (v: "[${v.ula.router}]:53") withIPv6;
        # Addresses may not exist yet at startup.
        freeBind = true;
      };

      bootstrapDns = [
        "8.8.8.8"
        "1.1.1.1"
        "9.9.9.10"
        "2620:fe::10"
        "2606:4700:4700::1111"
        "2001:4860:4860::8888"
      ];
      upstreams = {
        init.strategy = "fast";
        # Apply filtering locally so Blocky can log blocked answers.
        groups.default = [
          "quic://dns10.quad9.net"
          "quic://p0.freedns.controld.com"
          "https://doh.sandbox.opendns.com/dns-query"
          "https://cloudflare-dns.com/dns-query"
        ];
      };

      # Conditional answers are never cached, so no exclusions are needed.
      caching = {
        minTime = "2m";
        maxTime = "1h";
        maxItemsCount = 0;
        prefetching = true;
        prefetchExpires = "1h";
        prefetchThreshold = 30;
        prefetchMaxItemsCount = 0;
        # Briefly cache NXDOMAIN and empty answers to absorb client retries.
        cacheTimeNegative = "1m";
      };

      # Offline Omada, Amcrest and Reolink gear retries its blocked clouds every minute.
      queryLog.ignore.domains = [
        "p2p.reolink.com"
        "pushx.reolink.com"
        "*.tplinkcloud.com"
        "*.amcrestcloud.com"
        "*.amcrestview.com"
        "*.easy4ipcloud.com"
      ];

      # In-memory rolling 24h stats at /api/stats.
      statistics.enable = true;

      # Names in the query log come from DHCP leases.
      clientLookup = {
        upstream = dnsmasq;
        clients.localhost = [ "127.0.0.1" ];
      };

      # Offline devices with hardcoded NTP names use their own gateway's Chrony.
      customDNS.clientMapping = lib.genAttrs' offline (
        v:
        lib.nameValuePair (lib.concatStringsSep "," (cidrs v)) (
          lib.genAttrs ntpHosts (_: v.v4.router + lib.optionalString v.ipv6 ",${v.ula.router}")
        )
      );

      # Subdomains go over WireGuard. Rewrites skip the base domain, which stays on towonel.
      customDNS.rewrite."raphael.living" = "raphael";
      customDNS.mapping.raphael = "192.168.71.193";

      # Firefox canary: NOERROR without A/AAAA keeps Firefox's default DoH off.
      customDNS.zone = ''
        $ORIGIN use-application-dns.net.
        @ 3600 TXT "blocky"
      '';

      # Most specific match wins.
      conditional = {
        fallbackUpstream = false;
        mapping = {
          # Device names. Blocky answers the other private reverse zones itself.
          internal = dnsmasq;
          "10.in-addr.arpa" = dnsmasq;
          "168.192.in-addr.arpa" = dnsmasq;

          "clerici.tech" = cluster.dns;
        };
      };

      blocking = {
        loading = {
          strategy = "fast";
          # Blocky starts before the WAN is up
          downloads = {
            attempts = 12;
            cooldown = "10s";
            # The NixOS unit owns /var/lib/blocky via StateDirectory.
            cachePath = "/var/lib/blocky/lists";
          };
        };
        # Default 6h delays allowlist changes.
        blockTTL = "1m";
        denylists = {
          security = [ "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/wildcard/tif.txt" ];
          ads = [ "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/wildcard/multi.txt" ];
          ads-strict = [ "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/wildcard/pro.plus.txt" ];
        };
        allowlists.ads = [
          ''
            epi-graphql.conde.digital
          ''
        ];
        # Allowlist-only: everything else is blocked. customDNS (NTP) answers before blocking.
        allowlists.offline = [ "*.internal\n*.in-addr.arpa\n*.ip6.arpa\n" ];
        clientGroupsBlock = {
          default = [ "security" ];
          ${wireguard.subnet} = [
            "ads"
            "security"
          ];
        }
        // blocklistGroups
        // lib.genAttrs (lib.concatMap cidrs offline) (_: [ "offline" ]);
      };
    };
  };

  # The query log (~30k lines/h) stays in RAM until Vector ships it (logging.nix).
  systemd.services.blocky = {
    # One-step restart, so DNS isn't down while the new system activates.
    stopIfChanged = false;
    serviceConfig.LogNamespace = "blocky";
  };
  environment.etc."systemd/journald@blocky.conf".text = ''
    [Journal]
    Storage=volatile
    RuntimeMaxUse=64M
  '';

  # The stock unit only sets PrivateTmp, ProtectSystem and ProtectHome.
  # Starts as root, then drops to the dnsmasq user keeping the NET_* caps.
  systemd.services.dnsmasq = {
    stopIfChanged = false;
    serviceConfig = {
      CapabilityBoundingSet = [
        "CAP_CHOWN"
        "CAP_NET_ADMIN"
        "CAP_NET_BIND_SERVICE"
        "CAP_NET_RAW"
        "CAP_SETGID"
        "CAP_SETUID"
      ];
      DevicePolicy = "closed";
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      NoNewPrivileges = true;
      ProtectClock = true;
      ProtectControlGroups = true;
      ProtectHostname = true;
      ProtectKernelLogs = true;
      ProtectKernelModules = true;
      ProtectKernelTunables = true;
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
        "AF_NETLINK"
      ];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = [ "@system-service" ];
      SystemCallErrorNumber = "EPERM";
    };
  };

  services.dnsmasq = {
    enable = true;
    resolveLocalQueries = false;
    settings = {
      port = 1053;
      # DHCP needs these IPv4 addresses too. Only loopback may query 1053 (firewall.nft).
      listen-address = [ "127.0.0.1" ] ++ map (v: v.v4.router) vlans;
      bind-dynamic = true;
      # Answer renewals of leases it doesn't know about.
      dhcp-authoritative = true;

      no-resolv = true;
      domain-needed = true;
      bogus-priv = true;
      local = [
        "/internal/"
        "/in-addr.arpa/"
        "/ip6.arpa/"
      ];
      host-record = map (h: "${h.fqdn},${h.ip}") hosts;
      dhcp-host = map (
        h:
        lib.concatStringsSep "," (
          h.ids
          ++ [
            h.ip
            h.name
          ]
        )
      ) hosts;

      domain = map (v: "${v.domain},${v.v4.subnet}") vlans;
      dhcp-range = map (
        v:
        let
          host = n: "${v.v4.prefix}.${toString n}";
          first = builtins.elemAt v.dhcp 0;
          last = builtins.elemAt v.dhcp 1;
        in
        "set:${v.iface},${host first},${host last},12h"
      ) vlans;
      dhcp-option =
        lib.concatMap (v: [
          "tag:${v.iface},option:dns-server,${v.v4.router}"
          "tag:${v.iface},option:ntp-server,${v.v4.router}"
        ]) vlans
        # Option 138: Omada controller address.
        ++ map (v: "tag:${v.iface},138,${v.v4.router}") (lib.filter (v: v.omada) vlans);
    };
  };
}
