# Builds nft sets from site.nix and loads them ahead of firewall.nft.
{ lib, pkgs-unstable, ... }:
let
  site = import ./site.nix;
  inherit (site) cluster wireguard admins;
  vlans = lib.attrValues site.vlans;
  lab = site.vlans.${cluster.vlan};

  ifaces = vs: map (v: v.iface) vs;
  quote = map (name: ''"${name}"'');

  nftSet = name: type: elements: ''
    set ${name} {
      type ${type}
      ${lib.optionalString (lib.any (lib.hasInfix "/") elements) "flags interval"}
      ${lib.optionalString (elements != [ ]) "elements = { ${lib.concatStringsSep ", " elements} }"}
    }
  '';
  nftMap = name: type: entries: ''
    map ${name} {
      type ${type}
      ${lib.optionalString (entries != { })
        "elements = { ${lib.concatStringsSep ", " (lib.mapAttrsToList (k: v: ''"${k}" : ${v}'') entries)} }"
      }
    }
  '';

  # Use the controller's nixpkgs revision, isolated from other router services.
  omadaPorts =
    (pkgs-unstable.nixos {
      services.omada = {
        enable = true;
        openFirewallDevicePorts = true;
      };
    }).config.networking.firewall;

  peers = lib.attrValues wireguard.peers;
  wgAdmins = map (p: p.address) (lib.filter (p: p.admin or false) peers);
  wgReachable = lib.concatMap (
    p: (p.networks or [ ]) ++ lib.optional (p.reachableAtTunnelAddress or false) p.address
  ) peers;
  wgSyncthing = lib.concatMap (p: p.allowedIPs) (lib.filter (p: p.syncthing or false) peers);

  forceDns = lib.filter (v: v.forceDns) vlans;
  generated = lib.concatStrings [
    ''
      define wg_port = ${toString wireguard.port}
      define envoy_external = ${cluster.envoyExternal}
      define envoy_internal = ${cluster.envoyInternal}
      define recovery_host = ${site.recoveryHost}
      define lab_router = ${lab.v4.router}
      define lab_subnet = ${lab.v4.subnet}
      define modem = ${site.wan.modem}
      define victoria_logs = ${cluster.logs}
      define syncthing = ${cluster.syncthing}
      define site_ula = ${site.ula}::/48
    ''
    (lib.concatMapStrings (v: "define ${v.name} = \"${v.iface}\"\n") vlans)
    (nftSet "local_ifaces" "ifname" (quote (ifaces vlans)))
    (nftSet "internet_ifaces" "ifname" (quote (ifaces (lib.filter (v: v.internet) vlans))))
    (nftSet "trusted_ifaces" "ifname" (quote (ifaces (lib.filter (v: v.trusted) vlans))))
    (nftSet "omada_ifaces" "ifname" (quote (ifaces (lib.filter (v: v.omada) vlans))))
    (nftSet "omada_tcp" "inet_service" (map toString omadaPorts.allowedTCPPorts))
    (nftSet "omada_udp" "inet_service" (map toString omadaPorts.allowedUDPPorts))
    (nftSet "admin4" "ipv4_addr" admins)
    (nftSet "bgp_peers4" "ipv4_addr" (map (n: "${lab.v4.prefix}.${n}") cluster.nodes))
    (nftSet "bgp_peers6" "ipv6_addr" (map (n: "${lab.ula.prefix}::${n}") cluster.nodes))
    (nftSet "cluster_vips4" "ipv4_addr" [ cluster.vips.v4 ])
    (nftSet "cluster_vips6" "ipv6_addr" [ cluster.vips.v6 ])
    (nftSet "wg_admin4" "ipv4_addr" wgAdmins)
    (nftSet "wg_reachable" "ipv4_addr" wgReachable)
    (nftSet "wg_syncthing" "ipv4_addr" wgSyncthing)
    (nftMap "dns_redirect4" "ifname : ipv4_addr" (
      lib.listToAttrs (map (v: lib.nameValuePair v.iface v.v4.router) forceDns)
    ))
    (nftSet "force_dns_ifaces" "ifname" (quote (ifaces forceDns)))
    (nftSet "force_ntp_ifaces" "ifname" (quote (ifaces (lib.filter (v: v.forceNtp) vlans))))
  ];
in
{
  networking.firewall.enable = false;
  networking.nftables = {
    enable = true;
    # Replaced atomically on reload. A plain `ruleset` gets appended instead.
    tables.edge = {
      family = "inet";
      content = generated + builtins.readFile ./firewall.nft;
    };
  };

  # No interfaces, so no forwarding, without the firewall.
  systemd.services.systemd-networkd = {
    requires = [ "nftables.service" ];
    after = [ "nftables.service" ];
  };
}
