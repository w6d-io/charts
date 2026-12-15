{{- /*
E-mail helpers (global.email). auth.email.checksum reads only .Values.global, so it
also works inside the Kratos subchart's tpl of extraEnv:
  - name: AUTH_EMAIL_CHECKSUM
    value: '{{ include "auth.email.checksum" . }}'
*/ -}}

{{/* Active profile of global.email, as JSON (parent context). Fails on an unknown profile. */}}
{{- define "auth.email.profile" -}}
{{- $ge := .Values.global.email | default dict -}}
{{- $name := $ge.profile | default "" -}}
{{- $profiles := $ge.profiles | default dict -}}
{{- if not (hasKey $profiles $name) -}}
{{- fail (printf "global.email.profile %q is not in global.email.profiles (%s)" $name (keys $profiles | sortAlpha | join ", ")) -}}
{{- end -}}
{{- index $profiles $name | toJson -}}
{{- end -}}

{{/* ConfigMap name prefix of the courier templates (parent context). */}}
{{- define "auth.email.prefix" -}}
{{- .Values.authEmail.configMapPrefix | default (printf "%s-email" .Release.Name) -}}
{{- end -}}

{{/* Hash of global.email: an extraEnv entry with it rolls Kratos and the courier on a profile change. */}}
{{- define "auth.email.checksum" -}}
{{- (.Values.global.email | default dict) | toJson | sha256sum | trunc 16 -}}
{{- end -}}
