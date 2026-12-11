{
  description = "Home edge router";
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    # Only for blocky: stable rarely gets its releases backported.
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    disko.url = "github:nix-community/disko";
    disko.inputs.nixpkgs.follows = "nixpkgs";
    sops-nix.url = "github:Mic92/sops-nix";
    sops-nix.inputs.nixpkgs.follows = "nixpkgs";
    deploy-rs.url = "github:serokell/deploy-rs";
    deploy-rs.inputs.nixpkgs.follows = "nixpkgs";
    comin.url = "github:nlewo/comin";
    comin.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    {
      self,
      nixpkgs,
      nixpkgs-unstable,
      disko,
      sops-nix,
      deploy-rs,
      comin,
      ...
    }:
    let
      system = "x86_64-linux";
      pkgs-unstable = nixpkgs-unstable.legacyPackages.${system};
      host =
        modules:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit pkgs-unstable; };
          modules = [
            disko.nixosModules.disko
            ./base.nix
          ]
          ++ modules;
        };
    in
    {
      nixosConfigurations = {
        router-base = host [ ];
        router = host [
          sops-nix.nixosModules.sops
          comin.nixosModules.comin
          ./router.nix
        ];
      };

      # Break-glass only: comin (comin.nix) deploys from git. deploy-rs rolls
      # back on its own if the new generation breaks SSH.
      deploy.nodes.router = {
        hostname = "10.0.20.1";
        sshUser = "anthony";
        user = "root";
        interactiveSudo = true;
        profiles.system.path = deploy-rs.lib.${system}.activate.nixos self.nixosConfigurations.router;
      };

      checks.${system} = deploy-rs.lib.${system}.deployChecks self.deploy // {
        network = import ./test.nix {
          pkgs = nixpkgs.legacyPackages.${system};
          inherit
            disko
            sops-nix
            comin
            pkgs-unstable
            ;
        };
      };
    };
}
