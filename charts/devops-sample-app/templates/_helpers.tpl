{{- define "app.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "app.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else if contains (include "app.name" .) .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name (include "app.name" .) | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}

{{/* Nhãn chung, không có instance: tài nguyên theo thành phần ghép thêm selectorLabels (đã có instance) */}}
{{- define "app.commonLabels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
app.kubernetes.io/part-of: {{ include "app.name" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "app.labels" -}}
{{ include "app.commonLabels" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/* Selector theo thành phần: include "app.selectorLabels" (dict "ctx" . "component" "backend") */}}
{{- define "app.selectorLabels" -}}
app.kubernetes.io/name: {{ .component }}
app.kubernetes.io/instance: {{ .ctx.Release.Name }}
{{- end }}

{{/* requireImageTag=true (prod): bắt buộc truyền tag, không lặng lẽ dùng appVersion */}}
{{- define "app.image" -}}
{{- $tag := .image.tag }}
{{- if and (not $tag) .requireTag }}
{{- fail (printf "Thiếu tag cho image %s: truyền --set <component>.image.tag=<sha12>" .image.repository) }}
{{- end }}
{{- printf "%s:%s" .image.repository (default .ctx.Chart.AppVersion $tag) }}
{{- end }}

{{- define "app.dbHost" -}}
{{- if .Values.postgresql.enabled }}
{{- printf "%s-db" (include "app.fullname" .) }}
{{- else }}
{{- required "externalDatabase.host bắt buộc khi postgresql.enabled=false" .Values.externalDatabase.host }}
{{- end }}
{{- end }}

{{- define "app.dbPort" -}}
{{- if .Values.postgresql.enabled }}5432{{ else }}{{ .Values.externalDatabase.port }}{{ end }}
{{- end }}

{{- define "app.dbSecretName" -}}
{{- default (printf "%s-db" (include "app.fullname" .)) .Values.database.existingSecret }}
{{- end }}

{{- define "app.podSecurityContext" -}}
runAsNonRoot: true
runAsUser: {{ .uid }}
seccompProfile: { type: RuntimeDefault }
{{- end }}

{{- define "app.containerSecurityContext" -}}
allowPrivilegeEscalation: false
capabilities: { drop: ["ALL"] }
{{- end }}

{{/* Rải pod đều theo node khi topologySpread=true */}}
{{- define "app.scheduling" -}}
{{- with .values.nodeSelector }}
nodeSelector: {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .values.tolerations }}
tolerations: {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .values.affinity }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- if .values.topologySpread }}
topologySpreadConstraints:
  - maxSkew: 1
    topologyKey: kubernetes.io/hostname
    whenUnsatisfiable: ScheduleAnyway
    labelSelector:
      matchLabels: {{- include "app.selectorLabels" (dict "ctx" .ctx "component" .component) | nindent 8 }}
{{- end }}
{{- end }}
