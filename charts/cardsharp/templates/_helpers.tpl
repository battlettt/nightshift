{{- define "cardsharp.labels" -}}
app.kubernetes.io/part-of: cardsharp
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
{{- end }}

{{- define "cardsharp.selector" -}}
app.kubernetes.io/name: cardsharp
app.kubernetes.io/component: {{ . }}
{{- end }}

{{/* Shared env for every service. */}}
{{- define "cardsharp.env" -}}
- name: CARDSHARP_BROKERS
  value: {{ .Values.kafka.brokers | quote }}
- name: CARDSHARP_PARTITIONS
  value: {{ .Values.kafka.partitions | quote }}
- name: CARDSHARP_REPLICATION
  value: {{ .Values.kafka.replication | quote }}
- name: POD_NAME
  valueFrom: { fieldRef: { fieldPath: metadata.name } }
{{- if .Values.tracing.endpoint }}
- name: OTEL_EXPORTER_OTLP_ENDPOINT
  value: {{ .Values.tracing.endpoint | quote }}
- name: OTEL_EXPORTER_OTLP_INSECURE
  value: "true"
{{- end }}
{{- end }}

{{/* Locked-down container: distroless image, no root, no writes, no caps. */}}
{{- define "cardsharp.securityContext" -}}
securityContext:
  runAsNonRoot: true
  runAsUser: 65532
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: true
  capabilities: { drop: [ALL] }
  seccompProfile: { type: RuntimeDefault }
{{- end }}

{{- define "cardsharp.probes" -}}
readinessProbe:
  httpGet: { path: /readyz, port: ops }
  periodSeconds: 5
  failureThreshold: 3
livenessProbe:
  httpGet: { path: /healthz, port: ops }
  periodSeconds: 10
  failureThreshold: 6
{{- end }}

{{- define "cardsharp.image" -}}
image: "{{ .Values.image.repository }}:{{ .Values.image.tag }}"
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{- end }}
