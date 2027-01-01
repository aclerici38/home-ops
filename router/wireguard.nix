# networkd reads the keys only when creating wg0. After rotating one:
#   systemctl restart opnix-secrets && networkctl delete wg0 && networkctl reload
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (import ./site.nix) wireguard;
  # 1Password field names; opnix wants camelCase secret names.
  fields = [ "wg-private-key" ] ++ map (peer: "wg-psk-${peer}") (lib.attrNames wireguard.peers);
  path = field: config.services.onepassword-secrets.secretPaths.${lib.toCamelCase field};
in
{
  services.onepassword-secrets.secrets = lib.genAttrs' fields (
    field:
    lib.nameValuePair (lib.toCamelCase field) {
      reference = "op://router/router/${field}";
      owner = "systemd-network";
      mode = "0400";
    }
  );
  # Creates wg0 if the keys were missing at boot (first boot).
  systemd.services.opnix-secrets.postStart = "networkctl reload";

  systemd.network.netdevs."30-wg0" = {
    netdevConfig = {
      Kind = "wireguard";
      Name = "wg0";
      MTUBytes = toString wireguard.mtu;
    };
    wireguardConfig = {
      PrivateKeyFile = path "wg-private-key";
      ListenPort = wireguard.port;
      # Default is no routes for AllowedIPs.
      RouteTable = "main";
    };
    wireguardPeers = lib.mapAttrsToList (
      name: peer:
      {
        PublicKey = peer.publicKey;
        PresharedKeyFile = path "wg-psk-${name}";
        AllowedIPs = peer.allowedIPs;
      }
      // lib.optionalAttrs peer.site { PersistentKeepalive = 25; }
      // lib.optionalAttrs (peer ? endpoint) { Endpoint = peer.endpoint; }
    ) wireguard.peers;
  };

  environment.systemPackages = [ pkgs.wireguard-tools ];

  systemd.network.networks."30-wg0" = {
    matchConfig.Name = "wg0";
    address = [ "${wireguard.router}/24" ];
  };
}
