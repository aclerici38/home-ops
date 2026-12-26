{
  description = "Home edge router";
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    # Only for blocky and omada: stable rarely gets their releases backported.
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    disko.url = "github:nix-community/disko/v1.13.0";
    disko.inputs.nixpkgs.follows = "nixpkgs";
    opnix.url = "github:brizzbuzz/opnix/v0.12.0";
    opnix.inputs.nixpkgs.follows = "nixpkgs";
    deploy-rs.url = "github:serokell/deploy-rs";
    deploy-rs.inputs.nixpkgs.follows = "nixpkgs";
    comin.url = "github:nlewo/comin/v0.15.0";
    comin.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    {
      self,
      nixpkgs,
      nixpkgs-unstable,
      disko,
      opnix,
      deploy-rs,
      comin,
      ...
    }:
    let
      system = "x86_64-linux";
      pkgs-unstable = import nixpkgs-unstable {
        inherit system;
        config.allowUnfreePredicate =
          pkg:
          builtins.elem (nixpkgs.lib.getName pkg) [
            "omada-software-controller"
            "mongodb-ce"
          ];
      };
    in
    {
      nixosConfigurations.router = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit comin pkgs-unstable; };
        modules = [
          disko.nixosModules.disko
          opnix.nixosModules.default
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

      # No deployChecks: they compile deploy-rs from source on every run for a break-glass path.
      checks.${system}.network = import ./test.nix {
        pkgs = nixpkgs.legacyPackages.${system};
        inherit
          disko
          opnix
          comin
          pkgs-unstable
          ;
      };
    };
}
