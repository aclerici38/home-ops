let
  ports = {
    wan.PermanentMACAddress = "60:be:b4:1f:c3:9d";
    trunk.PermanentMACAddress = "60:be:b4:1f:c3:9f";
  };
in
{
  boot.initrd.availableKernelModules = [
    "nvme"
    "xhci_pci"
    "usbhid"
    "sd_mod"
    "usb_storage"
    "ahci"
  ];
  hardware.cpu.intel.updateMicrocode = true;
  hardware.enableRedistributableFirmware = true;

  # watchdog0 is intel_oc_wdt. Reboots the box if systemd hangs.
  systemd.settings.Manager.RuntimeWatchdogSec = "30s";

  systemd.network.links = {
    "10-wan" = {
      matchConfig = ports.wan;
      linkConfig.Name = "wan";
    };
    "10-trunk" = {
      matchConfig = ports.trunk;
      linkConfig.Name = "trunk";
    };
  };
  assertions = [
    {
      assertion = ports.wan != ports.trunk;
      message = "WAN and trunk must match different interfaces";
    }
  ];

  disko.devices.disk.router = {
    type = "disk";
    device = "/dev/disk/by-id/nvme-SAMSUNG_MZVL4256HBJD-00BH1_S6B6NU0WB66833";
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          type = "EF00";
          size = "1G";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
          };
        };
        root = {
          size = "100%";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/";
          };
        };
      };
    };
  };
  services.fstrim.enable = true;
}
