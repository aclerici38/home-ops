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
          keep = ["blocky", "kernel", "chronyd", "comin", "dnsmasq", "frr", "nftables", "sshd", "systemd-networkd"]
          if priority > 3 && !includes(keep, service) { abort }

          msg = string(.message) ?? ""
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

      # Header, not query arg: the cluster netpol matches the bare path.
      sinks.victoria_logs = {
        type = "http";
        inputs = [ "shape" ];
        uri = "http://${site.cluster.logs}:9428/insert/jsonline";
        request.headers.VL-Stream-Fields = "host,service";
        encoding.codec = "json";
        framing.method = "newline_delimited";
        # Rides out cluster maintenance; Vector's minimum size.
        buffer = {
          type = "disk";
          max_size = 268435488;
        };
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
    IPAddressAllow = site.cluster.logs;
    MemoryMax = "256M";
  };
}
