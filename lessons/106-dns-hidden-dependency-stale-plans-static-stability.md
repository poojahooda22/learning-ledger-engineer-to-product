# Day 106: How can a perfectly healthy database vanish because one DNS answer came back empty?

**Date:** 2026-12-27
**Difficulty:** Advanced (builds on fencing tokens Day 24, overload Day 13, anycast Day 55, regional failover Day 72)
**Topic:** DNS as the dependency nobody draws. Stale plans, cached "nothing here" answers, and systems that keep working when their address book breaks.
**Stack relevance:** Every Rare.lab embed starts with a DNS lookup. Your publish step can also hit the same bug that emptied AWS's record. Section 6 has both.
**Lab:** real DNS servers (NSD and Unbound), plus two small simulations. Script: [labs/106-dns-lab.sh](labs/106-dns-lab.sh). It takes about 1 minute.

**How to read the claims:**
- **LAB** = I ran it today. The numbers are real, the domain is invented.
- **SIM** = a simulation I wrote. It shows the mechanism, not AWS's real rates.
- **SOURCE** = stated in search excerpts of the linked page. I could not open the full pages, because this environment blocks those sites. For AWS, that means other people's summaries of its report.
- **MEMORY** = standard knowledge I did not re-check today.
- **INFERENCE** = my own reasoning or arithmetic.

---

## 0. Seven words you need

- **DNS:** the system that turns a name (`db.shop.test`) into an address (`10.0.0.1`). *The phone book.*
- **Record:** one entry in that book.
- **Authority:** the server that owns the true entry. *Head office.*
- **Resolver:** the server you actually ask. It asks the authority, then keeps a copy. *Your local library's photocopy.*
- **TTL (time to live):** how many seconds a copy may be kept.
- **Negative caching:** keeping a copy of the answer "there is no address". It has its own TTL. *Writing "shop closed" on your list, and not checking again for a while.*
- **Static stability:** the system keeps working with what it already knows, even when the part that sends updates is broken.

The lesson is one tension: **you want addresses to change quickly, and you want them never to disappear.**

---

## 1. The company and the breaking number

**AWS, US-EAST-1, the night of 19 October 2025. The name `dynamodb.us-east-1.amazonaws.com` returned zero addresses. DynamoDB itself was healthy.** (SOURCE)

**The breaking number: 0 addresses, for about 2 hours 37 minutes.** Software could not repair it. People had to.

| Time (US Pacific) | What happened (SOURCE) |
|---|---|
| 11:48 PM | The record becomes empty. New connections to DynamoDB fail |
| 2:25 AM | People restore the DNS data |
| 2:40 AM | Clients recover as their cached copies expire |
| 4:14 AM | EC2's server-lease manager is still stuck. Engineers limit incoming work and restart parts of it |
| 5:28 AM | All server leases are back |
| 10:36 AM | The network setup backlog for new servers is cleared |
| 1:50 PM | The last limits are lifted. EC2 is normal |

**The DNS fault lasted under 3 hours. The recovery took about 11 more.** So this lesson has two halves: how the record vanished, and why fixing it was not enough.

### How the record vanished (SOURCE)

AWS automates this record with two kinds of worker:
- A **Planner** writes numbered plans: "these addresses should be live".
- Several **Enactors** each take the newest plan and apply it.

Then:
1. Enactor A checked that its plan was newer than the live one. It was. Then A became very slow.
2. Meanwhile, Enactor B applied a much newer plan.
3. A finally finished, and wrote its **old** plan over the new one. Its check was long out of date.
4. B started its cleanup, which deletes very old plans. A's plan was very old, **and it was now live**.
5. Deleting it removed every address. The automation could not recover from that state.

*A colleague asks "is my price list the latest?" on Monday, gets a yes, falls ill, and pins it to the wall on Friday. The cleaner then throws out all old price lists, including the one on the wall.*

---

## 2. Why the naive design dies

**The demo version:** one hostname, one provider, a short TTL so changes are quick, and a script that updates the record.

**1. "Check, then write" is not safe when the writer can stall.** I ran 20,000 trials where a worker stalled 5% of the time (SIM):

| Rule | Healthy | Record empty | Old plan live |
|---|---|---|---|
| Check once, write later | 19,100 | **900** | 0 |
| Same, but cleanup never deletes the live plan | 19,100 | **662** | 238 |
| Check at the moment of writing | **20,000** | 0 | 0 |

Look at the middle row. The obvious patch ("never delete what is live") is not enough. The slow worker can also arrive after the cleanup, and point at a plan that is already gone.

**2. "Empty" is a valid answer, so the usual safety net ignores it.** Many resolvers can **serve stale**: give an old copy when the authority is unreachable. I broke DNS at second 5 and fixed it at second 15 (LAB):

| What broke | Normal resolver | Serve-stale resolver | App keeps its last good address |
|---|---|---|---|
| Authority is **dead** | failed 8.0 s to 17.0 s | **never failed** | never failed |
| Record is **empty** | failed 7.8 s to 15.5 s | **failed 7.8 s to 15.5 s** | never failed |

This is the best line in the lesson: **serve-stale protects you from silence, not from a confident wrong answer.**

*If the library is shut, you use your old copy. If the librarian says "that shop has no address", you cross it out.*

**3. The cached "nothing" outlives the fix.** I raised only the negative TTL, from 3 to 30 seconds. The outage was still 10 seconds long. Clients now failed until second **38.8**, about 24 seconds after the fix (LAB).

---

## 3. The architecture, top to bottom

```
Clients (browser, phone, server)
  |  Job: reuse open connections. Keep the last address that worked.
  |  Analogy: a friend's number saved in your phone, not looked up each call.
  v
Resolver (home router, 1.1.1.1, your cloud's resolver)
  |  Job: answer from a copy until the TTL ends. Serve stale if the authority is silent.
  |  Analogy: the library photocopy.
  v
DNS authority, ideally at two providers
  |  Job: hold the true record, and answer from many cities.
  |  Analogy: two head offices with the same book.
  v
Edge / CDN
  |  Job: serve cached files. A visitor who has the file needs no lookup at all.
  |  Analogy: photocopies at the front desk.
  v
Load balancer
  |  Job: spread requests over healthy servers. One steady address, changing servers behind it.
  |  Analogy: a switchboard with one public number.
  v
Stateless app tier --> cache --> database primary + read replicas
     Job: do the work. All of it can be healthy and still be unreachable.
     Analogy: an open shop on a street that is missing from the map.

Off to the side, the CONTROL PLANE (the part that changes things):
  Planner --> versioned plans --> Enactors --> the live record
  |  Job: change addresses safely.
  |  Rule 1: compare the version at the moment of writing.
  |  Rule 2: refuse to publish an empty or tiny answer.
  |  Rule 3: never delete the plan that is live, or the one before it.
  v
Lease / work queue
     Job: absorb the crowd after an outage, and refuse what it cannot finish in time.
     Analogy: numbered tickets, and a sign that says "come back at 3".
```

**One request, end to end.** An app wants to read a cart from DynamoDB at 12:30 AM.
1. Does it already have an open connection? Then it needs no lookup, and can carry on (INFERENCE).
2. A new connection asks the resolver. The copy has expired.
3. The resolver asks the authority, and gets a polite, valid, empty answer.
4. The app has no address. It fails, then retries.

**What breaks at three sizes (INFERENCE):**

| Servers behind the name | What happens | What to do |
|---|---|---|
| 1 to 10 | You edit the record by hand | Use a normal TTL. Lower it a day before a move |
| About 100 | Hand edits go wrong | Put one load balancer address in DNS, and change the servers behind it |
| 10,000 and up | One name needs many load balancers, so software edits DNS all day | Versioned plans, guarded writes, a floor on the answer |

---

## 4. The transferable mechanisms

**1. Compare-and-set: check at the moment of writing.**
- The write itself carries the condition: "set plan to 42, only if the live plan is below 42". The database does both as one step.
- This is the fencing token from Day 24. The stalled worker's late write is simply refused.
- It fixed all 900 failures in my simulation.

**2. A floor on dangerous changes.**
- Some values are almost never right: zero addresses, zero servers, an empty permissions file.
- Reject them, and also reject big drops, such as losing 80% of addresses in one change. Ask a person.
- *A bank lets you withdraw cash. It phones you before you empty the account.*

**3. Keep the last good answer.**
- When the new answer is empty, keep using the old one, and raise an alarm.
- In my lab this app **never failed**, in all four scenarios (LAB).
- **Two limits.** Old addresses can be given to someone else, so always verify the TLS certificate. And set a maximum age, such as 24 hours.

**4. Use TTL as a dial, and set it on purpose.** 400 lookups a second for 20 seconds, through one resolver (LAB):

| TTL | Lookups that reached the authority, of 8,000 |
|---|---|
| 0 seconds | 7,989 |
| 1 second | **10** |
| 5 seconds | 3 |
| 60 seconds | 0 (the first lookup is not counted) |
| 60 seconds, but a new name every time | **8,000** |

- **Even 1 second of caching removed 99.9% of the load.** Going from 1 to 60 is mostly about surviving outages.
- A 60 second TTL rode straight through the 10 second outage (LAB).
- Unique names defeat the cache. Attackers use random subdomains for exactly this reason (MEMORY).

**5. Separate "serving" from "changing" (data plane and control plane).**
- The serving part should run on its own local copy. AWS teaches this as static stability, and says the changing part has more moving pieces, so it breaks more often (SOURCE).
- *If the head chef faints, the cooks keep making today's menu.*

**6. Refuse work you cannot finish in time.** After the DNS fix, a crowd of servers asked to renew at once. I simulated 20,000 servers, 1,000 renewals a second, and a 5 second patience limit (SIM):

| Rule | After 10 s | After 30 s | After 60 s | Wasted work |
|---|---|---|---|---|
| Accept everything | 5,001 | 5,001 | **5,001** | 54,999 |
| Refuse when 3,000 are waiting | 10,000 | **20,000** | 20,000 | 0 |

- Same machine, same speed. One finishes in under half a minute, and one never finishes.
- **The sizing rule:** the queue must be shorter than *speed x patience*. Here that is 1,000 x 5 = 5,000. I used 3,000 to leave room.

---

## 5. The trade-offs, and the loop behind the failure

### Consistency or availability, per type of data

DNS chooses **availability**. Copies may be old, and that is accepted by design. The question is where that choice is wrong:

| Data | Choice | Why |
|---|---|---|
| Address of a public service | Availability: an old address beats none | Most old addresses still work |
| The "which plan is live" pointer | Consistency: refuse a stale writer | One wrong write hits everyone |
| Address of a server you shut down for security | Consistency: a short maximum age | An old answer sends users to a bad place |
| Published scene file | Availability: cache for a long time | It never changes |

**This design's choice:** be strict where one writer changes the truth, and relaxed where millions read it.

### Short TTL against long TTL

- **Short (under 60 s):** quick moves and quick rollback. More lookups, and you feel every DNS outage almost at once.
- **Long (hours):** faster and safer in an outage. But a **mistake** also lives for hours. Slack found this in 2021: a DNSSEC record was cached for 24 hours, so their rollback could not take effect quickly (SOURCE). DNSSEC adds signatures to DNS answers.
- **Speed evidence:** when Uruguay's `.uy` registry raised its TTLs, typical lookup time fell from 183 ms to 28.7 ms (SOURCE).
- **My default (INFERENCE):** 5 minutes for normal names, longer for names that never move, and lowered one full TTL *before* a planned change.

### Cost against safety

- **A second DNS provider** costs money, and two copies must stay in sync. A Harvard study called it cheap protection that is puzzlingly rare (SOURCE).
- **Several Enactors** were there for safety. They also created the race. Every spare worker is one more thing that can act on old information.

### The systems-thinking lens: work that expires before it is done

```
Everyone asks at once after the fix
   -> the queue grows to 20 seconds
   -> each request gives up after 5 seconds and asks again
   -> the old copy is still in the queue
   -> the server finishes work nobody is waiting for
   -> nothing useful completes, so everyone asks again
   -> (back to "the queue grows")
```

- This is **congestive collapse**: 100% busy, 0% useful. Summaries of AWS's report use this term for the lease manager (SOURCE).
- It is also a **metastable failure**. The trigger (DNS) was gone, and the loop kept itself alive.
- **Adding capacity rarely breaks it**, because the crowd grows with every retry.
- **What breaks it:** a short queue that refuses quickly, retries that wait longer each time with some randomness, and dropping requests that are already too old. AWS engineers did the manual version: limit incoming work, then restart to clear the queues (SOURCE).

**The second loop to notice:** safety automation adds complexity, and complexity adds new ways to fail. AWS switched this automation off worldwide until it could add safeguards (SOURCE).

---

## 6. Map to Rare.lab's stack

I know your stack from your prompt, not from inspecting it. Check each point against the real project.

**Patterns you already use:**
- **Immutable scene files.** A visitor who still has the file in browser cache needs no DNS lookup for it. This is static stability for free.
- **Cloudflare in front of R2.** Proxied Cloudflare records use a fixed 300 second TTL (SOURCE). You cannot tune it, and it is a sensible value.

**Your next ceiling, part 1: publishing has the same shape as the AWS bug.** Your manifest is a pointer to the live version. If you ever add a cleanup job for old scenes, you have all three ingredients: a slow writer, a newer writer, and a cleaner.

1. Tab A starts publishing version 41, then its network stalls.
2. Tab B publishes version 45.
3. Tab A wakes up and writes its manifest. Version 41 is live again.
4. The cleanup job deletes versions older than 43. **The embed now points at a missing file.**

**What I would do, in order:**

1. **Guard the pointer.** If it lives in Postgres:
   ```sql
   update scenes
   set live_version = 41
   where id = $1 and live_version < 41;
   -- 0 rows updated means someone newer has published. Tell the user.
   ```
   If the manifest lives only in R2, use a conditional write (`onlyIf` with the ETag you read), and stop if it is refused. For a deliberate rollback, publish the old content under a **new** version number.
2. **Make cleanup safe.** Never delete the live version or the previous few. Wait 30 days before deleting anything unreferenced. Storage is cheap, and a broken customer page is not.
3. **Refuse an empty manifest.** Zero scenes or a missing file is an error, not a publish.

**Your next ceiling, part 2: every embed on every customer's site depends on one hostname.**

4. **Give the runtime a second hostname** on a different domain, serving the same files. Browser code cannot remember an IP address as my lab app did, so a second name is the browser version of that idea:
   ```js
   const hosts = ["https://cdn.example.com", "https://cdn-backup.example.net"];
   async function loadScene(path) {
     for (const host of hosts) {
       try {
         const r = await fetch(host + path, { signal: AbortSignal.timeout(4000) });
         if (r.ok) return r.json();
       } catch {} // DNS failure, timeout or network error: try the next name
     }
     return null; // show the poster image, never a blank box
   }
   ```
   If both names use Cloudflare, you are covered for a mistake in one domain, and not for a Cloudflare outage. Start there anyway. Your own mistakes are more likely.
   This does not help if the runtime **script** cannot load. Customers can protect against that with a plain poster image in the HTML.
5. **Never use the `r2.dev` address in production.** Cloudflare says it is rate-limited and not meant for that (SOURCE).
6. **Watch from outside.** Every minute, look up your hostnames through two public resolvers. Alarm on an **empty** answer as well as on an error. Your server graphs will look calm during a DNS failure, because no traffic arrives.
7. **If you use a Supabase custom domain,** the original project address keeps working (SOURCE). Keep it in config as a tested fallback. Check sign-in on it first, because login settings can depend on the domain (INFERENCE).

**What not to do yet:** run your own DNS, or pay for two DNS providers. Steps 1 to 4 cover the failures you are most likely to cause yourself.

---

## 7. Check yourself

<details><summary>1. Your resolver has serve-stale turned on. A script deletes your A record by mistake. Are users protected?</summary>

No. The authority answers normally and says "no address". Serve-stale works when the authority does not answer. You need a guard on the change itself, or a client that keeps its last good address.
</details>

<details><summary>2. You restored the record 5 minutes ago. Some users still fail. Why, and what do you check?</summary>

Their resolver cached the "no address" answer. How long it lasts comes from the zone's SOA record: the smaller of its own TTL and its "minimum" field. Check both, and ask several public resolvers.
</details>

<details><summary>3. A queue handles 200 jobs a second. Callers give up after 10 seconds. How long may the queue be?</summary>

Less than 200 x 10 = 2,000. Beyond that, new arrivals will have left before their turn. About 1,000 to 1,500 leaves a margin.
</details>

---

## 8. References, explained in plain language

**AWS, "Summary of the Amazon DynamoDB Service Disruption" (October 2025).** The official account, and the source behind all the summaries I read. *Read it first,* when you can open it. Follow the word "stale" through the DNS section.

**Video and notes: Craig Howard, "DynamoDB: Resilience and lessons from the Oct 2025 service disruption" (AWS re:Invent, DAT453, 59 minutes).** A DynamoDB engineer tells the story. According to a summary, three Enactors shared a lock, and one that kept losing the lock ended up installing a very old plan. He also covers using formal models to check a design. I read only summaries. *Watch it for:* how the team reasons about a race.

**The Pragmatic Engineer, "What caused the large AWS outage?"** A clear retelling for working engineers, in three parts: DynamoDB, EC2, and the network load balancer. *Read it if* the official report feels dense.

**InfoQ, "AWS DynamoDB outage postmortem".** A short news version. Its useful point: DNS was the first symptom, and the race was the cause. *Read it for:* a five-minute overview.

**Slack, "The Case of the Recursive Resolvers" (2021), and Rafael Elvira's SREcon talk.** Slack tried to turn on DNSSEC, backed out, and found that resolvers held a record for 24 hours. It affected under 1% of users for about a day. *Read it for:* why a DNS rollback is not instant.

**Cloudflare, "1.1.1.1 incident on July 14, 2025".** A public resolver used worldwide was down for 62 minutes. A configuration mistake sat unnoticed for over a month, then a second change set it off everywhere at once. *Read it for:* why changes should roll out in stages.

**Research paper: "When the Dike Breaks" (IMC 2018).** The authors tested how caching and retries protect users while DNS servers are under attack. With full caches, about half of clients kept working through a total outage shorter than the TTL. Retries also raised normal traffic by up to 8 times. *Read it for:* evidence that TTL is a safety setting.

**Research paper: "Cache Me If You Can" (IMC 2019).** How to choose a TTL, with real measurements, including the `.uy` result. *Read it for:* the recommendations near the end.

**Harvard and NBER working paper on DNS concentration after the 2016 Dyn attack.** Dyn, a DNS provider, was attacked, and many big sites went down with it. Sites that used two providers could fall back. The authors ask why so few firms use two. *Read the introduction for:* the business side of a single point of failure.

**RFC 8767, "Serving Stale Data to Improve DNS Resiliency".** The standard for serve-stale. It suggests keeping expired records for 1 to 3 days. It is about authorities that cannot be reached, which matches my lab. *Read section 1 only.*

**RFC 9520, "Negative Caching of DNS Resolution Failures".** It requires resolvers to remember failures briefly, so that they stop hammering a broken server. *Read it for:* backoff, written into a standard.

**AWS Builders' Library, "Static stability using Availability Zones".** The best explanation of data plane and control plane. *Read it this week.* It changes how you draw diagrams.

**Blog: "Intermittent DNS failures in EKS" (AWS Builder Center).** In Kubernetes, one default setting (`ndots:5`) turns a single lookup into several. That can overload DNS inside a cluster. *Read it if* you ever run Kubernetes.

**Hacker News thread on the 1.1.1.1 outage.** Engineers discussing the Cloudflare incident as it was reported. I saw only the listing, so I cannot summarise the comments. I found no matching Reddit or Stack Overflow threads.

**Your pasted video: LeetCode system design mock interview.** Full summary in [Day 74](074-leetcode-online-judge-end-to-end.md). Two links to today:
- They put a queue between the API and the code runners to smooth out spikes. A good follow-up: "I would limit the queue to what we can judge before users give up. Otherwise we grade code nobody is waiting for."
- They promote a replica if the primary database fails. A good follow-up: "How do the app servers learn the new address, and how long do they keep the old one?"

---

## 9. One-line takeaway

An empty answer is more dangerous than no answer, so check versions at the moment of writing, refuse to publish nothing, and let every client keep the last address that worked.

---

## Sources

- AWS post-event summary (not opened, blocked here): https://aws.amazon.com/message/101925/
- Timeline mirror, postmortem.io: https://postmortem.io/incidents/aws--2025-10-19--dynamodb-dns-service-disruption-us-east-1/
- Reading notes on the AWS summary: https://www.ernestchiang.com/en/posts/2025/summary-of-the-amazon-dynamodb-service-disruption-in-the-northern-virginia-us-east-1-region/
- Pragmatic Engineer: https://blog.pragmaticengineer.com/aws-outage-us-east-1/
- InfoQ: https://www.infoq.com/news/2025/11/aws-dynamodb-outage-postmortem
- The Register: https://theregister.com/2025/10/23/amazon_outage_postmortem
- ThousandEyes analysis: https://www.thousandeyes.com/blog/aws-outage-analysis-october-20-2025
- DAT453 talk notes: https://dev.to/kazuya_dev/aws-reinvent-2025-dynamodb-resilience-lessons-from-the-oct-2025-service-disruption-dat453-oda
- Slack DNSSEC: https://slack.engineering/what-happened-during-slacks-dnssec-rollout/
- SREcon talk on Slack DNSSEC: https://www.usenix.org/conference/srecon22emea/presentation/elvira
- Cloudflare 1.1.1.1 incident: https://blog.cloudflare.com/cloudflare-1-1-1-1-incident-on-july-14-2025
- Hacker News on that incident: https://news.ycombinator.com/item?id=44578490
- When the Dike Breaks: https://www3.isi.edu/~johnh/PAPERS/Moura18a.pdf
- Cache Me If You Can: https://ant.isi.edu/bib/Moura19b.html
- NBER working paper on DNS concentration: https://www.nber.org/papers/w24317.pdf
- RFC 8767: https://www.rfc-editor.org/rfc/rfc8767.html
- RFC 9520: https://www.rfc-editor.org/rfc/rfc9520.txt
- Static stability: https://aws.amazon.com/builders-library/static-stability-using-availability-zones
- EKS and ndots: https://builder.aws.com/content/3MSC7LXBLEFOFkScsFjcTBo6SPC/intermittent-dns-failures-in-eks-it-was-ndots-and-conntrack-exhaustion-not-coredns
- Cloudflare TTL docs: https://developers.cloudflare.com/dns/manage-dns-records/reference/ttl/
- Cloudflare R2 public buckets: https://developers.cloudflare.com/r2/buckets/public-buckets/
- Supabase custom domains: https://supabase.com/docs/guides/platform/custom-domains
