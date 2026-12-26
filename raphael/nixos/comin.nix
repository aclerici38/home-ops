{ inputs, pkgs, ... }:
{
  services.comin = {
    enable = true;
    package = inputs.comin.packages.${pkgs.stdenv.hostPlatform.system}.default;
    repositorySubdir = "raphael";
    remotes = [
      {
        name = "origin";
        url = "https://github.com/aclerici38/home-ops.git";
        poller.period = 3600;
        branches.main.name = "raphael-deploy";
      }
    ];
  };
}
