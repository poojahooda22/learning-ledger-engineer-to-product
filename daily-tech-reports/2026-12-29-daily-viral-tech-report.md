# Daily Viral Tech Report | 2026-12-29

Three stories were merged today. The fourth is a security advisory that entered GitHub's database yesterday, a week after its fix shipped. I read the pull requests, issues, code changes and advisory on GitHub. I did not run any of the code. My own explanations are marked as inference.

---

## 1. vLLM: Its "Smart" Cache Policy Often Lost to Plain LRU, Because It Forgot That a Returning Item Is a Second Visit

**Category:** AI Infrastructure / Caching (merged Dec 29)

**The Technical Why**

vLLM can move the saved attention state of old prompts (the KV cache) from GPU memory to CPU memory. When that fills up, something must be evicted. LRU drops whatever was used longest ago. ARC keeps two lists: T1 for items seen once, and T2 for items seen again. It also keeps **ghost lists**, which remember the names of recently evicted items without their data. A miss that hits a ghost list means "I threw this out too early", so ARC resizes T1 and T2.

vLLM did the resize but then put the returning item in T1, as if it were new. The ARC paper puts it in T2, because this is its second access. The author estimates that in four of six traces, 52% to 72% of the accesses that belonged in T2 were these ghost hits. The timing is the tricky part. The fix moves an item to T2 only when its request **finishes**, so a running request's chunks can still be evicted from the tail first. A cached prompt is only useful from its start, so losing the head would waste the rest.

**Why It Matters**

A higher hit rate means less prompt recomputation. Before the fix, ARC had a lower hit rate than LRU in 12 of 18 runs. After it, ARC improved in all 18, by up to 3.7 points (18.7% to 22.4% on a conversation trace), but it **still trails LRU in 4**, by at most 1.1 points. These are replayed traces without a GPU, so they show hit rates, not latency. LRU is the default, so this affects you only if you set `eviction_policy` to `arc`. The lesson: a wrong cache policy never throws an error. Benchmark it against plain LRU on your own traffic.

**Go Deeper**

- [vLLM PR #78393, with the full results table (primary source)](https://github.com/vllm-project/vllm/pull/78393)
- [The policy code: `arc.py`](https://github.com/vllm-project/vllm/blob/main/vllm/v1/kv_offload/cpu/policies/arc.py)
- [The original ARC paper, USENIX FAST 2003](https://www.usenix.org/conference/fast-03/arc-self-tuning-low-overhead-replacement-cache)

---

## 2. DuckDB: The Optimizer Proved a Division Was Safe, Then the Same Query Inserted a Zero

**Category:** Databases / Query Optimization (merged Dec 29)

**The Technical Why**

To compute `sum(1 // den)` over a join, it can be faster to sum part of the data **before** the join, so fewer rows reach it. The risk is that the sum now also runs on rows the join would have removed. If one of those has `den = 0`, the query fails on a row that should not count. So DuckDB does this only if it can prove the division is safe, for example because the table's statistics say the smallest `den` is 1.

Statistics are read at **planning** time. The query in the bug report starts with `WITH ins AS (INSERT INTO fact VALUES (50, 0) ...)`, so the zero arrives after the proof was made. The fix collects every table that the statement's own `WITH` clauses write to, including writes made through triggers. It ignores statistics from those tables. If it cannot tell what is being written, it trusts no statistics at all.

**Why It Matters**

The issue reports the bug on v2.0.1 and main. A valid query failed with "Division by zero", while PostgreSQL 17 returned the right rows. It hits pipelines that write and aggregate in one statement. The fix is labelled for backport to v2.0. Until you have it, the issue's workaround is `SET disabled_optimizers='partial_aggregate_pushdown';`. The lesson: statistics can be used in two ways. As a **cost guess**, a stale value makes a query slow. As a **correctness proof**, a stale value makes it wrong. Anything used as a proof must stay true until the code runs.

**Go Deeper**

- [DuckDB issue #30646, with SQL you can paste and run (primary source)](https://github.com/duckdb/duckdb/issues/30646)
- [DuckDB PR #30776: the fix and its tests](https://github.com/duckdb/duckdb/pull/30776)

---

## 3. Nu Html Checker: A Schema URL in the Request Could Run Commands on the Server (CVE-2026-161211)

**Category:** Backend Security (fixed Dec 22, added to GitHub's advisory database Dec 28)

**The Technical Why**

The Nu Html Checker (`vnu`) validates HTML and can run as a web service. Its `schema` and `preset` parameters accepted any URL, including `data:` URLs that carry the whole schema inside the request. One supported format, Schematron, is not passive data. It is **compiled into XSLT, a programming language**, and then executed.

The bundled XSLT engine, Saxon 9.1, had Java extension functions turned on. An expression inside a schema could therefore call any Java method, including one that starts a process. Swapping the engine does not fully solve it. With Saxon-HE the Java calls are refused, but the built-in `unparsed-text()` function can still read local files. So the fix removes the capability: the service accepts only schemas loaded at startup, and both Schematron support and Saxon are gone from the bundle.

**Why It Matters**

It scores 9.8 out of 10 and needs no login. You are exposed if you host the checker as a service that untrusted clients can reach. Running the command-line tool on schemas you chose yourself is not affected. Upgrade to 26.12.22 (npm package `vnu-jar`). The advisory listed no fixed Maven package, and suggests using `vnu.jar` from the GitHub release instead. Treat any instance that was publicly reachable as possibly compromised, and rotate its credentials. The lesson: before accepting a "config", "template" or "schema" from a user, ask **whether something downstream executes it**. If so, accept a name from a fixed list and not a URL.

**Go Deeper**

- [Advisory GHSA-h42g-x9f9-rgvr, with workarounds (primary source)](https://github.com/advisories/GHSA-h42g-x9f9-rgvr)
- [The main fix commit: 46 lines added, 80 removed](https://github.com/validator/validator/commit/cf8fa88594)

---

## 4. three.js: Ten Clones of One Texture Used 185 MB on the WebGPU Renderer, Against 17 MB on the Old One

**Category:** Web Graphics / GPU Memory (merged Dec 29, milestone r189)

**The Technical Why**

Cloning a texture in three.js is a cheap way to show the same image with different settings, such as an offset or repeat. The clones share one image in JavaScript. The older WebGL renderer also shared one copy on the GPU, but the newer `WebGPURenderer` uploaded the pixels again for every clone.

The fix stores GPU textures by image plus a **cache key** of the settings that affect the GPU copy. It counts the users of each copy and frees it when the last one is gone. The two backends need different keys. In WebGPU, wrapping and filtering live in a separate sampler object, so clones that differ only there can share. In WebGL those settings are part of the texture, so they must be in the key. Sharing also exposed a shortcut in the batching and morph code, which copied a version number by hand without marking the image as changed. Once uploads are decided by the image's version, that would skip a needed upload (inference from the diff), so both places now set `needsUpdate`.

**Why It Matters**

The issue measured one 2048 x 2048 texture plus 10 clones on r188. Product configurators and tiled materials that clone textures are the likely winners, above all on phones, where GPU memory is tight. The PR gives no "after" memory figure. It adds about 335 bytes to the gzipped WebGPU build. Until r189 ships, compare `renderer.info.memory` in both renderers. For Rare.lab: key GPU resources by **content plus only the settings that change the bytes**, keep sampler settings outside that key on WebGPU, and count references so one deleted node never frees a texture another node still uses.

**Go Deeper**

- [three.js issue #36127, with the memory comparison (primary source)](https://github.com/mrdoob/three.js/issues/36127)
- [three.js PR #36168: the fix](https://github.com/mrdoob/three.js/pull/36168)
- [The code change: compare the two `getTextureCacheKey()` versions](https://github.com/mrdoob/three.js/pull/36168/files)

---

## Thread to Watch

PaperCut NG and MF, print management servers used by many offices and schools. Its Dec 29 bulletin covers a critical flaw that can let an attacker run code without logging in (CVE-2026-160619), fixed in 26.0.8 and 25.0.15. Search excerpts mention attacks on internet-facing servers, but no one has publicly tied them to this specific flaw. I could not open the bulletin from this session, so tomorrow look for that link and for technical details in the [vendor bulletin](https://www.papercut.com/kb/Main/papercut-ng-mf-security-bulletin-29-dec-2026/).
