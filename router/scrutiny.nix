# Starosdev fork, to match the hub. Not services.scrutiny.collector: that also
# enables smartd and has no hardening.
{ pkgs, ... }:
let
  collector = pkgs.scrutiny-collector.overrideAttrs (
    finalAttrs: _: {
      version = "1.80.6";
      src = pkgs.fetchFromGitHub {
        owner = "Starosdev";
        repo = "scrutiny";
        tag = "v${finalAttrs.version}";
        hash = "sha256-XU343pwGUmud1+7grMgs3NYAca+xz3h/jX+/zInEW4s=";
      };
      vendorHash = "sha256-/6ZRLc/JdNVAYMek87au39IzfSDrtGzoIompknpzF34=";
    }
  );
in
{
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
