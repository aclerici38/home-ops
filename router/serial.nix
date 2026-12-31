# USB serial devices over TCP, for the cluster's office OTBR and OctoPrint.
# The device opens per connection, so the printer can be off.
{ lib, pkgs, ... }:
let
  # TCP_USER_TIMEOUT (6:18) drops dead clients; keepalive never fires on a busy stream.
  serial = port: device: {
    wantedBy = [ "multi-user.target" ];
    restartIfChanged = false; # would abort a print
    serviceConfig = {
      ExecStart = "${lib.getExe pkgs.socat} -dd TCP-LISTEN:${port},fork,max-children=1,nodelay,keepalive,keepidle=10,keepintvl=10,setsockopt-int=6:18:30000 GOPEN:/dev/serial/by-id/${device}";
      DynamicUser = true;
      SupplementaryGroups = "dialout";
      Restart = "always";
    };
  };
in
{
  # Not b460800/b115200: with NixOS's glibc they set the speed to 0.
  systemd.services = {
    socat-thread = serial "7638" "usb-Itead_Sonoff_Zigbee_3.0_USB_Dongle_Plus_V2_d4f0088f4c1fef119b9450d0639e525b-if00-port0,rawer,ispeed=460800,ospeed=460800";
    # hupcl drops DTR on disconnect like a native close
    socat-printer = serial "7639" "usb-1a86_USB_Serial-if00-port0,rawer,ispeed=115200,ospeed=115200,clocal=1,hupcl=1";
  };
}
