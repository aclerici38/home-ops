# Ships the journal to the cluster's VictoriaLogs; blocky-ui reads the query log there.
{ lib, ... }:
let
  site = import ./site.nix;
  victoriaLogs =
    extra:
    {
      type = "http";
      uri = "http://${site.cluster.logs}:9428/insert/jsonline";
      request.headers.VL-Stream-Fields = "host,service";
      encoding.codec = "json";
      framing.method = "newline_delimited";
    }
    // extra;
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
        # The controller's alerts, events and audit logs (Logs > Setting > Advanced: 10.0.10.1:5514).
        omada_syslog = {
          type = "syslog";
          mode = "udp";
          address = "0.0.0.0:5514";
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

      # Device entries carry a [type:name:mac] tag. No _time: Omada stamps local time without a zone.
      transforms.omada = {
        type = "remap";
        inputs = [ "omada_syslog" ];
        source = ''
          msg = strip_whitespace(string(.message) ?? "")
          tag = parse_regex(msg, r'\[(?P<device_type>[^:\]]+):(?P<device>[^\]]+):(?P<device_mac>[0-9A-Fa-f-]{17})\]\s*(?P<msg>.*)') ?? {}
          msg = string(del(tag.msg)) ?? msg
          . = merge({
            "_msg": msg,
            "host": get_hostname!(),
            "service": "omada",
            "level": string(.severity) ?? "info",
          }, tag)
        '';
      };

      # Header, not query arg: the cluster netpol matches the bare path.
      sinks.victoria_logs = victoriaLogs {
        inputs = [ "shape" ];
        # The journal is the buffer: checkpoints only advance once VictoriaLogs has the batch.
        acknowledgements.enabled = true;
      };
      # UDP syslog can't be acknowledged.
      sinks.victoria_logs_omada = victoriaLogs {
        inputs = [ "omada" ];
        acknowledgements.enabled = false;
      };
    };
  };

  systemd.services.vector.serviceConfig = {
    # The module grants CAP_NET_BIND_SERVICE for listening sources; 5514 doesn't need it.
    AmbientCapabilities = lib.mkForce [ ];
    CapabilityBoundingSet = "";
    SystemCallFilter = [
      "@system-service"
      "~@privileged"
    ];
    SystemCallErrorNumber = "EPERM";
    IPAddressDeny = "any";
    # Omada sends to its own address over lo; nft drops 5514 from other interfaces.
    IPAddressAllow = [
      site.cluster.logs
      site.vlans.man.v4.router
    ];
    MemoryMax = "256M";
  };
}
