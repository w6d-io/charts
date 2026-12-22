const http = require("http");
const crypto = require("crypto");
const KRATOS_ADMIN = process.env.KRATOS_ADMIN_URL;
const HYDRA_ADMIN = process.env.HYDRA_ADMIN_URL;
// Empty: /resolve-org assigns no organization (no tenant service in this environment).
const TENANT_URL = process.env.TENANT_URL || "";
// Admin API tokens (chart kratos/hydra.adminAuth): sent only when set.
function adminHeaders(token) {
    return token ? {Authorization: `Bearer ${token}`} : {};
}
const KRATOS_HEADERS = adminHeaders(process.env.KRATOS_ADMIN_TOKEN);
const HYDRA_HEADERS = adminHeaders(process.env.HYDRA_ADMIN_TOKEN);
// Basic auth on /hydrate (Oathkeeper's hydrator mutator can only send api.auth.basic).
// Unset = open, as before, so environments opt in once Oathkeeper sends the credential.
const HYDRATE_USER = process.env.HYDRATE_BASIC_USER || "oathkeeper";
const HYDRATE_PASSWORD = process.env.HYDRATE_BASIC_PASSWORD || "";
if (!HYDRATE_PASSWORD) console.warn("hydrator: HYDRATE_BASIC_PASSWORD unset, /hydrate accepts any caller");
function sameSecret(a, b) {
    const ha = crypto.createHash("sha256").update(a).digest();
    const hb = crypto.createHash("sha256").update(b).digest();
    return crypto.timingSafeEqual(ha, hb);
}
function hydrateAuthorized(req) {
    if (!HYDRATE_PASSWORD) return true;
    const m = /^Basic ([A-Za-z0-9+/=]+)$/.exec(req.headers.authorization || "");
    if (!m) return false;
    const decoded = Buffer.from(m[1], "base64").toString("utf8");
    const i = decoded.indexOf(":");
    if (i < 0) return false;
    const userOk = sameSecret(decoded.slice(0, i), HYDRATE_USER);
    const passOk = sameSecret(decoded.slice(i + 1), HYDRATE_PASSWORD);
    return userOk && passOk;
}
// Subjects are Kratos identity UUIDs or Hydra client ids; anything else never reaches the admin APIs.
const MAX_BODY = 64 * 1024;
const SUBJECT_RE = /^[A-Za-z0-9][A-Za-z0-9._:@-]{0,127}$/;
// Only the identity fields the Oathkeeper mutators and the OPA payload read.
const TRAIT_FIELDS = ["email", "person_uuid", "applicant_uuid"];
const METADATA_ADMIN_FIELDS = ["groups", "tenant_id", "type"];
function pick(obj, keys) {
    const out = {};
    if (!obj || typeof obj !== "object") return out;
    for (const k of keys) if (obj[k] !== undefined) out[k] = obj[k];
    return out;
}
function minimalIdentity(identity) {
    const out = {
        traits: pick(identity.traits, TRAIT_FIELDS),
        metadata_admin: pick(identity.metadata_admin, METADATA_ADMIN_FIELDS),
    };
    if (identity.organization_id !== undefined) out.organization_id = identity.organization_id;
    return out;
}
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function getJson(url) {
    return new Promise((resolve, reject) => {
        http.get(url, (res) => {
            let data = "";
            res.on("data", (chunk) => (data += chunk));
            res.on("end", () => {
                if (res.statusCode === 200) {
                    try { resolve(JSON.parse(data)); } catch (e) { reject(e); }
                } else if (res.statusCode === 404) {
                    resolve(null);
                } else {
                    reject(new Error(`GET ${url} returned ${res.statusCode}`));
                }
            });
        }).on("error", reject);
    });
}
function orgFromFlowUrl(flowUrl) {
    if (!flowUrl) return null;
    try {
        return new URL(flowUrl).searchParams.get("organization_id");
    } catch {
        return null;
    }
}
// The UUID check is mandatory, not defensive tidiness: tenant-service returns
// 500 (not 400) for a path segment that does not parse as a UUID, so a bad
// link would otherwise surface as a resolver error.
async function resolveOrg(candidate) {
    if (!TENANT_URL || !UUID_RE.test(candidate || "")) return null;
    const tenant = await getJson(`${TENANT_URL}/tenants/${candidate}`);
    if (!tenant || tenant.status !== "active") return null;
    return tenant.tenant_id;
}
// Narrows what an in-cluster caller can do: an organization may only be
// set on an identity that was just created and has none yet. Re-assigning
// an established user is refused.
const ASSIGN_WINDOW_MS = 5 * 60 * 1000;
async function assignIsAllowed(identity) {
    if (!identity) return {ok: false, reason: "identity_not_found"};
    if (identity.organization_id) return {ok: false, reason: "already_assigned"};
    const age = Date.now() - Date.parse(identity.created_at);
    if (!(age >= 0 && age < ASSIGN_WINDOW_MS)) {
        return {ok: false, reason: "identity_too_old"};
    }
    return {ok: true};
}
function patchOrganization(identityId, orgId) {
    return new Promise((resolve, reject) => {
        const body = JSON.stringify([
            {op: "add", path: "/organization_id", value: orgId},
        ]);
        const req = http.request(
            `${KRATOS_ADMIN}/admin/identities/${encodeURIComponent(identityId)}`,
            {
                method: "PATCH",
                headers: {
                    ...KRATOS_HEADERS,
                    "Content-Type": "application/json",
                    "Content-Length": Buffer.byteLength(body),
                },
            },
            (res) => {
                let data = "";
                res.on("data", (chunk) => (data += chunk));
                res.on("end", () => {
                    if (res.statusCode === 200) {
                        resolve();
                    } else {
                        reject(new Error(`Kratos PATCH returned ${res.statusCode}: ${data.slice(0, 200)}`));
                    }
                });
            },
        );
        req.on("error", reject);
        req.end(body);
    });
}
function fetchIdentity(subject) {
    return new Promise((resolve, reject) => {
        http.get(`${KRATOS_ADMIN}/admin/identities/${encodeURIComponent(subject)}`, {headers: KRATOS_HEADERS}, (res) => {
            let data = "";
            res.on("data", (chunk) => (data += chunk));
            res.on("end", () => {
                if (res.statusCode === 200) {
                    resolve(JSON.parse(data));
                } else if (res.statusCode === 404) {
                    resolve(null);
                } else {
                    reject(new Error(`Kratos returned ${res.statusCode}`));
                }
            });
        }).on("error", reject);
    });
}
function fetchHydraClient(clientId) {
    return new Promise((resolve, reject) => {
        if (!HYDRA_ADMIN) {
            resolve(null);
            return;
        }
        http.get(`${HYDRA_ADMIN}/admin/clients/${encodeURIComponent(clientId)}`, {headers: HYDRA_HEADERS}, (res) => {
            let data = "";
            res.on("data", (chunk) => (data += chunk));
            res.on("end", () => {
                if (res.statusCode === 200) {
                    resolve(JSON.parse(data));
                } else if (res.statusCode === 404) {
                    resolve(null);
                } else {
                    reject(new Error(`Hydra returned ${res.statusCode}`));
                }
            });
        }).on("error", reject);
    });
}
const server = http.createServer(async (req, res) => {
    const pathname = req.url.split("?")[0];
    if (pathname === "/health") {
        res.writeHead(200);
        res.end("ok");
        return;
    }
    if (pathname === "/hydrate" && req.method === "POST") {
        if (!hydrateAuthorized(req)) {
            res.writeHead(401, {"Content-Type": "application/json", "WWW-Authenticate": "Basic"});
            res.end(JSON.stringify({error: "unauthorized"}));
            return;
        }
        let body = "";
        let tooLarge = false;
        req.on("data", (chunk) => {
            body += chunk;
            if (body.length > MAX_BODY) tooLarge = true;
        });
        req.on("end", async () => {
            if (tooLarge) {
                res.writeHead(413, {"Content-Type": "application/json"});
                res.end(JSON.stringify({error: "body too large"}));
                return;
            }
            try {
                const payload = JSON.parse(body);
                const subject = payload.subject;
                if (typeof subject !== "string" || !SUBJECT_RE.test(subject)) {
                    res.writeHead(400, {"Content-Type": "application/json"});
                    res.end(JSON.stringify({error: "bad subject"}));
                    return;
                }
                const extra = payload.extra || {};
                const identity = await fetchIdentity(subject);
                if (identity) {
                    if (extra.identity) {
                        extra.identity.metadata_admin = pick(identity.metadata_admin, METADATA_ADMIN_FIELDS);
                    } else {
                        extra.identity = minimalIdentity(identity);
                    }
                } else {
                    // No Kratos identity: treat subject as a Hydra OAuth2 client (M2M)
                    // and expose its metadata.organization_id under extra.identity so
                    // the Oathkeeper header mutator can inject X-Id. Stub the
                    // sub-objects the mutator templates index into (traits, metadata_admin)
                    // so they don't fail with `index of untyped nil`. client_id marks the
                    // stub as a machine caller: the X-Client-Id template reads it, and a
                    // Kratos identity (minimalIdentity) never carries that key.
                    const client = await fetchHydraClient(subject);
                    const orgId = client && client.metadata && client.metadata.organization_id;
                    if (orgId) {
                        extra.identity = {
                            client_id: subject,
                            organization_id: orgId,
                            traits: {},
                            metadata_admin: {},
                        };
                    }
                }
                res.writeHead(200, {"Content-Type": "application/json"});
                // Echo the whole session back (header, match_context…), only extra enriched:
                // Oathkeeper replaces its session with this reply, and mutators after the hydrator
                // read .MatchContext (the Cookie strip reads the request's Cookie header from it).
                res.end(JSON.stringify({...payload, subject, extra}));
            } catch (err) {
                console.error("hydrate error:", err.message);
                res.writeHead(502, {"Content-Type": "application/json"});
                res.end(JSON.stringify({error: "upstream error"}));
            }
        });
        return;
    }
    if (pathname === "/resolve-org" && req.method === "POST") {
        // Post-persist registration hook from Kratos. The identity already
        // exists, so only genuine failures return 5xx - "no organization"
        // is a 200 with a null, and leaves the user unassigned.
        //
        // There is deliberately no shared-secret check. Kratos renders
        // webhook auth into its config FILE, and banzaicloud vault-env
        // only substitutes environment VARIABLES, so Kratos transmits the
        // literal string "vault:infra/data/auth#KRATOS_WEBHOOK_SECRET"
        // and no comparison can ever succeed. A NetworkPolicy would not
        // help either: this cluster runs the EKS node agent with
        // --enable-network-policy=false, so policies are not enforced.
        //
        // What guards this endpoint instead: it has no Ingress or
        // HTTPRoute, so it is cluster-internal only, and assignIsAllowed()
        // below restricts writes to identities that are brand new and
        // still unassigned.
        let body = "";
        req.on("data", (chunk) => (body += chunk));
        req.on("end", async () => {
            try {
                const payload = JSON.parse(body);
                const identityId = payload.identity_id;
                if (!UUID_RE.test(identityId || "")) {
                    res.writeHead(400, {"Content-Type": "application/json"});
                    res.end(JSON.stringify({error: "bad identity_id"}));
                    return;
                }
                // The flow-init query string is persisted by Kratos in
                // flow.request_url, so it survives both steps of the code
                // flow. transient_payload is the optional second carrier.
                const candidate =
                    orgFromFlowUrl(payload.flow_request_url) || payload.organization_id;
                const allowed = await assignIsAllowed(await fetchIdentity(identityId));
                const orgId = allowed.ok ? await resolveOrg(candidate) : null;
                if (orgId) {
                    await patchOrganization(identityId, orgId);
                }
                console.log(JSON.stringify({
                    msg: "resolve-org",
                    identity_id: identityId,
                    candidate: candidate || null,
                    organization_id: orgId || null,
                    refused: allowed.ok ? null : allowed.reason,
                }));
                res.writeHead(200, {"Content-Type": "application/json"});
                res.end(JSON.stringify({organization_id: orgId || null}));
            } catch (err) {
                console.error("resolve-org error:", err.message);
                res.writeHead(502, {"Content-Type": "application/json"});
                res.end(JSON.stringify({error: err.message}));
            }
        });
        return;
    }

    res.writeHead(404);
    res.end("not found");
});
server.listen(8080, () => console.log("hydrator-proxy listening on :8080"));
