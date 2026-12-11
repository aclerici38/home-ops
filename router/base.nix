# Boot, Nix, admin user and SSH.
{ pkgs, ... }:
{
  system.stateVersion = "26.11";
  networking.hostName = "router";

  boot.loader.systemd-boot = {
    enable = true;
    configurationLimit = 6;
  };
  boot.loader.efi.canTouchEfiVariables = true;

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };

  users.users.anthony = {
    isNormalUser = true;
    # Console and sudo password, provisioned at install like the opnix token.
    hashedPasswordFile = "/var/lib/router/console-password.hash";
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKqgluvCmCmTP872eVF1gSq4nUozATZPwjVT4BlnuVtM anthony"
    ];
  };
  services.openssh = {
    enable = true;
    openFirewall = false;
    settings = {
      AllowUsers = [ "anthony" ];
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      KexAlgorithms = [ "mlkem768x25519-sha256" ];
    };
  };

  networking.useDHCP = false;
  systemd.network.enable = true;

  environment.systemPackages = with pkgs; [
    ethtool
    pciutils
    smartmontools
    tcpdump
  ];
  services.journald.settings.Journal.SystemMaxUse = "128M";
}
