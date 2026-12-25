# Day 104: How do you keep millions of log lines a second, without the logs taking down the app?

**Date:** 2026-12-25
**Difficulty:** Advanced (builds on LSM trees Day 21, Bloom filters Day 28, tracing Day 39, tenant isolation Day 67)
**Topic:** Logging at scale. How to store a flood of events cheaply, search it, and drop the right parts when it overflows.
**Stack relevance:** Your Workers and Supabase both charge for logs by volume, and your embeds run on other people's traffic. Section 6 does the sums.
**Lab:** a real Postgres and the real ClickHouse engine, on 4 CPU cores. Script: [labs/104-logging-lab.sh](labs/104-logging-lab.sh). It takes about a minute.

**How to read the claims:**
- **LAB** = I ran it today, twice. Numbers are from the second run. The log data is invented, and more regular than real logs, so expect worse compression in real life.
- **SOURCE** = stated in search excerpts of the linked page. I could not open the full pages, because this environment blocks those sites.
- **MEMORY** = standard knowledge I did not re-check today.
- **INFERENCE** = my own reasoning or arithmetic.

---

## 0. Six words you need

- **Log line:** a note the app writes about something that happened. *A line in a ship's logbook.*
- **Structured log:** the same note as named fields, such as `status=500, ms=812`. *A form with boxes, not a diary paragraph.*
- **Wide event:** one structured log per request, with every useful fact on it. Stripe calls it a canonical log line.
- **Cardinality:** how many different values a field can have. Region has 5. Request ID has millions.
- **Columnar storage:** keep all the statuses together, all the paths together, and so on. *Sort a shop's receipts into one box of dates and one box of totals. Adding up totals now means opening one box.*
- **Sampling:** keep some events, and note how many each one stands for.

The whole lesson is one tension: **you need logs most when things break, and that is exactly when they flood.**

---

## 1. The company and the breaking number

**Cloudflare, 14 November 2024. About 55% of the logs it normally sends to customers were lost, over about 3.5 hours.** (SOURCE)

The chain, in order (SOURCE):

1. A change to support a new dataset produced a **blank configuration** for Logfwdr, the program that forwards logs. Blank meant "no customer wants logs".
2. The team noticed and reverted within minutes.
3. But Logfwdr had an old safety rule: if the configuration is missing, forward logs for **everyone**. This is called **failing open**. The intention was to never lose data.
4. The next system, Buftee, keeps a separate buffer per customer job. It suddenly needed about **40 times** more buffers (figure from press coverage).
5. Buftee had overload protection, but it had not been configured. It stopped responding, and recovery took hours.

**The breaking number is the ratio: under 5 minutes of bad input, 3.5 hours of damage.**

**The everyday flood is large too.** Cloudflare's logging post says 500,000 to 800,000 requests per second fail across its network (SOURCE). Suppose you store one line for each, at the 175 bytes my lab lines use:

- 800,000 x 175 bytes = 140 MB every second, or about **12 TB a day** (INFERENCE)
- My lab's Postgres, with every field indexed, took in 64,000 lines a second. You would need about **13 of those**, before adding any spare copies (INFERENCE)

---

## 2. Why the naive design dies

**The demo version:** each request writes several log lines straight into a database table, and every field is indexed so you can search anything.

*It is an office where every worker must file each note in a cabinet, and update nine card catalogues, before serving the next customer.*

1. **Indexing everything is expensive.** The indexed table took in **64,000 rows/s**, against **306,000** without the index, and grew from 265 MB to 390 MB (LAB). Uber left its Elasticsearch-based setup partly because of the cost of indexing every field (SOURCE).
2. **The app waits for the logger.** I froze the log destination for 3 seconds. An app that wrote logs directly went from **3,104 finished requests per second to 0**, for all 3 seconds (LAB). Nothing was wrong with the app. *The shop shut because the receipt printer jammed.*
3. **One loud customer drowns the rest.** With one shared buffer, a flood from a single tenant made 99 quiet tenants lose **56.9%** of their logs (simulation).

---

## 3. The architecture, top to bottom

```
Clients (browser, phone, embed)
  |  Job: report errors, a few per session at most.
  |  Analogy: a guest may ring the complaint bell, but not lean on it.
  v
Edge / CDN and load balancer
  |  Job: attach a request ID. Rate limit the endpoint that receives client errors.
  |  Analogy: a numbered ticket at the door.
  v
Stateless app tier
  |  Job: build ONE wide event per request. Decide whether to keep it.
  |  Put it in a small memory queue. Never wait for that queue.
  |  Analogy: drop the form in the out-tray. If the tray is full, bin it and count it.
  v
Agent on each machine
  |  Job: collect, batch, compress, retry with backoff.
  |  Analogy: the mail van that leaves when full, not once per letter.
  v
Gateway
  |  Job: a quota per tenant, a cap on total buffers, removal of secrets.
  |  Analogy: every customer gets a phone line. Nobody gets all the lines.
  v
Durable queue (Kafka or similar)
  |  Job: absorb spikes, so storage can fall behind and catch up.
  |  Analogy: the waiting room.
  v
Columnar store, sharded, with replicas
  |  Job: write big sorted batches. Few indexes.
  |  Recent days on fast disk, older data in object storage, then delete.
  |  Analogy: today's papers on the desk, last month's in the basement.
  v
Query layer
     Job: require a time range, limit cost per query, cache dashboards.
     Analogy: a librarian who asks "which week?" before walking to the shelves.
```

**Two real versions, with opposite bets:**
- **Uber:** ClickHouse, a columnar database. One node took in about **300,000 logs a second**, roughly ten times an Elasticsearch node in its tests (SOURCE).
- **Grafana Loki:** indexes only a few labels, such as the service name. The log text sits in compressed chunks, usually in object storage (SOURCE). It is cheap to keep, and slower when you search for one rare word (INFERENCE).

**One event, end to end.** A visitor in Mumbai opens a page with an embed, and the scene fails to load.
1. The Worker builds one event: tenant 250, path `/scene/load`, status 500, 812 ms, request ID.
2. It is an error, so it is always kept. It joins a batch.
3. The gateway sees that tenant 250 is within quota. The queue holds the batch for a second or two.
4. The store writes it next to tenant 250's other rows.
5. You ask "errors for tenant 250 today". The store reads **1 block out of 123** (LAB, 1 million rows).

**What breaks at three sizes (INFERENCE):**

| Events per day | What works | What breaks next |
|---|---|---|
| 1 million | Your platform's built-in log viewer | Nothing. Stop here if you can |
| 100 million | One wide event per request, sampling, one columnar database | The bill, then one noisy tenant |
| 10 billion+ | Agents, a durable queue, sharded storage, tenant quotas | Overload in the log pipeline itself |

---

## 4. The transferable mechanisms

**1. Store by column, sorted by how you search.** Same 1 million events (LAB):

| Store | Size | Rows taken in per second |
|---|---|---|
| Raw JSON file | 175 MB | |
| JSON file, gzipped | 31 MB | |
| Postgres JSON, no index | 265 MB | 306,000 |
| Postgres JSON, every field indexed | 390 MB | 64,000 |
| ClickHouse, sorted by tenant then time | **36 MB** | **1,321,000** |

- Similar values side by side compress very well. Tenant cost 0.01 bytes per row. Path cost 0.61.
- Random values do not compress. `request_id` alone used **32 of about 36 bytes**. One random ID cost more than everything else combined.
- Counting errors per path took **6 ms**, against **378 ms** in Postgres. It opened two boxes, not every receipt.
- Gzip was smallest, but you cannot search it without unpacking it. Postgres did not get a summary table or a tuned index here, so this is not its best case.

**2. Index less. Skip more.**
- ClickHouse keeps one index entry per block of about 8,000 rows, not per row. That is a **sparse index**. *Tabs on a filing cabinet, not a catalogue of every page.*
- It only helps when the question matches the sort order. Tenant 250: 1 block of 123. A random request ID: **123 of 123**.
- A **Bloom filter** (Day 28) is a tiny note per block that says "definitely not here" or "maybe here". For 1.3 MB extra, the request ID search dropped to **1 block of 123**.
- Honest limit: at 1 million rows, even the full scan took 9 ms, about the same as the Postgres index. Skipping pays off when there are billions of rows.

**3. Batch the writes.**
- 900 rows in one insert: **4 ms**, 1 file group on disk. As 900 single inserts: **1,788 ms** and 900 file groups.
- File groups must later be merged (Day 21). I turned merging off to see what happens when it falls behind. ClickHouse began slowing writers on purpose: 13 ms per insert at 1,000 groups, then 104 ms, then 204 ms.
- That is **backpressure** (Day 13), and it is healthy. My first version of this lab ran into it and appeared to hang.

**4. A bounded queue, and a decision about what happens when it is full.** Sink frozen for 3 of 5 seconds (LAB):

| Logger | Requests finished in each second | Log lines dropped |
|---|---|---|
| Write directly | 3104, **0, 0, 0**, 3120 | 0 |
| Queue of 1,000, wait when full | 3088, 1001, **0, 0**, 3088 | 0 |
| Queue of 1,000, drop when full | 3104, 3120, 3120, 3120, 3104 | 8,359 |

- A queue alone only delays the crash. The **drop rule** is what protects the app.
- Always count the drops, and show the count. Silent loss looks like "no errors".

**5. Sample by value, and store the weight.**
- Keep every error, and 1% of successes. Each kept success carries `weight = 100`.
- I kept **19,701** of 1,000,000 rows. Adding up the weights gave **988,911**, about 1% off the true total. All **9,911** errors survived.
- Keeping a flat 1% of everything saved only **108** of those errors.
- The decision comes **after** the request finishes, because only then do you know it failed. This is **tail sampling** (Day 39).

**6. Quotas per tenant, and a cap on the number of tenants.**
- A small quota each cut the quiet tenants' loss from 56.9% to **0%**. The noisy tenant lost 99.7% (simulation).
- Cloudflare shows the second half. Buftee already had a buffer per customer. What overwhelmed it was **too many buffers**. Isolation needs a total limit too.

---

## 5. The trade-offs, and the loop behind the failure

### Consistency or availability, per type of data

| Data | If the log pipeline is down | Why |
|---|---|---|
| Debug and access logs | Drop and count (availability) | Losing some is annoying. Stopping the app is worse |
| Error events | Save to local disk, then drop | Worth some effort, not an outage |
| Audit trail ("who deleted this scene?") | Refuse the action (consistency) | An unrecorded deletion is a real harm |
| Billing usage | Never sample. Durable and deduplicated (consistency) | It is money (Day 99) |

**Key point:** the last two rows are not logs. Write them in the same database transaction as the action. Never send them through a pipe that is allowed to drop.

**This design's choice:** availability of the app over completeness of the logs, with the loss measured.

### Cost against latency

- **Bigger batches** are cheaper, but logs appear seconds later.
- **More indexes** make some searches faster, and every write dearer.
- **Longer retention** is cheap in object storage, and slow to read.

### The systems-thinking lens: logging makes the outage worse

```
Something fails
   -> each failure writes more log lines (stack traces, retries)
   -> the log pipe fills up
   -> app threads wait on the logger
   -> requests time out, and clients retry
   -> more failures
   -> (back to the top)
```

This is a **reinforcing loop**: its output feeds its own input. Cloudflare met a cousin of it, a **metastable failure**. The trigger was fixed in minutes, but the overload had put the system into a state it could not leave alone.

**Adding capacity does not break the loop.** A bigger pipe takes longer to fill, then fails the same way. What breaks it:

1. **Never wait for the logger.** This cuts the link between "pipe is full" and "app is slow".
2. **Cap lines per request and per error type.** After 100 identical errors in a minute, write "and 4,212 more like this".
3. **Fail to the last known good state.** Missing configuration should mean "keep using the previous one". Not "nobody", and not "everybody".
4. **Test the overload protection.** Send 40 times normal traffic in staging, and check that the limit triggers. An untested limit is a hope.
5. **Keep a separate way to see the log system.** It cannot reliably report its own death.

---

## 6. Map to Rare.lab's stack

I know your stack from your prompt, not from inspecting it. Check each point against the real project.

**What already helps you:**
- **Content-addressed scenes on R2.** Put the scene hash in every event. Then "which version broke?" has an exact answer.
- **Stateless Workers.** Each one can build its wide event with no shared state.
- **A published embed needs no logging to render.** Keep it so. Error reports must be fire and forget, outside the render loop.

**Your next ceiling: log volume follows your customers' traffic, not yours.** One customer on a busy homepage could multiply your log bill overnight.

Prices I found (SOURCE, check the live pages):
- **Workers Logs:** 20 million events a month included on the paid plan, then $0.60 per million. Kept for up to 7 days.
- **Supabase:** Pro includes 20 GB of log ingest a month, then $0.50 per GB. Kept for 7 days. A third-party blog says this charge begins in early 2027. I could not confirm the date.

An example: 10 million embed loads a day, each passing through a Worker, over 30 days (INFERENCE):

| Style | Events a month | Extra cost |
|---|---|---|
| 4 log lines per request | 1.2 billion | about $708 |
| 1 wide event per request | 300 million | about $168 |
| 1 wide event, all errors (say 1%), 1% of the rest | about 6 million | $0, inside the quota |

**A pattern for a Worker** (a sketch, not run on Cloudflare):

```js
export default {
  async fetch(req, env, ctx) {
    const start = Date.now();
    const ev = { path: new URL(req.url).pathname, colo: req.cf?.colo };
    try {
      const res = await handle(req, env, ctx, ev); // handlers add ev.tenant, ev.sceneHash
      ev.status = res.status;
      return res;
    } catch (e) {
      ev.status = 500;
      ev.error = String(e).slice(0, 500);
      throw e;
    } finally {
      ev.ms = Date.now() - start;
      const important = ev.status >= 500 || ev.ms > 2000;
      if (important || Math.random() < 0.01) {
        ev.weight = important ? 1 : 100;
        console.log(JSON.stringify(ev));
      }
    }
  },
};
```

**Two traps:**
- `head_sampling_rate` in Workers defaults to 1, meaning keep all. Setting it to 0.01 keeps one request in a hundred (SOURCE). It decides at the start, so it throws away most errors too. Leave it at 1 and sample in code.
- Workers can also write an automatic log for each request, which would undo the saving. Look for the invocation logs setting and turn it off (MEMORY).

**What I would do, in order:**
1. **Look at this month's volume** in both dashboards. Divide by requests. That gives your lines per request.
2. **Move to one wide event** with tenant, scene hash, runtime version, status and time.
3. **Cap embed errors:** at most 5 reports per page load, and one per distinct message. A shader error inside a 60 frames per second loop could otherwise send 3,600 reports a minute, per visitor.
4. **Count per-customer usage elsewhere.** Workers Analytics Engine keeps data for three months and stores a sample weight for you (SOURCE). It samples, so use it for charts, not invoices.
5. **Keep an audit table in Postgres** for deletes, publishes and permission changes, written in the same transaction.
6. **Never log tokens, cookies or full URLs with secrets.** A log is a copy of your data with weaker locks (Days 90 and 103).

**What not to do yet:** run your own ClickHouse or Kafka. At your size the hosted viewers are enough. Consider it when you need more than 7 days of history, or when the bill is larger than the time it would take to run it.

---

## 7. Check yourself

<details><summary>1. A teammate says: "We put a queue in front of the logger, so logging can never slow the app." What do you ask?</summary>

"What happens when it is full?" If the app waits, you have only delayed the freeze. In the lab, a queue of 1,000 bought about a third of a second. If the queue has no limit, the app runs out of memory instead. It needs a limit, a drop rule and a drop counter.
</details>

<details><summary>2. Your log table is sorted by time only. Loading one customer's errors is slow. Why, and what is the fix?</summary>

Every block of time holds a mix of all customers, so the store must read them all. Sort by tenant first, then time, and one customer's rows sit together. The cost: "everything in the last 5 minutes, for all customers" now touches more places. Splitting the data by day keeps that acceptable.
</details>

<details><summary>3. Should a log forwarder with missing configuration fail open or fail closed?</summary>

Neither. Fail closed loses everyone's logs. Fail open sends everything, and can crush the next system, as at Cloudflare. Keep the last good configuration, raise an alarm, and reject an empty one at deploy time.
</details>

---

## 8. References, explained in plain language

**Cloudflare, "Cloudflare incident on November 14, 2024, resulting in lost logs".** The company's own account of the chain in section 1. *Read it for:* how two safety features, one badly chosen and one not switched on, combined into an outage.

**Coverage by The Register, BleepingComputer, Tech Monitor and CyberInsider.** Shorter retellings. Tech Monitor has the fortyfold figure. CyberInsider passes on the comparison to an unfastened seatbelt: fitted, but useless when needed. *Read one of them* if the original is too detailed.

**Cloudflare, "Log analytics using ClickHouse".** Why it moved error logs away from Elasticsearch. It names "mapping explosion", where every new field name adds to an ever-growing central list. Other sites say each record shrank from about 600 bytes to 60. I could not confirm that in Cloudflare's own text. *Read it for:* a design close to today's lab.

**Uber, "Fast and Reliable Schema-Agnostic Log Analytics Platform", plus slides from a 2020 meetup.** Uber's logs have over 40 fields on average, and teams invent new ones freely. One column per field created too many files. So Uber stores names and values as paired lists, grouped by type, and keeps the raw log beside them. *Read it for:* how to stay flexible without indexing everything.

**Grafana Loki docs: architecture, labels and Bloom filters.** Labels should have few values, ideally tens. Never use a request ID as a label, because each value creates its own stream of tiny files. Put it in "structured metadata" instead. The Bloom filter feature is marked experimental and is meant for large installations. *Read the labels page* before using any label-based log tool.

**Stripe, "Fast and flexible observability with canonical log lines", Brandur Leach.** One summary line per request per service, written even when the request fails. *Read it for:* the most useful logging habit you can adopt this week.

**Boris Tane, "Logging Sucks" (loggingsucks.com), seen as excerpts of a mirrored copy.** An essay arguing that scattered lines are written for the author's convenience, and wide events for the person debugging. *Read it for:* clear before and after examples.

**Charity Majors, "Logs vs Structured Events".** She argues for wide structured events, and even for dropping the word "logs". She co-founded Honeycomb, which sells this approach, so weigh that. *Read it for:* the strongest version of the argument.

**Hacker News discussion, item 39529775.** One commenter says that whoever makes wide events affordable from startup to giant scale will do very well. *Read it for:* the honest objection, which is cost.

**Research paper: "Scuba: Diving into Data at Facebook" (VLDB 2013).** Facebook's debugging database took in millions of rows per second, kept in memory on hundreds of servers with 144 GB each. Rows carry a sample rate, and old data expires as fast as new data arrives. *Read it for:* mechanism 5 at giant scale. It is short for a research paper.

**ClickHouse, "Scaling our observability platform beyond 100 petabytes".** Its internal log system holds nearly 500 trillion rows. Summaries say a simpler pipeline cut CPU use by about 90%. ClickHouse sells this product, so read it as a vendor's story. *Read it for:* how much effort goes into only moving logs around.

**Video: "LogHouse", ClickHouse Open House.** The talk about that same system, including the move away from Datadog. *Watch it if* you prefer a speaker to an article. I read only its description.

**Log4j manual, "Asynchronous loggers", and bug LOG4J2-485.** The manual covers what to do when the queue is full. The bug is a good story: the thread that empties the queue tried to write a log itself, waited for space, and so waited for itself for ever. *Read them for:* mechanism 4 in a real library.

**Pino docs, "Asynchronous Logging".** For Node.js. Buffered logging is faster, but the last lines can vanish in a crash. *Read it for:* that trade-off in one page.

**Cloudflare Workers Logs and Analytics Engine docs, and Supabase logs pricing docs.** Your real limits. One surprise: if you scan more than 100 times what you ingest on Supabase, the next month can drop to 10 queries a minute and 24 hours of history. *Read the pricing pages* before turning on verbose logging.

**I looked for Reddit and Stack Overflow threads too.** The searches returned none that matched, so I list none.

**Your pasted video: LeetCode system design mock interview.** Full summary in [Day 74](074-leetcode-online-judge-end-to-end.md). They never discuss how to see what the system is doing. If you have two minutes left in such an interview, add this: "Each submission writes one wide event with contest ID, language, queue wait, run time and result. I keep every failure and sample the passes. During a contest I watch queue wait per language, because it rises before users complain. User code's own printed output is capped, so an endless print loop cannot fill our logs."

---

## 9. One-line takeaway

Logs are guests of your app, so give them a small room, sort them by how you will search, keep the rare ones, and never make a customer wait for them.

---

## Sources

- Cloudflare, lost logs incident: https://blog.cloudflare.com/cloudflare-incident-on-november-14-2024-resulting-in-lost-logs/
- The Register: https://www.theregister.com/2024/11/27/cloudflare_logs_data_loss_incident/
- BleepingComputer: https://www.bleepingcomputer.com/news/security/cloudflare-says-it-lost-55-percent-of-logs-pushed-to-customers-for-35-hours/
- Tech Monitor: https://www.techmonitor.ai/hardware/cloud/cloudflare-logs-data-loss
- CyberInsider: https://cyberinsider.com/cloudflare-system-outage-results-in-loss-of-customer-logs/
- Cloudflare, log analytics using ClickHouse: https://blog.cloudflare.com/log-analytics-using-clickhouse
- Uber, log analytics platform: https://www.uber.com/blog/logging/
- Uber slides, ClickHouse meetup: https://presentations.clickhouse.com/meetup40/uber.pdf
- Loki architecture: https://grafana.com/docs/loki/latest/get-started/architecture.md
- Loki label best practices: https://grafana.com/docs/loki/latest/get-started/labels/bp-labels/
- Loki Bloom filters: https://grafana.com/docs/loki/latest/operations/bloom-filters/
- Stripe, canonical log lines: https://stripe.com/blog/canonical-log-lines
- Logging Sucks: https://loggingsucks.com
- Charity Majors, Logs vs Structured Events: https://charity.wtf/p/logs-vs-structured-events
- Hacker News discussion: https://news.ycombinator.com/item?id=39529775
- Scuba paper, VLDB 2013: https://www.cs.uic.edu/~brents/cs494-cdcs/papers/scuba.pdf
- ClickHouse, beyond 100 petabytes: https://clickhouse.com/blog/scaling-observability-beyond-100pb-wide-events-replacing-otel
- Video, LogHouse: https://clickhouse.com/videos/loghouse
- Log4j asynchronous loggers: https://logging.apache.org/log4j/2.x/manual/async
- LOG4J2-485: https://issues.apache.org/jira/browse/LOG4J2-485
- Pino, asynchronous logging: https://github.com/pinojs/pino/blob/master/docs/asynchronous.md
- Cloudflare Workers Logs: https://developers.cloudflare.com/workers/observability/logs/workers-logs/
- Cloudflare Analytics Engine sampling: https://developers.cloudflare.com/analytics/analytics-engine/sampling/
- Cloudflare Analytics Engine limits: https://developers.cloudflare.com/analytics/analytics-engine/limits
- Supabase, logs ingest: https://supabase.com/docs/guides/platform/manage-your-usage/logs-ingest
- Supabase, logs query: https://supabase.com/docs/guides/platform/manage-your-usage/logs-query
- Supabase pricing: https://supabase.com/pricing
