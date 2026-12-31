# Daily Viral Tech Report | 2026-12-31

All four stories landed today. I read the llama.cpp, DuckDB and three.js pull requests on GitHub. River AI's site and Hugging Face are blocked from this session, so story 1 rests on search excerpts of River's page and on press coverage. I did not run any of the code. My own explanations are marked as inference.

---

## 1. River-1-Base: A 2.66T Open-Weight Model That Uses 52.8B Parameters per Token

**Category:** AI Models / Training (released Dec 31)

**The Technical Why**

River-1-Base is a mixture of experts (MoE): a router picks a few small sub-networks for each token. Each of its 62 layers has 1,536 routed experts and uses 16, plus 2 shared ones. The hard part at this scale is **uneven load**. If many tokens pick the same expert, the GPU holding it becomes the bottleneck and the others wait. The usual cure is an extra training loss that pushes the router to spread tokens evenly. River says that loss hurts language quality once there are more than a thousand experts. Its page instead describes copying busy experts to more GPUs during training, and one long-running GPU program that overlaps the math with the network transfers.

Another 235B parameters sit in **Engram** lookup tables, which are read by key instead of multiplied through. Coverage of the model card puts them in host RAM: 437 GiB, beside about 1.71 TiB of GPU memory for the rest.

**Why It Matters**

River reports 2,304 GB300 GPUs, 15.42T training tokens and about 1.38M GPU-hours, which it prices at roughly $7.5M. That works out to about 25 days on the full cluster (my arithmetic). Teams that want to train their own model on top of a large base gain most. Three cautions:

- **The 57.3% utilization figure** is measured against the chip's 16-bit peak, while much of the math runs in 4-bit, which has a higher peak. It is not the share of the chip's true limit (inference).
- **The headline benchmark** is River's own private test set. No independent results existed at release.
- **The license** is custom. Derivatives must carry the River name, and one reading says this also covers models trained on its outputs. Read the text before using it.

**Go Deeper**

- [River's announcement (primary source, not opened directly)](https://river.ai/river-1-base)
- [Model card and weights (not opened directly)](https://huggingface.co/riverai-org/River-1-Base)
- [CASRAI on the license's naming and output rules](https://casrai.org/news/river-1-base-open-model-licence-name-rule-outputs-2026)

---

## 2. llama.cpp: Moving a Cache Lookup Onto the GPU Cut Vulkan MoE Decode Time by About a Third

**Category:** GPU Compute / Inference (merged Dec 31)

**The Technical Why**

If an MoE model does not fit in GPU memory, llama.cpp can keep the experts in host RAM and cache the popular ones on the GPU. On Vulkan, the lookup ran on the CPU. So at **every MoE layer** the GPU stopped, sent over the list of chosen experts, and waited for the CPU to find their slots and upload the missing ones.

The new code does this in three compute shaders. `assign` gives each chosen expert a slot and picks what to evict, `fill` copies missing experts from host memory, and `book` updates the scores used for eviction. The CPU no longer has to step in at each layer. The hard part is that thousands of shader threads run at once. Review caught one such bug: if two tokens chose the same expert, both wrote its slot in no defined order. The fix lets only the first occurrence of each expert do the assignment.

**Why It Matters**

On an RTX PRO 6000 with a 35B model, decode fell from 32.10 to 21.82 ms per token with a 3.3 GB cache, and from 17.23 to 11.06 ms with 12 GB. A tester with an AMD RX 7800 XT saw 21.86 fall to 12.88 ms. People running large models on AMD and other non-CUDA cards gain most. It needs a driver with 64-bit shader integers and buffer addresses, and it does not yet work with the option that shares expert work with the CPU. The lesson: count **round trips** before optimizing the work inside them. A small CPU step is expensive if the GPU must stop for it dozens of times per token.

**Go Deeper**

- [llama.cpp PR #34984, with benchmarks and review (primary source)](https://github.com/ggml-org/llama.cpp/pull/34984)
- [The earlier CUDA version, which explains the design](https://github.com/ggml-org/llama.cpp/pull/33963)

---

## 3. DuckDB: Every Commit Took Global Locks That Often Protected Nothing

**Category:** Databases / Concurrency (merged Dec 31 to `main`)

**The Technical Why**

A global lock is cheap when one thread uses it and costly when 16 do, because each must wait its turn. DuckDB's commit path took up to three that were often unnecessary. Every commit locked a cleanup queue just to learn it was empty. Every write commit locked a list of dropped tables even when none were dropped. It also took the main transaction lock, touched nothing it protects, released it, and took it again.

The fix checks an **atomic flag** before locking the cleanup queue, skips the dropped-table lock when there is nothing to drop, and takes the transaction lock once. The flag is safe because an item is queued before the flag is set. A commit that just misses it leaves the item for a later drain (inference).

**Why It Matters**

With 16 threads, short inserts got about 10% faster and updates about 6%. When data was also written to the on-disk log, the gain was under 1%, so this helps small in-memory transactions, not bulk analytics. The bigger find came in review. A commit that also ran a checkpoint could execute **another connection's** cleanup while holding its own locks, and that cleanup could wait on those same locks. The test hung in 5 of 6 runs before the change and 0 of 6 after. The lesson: never run someone else's callback while holding a lock.

**Go Deeper**

- [DuckDB PR #30792, with benchmarks and the hang analysis (primary source)](https://github.com/duckdb/duckdb/pull/30792)
- [The code changes](https://github.com/duckdb/duckdb/pull/30792/files)

---

## 4. three.js: Smarter Dead-Code Removal Shrinks One Scene's Generated Shaders by 35%

**Category:** Web Graphics / Shader Compilers (merged Dec 31, milestone r189)

**The Technical Why**

TSL is the three.js system that builds shader code from a graph of JavaScript nodes. Some passes need only part of a material. A pre-pass that outputs surface normals has no use for color. Yet if the color code called a function that assigned a variable or used `If()` or `Loop()`, TSL assumed the function had **side effects** and kept it all.

The new rule asks whether anyone can **see** the effect. A call is removed if its return value is unused and nothing it assigns is read outside it. The check follows calls inside calls. Some things must always stay, such as `Discard()`, which drops the pixel, and writes to storage buffers. The work also fixed two cases where the old code removed too much: a lost assignment and a lost `Discard()`.

**Why It Matters**

In a scene with many procedural materials, pre-pass fragment shaders shrank from 1,304 to 847 KB, counting a related change merged on Dec 29. Compile time improved only about 6% (8.9 to 8.4 s, on a software adapter), so **less code did not mean equally less compile time**. No frame-rate gain was reported. For Rare.lab: give each node in your graph a precise effect list (writes a variable, writes storage, discards) instead of one "has side effects" flag. Then remove whatever each pass cannot observe, and test that `discard` always survives.

**Go Deeper**

- [three.js PR #36164, with the rules and measurements (primary source)](https://github.com/mrdoob/three.js/pull/36164)
- [The code changes and tests](https://github.com/mrdoob/three.js/pull/36164/files)

---

## Thread to Watch

VMware vCenter. CISA added CVE-2026-149566 to its list of exploited flaws on Dec 30 and gave US federal agencies until January 2 to patch, according to [SecurityWeek](https://www.securityweek.com/third-vmware-vcenter-flaw-flagged-as-exploited-in-two-months/) and other coverage (read through search excerpts). It is a command injection that needs administrator access, so it matters most after an attacker already has a login. Tomorrow, watch for details of the attacks; CISA has published none.
