# Day 108: How do you replace the code while millions of people are using it?

**Date:** 2026-12-29
**Difficulty:** Advanced (builds on schema migrations Day 58, feature flags Day 68, L4 load balancing Day 85)
**Topic:** Deploys and version skew. Why old and new code always run at the same time, and how to make that harmless.
**Stack relevance:** Your embeddable runtime lives on customers' websites. Some of those pages will run old code for years. See section 6.
**Lab:** [labs/108-deploy-lab.js](labs/108-deploy-lab.js). It needs only Node, and takes about 1 minute.

**How to read the claims:**
- **LAB** = I ran it today, twice. The numbers are from the first run. The second gave the same order.
- **SIMULATION** = a small model with made-up inputs, not a real system.
- **SOURCE** = stated in the linked page. I read most of these only as search excerpts, because this environment blocks many sites. Section 8 marks the four I fetched.
- **MEMORY** = standard knowledge I did not re-check today.
- **INFERENCE** = my own reasoning or arithmetic.

---

## 0. Seven words you need

- **Deploy:** putting new code on the servers.
- **Rolling deploy:** replacing servers one at a time, so the service stays up.
- **Version skew:** two parts of one system running different versions, and disagreeing.
- **Draining:** telling a server "take no new customers, but finish the ones you have".
- **SIGTERM:** the polite "please stop" message an operating system sends to a program.
- **Canary:** giving the new version a small slice of traffic first. *Miners carried a canary because it reacted to bad air before they did.*
- **Hashed filename:** a file named after its contents, like `chunk-a1b2.js`. New contents get a new name.

The lesson in one sentence: **a deploy is not a moment. It is a period when both versions are live, and you must design for that period.**

---

## 1. The company and the breaking number

**Knight Capital** was a large US stock trading firm. On **1 August 2012** it switched on new code. One of its **eight** servers had been missed, and still ran the old code (SOURCE).

- The new code reused an old on/off flag. On seven servers, the flag meant the new feature.
- On the eighth, the same flag woke up a function unused since 2003 (SOURCE).
- That function sent order after order, and did not know when to stop.

**The breaking number: 1 server out of 8, for 45 minutes.**
- 212 customer orders became **more than 4 million** orders (SOURCE).
- The loss was **more than 460 million dollars** (SOURCE). That is about 10 million dollars a minute (INFERENCE).
- Before the market opened, a system sent 97 automatic emails that mentioned the error. Nobody acted on them (SOURCE).

Neither version was the whole problem. **The mixture was.** The same flag meant two different things at the same time.

---

## 2. Why the naive design dies

**The demo version:** stop the old server, copy the new files over the old ones, start again. Everyone is on the new version "instantly".

It breaks at three different borders.

**1. Between the load balancer and the server.** I replaced 8 servers one by one, under 400 requests a second. The balancer checked each server's health once a second. Only the goodbye was different (LAB):

| How the old server leaves | Failed requests |
|---|---|
| Exits at once | 67 of 4,144 |
| Finishes current work, refuses new work | **193** of 7,888 |
| Says "not ready", waits 1.5 s, then finishes | **0** of 9,797 |

My second run gave 49, 172 and 0, so trust the order more than the exact counts.

The middle row is the surprise. It looks polite, and it did worse.
- The balancer did not know yet, so it kept sending people to a closed door.
- Finishing slow requests kept that door closed for longer.
- My replacement servers started in a fraction of a second. If yours take 20 seconds, the first row gets much worse too (INFERENCE).
- My balancer never retries. Many real ones do, which hides part of this.
- *A shop locks its door while the map app still says "open". The staff inside are very kind to the last customer. Everyone outside is angry.*

**2. Between the browser and the server.** A page from version 1 asks for `chunk-v1.js`. The next server only has version 2. With half the servers updated, and each request going anywhere (LAB):

| | Page needs 1 more file | Page needs 5 more files |
|---|---|---|
| Requests go to any server | 1,020 of 2,000 visitors broken | **1,944 of 2,000** |
| Visitor stays on one server | 0 | 0 |
| Every server keeps both sets of files | 0 | 0 |

Even after the rollout ends, someone opened a tab this morning. That tab is still version 1. If you deleted its files, its next click fails.

**3. Between the code and the saved data.** This one is silent. Version 2 adds a "bloom" setting. Then a tab with old code opens the scene and autosaves it.
- Old code wrote back only the fields it knew: **300 of 300 scenes lost their bloom setting, with 0 errors** (LAB).
- *You lend someone a form with a new box on it. They copy it onto their old form, and hand that back.*

---

## 3. The architecture, top to bottom

```
Clients (browser tabs, phone apps, embeds)
  |  Job: say which version they are. Survive meeting a newer server.
  |  Analogy: a visitor who shows last year's ticket, and is still let in.
  v
Edge / CDN
  |  Job: serve files from ALL recent versions. Never cache the page itself for long.
  |  Analogy: a library that keeps last year's edition on the shelf.
  v
Load balancer
  |  Job: send new work only to servers that say "ready". Split traffic by version.
  |  Analogy: a host who stops seating people at a waiter's tables before their shift ends.
  v
Stateless app tier: old and new, side by side
  |  Job: leave politely. Understand requests from the previous version.
  |  Analogy: two shifts overlapping for ten minutes.
  v
Cache
  |  Job: keep each version's entries apart, by putting the format in the key.
  |  Analogy: separate shelves for old and new forms.
  v
Database primary (replicas follow it)
  |  Job: hold a shape that BOTH versions can read and write.
  |  Analogy: a form where new boxes are optional.
  v
Queue
     Job: hold messages written by old code until new code reads them, and the reverse.
     Analogy: letters posted before the rules changed still arrive after.

Beside it all, the rollout controller:
  1% -> watch -> 10% -> watch -> 50% -> 100%, and back to 0% by itself if errors rise.
  Analogy: tasting the soup before serving the whole room.

Sharding: finish one shard or region before starting the next. A bad version stays local.
Load shedding: pause the rollout when busy, because each draining server is missing capacity.
```

**One deploy, end to end.**
1. New files are uploaded **next to** the old ones. Nothing points at them yet.
2. One server gets the new code. It receives 1% of traffic.
3. The controller compares new servers with old servers, for the same minutes.
4. It looks good, so more servers follow. Each says "not ready", waits, finishes, and leaves.
5. The controller **checks that every server reports the new version**. Knight missed this step.
6. Only now does a separate switch turn the new feature on.
7. Weeks later, the old files and old code paths are deleted.

**What breaks at three sizes (INFERENCE):**

| Size | What works | What breaks next |
|---|---|---|
| 1 server | A 2 second gap at night | Any visitor during the gap |
| About 10 servers | Rolling deploy with draining | Mixed versions, now visible to users |
| Hundreds, in many regions | Canary, automatic rollback, region by region | A full rollout takes hours, so several versions overlap |

---

## 4. The transferable mechanisms

**1. Drain before you die.** Say "not ready", keep serving, wait until the balancer has noticed, then finish.
- The wait must be longer than the balancer's delay. Mine checks every 1 s, so I waited 1.5 s.
- Kubernetes sends "please stop" and updates its routing **at the same time** (SOURCE). So guides add a pause of about 5 to 15 seconds (SOURCE).
- The default limit is 30 seconds before a forced stop (SOURCE). Your pause and your slowest request must fit inside it.

**2. Add first, delete much later.** Hashed filenames never collide, so both versions can sit side by side. Storage is cheap, and a broken tab is not. *Build the new bridge before you close the old one.*

**3. Pinning (version affinity).** Send the same visitor to the same version. Cloudflare Workers picks a version per request by default, and offers affinity for this problem (SOURCE). Pinning has limits:
- On Cloudflare it holds only while the traffic split stays the same (SOURCE).
- It protects one visit. It does not help data that two people share.

**4. Two steps, never one.** To change a format:
- **Step 1:** ship code that can *read* the new format, but still writes the old one. Check that every server has it.
- **Step 2:** start *writing* the new format.
- If step 2 goes wrong, going back to step 1 is safe. AWS calls these Prepare and Activate (SOURCE).
- Do both at once, and a rollback leaves old code facing data it cannot read. *You burned the bridge you planned to retreat over.*

**5. Protect what you do not understand.** Two choices for old code that meets new data:
- **Carry it along:** keep unknown fields and write them back. 0 lost (LAB). Protocol Buffers has done this since version 3.5, in its binary form (SOURCE).
- **Refuse:** the server rejects a save from a format that is too old. 0 lost, but 300 saves were refused (LAB). Those people must refresh.
- Carrying along is kinder. Refusing is safer when the new field changes the meaning of the old ones.

**6. Canary: buy information with a small slice.** The new version fails 1% of its requests. Rollback starts at the 5th failure, and takes 60 seconds. Total traffic is 1,000 requests a second (SIMULATION):

| Traffic on the new version | Noticed after | Failed requests in total |
|---|---|---|
| 100% | 1 s | 609 |
| 25% | 2 s | 157 |
| 5% | 10 s | 36 |
| 1% | 48 s | **11** |

- Smaller is safer, but slower to teach you anything.
- **With little traffic, a canary tells you nothing.** To have a 95% chance of seeing even one failure at a 1% failure rate, you need about 300 requests (INFERENCE). A 1% canary on a site with 1 request a second needs over 8 hours.

---

## 5. The trade-offs, and the loop behind the failure

### Consistency or availability, per type of data

| Data | Choice | Why |
|---|---|---|
| The page and its files | Consistency within one visit | Mixing them breaks the screen |
| Which version two visitors see | Availability: they may differ | Nobody notices for an hour |
| Saved scenes | Consistency: refuse rather than lose | A lost setting raises no error |
| What a flag means | Consistency: one meaning, forever | Knight reused one |

**What this design chooses, and why:** it lets *people* be on different versions, because forcing everyone to switch means downtime. It does not let *stored data* be damaged by the older side.

### Cost against latency

- **Draining is slower.** My full replacement took 26 seconds instead of 12 (LAB).
- **Rolling needs spare capacity.** Remove 1 of 8 servers, and the other 7 each carry about 14% more.
- **Blue-green** (a complete second fleet) switches back in seconds. It costs double while both run, and it does **not** remove skew: old tabs still exist.
- **Supporting old versions costs developer time.** So pick a date when each old version ends, and measure who still uses it.

### The systems-thinking lens: the reload loop

A common fix is "if a file is missing, reload the page". During a half-finished rollout, that can feed itself:

```
Servers disagree, so a page cannot find its files
   -> the page reloads by itself
   -> the reload lands on a random version, and its files on others
   -> it fails again, and reloads again
   -> request volume rises, servers slow down
   -> the rollout takes longer, so servers disagree for longer
   -> (back to the top)
```

- With a 50/50 split and 5 files, all five match only 1 time in 32. So an average visitor needs **32 page loads** to get one good page (INFERENCE).
- **Adding servers does not help.** New servers join the same disagreement.
- **What breaks the loop:** keep both sets of files everywhere, so the first failure never happens. Then allow at most one automatic reload, so a mistake cannot multiply.

There is a slower loop, about people. Deploys feel dangerous, so teams deploy less often. Each deploy gets bigger, so it breaks more, and feels more dangerous. **The way out is smaller and more frequent deploys, with automatic rollback.**

**How to spot skew at 3 AM:** put the version on every log line and error. Then ask: "Do errors happen only where client version and server version differ?" Also graph 404s on your asset files. A jump right after a deploy is the clue.

---

## 6. Map to Rare.lab's stack

I know your stack from your prompt, not from inspecting it. Check each point against the real project.

**Patterns you already use:**
- **Content-addressed files in R2** are "add first, delete later". Old and new scenes never overwrite each other.
- **The manifest is your switch.** Upload everything first, then change the manifest. Rolling back means pointing it at the old files.

**Your next ceiling: the embed is an old client that you cannot refresh.**
- A tab lives for hours. A customer's website can keep your runtime for years.
- If someone copied `runtime.js` into their own site, no deploy of yours will ever reach it.
- So on the day you publish scene format 2, some runtimes only understand format 1. If the manifest simply points at format 2, those customer pages break, and you changed nothing on them.

**What I would do, in order:**

1. **Put a `format` number in every scene and manifest today,** even if it is 1 everywhere. It is free now, and painful to add later.
2. **Let one manifest serve several formats.** The runtime takes the newest one it understands:
   ```json
   { "version": 42,
     "formats": { "1": "scenes/ab12.json", "2": "scenes/cd34.json" } }
   ```
   ```js
   const SUPPORTED = [2, 1];                       // newest first
   const f = SUPPORTED.find((n) => manifest.formats[n]);
   if (!f) showFallbackImage();                    // never a blank box on a customer's page
   else loadScene(manifest.formats[f]);
   ```
   Runtimes already in the wild do not know this shape. Keep whatever field they read today.
3. **Guard saves against old tabs.** I ran this on a real Postgres: the old tab changed 0 rows, and the new tab changed 1 (LAB).
   ```sql
   update scenes
      set scene_key = $1, format = $2, rev = rev + 1
    where id = $3
      and rev = $4          -- nobody else saved in between
      and format <= $2      -- never let older code overwrite a newer format
   returning rev;
   ```
   No row back means "not saved". Keep the user's work in the browser, and ask them to refresh. This only protects saves that go through this query. A tab that updates the table directly with older code skips it.
4. **Handle missing files without a loop.** If you build with Vite, it fires an event for this (SOURCE):
   ```js
   window.addEventListener("vite:preloadError", (e) => {
     const last = Number(sessionStorage.getItem("reloadedAt") || 0);
     if (Date.now() - last < 5 * 60_000) return;   // one reload per 5 minutes, then show the error
     e.preventDefault();
     sessionStorage.setItem("reloadedAt", String(Date.now()));
     location.reload();
   });
   ```
   In the **editor**, show a "New version, please refresh" button instead. A reload can destroy unsaved work.
5. **Keep old build files for at least 30 days.** Be careful with R2 lifecycle rules, which can delete by age (SOURCE). Age counts from the upload. If you have not deployed for 31 days, "delete after 30 days" removes your **live** files. Delete by "no longer used by any recent release" instead.
6. **Send `runtime_version` with errors and usage.** Without it, you cannot know when it is safe to stop supporting format 1.

**What not to do yet:** build a canary system with statistics. With little traffic it cannot see small failures. Deploy to your own demo page first, look at it, and keep rollback to one command.

---

## 7. Check yourself

<details><summary>1. Your server handles SIGTERM perfectly: it finishes every request. You still see errors on each deploy. Why?</summary>

The balancer does not know yet, and keeps sending new requests to a closed door. Report "not ready" first, and keep serving until the balancer has noticed.
</details>

<details><summary>2. You ship code that reads and writes a new format, together. Ten minutes later you roll back. What happens?</summary>

Ten minutes of data is in a format the old code cannot read. The rollback causes a second incident. Ship the reader first, and the writer later.
</details>

<details><summary>3. A teammate wants to reuse the unused flag `fast_mode`. What do you say?</summary>

Make a new name. Some old tab, server or embed may still believe the old meaning. Knight Capital is the example.
</details>

---

## 8. References, explained in plain language

**SEC press release and order on Knight Capital (2013).** The official account: the missed server, the reused flag, the 97 emails, the 12 million dollar penalty. *Read it for:* how many small gaps had to line up. Many blog posts also say that engineers removed the new code from the seven good servers and made things worse. I could not confirm that from the SEC pages today.

**Doug Seven, "Knightmare: A DevOps Cautionary Tale".** The version most engineers know, told as a story. I saw only its title in search results. *Read it for:* the argument that a person copying files by hand is the real defect.

**InfoQ, "Feature flags gone wrong", and Statsig on Knight Capital.** They turn the story into rules: do not reuse flags, delete dead code, and keep "turn it on" separate from "deploy it". *Read either one* before you add your tenth flag.

**AWS Builders' Library, "Ensuring rollback safety during deployments".** The Prepare and Activate idea from section 4. It stresses checking that *every* server finished step 1. It also warns that some tools report success when only *enough* servers are healthy. *If you read one article today, make it this one.*

**AWS Builders' Library, "Automating safe, hands-off deployments" (Clare Liguori).** How Amazon moves code through test stages, then production, without a person watching. I could confirm only the outline. *Read it for:* what a mature pipeline looks like.

**Cloudflare docs, "Version skew" (fetched).** The closest match to your stack. Even a normal deploy can take a few seconds to reach every location, so skew exists without a canary. It suggests a staged rollout: ship both sets of files first, then change the page. *Read this one this week.*

**Vercel, "Skew Protection".** The same problem, solved by tagging each request with the version of its page. A hard refresh gets the newest version, and very old versions return 404. *Read it for:* pinning, built as a product.

**Vite docs, "Load Error Handling" (fetched).** Half a page. Explains the missing file event, and says to send the HTML with `Cache-Control: no-cache`. OpenReplay and Sentry have longer guides to the same error.

**Facebook, "Zero Downtime Release" (research paper, SIGCOMM 2020).** At Facebook's size, even draining costs too much capacity. So the new program starts on the *same machine* and takes over the open door from the old one. Half-finished uploads can move to another server. I read summaries only. *Read the APNIC blog version first.* It is much easier.

**Kubernetes docs, "Pod Lifecycle" (fetched), and DEV Community posts on graceful shutdown.** The docs give the 30 second limit. The posts explain the race in section 2, and the pause that fixes it. *Read a post first,* then the docs.

**kmcd.dev, "Protobuf unknown fields".** Protocol Buffers once dropped unknown fields, then changed its mind in version 3.5. Converting to JSON on the way can still lose them. *Read it for:* proof that Google also learned this the hard way.

**tldraw sync source, `protocol.ts` (fetched).** A real multiplayer editor. Client and server compare version numbers when they connect, and the refusal reasons include "client too old" and "server too old". *Read it for:* a small pattern your editor can copy.

**Talks.** I found these listings, but did not watch them, and I found no confirmed YouTube link.
- *Tom Limoncelli, "Live Upgrades on Running Systems: 8 Ways to Upgrade a Running Service With Zero Downtime" (USENIX LISA):* a tour of rolling, canary, feature toggles and live schema changes.
- *Pinterest, on InfoQ:* comparing the canary with a **control** group, instead of with yesterday.

I searched for Reddit, Stack Overflow and Hacker News threads, and found none worth citing.

**Your pasted video: LeetCode system design mock interview.** Full summary in [Day 74](074-leetcode-online-judge-end-to-end.md). Two links to today:
- They put a queue between the API and the code runners. A strong follow-up: "I deploy runners by draining. A runner stops taking new submissions, finishes the current one, then leaves. A contest never sees the deploy."
- They want one test format for all languages. A good follow-up: "I version that format. New runners learn to read version 2 before anything writes it."

---

## 9. One-line takeaway

Old and new code always overlap, so add before you delete, teach everyone to read before anyone writes, and never let one name mean two things.

---

## Sources

- SEC press release: https://www.sec.gov/news/press-release/2013-222
- Knight Capital Group: https://en.wikipedia.org/wiki/Knight_Capital_Group
- WilmerHale summary of the SEC order: https://www.wilmerhale.com/en/insights/client-alerts/knight-capital-settles-rule-15c3-5-violations-with-sec-agrees-to-pay-12-million
- Knightmare: https://dougseven.com/2014/04/17/knightmare-a-devops-cautionary-tale/
- InfoQ, feature flags gone wrong: https://www.infoq.com/articles/feature-flags-gone-wrong/
- Statsig on Knight Capital: https://statsig.com/blog/lose-half-a-billion-dollars-with-bad-feature-flags-knight-capital
- AWS, rollback safety: https://aws.amazon.com/builders-library/ensuring-rollback-safety-during-deployments
- AWS, hands-off deployments: https://aws.amazon.com/builders-library/automating-safe-hands-off-deployments
- Cloudflare, version skew: https://developers.cloudflare.com/workers/versions-and-deployments/version-skew/
- Cloudflare, version affinity: https://developers.cloudflare.com/workers/versions-and-deployments/gradual-deployments/version-affinity/
- Cloudflare, gradual deployments: https://developers.cloudflare.com/workers/versions-and-deployments/gradual-deployments/
- Cloudflare, R2 lifecycle rules: https://blog.cloudflare.com/introducing-object-lifecycle-management-for-cloudflare-r2/
- Vercel, Skew Protection: https://vercel.com/docs/skew-protection
- Vite, building for production: https://vite.dev/guide/build
- OpenReplay on the missing file error: https://blog.openreplay.com/fix-failed-fetch-dynamic-import/
- Sentry on the same error: https://sentry.io/answers/failed-to-fetch-dynamically-imported-module-in-react
- Facebook paper: https://research.facebook.com/publications/zero-downtime-release-disruption-free-load-balancing-of-a-multi-billion-user-website/
- APNIC blog version: https://blog.apnic.net/2021/03/29/how-facebook-achieves-disruption-free-updates-with-zero-downtime/
- Kubernetes, Pod Lifecycle: https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/
- Graceful shutdown during a rolling update: https://dev.to/yutaroyamanaka/understand-how-graceful-shutdown-can-achieve-zero-downtime-during-k8s-rolling-update-15eh
- The case for a preStop sleep: https://levelup.gitconnected.com/zero-dropped-requests-during-a-kubernetes-rollout-the-case-for-a-prestop-sleep-94824031b5fa
- Protobuf unknown fields: https://kmcd.dev/posts/protobuf-unknown-fields/
- tldraw sync protocol: https://github.com/tldraw/tldraw/blob/main/packages/sync-core/src/lib/protocol.ts
- Limoncelli talk: https://www.usenix.org/conference/lisa15/conference-program/presentation/limoncelli-2
- Pinterest talk: https://www.infoq.com/presentations/pinterest-deployment-validation-degradation/
