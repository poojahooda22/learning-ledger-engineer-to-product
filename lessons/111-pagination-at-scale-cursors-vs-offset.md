# Day 111: How do you show page 50,000 without reading the 49,999 pages before it?

**Date:** 2027-01-01
**Difficulty:** Advanced (builds on sharding Day 10, caching Day 19, pooling Day 78, plan flips Day 105)
**Topic:** Pagination at scale. Handing out a huge, changing list in small pieces, without slowing down and without losing rows.
**Stack relevance:** Every list, gallery, feed, export and sync API you will ever ship. See section 6.
**Lab:** [labs/111-pages-lab.sh](labs/111-pages-lab.sh). Real Postgres 16 with 10 million rows. About 100 seconds, 3 GB of disk.

**How to read the claims:**
- **LAB** = I ran it today on one 4-core machine, with all data in memory. I ran it three times. Timings are from the second run, and the others gave the same picture. Part H was added later, so its timings are from the third.
- **SOURCE** = I opened the page or the code and read it there.
- **EXCERPT** = I saw only a search summary, because this environment blocked the site.
- **MEMORY** = standard knowledge I did not re-check today.
- **INFERENCE** = my own reasoning or arithmetic.

---

## 0. Six words you need

- **Pagination:** cutting a long list into pages.
- **Offset:** "skip 1,000,000 rows, then give me 20."
- **Cursor:** a bookmark. "Give me 20 rows *after this one*." Also called **keyset** or **seek** pagination.
- **Index:** a sorted copy of some columns. The database can jump to any point in it, like a dictionary.
- **Tie-breaker:** a unique column, usually the id, added to the sort so that no two rows are equal.
- **Deep page:** a page far from the start.

The lesson in one sentence: **remember the last row you showed, not how many rows you showed.**

*A bookmark takes you straight to your page. "The 80,000th word" makes you count from the first word.*

---

## 1. The company and the breaking number

**GitLab** publishes its own example. Showing 20 users on page 50,000 made the database read

> **1,000,000 rows to show 20. It took 5.5 seconds.** Page 1 took about 2 ms (SOURCE).

**Shopify** hit the same wall on shops with large catalogues. At an offset of 100,000, a cursor was over 400 times faster (EXCERPT). The worse news was the side effect. Slow deep pages held all the database connections, so quick, unrelated requests timed out while waiting (EXCERPT).

Why would anyone visit page 50,000? People rarely do. **Programs do:** sync jobs, exports, search engine crawlers and scrapers. They start at page 1 and never get bored.

---

## 2. Why the naive design dies

The demo version is one line: `order by created_at desc limit 20 offset 1000000`.

### Death 1: you pay for every row you skip

The Postgres manual says it plainly: skipped rows "still have to be computed inside the server" (SOURCE). My 10 million scenes (LAB):

| Rows skipped | Offset | Find ids first, then fetch rows | Cursor |
|---|---|---|---|
| 0 | 1.0 ms | 1.4 ms | 1.2 ms |
| 100,000 | 12 ms | 7 ms | 1.6 ms |
| 1,000,000 | 147 ms | 73 ms | 1.5 ms |
| 5,000,000 | **650 ms** | 289 ms | **1.2 ms** |

- At a depth of 1,000,000, offset touched **23,066** blocks of 8 KB. The cursor touched **5**.
- The middle column is a popular trick. It roughly halves the pain, but the line still climbs.
- My data was all in memory. From disk, it would be much worse (INFERENCE).
- Walking all 10 million rows, 20 at a time, steps over about **2.5 trillion** rows in total (INFERENCE: N squared, divided by 40).

### Death 2: the list moves while you read it

One reader walks 10,000 rows, 20 a page, while the list changes (LAB):

| What happens between pages | Offset | Cursor on (time, id) |
|---|---|---|
| One new scene arrives | **526 shown twice** | 0 |
| One already seen scene is deleted | **476 never shown** | 0 |

*You are counting people in a queue by position. Someone joins at the front, and the last person you counted gets counted again.*

On a screen, a repeat is ugly. In an export or a sync job, a missed row is **silent data loss**.

### Death 3: "Showing 1 to 20 of 10,000,000"

That friendly total took **612 ms**, more than any page before 5 million deep. Stopping the count at 1,001 took **1.2 ms** (LAB). GitLab does exactly this, and shows "1000+" (SOURCE).

---

## 3. The architecture, top to bottom

```
Clients (people, sync jobs, crawlers)
  |  Job: send back the cursor they were given. Never invent one.
  |  Analogy: a cloakroom ticket. You hand it in, you do not read it.
  v
Edge / CDN
  |  Job: cache public pages by cursor.
  |  Analogy: photocopies of pages that are already finished.
  v
Load balancer
  |  Job: send the request to any healthy server.
  |  Analogy: a queue marshal. No server needs to remember you.
  v
Stateless app tier
  |  Job: cap the page size, check the cursor, ask for ONE extra row.
  |       If row 21 exists, there is a next page. No count needed.
  |  Analogy: a librarian who reads your bookmark.
  |
  |-- small separate connection pool for exports and crawlers
  |     Analogy: a separate ticket window for people with 500 tickets.
  v
Cache
  |  Job: hold the first page or two, where most people stay.
  |  Analogy: today's newspaper on the counter, old ones in the archive.
  v
Database primary + read replicas
  |  Job: jump into an index that matches filter + sort + id, read 21 rows.
  |  Analogy: open the dictionary at "M", not at "A".
  v
Sharding
  |  Job: give every shard the SAME cursor. Each returns 20. Merge, keep 20.
  |  Analogy: 16 clerks each show their next 20 cards, and you pick the top 20.

Load shedding: a maximum page size, a maximum offset, a query time limit.

Async pipeline, for "give me everything":
     Job: a background job writes one file to object storage. Send a link.
     Analogy: do not photocopy the archive at the front desk. Post it.
```

**One request, end to end.**
1. Meera opens a gallery of 10 million scenes. The app reads 21 rows and shows 20.
2. It returns a cursor made from row 20: its time and its id.
3. Meanwhile 300 new scenes are published. They land *above* Meera's place.
4. Meera scrolls. The browser sends the cursor. The index jumps straight there.
5. Meera sees rows 21 to 40 of the list they started with. No repeats, and the same speed on every page.

**What breaks at three sizes (INFERENCE):**

| Size | What works | What breaks next |
|---|---|---|
| 1,000 rows | Offset, page numbers, exact count. All fine | Nothing. Keep it simple |
| 100,000 | Offset still feels fast to people | Crawlers go deep, and rows repeat or vanish |
| 10 million and more | Cursor, matching index, capped count | One machine. Then shard, and merge by cursor |

---

## 4. The transferable mechanisms

**1. Seek, do not skip.** Store the sort values of the last row, and ask for what comes after. The cost depends on the page size, not on the depth. The same idea restarts a video upload, a log reader (Day 42) or a crashed batch job. Shopify's open source `job-iteration` library saves a cursor so that an interrupted job carries on from where it stopped (SOURCE).

**2. Always add a tie-breaker.** An import of 50 scenes often gives all 50 the same time. With a cursor on time only, the next page asks for "older than that time", and skips the rest of the group (LAB):

| Cursor | Missed out of 10,000 |
|---|---|
| Time only | **6,000** |
| Time and id | **0** |

Elastic gives the same warning: without a tie-breaker, pages "could miss or duplicate hits" (SOURCE).

**3. Keep the cursor exact.** Postgres stores time to a *millionth* of a second. JavaScript's `Date` keeps a *thousandth*. I passed the cursor through that rounding, and **865 of 10,000** rows vanished, even with a tie-breaker (LAB).
- `new Date("...00.000137+00:00")` becomes `...00.000Z`. The bookmark moved, and rows in the gap are skipped.
- **Carry the time as text. Never parse it.**

**4. The index must match the whole question.** That means filters first, then the sort, then the id. I asked for the newest 20 scenes with a rare filter (LAB):

| Index | Time |
|---|---|
| Sort columns only | 341 ms |
| Filters, then sort columns | **1.5 ms** |

A cursor is not magic. With the wrong index, the database still walks past everything that does not match. The price is real: each index slows writes, and GitLab warns that you cannot make every mix of filter and sort fast (SOURCE).

**5. Merging shards: ask each for a little.** Shard 3 cannot know which of its rows are in the global top 10,000. So with an offset, every shard must send *all* its candidates. For 20 rows after skipping 10,000, on 16 shards (LAB):

| | Rows sent | Data |
|---|---|---|
| Offset | 160,320 | 21 MB |
| Cursor | **320** | **42 KB** |

- Both gave the same 20 rows.
- Vitess, the sharding layer born at YouTube (MEMORY), does this in its code: it sends `count + offset` to every shard, then drops the extra rows in memory (SOURCE).
- Elasticsearch has the same problem. That is why it refuses to page past **10,000** hits by default (SOURCE).

**6. Freeze the list, if the order itself moves.** Cursors assume a row keeps its place. Sort by *likes*, let 20 scenes gain likes between pages, and **822 of 10,000** were never shown (LAB). They jumped from "ahead of you" to "behind you". Choices:
- **Accept it** for a fun feed.
- **Sort by something that never changes,** such as created time.
- **Take a snapshot:** save the ranked ids once, and page through the saved list. Elasticsearch's version is called a *point in time* (SOURCE). Keeping old versions alive costs space, so give it a short life.

---

## 5. The trade-offs, and the loop behind the failure

### What you give up

- **You lose "jump to page 37".** There is no row count to jump by. Offer something better: jump to a *date*, a letter, or a search. Those are all seeks.
- **Going back needs care.** Flip the sort and the comparison, then reverse the 20 rows.
- **Cursors are tied to one sort.** If the user changes the sort, start again.

### Consistency or availability, per type of data

| Data | Choice | Why |
|---|---|---|
| Public gallery | Availability. A replica a second behind is fine | Nobody notices one missing new scene |
| "My projects", just after saving | Consistency. Read your own writes (Day 31) | "Where is my work?" is a support ticket |
| Total count | Availability. "1000+" or an estimate | Nobody acts on the exact number |
| Export or billing list | Consistency. One frozen snapshot | A missed row is a wrong answer |

**What this design chooses, and why:** speed that does not depend on depth, and no lost rows, at the cost of page numbers.

### Cost against latency

- **Bigger pages** mean fewer trips but heavier ones. 20 to 50 for people, and up to a few hundred for programs.
- **One more index** makes one list fast, and every write a little slower. Add them only for the lists people really open.

### The systems-thinking lens: the full connection pool

10 shared connections, 400 requests a second. Nearly all are tiny lookups. A few come from a crawler, 2 million rows deep (LAB):

| Crawler's share of requests | Typical quick request | Slowest 1% |
|---|---|---|
| None | 0.5 ms | over 1 ms |
| 4%, offset | 0.6 ms | over **527 ms** |
| 10%, offset | **1,976 ms** | over 3,910 ms |
| 10%, **cursor** | 0.6 ms | over 2 ms |

Look at the 4% row. **The typical request looks healthy while the slowest are already in trouble.** At 10% there is no steady state: in a longer 12 second run, the typical wait grew to 3,163 ms.

*Ten supermarket tills. A few shoppers with 2,000 items each, and everyone with one banana waits.*

In production it feeds itself (INFERENCE):

```
A crawler goes deeper
   -> each page takes longer and holds a connection longer
   -> quick requests wait for a free connection, and time out
   -> users refresh, and apps retry
   -> the crawler times out too, and asks for the same deep page again
   -> even fewer free connections (back to the top)
```

**More connections do not fix it.** The next page is always more expensive than the last. What breaks the loop:
1. **Make every page cost the same.** That is the cursor.
2. **Refuse deep offsets.** Sentry's code has a limit that raises "Pagination offset too large" (SOURCE).
3. **Give crawlers and exports their own small pool,** so they can only slow each other down.
4. **Set a query time limit,** and back off between retries.

**How to spot it at 3 AM:** the database looks busy and every quick query is slow, but only *sometimes*. Sort running queries by age. If you see `OFFSET` with a large number, block that client first.

---

## 6. Map to Rare.lab's stack

I know your stack from your prompt, not from inspecting it. Check each point against the real project.

**What you already have:**
- **R2 already pages by cursor.** `list()` returns up to 1,000 objects, a `truncated` flag and a `cursor`. Cloudflare warns that a page may hold *fewer* than you asked for, so loop on `truncated`, never on the count (SOURCE).
- **Immutable scenes.** A published scene keeps its created time, so its place in the list never moves. That is the ideal thing to put behind a cursor.

**Your next ceiling: Supabase's easy path is offset.**
- `.range(20, 39)` in supabase-js is an offset (SOURCE).
- The `anon` role is cut off after **3 seconds**, and `authenticated` after **8** (SOURCE). So a deep page does not just get slow. One day it fails, and it fails again on every retry.
- A response is capped too. Supabase's self-hosting file sets 1,000 rows by default (SOURCE). Check your own project's setting. A script that reads "everything" in one call may quietly stop there.
- You will meet this first in a **public template gallery** or an **export**, not in a user's own 40 projects.

**What I would do, in order:**

1. **Leave small lists alone.** A user's own projects can use `.range()` for years.
2. **For a large list, add the matching index and a function.** I ran this with RLS on (LAB):
   ```sql
   create index on proj (team, created_at desc, id desc);

   create function next_page(p_team int,
                             p_time timestamptz default 'infinity',
                             p_id uuid default 'ffffffff-ffff-ffff-ffff-ffffffffffff')
   returns setof proj language sql stable as $$
     select * from proj
     where team = p_team and (created_at, id) < (p_time, p_id)
     order by created_at desc, id desc
     limit 20
   $$;
   ```
   - 30,000 rows deep, it touched **4** blocks. The offset version touched **1,184**. Both returned the same 20 rows.
   - Asking for *another* team's rows returned **0**. The function runs as the caller, so RLS still applies. **A cursor is a position, never a permission.**
   - Make both columns `not null`. Empty values break the comparison.
3. **Beware the hand-written version.** These two mean the same thing, but not to the planner (LAB, 5 million deep):

   | Form | Time |
   |---|---|
   | `created_at < T or (created_at = T and id < I)` | **562 ms** |
   | Same, plus `created_at <= T and (...)` | **1.3 ms** |

   Without the function, supabase-js needs the second form: `.lte('created_at', t)` together with an `.or(...)`. I tested the SQL, not the client call. Anything you paste into `.or()` is filter text, so check that `t` and `id` are a real time and a real id first. The function avoids that risk.
4. **Keep `created_at` as the string Supabase gave you.** Postgres writes all six digits into its JSON (LAB). One `new Date()` loses three of them.
5. **Drop the total.** Fetch 21 and show 20. If you want a number, show "1000+".
6. **Cache the public gallery by cursor.** With page numbers, one new scene changes *every* page, so every cached copy is stale. With cursors, one new scene changes only the first page. Edits and deletions still need a short expiry (INFERENCE).
7. **Exports become a job:** write one file to R2, and send a link.

**What not to do yet:** add a search engine, or encrypt your cursors. Simple encoding and a validity check are enough.

---

## 7. Check yourself

<details><summary>1. You switch to a cursor on `created_at`. It is fast, but a customer says their sync is missing rows from a big import. Why?</summary>

The imported rows share one time. The next page asks for "older than that", and skips the rest of the group. Sort by `(created_at, id)` and put both in the cursor. If that is already done, look for a `Date` that is rounding the time.
</details>

<details><summary>2. You have a correct cursor, and page 2 still takes 400 ms. What do you check?</summary>

Run `explain (analyze, buffers)`. Either the index does not start with your filters, or the condition is written with a bare `or`. A large "Rows Removed by Filter" confirms it.
</details>

<details><summary>3. A designer insists on page numbers. What do you offer?</summary>

Ask what people use them for. It is usually "go back to where I was" or "find something from March". Cursor links solve the first, and jump to date solves the second. If they still want numbers, allow the first 50 pages or so with offset, and refuse deeper ones.
</details>

---

## 8. References, explained in plain language

### Opened and read

**GitLab, "Pagination guidelines".** The best single page on this subject. It starts with a simple list, shows real query plans, and ends with the 5.5 second example. It is honest about costs: no page numbers, more complex queries, and an awkward move for an existing API. *If you read one thing, read this.*

**GitLab, "Keyset pagination" and "Pagination performance guidelines".** How they built a shared library for it. It warns you to test the *second* page as well as the first, because only the second uses the cursor. *Read after the first page.*

**PostgREST docs, "Pagination and Count".** This is what sits behind Supabase's API. It explains three ways to count: exact, planned (a guess from statistics) and estimated (exact when small, a guess when large). In current versions only exact is switched on by default.

**Elasticsearch docs, "Paginate search results".** Explains the 10,000 limit, `search_after` (their cursor) and point in time (their frozen list). *Read it to see the same ideas in a search engine.*

**GraphQL Cursor Connections specification (Relay).** Where `first`, `after` and `endCursor` come from. Its key rule is that a cursor is **opaque**: clients must not look inside. That leaves you free to change it later.

**Sentry's `paginator.py`.** Real production code, and not a tidy textbook version. They keep both styles and choose per list. Times in cursors are kept to a thousandth of a second, then rounded in the *safe* direction. The cursor also carries a small offset for rows that share a value. *A good lesson in compromise.*

**Vitess, `limit.go`.** About 250 lines. Comments explain how an offset is handled across shards.

**Shopify `job-iteration` README.** The same bookmark idea, used for long background jobs.

**Cloudflare R2 Workers docs, Postgres manual (LIMIT and OFFSET), and Supabase timeouts page.** Short reference pages behind the facts in section 6.

### Seen only as search excerpts

**Shopify Engineering, "Pagination with Relative Cursors".** The source of the 400 times figure and the connection pool story. My own gap at 100,000 rows was about 8 times, because my rows were small and already in memory.

**Slack Engineering, "Evolving API Pagination at Slack" (2017).** They went from no pages, to offsets, to cursors, as their data grew. *Read it for the order in which real teams learn this.*

**Markus Winand, "Pagination Done the PostgreSQL Way" (slides, 2013) and his "no offset" page.** The classic argument. He popularised the seek method.

**jOOQ blog, "Why Most Programmers Get Pagination Wrong".** Argues that few people ever jump to page 317, so the page numbers are not worth their price.

**CedarDB blog on pagination (2024).** A database company's view of why offsets give duplicates and slow pages.

**Research paper: Fagin, Lotem and Naor, "Optimal Aggregation Algorithms for Middleware".** The theory of finding the best *k* items from several sorted lists without reading them all. Its rule: stop as soon as nothing unseen could beat what you hold. That is mechanism 5, made general. *Read the introduction only.*

**Two developers who measured it.** Vadym Shpak (LinkedIn) found 23 rows missing and 23 repeated with offset, with *no* writes happening. Each import shared one time, and there was no tie-breaker. Sumago (DEV Community) lost 86 of 1,000 rows with a cursor on time only, the same trap as my lab. I looked for Reddit, Hacker News and video sources too. None turned up that I could check, so I list none.

### Your pasted video: the LeetCode mock interview

Full summary in [Day 74](074-leetcode-online-judge-end-to-end.md). Around minute 13 it reaches today's subject:
- The guest proposes `page=1&limit=100`. The interviewer asks: "We already only have 4,000 problems, right? Do we really need pagination here?"
- The guest answers that thousands of items should not go on one page. Correct, and at 4,000 rows an offset is fine.
- **The stronger answer:** "For 4,000 problems, page numbers are fine, and I would cache the list. For *submissions*, which grow forever, I would use a cursor on time and id."
- For the live leaderboard they suggest the same page and limit. Ranks move every second, so this is mechanism 6. Page through a frozen copy, refreshed every few seconds.

That one distinction, **small and stable against large and growing**, is what an interviewer wants to hear.

---

## 9. One-line takeaway

Bookmark the last row by its exact sort value plus its id, back it with an index that matches the whole question, and page 50,000 costs the same as page 1.

---

## Sources

Opened:
- GitLab pagination guidelines: https://github.com/gitlabhq/gitlabhq/blob/master/doc/development/database/pagination_guidelines.md
- GitLab keyset pagination: https://github.com/gitlabhq/gitlabhq/blob/master/doc/development/database/keyset_pagination.md
- GitLab pagination performance: https://github.com/gitlabhq/gitlabhq/blob/master/doc/development/database/pagination_performance_guidelines.md
- PostgREST pagination and count: https://github.com/PostgREST/postgrest/blob/main/docs/references/api/pagination_count.rst
- Elasticsearch: https://github.com/elastic/elasticsearch/blob/main/docs/reference/elasticsearch/rest-apis/paginate-search-results.md
- Relay connections spec: https://github.com/facebook/relay/blob/main/website/spec/Connections.md
- Sentry paginator: https://github.com/getsentry/sentry/blob/master/src/sentry/api/paginator.py
- Vitess limit: https://github.com/vitessio/vitess/blob/main/go/vt/vtgate/engine/limit.go
- Shopify job-iteration: https://github.com/Shopify/job-iteration
- Cloudflare R2 Workers API: https://github.com/cloudflare/cloudflare-docs/blob/production/src/content/docs/r2/api/workers/workers-api-reference.mdx
- Postgres 16 manual source: https://github.com/postgres/postgres/blob/REL_16_STABLE/doc/src/sgml/queries.sgml
- supabase-js `range()`: https://github.com/supabase/supabase-js/blob/master/packages/core/postgrest-js/src/PostgrestTransformBuilder.ts
- Supabase timeouts: https://supabase.com/docs/guides/database/postgres/timeouts (read from its GitHub source)
- Supabase self-hosting defaults: https://github.com/supabase/supabase/blob/master/docker/docker-compose.yml

Search excerpts only:
- Shopify: https://shopify.engineering/pagination-relative-cursors
- Slack: https://slack.engineering/evolving-api-pagination-at-slack/
- Winand slides: https://wiki.postgresql.org/images/3/35/Pagination_Done_the_PostgreSQL_Way.pdf
- Winand, no offset: https://use-the-index-luke.com/no-offset
- jOOQ: https://blog.jooq.org/why-most-programmers-get-pagination-wrong/
- CedarDB: https://cedardb.com/blog/pagination/
- Fagin, Lotem, Naor: https://arxiv.org/pdf/cs/0204046.pdf
- Vadym Shpak: https://pl.linkedin.com/in/vadym-shpak
- Sumago: https://dev.to/sumago/cursor-pagination-in-postgres-and-nodejs-lost-86-of-my-1000-rows-2b69
