{{/*
httproute.fromIngress: the Gateway API route (and its Envoy Gateway policies) is built from the ingress values
(host, path, extraPaths, service and the ingress-nginx annotations it can translate). What it cannot translate
fails the render, so the gap shows in the pipeline instead of at runtime.
*/}}

{{/*
Value of an ingress-nginx annotation of .Values.ingress.annotations, by its short name, as a string.
Usage: include "app.gateway.nginx" (dict "root" $ "name" "enable-cors")
*/}}
{{- define "app.gateway.nginx" -}}
{{- $ann := .root.Values.ingress.annotations | default dict -}}
{{- $prefix := .root.Values.ingress.prefix | default "nginx.ingress.kubernetes.io" -}}
{{- get $ann (printf "%s/%s" $prefix .name) | toString | trim -}}
{{- end -}}

{{/*
true when the route is built from the ingress values.
*/}}
{{- define "app.gateway.fromIngress" -}}
{{- if and .Values.httproute.enabled .Values.httproute.fromIngress (ne (include "helper.workflow.kind" (dict "kind" .Values.kind)) "CronJob") -}}true{{- end -}}
{{- end -}}

{{/*
true when that route owns the DNS name: the Ingress is then not rendered, so the two never claim one name.
*/}}
{{- define "app.gateway.ownsDns" -}}
{{- if and (include "app.gateway.fromIngress" .) .Values.httproute.dns -}}true{{- end -}}
{{- end -}}

{{/*
"true" when the backend speaks gRPC (ingress-nginx backend-protocol GRPC).
*/}}
{{- define "app.gateway.grpc" -}}
{{- if eq (include "app.gateway.nginx" (dict "root" . "name" "backend-protocol") | upper) "GRPC" -}}true{{- end -}}
{{- end -}}

{{/*
Route kind: HTTPRoute, or for backend-protocol GRPC per httproute.grpcRouteKind: GRPCRoute, HTTPRoute, or
auto (GRPCRoute when the cluster serves gateway.networking.k8s.io/v1 GRPCRoute, HTTPRoute otherwise; GKE's
managed Gateway API CRDs have no GRPCRoute). Either way the Service port declares h2c (svc.yaml).
*/}}
{{- define "app.gateway.kind" -}}
{{- $proto := include "app.gateway.nginx" (dict "root" . "name" "backend-protocol") | upper -}}
{{- if eq $proto "GRPC" -}}
{{- $as := .Values.httproute.grpcRouteKind | default "auto" -}}
{{- if eq $as "GRPCRoute" -}}GRPCRoute
{{- else if eq $as "HTTPRoute" -}}HTTPRoute
{{- else if eq $as "auto" -}}
{{- if .Capabilities.APIVersions.Has "gateway.networking.k8s.io/v1/GRPCRoute" -}}GRPCRoute{{- else -}}HTTPRoute{{- end -}}
{{- else -}}
{{- fail (printf "httproute.grpcRouteKind: %q is not auto, GRPCRoute or HTTPRoute" $as) -}}
{{- end -}}
{{- else if or (eq $proto "") (eq $proto "HTTP") -}}HTTPRoute
{{- else -}}
{{- fail (printf "httproute.fromIngress: backend-protocol %q has no translation (only HTTP and GRPC)" $proto) -}}
{{- end -}}
{{- end -}}

{{/*
Path match and rewrite of one ingress path, as YAML (prefix, rewrite). Translated forms:
  path /x                                  -> PathPrefix /x
  path /x  + rewrite-target /y             -> PathPrefix /x, ReplacePrefixMatch /y
  path /x(/|$)(.*) + rewrite-target /$2    -> PathPrefix /x, ReplacePrefixMatch /   ($$2 is accepted too)
Usage: include "app.gateway.path" (dict "path" "/x" "rewrite" "/$2")
*/}}
{{- define "app.gateway.path" -}}
{{- $path := .path | default "/" -}}
{{- $rewrite := .rewrite | default "" | replace "$$" "$" -}}
{{- $strip := `^(/.*)\(/\|\$\)\(\.\*\)$` -}}
{{- if regexMatch $strip $path -}}
{{- if ne $rewrite "/$2" -}}
{{- fail (printf "httproute.fromIngress: path %q needs rewrite-target /$2, got %q" $path $rewrite) -}}
{{- end -}}
prefix: {{ regexReplaceAll $strip $path "${1}" | quote }}
rewrite: "/"
{{- else if regexMatch `[()|$^*+?\[\]{}\\]` $path -}}
{{- fail (printf "httproute.fromIngress: regex path %q has no translation (only /x and /x(/|$)(.*) with rewrite-target /$2)" $path) -}}
{{- else -}}
prefix: {{ $path | quote }}
{{- if $rewrite }}
rewrite: {{ $rewrite | quote }}
{{- end }}
{{- end -}}
{{- end -}}

{{/*
Comma-separated annotation value as a YAML list.
*/}}
{{- define "app.gateway.list" -}}
{{- range (splitList "," .) }}
{{- if trim . }}
- {{ trim . | quote }}
{{- end }}
{{- end }}
{{- end -}}
