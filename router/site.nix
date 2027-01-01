# Network facts. Every module reads from here.
let
  ula = "fdf6:d3fd:1748";

  # id is the VLAN tag (0 = untagged) and names the subnets: 10.0.<id>.0/24, <ula>:<id>::/64.
  # trusted: admin ports to every VLAN, plus the WireGuard sites.
  # forceDns: outside DNS is redirected to blocky (IPv4) or refused (IPv6, DoT).
  # forceNtp: redirect routed UDP/123 to chrony.
  # omada: option 138 and the controller's device ports.
  vlanDefaults = {
    ipv6 = true;
    slaac = true;
    mtu = 1500;
    dhcp = [
      50
      200
    ];
    internet = false;
    trusted = false;
    blocklist = null;
    omada = false;
    forceDns = false;
    forceNtp = false;
  };

  vlans = {
    lan = {
      id = 0;
      mtu = 9000;
      dhcp = [
        41
        245
      ];
      # Factory-reset devices come up untagged.
      omada = true;
      forceDns = true;
      forceNtp = true;
    };
    man = {
      id = 10;
      ipv6 = false;
      omada = true;
      forceDns = true;
      forceNtp = true;
    };
    house = {
      id = 20;
      internet = true;
      trusted = true;
      blocklist = "ads";
    };
    lab = {
      id = 30;
      mtu = 9000;
      # Nodes are static; Cilium owns .200 and up.
      slaac = false;
      dhcp = [
        100
        199
      ];
      internet = true;
      trusted = true;
      # Pods egress masqueraded to node IPs.
      blocklist = "ads-strict";
    };
    cottage = {
      id = 40;
      internet = true;
      trusted = true;
      blocklist = "ads";
    };
    security = {
      id = 50;
      ipv6 = false;
      forceDns = true;
      forceNtp = true;
    };
    voip = {
      id = 60;
      ipv6 = false;
      internet = true;
      forceDns = true;
      forceNtp = true;
    };
    guest = {
      id = 70;
      internet = true;
      forceDns = true;
    };
    iot = {
      id = 80;
      internet = true;
      blocklist = "ads-strict";
      forceDns = true;
      forceNtp = true;
    };
  };

  wgPeer =
    site: _: peer:
    peer
    // {
      inherit site;
      allowedIPs = [ "${peer.address}/32" ] ++ (peer.networks or [ ]);
    };

  withDerived =
    name: settings:
    let
      vlan = vlanDefaults // settings;
      id = toString vlan.id;
    in
    vlan
    // {
      inherit name;
      iface = if vlan.id == 0 then "lan" else "v${id}";
      domain = "${name}.internal";
      v4 = rec {
        prefix = "10.0.${id}";
        router = "${prefix}.1";
        subnet = "${prefix}.0/24";
      };
      ula = rec {
        prefix = "${ula}:${id}";
        router = "${prefix}::1";
        subnet = "${prefix}::/64";
      };
      # The delegated /60 only has 16 subnets.
      pdSubnetId = vlan.id / 10;
    };
in
{
  inherit ula;
  vlans = builtins.mapAttrs withDerived vlans;

  recoveryHost = "10.0.0.2";

  wan = {
    modem = "192.168.100.1";
    modemAddress = "192.168.100.2/24";
    # CAKE: ~93% of the 40 Mbps plan.
    uploadMbps = 37;
  };

  # Router SSH and full lab access use fixed IPv4 leases. Shared ports stay dual-stack.
  admins = [
    "10.0.20.70" # anthony-laptop.house
    "10.0.40.134" # anthony-laptop.cottage
    "10.0.40.140" # mac-mini.cottage
  ];

  cluster = {
    asn = 64513;
    routerAsn = 64523;
    # BGP peers at 10.0.30.<n> and fdf6:d3fd:1748:30::<n>.
    vlan = "lab";
    nodes = [
      "9"
      "18"
      "25"
      "28"
    ];
    # k8s-gateway LB (K8S_GATEWAY_LB_IP), authoritative for clerici.tech.
    dns = "10.38.55.26";
    # Syslog (VICTORIA_LOGS_LB_IP)
    logs = "10.38.55.33";
    # vlagent.clerici.tech (VLAGENT_LB_IP)
    vlagent = "10.38.55.34";
    # SYNCTHING_LB_IP
    syncthing = "10.38.55.31";
    # ENVOY_{INTERNAL,EXTERNAL}_LB_IP in globals.env
    envoyInternal = "10.38.55.90";
    envoyExternal = "10.38.55.91";
    # BGP host routes are accepted only inside these.
    vips = {
      v4 = "10.38.55.0/24";
      v6 = "fdf6:d3fd:1748:55::/64";
      # .200-.250
      lab = [
        "10.0.30.200/29"
        "10.0.30.208/28"
        "10.0.30.224/28"
        "10.0.30.240/29"
        "10.0.30.248/31"
        "10.0.30.250/32"
      ];
    };
  };

  wireguard = rec {
    port = 51820;
    router = "10.38.0.1";
    subnet = "10.38.0.0/24";
    mtu = 1280;
    # Keys are in 1Password as wg-private-key and wg-psk-<peer>.
    # AllowedIPs binds each source to its key. Only an admin's tunnel address
    # may initiate connections here. Site networks are destinations only,
    # except `syncthing` sites to the Syncthing LB.
    # Sites stay connected, so the router keeps their tunnels open.
    sites = {
      bambi = {
        publicKey = "apI1CRUv4mlp4GjxpUTkyHdZWlovdT/r6miujWSQUSk=";
        address = "10.38.0.3";
        networks = [ "192.168.8.0/24" ];
        reachableAtTunnelAddress = true;
      };
      raphael = {
        publicKey = "Vwi5h8JnvAP+bDxN60EZsvWzPHbWirR6pIMlhMiQc0M=";
        address = "10.38.0.4";
        networks = [ "192.168.71.0/24" ];
        # Its Syncthing syncs with ours (cluster.syncthing).
        syncthing = true;
      };
      # The VPS, for its Talos API (talos/cloud). Only this one has a static address to dial.
      cloud = {
        publicKey = "XTSfWxDjbrw0SZgFV9SCrdgwU8CvHuc/+kXUgHO2wBU=";
        address = "10.38.0.5";
        networks = [ "10.38.0.6/32" ]; # ENVOY_INTERNAL_LB_IP
        endpoint = "192.9.147.24:51821";
        reachableAtTunnelAddress = true;
      };
    };
    # Roaming devices: no keepalive, which would retry an offline one forever.
    clients = {
      anthony_macbook = {
        publicKey = "unO9lgimPxy3iJPYg6W+ewdS9xuGDLr54eVzR+Gz238=";
        address = "10.38.0.2";
        admin = true;
      };
    };
    peers =
      assert builtins.intersectAttrs sites clients == { };
      builtins.mapAttrs (wgPeer true) sites // builtins.mapAttrs (wgPeer false) clients;
  };
}
