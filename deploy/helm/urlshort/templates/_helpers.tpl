{{/* Labels for an object. Usage: {{ include "urlshort.labels" (dict "name" "postgres" "root" $) }} */}}
{{- define "urlshort.labels" -}}
app: {{ .name }}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/part-of: urlshort
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
{{- end }}
