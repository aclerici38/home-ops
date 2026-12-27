{{/* Takes one normalized target: {name, kind, replicas}. */}}
{{- define "resources.nfs.gateSpec" -}}
scaleTargetRef:
  apiVersion: apps/v1
  kind: {{ .kind }}
  name: {{ .name }}
minReplicas: 0
maxReplicas: {{ .replicas }}
metrics:
  - type: External
    external:
      metric:
        name: nfs_available
      target:
        # nfs_available is 0|1, so desired = ceil(1 / (1/replicas)) = replicas, or 0.
        type: AverageValue
        averageValue: {{ printf "%dm" (div 1000 (int .replicas)) | quote }}
behavior:
  scaleDown:
    stabilizationWindowSeconds: 0
  scaleUp:
    # Let nfs-server settle before remounting.
    stabilizationWindowSeconds: 60
{{- end -}}

{{/* Takes (list root key path). Mount options come from the nodes' /etc/nfsmount.conf. */}}
{{- define "resources.nfs.pvSpec" -}}
{{- $root := index . 0 -}}
{{- $name := printf "%s-nfs-%s" (include "resources.app" $root) (index . 1) -}}
accessModes:
  - ReadWriteMany
capacity:
  storage: 1Ti
claimRef:
  apiVersion: v1
  kind: PersistentVolumeClaim
  name: {{ $name }}
  namespace: {{ include "resources.ns" $root }}
nfs:
  # bonds, by IP: the kubelet can't see the nodes' /etc/hosts
  server: {{ dig "server" "10.0.30.25" $root.Values.nfs }}
  path: {{ index . 2 }}
persistentVolumeReclaimPolicy: Retain
storageClassName: ""
{{- end -}}

{{/* Takes the volume name. */}}
{{- define "resources.nfs.pvcSpec" -}}
accessModes:
  - ReadWriteMany
resources:
  requests:
    storage: 1Ti
storageClassName: ""
volumeName: {{ . }}
{{- end -}}
