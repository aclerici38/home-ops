{
  lib,
  pkgs,
  ...
}:
{
  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.configurationLimit = 10;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "nvme"
    "usb_storage"
    "sd_mod"
    "usbhid"
  ];
  hardware.enableRedistributableFirmware = true;
  hardware.cpu.intel.updateMicrocode = true;

  # miroir loopfile backend: losetup needs the loop module present.
  boot.kernelModules = [ "loop" ];

  networking.hostName = "raphael";
  time.timeZone = "America/Los_Angeles";
  networking.useDHCP = true;
  # Fallback, so blocky's image can be pulled while blocky is down.
  networking.resolvconf.extraConfig = "append_nameservers='1.1.1.1'";
  # vps.clerici.tech. k3s and opkssh fetch Pocket ID's keys, and home's split DNS
  # returns a VIP that raphael can't reach.
  networking.hosts."192.9.147.24" = [ "id.clerici.tech" ];

  users.users.anthony = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    # Console and sudo password, only read when the user is created. Provisioned at
    # install; change it with passwd.
    hashedPasswordFile = "/var/lib/raphael/console-password.hash";
  };
  services.openssh.enable = true;
  services.openssh.settings = {
    PasswordAuthentication = false;
    PermitRootLogin = "no";
    AllowUsers = [ "anthony" ];
    KexAlgorithms = [ "mlkem768x25519-sha256" ];
  };
  services.sshguard.enable = true;

  documentation.enable = false;

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  nix.gc = {
    automatic = true;
    dates = "monthly";
    options = "--delete-older-than 60d";
  };
  nix.optimise = {
    automatic = true;
    dates = [ "weekly" ];
  };
  systemd.tmpfiles.rules = [
    "d /data 0755 root root -"
    "d /data/media 0775 1000 1000 -"
  ];

  boot.tmp.useTmpfs = true;
  services.fstrim.enable = true;
  services.thermald.enable = true;
  # Short at 00:00 on the 8th/16th/22nd, long at 02:00 on the 3rd (same as home).
  services.smartd = {
    enable = true;
    autodetect = false;
    notifications.wall.enable = false;
    devices = [
      {
        device = "/dev/disk/by-id/nvme-WD_Green_SN350_2TB_25227R800703";
        options = "-s (S/../(08|16|22)/./00|L/../03/./02)";
      }
    ];
  };

  services.journald =
    let
      journalSettings = {
        Storage = "volatile";
        RuntimeMaxUse = "256M";
      };
    in
    if lib.versionAtLeast lib.version "26.11" then
      { settings.Journal = journalSettings; }
    else
      { extraConfig = lib.generators.toKeyValue { } journalSettings; };
  zramSwap.enable = true;

  boot.kernel.sysctl = {
    "vm.dirty_writeback_centisecs" = 1500;
    "vm.dirty_expire_centisecs" = 6000;
    "vm.swappiness" = 180;
  };

  services.cockpit = {
    enable = true;
    port = 9091;
    settings.WebService = {
      Origins = lib.mkForce "https://cockpit.raphael.living";
      ProtocolHeader = "X-Forwarded-Proto";
      AllowUnencrypted = true;
    };
  };

  hardware.bluetooth.enable = true;
  # Suspected cause of the UB500 hanging; btusb overrides a udev power/control rule
  boot.extraModprobeConfig = "options btusb enable_autosuspend=n";
  hardware.graphics = {
    enable = true;
    extraPackages = with pkgs; [
      intel-media-driver
      vpl-gpu-rt
    ];
  };

  networking.firewall = {
    # TODO: prob want this enabled
    enable = false;
    allowedTCPPorts = [
      22
      80
      443
      8123
      9091
      22000
    ];
    allowedUDPPorts = [
      5353
      21027
      22000
    ];
  };

  system.stateVersion = "26.05";
}
