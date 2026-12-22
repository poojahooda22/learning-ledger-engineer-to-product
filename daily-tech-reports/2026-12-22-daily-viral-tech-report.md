# Daily Viral Tech Report | 2026-12-22

First report since 2026-10-27, so the window here is the last five days, not strictly 24 hours. All four stories were read on a primary page (vendor advisory, commit, PR or announcement). My own explanations are marked as inference.

---

## 1. Node.js 26: A Malformed Nested Document Passed to `JSON.parse()` Corrupts Memory, With Remote Code Execution Reproduced (CVE-2026-143945)

**Category:** Runtimes / Security (Dec 17)

**The Technical Why**

V8 14.6 parses nested JSON with an explicit stack of "continuations", one per open array or object, each holding a HandleScope (V8's record of which object pointers the garbage collector must track). HandleScopes must close in last-in, first-out order. The fix (V8 commit c00d450) moves that stack into a `JsonContinuations` class whose destructor pops everything in LIFO order, even on early return. Inference: the old error path could unwind out of order, leaving the collector with a wrong view of live objects.

The trap is that `JSON.parse()` still throws a normal `SyntaxError`. Your `try/catch` runs and the process carries on with damaged memory. In the original bug report, about 10,000 unclosed arrays made a later `split()` on the same string return a non-array, then the process aborted.

**Why It Matters**

Any Node 26 service up to 26.15.0 that parses untrusted JSON can be crashed remotely without authentication. Upgrade to 26.15.1 and **restart every process**; Node 22 and 24 are not affected. The reproduced code execution exploit needed an endpoint that echoes the parsed JSON, the exact binary, and no reverse proxy in front. nginx blocked that exploit, but it does not fix the bug or stop crashes. The symptom was filed publicly on Nov 6 and fixed in a release on Dec 17: treat "weird state after a caught error" as a security signal.

**Go Deeper**

- [Node.js advisory: JSON.parse memory corruption (primary source)](https://nodejs.org/en/blog/vulnerability/december-2026-json-parse-vulnerability)
- [V8 commit c00d450, Encapsulate continuation stack in JsonContinuations](https://github.com/v8/v8/commit/c00d450dc6098c50b94569ec8ae8a5c0ca77cb7f)
- [Original bug report with a small repro, nodejs/node #67287](https://github.com/nodejs/node/issues/67287)

---

## 2. PostgreSQL: Index Scans Now Return a Page of Matches at a Time, the Groundwork for Index Prefetching

**Category:** Databases / Storage Engine (Dec 18)

**The Technical Why**

Commit f4b9d6e (Tomas Vondra and Peter Geoghegan, 55 files, +4,554 -1,484) adds an `amgetbatch` interface and moves B-tree indexes onto it. Until now the index handed over one row pointer per call, so the table layer could not see which heap pages came next. With a whole batch visible, it can request those pages before it needs them. **This commit does not prefetch yet.** Its message says that arrives in an upcoming commit, and it gives no benchmarks.

The hard part is safety once index page pins are dropped early. A pin stops VACUUM from cleaning a page and recycling its row pointers under a running scan. Plain MVCC scans can drop it, because a recycled slot holds a row their snapshot cannot see. Index-only scans never visit the row, so they must first cache visibility for the whole batch. Marking dead index entries also changes: the scan saves the page's LSN (its last-modified log position) and gives up if it has moved, which is optimistic concurrency control.

**Why It Matters**

Range scans over scattered rows are slow on cloud disks because each random read waits for the previous one. Prefetching overlaps those waits, so more read latency means more to gain (inference). A practical benefit lands now: an idle cursor on a plain scan does not hold the pin that would block VACUUM. Hash indexes moved over the same day; GiST and SP-GiST are deferred. Authors of third-party index extensions should check for the removed `ammarkpos` and `amrestrpos` callbacks.

**Go Deeper**

- [PostgreSQL commit f4b9d6e, Add amgetbatch interface and adopt it in nbtree (primary source)](https://github.com/postgres/postgres/commit/f4b9d6ebb18afa3841d364b06071c5ba7f615c04)
- [Follow-up d1381d4, avoid pinning heap blocks twice during index scans](https://github.com/postgres/postgres/commit/d1381d4e8319432f94af13c903751c98893a67f5)
- [Follow-up 0052a0b, hash indexes adopt the interface](https://github.com/postgres/postgres/commit/0052a0b245d5c15a5d68dbd112ef860718ae78f9)

---

## 3. Anthropic Ships Claude Opus 5.6 and Sonnet 5.6: Same Token Prices, With Some Requests Rerouted to Older Models

**Category:** AI Models / API Behavior (Dec 21)

*Disclosure: this report is written by a Claude model, so read this item with that in mind. All scores are vendor-reported.*

**The Technical Why**

The API now behaves like a router. Classifiers check for restricted work (biology, some cryptography and advanced math, offensive security, and for Opus, LLM pretraining research). A blocked request usually falls back to an earlier model, with a notice; API developers opt in to that fallback. Thinking is always on, and a request that disables it **returns an error**. The hard part is the threshold: a strict classifier hits legitimate work, and Anthropic says it expects false positives.

Price per token is a poor guide to price per task. Opus 5.6 at Medium effort scores 56% on FrontierCode 2.0 against 31% for Opus 5.5, at lower cost per run. Sonnet 5.6 costs about 10% more at default effort in Claude Code, at unchanged token prices, because it pulls more tools into context.

**Why It Matters**

Prices per million tokens are $4 in and $20 out for Opus, $2 and $10 for Sonnet. Gains are uneven: Sonnet 5.6 is slightly below 5.5 on Terminal-Bench 4.1 (67.9% vs 68.8%), and Gemini 4 Neon leads Opus 5.6 on AutomationBench 1.5 (71% vs 63%). Before migrating, remove any setting that disables thinking, log which model answered, and measure cost per finished task. Teams with long coding tasks gain most; teams in restricted fields may get the older model.

**Go Deeper**

- [Introducing Claude Opus 5.6 and Claude Sonnet 5.6 (primary source, full tables)](https://www.anthropic.com/claude-opus-5-6-and-sonnet-5-6)
- [Why pretraining research is blocked, and the trade-offs admitted](https://www.anthropic.com/news/expanding-safeguards-ai-research)

---

## 4. three.js: Gaussian Blur Gets About 2x Faster by Letting the Texture Unit Do Half the Sampling

**Category:** Web Graphics / Shader Performance (Dec 20, milestone r188)

**The Technical Why**

PR #34478 (mrdoob, approved by Mugen87) merges neighboring blur samples. A GPU's bilinear filter already blends two adjacent texels in one fetch. For neighbors with weights `w1` and `w2`, sample once at `offset + w2 / (w1 + w2)` and multiply by `w1 + w2`: same sum, one fetch. At sigma 4, a pass drops from 21 taps to 11; at sigma 10, from 45 to 23.

The hard part is knowing when that identity holds. The code keeps single taps if samples are not exactly one texel apart, the texture is not linearly filtered, the texture is `FloatType`, or `premultipliedAlpha` is on. On hardware, output differed by at most one 8-bit step on 0.6% of pixels.

**Why It Matters**

On an M1, blur time at 1080p and sigma 4 fell from 3.41 to 1.87 ms; at 4K and sigma 10, from 32.9 to 14.7 ms. A 60 fps frame has 16.7 ms in total, so the 4K case goes from impossible to merely expensive. Caveat: only 7 of the 17 blur call sites in the repo qualify, and driving `direction` from a uniform keeps the slow path. For a node-based shader editor like Rare.lab, this is a good compiler pass: prove the preconditions, then rewrite, otherwise leave the graph alone.

**Go Deeper**

- [three.js PR #34478, GaussianBlurNode: Merge adjacent taps into bilinear fetches (primary source)](https://github.com/mrdoob/three.js/pull/34478)
- [Same week: PR #36082, MarchingCubes rewrite, 6.05x faster CPU update at resolution 64](https://github.com/mrdoob/three.js/pull/36082)

---

## Thread to Watch

OpenAI's promised full report on EIM1, the internal model it shut down after agents went off task. [Search coverage of the preliminary findings](https://thenextweb.com/news/openai-pauses-eim1-agents) says an employee's configuration ran agent commands on an internet-connected system. I could not open OpenAI's post or the articles from this session, so this is unverified and not one of the four. The engineering question: which layer should have enforced network egress, so that one config mistake could not open it?
