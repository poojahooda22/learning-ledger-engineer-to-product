# Daily Viral Tech Report | 2026-12-30

Three stories landed today and one landed yesterday. I read the commits, pull requests, issue and engineering write-up on GitHub. I did not run any of the code. My own explanations are marked as inference.

---

## 1. Linux 6.12, 6.6 and 6.1: A Secret Mixed In One Step Too Late Let Remote Attackers Learn Client IP Addresses

**Category:** Systems / Networking (released Dec 30)

**The Technical Why**

Linux remembers facts about past TCP peers, such as round-trip time, in a hash table called `tcp_metrics`. The kernel folded the peer address into a small number, then XORed in a per-namespace secret. That order is the bug. If two addresses fold to the same number, XOR with the same secret leaves them equal. So **collisions are predictable without knowing the secret**. An attacker can fill a bucket and watch entries get evicted. The clue leaks through timing: the first retransmission timeout is seeded from the cached round-trip time. The commit says observations from several hosts can be combined to recover full client addresses, and that it worked between continents. The fix uses **SipHash**, a keyed hash, so the secret affects which addresses collide.

The same releases fix a double free in `macvlan` and `macsec`. A cloned packet kept a pointer to the original's connection-tracking entry, and two CPUs could then free the same memory. The `macvlan` fix is one line: `nf_reset_ct(nskb);`.

**Why It Matters**

The two double frees can be triggered by an unprivileged user inside a user and network namespace, so shared hosts that allow those should patch first. Update to 6.12.124, 6.6.167 or 6.1.197. One gap: a Bluetooth use-after-free fix is in the 6.12 batch, but I did not find it in today's 6.6 or 6.1 commits. The lesson: adding a secret **after** a weak hash hides the bucket number, not the collisions. If outsiders choose your keys, use a keyed hash from the start.

**Go Deeper**

- [The `tcp_metrics` fix, with the attack explained (primary source)](https://github.com/gregkh/linux/commit/b473221)
- [The one-line `macvlan` double-free fix](https://github.com/gregkh/linux/commit/5e04001)
- [All commits in the 6.12 stable branch](https://github.com/gregkh/linux/commits/linux-6.12.y/)

---

## 2. MAGI-2: A 482B Video Model Uses 27B Parameters per Token, but You Still Have to Store All 482B

**Category:** AI Models / Inference (weights and serving support published around Dec 29)

**The Technical Why**

Sand.ai's MAGI-2 generates video and stereo sound together, in one token sequence. It is a mixture of experts (MoE), where a router picks a few small sub-networks for each token. Here each MoE layer has 16 routing heads, each with its own 256 experts, and each head picks 8. So a token uses 128 of 4,096 experts per layer. That saves **compute, not memory**: the experts alone take 864 GiB in 16-bit format.

vLLM-Omni splits the experts across GPUs **by routing head**. With 8 GPUs, each owns 2 heads and all their experts. An all-to-all exchange sends every token's slice to the GPU that owns that head, and a second one brings the results back. Data moves, but experts stay put. On smaller setups, experts are streamed from host memory. While one layer computes, a later layer is copied in. In a 4-GPU trace, 99% of copy time was hidden behind compute. But faster compute shrinks that hiding place: on H100s, a sparse attention kernel made 6.25% of the copies arrive late, although the clip still finished sooner (62.16 s to 39.81 s).

**Why It Matters**

On 8 B300 GPUs, storing experts in 4-bit NVFP4 cut peak memory from 173 to 89 GiB per GPU, while time barely moved (113.4 s to 111.6 s for a 10-second clip). It has a cost: pixels drifted further from the 16-bit output than with 8-bit. Each setup was timed once, and audio quality was not scored. "Open" is also limited here. Commercial use, **including internal evaluation**, needs a separate written license. The lesson: size an MoE deployment by **total** parameters for memory and by **active** parameters for compute.

**Go Deeper**

- [vLLM-Omni engineering write-up, with all tables (primary source, raw text)](https://raw.githubusercontent.com/vllm-project/vllm-project.github.io/511f0f78bdfc7f28742fa1eb921fddae1e84860b/_posts/2026-12-29-magi2-day0.md)
- [MAGI-2 code, hardware needs and license](https://github.com/SandAI-org/MAGI-2)

---

## 3. Rust: 39% of the Compiler's "Hot" Code Section Was Moved Out With One Flag, Much of It Panic Cleanup

**Category:** Developer Tooling / Compilers (merged Dec 30, milestone 1.103.0)

**The Technical Why**

After building `rustc`, the Rust team runs **BOLT**, a tool that rearranges a finished binary using a profile of real runs. It packs frequently used code together, so the CPU loads fewer memory pages to find its next instruction. The table that caches those page lookups is the **iTLB**.

BOLT was leaving some cold code in the hot section: **landing pads**, the cleanup code that runs only when a panic unwinds the stack. They are awkward to move because the unwinder finds them through exception tables, which must stay correct when code changes address (inference). BOLT does this only when given `-split-eh`, and Rust's build script never passed it. LLVM's own library was not the problem. The compiler's main library is built with `panic=unwind`, so it is full of these pads.

**Why It Matters**

In the author's local tests, hot code in that library shrank from 4.00 to 2.45 MiB and iTLB misses fell 25.7%. The gain in time was small: 0.48% less wall time. The official CI run showed about 0.7% less, but marked it noisy and reported **no relevant change** in its main metric, instruction count. That is expected, since moving code does not change how many instructions run (inference). The lesson: a layout change needs cycles, wall time and iTLB misses to judge it. Also test flags together. Two that each helped alone (`-plt=hot` and `-inline-small-functions`) reduced the gain when combined with this one.

**Go Deeper**

- [Rust PR #168175, with results for every flag tried (primary source)](https://github.com/rust-lang/rust/pull/168175)
- [BOLT's command line reference](https://github.com/llvm/llvm-project/blob/main/bolt/docs/CommandLineArgumentReference.md)

---

## 4. three.js: `compileAsync()` Could Say "Ready" While a Shader Was Still Compiling

**Category:** Web Graphics / Shader Compilation (merged Dec 30, milestone r189)

**The Technical Why**

Compiling a shader can freeze a page, so `compileAsync()` starts the work early and returns a promise. It then polls until the GPU driver says each program is linked. The mistake was what it polled. A three.js material can own **several** programs, for example one per lighting setup, but the code checked only `currentProgram`, a single slot.

That slot can change during the wait. If the app renders another frame, the renderer can write an older, finished program back into it. The poll sees "ready" and resolves while the new program is still linking. The next draw that needs it must stop and wait. The fix checks **every** program the material owns. This also covers transparent double-sided materials, which use more than one.

**Why It Matters**

The reporter measured the first frame with a new light at 117 to 292 ms on r188, against 1 to 2 ms with their own proposed fix. That was one Windows laptop with Intel graphics, and the merged fix has no published timing. It affects `WebGLRenderer` apps that keep rendering while they preload. Until r189 ships, avoid rendering the affected materials until the promise resolves. For Rare.lab: when a node edit triggers a compile, tie the "ready" signal to **that exact program**, not to a "current" field the render loop can overwrite. Keep drawing the old shader until then.

**Go Deeper**

- [three.js issue #36169, with the timings (primary source)](https://github.com/mrdoob/three.js/issues/36169)
- [The fix: 20 lines added, 10 removed](https://github.com/mrdoob/three.js/pull/36204/files)

---

## Thread to Watch

SGLang, a popular LLM server. A [critical advisory reviewed by GitHub today](https://github.com/advisories/GHSA-cpqq-22v3-2wfm) covers CVE-2026-15978, first published in July. On versions from 0.4.0 up to 1.0.0, a server started without API keys (the default) lets anyone who can reach it copy or replace the model's weights. If you run it, upgrade to 1.0.0 and block those routes at the network edge. Tomorrow, watch for reports of real attacks; I found none confirmed today.
