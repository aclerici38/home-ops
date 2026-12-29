# SSH logins with Pocket ID (`opkssh login`), imported by every NixOS host. The
# static keys must keep working: Pocket ID runs behind the router.
{ pkgs, ... }:
let
  issuer = "https://id.clerici.tech";
in
{
  users.users.anthony.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKqgluvCmCmTP872eVF1gSq4nUozATZPwjVT4BlnuVtM anthony"
    # In 1Password as homelab-admin-ssh, used by `mise run ssh:admin`
    "ssh-mldsa44-ed25519 AAAAE3NzaC1tbGRzYTQ0LWVkMjU1MTkAAAVAi9AYYYJ468mGoP4q5zxfC9AfUSKY97QCxG9SDIJGlVwdT+6V7CyJHAAIWH+PYBGFPRtFmG6wDfjPVb2nzsu7bi5SnqGU6SnsCAmcC6rgUHY66GLVy+N2okEDYlqT2UAp3q+Pm5Dlr8NQFv/HrOJVxpUGSU4Gz43TRfQhyKH4gYgP1o7AlINg3U7KADomcmzzxvItXVuGm3i3yK01EvECJ8OfevZ1V/z5A2ChqRdZh3DHAj+EK7TA0ahvLJ+C3OGt8C7FxLpJguCPfqJ30ljTWO0QpvK3fSY37pzdBIl6qVXmyWIpwpcBs92MVAKdkVlT/WoI/9tiO57h6HcVf0A257NWrH/sIgmCPx8brsNNa/3UqOHyXuq0EmLm5gwMtdBshzW0mlro3apD5nBPb/Rt3dcdDxvXI6B75Vty1N8Z3XXR70WsgedDCv2qpNibh39cwymaxbnrCUG6q41ZKdHk9QQFeFu4G+BK+/cbcNbD/uRMniVqC7WywndKT1MLFw9rdDoV8SdJL5RTLm0zguyorfxxcKB8KHUc19E2YsCyOLh+H7EGSG1C7k7EuTRnvDVc3yzCsLkT6rSp7bCt5+v4CUsU71rOK1Ai6ZkzUPARsRnV9ADn4C/tOXYUsc/FsXFd0FtDtBWcCjLBo8G1bjeXVKTaXxbs1ktaj9vQ2ZgmKRmCHqWN2GJoAug47DWud1+I2fGE8Pe140znQWyj80763sb0/hDSjtgaeT4H5c/3Reje9VJ2Frt3HjQZISExTpAwODObWRXB/R5nm72oZETHjlHfl1Dh8pkwAd623e0hPmhFNgGnZDpRdBpI1nwYLxfujIGgRawllMJzaVJL20AzV620VGV5tCrXegBvfH0GwveXU+QGxucD2yiVwZQUDCA7NYqHKckX8mCGr9CxaZH04wUl64rhQ1e/oZpMsfYw5KO0sL0kjtqXPOmLJvPagd8pUL8LM/wEzop+V2s/CqYOZAeMqTcevN+R4syA/E3kjWN1Ah9l92BXG26UkWqvyekvbSVql/psBOwcfv9dp10hZb51/6H0o9+dC1ysnXtJBniX30Eud5CCAcbNwNJdScI+aGdjcWRylvWUWwMxpRaN0ej6LwTKffaFe1b8G0bjmw9RtkcCaCzUsjVU9Y+A8ZGnYMi62t0NdJaOz6V5/U0uSEPOs2iHS+R5CI/ceULqGSLArkoEXPCUk9R6qHYgAfpqnQbS/AdwFnlS6IUWPJ6OOwXq+Wqc2BOJVptBlDbzt3wnVdQUglyw5KqoRvo/0++06fa4Qa+Ej1q/tkXxjozhHEjyhWmgzEyTl0UWcyJeQo13i22Px2uxkFdQwp2wPGi3FPvmTNaEuabdjsAqIqR6sONhus1ug1tbSGaZ2Rs1OzLsyL+F+jv25+HmrANkMStlm7o4rSFSHS1/yt0OLmF4KRA48OBDCslAzeGbkdFPrugxVA95zvYLilPQ3jaDhWvt3vt6jKCYuplvzLcP5Ximdo2GMYFnZYNzklZntTh4hTjgRI73EQ3wdnuEoyfvThcvOAYmfUa0OzVQ7WttL3pIvmEgh0pzk2EOVeaxhI9Gd91Cu390Q0gnI/1/LTIcoNVnmHAfsoUeZJDfPVH65uod7zae8hJ/ncrUWNNtMXevSDkhdGiugqrTDAvPNbZikAkFdSBJfFVb3lVcdMrjDbvGLF/3s+SZ4C7pPQl/YEqKvh7vLGyJ/m+/giXOIxGXQgTxMSP4CNlqORvGg5UWlJ8MeABn/HpRnrVArMQb5/vEzhk5SfN1Y9Exuh2mERIm4XcT homelab admin"
  ];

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
      dontUnpack = true;
      installPhase = "install -Dm755 $src $out/bin/opkssh";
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
}
