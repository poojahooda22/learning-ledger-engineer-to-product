# Daily Viral Tech Report | 2026-12-24

All four stories were published, merged or disclosed on Dec 22 to 24, and each was read on a primary page (PR, commit or project blog source). My own explanations are marked as inference.

---

## 1. GLM-5.4 Weights Are Out: A 78-Layer Model That Runs 106 Layers Deep by Looping Its Middle

**Category:** AI Models / Architecture (Dec 23)

**The Technical Why**

Layers 0 to 25 run once, layers 26 to 53 run **twice with the same weights**, and layers 54 to 77 run once: 26 + 2×28 + 24 = 106 passes. That is about 36% more layer passes with no copied weights. A learned gate controls how much each pass changes the state: `x_next = x + β(z - x)`, where `z` is the pass's output and `β` is a sigmoid of the input. Inference: the gate damps the update, so repeating a block does not push the state too far.

The hard part is the KV cache (saved attention state). Weights can be shared between passes, but attention state cannot, because each pass sees different inputs. A full second cache would be costly at a 1M-token context. Instead, a second-pass layer attends over two banks in one softmax: the first pass's entries at the up to 2,048 positions already selected, plus its own last 128 tokens. So the extra cache is a fixed-size window, not one that grows with the prompt.

**Why It Matters**

Serving code assumes that layers with weights and layers with cache are the same number. Here they are 78 and 106. llama.cpp had to add a separate count for memory fitting, and the maintainer who merged it called the layer handling "error-prone". This is not a small model: the FP8 load is 757 GB, tested on 8 H200s. Z.ai's claim that it matches 2T to 3T parameter models is a vendor claim. vLLM's main model PR was still open when I checked, while llama.cpp text support merged today.

**Go Deeper**

- [vLLM team's GLM-5.4 post, full source in the PR (best technical explainer)](https://github.com/vllm-project/vllm-project.github.io/pull/486/files)
- [Z.ai's GLM-5 repository, weights and deployment guides (primary source)](https://github.com/zai-org/GLM-5)
- [llama.cpp PR #35707, with the 78 versus 106 discussion](https://github.com/ggml-org/llama.cpp/pull/35707)

---

## 2. Linux iSCSI Target: Two Lines in the Wrong Order Let a Client Crash a Storage Server Before Logging In (CVE-2026-157425)

**Category:** Kernel / Concurrency (CVE published Dec 22, fix committed Dec 1)

**The Technical Why**

iSCSI serves disks over the network, and the "target" is the server side. When a socket changed state, the callback took a lock, read the connection, **released the lock, then queued login work** on that connection. In the gap, the login error path could remove the callbacks, cancel pending work and free the connection. The callback then queued work on freed memory, leaving a dead object on a kernel worker's list: a use-after-free.

The fix moves the queueing inside the lock, a 2-line change in each direction. Now either the work is queued first and the cancel removes it, or the callbacks are already gone. The general rule: **cancelling work is only safe once nothing can queue it again**. The race is rare but repeatable. The author saw 1 fault in 19,577 loopback login attempts on a stock setup, about 1 in 258 as a local unprivileged user, and none in 11,212 attempts after the patch.

**Why It Matters**

The race sits in login negotiation, so passwords do not protect you: public CVE summaries say any host that can reach the portal can trigger it. The demonstrated result is a crash, not code execution. Only machines that **serve** iSCSI from the Linux kernel target are exposed. Take your distribution's kernel update, and until then allow only known hosts to reach the portal. I could not open the kernel CVE notice, so check your vendor's tracker for the exact fixed version.

**Go Deeper**

- [Linux commit 1b495c4, Queue login_work under sk_callback_lock (primary source)](https://github.com/torvalds/linux/commit/1b495c4bf5e65c1707a1b789b382599e91f3ba33)
- [Kernel CVE announcement (found in search, not opened from this session)](https://lists.openwall.net/linux-cve-announce/2026/12/22/273)

---

## 3. vLLM: A NaN in the Small Draft Model Could Turn a Healthy Model's Output Into Repeated Token 0

**Category:** AI Inference / Numerics (Dec 24)

**The Technical Why**

Speculative decoding lets a small draft model guess several tokens, then the large model accepts or rejects them. The promise is that a bad draft costs speed, never correctness. NaN (the "not a number" float value) broke that promise when sampling with temperature above 0. In the GPU kernel, `minimum(NaN, 0.0)` returns `0.0`. In log space that means an acceptance ratio of 1.0, so an **unscorable token was always accepted**. In the resampling path, NaN pushed the whole vocabulary to minus infinity, and picking the maximum fell to index 0.

PR #74588 makes invalid mean "reject". NaN ratios become minus infinity, the acceptance threshold becomes 0, and the replacement token is drawn from the large model alone. It also detects NaN explicitly in each block of the vocabulary, because the `max` step ignored NaN and hid it.

**Why It Matters**

One user reported a production incident on GB300 where 74% of replayed agent requests degenerated into repeated token 0. A local patch with the same guards took that to 0 of 96. If you run speculative decoding with sampling, look for sudden runs of token 0, and turn the drafter off to isolate it. The fix does not explain why a drafter emits NaN, so track that separately. The wider lesson: in any validator, check what your `min` and `max` do with NaN, and **make the default answer no**.

**Go Deeper**

- [vLLM PR #74588, Reject NaN draft logits (primary source, includes the incident report)](https://github.com/vllm-project/vllm/pull/74588)
- [The diff, with tests for each NaN case](https://github.com/vllm-project/vllm/pull/74588/files)

---

## 4. three.js Adds Parallax Occlusion Mapping: Ray Marching a Height Map Inside the Material

**Category:** Web Graphics / Shaders (Dec 23, milestone r189)

**The Technical Why**

The existing `parallaxUV()` shifts the texture once, so deep bricks look flat at shallow angles and cannot hide each other. The new TSL (three.js shading language) function `parallaxOcclusionMapping()` steps the view ray down through a height map until it goes below the surface, then refines the hit with 5 bisection steps. The step limit adapts: at most 8 layers looking straight down, up to 32 by default at grazing angles, where the ray travels further sideways.

The subtle part is texture detail level. GPUs pick a mip level by comparing UVs between neighboring pixels, but here neighbors can leave the loop at different steps, which makes that comparison unreliable. So the code **computes the mip level once before the loop** and passes it to every sample. The function also returns hit depth, so a material can write corrected depth and let other objects intersect the bricks properly. The silhouette still follows the flat mesh.

**Why It Matters**

On an Apple M3 at 1920×1080, the author measured 1.04 ms per frame for `parallaxUV()`, 1.48 for the new default, 1.65 with depth correction, and 1.92 for real displacement with 524K triangles. So depth without the geometry costs about 0.4 to 0.6 ms in that scene, and more screen coverage should cost more (inference). For Rare.lab, this is a good node to study: expose `layers` as a quality control, and make "sample inside a loop" always require an explicit mip level.

**Go Deeper**

- [three.js PR #36134, Add parallax occlusion mapping (primary source, with timings)](https://github.com/mrdoob/three.js/pull/36134)
- [The implementation and example code](https://github.com/mrdoob/three.js/pull/36134/files)

---

## Thread to Watch

Looped models in mainstream serving: [vLLM PR #77220](https://github.com/vllm-project/vllm/pull/77220) (GLM-5.4) is approved but not merged, and reviewers have already found quantization settings lost because stored layer numbers and execution slot numbers differ. Watch whether "one layer, one cache" gets redesigned or patched case by case.
