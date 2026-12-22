const test = require("node:test");
const assert = require("node:assert");
const http = require("node:http");
const path = require("node:path");
const {spawn} = require("node:child_process");

const USER_ID = "11111111-2222-4333-8444-555555555555";
const CLIENT_ID = "m2m-client";
const identity = {
    id: USER_ID,
    schema_id: "default",
    traits: {email: "a@example.test", person_uuid: "p", applicant_uuid: "ap", phone: "x", name: {first: "n"}},
    organization_id: "org-1",
    metadata_admin: {groups: ["admins"], tenant_id: "t-1", type: "staff", notes: "private"},
    metadata_public: {x: 1},
    verifiable_addresses: [{value: "a@example.test"}],
    credentials: {password: {}},
};
let kratosSeen = [];

function listen(handler) {
    return new Promise((resolve) => {
        const s = http.createServer(handler).listen(0, "127.0.0.1", () => resolve(s));
    });
}

function post(pathname, body, headers = {}) {
    return new Promise((resolve, reject) => {
        const data = typeof body === "string" ? body : JSON.stringify(body);
        const req = http.request({host: "127.0.0.1", port: 8080, path: pathname, method: "POST", headers}, (res) => {
            let out = "";
            res.on("data", (c) => (out += c));
            res.on("end", () => resolve({status: res.statusCode, body: out ? JSON.parse(out) : null}));
        });
        req.on("error", reject);
        req.end(data);
    });
}

const basic = (u, p) => ({Authorization: "Basic " + Buffer.from(`${u}:${p}`).toString("base64")});

async function startHydrator(env) {
    const child = spawn(process.execPath, [path.join(__dirname, process.env.SERVER || "server.js")], {
        env: {...process.env, ...env},
        stdio: ["ignore", "pipe", "pipe"],
    });
    await new Promise((resolve) => child.stdout.on("data", (d) => d.toString().includes("listening") && resolve()));
    return child;
}

let kratos, hydra;
test.before(async () => {
    kratos = await listen((req, res) => {
        kratosSeen.push(req.url);
        if (req.url === `/admin/identities/${USER_ID}`) {
            res.writeHead(200, {"Content-Type": "application/json"});
            res.end(JSON.stringify(identity));
        } else if (req.url.startsWith("/admin/identities/boom")) {
            res.writeHead(500);
            res.end("db password=secret leaked in error");
        } else {
            res.writeHead(404);
            res.end("{}");
        }
    });
    hydra = await listen((req, res) => {
        if (req.url === `/admin/clients/${CLIENT_ID}`) {
            res.writeHead(200, {"Content-Type": "application/json"});
            res.end(JSON.stringify({client_id: CLIENT_ID, client_secret: "s", metadata: {organization_id: "org-m2m"}}));
        } else {
            res.writeHead(404);
            res.end("{}");
        }
    });
});
test.after(() => {
    kratos.close();
    hydra.close();
});

function envFor(extra) {
    return {
        KRATOS_ADMIN_URL: `http://127.0.0.1:${kratos.address().port}`,
        HYDRA_ADMIN_URL: `http://127.0.0.1:${hydra.address().port}`,
        ...extra,
    };
}

test("with a password: auth, subject check, pick list, M2M, generic errors", async (t) => {
    const child = await startHydrator(envFor({HYDRATE_BASIC_PASSWORD: "pw"}));
    t.after(() => child.kill());
    const ok = basic("oathkeeper", "pw");

    await t.test("no credential -> 401", async () => {
        assert.strictEqual((await post("/hydrate", {subject: USER_ID})).status, 401);
    });
    await t.test("wrong password -> 401", async () => {
        assert.strictEqual((await post("/hydrate", {subject: USER_ID}, basic("oathkeeper", "nope"))).status, 401);
    });
    await t.test("wrong user -> 401", async () => {
        assert.strictEqual((await post("/hydrate", {subject: USER_ID}, basic("x", "pw"))).status, 401);
    });
    await t.test("path injection subject -> 400, Kratos never called", async () => {
        kratosSeen = [];
        for (const s of ["../../admin/identities", "a/b", "", 42, "x?y=1", "a b"]) {
            assert.strictEqual((await post("/hydrate", {subject: s}, ok)).status, 400, String(s));
        }
        assert.deepStrictEqual(kratosSeen, []);
    });
    await t.test("bearer path: only the pick list", async () => {
        const r = await post("/hydrate", {subject: USER_ID, extra: {}, header: {h: ["1"]}, match_context: {url: "u"}}, ok);
        assert.strictEqual(r.status, 200);
        assert.deepStrictEqual(r.body.extra.identity, {
            traits: {email: "a@example.test", person_uuid: "p", applicant_uuid: "ap"},
            metadata_admin: {groups: ["admins"], tenant_id: "t-1", type: "staff"},
            organization_id: "org-1",
        });
        assert.deepStrictEqual(r.body.match_context, {url: "u"});
        assert.deepStrictEqual(r.body.header, {h: ["1"]});
    });
    await t.test("cookie path: session identity kept, metadata_admin picked", async () => {
        const session = {id: USER_ID, traits: {email: "a@example.test"}};
        const r = await post("/hydrate", {subject: USER_ID, extra: {identity: session}}, ok);
        assert.strictEqual(r.status, 200);
        assert.deepStrictEqual(r.body.extra.identity.metadata_admin, {groups: ["admins"], tenant_id: "t-1", type: "staff"});
        assert.deepStrictEqual(r.body.extra.identity.traits, {email: "a@example.test"});
    });
    await t.test("M2M client: client_id marker and organization, no client secret", async () => {
        const r = await post("/hydrate", {subject: CLIENT_ID, extra: {}}, ok);
        assert.strictEqual(r.status, 200);
        assert.deepStrictEqual(r.body.extra.identity, {client_id: CLIENT_ID, organization_id: "org-m2m", traits: {}, metadata_admin: {}});
        assert.ok(!JSON.stringify(r.body).includes("client_secret"));
    });
    await t.test("unknown subject: 200, no identity added", async () => {
        const r = await post("/hydrate", {subject: "99999999-2222-4333-8444-555555555555", extra: {}}, ok);
        assert.strictEqual(r.status, 200);
        assert.strictEqual(r.body.extra.identity, undefined);
    });
    await t.test("body over 64 KiB -> 413", async () => {
        const r = await post("/hydrate", {subject: USER_ID, pad: "x".repeat(70 * 1024)}, ok);
        assert.strictEqual(r.status, 413);
    });
    await t.test("upstream error: 502 with a generic body", async () => {
        const r = await post("/hydrate", {subject: "boom", extra: {}}, ok);
        assert.strictEqual(r.status, 502);
        assert.deepStrictEqual(r.body, {error: "upstream error"});
    });
});

test("without a password: open as before (opt-in)", async (t) => {
    const child = await startHydrator(envFor({HYDRATE_BASIC_PASSWORD: ""}));
    t.after(() => child.kill());
    const r = await post("/hydrate", {subject: USER_ID, extra: {}});
    assert.strictEqual(r.status, 200);
    assert.strictEqual(r.body.extra.identity.traits.email, "a@example.test");
    assert.strictEqual(r.body.extra.identity.credentials, undefined);
});
