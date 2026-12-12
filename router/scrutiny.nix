# Starosdev fork, to match the hub. Not services.scrutiny.collector: it has
# no hardening.
#
# The fork's static release binary. Renovate bumps both values from the
# release's SHA256SUMS.txt.
{ config, pkgs, ... }:
let
  version = "v1.80.8";
  sha256 = "8536312c92bfaf52bfdf617553886e9ecf4667f502256b1800e89515e43601b8";

  collector = pkgs.stdenvNoCC.mkDerivation {
    pname = "scrutiny-collector";
    version = pkgs.lib.removePrefix "v" version;

    src = pkgs.fetchurl {
      url = "https://github.com/Starosdev/scrutiny/releases/download/${version}/scrutiny-collector-metrics-linux-amd64";
      inherit sha256;
    };
    dontUnpack = true;

    nativeBuildInputs = [ pkgs.makeWrapper ];
    installPhase = ''
      install -Dm755 $src $out/bin/scrutiny-collector-metrics
      wrapProgram $out/bin/scrutiny-collector-metrics \
        --prefix PATH : ${pkgs.lib.makeBinPath [ pkgs.smartmontools ]}
    '';

    meta.mainProgram = "scrutiny-collector-metrics";
  };
in
{
  # The collector only reads results. Same schedule as home/raphael.
  services.smartd = {
    enable = true;
    autodetect = false;
    notifications.wall.enable = false;
    devices = [
      {
        inherit (config.disko.devices.disk.router) device;
        options = "-s (S/../(08|16|22)/./00|L/../03/./02)";
      }
    ];
  };

  systemd.timers.scrutiny = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "hourly";
      Persistent = true;
      RandomizedDelaySec = "5m";
    };
  };
  systemd.services.scrutiny = {
    environment = {
      COLLECTOR_HOST_ID = "router";
      COLLECTOR_API_ENDPOINT = "https://scrutiny.clerici.tech";
    };
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.lib.getExe collector} run";

      DevicePolicy = "closed";
      DeviceAllow = [
        "char-nvme r"
        "block-blkext r"
      ];
      CapabilityBoundingSet = [
        "CAP_SYS_ADMIN"
        "CAP_SYS_RAWIO"
      ];
      NoNewPrivileges = true;

      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      ProtectClock = true;
      ProtectHostname = true;
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
      ];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = [
        "@system-service"
        "~@privileged"
      ];
      SystemCallErrorNumber = "EPERM";
    };
  };
}
