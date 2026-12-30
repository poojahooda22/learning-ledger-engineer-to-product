// Day 109 lab: envelope encryption, key caches, and what happens when the key service goes away.
// Needs only Node 18+. Run: node 109-key-lab.js   (about 5 seconds)
// Toy code for learning. Do not use it to protect real data.
const c = require("node:crypto");
const http = require("node:http");
const ms = (t0) => Number(process.hrtime.bigint() - t0) / 1e6;
const now = () => process.hrtime.bigint();
const sleep = (t) => new Promise((r) => setTimeout(r, t));

function seal(key, plain, aad = "") {
  const iv = c.randomBytes(12);
  const e = c.createCipheriv("aes-256-gcm", key, iv).setAAD(Buffer.from(aad));
  const body = Buffer.concat([e.update(plain), e.final()]);
  return Buffer.concat([iv, e.getAuthTag(), body]);
}
function open(key, box, aad = "") {
  const d = c.createDecipheriv("aes-256-gcm", key, box.subarray(0, 12)).setAAD(Buffer.from(aad));
  d.setAuthTag(box.subarray(12, 28));
  return Buffer.concat([d.update(box.subarray(28)), d.final()]);
}

// ---- a tiny key service: holds the master key, takes 3 ms, only unwraps small keys ----
const MASTER = c.randomBytes(32);
let kmsCalls = 0;
const kms = http.createServer((req, res) => {
  const parts = [];
  req.on("data", (d) => parts.push(d)).on("end", () => {
    kmsCalls++;
    setTimeout(() => res.end(open(MASTER, Buffer.concat(parts), req.headers["x-context"])), 3);
  });
});
const agent = new http.Agent({ keepAlive: true, maxSockets: 256 });
const unwrap = (port, wrapped, ctx) => new Promise((ok, bad) => {
  const r = http.request({ port, agent, method: "POST", headers: { "x-context": ctx } }, (res) => {
    const parts = []; res.on("data", (d) => parts.push(d)).on("end", () => ok(Buffer.concat(parts)));
  });
  r.on("error", bad); r.end(wrapped);
});
async function pool(n, width, fn) {
  let i = 0;
  await Promise.all(Array.from({ length: width }, async () => { while (i < n) await fn(i++); }));
}

async function partA(port) {
  console.log("\nA. 20,000 reads of 4 KB objects, 100 customers, 64 at a time");
  const tenants = Array.from({ length: 100 }, (_, t) => {
    const dek = c.randomBytes(32), ctx = "customer:" + t;
    return { ctx, wrapped: seal(MASTER, dek, ctx), box: seal(dek, c.randomBytes(4096), ctx) };
  });
  for (const mode of ["ask the key service every time", "cache each customer's data key"]) {
    kmsCalls = 0; const cache = new Map(), lat = [], t0 = now();
    await pool(20000, 64, async (i) => {
      const s = now(), t = tenants[i % 100];
      let k = mode[0] === "c" ? cache.get(t.ctx) : null;
      if (!k) { k = await unwrap(port, t.wrapped, t.ctx); cache.set(t.ctx, k); }
      open(k, t.box, t.ctx); lat.push(ms(s));
    });
    lat.sort((a, b) => a - b);
    console.log(`  ${mode}: ${kmsCalls} key calls, ${ms(t0).toFixed(0)} ms total, median ${lat[10000].toFixed(3)} ms`);
  }
}

async function partB(port) {
  console.log("\nB. One popular key expires while 500 requests are in flight");
  const dek = c.randomBytes(32), wrapped = seal(MASTER, dek, "hot");
  kmsCalls = 0;
  let key = null;
  await Promise.all(Array.from({ length: 500 }, async () => { if (!key) key = await unwrap(port, wrapped, "hot"); }));
  console.log(`  everyone asks for themselves: ${kmsCalls} key calls`);
  kmsCalls = 0; let flight = null;
  await Promise.all(Array.from({ length: 500 }, () => (flight ??= unwrap(port, wrapped, "hot"))));
  console.log(`  one asks, the rest wait:      ${kmsCalls} key call`);
}

function partC() {
  console.log("\nC. Change the master key: re-lock small keys, or re-encrypt the data (400 objects of 1 MB)");
  const N = 400, m1 = c.randomBytes(32), m2 = c.randomBytes(32), data = c.randomBytes(1 << 20);
  const rows = Array.from({ length: N }, () => { const d = c.randomBytes(32); return { w: seal(m1, d), box: seal(d, data) }; });
  const backup = rows[0].w;
  let t0 = now(), bytes = 0;
  for (const r of rows) { r.w = seal(m2, open(m1, r.w)); bytes += r.w.length; }
  console.log(`  re-lock the data keys: ${ms(t0).toFixed(1)} ms, ${(bytes / 1024).toFixed(0)} KB rewritten`);
  const oldStillWorks = open(open(m1, backup), rows[0].box).equals(data);
  console.log(`  old master key + old backup of the locked key still opens today's data: ${oldStillWorks}`);
  t0 = now(); bytes = 0;
  for (const r of rows) { const d = c.randomBytes(32); r.box = seal(d, open(open(m2, r.w), r.box)); r.w = seal(m2, d); bytes += r.box.length; }
  console.log(`  re-encrypt the data:   ${ms(t0).toFixed(0)} ms, ${(bytes / 2 ** 20).toFixed(0)} MB rewritten`);
  let blocked = false; try { open(open(m1, backup), rows[0].box); } catch { blocked = true; }
  console.log(`  after re-encrypting, the old pair is blocked: ${blocked}`);
}

function partD() {
  console.log("\nD. Moving a locked value to another customer's row");
  const k = c.randomBytes(32), secret = Buffer.from("acme-api-key");
  const swap = (aad) => { try { return "opens: " + open(k, seal(k, secret, aad ? "customer:acme" : ""), aad ? "customer:evil" : ""); } catch { return "refused"; } };
  console.log("  no context:   " + swap(false)); console.log("  with context: " + swap(true));
  console.log("   Using the same key AND the same nonce twice");
  const iv = c.randomBytes(12), enc = (p) => c.createCipheriv("aes-256-gcm", k, iv).update(p);
  const a = Buffer.from("public-text-that-I-know"), b = Buffer.from("secret=hunter2-prod-key");
  const ea = enc(a), eb = enc(b);
  console.log("  recovered without any key: " + Buffer.from(ea.map((x, i) => x ^ eb[i] ^ a[i])));
}

// ---- E and F are SIMULATIONS with made-up inputs ----
function partE() {
  console.log("\nE. SIMULATION: key service fully down. Share of requests that fail during the outage");
  console.log("   10,000 cached keys, equal traffic. 'early' = refresh at half the lifetime, use until the end");
  const rows = [];
  for (const [ttl, name] of [[60, "1 min"], [300, "5 min"], [3600, "1 hour"]]) for (const early of [false, true]) {
    const row = { lifetime: name, refresh: early ? "early" : "at expiry" };
    for (const [D, dn] of [[120, "2 min outage"], [1500, "25 min outage"]]) {
      let lost = 0;
      for (let i = 0; i < 10000; i++) {
        const u = (i + 0.5) / 10000, left = early ? ttl / 2 + u * ttl / 2 : u * ttl;
        lost += Math.max(0, D - left) / D;
      }
      row[dn] = (lost / 100).toFixed(1) + "%";
    }
    rows.push(row);
  }
  console.table(rows);
}

function partF() {
  console.log("\nF. SIMULATION: the key service comes back, and every cache is empty");
  console.log("   40 app servers, 500 keys each, 4,000 requests/s, callers give up after 1 s and try 3 times");
  // The service answers in order of arrival. It cannot know that a caller has given up.
  function run({ cap, polite }) {
    let seed = 7; const rnd = () => (seed = (seed * 48271) % 2147483647) / 2147483647;
    const S = 40, K = 500, STEP = 0.01;
    const have = Array.from({ length: S }, () => new Uint8Array(K)), busy = Array.from({ length: S }, () => new Map());
    let q = [], head = 0, filled = 0, budget = 0, wasted = 0, calls = 0; const later = [];
    const ask = (t, s, k, tries) => { q.push({ t, s, k }); calls++; if (!polite && tries < 3) later.push({ at: t + 1, s, k, tries: tries + 1 }); };
    let lh = 0, done = null;
    for (let t = 0; t < 120; t += STEP) {
      while (lh < later.length && later[lh].at <= t) { const r = later[lh++]; if (!have[r.s][r.k]) ask(t, r.s, r.k, r.tries); }
      for (let i = 0; i < 4000 * STEP; i++) {
        const s = Math.floor(rnd() * S), k = Math.floor(rnd() * K);
        if (have[s][k]) continue;
        if (!polite) ask(t, s, k, 1);
        else { const b = busy[s]; for (const [kk, tt] of b) if (t - tt > 1) b.delete(kk); if (!b.has(k) && b.size < 10) { b.set(k, t); ask(t, s, k, 3); } }
      }
      budget += cap * STEP;
      while (budget >= 1 && head < q.length) {
        const r = q[head++]; budget--;
        if (t - r.t > 1) { wasted++; continue; }          // answered, but nobody is listening
        busy[r.s].delete(r.k); if (!have[r.s][r.k]) { have[r.s][r.k] = 1; filled++; }
      }
      if (head >= q.length) budget = Math.min(budget, 1);
      if (done === null && filled >= 0.9 * S * K) done = t;
    }
    return { "key service": cap + "/s", clients: polite ? "one per key, max 10 waiting" : "everyone retries", "keys loaded after 2 min": (100 * filled / (S * K)).toFixed(0) + "%", "90% loaded after": done === null ? "never" : done.toFixed(0) + " s", "calls sent": calls, "answers wasted": wasted };
  }
  console.table([run({ cap: 1000 }), run({ cap: 2000 }), run({ cap: 1000, polite: true })]);
}

kms.listen(0, async () => {
  const { port } = kms.address();
  await partA(port); await partB(port); partC(); partD(); partE(); partF();
  await sleep(50); agent.destroy(); kms.close();
});
