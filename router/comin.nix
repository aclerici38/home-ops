# Pull-based deploys. CI fast-forwards router-deploy to main only after the
# Nix workflow, including the VM network test, passes on that commit
# (.github/workflows/router-deploy.yaml).
#
# To try a change first, push it on top of router-deploy as `testing-router`:
# comin runs `switch-to-configuration test`, so a reboot (or the watchdog)
# returns to the last generation from router-deploy.
{ comin, pkgs, ... }:
{
  services.comin = {
    enable = true;
    # Not the overlay from the comin docs: runNixOSTest (test.nix) rejects nixpkgs.overlays.
    package = comin.packages.${pkgs.stdenv.hostPlatform.system}.default;
    repositorySubdir = "router";
    remotes = [
      {
        name = "origin";
        url = "https://github.com/aclerici38/home-ops.git";
        # Each poll downloads the repo's whole ref list (~320 KB).
        poller.period = 300;
        branches.main.name = "router-deploy";
      }
    ];
    # Scraped from the lab VLAN; firewall.nft admits it via metrics_ports.
    # Not listen_address: the VLAN may not be up when comin starts.
    exporter.port = 4243;
    # `comin status`, suspend and confirm without sudo, for admins only.
    grpc.unix_socket_group = "wheel";
  };
}
