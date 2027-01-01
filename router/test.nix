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
  node.specialArgs = { inherit comin pkgs-unstable; };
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
      # Routing and DNS only: the controller and its backups take minutes to boot and aren't the router's job.
      systemd.services.omada.enable = false;
      systemd.timers.kopia-omada.enable = false;
      virtualisation.memorySize = 2048;
      virtualisation.interfaces = {
        wan = {
          vlan = 1;
          assignIP = false;
        };
        trunk = {
          vlan = 2;
          assignIP = false;
        };
        trunk2 = {
          vlan = 3;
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
      annex = {
        vlan = 3;
        assignIP = false;
      };
    };
    environment.systemPackages = with pkgs; [
      bind.dnsutils
      netcat-openbsd
      wireguard-tools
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
        client.succeed("dig +short @10.0.0.1 time.apple.com | grep -Fx 10.0.0.1")
        client.succeed("dig +short @10.0.0.1 example.com | grep -Fx 0.0.0.0")
        client.fail("dig +tries=1 +time=1 @10.0.0.1 -p 1053 yealink.voip.internal")
        client.fail("nc -zw1 10.0.0.1 1053")
        # blocky's API can turn blocking off for everyone.
        client.fail("nc -zw2 10.0.30.1 4000")
        # Omada adoption on the native LAN must not grant SSH to other devices.
        client.succeed("ip addr add 10.0.0.3/24 dev inside")
        client.fail("nc -s 10.0.0.3 -zw2 10.0.0.1 22")

    with subtest("guest VLAN: DHCP, NATed egress, isolation"):
        client.succeed("ip netns add wan; ip link set outside netns wan; ip -n wan link set outside up; ip -n wan addr add 203.0.113.2/24 dev outside")
        client.succeed("ip netns add guest; ip link add link inside name guest70 type vlan id 70; ip link set guest70 netns guest; ip -n guest link set guest70 up")
        client.succeed("ip netns exec guest udhcpc -n -q -t 5 -i guest70 -s /run/current-system/sw/bin/true 2>&1 | grep 'lease of 10.0.70.'")
        client.succeed("ip -n guest addr add 10.0.70.23/24 dev guest70; ip -n guest route add default via 10.0.70.1")
        client.succeed("ip netns exec guest ping -c1 -W3 203.0.113.2")
        client.fail("ip netns exec guest nc -zw2 10.0.0.1 22")
        client.fail("ip netns exec guest ping -c1 -W2 10.0.0.2")
        client.wait_until_succeeds("ip netns exec guest dig +short @fdf6:d3fd:1748:70::1 yealink.voip.internal | grep -Fx 10.0.60.76")

    with subtest("Chrony answers external NTP on native LAN, guest reaches the WAN"):
        router.wait_for_unit("chronyd.service")
        client.succeed("ip route add 203.0.113.2/32 via 10.0.0.1")
        client.succeed("ip netns exec wan nc -dulk 123 >/tmp/ntp 2>&1 &")
        client.wait_until_succeeds("echo guest | ip netns exec guest nc -uw1 203.0.113.2 123; grep guest /tmp/ntp")
        # 48-byte NTPv4 client request. The VM has no upstream clock.
        router.succeed("ip -6 addr add 2001:db8:1::1/64 dev lan nodad")
        client.succeed("ip -6 addr add 2001:db8:1::2/64 dev inside nodad; ip -6 route add 2001:db8:2::2 via 2001:db8:1::1")
        for target in ["203.0.113.2", "2001:db8:2::2"]:
            client.succeed(f"printf '#%047d' 0 | nc -uw2 {target} 123 | wc -c | grep -x 48")

    with subtest("guest DNS to an outside resolver is answered by the router"):
        client.succeed("ip netns exec guest dig +short +time=3 @203.0.113.2 yealink.voip.internal | grep -Fx 10.0.60.76")

    with subtest("guest DoT to an outside resolver is refused"):
        client.succeed("ip netns exec wan sh -c 'nc -lk 853 >/dev/null 2>&1 & nc -lk 8443 >/dev/null 2>&1 &'")
        client.wait_until_succeeds("ip netns exec guest nc -zw2 203.0.113.2 8443")
        client.fail("ip netns exec guest nc -zw2 203.0.113.2 853")

    with subtest("only the intended gateway VIPs are reachable from guest and IoT"):
        for ns, tag in [("house", 20), ("lab", 30), ("iot", 80)]:
            client.succeed(f"ip netns add {ns}; ip link add link inside name v{tag} type vlan id {tag}; ip link set v{tag} netns {ns}")
            client.succeed(f"ip -n {ns} link set v{tag} up; ip -n {ns} addr add 10.0.{tag}.9/24 dev v{tag}; ip -n {ns} route add default via 10.0.{tag}.1")
        # Stand in for BGP routes and real listeners, including S3 and Syncthing.
        for vip in ["10.38.55.32", "10.38.55.31", "${site.cluster.envoyExternal}", "${site.cluster.envoyInternal}"]:
            client.succeed(f"ip -n lab addr add {vip}/32 dev v30")
            router.succeed(f"ip route add {vip}/32 via 10.0.30.9")
        client.succeed("ip netns exec lab sh -c 'nc -lk 443 >/dev/null 2>&1 & nc -lk 22000 >/dev/null 2>&1 &'")
        client.wait_until_succeeds("ip netns exec guest nc -zw2 ${site.cluster.envoyExternal} 443")
        client.succeed("ip netns exec iot nc -zw2 ${site.cluster.envoyInternal} 443")
        client.fail("ip netns exec guest nc -zw1 ${site.cluster.envoyInternal} 443")
        for target in ["10.38.55.32 443", "${site.cluster.envoyExternal} 22000"]:
            client.succeed(f"ip netns exec house nc -zw2 {target}")
            for ns in ["guest", "iot"]:
                client.fail(f"ip netns exec {ns} nc -zw1 {target}")
        # Syncthing sites visit on the guest Wi-Fi.
        for ns in ["house", "guest"]:
            client.succeed(f"ip netns exec {ns} nc -zw2 ${site.cluster.syncthing} 22000")
        client.fail("ip netns exec iot nc -zw1 ${site.cluster.syncthing} 22000")

    with subtest("the trunk ports switch VLANs between each other"):
        router.succeed("cat /sys/class/net/{lan,trunk,trunk2,v30}/mtu | sort -u | grep -x 9000")
        client.succeed("ip netns add annex; ip link set annex netns annex; ip -n annex link set annex up")
        client.succeed("ip -n annex link add link annex name a20 type vlan id 20; ip -n annex link set a20 up; ip -n annex addr add 10.0.20.10/24 dev a20")
        client.wait_until_succeeds("ip netns exec annex ping -c1 -W2 10.0.20.1")
        client.succeed("ip netns exec annex ping -c1 -W2 10.0.20.9")

    with subtest("Kubernetes and Talos require trust"):
        for port in [6443, 50000]:
            client.succeed(f"ip netns exec lab nc -lk {port} >/dev/null 2>&1 &")
            client.wait_until_succeeds(f"ip netns exec house nc -zw2 10.0.30.9 {port}")
            for ns in ["guest", "iot"]:
                client.fail(f"ip netns exec {ns} nc -zw1 10.0.30.9 {port}")

    with subtest("ESPHome is reachable only from trusted VLANs"):
        for port in [3232, 6053]:
            for ns, ip in [("lab", "10.0.30.9"), ("iot", "10.0.80.9")]:
                client.succeed(f"ip netns exec {ns} nc -lk {port} >/dev/null 2>&1 &")
                client.wait_until_succeeds(f"ip netns exec house nc -zw2 {ip} {port}")
                client.fail(f"ip netns exec guest nc -zw1 {ip} {port}")
            client.fail(f"ip netns exec iot nc -zw1 10.0.30.9 {port}")

    with subtest("IPv6 VIPs also require trust"):
        vip6 = "fdf6:d3fd:1748:55::32"
        for ns, tag, iface in [("guest", 70, "guest70"), ("house", 20, "v20"), ("lab", 30, "v30")]:
            prefix = f"fdf6:d3fd:1748:{tag}"
            client.succeed(f"ip -n {ns} -6 addr add {prefix}::9/64 dev {iface} nodad")
            if ns != "lab":
                client.succeed(f"ip -n {ns} -6 route add {vip6}/128 via {prefix}::1")
        client.succeed(f"ip -n lab -6 addr add {vip6}/128 dev v30 nodad")
        client.succeed("ip -n lab -6 route add fdf6:d3fd:1748::/48 via fdf6:d3fd:1748:30::1")
        router.succeed(f"ip -6 route add {vip6}/128 via fdf6:d3fd:1748:30::9")
        client.succeed("ip netns exec lab sh -c 'nc -6lk 8443 >/dev/null 2>&1 &'")
        client.wait_until_succeeds(f"ip netns exec house nc -6zw2 {vip6} 8443")
        client.fail(f"ip netns exec guest nc -6zw1 {vip6} 8443")

    with subtest("WireGuard admin and mostly reply-only sites"):
        # A temporary VM peer owns every test source so the firewall decides access.
        server_key = router.succeed("wg show wg0 public-key").strip()
        # Its UDP socket stays in lab, where towonel's agent forwards from.
        client.succeed("ip -n lab link add vpn type wireguard; ip -n lab link set vpn netns wan")
        client.succeed(f"wg genkey | ip netns exec wan wg set vpn private-key /dev/stdin peer {server_key} endpoint 10.0.30.1:51823 allowed-ips 10.0.0.0/8")
        test_key = client.succeed("ip netns exec wan wg show vpn public-key").strip()
        sites = ["192.168.8.9", "192.168.71.9"]
        sources = ["10.38.0.2", "10.38.0.3", "10.38.0.4", "10.38.0.5"] + sites
        allowed = ",".join(f"{ip}/32" for ip in sources)
        router.succeed(f"wg set wg0 peer {test_key} allowed-ips {allowed}")
        for ip in sources:
            client.succeed(f"ip -n wan addr add {ip}/32 dev vpn")
        client.succeed("ip -n wan link set vpn up; ip -n wan route add 10.0.0.0/8 dev vpn src 10.38.0.2")
        client.wait_until_succeeds("ip netns exec wan nc -zw2 10.38.0.1 22")
        client.succeed("ip netns exec wan nc -zw2 10.0.30.9 6443")
        client.succeed("ip netns exec wan nc -zw2 10.38.55.32 443")
        # Only Bambi and the VPS expose their tunnel address to trusted networks.
        for ip in ["10.38.0.3", "10.38.0.5"]:
            client.succeed(f"ip netns exec house ping -c1 -W2 {ip}")
        client.fail("ip netns exec house ping -c1 -W1 10.38.0.4")
        for ip in sites:
            for ns in ["house", "lab"]:
                client.succeed(f"ip netns exec {ns} ping -c1 -W2 {ip}")
            client.fail(f"ip netns exec guest ping -c1 -W1 {ip}")
        for ip in sources[1:]:
            client.fail(f"ip netns exec wan nc -s {ip} -zw1 10.38.55.32 443")
            client.fail(f"ip netns exec wan ping -I {ip} -c1 -W1 10.38.0.1")
        # Raphael syncs over its tunnel; Bambi doesn't run Syncthing.
        for ip in ["10.38.0.4", "192.168.71.9"]:
            client.succeed(f"ip netns exec wan nc -s {ip} -zw2 ${site.cluster.syncthing} 22000")
        for ip in ["10.38.0.3", "192.168.8.9"]:
            client.fail(f"ip netns exec wan nc -s {ip} -zw1 ${site.cluster.syncthing} 22000")

    with subtest("nothing listens on WAN"):
        # All at once: each blocked port costs the full 1s timeout.
        ports = "22 53 179 443 4000 4243 8043 8044 9100 9123 9153 9342 9374 9586 29811 29814"
        client.fail(f"ip netns exec wan sh -c 'for p in {ports}; do nc -zw1 203.0.113.1 $p && echo $p & done; wait' | grep .")
        # A dropped UDP probe looks the same as an ignored one, so record what gets past the firewall.
        router.succeed("nft 'add table inet probe; add set inet probe passed { type inet_proto . inet_service; flags dynamic; size 1024; }; add chain inet probe input { type filter hook input priority filter + 10; }; add rule inet probe input iifname wan ct state new meta l4proto { tcp, udp } add @passed { meta l4proto . th dport }'")
        udp_ports = set(router.succeed("ss -Hlun | awk '{print $4}' | grep -o '[0-9]*$'").split())
        assert {"53", "123", "${toString site.wireguard.port}"} <= udp_ports, udp_ports
        # Omada's discovery port and towonel's redirect have no listener here.
        udp_ports |= {"29810", "51823"}
        client.succeed(f"ip netns exec wan bash -c 'for p in {' '.join(udp_ports)}; do echo >/dev/udp/203.0.113.1/$p; done'")
        # DHCP replies are the only UDP allowed in. Sent last, so the rest has been handled once it shows up.
        client.execute("echo | ip netns exec wan nc -u -p 67 -w1 203.0.113.1 68")
        list_passed = "nft list set inet probe passed | grep -oE '(tcp|udp) \\. [0-9]+'"
        router.wait_until_succeeds(f"{list_passed} | grep -x 'udp . 68'", timeout=30)
        passed = router.succeed(list_passed).splitlines()
        assert passed == ["udp . 68"], f"reachable from WAN: {passed}"

    with subtest("dead smokeping pingers are restarted"):
        router.succeed("ip route add default via 203.0.113.2 dev wan; ip -6 route add default dev wan")
        router.wait_until_succeeds("systemctl start smokeping-watchdog; curl -s http://10.0.30.1:9374/metrics | grep 'requests_total.*1.1.1.1' | grep -v ' 0$'", timeout=120)
  '';
}
