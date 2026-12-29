{{- /* Own YAML line so the renovate regex manager sees a bare quoted tag. */ -}}
{{- define "resources.dragonfly.image" -}}
# renovate: datasource=docker depName=ghcr.io/dragonflydb/dragonfly
tag: "v2.2.1@sha256:5fb33b152ccf54d304e1914cb6b94e0a18f06a70140762f50ed51a63de49c858"
{{- end -}}

{{- define "resources.dragonfly.spec" -}}
{{- /* Appended to args below; a merge would replace the whole list. */ -}}
{{- $extraArgs := dig "extraArgs" list .Values.dragonfly -}}
{{- $db := printf "%s-dragonfly-db" (include "resources.app" .) -}}
{{- $image := printf "ghcr.io/dragonflydb/dragonfly:%s" (include "resources.dragonfly.image" . | fromYaml).tag }}
image: {{ $image }}
replicas: 3
env:
  - name: MAX_MEMORY
    valueFrom:
      resourceFieldRef:
        resource: limits.memory
        divisor: 1Mi
  - {name: OPENSSL_CONF, value: /etc/openssl/server.cnf}
additionalVolumes:
  - name: openssl
    configMap: {name: {{ $db }}-openssl}
additionalVolumeMounts:
  - {name: openssl, mountPath: /etc/openssl}
tlsSecretRef:
  name: {{ $db }}-tls
authentication:
  {{- if eq (include "resources.dragonfly.auth" .) "mtls" }}
  clientCaCertSecret: {name: {{ $db }}-tls, key: ca.crt}
  {{- else }}
  passwordFromSecret: {name: {{ $db }}-auth, key: password}
  {{- end }}
args:
  {{- concat (list
        "--maxmemory=$(MAX_MEMORY)Mi"
        "--dbnum=1"
        "--dbfilename="
        "--proactor_threads=4"
        "--version_check=false"
        "--cluster_mode=emulated"
        "--lock_on_hashtags") $extraArgs | toYaml | nindent 2 }}
resources:
  requests: {cpu: 100m}
  limits: {memory: 1Gi}
podSecurityContext:
  runAsNonRoot: true
  runAsUser: 1000
  runAsGroup: 1000
  fsGroup: 1000
  seccompProfile:
    type: RuntimeDefault
containerSecurityContext: &containerSecurity
  allowPrivilegeEscalation: false
  capabilities:
    drop: ["ALL"]
additionalContainers:
  # Reloads renewed certs; the operator reverts reloader's patches
  - name: tls-reload
    image: {{ $image }}
    command: [sh, -c]
    args:
      - |
        trap exit TERM
        while sleep 3600 & wait $!; do redis-cli -p 9999 config set tls true; done
    resources:
      requests: {cpu: 1m}
      limits: {memory: 32Mi}
    securityContext: *containerSecurity
{{- end -}}

{{- define "resources.dragonfly.auth" -}}
{{- $auth := dig "auth" "mtls" .Values.dragonfly -}}
{{- if not (has $auth (list "mtls" "password")) }}{{ fail (printf "dragonfly.auth must be mtls or password, got %s" $auth) }}{{ end }}
{{- $auth -}}
{{- end -}}

{{- define "resources.dragonfly.caSpec" -}}
{{- $ca := printf "%s-dragonfly-db-ca" (include "resources.app" .) -}}
isCA: true
commonName: {{ $ca }}
secretName: {{ $ca }}
usages: [cert sign, crl sign]
duration: 87600h
privateKey:
  algorithm: MLDSA
  size: 87
  # Same key across renewals, so existing certs keep verifying
  rotationPolicy: Never
issuerRef: {name: {{ $ca }}-selfsigned}
{{- end -}}

{{- define "resources.dragonfly.leafSpec" -}}
{{ include "resources.certRenewal" . }}
privateKey: {algorithm: MLDSA, size: 87, rotationPolicy: Always}
issuerRef: {name: {{ include "resources.app" . }}-dragonfly-db-ca}
{{- end -}}

{{- define "resources.dragonfly.passwordSecretSpec" -}}
{{- $db := printf "%s-dragonfly-db" (include "resources.app" .) -}}
# Dragonfly only reads the password at startup
refreshPolicy: CreatedOnce
target:
  template:
    data:
      password: {{ `"{{ .password }}"` }}
      url: {{ printf "rediss://:{{ .password }}@%s:6379" $db | quote }}
dataFrom:
  - sourceRef:
      generatorRef:
        apiVersion: generators.external-secrets.io/v1alpha1
        kind: Password
        name: {{ $db }}
{{- end -}}

{{- define "resources.dragonfly.opensslConf" -}}
openssl_conf = init
[init]
ssl_conf = ssl
[ssl]
system_default = tls
[tls]
{{- end -}}

{{- define "resources.dragonfly.podLabels" -}}
{{- toYaml (dig "podLabels" (dict "app.kubernetes.io/instance" (include "resources.app" .)) .Values.dragonfly) -}}
{{- end -}}

{{- /* Clients on 6379; the operator and replicas only ever use the admin port. */}}
{{- define "resources.dragonfly.networkPolicySpec" -}}
{{- $db := printf "%s-dragonfly-db" (include "resources.app" .) -}}
endpointSelector:
  matchLabels:
    app: {{ $db }}
ingress:
  - fromEndpoints:
      - matchLabels:
          {{- include "resources.dragonfly.podLabels" . | nindent 10 }}
    toPorts:
      - ports:
          - {port: "6379", protocol: TCP}
  - fromEndpoints:
      - matchLabels:
          app: {{ $db }}
      - matchLabels:
          k8s:io.kubernetes.pod.namespace: dragonfly-operator
          app.kubernetes.io/name: dragonfly-operator
    toPorts:
      - ports:
          - {port: "9999", protocol: TCP}
egress:
  - toEndpoints:
      - matchLabels:
          app: {{ $db }}
    toPorts:
      - ports:
          - {port: "9999", protocol: TCP}
{{- end -}}

{{- /* Allow-only, like <app>-postgres: the app's own policy decides enforcement. */}}
{{- define "resources.dragonfly.clientNetworkPolicySpec" -}}
endpointSelector:
  matchLabels:
    {{- include "resources.dragonfly.podLabels" . | nindent 4 }}
enableDefaultDeny:
  ingress: false
  egress: false
egress:
  - toEndpoints:
      - matchLabels:
          app: {{ include "resources.app" . }}-dragonfly-db
    toPorts:
      - ports:
          - {port: "6379", protocol: TCP}
{{- end -}}
