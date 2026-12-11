# networkd reads the keys only when creating wg0. After rotating one:
#   networkctl delete wg0 && networkctl reload
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (import ./site.nix) wireguard;
  secret = {
    owner = "systemd-network";
    mode = "0400";
  };
  pskSecret = name: "wg-psk-${name}";
in
{
  sops.secrets = {
    wg-private-key = secret;
  }
  // lib.mapAttrs' (name: _: lib.nameValuePair (pskSecret name) secret) wireguard.peers;

  systemd.network.netdevs."30-wg0" = {
    netdevConfig = {
      Kind = "wireguard";
      Name = "wg0";
      MTUBytes = toString wireguard.mtu;
    };
    wireguardConfig = {
      PrivateKeyFile = config.sops.secrets.wg-private-key.path;
      ListenPort = wireguard.port;
      # Default is no routes for AllowedIPs.
      RouteTable = "main";
    };
    wireguardPeers = lib.mapAttrsToList (name: peer: {
      PublicKey = peer.publicKey;
      PresharedKeyFile = config.sops.secrets.${pskSecret name}.path;
      AllowedIPs = peer.allowedIPs;
      PersistentKeepalive = 25;
    }) wireguard.peers;
  };

  environment.systemPackages = [ pkgs.wireguard-tools ];

  systemd.network.networks."30-wg0" = {
    matchConfig.Name = "wg0";
    address = [ "${wireguard.router}/24" ];
  };
}
