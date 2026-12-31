{ lib, ... }:
let
  # Physical ports 1-4. The trunk ports are bridged as `lan` (network.nix), so a cable works in any of them.
  ports = {
    wan = "60:be:b4:1f:c3:9c";
    trunk2 = "60:be:b4:1f:c3:9d";
    trunk3 = "60:be:b4:1f:c3:9e";
    trunk = "60:be:b4:1f:c3:9f";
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

  systemd.network.links = lib.mapAttrs' (
    name: mac:
    lib.nameValuePair "10-${name}" {
      matchConfig.PermanentMACAddress = mac;
      linkConfig = {
        Name = name;
        # igc defaults to 256; the wan queue overflowed (rx_fifo_errors) under bursts.
        RxBufferSize = 1024;
        TxBufferSize = 1024;
      };
    }
  ) ports;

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

  # Lets cgroups (Omada) page out cold anon memory instead of hitting MemoryMax.
  zramSwap.enable = true;
}
