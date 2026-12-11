{ config, lib, ... }:
let
  site = import ./site.nix;
  vlans = lib.attrValues site.vlans;
in
{
  imports = [
    ./network.nix
    ./firewall.nix
    ./wireguard.nix
    ./dns.nix
    ./bgp.nix
    ./scrutiny.nix
    ./monitoring.nix
    ./comin.nix
  ];

  # Provisioned by hand, outside git.
  sops = {
    defaultSopsFile = "/var/lib/router/secrets.json";
    defaultSopsFormat = "json";
    validateSopsFiles = false;
    age.keyFile = "/var/lib/router/age.key";
    age.sshKeyPaths = [ ];
    gnupg.sshKeyPaths = [ ];
  };

  services.chrony = {
    enable = true;
    # By IP: with a bad clock, DoH fails and so does resolving the pool.
    servers = config.networking.timeServers ++ [
      "162.159.200.1" # time.cloudflare.com
      "162.159.200.123"
    ];
    extraConfig = lib.concatMapStrings (subnet: "allow ${subnet}\n") (
      map (v: v.v4.subnet) vlans
      ++ map (v: v.ula.subnet) (lib.filter (v: v.ipv6) vlans)
      ++ [ site.wireguard.subnet ]
    );
  };

}
