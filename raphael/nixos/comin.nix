{ inputs, pkgs, ... }:
{
  services.comin = {
    enable = true;
    package = inputs.comin.packages.${pkgs.stdenv.hostPlatform.system}.default;
    repositorySubdir = "raphael";
    # The RV's Wi-Fi is slow, and a timeout discards unfinished downloads, so the
    # default 30 minutes can loop forever on a large path like linux-firmware.
    evalTimeout = 6 * 60 * 60;
    buildTimeout = 24 * 60 * 60;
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
