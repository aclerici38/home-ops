# Accept Cilium VIP host routes, advertise nothing.
{ lib, ... }:
let
  site = import ./site.nix;
  inherit (site) cluster;
  lab = site.vlans.${cluster.vlan};

  # FRR rejects `ge` equal to the prefix length.
  vipLine =
    family: hostLen: pool:
    if lib.hasSuffix "/${toString hostLen}" pool then
      "${family} prefix-list CILIUM-VIPS permit ${pool}"
    else
      "${family} prefix-list CILIUM-VIPS permit ${pool} ge ${toString hostLen}";
  vipPrefixLists = lib.concatLines (
    map (vipLine "ip" 32) ([ cluster.vips.v4 ] ++ cluster.vips.lab)
    ++ [ (vipLine "ipv6" 128 cluster.vips.v6) ]
  );

  members =
    group: addresses: lib.concatMapStrings (a: " neighbor ${a} peer-group ${group}\n") addresses;
  asn = toString cluster.asn;
in
{
  services.frr = {
    bgpd.enable = true;
    config = ''
      ${vipPrefixLists}
      route-map EXPORT-NONE deny 10
      exit

      router bgp ${toString cluster.routerAsn}
       bgp router-id ${lab.v4.router}
       no bgp default ipv4-unicast
       ! Timers also set in the CiliumBGPPeerConfig.
       neighbor CILIUM4 peer-group
       neighbor CILIUM4 remote-as ${asn}
       neighbor CILIUM4 timers 3 9
       neighbor CILIUM6 peer-group
       neighbor CILIUM6 remote-as ${asn}
       neighbor CILIUM6 timers 3 9
      ${members "CILIUM4" (map (n: "${lab.v4.prefix}.${n}") cluster.nodes)}
      ${members "CILIUM6" (map (n: "${lab.ula.prefix}::${n}") cluster.nodes)}
       address-family ipv4 unicast
        maximum-paths 8
        neighbor CILIUM4 activate
        neighbor CILIUM4 prefix-list CILIUM-VIPS in
        neighbor CILIUM4 route-map EXPORT-NONE out
        neighbor CILIUM4 maximum-prefix 512 restart 5
       exit-address-family
       address-family ipv6 unicast
        maximum-paths 8
        neighbor CILIUM6 activate
        neighbor CILIUM6 prefix-list CILIUM-VIPS in
        neighbor CILIUM6 route-map EXPORT-NONE out
        neighbor CILIUM6 maximum-prefix 512 restart 5
       exit-address-family
    '';
  };
}
