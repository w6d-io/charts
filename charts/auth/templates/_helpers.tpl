{{/*
Expand the name of the chart.
*/}}
{{- define "auth.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "auth.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "auth.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "auth.labels" -}}
helm.sh/chart: {{ include "auth.chart" . }}
{{ include "auth.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "auth.selectorLabels" -}}
app.kubernetes.io/name: {{ include "auth.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Access rules ConfigMap name
*/}}
{{- define "auth.accessRules.configMapName" -}}
{{- if .Values.oathkeeper.externalAccessRulesConfigMap -}}
{{- .Values.oathkeeper.externalAccessRulesConfigMap }}
{{- else -}}
{{- printf "%s-access-rules" (include "auth.fullname" .) }}
{{- end -}}
{{- end }}

{{/*
Vault annotations for Banzai Cloud vault injector
*/}}
{{- define "auth.vaultAnnotations" -}}
{{- if .Values.global.vault.enabled -}}
vault.security.banzaicloud.io/vault-addr: {{ .Values.global.vault.address | quote }}
vault.security.banzaicloud.io/vault-role: {{ .Values.global.vault.role | quote }}
vault.security.banzaicloud.io/vault-skip-verify: "true"
{{- if .Values.global.vault.envFromPath }}
vault.security.banzaicloud.io/vault-env-from-path: {{ .Values.global.vault.envFromPath | quote }}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
OPA AuthZ Proxy fullname
*/}}
{{- define "auth.opaAuthzProxy.fullname" -}}
{{- printf "%s-opa-authz-proxy" (include "auth.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
OPA AuthZ Proxy selector labels
*/}}
{{- define "auth.opaAuthzProxy.selectorLabels" -}}
app.kubernetes.io/name: {{ include "auth.name" . }}-opa-authz-proxy
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: opa-authz-proxy
{{- end }}

{{/*
Kratos Login UI fullname
*/}}
{{- define "auth.kratosLoginUi.fullname" -}}
{{- printf "%s-kratos-login-ui" (include "auth.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Kratos Login UI selector labels
*/}}
{{- define "auth.kratosLoginUi.selectorLabels" -}}
app.kubernetes.io/name: {{ include "auth.name" . }}-kratos-login-ui
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: kratos-login-ui
{{- end }}

{{/*
Kratos Login UI image
*/}}
{{- define "auth.kratosLoginUi.image" -}}
{{- $tag := .Values.kratosLoginUi.image.tag | default .Chart.AppVersion -}}
{{- printf "%s:%s" .Values.kratosLoginUi.image.repository $tag }}
{{- end }}

{{/*
Jinbe version: jinbe.env.APP_VERSION, else the image tag without its digest.
A tag pinned as `<tag>@sha256:...` must not reach the version: jinbe's audit/v1 schema refuses any line with an `@`.
*/}}
{{- define "auth.jinbe.version" -}}
{{- .Values.jinbe.env.APP_VERSION | default (.Values.jinbe.image.tag | default .Chart.AppVersion | splitList "@" | first) -}}
{{- end }}

{{/*
Jinbe fullname
*/}}
{{- define "auth.jinbe.fullname" -}}
{{- printf "%s-jinbe" (include "auth.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Jinbe service account
*/}}
{{- define "auth.jinbe.serviceAccountName" -}}
{{- replace "." "-" (default (include "auth.jinbe.fullname" .) .Values.jinbe.serviceAccount.name) -}}
{{- end }}


{{/*
Jinbe labels
*/}}
{{- define "auth.jinbe.labels" -}}
{{ include "auth.jinbe.selectorLabels" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ include "auth.chart" . }}
{{- end }}

{{/*
Jinbe selector labels
*/}}
{{- define "auth.jinbe.selectorLabels" -}}
app.kubernetes.io/name: {{ include "auth.name" . }}-jinbe
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: jinbe
{{- end }}

{{/*
Jinbe pod annotations — user-provided values (jinbe.podAnnotations) merged with
the Banzai Cloud vault injector annotations (auth.vaultAnnotations) when
global.vault.enabled. Merged as a dict so a key never appears twice; on a key
collision the user's value wins. When vault is disabled auth.vaultAnnotations
renders empty and fromYaml yields an empty dict, so only user values remain.
Used by both the Deployment and the Bootstrap Job so they share an identical
Vault scope.
*/}}
{{- define "auth.jinbe.podAnnotations" -}}
{{- $vault := (include "auth.vaultAnnotations" . | fromYaml) | default dict -}}
{{- $user := .Values.jinbe.podAnnotations | default dict -}}
{{- $merged := merge (deepCopy $user) $vault -}}
{{- with $merged }}
{{- toYaml . }}
{{- end }}
{{- end }}

{{/*
Jinbe environment variables — runtime + bootstrap-required.
Included verbatim by templates/jinbe/deployment.yaml and
templates/jinbe/bootstrap-job.yaml so both pods share a single source of truth.

Bootstrap-only env (ADMIN_EMAIL/PASSWORD/NAME) is gated by
`if .Values.jinbe.env.ADMIN_*` — only emitted when explicitly set.
*/}}
{{- define "auth.jinbe.env" -}}
{{ if  .Values.jinbe.enabled }}
- name: NODE_ENV
  value: {{ .Values.jinbe.env.NODE_ENV | default "production" | quote }}
- name: APP_NAME
  value: {{ .Values.jinbe.env.APP_NAME | default "jinbe" | quote }}
- name: LOG_LEVEL
  value: {{ .Values.jinbe.env.LOG_LEVEL | default "info" | quote }}
- name: RELEASE_NAME
  value: {{ .Release.Name | quote }}
- name: APP_VERSION
  value: {{ include "auth.jinbe.version" . | quote }}
- name: COMMIT_SHA
  value: {{ .Values.jinbe.env.COMMIT_SHA | default (include "auth.jinbe.version" .) | quote }}
{{/*
  Redis password: explicit jinbe.env.REDIS_PASSWORD wins; otherwise sourced
  from redis.auth.password when the bundled redis has auth enabled. Emitted
  BEFORE REDIS_URL so k8s $(REDIS_PASSWORD) expansion works inside the URL
  (jinbe's ioredis also reads REDIS_PASSWORD directly, which takes precedence).
*/}}
{{- $redisPass := "" -}}
{{- $redisSecret := "" -}}
{{- if .Values.jinbe.env.REDIS_PASSWORD -}}
{{- $redisPass = .Values.jinbe.env.REDIS_PASSWORD -}}
{{- else if and .Values.redis.enabled .Values.redis.auth.enabled .Values.redis.auth.existingSecret -}}
{{- $redisSecret = .Values.redis.auth.existingSecret -}}
{{- $redisPass = "from-secret" -}}
{{- else if and .Values.redis.enabled .Values.redis.auth.enabled -}}
{{- $redisPass = (.Values.redis.auth.password | default "") -}}
{{- end -}}
{{- if $redisSecret }}
- name: REDIS_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ $redisSecret }}
      key: {{ .Values.redis.auth.existingSecretPasswordKey | default "redis-password" }}
{{- else if $redisPass }}
- name: REDIS_PASSWORD
  value: {{ $redisPass | quote }}
{{- end }}
- name: REDIS_URL
  value: {{ .Values.jinbe.env.REDIS_URL | default (printf "redis://%s%s-redis-master:6379" (ternary ":$(REDIS_PASSWORD)@" "" (ne $redisPass "")) .Release.Name) | quote }}
- name: KRATOS_PUBLIC_URL
  value: {{ .Values.jinbe.env.KRATOS_PUBLIC_URL | default (printf "http://%s-kratos-public:80" .Release.Name) | quote }}
{{- /* Sign-in gate: the bootstrap (init container, Job) emits the Oathkeeper rules that send
     self-service POSTs through jinbe, so it needs this as much as the server does. */}}
{{- /* Impersonation: here and not with the Sites variables because the bootstrap (init container,
     Job) emits the rule that sends the auth host's /sessions/whoami through jinbe. */}}
{{- $imp := (.Values.sites | default dict).impersonation | default dict }}
{{- if eq (toString $imp.enabled) "true" }}
- name: IMPERSONATION_ENABLED
  value: "true"
- name: IMPERSONATION_CHECK_URL
  value: {{ $imp.checkUrl | default (printf "http://%s:%s/api/oathkeeper/impersonation/session" (include "auth.jinbe.fullname" .) (.Values.jinbe.service.port | toString)) | quote }}
- name: IMPERSONATION_MAX_MINUTES
  value: {{ $imp.maxMinutes | default 30 | int | toString | quote }}
{{- with $imp.cookieName }}
- name: IMPERSONATION_COOKIE_NAME
  value: {{ . | quote }}
{{- end }}
{{- end }}
{{- $gate := .Values.jinbe.signInGate | default dict }}
- name: SIGN_IN_GATE_ENABLED
  value: {{ ternary "true" "false" (eq (toString $gate.enabled) "true") | quote }}
{{- range $name, $v := dict "SIGN_IN_GATE_CODES_PER_ADDRESS" $gate.codesPerAddress "SIGN_IN_GATE_CODES_PER_IP" $gate.codesPerIp "SIGN_IN_GATE_WINDOW_S" $gate.windowSeconds "SIGN_IN_GATE_VERIFIED_TTL_S" $gate.verifiedTtlSeconds }}
{{- $s := toString $v }}
{{- if not (has $s (list "" "<nil>")) }}
- name: {{ $name }}
  value: {{ $s | quote }}
{{- end }}
{{- end }}
- name: KRATOS_ADMIN_URL
  value: {{ .Values.jinbe.env.KRATOS_ADMIN_URL | default (printf "http://%s-kratos-admin:80" .Release.Name) | quote }}
- name: JINBE_INTERNAL_URL
  value: {{ .Values.jinbe.env.JINBE_INTERNAL_URL | default (printf "http://%s:%s" (include "auth.jinbe.fullname" .) (.Values.jinbe.service.port | toString)) | quote }}
- name: AUTH_DOMAIN
  value: {{ .Values.jinbe.env.AUTH_DOMAIN | default (include "auth.authDomain" .) | quote }}
- name: APP_DOMAIN
  value: {{ .Values.jinbe.env.APP_DOMAIN | default (include "auth.appDomain" .) | quote }}
{{- with .Values.global.authDomainAliases }}
- name: AUTH_DOMAIN_ALIASES
  value: {{ join "," . | quote }}
{{- end }}
{{- with .Values.global.appDomainAliases }}
- name: APP_DOMAIN_ALIASES
  value: {{ join "," . | quote }}
{{- end }}
# The login-ui page an organization invitation link opens (jinbe appends ?token=…).
- name: INVITATION_URL
  value: {{ .Values.jinbe.env.INVITATION_URL | default (printf "https://%s/invitation" (include "auth.authDomain" .)) | quote }}
{{- /* API_DOMAIN deliberately has NO appDomain fallback: defaulting it to the
app domain made jinbe's bootstrap emit a catch-all gateway rule on the SAME
host as the kuma-* rules — Oathkeeper then 500s the whole host on every
request ("Expected exactly one rule but found multiple"). Only emitted when
the deployer explicitly serves the jinbe API on its own domain. */}}
{{- if .Values.jinbe.env.API_DOMAIN }}
- name: API_DOMAIN
  value: {{ .Values.jinbe.env.API_DOMAIN | quote }}
{{- end }}
- name: LOGIN_UI_URL
  value: {{ .Values.jinbe.env.LOGIN_UI_URL | default (printf "http://%s-kratos-login-ui:80" .Release.Name) | quote }}
- name: ADMIN_UI_URL
  value: {{ .Values.jinbe.env.ADMIN_UI_URL | default (printf "http://%s-admin-ui:80" .Release.Name) | quote }}
- name: ENCRYPTION_KEY
  value: {{ required "jinbe.env.ENCRYPTION_KEY is required" .Values.jinbe.env.ENCRYPTION_KEY | quote }}
# Audit event stream cap (Redis XADD MAXLEN ~). Shared by the API server and
# the bootstrap CLI so both trim the audit stream to the same bound.
- name: REDIS_AUDIT_MAXLEN
  value: {{ .Values.jinbe.env.REDIS_AUDIT_MAXLEN | default 100000 | quote }}
{{- if .Values.jinbe.env.ADMIN_EMAIL }}
- name: ADMIN_EMAIL
  value: {{ .Values.jinbe.env.ADMIN_EMAIL | quote }}
{{- end }}
{{- if .Values.jinbe.env.ADMIN_PASSWORD }}
- name: ADMIN_PASSWORD
  value: {{ .Values.jinbe.env.ADMIN_PASSWORD | quote }}
{{- end }}
{{- if .Values.jinbe.env.ADMIN_NAME }}
- name: ADMIN_NAME
  value: {{ .Values.jinbe.env.ADMIN_NAME | quote }}
{{- end }}
{{- /* mcp.enabled needs ServiceAccount auth too: auth-mcp's actor token is verified by TokenReview */}}
{{- if or .Values.jinbe.k8s.enabled .Values.mcp.enabled }}
- name: K8S_SA_AUTH_ENABLED
  value: "true"
- name: K8S_SA_TOKEN_AUDIENCE
  value: {{ .Values.jinbe.k8s.audience }}
- name: K8S_SA_EMAIL_DOMAIN
  value: {{ .Values.jinbe.k8s.email_domain }}
- name: K8S_SA_ALLOWED_SUBJECTS
  value: {{ include "auth.jinbe.k8sSubjects" . | quote }}
{{- end }}
{{- include "auth.mcp.jinbeEnv" . }}
{{- range $name, $value := .Values.jinbe.extraEnv }}
- name: {{ $name }}
  value: {{ $value | quote }}
{{- end }}
{{- end }}
{{- end }}

{{/*
"true" when opal-client runs the fetch provider that adds its own token to jinbe's data
fetches, so jinbe's entries can name it. Same condition as the provider in charts/opal.
*/}}
{{- define "auth.opal.clientTokenFetcher.on" -}}
{{- if and .Values.opal.enabled (ne .Values.opal.client.enabled false) .Values.opal.client.clientTokenFetcher .Values.opal.client.clientTokenFetcher.enabled }}true{{- end }}
{{- end }}

{{/*
Fails the render when jinbe's JINBE_INTERNAL_URL (extraEnv, then env, then the default) is a
literal URL whose origin is not in opal.client.clientTokenFetcher.allowedOrigins: opal-client
would fetch jinbe's data without its token and get 401. A vault: reference is not checked.
*/}}
{{- define "auth.opal.clientTokenFetcher.checkOrigin" -}}
{{- $url := get (.Values.jinbe.extraEnv | default dict) "JINBE_INTERNAL_URL" | default .Values.jinbe.env.JINBE_INTERNAL_URL | default (printf "http://%s:%s" (include "auth.jinbe.fullname" .) (.Values.jinbe.service.port | toString)) | toString }}
{{- if and (contains "://" $url) (not (contains "vault:" $url)) }}
{{- $u := urlParse $url }}
{{- $origin := printf "%s://%s" (lower $u.scheme) (lower $u.host) }}
{{- $allowed := list }}
{{- range $o := splitList "," (tpl (join "," .Values.opal.client.clientTokenFetcher.allowedOrigins) .) }}
{{- $p := urlParse (trim $o) }}
{{- $allowed = append $allowed (printf "%s://%s" (lower $p.scheme) (lower $p.host)) }}
{{- end }}
{{- if not (has $origin $allowed) }}
{{- fail (printf "auth: jinbe's JINBE_INTERNAL_URL origin %s is not in opal.client.clientTokenFetcher.allowedOrigins (%s): opal-client would fetch jinbe's data without its token and get 401" $origin (join ", " $allowed)) }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Jinbe runtime-only env — additions on top of auth.jinbe.env that the
API server needs but the Bootstrap Job does NOT. Included by deployment.yaml.
*/}}
{{- define "auth.jinbe.envRuntimeOnly" -}}
- name: PORT
  value: "3000"
- name: HOST
  value: "0.0.0.0"
- name: OPA_URL
  value: {{ .Values.jinbe.env.OPA_URL | default (printf "http://%s-opal-client:8181" .Release.Name) | quote }}
{{- /* jinbe pushes data-change notices to OPAL: only where there is one (else a failure
log per burst) */}}
{{- if or .Values.opal.enabled .Values.jinbe.env.OPAL_SERVER_URL }}
- name: OPAL_SERVER_URL
  value: {{ .Values.jinbe.env.OPAL_SERVER_URL | default (printf "http://%s-opal-server:7002" .Release.Name) | quote }}
{{- end }}
{{- /* data source entries name opal-client's fetch provider instead of carrying its token */}}
{{- if include "auth.opal.clientTokenFetcher.on" . }}
{{- include "auth.opal.clientTokenFetcher.checkOrigin" . }}
{{- end }}
{{- if and (include "auth.opal.clientTokenFetcher.on" .) (not (hasKey (.Values.jinbe.extraEnv | default dict) "OPAL_DATA_FETCHER")) }}
- name: OPAL_DATA_FETCHER
  value: "ClientTokenFetchProvider"
{{- end }}
- name: OPA_AUTHZ_REMOTE
  value: {{ .Values.jinbe.env.OPA_AUTHZ_REMOTE | default (printf "http://%s:%s/v1/data/rbac/allow" (include "auth.opaAuthzProxy.fullname" .) (.Values.opaAuthzProxy.service.port | toString)) | quote }}
- name: SERVICE_DEFAULT_NAMESPACE
  value: {{ .Values.jinbe.env.SERVICE_DEFAULT_NAMESPACE | default .Release.Namespace | quote }}
- name: SERVICE_DEFAULT_DOMAIN
  value: {{ .Values.jinbe.env.SERVICE_DEFAULT_DOMAIN | default (include "auth.appDomain" .) | quote }}
- name: SERVICE_DEFAULT_PORT
  value: {{ .Values.jinbe.env.SERVICE_DEFAULT_PORT | default "8080" | quote }}
- name: CORS_ORIGIN
  value: {{ .Values.jinbe.env.CORS_ORIGIN | default (include "auth.jinbe.defaultCorsOrigin" .) | quote }}
- name: ENABLE_SWAGGER
  value: {{ .Values.jinbe.env.ENABLE_SWAGGER | default "false" | quote }}
# Shared secret authenticating the Kratos web_hook that POSTs auth events to
# /api/webhooks/kratos. jinbe constant-time compares it against the request's
# `x-kratos-webhook-secret` header (or `Authorization: Bearer <secret>`). MUST
# equal the api_key value on the Kratos after-hooks (kratos.kratos.config
# selfservice flows). Default is a Vault reference — never a literal secret;
# override jinbe.env.KRATOS_WEBHOOK_SECRET and the Kratos hooks together.
- name: KRATOS_WEBHOOK_SECRET
  value: {{ .Values.jinbe.env.KRATOS_WEBHOOK_SECRET | default "vault:secret/data/auth#KRATOS_WEBHOOK_SECRET" | quote }}
{{- end }}

{{/*
Auth domain
*/}}
{{/*
jinbe's default CORS_ORIGIN: the app and auth hosts, then every alias of them (global.appDomainAliases,
global.authDomainAliases).
*/}}
{{- define "auth.jinbe.defaultCorsOrigin" -}}
{{- $cors := list (printf "https://%s" (include "auth.appDomain" .)) (printf "https://%s" (include "auth.authDomain" .)) -}}
{{- range concat (.Values.global.appDomainAliases | default list) (.Values.global.authDomainAliases | default list) }}{{ $o := printf "https://%s" . }}{{ if not (has $o $cors) }}{{ $cors = append $cors $o }}{{ end }}{{ end -}}
{{- join "," $cors -}}
{{- end }}

{{- define "auth.authDomain" -}}
{{- printf "%s" (.Values.global.authDomain | default (printf "auth.%s" .Values.global.domain)) }}
{{- end }}

{{/*
App domain
*/}}
{{- define "auth.appDomain" -}}
{{- printf "%s" (.Values.global.appDomain | default (printf "app.%s" .Values.global.domain)) }}
{{- end }}

{{/*
Backup S3 env for jinbe (main + bootstrap). jinbe self-schedules the export
(no external CronJob) and reads the same S3 target so it can list/restore
snapshots and first-init can pull latest.json. Credentials come from the jinbe
ServiceAccount's IRSA annotation (no static keys).
*/}}
{{- define "auth.backup.env" -}}
- name: BACKUP_ENABLED
  value: {{ .Values.backup.enabled | quote }}
{{- /* not `default`: a YAML false must stay "false", not become "auto" */}}
{{- $restore := "auto" }}
{{- if hasKey .Values.backup "restoreOnFirstInit" }}{{ if not (kindIs "invalid" .Values.backup.restoreOnFirstInit) }}{{ $restore = toString .Values.backup.restoreOnFirstInit }}{{ end }}{{ end }}
{{- if eq $restore "" }}{{ $restore = "auto" }}{{ end }}
{{- if not (has $restore (list "auto" "true" "false")) }}{{ fail "backup.restoreOnFirstInit must be \"auto\", \"true\" or \"false\"" }}{{ end }}
- name: BACKUP_RESTORE_ON_FIRST_INIT
  value: {{ $restore | quote }}
{{- if .Values.backup.enabled }}
- name: BACKUP_S3_BUCKET
  value: {{ required "backup.s3.bucket is required when backup.enabled=true" .Values.backup.s3.bucket | quote }}
- name: BACKUP_S3_PREFIX
  value: {{ .Values.backup.s3.prefix | default "auth-backup" | quote }}
- name: BACKUP_S3_REGION
  value: {{ .Values.backup.s3.region | default "eu-west-3" | quote }}
- name: BACKUP_SCHEDULE
  value: {{ .Values.backup.schedule | default "0 2 * * *" | quote }}
{{- end }}
{{- end }}

{{/*
Oathkeeper enabled-handler keys — comma-joined, deterministically sorted list of
the handler names in a given Oathkeeper handler map whose `enabled` is true.
Input context (.) is the handler map itself (authenticators / authorizers /
mutators / errors.handlers); it may be nil or absent, in which case an empty
string is returned. Helper for auth.oathkeeper.enabledEnv.
*/}}
{{- define "auth.oathkeeper.enabledKeys" -}}
{{- $handlers := . -}}
{{- $enabled := list -}}
{{- if $handlers -}}
{{- range $name := (keys $handlers | sortAlpha) -}}
{{- $handler := index $handlers $name -}}
{{- if kindIs "map" $handler -}}
{{- if $handler.enabled -}}
{{- $enabled = append $enabled $name -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- join "," $enabled -}}
{{- end }}

{{/*
Oathkeeper enabled-handler env vars for jinbe. Derives, from the chart's OWN
Oathkeeper config block (.Values.oathkeeper.oathkeeper.config), which handlers
are enabled per kind and exposes them so jinbe is the single source of truth for
the Gateway UI pickers and its fail-closed handler validation — no configmap
coupling, no drift.

Emitted only when Oathkeeper is enabled. Any section that is missing yields an
empty string (jinbe carries safe defaults). Included verbatim by
templates/jinbe/deployment.yaml and templates/jinbe/bootstrap-job.yaml.
*/}}
{{- define "auth.oathkeeper.enabledEnv" -}}
{{- if .Values.oathkeeper.enabled -}}
{{- $config := ((.Values.oathkeeper.oathkeeper | default dict).config | default dict) -}}
{{- $errors := ($config.errors | default dict) -}}
- name: OATHKEEPER_ENABLED_AUTHENTICATORS
  value: {{ include "auth.oathkeeper.enabledKeys" ($config.authenticators | default dict) | quote }}
- name: OATHKEEPER_ENABLED_AUTHORIZERS
  value: {{ include "auth.oathkeeper.enabledKeys" ($config.authorizers | default dict) | quote }}
- name: OATHKEEPER_ENABLED_MUTATORS
  value: {{ include "auth.oathkeeper.enabledKeys" ($config.mutators | default dict) | quote }}
- name: OATHKEEPER_ENABLED_ERROR_HANDLERS
  value: {{ include "auth.oathkeeper.enabledKeys" ($errors.handlers | default dict) | quote }}
{{- end -}}
{{- end }}

{{/*
kuma runtime env: substituted into index.html (by the image CMD, or by the render-html
init container when adminUi.readOnlyRootFilesystem is on).
*/}}
{{- define "auth.adminUi.env" -}}
- name: API_BASE
  value: {{ .Values.adminUi.env.API_BASE | default "" | quote }}
# AUTH_DOMAIN is substituted into kuma's index.html at container start
# (envsubst → window.__AUTH_DOMAIN__). Drives the 401 redirect target.
- name: AUTH_DOMAIN
  value: {{ .Values.adminUi.env.AUTH_DOMAIN | default (include "auth.authDomain" .) | quote }}
# BACKUP_ENABLED → window.__BACKUP_ENABLED__ (gates the Backup tab).
- name: BACKUP_ENABLED
  value: {{ .Values.backup.enabled | quote }}
{{- range $name, $value := .Values.adminUi.extraEnv }}
- name: {{ $name }}
  value: {{ $value | quote }}
{{- end }}
{{- end }}

{{/*
The OAuth issuer: Hydra's urls.self.issuer, byte for byte, in every place that names it — auth-mcp
HYDRA_ISSUER (its protected-resource metadata), jinbe MCP_OAUTH_ISSUER (the RFC 8414 document) and
login-ui HYDRA_PUBLIC_URL. mcp.authorizationServer overrides it. Hydra issues `iss` with the trailing
slash, so one without it is refused here rather than at the first token.
*/}}
{{- define "auth.oauth.issuer" -}}
{{- $issuer := .Values.mcp.authorizationServer | default (tpl (toString .Values.hydra.hydra.config.urls.self.issuer) .) -}}
{{- $issuer = required "hydra.hydra.config.urls.self.issuer (or mcp.authorizationServer) is required" $issuer -}}
{{- if not (hasSuffix "/" $issuer) -}}
{{- fail (printf "the OAuth issuer %q must end with / (Hydra's iss keeps the slash)" $issuer) -}}
{{- end -}}
{{- $issuer -}}
{{- end }}

{{/*
Annotations for every cluster-scoped object the chart renders (ClusterRole, ClusterRoleBinding,
ValidatingAdmissionPolicy[Binding], Zone, CRD): clusterResources.annotations, as a dict merged into
the object's own (the object's win; Argo sync-options are joined). E.g. argocd.argoproj.io/sync-options: Prune=false,Delete=false.
*/}}
{{- define "auth.clusterResources.annotations" -}}
{{- $own := .own | default dict -}}
{{- $common := .ctx.Values.clusterResources.annotations | default dict -}}
{{- $all := merge (deepCopy $own) $common -}}
{{- $k := "argocd.argoproj.io/sync-options" -}}
{{- if and (hasKey $own $k) (hasKey $common $k) -}}
{{- $_ := set $all $k (printf "%s,%s" (index $own $k) (index $common $k)) -}}
{{- end -}}
{{- with $all }}
annotations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Ingress rule (a list item, indent with nindent 4) admitting the Linkerd proxy admin port from the
Prometheus namespace, for every chart NetworkPolicy: observability.linkerdProxyMetrics. Renders
nothing when disabled.
*/}}
{{- define "auth.networkPolicy.linkerdProxyMetricsIngress" -}}
{{- with .Values.observability.linkerdProxyMetrics }}
{{- if .enabled }}
# Linkerd proxy metrics (admin port), scraped by Prometheus (observability.linkerdProxyMetrics)
- from:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: {{ .prometheusNamespace | default $.Values.observability.serviceMonitors.prometheusNamespace }}
  ports:
    - protocol: TCP
      port: {{ .port | default 4191 }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Linkerd inbound proxy port as a NetworkPolicy port entry (flow style, a list item: indent with
nindent), for every ingress rule of the chart's policies: networkPolicies.linkerd. Renders nothing
when disabled.
*/}}
{{- define "auth.networkPolicy.linkerdInboundPort" -}}
{{- with .Values.networkPolicies.linkerd }}
{{- if .enabled }}
- { protocol: TCP, port: {{ .inboundPort | default 4143 }} }  # Linkerd inbound proxy (meshed callers)
{{- end }}
{{- end }}
{{- end }}
