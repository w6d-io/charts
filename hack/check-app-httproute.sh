#!/usr/bin/env bash
# app: httproute.fromIngress translates the ingress values. Renders ci/render-only/httproute-from-ingress-*
# and checks the result (in yq `|` binds tighter than `and`: the right-hand side of the pipe is parenthesised), then checks that what has no translation fails the render with its message.
set -euo pipefail
chart=$(cd "$(dirname "$0")/../charts/app" && pwd)
ci="$chart/ci/render-only"
fail=0
check() { # name, values file, yq expression that must print "true", extra helm args...
  local name=$1 values=$2 expr=$3 got; shift 3
  got=$(helm template t "$chart" -n ns -f "$values" "$@" | yq ea "[$expr] | all" -)
  if [ "$got" = "true" ]; then echo "ok   $name"; else echo "FAIL $name: $expr"; fail=1; fi
}
count() { # name, values file, yq condition, number of documents that must match it, extra helm args...
  local name=$1 values=$2 cond=$3 want=$4 got; shift 4
  got=$(helm template t "$chart" -n ns -f "$values" "$@" | yq ea "[select($cond)] | length" -)
  if [ "$got" = "$want" ]; then echo "ok   $name"; else echo "FAIL $name: $got document(s) match $cond, want $want"; fail=1; fi
}
refuse() { # name, expected message, helm args...
  local name=$1 msg=$2 out; shift 2
  if out=$(helm template t "$chart" -n ns "$@" 2>&1); then echo "FAIL $name: rendered"; fail=1
  elif grep -qF "$msg" <<<"$out"; then echo "ok   $name"; else echo "FAIL $name: $out"; fail=1; fi
}
f="$ci/httproute-from-ingress-cors-values.yaml"
check "cors: route not in DNS, Ingress kept" "$f" 'select(.kind == "HTTPRoute") | .metadata.annotations["external-dns.alpha.kubernetes.io/controller"] == "none", (select(.kind == "Ingress") | length > 0)'
check "cors: SecurityPolicy merged, origins kept" "$f" 'select(.kind == "SecurityPolicy") | ((.spec.mergeType == "StrategicMerge") and (.spec.cors.allowOrigins[0] == "https://*.app.example.com") and (.spec.cors.exposeHeaders[0] == "*") and (.spec.cors.allowCredentials == true))'
check "cors: whole-request timeout" "$f" 'select(.kind == "HTTPRoute") | .spec.rules[0].timeouts.request == "60s"'
check "cors: origin * gets no credentials (nginx answers *, browsers refuse it with credentials)" "$ci/httproute-from-ingress-restricted-values.yaml" 'select(.kind == "SecurityPolicy" and (.metadata.name | test("-restricted$") | not)) | ((.spec.cors.allowOrigins[0] == "*") and (.spec.cors.allowCredentials == false))'
f="$ci/httproute-from-ingress-rewrite-values.yaml"
check "rewrite: /x(/|\$)(.*) + /\$\$2 is a prefix rewrite" "$f" 'select(.kind == "HTTPRoute") | ((.spec.rules[0].matches[0].path.value == "/modules/reports") and (.spec.rules[0].filters[0].urlRewrite.path.replacePrefixMatch == "/"))'
check "rewrite: no CORS, no SecurityPolicy" "$f" '[select(.kind == "SecurityPolicy")] | length == 0'
f="$ci/httproute-from-ingress-allowlist-dns-values.yaml"
check "allowlist: deny by default, CIDRs allowed" "$f" 'select(.kind == "SecurityPolicy") | ((.spec.authorization.defaultAction == "Deny") and (.spec.authorization.rules[0].principal.clientCIDRs[1] == "198.51.100.0/24"))'
check "dns: route published, no Ingress" "$f" '(select(.kind == "HTTPRoute") | .metadata.annotations == null), ([select(.kind == "Ingress")] | length == 0)'
f="$ci/httproute-from-ingress-grpc-values.yaml"
grpcroute=(--api-versions gateway.networking.k8s.io/v1/GRPCRoute)
check "grpc: GRPCRoute where the cluster serves it, without request timeout" "$f" '(select(.kind == "GRPCRoute") | .spec.rules[0].backendRefs[0].port == 50051), (select(.kind == "BackendTrafficPolicy") | ((.spec.timeout.http.requestTimeout == "0s") and (.spec.targetRefs[0].kind == "GRPCRoute")))' "${grpcroute[@]}"
check "grpc: own policy, not merged with the listener's (no HTML error pages on gRPC)" "$f" 'select(.kind == "BackendTrafficPolicy") | .spec.mergeType == null' "${grpcroute[@]}"
check "grpc: HTTPRoute where the cluster has no GRPCRoute: path /, no request timeout, policy on it" "$f" '(select(.kind == "HTTPRoute") | ((.spec.rules | length == 1) and (.spec.rules[0].matches[0].path.value == "/") and (.spec.rules[0].backendRefs[0].port == 50051) and (.spec.rules[0].timeouts.request == "0s"))), (select(.kind == "BackendTrafficPolicy") | .spec.targetRefs[0].kind == "HTTPRoute")'
check "grpc: Service port declares h2c (Envoy speaks HTTP/2 to it)" "$f" 'select(.kind == "Service") | .spec.ports[0].appProtocol == "kubernetes.io/h2c"'
count "grpc: no GRPCRoute where the cluster has none" "$f" '.kind == "GRPCRoute"' 0
count "grpc: grpcRouteKind GRPCRoute forces it" "$f" '.kind == "GRPCRoute"' 1 --set httproute.grpcRouteKind=GRPCRoute
count "grpc: grpcRouteKind HTTPRoute forces it" "$f" '.kind == "HTTPRoute"' 1 --set httproute.grpcRouteKind=HTTPRoute "${grpcroute[@]}"
check "http: Service port without appProtocol" "$ci/httproute-from-ingress-cors-values.yaml" 'select(.kind == "Service") | .spec.ports[0].appProtocol == null'
f="$ci/httproute-from-ingress-restricted-values.yaml"
check "restricted: own route, never in DNS, same host" "$f" 'select(.kind == "HTTPRoute" and (.metadata.name | test("-restricted$"))) | ((.metadata.annotations["external-dns.alpha.kubernetes.io/controller"] == "none") and (.spec.hostnames[0] == "api.example.com") and (.spec.rules[0].matches[1].path.value == "/swagger"))'
check "restricted: deny by default, CIDRs allowed, no CORS" "$f" 'select(.kind == "SecurityPolicy" and (.metadata.name | test("-restricted$"))) | ((.spec.authorization.defaultAction == "Deny") and (.spec.authorization.rules[0].principal.clientCIDRs[1] == "198.51.100.0/24") and (.spec.cors == null))'
check "restricted: main route and its CORS unchanged" "$f" '(select(.kind == "HTTPRoute" and (.metadata.name | test("-restricted$") | not)) | .spec.rules[0].matches[0].path.value == "/"), (select(.kind == "SecurityPolicy" and (.metadata.name | test("-restricted$") | not)) | .spec.cors.allowOrigins[0] == "*")'
f="$ci/httproute-legacy-values.yaml"
check "legacy (3.2.0 keys): route on Gateway <gateway> in namespace gateway, host, prefix rewrite" "$f" 'select(.kind == "HTTPRoute") | ((.metadata.name == "web") and (.spec.parentRefs[0].name == "example-gateway") and (.spec.parentRefs[0].namespace == "gateway") and (.spec.hostnames[0] == "*.app.example.com") and (.spec.rules[0].backendRefs[0].name == "web") and (.spec.rules[0].matches[0].path.value == "/modules/web") and (.spec.rules[0].filters[0].urlRewrite.path.replacePrefixMatch == "/"))'
count "legacy (3.2.0 keys): a single route" "$f" '.kind == "HTTPRoute"' 1
count "legacy (3.2.0 keys): GCPBackendPolicy gke-regional kept, as 3.2.0 rendered it" "$f" '.kind == "GCPBackendPolicy" and .spec.default.securityPolicy == "gke-regional"' 1
count "fromIngress: no GCPBackendPolicy (Envoy Gateway)" "$ci/httproute-from-ingress-cors-values.yaml" '.kind == "GCPBackendPolicy"' 0
base=(-f "$ci/httproute-from-ingress-cors-values.yaml")
refuse "regex path without /\$2" "has no translation" "${base[@]}" --set-string 'ingress.path=/x/(.*)'
refuse "rewrite other than /\$2" "needs rewrite-target /\$2" "${base[@]}" --set-string 'ingress.path=/m/x(/|$)(.*)' --set-string 'ingress.annotations.nginx\.ingress\.kubernetes\.io/rewrite-target=/$1'
refuse "GRPCS" "backend-protocol \"GRPCS\"" "${base[@]}" --set-string 'ingress.annotations.nginx\.ingress\.kubernetes\.io/backend-protocol=GRPCS'
refuse "unknown grpcRouteKind" "is not auto, GRPCRoute or HTTPRoute" -f "$ci/httproute-from-ingress-grpc-values.yaml" --set httproute.grpcRouteKind=TCPRoute
refuse "GRPC with a path" "takes path / only" -f "$ci/httproute-from-ingress-grpc-values.yaml" --set-string ingress.path=/api
refuse "restricted without allow" "set allow" -f "$ci/httproute-from-ingress-restricted-values.yaml" --set 'httproute.restrictedPaths.allow=null'
refuse "restricted regex path" "must be a plain prefix" -f "$ci/httproute-from-ingress-restricted-values.yaml" --set 'httproute.restrictedPaths.paths={/x(.*)}'
refuse "no parentRefs" "set httproute.parentRefs" "${base[@]}" --set 'httproute.parentRefs=null'
refuse "legacy keys with fromIngress" "cannot be combined" -f "$ci/httproute-from-ingress-cors-values.yaml" --set httproute.gateway=example-gateway
exit $fail
