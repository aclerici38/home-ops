{{/* Release name minus a trailing "-resources", unless .Values.app overrides. */}}
{{- define "resources.app" -}}
{{- default (.Release.Name | trimSuffix "-resources") .Values.app -}}
{{- end -}}

{{- define "resources.ns" -}}
{{- .Release.Namespace -}}
{{- end -}}

{{/* Deep-merge an override dict onto a base spec authored as YAML.
     Lists replace wholesale — append/prepend cases stay named knobs. */}}
{{- define "resources.mergeSpec" -}}
{{- toYaml (mergeOverwrite (fromYaml (index . 0)) (deepCopy (index . 1))) -}}
{{- end -}}

{{/* Short-lived certs, renewed at night because reloader restarts the clients. */}}
{{- define "resources.certRenewal" -}}
duration: 160h
renewBefore: 72h
renewal:
  # Unset policy is rejected by the controller, not defaulted
  policy: RenewBefore
  windows:
    - cron: "30 4 * * *"
      timezone: America/Los_Angeles
      windowDuration: 1h
{{- end -}}
