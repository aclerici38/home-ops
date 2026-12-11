"""Extract the router's secrets from an OPNsense config.xml, as JSON for `sops encrypt`.

    python3 router/import-opnsense.py config.xml | sops encrypt ... > secrets.json

stdout carries the secrets and must go straight into sops:
  wg-private-key       the WireGuard server's private key
  wg-psk-<peer>        each peer's preshared key; <peer> is its OPNsense name, lowercased
  reservations         dnsmasq host-record= and dhcp-host= lines

stderr lists the public facts (peer keys and addresses, the admin alias) to compare
against site.nix, which holds them in plain text.
"""

import json
import sys
from ipaddress import ip_address
from xml.etree import ElementTree


def fail(message):
    sys.exit(f"import-opnsense: {message}")


def note(message):
    print(message, file=sys.stderr)


def wireguard_secrets(root):
    servers = root.findall("OPNsense/wireguard/server/servers/server[enabled='1']")
    if len(servers) != 1:
        fail(f"expected one enabled WireGuard server, found {len(servers)}")
    server = servers[0]

    private_key = server.findtext("privkey")
    if not private_key:
        fail("WireGuard server has no private key")
    secrets = {"wg-private-key": private_key}
    note(f"server: address {server.findtext('tunneladdress')}, mtu {server.findtext('mtu') or 'default'}")

    wanted = set(server.findtext("peers").split(","))
    for peer in root.findall("OPNsense/wireguard/client/clients/client[enabled='1']"):
        if peer.get("uuid") not in wanted:
            continue
        name = peer.findtext("name").lower()
        for field in ("pubkey", "psk", "tunneladdress"):
            if not peer.findtext(field):
                fail(f"WireGuard peer {name} has no {field}")
        secrets[f"wg-psk-{name}"] = peer.findtext("psk")
        note(f"peer {name}: publicKey {peer.findtext('pubkey')}, allowedIPs {peer.findtext('tunneladdress')}")
        wanted.remove(peer.get("uuid"))

    if wanted:
        fail(f"{len(wanted)} WireGuard peer(s) the server uses are missing or disabled")
    return secrets


def reservations(root):
    """dnsmasq lines, plus a name -> address map for resolving aliases."""
    lines, addresses = [], {}
    for entry in root.findall("dnsmasq/hosts"):
        host, domain, ip = (entry.findtext(key) for key in ("host", "domain", "ip"))
        fqdn = f"{host}.{domain}"
        addresses[fqdn] = ip
        lines.append(f"host-record={fqdn},{ip}")
        if macs := entry.findtext("hwaddr"):
            client_id = entry.findtext("client_id")
            fields = [macs, *([f"id:{client_id}"] if client_id else []), ip, host]
            lines.append("dhcp-host=" + ",".join(fields))
    return lines, addresses


def report_admins(root, addresses):
    alias = root.find("OPNsense/Firewall/Alias/aliases/alias[name='ANT_IPS']/content")
    if alias is None:
        return
    for item in alias.text.splitlines():
        note(f"admin: {ip_address(addresses.get(item, item))}  ({item})")


def main():
    if len(sys.argv) != 2:
        fail("usage: import-opnsense.py CONFIG.XML")
    if sys.stdout.isatty():
        fail("pipe stdout straight into sops encrypt: it contains VPN keys")

    root = ElementTree.parse(sys.argv[1]).getroot()
    secrets = wireguard_secrets(root)
    lines, addresses = reservations(root)
    secrets["reservations"] = "\n".join(lines) + "\n"
    report_admins(root, addresses)
    json.dump(secrets, sys.stdout)


main()
