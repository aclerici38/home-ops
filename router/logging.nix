# Ships the journal to the cluster's VictoriaLogs; blocky-ui reads the query log there.
{ lib, ... }:
let
  site = import ./site.nix;
in
{
  # blocky-ui queries the query log's fields.
  services.blocky.settings.log.format = "json";

  services.vector = {
    enable = true;
    journaldAccess = true;
    settings = {
      sources = {
        journal.type = "journald";
        blocky = {
          type = "journald";
          journal_namespace = "blocky";
        };
      };

      # Other units ship only at err and above. nft fields: `| unpack_logfmt` at query time.
      transforms.shape = {
        type = "remap";
        inputs = [
          "journal"
          "blocky"
        ];
        source = ''
          service = if ._TRANSPORT == "kernel" { "kernel" } else {
            replace(string(._SYSTEMD_UNIT) ?? string(.SYSLOG_IDENTIFIER) ?? "unknown", r'\.service$', "")
          }
          priority = to_int(.PRIORITY) ?? 6
          msg = string(.message) ?? ""
          # Vector logs to stderr, so journald tags its warnings and errors as info.
          if service == "vector" {
            lvl = parse_regex(msg, r'^\S+\s+(?P<l>ERROR|WARN)\s') ?? {}
            if lvl.l == "ERROR" { priority = 3 } else if lvl.l == "WARN" { priority = 4 }
          }
          keep = ["blocky", "kernel", "chronyd", "comin", "dnsmasq", "frr", "nftables", "socat-printer", "socat-thread", "sshd", "systemd-networkd", "vector"]
          if priority > 3 && !includes(keep, service) { abort }

          entry = {}
          if service == "blocky" {
            entry = object(parse_json(msg) ?? null) ?? {}
            msg = string(del(entry.msg)) ?? msg
            del(entry.time)
          }
          . = merge({
            "_time": .timestamp,
            "_msg": msg,
            "host": .host,
            "service": service,
            "level": to_syslog_level(priority) ?? "info",
          }, entry)
        '';
      };

      sinks.victoria_logs = {
        type = "http";
        inputs = [ "shape" ];
        uri = "https://vlagent.clerici.tech:9429/insert/jsonline";
        request.headers.VL-Stream-Fields = "host,service";
        encoding.codec = "json";
        framing.method = "newline_delimited";
        # The journal is the buffer: checkpoints only advance once vlagent has the batch.
        acknowledgements.enabled = true;
      };
    };
  };

  systemd.services.vector.serviceConfig = {
    # The module grants CAP_NET_BIND_SERVICE for listening sources; none here.
    AmbientCapabilities = lib.mkForce [ ];
    CapabilityBoundingSet = "";
    SystemCallFilter = [
      "@system-service"
      "~@privileged"
    ];
    SystemCallErrorNumber = "EPERM";
    IPAddressDeny = "any";
    # localhost is DNS
    IPAddressAllow = [
      "localhost"
      site.cluster.vlagent
    ];
    MemoryMax = "256M";
  };
}
