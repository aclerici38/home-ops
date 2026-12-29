# SSH logins with Pocket ID (`opkssh login`), imported by every NixOS host. The
# static key must keep working: Pocket ID runs behind the router.
{ lib, pkgs, ... }:
let
  issuer = "https://id.clerici.tech";
in
{
  services.opkssh = {
    enable = true;
    package = pkgs.stdenvNoCC.mkDerivation rec {
      pname = "opkssh";
      version = "v0.21.0";
      sha256 = "bd85939607e5ce5be1fa9cd9e59d63ac3e4d86a6a8238beb4778d2e04f9e4d3e";
      src = pkgs.fetchurl {
        url = "https://github.com/openpubkey/opkssh/releases/download/${version}/opkssh-linux-amd64";
        inherit sha256;
      };
      nativeBuildInputs = [ pkgs.makeWrapper ];
      dontUnpack = true;
      # It calls `stat`, which isn't in the PATH sshd gives it
      installPhase = ''
        install -Dm755 $src $out/bin/opkssh
        wrapProgram $out/bin/opkssh --prefix PATH : ${lib.makeBinPath [ pkgs.coreutils ]}
      '';
      meta.mainProgram = "opkssh";
    };
    providers.pocket-id = {
      inherit issuer;
      clientId = "opkssh";
      lifetime = "12h";
    };
    authorizations = [
      {
        user = "anthony";
        principal = "oidc:groups:admin";
        inherit issuer;
      }
    ];
  };
  # The module still uses opksshuser, which newer versions refuse
  environment.etc."opk/providers".user = lib.mkForce "root";
  environment.etc."opk/auth_id".user = lib.mkForce "root";
}
