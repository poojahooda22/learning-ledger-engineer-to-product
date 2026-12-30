# Day 109: How do you lock everything, when every read then depends on one key service?

**Date:** 2026-12-30
**Difficulty:** Advanced (builds on caching Day 19, multi-tenancy Day 67, data deletion Day 90, token keys Day 103)
**Topic:** Envelope encryption and key management at scale.
**Stack relevance:** The day a customer gives you an API key to store, you own this problem. See section 6.
**Lab:** [labs/109-key-lab.js](labs/109-key-lab.js). It needs only Node, and takes about 5 seconds.

**How to read the claims:**
- **LAB** = I ran it today. I ran the lab twice, and the numbers are from the first run. The second was close.
- **SIMULATION** = a small model with made-up inputs, not a real system.
- **SOURCE** = stated in the linked page. **I read all of these only as search excerpts today,** because this environment blocked every page I tried to open.
- **MEMORY** = standard knowledge I did not re-check today.
- **INFERENCE** = my own reasoning or arithmetic.

---

## 0. Seven words you need

- **Encryption at rest:** data is scrambled on disk. A stolen disk is useless without the key.
- **Data key:** a small key (32 bytes) that locks the real data.
- **Master key:** a key that locks only other keys.
- **Wrapping:** locking a key with another key. *Putting your house key in a locked box.*
- **KMS (key management service):** the service that holds master keys. It never hands them out. You send it a locked data key, and it sends back the open one.
- **Envelope encryption:** data locked by a data key, and that data key locked by a master key. The locked data key is stored next to the data.
- **Nonce:** a number used once. It makes each encryption different, even with the same key.

The lesson in one sentence: **encryption turns a big secret (the data) into a small secret (the key), and now everything you own depends on reaching that small secret.**

---

## 1. The company and the breaking number

**Google** encrypts stored data by default. Its internal KMS handles **about 10 million requests a second** (SOURCE, 2018 slides). A talk abstract says that is more than Gmail, or any other single Google service, receives (SOURCE).

On **24 January 2014**, Gmail went down.
- A scheduled job merged the KMS configuration files. A bug cut the merged file short (SOURCE).
- The short file was pushed to **every location at once** (SOURCE).
- One summary says about 25 minutes for most users, and up to 55 minutes for about 10% (SOURCE). The Google talk says 15 minutes to 2 hours, depending on where you were (SOURCE).

Gmail's data was fine. **It was simply locked, and nobody could reach the key.**

**The breaking number: 10 million key requests a second, with a target of more than 99.9995% answered** (SOURCE).
- As time, that target allows about **2.6 minutes of failure a year** (INFERENCE).
- One 25 minute outage spends almost 10 years of that allowance (INFERENCE).

Why so strict? Every encrypted system sits on top of it. A service cannot be more available than something it needs on every read.

---

## 2. Why the naive design dies

There are two natural first versions. They fail in opposite ways.

### Version A: one key, in an environment variable

It is fast and simple. It breaks quietly:

1. **One leak opens everything.** In the **CircleCI** breach (reported January 2023), the stolen data was encrypted at rest. The attacker also took the keys **from a running process** (SOURCE). Customers were told to replace every secret stored there (SOURCE).
2. **Changing the key means rewriting all the data.** So nobody ever changes it.
3. **One key gets used too many times.** AES-GCM is the usual cipher. With random nonces, the standard limit is about **4.3 billion encryptions per key** (SOURCE). At 10 million a second, one key reaches that in about **7 minutes** (INFERENCE).

### Version B: ask the KMS for every object

This is safer, but every read now makes a network call. I read 20,000 objects of 4 KB, for 100 customers, 64 at a time. My toy KMS takes 3 ms to answer (LAB):

| | Key calls | Total time | Typical read |
|---|---|---|---|
| Ask every time | 20,000 | 1,993 ms | 5.8 ms |
| Keep each customer's data key in memory | **163** | **169 ms** | **0.004 ms** |

The unlocking itself costs almost nothing. The **trip** costs everything.

- **You hit a limit.** AWS KMS limits requests per account and region. AWS's own example uses 10,000 a second (SOURCE). Third-party pages list 100,000 for the biggest regions (SOURCE), which I could not confirm with AWS.
- If one page loads 40 encrypted objects, 10,000 a second is only **250 page views a second** (INFERENCE).
- **That limit is shared.** A nightly export can use it up, and then the login page cannot read its data.
- *Every hotel guest must walk to the front desk each time they open their own door. Then the receptionist goes to lunch.*

---

## 3. The architecture, top to bottom

```
Clients
  |  Job: send and receive over HTTPS. They never see a storage key.
  |  Analogy: a bank customer at the counter, not in the vault.
  v
Edge / CDN
  |  Job: serve PUBLIC files. Those gain little from your own encryption.
  |  Analogy: nobody locks up a poster.
  v
Load balancer
  |  Job: spread requests. It knows nothing about keys.
  |  Analogy: a queue marshal.
  v
Stateless app tier  <-- locking and unlocking happens here
  |  Job: get the data key, open the data, check who is asking.
  |  Analogy: staff who open boxes for you, after checking your ID.
  v
Key cache (in memory only, with a short life)
  |  Job: hold a few open data keys for a few minutes.
  |  Analogy: a clerk's key ring, handed back at the end of the shift.
  |                        \
  |  most reads stop here   \  only on a miss
  |                          v
  |                    KMS: many identical servers in each region
  |                      |  Job: open a locked data key. Log who asked.
  |                      |  Analogy: the front desk.
  |                      v
  |                    Root key: very few machines, kept in memory
  |                         Job: lock the KMS's own keys.
  |                         Analogy: the owner's safe.
  v
Database primary, replicas, shards, object storage, backups
     Job: hold locked data, with its locked data key beside it.
     Analogy: a warehouse of sealed boxes. The warehouse staff have no keys.

Load shedding: on a miss, one request asks and the others wait. Limit how many wait.
Queue: re-locking old keys is slow background work. It must never use the KMS quota that live reads need.
```

Google's real layers follow this shape (SOURCE):
- Each **chunk** of data has its own data key.
- **Keystore** (its KMS) holds the keys that wrap those data keys.
- **Root Keystore** is much smaller, and runs on dedicated machines.
- The top key is held **in memory** on those machines. An older whitepaper adds copies in **physical safes**, in case everything restarts at once.

**Why does the ladder scale?** Each step up has far fewer keys, which change far less often. Google's KMS manages only the wrapping keys, and leaves the many millions of data keys to the storage systems (SOURCE). So a KMS server only needs a small, slow-changing set of keys. It becomes stateless, and **you scale it by adding copies** (SOURCE).

**One read, end to end.**
1. Pooja opens a private file. The app checks that she is allowed.
2. The app loads the row: locked data, plus a locked data key.
3. Is the open data key in memory? Usually yes. Unlock, and finish.
4. If not, **one** request sends the locked key to the KMS, with a label such as `customer:acme`.
5. The KMS checks permission, writes a log line, and returns the open key.
6. The app keeps it for 5 minutes, in memory only. Never on disk, never in a log.

**What breaks at three sizes (INFERENCE):**

| Size | What works | What breaks next |
|---|---|---|
| 1,000 secrets | One master key held by the app, one data key per customer | Nobody has practised changing the master key |
| 100,000 | A cloud KMS, plus a memory cache | A cache expiry or a big export hits the request limit |
| 10 million and more | A key ladder, KMS copies in each region | A bad configuration pushed everywhere at once |

---

## 4. The transferable mechanisms

**1. Envelope: change the small thing, not the big thing.** I changed the master key for 400 objects of 1 MB (LAB):

| | Time | Rewritten |
|---|---|---|
| Re-lock only the data keys | 6 ms | 23 KB |
| Re-encrypt the data itself | 418 ms | 400 MB |

**The catch most articles skip:** re-locking does not repair a leak.
- I kept the *old* master key, and an *old backup* of one locked data key. Together they still opened today's data (LAB).
- After re-encrypting the data with a new data key, that pair was refused (LAB).
- So: re-lock for routine hygiene. **Re-encrypt after a real leak.** And if the data was itself a password or API key, replace that too, because a thief may already have read it.

**2. A cached lease.** You borrow the open key for a fixed time.
- **Slack** lets big customers hold their own master key in AWS. Slack keeps data keys in memory for **5 minutes** (SOURCE).
- The lifetime is a promise in two directions. It is how long you survive a KMS outage. It is also how long a revoked customer key keeps working.
- **S3 Bucket Keys** use the same idea. S3 holds a short-lived key for the bucket, and AWS says KMS request costs drop by up to 99% (SOURCE).
- The price: the audit log then names the bucket, not each object (SOURCE).

**3. Refresh early, expire late.** Use two timers. At half the lifetime, fetch a new copy in the background. At full lifetime, stop using it. The KMS is completely down, and I count failed requests (SIMULATION):

| Key lifetime | Refresh | 2 min outage | 25 min outage |
|---|---|---|---|
| 5 min | at expiry | 20% | 90% |
| 5 min | early | **0%** | 85% |
| 1 hour | at expiry | 1.7% | 21% |
| 1 hour | early | **0%** | **0%** |

- With early refresh, any outage shorter than **half the lifetime** is invisible.
- It costs up to twice as many KMS calls. That is cheap, because you make so few.
- This assumes the key was already in memory. A server that has just started has nothing. **Do not deploy or restart during a KMS outage.**

**4. One asks, the rest wait (single-flight).** A popular key expired while 500 requests were running. Alone: **500 KMS calls**. With single-flight: **1** (LAB). An AWS post describes this same stampede making millions of extra calls an hour (SOURCE).

**5. Bind the lock to its place (context).** AES-GCM accepts a label that is not secret, but must match when opening.
- I moved Acme's locked API key into another customer's row. Without a label, it opened. With the label `customer:acme`, it was **refused** (LAB).
- So an attacker who can *write* to your table still cannot make your app open one customer's secret for another.

**6. Never reuse a nonce with the same key.** I locked two texts with the same key and nonce, and I knew the first text. I recovered the second, `secret=hunter2-prod-key`, **without any key** (LAB).
- This happens in real life. In 2016, researchers scanned the internet and found **184 HTTPS servers** repeating nonces (SOURCE).
- *Safe habit:* 12 fresh random bytes each time, and many data keys, so no single key gets near the limit.

---

## 5. The trade-offs, and the loop behind the failure

### Consistency or availability, per type of data

| Data | Choice | Why |
|---|---|---|
| Key material: which keys exist | Consistency and durability above all | Lose a key, and the data is gone forever |
| Open data keys in memory | Availability: a few minutes stale | Survives short KMS outages |
| "This customer revoked us" | Slightly late, with a written limit | Slack's 5 minutes is that limit |
| New KMS configuration | Slow on purpose, one region at a time | 2014: pushed everywhere at once |

**What this design chooses, and why:** it lets a revoked key work for a few more minutes, in exchange for surviving short outages. It never trades away the safety of the key itself.

### Cost against latency, and against safety

- **More data keys** means less damage from one leak, but more KMS calls and more cache misses. One key per customer is a good middle.
- **A longer cache life** is faster, cheaper and more available. It also makes revoking slower, and leaves open keys in memory for longer.
- **Encryption at rest has a limit.** It protects against stolen disks and leaked backups. It does **not** protect against your own app being tricked, because the app holds the keys. CircleCI shows this.

### The systems-thinking lens: the empty cache loop

The KMS was down, and now it is back. But every cache is empty:

```
Every request misses, so every request asks the KMS
   -> the KMS queue grows longer than the callers' patience (1 s)
   -> callers give up and ask again
   -> the KMS answers old questions, and nobody is listening
   -> no key reaches a cache
   -> every request still misses
   -> (back to the top)
```

I modelled 40 app servers, 500 keys each, and 4,000 requests a second (SIMULATION):

| KMS capacity | Clients | Keys loaded after 2 minutes | Calls sent |
|---|---|---|---|
| 1,000/s | Everyone asks and retries | 6% | 1,333,832 |
| **2,000/s** | Everyone asks and retries | 20% | 1,132,237 |
| 1,000/s | One ask per key, at most 10 waiting per server | **100%** (90% after 19 s) | **20,000** |

- **Doubling the KMS did not fix it.** Most of the extra work was also answered too late.
- **What breaks the loop:** ask once per key, limit how many wait, and pause longer between retries. The need was only ever 20,000 calls. The other 1.3 million were noise.
- My model's KMS answers in order, and does not notice that a caller has left. A KMS that drops old requests would also help.

There is a second danger: **a circle of dependencies.** The KMS needs its configuration. If that is stored in a system that needs the KMS to unlock it, neither can start after a full shutdown. After 2014, Google cut the KMS's dependencies, isolated regions, and ended all-at-once rollouts (SOURCE). *Do not lock the spare key inside the car.*

**How to spot it at 3 AM:** compare KMS calls with KMS *successes*, and graph the key cache hit rate. If calls are high and the hit rate stays near zero, you are in the loop. Reduce the callers first.

---

## 6. Map to Rare.lab's stack

I know your stack from your prompt, not from inspecting it. Check each point against the real project.

**What you already have:**
- **R2 encrypts every object at rest,** automatically (SOURCE). You do not need to add that.
- **Content-addressed scenes** make reads cacheable, and you should keep that.

**What not to encrypt:** published scenes. The embed on a customer's public page must open them, so the key would be public too. Encryption there adds cost and no secrecy.

**A trap to know about:** encryption and content addressing pull against each other. Fresh nonces mean the same scene locks to *different* bytes each time, so naming files by the hash of the locked bytes ends your deduplication. If you ever add private, encrypted scenes, name each file by a hash **within one team**, and accept no sharing between teams.

**Your next ceiling: other people's secrets, stored in Postgres.** Think of a customer's AI provider key, webhook signing secret, or CMS token.
- **RLS does not cover this.** It decides who may *query* a row. It does nothing for a leaked backup, a leaked `service_role` key, or a logged query.
- It is the kind of data CircleCI held.

**What I would do, in order:**

1. **Store as few as you can.** Prefer short-lived OAuth tokens. For passwords, or keys *you* issue, store only a hash.
2. **For your own few secrets, use Supabase Vault or Worker secrets.** The Vault docs say backups and replication hold only locked text (SOURCE). Two warnings:
   - Anyone who can read the `vault.decrypted_secrets` view sees plain text (SOURCE).
   - The Vault README warns that the `insert` statement can put your secret in the database log (SOURCE). That text may be old, so check it.
3. **For customers' secrets, use an envelope.** Keep the master key as a Worker secret, **outside** Postgres. Keep locked data keys inside it. Then neither place is enough alone. I ran this table on a real Postgres, and the browser role was refused (LAB):
   ```sql
   create table public.team_keys (
     team_id        uuid not null references public.teams(id),
     key_version    int  not null,
     master_version int  not null,      -- which master key locked it
     iv             bytea not null,
     wrapped_key    bytea not null,     -- useless without the master key
     primary key (team_id, key_version)
   );
   alter table public.team_keys enable row level security;   -- and add no policies
   revoke all on public.team_keys from anon, authenticated;
   ```
4. **Lock with a label.** This uses Web Crypto, which Workers also support. I ran it in Node: it opened for the right team, and was refused for another (LAB).
   ```js
   const enc = new TextEncoder();
   async function lock(key, bytes, context) {
     const iv = crypto.getRandomValues(new Uint8Array(12));   // fresh every single time
     const ct = await crypto.subtle.encrypt(
       { name: "AES-GCM", iv, additionalData: enc.encode(context) }, key, bytes);
     return { iv, ct: new Uint8Array(ct) };
   }
   // context example: "team:42:openai". The same string is needed to open it.
   ```
5. **Write the version columns on day one,** and practise a master key change while you have 10 rows. Give the Worker both the old and new master keys, re-lock every row, check that none still use the old one, then remove it. Keep the old key in a safe place for as long as you keep backups that need it.
6. **Check your `security definer` functions.** They run with their owner's rights, so one that reads secrets can hand them to anyone. If your project grants new functions to `anon` by default, `revoke ... from public` is **not enough**. In my test, `anon` could still run the function (LAB). Name the roles:
   ```sql
   revoke execute on function public.read_secret(text) from public, anon, authenticated;
   ```

**What not to do yet:** run your own KMS, or let customers bring their own master key. Move the master key into a cloud KMS when a large customer asks for audit logs or revocation. With the version columns, that is one more re-lock.

---

## 7. Check yourself

<details><summary>1. A laptop with your master key was stolen last night. You re-lock all data keys with a new master key in 6 ms. Are you safe?</summary>

No. The thief may also have an old backup with the old locked data keys. That pair still opens today's data. Make new data keys, re-encrypt, and replace any customer secrets that were inside.
</details>

<details><summary>2. Your keys live 10 minutes in memory, with early refresh at 5. The KMS is down for 4 minutes. Who notices?</summary>

Running servers with warm caches: nobody. Every key has at least 5 minutes left. A server started during the outage fails. So does the first request from a customer whose key was not in memory.
</details>

<details><summary>3. A big customer wants their revoked key to stop working "immediately". What do you say?</summary>

Give a number, not a word. "Within 5 minutes" is honest. Zero means a KMS call on every read, so their pages get slower, and they go down whenever the KMS does.
</details>

---

## 8. References, explained in plain language

All read as search excerpts only.

**Anvita Pandit, "Secrets at Planet-Scale: Engineering the Internal Google KMS" (QCon San Francisco 2019, InfoQ).** The best talk on this topic, with a transcript. It tells the Gmail story, explains why Google wraps keys instead of storing them all, and lists the changes made afterwards. It reports no downtime from 2014 to the talk. *If you watch one thing today, make it this one.* InfoQ also has a short written summary.

**Google slides at Real World Crypto 2018 (Kanagala).** The numbers behind section 1: about 10 million requests a second, a target of more than 99.9995%, and 99% of requests under 10 ms. The 2019 summary gives slightly different numbers, so treat them as approximate. *Read it for:* how strict a "boring" service must be.

**Google Cloud docs, "Default encryption at rest".** The official description of the ladder in section 3: chunks, data keys, Keystore, Root Keystore. *Read it for:* the diagrams.

**postmortems.app on the 2014 outage.** A short summary with times. It says the same internal system later made a correct file by itself. *Read it for:* a reminder that a machine-made file needs checking before it goes everywhere.

**Slack Engineering, "Engineering Dive into Slack Enterprise Key Management".** How a normal product added customer-owned keys. The 5 minute memory cache also lowers the chance of hitting KMS limits. Their search index is re-checked every 5 minutes too, because a search index is another copy of the data. *Read this second.*

**AWS docs and Storage Blog, "S3 Bucket Keys".** A cached lease, sold as a cost feature. AWS says customers have saved over 80 million dollars. Old objects do not benefit until rewritten, and access rules based on object names must change. *Read it for:* the trade between savings and detailed audit logs.

**AWS Security Blog, "Caching KMS data keys in multi-thread environments".** When a key expires, many threads each fetch a new one, and each new key makes later reads harder to cache. *Read it for:* section 4, point 4, in production.

**AWS Security Blog on "symmetric encryption bounds", and the NIST SP 800-38D standard.** Why one key should not encrypt more than about 4.3 billion messages with random nonces. *Read the AWS post.* The standard is hard going.

**Research paper: Böck and others, "Nonce-Disrespecting Adversaries" (USENIX WOOT 2016, also Black Hat).** They scanned the internet for servers repeating nonces, and found 184. They show that an attacker can then forge content. *Read the abstract and the scan table.*

**CircleCI incident report (January 2023).** An honest account of a bad week. *Read it for:* the sentence saying that data was encrypted, and the keys were taken from a running process.

**AWS Builder Center, "Envelope encryption: rotate keys without rewriting every object", and WorkOS, "Envelope encryption explained".** Two friendly introductions. The first also explains the old-backup catch from section 4. *Start here if the idea still feels abstract.*

**Supabase Vault docs and README, plus posts by GuardLayer and on DEV Community.** The docs show how to store a secret. The posts show how a careless function leaks it through the public API. *Read one of each.*

**Confluent course, "Envelope encryption".** A short video lesson. I did not watch it.

I searched for Reddit, Stack Overflow and Hacker News threads, and found none worth citing.

**Your pasted video: LeetCode system design mock interview.** Full summary in [Day 74](074-leetcode-online-judge-end-to-end.md). Two links to today:
- She suggests encrypting the submitted code, then decoding it at the compiler. A strong follow-up: "HTTPS already protects it on the way. The real question is who holds the key. The worker that runs strangers' code should hold no master key, only what it needs for one job."
- They discuss isolating user code. CircleCI also ran customers' code and stored their secrets. A good follow-up: "I keep secrets away from the machines that run user code, because a running process can be read."

---

## 9. One-line takeaway

Lock the data with small keys, lock the small keys with one big key, and borrow open keys for a few minutes, so a short outage of the key service is something nobody notices.

---

## Sources

- Google KMS talk: https://www.infoq.com/presentations/high-availability-google-key-management
- InfoQ summary of the talk: https://www.infoq.com/news/2019/11/google-internal-kms-scale
- QCon talk abstract: https://archive.qconsf.com/node/150938
- Real World Crypto 2018 slides: https://realworldcrypto.iacr.org/2018/Slides/Kanagala.pdf
- 2014 outage summary: https://postmortems.app/postmortem/0fb2bbd9-2967-43be-86f8-dec01edc6707
- Google, default encryption at rest: https://docs.cloud.google.com/docs/security/encryption/default-encryption
- Google, 2018 security whitepapers (physical safes): https://services.google.com/fh/files/misc/security_whitepapers_march2018.pdf
- Slack Engineering: https://slack.engineering/engineering-dive-into-slack-enterprise-key-management
- AWS KMS request quotas: https://docs.aws.amazon.com/kms/latest/developerguide/requests-per-second.html
- Third-party list of KMS quotas: https://cloudconsole.dev/limits/kms-request-quotas
- S3 Bucket Keys docs: https://docs.aws.amazon.com/AmazonS3/latest/userguide/bucket-key.html
- S3 Bucket Keys savings: https://aws.amazon.com/blogs/storage/enhance-savings-for-read-heavy-workloads-with-amazon-s3-bucket-keys
- AWS, caching data keys with many threads: https://aws.amazon.com/blogs/security/caching-kms-data-keys-in-multi-thread-environments-per-tenant-encryption-for-event-driven-systems-at-scale/
- AWS, encryption bounds: https://aws.amazon.com/blogs/security/how-aws-kms-and-aws-encryption-sdk-overcome-symmetric-encryption-bounds
- NIST SP 800-38D: https://csrc.nist.gov/pubs/sp/800/38/d/final
- Nonce-Disrespecting Adversaries: https://www.usenix.org/biblio/nonce-disrespecting-adversaries-practical-forgery-attacks-gcm-tls
- CircleCI incident report: https://circleci.com/blog/jan-4-2023-incident-report
- AWS Builder Center, rotating keys: https://builder.aws.com/content/3LoZfsEI9yxhZyPrViSumpqJPw7/envelope-encryption-with-aws-kms-rotate-keys-without-rewriting-every-object
- WorkOS, envelope encryption: https://workos.com/blog/envelope-encryption-explained
- Cloudflare R2 data security: https://developers.cloudflare.com/r2/reference/data-security/
- Supabase Vault docs: https://supabase.com/docs/guides/database/vault
- Supabase Vault README: https://github.com/supabase/vault
- GuardLayer on Vault secrets: https://www.guardlayer.io/blog/supabase-vault-secrets
- DEV Community, security definer: https://dev.to/michelfaure/3-supabase-security-incidents-one-shared-root-cause-security-definer-inherits-execute-to-public-coa
- Confluent course: https://developer.confluent.io/courses/csfle/envelope-encryption/
