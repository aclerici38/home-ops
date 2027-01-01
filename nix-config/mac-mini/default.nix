{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  agent = pkgs.callPackage ./llmkube-metal-agent.nix { };
  user = "_llmkube";
  home = "/var/lib/llmkube";

  # Trades the Pocket ID client secret for a machine token, over ML-KEM or not at all
  getToken = pkgs.writeShellScript "llmkube-get-token" ''
    set -o pipefail
    ${lib.getExe pkgs.curl} -sSf --max-time 20 --curves X25519MLKEM768 \
      -d grant_type=client_credentials -d client_id=llmkube-mac-mini -d scope=access \
      --data-urlencode client_secret@${home}/client-secret \
      -d resource=https://kube.clerici.tech https://id.clerici.tech/api/oidc/token |
      ${lib.getExe pkgs.jq} '{
        apiVersion: "client.authentication.k8s.io/v1",
        kind: "ExecCredential",
        status: {token: .access_token, expirationTimestamp: (now + .expires_in - 60 | todate)}
      }'
  '';

  # Through the gateway, whose public certificate outlives cluster CA rotations
  kubeconfig = pkgs.writeText "llmkube-kubeconfig" ''
    apiVersion: v1
    kind: Config
    current-context: home
    clusters: [{name: home, cluster: {server: "https://kube.clerici.tech"}}]
    contexts: [{name: home, context: {cluster: home, user: pocket-id}}]
    users:
      - name: pocket-id
        user:
          exec:
            apiVersion: client.authentication.k8s.io/v1
            command: ${getToken}
            interactiveMode: Never
  '';
in
{
  imports = [
    inputs.comin.darwinModules.comin
    inputs.opnix.darwinModules.default
  ];

  # Rotated daily by kubernetes/apps/home/llmkube/app/mac-mini.yaml
  services.onepassword-secrets = {
    enable = true;
    secrets.llmkubeClientSecret = {
      reference = "op://kubernetes/llmkube-mac-mini/client_secret";
      path = "${home}/client-secret";
      owner = user;
      group = user;
    };
  };
  launchd.daemons.opnix-secrets.serviceConfig = {
    StartInterval = 3600;
    ThrottleInterval = 300;
  };
  # opnix takes ownership of its token file, so it gets a copy of home-manager's
  system.activationScripts.extraActivation.text = ''
    install -m 600 /Users/anthony/.config/opnix/token /etc/opnix-token || true
  '';

  users = {
    knownUsers = [ user ];
    knownGroups = [ user ];
    users.${user} = {
      uid = 540;
      gid = 540;
      inherit home;
      shell = "/usr/bin/false";
      description = "LLMKube metal-agent";
    };
    groups.${user} = {
      gid = 540;
      description = "LLMKube metal-agent";
    };
  };

  # createhomedir can't handle a home behind the /var symlink (ELOOP)
  system.activationScripts.postActivation.text = ''
    mkdir -p ${home}
    chown -R ${user}:${user} ${home}
    chmod 700 ${home}
  '';

  # A daemon, not the LaunchAgent `llmkube metal join` installs: agents wait for
  # a GUI login, and lose local network access with every new binary (TN3179).
  launchd.daemons.llmkube-metal-agent = {
    command = lib.escapeShellArgs [
      (lib.getExe agent)
      "--kubeconfig"
      "${kubeconfig}"
      "--namespace"
      "llmkube"
      "--metal-node"
      "mac-mini"
      "--log-level"
      "info"
      "--llama-server"
      (lib.getExe' pkgs.llama-cpp "llama-server")
      # Auto-detection prefers VPN addresses; keep in sync with the
      # llmkube-metal CiliumNetworkPolicy
      "--host-ip"
      "10.0.40.140"
    ];
    serviceConfig = {
      Label = "com.llmkube.metal-agent";
      UserName = user;
      GroupName = user;
      EnvironmentVariables.HOME = home;
      WorkingDirectory = home;
      RunAtLoad = true;
      # Engines outlive the agent, and the next one adopts them
      KeepAlive = true;
      ThrottleInterval = 30;
      ProcessType = "Interactive";
      StandardOutPath = "${home}/metal-agent.log";
      StandardErrorPath = "${home}/metal-agent.log";
    };
  };

  services.comin = {
    enable = true;
    package = inputs.comin.packages.${pkgs.stdenv.hostPlatform.system}.default;
    hostname = "Anthonys-Mac-mini";
    repositorySubdir = "nix-config";
    remotes = [
      {
        name = "origin";
        url = "https://github.com/aclerici38/home-ops.git";
        poller.period = 3600;
        branches.main.name = "main";
      }
    ];
  };

  # comin activates unattended, and a cask upgrade can stop to ask for sudo
  homebrew.onActivation.upgrade = lib.mkForce false;

  power = {
    sleep.computer = "never";
    sleep.display = 10;
    restartAfterPowerFailure = true;
  };

  # FileVault holds every cold boot at the unlock screen, before launchd starts
  # anything. macOS 26 accepts the password over ssh there.
  services.openssh.enable = true;

  # Update by hand with `fdesetup authrestart`, which skips that screen once
  system.defaults.SoftwareUpdate.AutomaticallyInstallMacOSUpdates = false;
}
