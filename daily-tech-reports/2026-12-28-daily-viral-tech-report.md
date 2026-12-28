# Daily Viral Tech Report | 2026-12-28

Two stories were merged today, one is a security advisory published yesterday, and one is a paper approved on Dec 25 that was near the top of Hacker News today. I read the pull requests, the advisory and the Cacti source on GitHub. The paper's site was blocked from this session, so story 2 rests on search excerpts. My own explanations are marked as inference.

---

## 1. Cacti: A Stranger Can Create an Admin Account Because the Login Check and PHP Disagree About Which Page Is Running

**Category:** Backend Security (advisory published Dec 27, no fixed release yet)

**The Technical Why**

Cacti is a widely used network monitoring tool. Its logout page must work without a login, so `include/auth.php` skips the check when the current page is `logout.php`. It gets that name from the last part of `SCRIPT_NAME`, **which can contain text from the URL**. Request `user_admin.php/logout.php/`, and two parts of the system read it differently. PHP finds no such file, walks back up the path, and runs `user_admin.php`. Cacti looks at the end of the path and sees `logout.php`. The check is skipped on the user admin page.

This needs nginx to pass the path to PHP without first checking that the file exists. That is hard to spot, because neither side is broken alone. The advisory's proposed fix is to use `SCRIPT_FILENAME`, the file that is really running.

**Why It Matters**

It affects versions 1.2.0 to 1.2.31, scored 9.8 out of 10. The advisory says the default PHP setup on Rocky 9 and nginx's own published PHP example both lack the file check. An attacker becomes a permanent admin and can read the SNMP passwords for your network devices. If you run Cacti on nginx, add `if (!-f $document_root$fastcgi_script_name) { return 404; }` to **every** PHP location that can serve it, including the default site. The wider lesson: **make security decisions on the thing that will actually execute, not on a name the caller can shape**.

**Go Deeper**

- [Advisory GHSA-qpc4-4j9q-wc9g, with safe and unsafe configs (primary source)](https://github.com/Cacti/cacti/security/advisories/GHSA-qpc4-4j9q-wc9g)
- [`include/auth.php` in 1.2.31: the skipped check is at line 58](https://github.com/Cacti/cacti/blob/release/1.2.31/include/auth.php#L58)
- [`get_current_page()` in 1.2.31: where the wrong name comes from](https://github.com/Cacti/cacti/blob/release/1.2.31/lib/functions.php#L4080)

---

## 2. SHA-512: Researchers Produced Real Collisions for 38 of Its 80 Steps, and the Full Hash Still Stands

**Category:** Cryptography (paper approved Dec 25, on Hacker News Dec 28, not yet peer reviewed)

**The Technical Why**

A collision is two different inputs with the same hash. SHA-512 mixes each block of input through 80 steps, and researchers measure progress by attacking versions with fewer steps. Sitong Yuan and Hongbo Yu of Tsinghua University report practical collisions at 37 and 38 steps. The previous practical record was 36. They used the **standard starting value**, which is harder than letting the attacker choose it.

The hard part is that one changed input bit spreads to many later steps. Inference, from how this family of attacks works: the attacker picks small differences that cancel each other out, then searches for messages that follow that exact path. Every extra step adds conditions to satisfy. The best earlier 38-step attack was estimated at 2^99 hash operations, which nobody can run. Secondary write-ups put the new one at about 2^53.6, using 7 GiB of memory and 1,479 GPU hours on NVIDIA V100s.

**Why It Matters**

**You do not need to migrate anything.** No attack on the full 80 steps is reported, and the paper's 39-step result is still only theoretical. What changed is the evidence about the safety margin: attacks on 38 steps moved from paper to hardware. The lesson for your own systems is to store the algorithm name next to every hash or signature. Then a future change is a gradual rollout and not an emergency.

**Go Deeper**

- [IACR ePrint 2026/3595 (primary source, read only as an excerpt of the abstract)](https://eprint.iacr.org/2026/3595)
- [Explainer: what it means for your keys (found in search, not opened)](https://dev.to/alanwest/is-sha-512-broken-38-of-80-steps-now-collide-your-ed25519-keys-are-fine-4j3i)

---

## 3. vLLM: One Early Return in a GPU Kernel Dropped a Model From 77% to 1.5% on a Math Test, With No Error

**Category:** AI Infrastructure / Inference (merged Dec 28)

**The Technical Why**

Models like DeepSeek learn word order by rotating each token's vectors by an angle based on its position. This is called RoPE. vLLM has a fused GPU kernel that does the rotation and the cache write in one pass. If a token's cache slot was `-1`, the kernel returned at once. That was safe when `-1` meant only "padding", because padding output is thrown away.

Then vLLM added a mode that splits the cache of one conversation across GPUs (decode context parallelism, or DCP). There, `-1` also means **"another GPU stores this token"**. This GPU still has to compute attention for it. The early return skipped the rotation too, so real queries reached attention with no position information. The fix rotates every token and skips only the write.

**Why It Matters**

Nothing crashed. The server returned fluent garbage. The author's GSM8K scores with DeepSeek-Coder-V2-Lite on two GPUs were 77.1% with fusion off, **1.5% with it on**, and 78.1% after the fix. You are exposed only if you combine this attention type (MLA), DCP and the fusion, which is off by default. Two lessons. When a special value gains a second meaning, check every place that reads it. And test **combinations** of optimizations against a real accuracy score, because each one can pass alone.

**Go Deeper**

- [vLLM PR #64520, with the scores and kernel test (primary source)](https://github.com/vllm-project/vllm/pull/64520)
- [The diff: a small change in `cache_kernels_fused.cu`](https://github.com/vllm-project/vllm/pull/64520/files)
- [RoFormer: the paper that introduced RoPE](https://arxiv.org/abs/2104.09864)

---

## 4. three.js Stops Rebuilding Identical Shaders When Only Depth, Blend or Stencil Settings Differ

**Category:** Web Graphics / Rendering (merged Dec 28, milestone r189)

**The Technical Why**

The newer three.js renderer generates shader code from a graph of nodes, which is slow work on the CPU. To avoid repeating it, each material gets a cache key built from its properties. The key included settings such as `depthWrite` and `stencilRef`. Those belong to the GPU **pipeline** and never appear in the shader code. So two materials that differed only in `depthWrite` each ran a full build and produced the same text.

The fix excludes about 30 such properties from the key. The hard part is proving that each one is safe to leave out, because **a missing key entry gives you a wrong image, while an extra one only wastes time**. Depth shows the care needed. The shader setup does depend on whether depth is used at all, so the key keeps that one yes or no answer (`depthTest || depthWrite`) and drops the rest.

**Why It Matters**

With 10 physical materials that each had different state, builds fell from 9 to 2, and first render CPU time from **101.6 ms to 54.0 ms**. Changing `depthWrite` on a live material went from 8.5 ms to 0.9 ms, which is the difference between a dropped frame and a smooth one at 120 fps. Most scenes will not notice: of 29 examples that use these properties, only one improved. If your custom shader code reads one of them while building, you now need `customProgramCacheKey()`. For Rare.lab: split your compiler's cache into **one key for shader code and one for pipeline state**, so toggling a blend mode in the editor never recompiles the graph.

**Go Deeper**

- [three.js PR #36154, with timings and the property audit (primary source)](https://github.com/mrdoob/three.js/pull/36154)
- [The merged commit: read the `_excludedProperties` list](https://github.com/mrdoob/three.js/commit/0a65986)

---

## Thread to Watch

The Starlink dish exploit shown at the 40C3 hacker congress on Dec 27. Two TU Wien researchers got root over the local network by chaining a bug in a file-transfer service with a known Linux `io_uring` flaw that the sandbox still allowed. SpaceX has already patched it. I read this only in search excerpts, so tomorrow look for the details in the [talk recording](https://media.ccc.de/v/40c3-3336-a-spacex-odyssey-hacking-the-starlink-user-terminal).
