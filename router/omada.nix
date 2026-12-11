# Set in the controller UI: Access Config hostname 10.0.10.1, daily settings-only Auto Backup at 03:00.
{
  config,
  lib,
  pkgs,
  pkgs-unstable,
  ...
}:
let
  site = import ./site.nix;
  package = pkgs-unstable.omada-software-controller;

  # Omada serves /** from <eap.home>/data/static/ before falling back to the jars. Unpacked, a
  # request is a file read instead of inflating the entry out of a 190 MB jar on every hit.
  # The two jars' static/ trees don't overlap.
  staticFiles =
    pkgs.runCommand "omada-static-${package.version}" { nativeBuildInputs = [ pkgs.unzip ]; }
      ''
        mkdir $out
        for jar in ${package}/lib/omada-web-${package.version}-local.jar ${package}/lib/omada-web-independent-${package.version}-local.jar; do
          unzip -q "$jar" 'static/*' -d unpacked
        done
        cp -r unpacked/static/. $out/
      '';
  autoBackups = "${config.services.omada.dataDir}/data/autobackup";

  secrets = [
    "versity-access-key"
    "versity-secret-key"
    "kopia-omada-password"
  ];
  secretPath = field: config.services.onepassword-secrets.secretPaths.${lib.toCamelCase field};

  # Own prefix and password in kopiur's bucket; versity's backup covers it.
  repository = lib.escapeShellArgs [
    "s3"
    "--endpoint=s3.clerici.tech"
    "--region=us-east-1"
    "--bucket=kopiur"
    "--prefix=router/"
    "--override-hostname=router"
    "--override-username=omada"
  ];

  hardening = {
    NoNewPrivileges = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    PrivateTmp = true;
    PrivateDevices = true;
    ProtectKernelTunables = true;
    ProtectKernelModules = true;
    ProtectKernelLogs = true;
    ProtectControlGroups = true;
    ProtectClock = true;
    ProtectHostname = true;
    RestrictNamespaces = true;
    RestrictRealtime = true;
    RestrictSUIDSGID = true;
    LockPersonality = true;
    SystemCallArchitectures = "native";
    SystemCallFilter = [ "@system-service" ];
    SystemCallErrorNumber = "EPERM";
  };
in
{
  services.omada = {
    enable = true;
    inherit package;
  };

  systemd.services.omada = {
    # control.sh hardcodes JAVA_OPTS.
    environment.JAVA_TOOL_OPTIONS = "-Xmx1536m";
    # mongod would take ~3.3 GB of cache. The controller rewrites this file, so reapply each start.
    preStart = ''
      cp -r --update=none ${package}/defaults/properties/. properties/
      chmod -R u+w properties
      sed -i -E '/^eap\.mongod\.args=/{/wiredTigerCacheSizeGB/!s/$/ --wiredTigerCacheSizeGB 0.25/}' properties/omada.properties

      # Link the unpacked assets in, dropping links from an older version first. Files Omada
      # writes there itself (downloaded device icons) are real files and win over the jar's.
      mkdir -p data/static
      find data/static -lname '/nix/store/*' -delete
      cp -rs --update=none ${staticFiles}/. data/static/
    '';
    # No MemoryDenyWriteExecute: the JIT needs it.
    serviceConfig = hardening // {
      CapabilityBoundingSet = "";
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
        "AF_NETLINK"
      ];
      MemoryHigh = "2560M";
      MemoryMax = "3G";
      OOMScoreAdjust = 500;
    };
  };

  services.onepassword-secrets.secrets = lib.genAttrs' secrets (
    field:
    lib.nameValuePair (lib.toCamelCase field) {
      reference = "op://router/router/${field}";
      mode = "0400";
    }
  );

  systemd.services.kopia-omada = {
    after = [ "opnix-secrets.service" ];
    path = [ pkgs.kopia ];
    environment = {
      KOPIA_CONFIG_PATH = "/var/lib/kopia-omada/repository.config";
      KOPIA_CACHE_DIRECTORY = "/var/cache/kopia-omada";
      KOPIA_LOG_DIR = "/var/log/kopia-omada";
      KOPIA_CHECK_FOR_UPDATES = "false";
    };
    script = ''
      export KOPIA_PASSWORD="$(< "$CREDENTIALS_DIRECTORY/kopia-omada-password")"
      export AWS_ACCESS_KEY_ID="$(< "$CREDENTIALS_DIRECTORY/versity-access-key")"
      export AWS_SECRET_ACCESS_KEY="$(< "$CREDENTIALS_DIRECTORY/versity-secret-key")"

      kopia repository status >/dev/null 2>&1 ||
        kopia repository connect ${repository} ||
        kopia repository create ${repository}
      kopia policy set ${autoBackups} --keep-latest=14 --keep-daily=30 --keep-weekly=12 --keep-monthly=12
      kopia snapshot create ${autoBackups}
    '';
    serviceConfig = hardening // {
      Type = "oneshot";
      # Read the controller's files, nothing else.
      CapabilityBoundingSet = [ "CAP_DAC_READ_SEARCH" ];
      LoadCredential = map (field: "${field}:${secretPath field}") secrets;
      StateDirectory = "kopia-omada";
      CacheDirectory = "kopia-omada";
      LogsDirectory = "kopia-omada";
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
      ];
      # blocky and versity only.
      IPAddressDeny = "any";
      IPAddressAllow = [
        "localhost"
        site.cluster.vips.v4
      ];
    };
  };

  systemd.timers.kopia-omada = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "04:00";
      Persistent = true;
      RandomizedDelaySec = "15m";
    };
  };

  environment.systemPackages = [ pkgs.kopia ];
}
