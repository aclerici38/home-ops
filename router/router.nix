{ config, lib, ... }:
let
  site = import ./site.nix;
  vlans = lib.attrValues site.vlans;
in
{
  imports = [
    ./base.nix
    ./hardware.nix
    ./network.nix
    ./firewall.nix
    ./wireguard.nix
    ./dns.nix
    ./bgp.nix
    ./scrutiny.nix
    ./omada.nix
    ./monitoring.nix
    ./logging.nix
    ./serial.nix
    ./comin.nix
    ../nix-config/opkssh.nix
  ];

  # Token provisioned by hand. Fetched files persist, so an offline boot uses the last ones.
  services.onepassword-secrets = {
    enable = true;
    tokenFile = "/var/lib/router/opnix-token";
  };
  systemd.services.opnix-secrets = {
    # The router resolves through blocky.
    after = [ "blocky.service" ];
    # Don't hold up dnsmasq when the WAN is down.
    serviceConfig.TimeoutStartSec = "30s";
  };

  services.chrony = {
    enable = true;
    servers = config.networking.timeServers ++ [
      "time.apple.com"
      # Bootstrap by IP when a bad clock prevents DoH.
      "162.159.200.1" # time.cloudflare.com
      "162.159.200.123"
    ];
    extraConfig = lib.concatMapStrings (subnet: "allow ${subnet}\n") (
      map (v: v.v4.subnet) vlans
      ++ map (v: v.ula.subnet) (lib.filter (v: v.ipv6) vlans)
      ++ [
        site.wireguard.subnet
        "::1" # Redirected NTP from IPv6 GUAs (firewall.nft).
      ]
    );
  };

}
