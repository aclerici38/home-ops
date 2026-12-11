{{/* Identity on the shared cluster — each feeds two or more documents. */}}
{{- define "resources.cnpg.ident" -}}
{{- $app := include "resources.app" . -}}
{{- $c := .Values.cnpg -}}
{{- range $k := list "mode" "mtls" "instances" }}
{{- if hasKey $c $k }}{{ fail (printf "cnpg.%s was removed (role %s): cnpg only attaches to the shared cluster, always over mTLS" $k $app) }}{{ end }}
{{- end }}
{{- $cnpgNs := dig "clusterNamespace" "cloudnative-pg" $c -}}
{{- $session := eq (dig "poolMode" "transaction" $c) "session" -}}
{{- $cluster := dig "cluster" "postgres" $c -}}
{{- /* Session-scoped apps use the session pooler, everyone else transaction. */}}
{{- $pooler := printf "%s-pooler-mtls%s-rw" $cluster ($session | ternary "-session" "") }}
readOnly: {{ dig "readOnly" false $c }}
cluster: {{ $cluster }}
namespace: {{ $cnpgNs }}
database: {{ dig "database" $app $c }}
role: {{ $app }}
pooler: {{ $pooler }}
host: {{ printf "%s.%s.svc.cluster.local" $pooler $cnpgNs }}
{{- end -}}

{{- define "resources.cnpg.roleSpec" -}}
{{- $i := fromYaml (include "resources.cnpg.ident" .) -}}
cluster:
  name: {{ $i.cluster }}
name: {{ $i.role }}
ensure: present
login: true
databaseRoleReclaimPolicy: retain
{{- /* No password at all; cert_apps is what the mTLS poolers may act for. */}}
{{- $in := list "cert_apps" }}
{{- /* Readers: SELECT everywhere, fenced to one database by pg_hba. */}}
{{- if $i.readOnly }}{{ $in = append $in "pg_read_all_data" }}{{ end }}
password:
  mode: setNull
inRoles:
  {{- toYaml $in | nindent 2 }}
{{- end -}}

{{- define "resources.cnpg.databaseSpec" -}}
{{- $i := fromYaml (include "resources.cnpg.ident" .) -}}
name: {{ $i.database }}
owner: {{ $i.role }}
cluster:
  name: {{ $i.cluster }}
databaseReclaimPolicy: retain
{{- /* CNPG 1.31 only closes databases it creates; this closes existing ones too. */}}
permissions:
  connect:
    - name: cnpg_metrics_exporter
      type: grant
    {{- range dig "readers" list .Values.cnpg }}
    - name: {{ .name }}
      type: grant
    {{- end }}
    - name: public
      type: revoke
{{- end -}}

{{- define "resources.cnpg.networkPolicySpec" -}}
{{- $i := fromYaml (include "resources.cnpg.ident" .) -}}
{{- /* A named knob, not a spec override: mergeSpec would add labels, never drop the default. */}}
{{- $labels := dig "podLabels" (dict "app.kubernetes.io/instance" (include "resources.app" .)) .Values.cnpg -}}
endpointSelector:
  matchLabels:
    {{- toYaml $labels | nindent 4 }}
enableDefaultDeny:
  ingress: false
  egress: false
egress:
  - toEndpoints:
      - matchLabels:
          k8s:io.kubernetes.pod.namespace: {{ $i.namespace }}
          cnpg.io/poolerName: {{ $i.pooler }}
    toPorts:
      - ports:
          - {port: "5432", protocol: TCP}
{{- end -}}

{{- /* Where apps mount the client cert Secret (tls.crt, tls.key, ca.crt). */}}
{{- define "resources.cnpg.certDir" -}}/var/run/secrets/postgresql{{- end -}}

{{- /* Name of the client cert Certificate and the Secret it writes. */}}
{{- define "resources.cnpg.certName" -}}{{ include "resources.app" . }}-postgres-cert{{- end -}}

{{/* Client cert for the mTLS pooler, CN = the role the pooler acts for.
     Renewal rewrites the Secret, which reloader watches, so the app is rolled:
     many drivers read sslcert/sslkey once and pin the PEM for the life of the
     process, and would otherwise keep presenting the expired cert. The renewal
     window keeps those restarts at night. */}}
{{- define "resources.cnpg.certificateSpec" -}}
{{- $i := fromYaml (include "resources.cnpg.ident" .) -}}
secretName: {{ include "resources.cnpg.certName" . }}
commonName: {{ $i.role }}
usages:
  - client auth
  - digital signature
duration: 160h
renewBefore: 72h
renewal:
  # Unset policy is rejected by the controller, not defaulted
  policy: RenewBefore
  windows:
    - cron: "30 4 * * *"
      timezone: America/Los_Angeles
      windowDuration: 1h
privateKey:
  algorithm: ECDSA
  size: 384
  encoding: PKCS8
  rotationPolicy: Always
issuerRef:
  group: cert-manager.io
  kind: ClusterIssuer
  name: postgres-mtls
{{- end -}}

{{- /* Connection settings: nothing secret, so a ConfigMap. */}}
{{- define "resources.cnpg.configData" -}}
{{- $i := fromYaml (include "resources.cnpg.ident" .) -}}
{{- $dir := include "resources.cnpg.certDir" . -}}
{{- $tls := printf "sslmode=verify-full&sslcert=%s/tls.crt&sslkey=%s/tls.key&sslrootcert=%s/ca.crt" $dir $dir $dir -}}
user: {{ $i.role }}
username: {{ $i.role }}
dbname: {{ $i.database }}
host: {{ $i.host | quote }}
port: "5432"
sslmode: verify-full
sslcert: {{ $dir }}/tls.crt
sslkey: {{ $dir }}/tls.key
sslrootcert: {{ $dir }}/ca.crt
uri: {{ printf "postgresql://%s@%s:5432/%s?%s" $i.role $i.host $i.database $tls | quote }}
{{- /* Npgsql (.NET) connection-string form of the same settings. */}}
npgsql: {{ printf "Host=%s;Port=5432;Database=%s;Username=%s;SSL Mode=VerifyFull;Root Certificate=%s/ca.crt;SSL Certificate=%s/tls.crt;SSL Key=%s/tls.key" $i.host $i.database $i.role $dir $dir $dir | quote }}
{{- end -}}
