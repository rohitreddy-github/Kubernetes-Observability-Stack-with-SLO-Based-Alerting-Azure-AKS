{{/* Labels for an object. Usage: {{ include "urlshort.labels" (dict "name" "postgres" "root" $) }} */}}
{{- define "urlshort.labels" -}}
app: {{ .name }}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/part-of: urlshort
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
{{- end }}

{{/* Runbook link for an alert. Each alert has a section in docs/runbook.md whose heading is
     the alert name, so GitHub's link anchor is the name in lower case. */}}
{{- define "urlshort.runbook" -}}
runbook_url: "{{ .root.Values.monitoring.runbookBaseUrl }}#{{ .alert | lower }}"
{{- end }}
