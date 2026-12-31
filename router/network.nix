{ lib, ... }:
let
  site = import ./site.nix;
  inherit (site) cluster;
  inherit (site.vlans) lan;
  vlans = lib.attrValues site.vlans;
  tagged = lib.filter (v: v.id != 0) vlans;

  vlanNetdev = v: {
    name = "15-${v.iface}";
    value = {
      netdevConfig = {
        Kind = "vlan";
        Name = v.iface;
      };
      vlanConfig.Id = v.id;
    };
  };

  vlanNetwork = v: {
    name = "20-${v.iface}";
    value = {
      matchConfig.Name = v.iface;
      linkConfig.MTUBytes = toString v.mtu;
      address = [ "${v.v4.router}/24" ] ++ lib.optional v.ipv6 "${v.ula.router}/64";
      vlan = lib.optionals (v.id == 0) (map (t: t.iface) tagged);
      networkConfig = {
        IPv6AcceptRA = false;
        IPv6SendRA = v.ipv6;
        DHCPPrefixDelegation = v.ipv6;
      };
      dhcpPrefixDelegationConfig = lib.optionalAttrs v.ipv6 {
        UplinkInterface = "wan";
        SubnetId = v.pdSubnetId;
      };
      # The ULA address survives the ISP renumbering the GUA prefix.
      ipv6SendRAConfig = lib.optionalAttrs v.ipv6 {
        DNS = v.ula.router;
        Domains = v.domain;
      };
      ipv6Prefixes = lib.optional v.ipv6 {
        Prefix = v.ula.subnet;
        AddressAutoconfiguration = v.slaac;
      };
      # If BGP withdraws every VIP, don't send VIP traffic to the ISP.
      routes = lib.optionals (v.name == cluster.vlan) (
        map
          (prefix: {
            Destination = prefix;
            Type = "unreachable";
          })
          [
            cluster.vips.v4
            cluster.vips.v6
          ]
      );
    };
  };
in
{
  boot.kernel.sysctl = {
    "net.ipv4.ip_forward" = 1;
    "net.ipv6.conf.all.forwarding" = 1;
    # Spread VIP ECMP per connection (L4), not per client/VIP pair.
    "net.ipv4.fib_multipath_hash_policy" = 1;
    "net.ipv6.fib_multipath_hash_policy" = 1;
  };

  systemd.network = {
    wait-online.enable = false;
    # Leave FRR's routes alone.
    config.networkConfig = {
      ManageForeignRoutes = false;
      ManageForeignNextHops = false;
    };

    netdevs = lib.listToAttrs (map vlanNetdev tagged) // {
      # Not VLAN-aware: every trunk port carries every VLAN.
      "10-lan" = {
        netdevConfig = {
          Kind = "bridge";
          Name = lan.iface;
          # The trunk port's, so the gateway's MAC and link-local address stay put.
          MACAddress = "60:be:b4:1f:c3:9f";
        };
        bridgeConfig = {
          STP = false;
          # Would mix up the VLANs' multicast groups.
          MulticastSnooping = false;
        };
      };
    };

    networks = lib.listToAttrs (map vlanNetwork vlans) // {
      "20-trunks" = {
        matchConfig.Name = "trunk*";
        linkConfig.MTUBytes = toString lan.mtu;
        networkConfig.Bridge = lan.iface;
      };
      "20-wan" = {
        matchConfig.Name = "wan";
        networkConfig = {
          DHCP = "yes";
          IPv6AcceptRA = true;
        };
        dhcpV4Config.UseDNS = false;
        dhcpV4Config.UseHostname = false;
        dhcpV6Config = {
          # The ISP ties the /60 to this ID, which otherwise changes with the WAN port.
          IAID = 1575119893;
          UseDNS = false;
          WithoutRA = "solicit";
          PrefixDelegationHint = "::/60";
        };
        ipv6AcceptRAConfig.UseDNS = false;
        # Some modems only answer their own subnet.
        address = [ "${site.wan.modemAddress}" ];
        # Upload shaping only.
        cakeConfig = {
          Bandwidth = "${toString site.wan.uploadMbps}M";
          # tc-cake `docsis`
          OverheadBytes = 18;
          MPUBytes = 64;
          CompensationMode = "none";
          NAT = true;
          FlowIsolationMode = "dual-src-host";
          PriorityQueueingPreset = "diffserv4";
          # A 1 Gbps download's ACKs alone can fill most of the upload.
          AckFilter = true;
        };
      };
    };
  };
}
