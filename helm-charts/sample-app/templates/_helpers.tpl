{{- define "sample-app.name" -}}
sample-app
{{- end -}}

{{- define "sample-app.labels" -}}
app.kubernetes.io/name: {{ include "sample-app.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "sample-app.selectorLabels" -}}
app.kubernetes.io/name: {{ include "sample-app.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "sample-app.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{ include "sample-app.name" . }}
{{- else -}}
default
{{- end -}}
{{- end -}}
