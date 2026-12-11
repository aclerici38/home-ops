# Scraped by the cluster's Prometheus over the lab VLAN.
{ config, lib, ... }:
let
  site = import ./site.nix;
  lab = site.vlans.${site.cluster.vlan};
  exporters = [
    "node"
    "dnsmasq"
    "chrony"
    "wireguard"
    "frr"
  ];
  blockyPort = 4000;
  ports = map (e: toString config.services.prometheus.exporters.${e}.port) exporters ++ [
    (toString blockyPort)
    (toString config.services.comin.exporter.port)
  ];
in
{
  services.prometheus.exporters = {
    node.enable = true;
    dnsmasq = {
      enable = true;
      dnsmasqListenAddress = "127.0.0.1:1053";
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
    lib.genAttrs
      [ "prometheus-node-exporter" "prometheus-wireguard-exporter" "prometheus-frr-exporter" ]
      (_: {
        serviceConfig.RestrictNetworkInterfaces = [ lab.iface ];
      })
    // lib.genAttrs [ "prometheus-dnsmasq-exporter" "prometheus-chrony-exporter" ] (_: {
      serviceConfig.RestrictNetworkInterfaces = [
        "lo"
        lab.iface
      ];
    });
}
