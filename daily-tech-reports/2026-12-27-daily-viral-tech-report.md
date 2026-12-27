# Daily Viral Tech Report | 2026-12-27

Three stories were merged on Dec 26 or 27, and one was a top Hacker News post today. I read the code, commits and pull requests on GitHub. Some sites were blocked from this session, so where I relied on search excerpts I say so. My own explanations are marked as inference.

---

## 1. A JSON Parser That Runs on the GPU Shows How to Parallelize a State Machine, and Still Loses to simdjson

**Category:** Web Graphics / GPU Compute (code written Dec 26, on Hacker News Dec 27)

**The Technical Why**

To know whether a `{` is real JSON or text inside a string, you must know every quote before it. That looks impossible to split across threads. The trick in `pleasant`, a Rust library on `wgpu`, is to **stop asking what state each byte is in, and ask what each byte does to every possible state**. There are three states: outside a string, inside, and just after a backslash. Each byte becomes a tiny table with three answers.

Joining two tables gives another table of the same size, and the grouping does not matter. So threads can join chunks in any grouping, as long as order is kept. This is a prefix scan, the same tool used for running sums. A second scan over brackets gives nesting depth. The hard part is finding each token's parent, which is a backward search. Skipping that search for tokens at depth zero and one cut one test from 4.29 ms to 1.57 ms.

**Why It Matters**

The technique is worth more than the speed. On an Apple M5 Pro with a 4.9 MB file, the author measured 6.9 ms with upload and validation, against **1.8 ms for simdjson on the CPU** and 14.3 ms for serde_json. The comparison is not exact, because the CPU parsers also decode the values. Copying the result back raised the GPU time to 11.2 ms. Inference: GPU parsing pays off when the data is already on the GPU and stays there, as in a GPU database. The same scan idea fits any shader that needs "what happened before me", such as text layout or path rendering.

**Go Deeper**

- [The JSON example source, start with `strings.rs` (primary source)](https://github.com/friendlymatthew/pleasant/tree/main/examples/json)
- [The author's benchmark notes, including where it loses](https://github.com/friendlymatthew/pleasant/blob/main/examples/json/benchmark.md)
- [simdjson paper: the CPU approach it is measured against](https://arxiv.org/abs/1902.08318)

---

## 2. PostgreSQL: One Stale Row Estimate Could Make pg_upgrade Rescan the Whole Table Catalog Once per Schema

**Category:** Databases / Query Planning (committed Dec 26)

**The Technical Why**

`pg_upgrade` asks the old cluster for a list of every table. That query joined `pg_class` (all tables) to `pg_namespace` (all schemas). Statistics on the schema catalog are often still the ones from the day the cluster was created. The query also excludes the built-in schemas, so the planner concluded that **one** schema would remain. For one row, a nested loop is a fine plan. With 5,000 schemas, it means reading `pg_class` 5,000 times (my example number).

The fix does not repair the estimate. **It removes the join, so there is no estimate to get wrong.** The schema name now comes from casting the schema ID to `regnamespace`, which is a lookup per row. An `OR` that blocked index use became a `UNION ALL`. The old cluster runs this query too, so better statistics in a new version could not have helped.

**Why It Matters**

This helps teams with one schema per customer, because the time is spent while the database is offline for the upgrade. The mailing list thread cites a report of 64 seconds for 100,000 tables. I saw that only in a search excerpt, and I found no before and after timing for the final patch. I did not find the commit on the version 18 branch, so do not assume your next upgrade has it. The wider lesson: if a query must run on databases you do not control, **prefer a shape that has only one sensible plan**.

**Go Deeper**

- [Commit 2ea5a7a (primary source)](https://github.com/postgres/postgres/commit/2ea5a7a)
- [The mailing list discussion linked from the commit (blocked here, read only as excerpts)](https://postgr.es/m/CAApHDvoxFXxZC7L3J8y5k2FNrXP4sBYo7pE-q-5JnEOEu9-BEg@mail.gmail.com)

---

## 3. llama.cpp Picks the Top 40 Tokens Without Copying the Other 262,000, for Up to 52% More Throughput

**Category:** AI Infrastructure / Inference (merged Dec 27)

**The Technical Why**

After each step, a model gives one score per word in its vocabulary. Top-k sampling keeps the best 40 or so. llama.cpp used to turn every score into a 12-byte record first, then sort out the top ones. For a 262,000-token vocabulary, that writes about 3 MB per token, per user, mostly to throw it away.

The new path scans the raw scores and keeps a small sorted list of the best k. The lowest entry is the bar to beat. **It checks 64 scores at a time and skips the whole block if none beats the bar.** The bar rises quickly, so most blocks are skipped. The hard part is matching the old output exactly. Equal scores must resolve the same way, and the check is written `!(score <= bar)` so that an invalid score (NaN) also stops the skip and triggers the old path. An early version gave up on ties. A reviewer found that this made it slower than before with 16-bit output layers, where rounding creates many ties.

**Why It Matters**

It helps anyone serving many users from one GPU, because the GPU waits while the CPU picks tokens. With 48 parallel requests on a 27B model, a reviewer measured sampling falling from 9.3 ms to 1.9 ms per step, and throughput rising from 512 to 558 tokens per second. A small model with a 262k vocabulary went from **2,046 to 3,113**. The gain shrinks as the model gets bigger. It applies only when top-k runs first, k is at most 128, and no repetition penalty or token bias is active, so check your sampler settings.

**Go Deeper**

- [llama.cpp PR #32458, with the tie regression found in review (primary source)](https://github.com/ggml-org/llama.cpp/pull/32458)
- [The merged commit: read `common_sampler_top_k_logits`, about 60 lines](https://github.com/ggml-org/llama.cpp/commit/fd36a77)

---

## 4. three.js Can Now Load Materials That Bounce Light Back at the Viewer, Like Road Signs and Safety Vests

**Category:** Web Graphics / Rendering (merged Dec 27, milestone r189)

**The Technical Why**

A mirror sends light away at the opposite angle. A road sign sends it back where it came from, so it glows for the driver whose headlights hit it. Simulating the glass beads would be far too slow. The model in the glTF standard uses a neat shortcut: **keep the normal reflection math, but flip the view direction around the surface normal first**. In shader terms, `V` becomes `reflect(-V, N)`. The highlight moves to face the light source, and the model still conserves energy.

A strength from 0 to 1 blends the normal and flipped results. Today's change adds a texture for that strength, read from its red channel, so one material can have reflective tape on plain fabric. It works in both the WebGL and WebGPU renderers. `GLTFLoader` now reads the `KHR_materials_retroreflection` extension, and a second pull request adds export.

**Why It Matters**

It helps product viewers for shoes, workwear and bikes, and driving scenes, because the look now travels inside a standard file and needs no custom shader. The cost for everyone else is about 220 bytes of compressed WebGL code. Inference: materials that use it pay for a second highlight calculation, so test on phones. For Rare.lab, this is a cheap node to offer: **one flipped vector feeding the existing lighting node**, with a mask input. Pack the mask into the red channel so exported files match the standard.

**Go Deeper**

- [three.js PR #36145 (primary source)](https://github.com/mrdoob/three.js/pull/36145)
- [The Khronos extension spec, with the math](https://github.com/KhronosGroup/glTF/blob/main/extensions/2.0/Khronos/KHR_materials_retroreflection/README.md)
- [PR #36148: the matching exporter support](https://github.com/mrdoob/three.js/pull/36148)

---

## Thread to Watch

16-bit activations in llama.cpp: [PR #33975](https://github.com/ggml-org/llama.cpp/pull/33975), merged today, adds an opt-in `--act-type bf16` flag. The author reports up to 53.5% faster prompt processing on a DGX Spark, but only 2% to 8% on an RTX 5090. A reviewer wants it on by default, so watch whether that happens and what it does to output quality.
