#!/usr/bin/env bash
# Day 103 lab. How do you log someone out when every server checks tickets by itself?
# Real ES256 tokens, a real Redis, a real Postgres. Needs node 20+, redis-server, Postgres 16+.
# Run as a non-root user. Uses ports 6421 (Redis) and 6422 (Postgres).
# Everything lives in a fresh temp folder that is removed at the end.
# Usage: PGBIN=/usr/lib/postgresql/16/bin bash 103-logout-lab.sh
export PATH="${PGBIN:-/usr/lib/postgresql/16/bin}:$PATH" PGUSER=postgres
W=$(mktemp -d /var/tmp/logoutlab.XXXXXX); cd "$W" || exit 1; R=
trap '[ -n "$R" ] && kill $R 2>/dev/null; [ -d "$W/pg" ] && pg_ctl -D "$W/pg" -m immediate stop >/dev/null 2>&1; cd /; rm -rf "$W"' EXIT
redis-server --port 6421 --bind 127.0.0.1 --save '' --appendonly no --dir "$W" >/dev/null & R=$!
until redis-cli -p 6421 ping >/dev/null 2>&1; do sleep .1; done

cat > lab.mjs <<'JS'
import crypto from 'node:crypto'; import net from 'node:net';
const sleep=ms=>new Promise(r=>setTimeout(r,ms)), now=()=>performance.now();
// --- tiny Redis client (one connection, replies in order) ---
function redis(onPush){const s=net.connect(6421,'127.0.0.1');s.setNoDelay(true);let b='',q=[];
  s.on('data',d=>{b+=d;for(;;){const r=parse(b);if(!r)return;b=b.slice(r[1]);
    if(onPush&&Array.isArray(r[0])&&r[0][0]==='message')onPush(r[0][2]);else q.shift()?.(r[0]);}});
  const c=(...a)=>new Promise(r=>{q.push(r);s.write(`*${a.length}\r\n`+a.map(x=>`$${Buffer.byteLength(x)}\r\n${x}\r\n`).join(''))});
  c.end=()=>s.destroy();return c;}
function parse(b,i=0){const e=b.indexOf('\r\n',i);if(e<0)return;const t=b[i],v=b.slice(i+1,e);i=e+2;
  if(t==='$'){if(v==='-1')return[null,i];const n=+v;return b.length<i+n+2?undefined:[b.slice(i,i+n),i+n+2];}
  if(t==='*'){const o=[];for(let k=0;k<+v;k++){const r=parse(b,i);if(!r)return;o.push(r[0]);i=r[1];}return[o,i];}
  return[v,i];}
// --- tokens ---
const b64=x=>Buffer.from(x).toString('base64url');
const newKey=kid=>({kid,...crypto.generateKeyPairSync('ec',{namedCurve:'P-256'})});
const sign=(k,claims)=>{const h=b64(JSON.stringify({alg:'ES256',kid:k.kid}))+'.'+b64(JSON.stringify(claims));
  return h+'.'+crypto.sign('sha256',Buffer.from(h),{key:k.privateKey,dsaEncoding:'ieee-p1363'}).toString('base64url');};
const kidOf=t=>JSON.parse(Buffer.from(t.split('.')[0],'base64url')).kid;
const check=(t,pub)=>{const[h,p,s]=t.split('.');
  if(!crypto.verify('sha256',Buffer.from(h+'.'+p),{key:pub,dsaEncoding:'ieee-p1363'},Buffer.from(s,'base64url')))return null;
  const c=JSON.parse(Buffer.from(p,'base64url'));return c.exp>Date.now()?c:null;};
const pct=(a,p)=>a.sort((x,y)=>x-y)[Math.floor(a.length*p)];
const K=newKey('k1');const rc=redis();

console.log('=== 1. What one check costs');
{const t=sign(K,{sub:'u1',sid:'s1',exp:Date.now()+3.6e6});let n=0,s=now();while(now()-s<2000){check(t,K.publicKey);n++;}
 console.log(`verify an ES256 token: ${Math.round(n/2)} per second on one core, no network`);
 await rc('SET','sess:s1','u1');const l=[];for(let i=0;i<20000;i++){const a=now();await rc('GET','sess:s1');l.push(now()-a);}
 console.log(`session lookup in Redis, same machine, one at a time: p50 ${pct(l,.5).toFixed(3)} ms, p99 ${pct(l,.99).toFixed(3)} ms`);
 const h=[];for(let i=0;i<15;i++){const a=now();crypto.scryptSync('correct horse','salt'+i,32,{N:2**17,r:8,p:1,maxmem:2**28});h.push(now()-a);}
 console.log(`hash one password (scrypt N=2^17, r=8, 128 MB): median ${pct(h,.5).toFixed(0)} ms of one core`);}

console.log('=== 2. The logout gap (token life shortened to 5 s)');
{const denied=new Set();const sub=redis(m=>denied.add(m));await sub('SUBSCRIBE','logout');
 await rc('SET','sess:s2','u2');const t=sign(K,{sub:'u2',sid:'s2',exp:Date.now()+5000});
 const servers={
  'A. token only':async()=>!!check(t,K.publicKey),
  'B. session lookup every request':async()=>!!await rc('GET','sess:s2'),
  'C. token + pushed denylist':async()=>{const c=check(t,K.publicKey);return!!c&&!denied.has(c.sid);}};
 await sleep(1000);await rc('DEL','sess:s2');const z=now();await rc('PUBLISH','logout','s2');
 await Promise.all(Object.entries(servers).map(async([n,f])=>{let ok=0,last=0;while(now()-z<5000){if(await f()){ok++;last=now()-z;}await sleep(10);}
  console.log(`${n}: ${ok} requests accepted after logout, last one at ${last.toFixed(0)} ms`);}));
 // the push channel fails: same denylist, message never delivered
 sub.end();await sleep(100);await rc('SET','sess:s3','u3');const t3=sign(K,{sub:'u3',sid:'s3',exp:Date.now()+2000});
 await rc('PUBLISH','logout','s3');await sleep(200);const c=check(t3,K.publicKey);
 console.log(`C with the push channel down: logged-out token accepted = ${!!c&&!denied.has(c.sid)}`);}

console.log('=== 3. Denylist size');
{const mem=async()=>+/used_memory:(\d+)/.exec(await rc('INFO','memory'))[1];const a=await mem();let p=[];
 for(let i=0;i<1e6;i++){p.push(rc('SET','deny:'+crypto.randomUUID(),'1','EX','3600'));if(p.length===10000){await Promise.all(p);p=[];}}
 const m=await mem()-a;console.log(`1,000,000 denied sessions with expiry: ${(m/1e6).toFixed(0)} MB, ${Math.round(m/1e6)} bytes each`);await rc('FLUSHALL');}

console.log('=== 4. Key rotation: 50 servers, each caches public keys for 3 s');
async function rotation(standby){
 let k1=newKey('old'),k2=newKey('new'),published=[k1],signer=k1,fetches=0;
 const srv=[...Array(50)].map(()=>({at:-Math.random()*3000,keys:new Map([['old',k1.publicKey]])}));
 const s0=now();srv.forEach(s=>s.at=s0+s.at);
 const verify=(s,t)=>{if(now()-s.at>3000){s.keys=new Map(published.map(k=>[k.kid,k.publicKey]));s.at=now();fetches++;}
  const pub=s.keys.get(kidOf(t));return!!pub&&!!check(t,pub);};
 let bad=0,tot=0,badOld=0,totOld=0;const hist=[];const events=standby
  ?[[500,()=>published=[k1,k2]],[4000,()=>signer=k2],[9500,()=>published=[k2]]]
  :[[500,()=>{published=[k2];signer=k2;}]];
 const s=now();while(now()-s<10000){while(events.length&&now()-s>events[0][0])events.shift()[1]();
  const fresh=sign(signer,{sub:'u',exp:Date.now()+2000});
  hist.push([now(),fresh]);while(hist.length>1&&now()-hist[1][0]>1500)hist.shift(); // hist[0] is about 1.5 s old
  for(const v of srv){tot++;if(!verify(v,fresh))bad++;totOld++;if(!verify(v,hist[0][1]))badOld++;}await sleep(20);}
 return`rejected ${bad} of ${tot} brand-new tokens, ${badOld} of ${totOld} tokens issued up to 1.5 s earlier`;}
console.log('swap the key in one step:  '+await rotation(false));
console.log('publish, wait, sign, wait, remove:  '+await rotation(true));

console.log('=== 5. Unknown key id: refetch on miss (simulation)');
{const run=cool=>{let f=0,last=-1e9;for(let i=0;i<10000;i++){const t=i*0.1; // 10,000 junk tokens in 1 simulated second
  if(t-last>=cool){f++;last=t;}}return f;};
 console.log(`10,000 junk tokens in 1 simulated second: no cooldown ${run(0)} key fetches, 30 s cooldown ${run(30000)}`);}

console.log('=== 6. Refresh race: two tabs send the same refresh token together, 1,000 users (simulation)');
async function race(graceMs){let out=0;for(let u=0;u<1000;u++){
  const fam={live:true,cur:'r0',prev:null,prevAt:0,n:0};
  const refresh=async tok=>{await sleep(Math.random()*4);if(!fam.live)return null;
   if(tok===fam.cur){fam.prev=fam.cur;fam.prevAt=now();fam.cur='r'+(++fam.n);return fam.cur;}
   if(tok===fam.prev&&now()-fam.prevAt<graceMs)return fam.cur;   // honest retry
   fam.live=false;return null;};                                  // looks like theft
  await Promise.all([refresh('r0'),refresh('r0')]);if(!fam.live)out++;}return out;}
console.log(`strict single use: ${await race(0)} of 1000 honest users logged out`);
console.log(`10 s grace window: ${await race(10000)} of 1000 honest users logged out`);
rc.end();
JS
node lab.mjs

echo "=== 7. Checking the session inside Postgres RLS (200,000 rows owned by one user)"
initdb -D pg -U postgres -A trust >/dev/null
printf "port=6422\nlisten_addresses='127.0.0.1'\nunix_socket_directories='%s'\nmax_parallel_workers_per_gather=0\njit=off\n" "$W" >> pg/postgresql.conf
pg_ctl -D pg -l pg.log -w start >/dev/null
q(){ psql -h 127.0.0.1 -p 6422 -d postgres -XqAt -v ON_ERROR_STOP=1 -c "$1"; }
q "create table sessions(id uuid primary key, user_id int)"
q "insert into sessions select gen_random_uuid(), g from generate_series(1,100000) g"
q "create table scenes(id bigserial primary key, owner int, body text)"
q "insert into scenes(owner,body) select 7,'scene '||g from generate_series(1,200000) g"
q "create function session_alive() returns boolean language sql stable security definer set search_path=public as 'select exists(select 1 from sessions where id = current_setting(''app.sid'')::uuid)'"
q "create role app"; q "grant select on scenes to app"; q "alter table scenes enable row level security"
q "vacuum analyze sessions"; q "vacuum analyze scenes"
SID=$(q "select id from sessions where user_id=7")
run(){ q "drop policy if exists p on scenes" 2>/dev/null; q "create policy p on scenes for select to app using ($2)"
 for _ in 1 2 3 4 5; do psql -h 127.0.0.1 -p 6422 -d postgres -XqAt -c "set role app" -c "set app.sid='$SID'" -c "explain (analyze,timing off) select count(*) from scenes" | sed -n 's/Execution Time: //p'; done | sort -n | sed -n 3p | sed "s/^/$1: median /"; }
run "owner check only                " "owner=7"
run "plus session check, per row     " "owner=7 and session_alive()"
run "plus session check, once a query" "owner=7 and (select session_alive())"
q "delete from sessions where id='$SID'"
echo "rows visible after the session row is deleted: $(psql -h 127.0.0.1 -p 6422 -d postgres -XqAt -c "set role app" -c "set app.sid='$SID'" -c "select count(*) from scenes")"
