#!/usr/bin/env node
// Day 108 lab. What breaks while a new version replaces an old one?
// Only needs Node 18+. Takes about 1 minute. Usage: node 108-deploy-lab.js
// Parts A and B use real processes and real HTTP on 127.0.0.1. Part C runs real merge logic in one process.
const http = require('http'), { fork } = require('child_process');
const sleep = ms => new Promise(r => setTimeout(r, ms));
const N = 8, BASE = 7100;

// ---------- one app server (child process) ----------
if (process.argv[2] === 'server') {
  const [, , , port, version, mode, keepOld] = process.argv;
  let ready = true;
  const s = http.createServer((q, r) => {
    r.setHeader('connection', 'close');               // one connection per request keeps the lab simple
    if (q.url === '/ready') { r.statusCode = ready ? 200 : 503; return r.end(); }
    if (q.url === '/') return r.end(version);          // the page: it names the version of its own files
    if (q.url.startsWith('/assets/')) {                // a file whose name contains its version
      const v = q.url.split('-')[1];
      r.statusCode = v === version || keepOld === 'yes' ? 200 : 404; return r.end();
    }
    setTimeout(() => r.end('ok'), Math.random() < 0.05 ? 1500 : 50);   // 5% of requests are slow, like an export
  });
  s.listen(+port, '127.0.0.1', () => process.send('up'));
  process.on('SIGTERM', async () => {
    if (mode === 'drain') { ready = false; await sleep(1500); }  // say "no more", but keep serving until the balancer has noticed
    s.close(() => process.exit(0));                              // stop accepting, finish what is in progress
    if (mode === 'cut') process.exit(0);                         // or just leave
  });
  return;
}

const start = (i, version, mode, keepOld = 'no') => new Promise(res => {
  const p = fork(__filename, ['server', BASE + i, version, mode, keepOld]); p.once('message', () => res(p));
});
const stop = p => new Promise(res => { p.once('exit', res); p.kill('SIGTERM'); });

// ---------- the load balancer: round robin, asks every server "are you ready?" once a second ----------
function balancer() {
  const healthy = Array(N).fill(true); let k = 0;
  const probe = i => new Promise(res => {
    const q = http.get({ port: BASE + i, host: '127.0.0.1', path: '/ready', agent: false, timeout: 500 }, r => { r.resume(); res(r.statusCode === 200); });
    q.on('error', () => res(false)); q.on('timeout', () => q.destroy());
  });
  const t = setInterval(() => { for (let i = 0; i < N; i++) probe(i).then(v => healthy[i] = v); }, 1000);
  const pick = () => { for (let j = 0; j < N; j++) { const i = k++ % N; if (healthy[i]) return i; } return k++ % N; };
  const get = (path, i = pick()) => new Promise(res => {
    let b = '';
    http.get({ port: BASE + i, host: '127.0.0.1', path, agent: false }, r => {
      r.on('data', d => b += d); r.on('end', () => res({ code: r.statusCode, body: b })); r.on('error', () => res({ code: 'cut off' }));
    }).on('error', e => res({ code: e.code === 'ECONNREFUSED' ? 'refused' : 'cut off' }));
  });
  return { get, pick, close: () => clearInterval(t) };
}

async function partA() {
  console.log(`A. Replace ${N} servers one at a time under 400 requests/s. Same new code each time, only the goodbye differs`);
  for (const [mode, name] of [['cut', 'exit at once'], ['finish', 'finish current requests, refuse new ones'], ['drain', 'report "not ready", wait 1.5 s, then finish']]) {
    const ps = await Promise.all([...Array(N)].map((_, i) => start(i, 'v1', mode))), lb = balancer(), tally = {}, open = [];
    let total = 0, on = true; const t0 = Date.now();
    const tick = setInterval(() => {                    // catch up to the schedule, so slow timers do not lower the load
      while (on && total < (Date.now() - t0) * 0.4) { total++; open.push(lb.get('/work').then(r => tally[r.code] = (tally[r.code] || 0) + 1)); }
    }, 5);
    await sleep(500);
    for (let i = 0; i < N; i++) { await stop(ps[i]); ps[i] = await start(i, 'v2', mode); await sleep(1200); }
    on = false; clearInterval(tick); await Promise.all(open); lb.close();
    const secs = ((Date.now() - t0) / 1000).toFixed(0), bad = total - (tally[200] || 0);
    console.log(`  ${name.padEnd(44)} ${String(bad).padStart(4)} of ${total} failed (refused ${tally.refused || 0}, cut off ${tally['cut off'] || 0}), ${secs} s`);
    await Promise.all(ps.map(p => { p.kill('SIGKILL'); return new Promise(r => p.once('exit', r)); }));
  }
}

async function partB() {
  console.log(`B. Half the servers run v2. A visitor loads the page, then the page asks for 1 file, or 5, named after its version`);
  for (const [keepOld, pin, name] of [['no', false, 'each request goes to any server'], ['no', true, 'visitor pinned to one server'], ['yes', false, 'any server, every server keeps both sets of files']]) {
    const ps = await Promise.all([...Array(N)].map((_, i) => start(i, i % 2 ? 'v2' : 'v1', 'cut', keepOld))), lb = balancer();
    const out = [];
    for (const files of [1, 5]) {
      let broken = 0; const V = 2000;
      for (let v = 0; v < V; v += 50) await Promise.all([...Array(50)].map(async () => {
        const at = () => Math.floor(Math.random() * N), home = at();
        const page = await lb.get('/', home); let ok = true;
        for (let f = 0; f < files; f++) if ((await lb.get(`/assets/chunk${f}-${page.body}`, pin ? home : at())).code !== 200) ok = false;
        if (!ok) broken++;
      }));
      out.push(`${files} file${files > 1 ? 's' : ''}: ${broken} of ${V} visitors broken`);
    }
    console.log(`  ${name.padEnd(50)} ${out.join(', ')}`); lb.close();
    await Promise.all(ps.map(p => { p.kill('SIGKILL'); return new Promise(r => p.once('exit', r)); }));
  }
}

function partC() {
  console.log('C. 1,000 saved scenes, each with a new "bloom" setting. 30% are then opened and autosaved by a tab still running old code');
  const oldRead = (d, keep) => { const { id, color, rev, ...rest } = d; return { id, color, rev, ...(keep ? { _unknown: rest } : {}) }; };   // the old code knows 3 fields
  const oldWrite = m => { const { _unknown, ...known } = m; return JSON.stringify({ ..._unknown, ...known }); };
  for (const [how, name] of [['drop', 'old code writes back only the fields it knows'], ['keep', 'old code carries unknown fields along'], ['refuse', 'server refuses saves from a too-old format']]) {
    let lost = 0, refused = 0, errors = 0;
    for (let i = 0; i < 1000; i++) {
      let stored = JSON.stringify({ id: i, color: 'red', rev: 1, format: 2, bloom: 0.8 });
      if (i % 10 < 3) try {
        const m = oldRead(JSON.parse(stored), how === 'keep'); m.color = 'blue'; m.rev++;
        const writerFormat = 1;
        if (how === 'refuse' && writerFormat < JSON.parse(stored).format) refused++; else stored = oldWrite(m);
      } catch { errors++; }
      if (JSON.parse(stored).bloom === undefined) lost++;
    }
    console.log(`  ${name.padEnd(50)} bloom lost in ${lost}, saves refused ${refused}, errors raised ${errors}`);
  }
}

function partD() {
  console.log('D. Simulation: the new version fails 1% of its requests. 1,000 requests/s total. Rollback starts at the 5th failure seen on the new version, and takes 60 s');
  let seed = 7; const rnd = () => (seed = (seed * 48271) % 2147483647) / 2147483647;
  for (const share of [1, 0.25, 0.05, 0.01]) {
    const R = 400, bad = [], when = [];
    for (let r = 0; r < R; r++) {
      let failed = 0, t = 0, caught = null;
      while (caught === null || t < caught + 60) {
        t++; const n = 1000 * share; for (let j = 0; j < n; j++) if (rnd() < 0.01) failed++;
        if (caught === null && failed >= 5) caught = t;
      }
      bad.push(failed); when.push(caught);
    }
    const mid = a => a.sort((x, y) => x - y)[R / 2];
    console.log(`  new version gets ${String(share * 100).padStart(3)}% of traffic: noticed after ${String(mid(when)).padStart(3)} s, ${String(mid(bad)).padStart(4)} failed requests in total (typical run)`);
  }
}
(async () => { await partA(); await partB(); partC(); partD(); process.exit(0); })();
