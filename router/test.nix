# The client plays the recovery laptop, a guest on VLAN 70, and the ISP.
{
  pkgs,
  disko,
  opnix,
  comin,
  pkgs-unstable,
}:
let
  site = import ./site.nix;
in
pkgs.testers.runNixOSTest {
  name = "router-network";
  node.specialArgs = { inherit pkgs-unstable; };
  nodes.router =
    { config, lib, ... }:
    {
      imports = [
        disko.nixosModules.disko
        opnix.nixosModules.default
        comin.nixosModules.comin
        ./router.nix
      ];
      virtualisation.vlans = [ ];
      virtualisation.memorySize = 4096;
      virtualisation.interfaces = {
        wan = {
          vlan = 1;
          assignIP = false;
        };
        trunk = {
          vlan = 2;
          assignIP = false;
        };
      };
      # The stock unit also waits on dev-ttyS0.device, which never activates here.
      # The script retries ttyS0 itself.
      systemd.services.backdoor.requires = lib.mkForce [ "dev-hvc0.device" ];
      systemd.services.backdoor.after = lib.mkForce [ "dev-hvc0.device" ];
      # Stands in for 1Password: a fresh key for each secret.
      systemd.services.opnix-secrets = {
        path = [ pkgs.wireguard-tools ];
        script =
          let
            inherit (config.services.onepassword-secrets) secrets secretPaths;
          in
          lib.mkForce (
            lib.concatLines (
              lib.mapAttrsToList (
                name: s: "wg genkey | install -D -m ${s.mode} -o ${s.owner} /dev/stdin ${secretPaths.${name}}"
              ) secrets
            )
          );
      };
    };
  nodes.client = {
    virtualisation.vlans = [ ];
    virtualisation.interfaces = {
      outside = {
        vlan = 1;
        assignIP = false;
      };
      inside = {
        vlan = 2;
        assignIP = false;
      };
    };
    environment.systemPackages = with pkgs; [
      bind.dnsutils
      netcat-openbsd
      busybox
    ];
  };
  testScript = ''
    start_all()
    router.wait_for_console_text("Queued start job for default target Multi-User System", timeout=900)
    router.wait_for_unit("nftables.service")
    router.wait_for_unit("dnsmasq.service")
    router.wait_for_unit("blocky.service")
    router.wait_for_unit("frr.service")
    router.wait_until_succeeds("wg show wg0 listen-port | grep -x ${toString site.wireguard.port}")
    router.succeed("wg show wg0 peers | wc -l | grep -x ${toString (builtins.length (builtins.attrNames site.wireguard.peers))}")
    router.succeed("vtysh -c 'show bgp summary' | grep -F 10.0.30.25")
    router.succeed("ip address add 203.0.113.1/24 dev wan")

    with subtest("recovery laptop on the native LAN"):
        client.wait_for_unit("multi-user.target")
        client.succeed("ip link set inside up; ip address add 10.0.0.2/24 dev inside")
        client.wait_until_succeeds("nc -zw2 10.0.0.1 22")
        client.succeed("dig +short @10.0.0.1 yealink.voip.internal | grep -Fx 10.0.60.76")

    with subtest("guest VLAN: DHCP, NATed egress, isolation"):
        client.succeed("ip netns add wan; ip link set outside netns wan; ip -n wan link set outside up; ip -n wan addr add 203.0.113.2/24 dev outside")
        client.succeed("ip netns add guest; ip link add link inside name guest70 type vlan id 70; ip link set guest70 netns guest; ip -n guest link set guest70 up")
        client.succeed("ip netns exec guest udhcpc -n -q -t 5 -i guest70 -s /run/current-system/sw/bin/true 2>&1 | grep 'lease of 10.0.70.'")
        client.succeed("ip -n guest addr add 10.0.70.23/24 dev guest70; ip -n guest route add default via 10.0.70.1")
        client.succeed("ip netns exec guest ping -c1 -W3 203.0.113.2")
        client.fail("ip netns exec guest nc -zw2 10.0.0.1 22")
        client.fail("ip netns exec guest ping -c1 -W2 10.0.0.2")
        client.wait_until_succeeds("ip netns exec guest dig +short @fdf6:d3fd:1748:70::1 yealink.voip.internal | grep -Fx 10.0.60.76")

    with subtest("guest DNS to an outside resolver is answered by the router"):
        client.succeed("ip netns exec guest dig +short +time=3 @203.0.113.2 yealink.voip.internal | grep -Fx 10.0.60.76")

    with subtest("guest DoT to an outside resolver is refused"):
        client.succeed("ip netns exec wan sh -c 'nc -lk 853 >/dev/null 2>&1 & nc -lk 8443 >/dev/null 2>&1 &'")
        client.wait_until_succeeds("ip netns exec guest nc -zw2 203.0.113.2 8443")
        client.fail("ip netns exec guest nc -zw2 203.0.113.2 853")

    with subtest("a cluster node can scrape every exporter"):
        client.succeed("ip netns add lab; ip link add link inside name lab30 type vlan id 30; ip link set lab30 netns lab; ip -n lab link set lab30 up; ip -n lab addr add 10.0.30.9/24 dev lab30")
        scrape = "ip netns exec lab ${pkgs.curl}/bin/curl -sf --max-time 5 http://10.0.30.1:{}/metrics | grep '^{}' >/dev/null"
        for port, prefix in [(9100, "node_"), (9123, "chrony_tracking_"), (9586, "wireguard_"), (4000, "blocky_"), (9342, "frr_bgp_peer_state"), (4243, "comin_build_info"), (9374, "smokeping_requests_total")]:
            client.wait_until_succeeds(scrape.format(port, prefix))
        # Collectors that need dbus, netlink or ioctls the sandbox could block.
        for prefix in ["node_systemd_unit_state", 'node_qdisc_drops_total{device="wan"', 'node_ethtool_info{.*device="trunk"', 'node_network_route_info']:
            client.wait_until_succeeds(scrape.format(9100, prefix))
        client.wait_until_succeeds(scrape.format(9586, 'wireguard_latest_handshake_seconds{.*friendly_name="raphael"'))
        # Also proves dnsmasq can still write its leases.
        client.wait_until_succeeds(scrape.format(9153, "dnsmasq_leases [1-9]"))
        client.wait_until_succeeds(scrape.format(9153, 'dnsmasq_lease_expiry{.*ip_addr="10.0.70.'))

    with subtest("omada: web UI from nodes and admins, device ports from omada VLANs"):
        router.wait_for_open_port(8043, timeout=900)
        router.wait_for_open_port(29811, timeout=300)
        router.succeed("grep -q -- '--wiredTigerCacheSizeGB 0.25' /var/lib/omada/properties/omada.properties")
        client.succeed("ip netns exec lab nc -zw2 10.0.30.1 8043")
        client.succeed("nc -zw2 10.0.0.1 29811")
        client.fail("nc -zw2 10.0.30.1 4000")
        client.fail("nc -zw2 10.0.30.1 8043")
        client.fail("ip netns exec lab nc -zw2 10.0.30.1 29811")
        client.fail("ip netns exec guest nc -zw2 10.0.70.1 8043")

    with subtest("nothing listens on WAN"):
        for port in [22, 53, 179, 443, 4000, 4243, 8043, 8044, 9100, 9123, 9153, 9342, 9374, 9586, 29811, 29814]:
            client.fail(f"ip netns exec wan nc -zw1 203.0.113.1 {port}")
  '';
}
