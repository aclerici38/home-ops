# Home router installation

Build on the MacBook with an x86-64 Linux builder. Install on the **separate UEFI router**. The Samsung appeared over USB on the Mac as `MZVL4256HBJD-00B`, 256,060,514,304 bytes. First boot assumes a single internal NVMe at `/dev/nvme0n1`, WAN on port 1 and the trunk on port 3. There is no fallback router.

## What runs where

| Location                                                   | Responsibility                                                                                                                                                                                                                                                                                          |
| ---------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [Site facts](router/site.nix)                              | The one place to change a VLAN, BGP peer, WireGuard peer or admin address. Every module below derives its settings from it.                                                                                                                                                                             |
| [router-base](router/base.nix)                             | Bootable recovery system with console login, key-only SSH and one wired management address. [hardware.nix](router/hardware.nix) holds the disk layout (GPT, 1 GiB FAT32 EFI, ext4 root) and port naming.                                                                                                |
| [Network](router/network.nix) · [DNS/DHCP](router/dns.nix) | WAN DHCPv4/DHCPv6, native LAN plus VLANs 10–80, seven delegated IPv6 /64s and stable ULAs. Dnsmasq supplies DHCP and home records. Blocky serves client DNS with encrypted public upstreams and forwards only cluster-owned zones to the cluster resolver. Local DNS works independently of Kubernetes. |
| [Router services](router/router.nix)                       | [FRR](router/bgp.nix) accepts Cilium LoadBalancer host routes in the configured pools and exports none. [WireGuard](router/wireguard.nix) (networkd) serves remote and site-to-site peers. Chrony, node exporter and the [SSD collector](router/scrutiny.nix) supply time and telemetry.                |
| Kubernetes                                                 | Omada, Scrutiny hub, Cilium workload policies and ingress stay here. Public HTTPS enters through the VPS and Towonel. Direct home-WAN TCP/UDP 443 stays closed. [Envoy gateway](kubernetes/apps/home/envoy-gateway/config/external.yaml) · [Towonel](kubernetes/apps/home/towonel/agent/)               |

The [flake lock](router/flake.lock) pins NixOS 26.11 stable, supported through June 30, 2027. The December 10 build resolves Linux 6.18.67, OpenSSH 10.6p2, FRR 10.7.1, Dnsmasq 2.93 and Blocky 0.38.0. The collector matches the Starosdev hub at 1.80.6. Keep the original `system.stateVersion` on upgrades. [Release announcement](https://discourse.nixos.org/t/nixos-26-11-released/81616)

## Access policy

The [firewall](router/firewall.nft) defaults to dropping input and forwarded traffic on both IP families. [firewall.nix](router/firewall.nix) generates its interface, admin and peer sets from `site.nix`, so it has no runtime inputs. WAN permits lease acquisition, necessary ICMP and the WireGuard listener. Router SSH requires an admin key and a permitted source. The offline recovery client is `10.0.0.2/24` on the native LAN. Anti-spoofing checks precede routed access. Review these retained permissions first when tightening the policy:

- **Kubernetes.** Local clients, including guest and IoT, can reach TCP/UDP services in `10.38.55.0/24` and `fdf6:d3fd:1748:55::/64`. Cilium policies must cover each exposed workload. Check a real VIP, IPv4 and IPv6, from each relevant VLAN, including a service that should reject that client. Cilium policy does not cover ordinary LAN devices. [BGP](kubernetes/apps/home/cilium/networking/bgp.yaml) · [Address pools](kubernetes/apps/home/cilium/networking/loadbalancerippool.yaml)
- **Devices.** Keep trusted home, lab, cottage and VPN access, camera/IoT ports and the two site routes. Every network gets router DNS and NTP, and NTP to the internet, which OPNsense's MANDATORY_PORTS also allowed. VLANs marked `forceDns` (native LAN, man, security, guest, IoT) have IPv4 queries to any other resolver answered by blocky; IPv6 DNS to other resolvers and DoT/DoQ (853) are refused, because an IPv6 query arrives from the ISP-assigned GUA and blocky could not apply that VLAN's blocklist. All IPv4 leaving WAN is masqueraded, and so is ULA-sourced IPv6. Native delegated IPv6 routes directly. Disabled OPNsense redirects, inactive security packages and the obsolete WAN-to-Envoy pass are omitted.
- **Deliberate changes.** The old WAN rule admitted WireGuard on 51820 while its server listened on 51823. The new listener uses **UDP 51820**. Lab clients using `10.0.30.1:51823` get a local redirect. Lab DHCP ends at `.199` because Cilium allocates from `.200`. DHCP and RAs advertise router DNS. Option 138 still points Omada clients to the controller. Confirm the switch’s native VLAN and 9000-byte MTU on the trunk and lab before connecting clients.

**Post-quantum scope.** Management SSH requires hybrid ML-KEM-768/X25519 key exchange. Verify the host-key fingerprint at the console and the negotiated KEX with a fresh `ssh -v` session. Each WireGuard peer retains a distinct symmetric PSK alongside WireGuard’s classical handshake. Rotate PSKs individually over verified hybrid SSH or offline and protect old XML backups. Use hybrid age recipients for router secrets. Client HTTPS, Towonel, DNS upstream TLS and signatures have separate cryptographic properties. [OpenSSH](https://www.openssh.org/pq.html) · [WireGuard](https://www.wireguard.com/protocol/) · [age](https://github.com/FiloSottile/age/releases/tag/v1.3.0)

## Prepare

1. Use a separate, verified **x86-64 NixOS installer USB**. The defaults in [hardware.nix](router/hardware.nix) select the first internal NVMe and match Intel `igc` interfaces by their initial Linux names, `eth1` for WAN and `eth3` for trunk. Linux probe order can differ from OPNsense numbering. Leave WAN disconnected until the roles are confirmed. Confirm the admin public key in [base.nix](router/base.nix).
2. Prepare two hybrid age identities with `age-keygen -pq -o FILE`. Keep the recovery identity offline, separate from the appliance identity. On a trusted machine, set `ROUTER_RECIPIENT` and `RECOVERY_RECIPIENT` to the **public** `age1pq1…` recipients. Run the following outside the checkout for the output file. The importer reads the old XML and emits only secrets: the WireGuard private key, one preshared key per peer (`wg-psk-<name>`) and the DHCP reservations. Plaintext goes directly to SOPS. On stderr it lists the public facts (peer keys, AllowedIPs, admin alias); check that they match `site.nix`. Keep both private identities and the recovered XML out of Git.

   ```sh
   set -o pipefail
   umask 077
   python3 router/import-opnsense.py ~/opnsense-recovery/recovered/config.xml |
     sops encrypt --age "$ROUTER_RECIPIENT,$RECOVERY_RECIPIENT" \
       --input-type json --output-type json /dev/stdin > ~/router-secrets.json
   ```

   Confirm both identities can independently decrypt to `/dev/null`. The encrypted file should list only your two hybrid recipients. Preserve the original SSD and an encrypted offline recovery copy.

3. Using the first-boot defaults, run these commands from the repo root on an x86-64 Linux builder. `path:./router` also works before staging new flake files. The outputs are the two system closures (the systems plus their dependencies) and the disk tool. This step builds files and checks policy. It leaves all disks alone.

   ```sh
   nix flake check path:./router --no-update-lock-file -L
   nix build path:./router#nixosConfigurations.router-base.config.system.build.toplevel -o result-base
   nix build path:./router#nixosConfigurations.router.config.system.build.toplevel -o result-router
   nix build path:./router#nixosConfigurations.router-base.config.system.build.destroyFormatMount -o result-layout
   ```

   For offline installation, save the output of `readlink -f result-base result-router result-layout` as three lines in `paths.txt`. Export their dependencies with `nix-store --export $(nix-store -qR $(cat paths.txt)) > router.nar` on the trusted Linux builder. Carry the archive and paths on separate writable media. Keep a copy of the configured flake for future rebuilds.

## Install on the appliance

1. Boot the installer in UEFI mode, mount the transfer media, and work in its directory as root. Run `nix-store --import < router.nar`, then `mapfile -t builds < paths.txt` in Bash. Run `lsblk -d -o NAME,MODEL,SIZE,TRAN` and confirm `nvme0n1` is the 256.1 GB Samsung before erasing it.
2. **Destructive step, only on the appliance.** Running `"${builds[2]}/bin/disko-destroy-format-mount"` erases the selected Samsung and mounts it under `/mnt`. Inspect `lsblk -f` and `findmnt -R /mnt`. Install the base with `nixos-install --system "${builds[0]}"`. Set the prompted local root password. Reboot. From the console run `passwd anthony` for local sudo. With WAN still disconnected, plug a laptop into the intended trunk port and check carrier on `trunk` with `ip -br link`. Verify SSH from the wired laptop at `10.0.0.2` to `anthony@10.0.0.1`. Use the same laptop cable to confirm carrier on `wan` at port 1. Record each confirmed port’s MAC with `ethtool -P INTERFACE` and the Samsung’s whole-disk link from `ls -l /dev/disk/by-id/`. Replace the temporary `OriginalName` matches in `hardware.nix` with `PermanentMACAddress` and rebuild before the next kernel update. If the names land on different jacks, correct the matches from the base console before attaching WAN.
3. From the base console, provision `/var/lib/router/` mode 0700 with root-owned `age.key` (appliance identity) and `secrets.json` (encrypted output), both mode 0600. Mount the transfer media again, import the archive and read `paths.txt` as above. Run `"${builds[1]}/bin/switch-to-configuration" test`. A reboot still selects the base generation. Verify the ruleset before attaching WAN.
4. After the checks below pass, make the candidate persistent with `nix-env --profile /nix/var/nix/profiles/system --set "${builds[1]}"` then `"${builds[1]}/bin/switch-to-configuration" boot`. Reboot and repeat service checks. Later updates are pulled by [comin](router/comin.nix) from the `router-deploy` branch, which [CI](.github/workflows/router-deploy.yaml) fast-forwards to main once the Nix workflow (build and VM network test) passes on a commit that changes `router/`. Check progress with `comin status`; pause with `comin suspend`. To try a change before merging, push it on top of `router-deploy` as `testing-router`: comin applies it with `switch-to-configuration test`, so a reboot returns to the last `router-deploy` generation. deploy-rs remains for break-glass pushes from a trusted VLAN, `nix run github:serokell/deploy-rs -- path:./router`. It prompts for the sudo password, and if the new generation cuts off SSH the router reverts itself after 30 seconds. comin replaces a deploy-rs generation with the next commit it deploys. Recovery is via a previous boot generation, or the installer and saved closure if the disk fails. Restore mutable DHCP leases and private identities separately. [NixOS manual](https://nixos.org/manual/nixos/stable/)

## Acceptance

| Check               | Pass condition                                                                                                                                                                                                                                                                                                                          |
| ------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Boot and firewall   | Cold boot with WAN and Kubernetes down. Console, authorized SSH, DHCP and home forward/reverse DNS work. Inspect `systemctl --failed`, `nft list ruleset` and `ss -lntup`. From WAN, SSH, DNS, metrics, BGP and direct HTTPS are closed.                                                                                                |
| Links and clients   | Confirm WAN lease, IPv6 default route and delegation at the ISP. Each active VLAN gets its expected gateway, lease, DNS and permitted access. Verify seven /64s, renewal, router advertisements, large transfers, guest isolation and VoIP source-port preservation. Check outstanding leases for conflicts with imported reservations. |
| Cluster and devices | Check `vtysh -c 'show bgp summary'`, FRR and kernel routes for a real VIP, and service reachability from a routed VLAN. Test cameras, IoT, Omada adoption, Towonel from outside the house and Cilium deny policies. Disconnect cluster DNS and recheck public and home names.                                                           |
| VPN and monitoring  | Verify handshakes for all three peers and return paths for both site subnets. Check Chrony, the `NODE_GATEWAY:9100` scrape, actual SMART access to the installed NVMe controller, fresh hub data and stale-collector alerting. Retire old OPNsense API panels after Linux metrics are visible.                                          |

Review lockfile updates weekly and expedite security fixes. Rebuild, run the [VM test](router/test.nix), and keep the last working generation until a reboot and service checks pass. Schedule the next stable release before 26.11 support ends.

## Migrating the running prototype

The prototype's `secrets.json` has `admins` and a wg-quick `wg0` file; this version needs `wg-private-key`, `wg-psk-anthony_macbook`, `wg-psk-bambi`, `wg-psk-raphael` and `reservations` (extra keys are ignored).

1. Re-run the importer and `sops encrypt` exactly as in Prepare, and install the result as `/var/lib/router/secrets.json` (0600, root).
2. Deploy. When wg-quick stops it deletes `wg0`; if networkd hasn't recreated it, run `networkctl reload`. Check `wg show` for all three handshakes.
3. Apply the CiliumBGPPeerConfig timer change (`kubernetes/apps/home/cilium/networking/bgp.yaml`). Either side can go first: BGP uses the lower hold time, and GoBGP (in Cilium) then sends keepalives at a third of it. Setting it in Cilium as well keeps the intent visible on both ends.
4. Hand deploys to comin: deploy this configuration once with deploy-rs, then let CI create `router-deploy` on the next main commit that passes the Nix workflow. Until the branch exists, comin's fetches fail (`RouterCominFetchFailing`). Confirm the first pull with `comin status` and `systemctl status comin`.
