# Daily Viral Tech Report | 2026-12-25

All four stories date from Dec 23 to 25. I read primary pages for Ruby, Hy4.1 flash and three.js. Security sites were blocked from this session, so the anacron story rests on search excerpts of the disclosure and its coverage. My own explanations are marked as inference.

---

## 1. Anacron: A Commit That Claimed to Add Hash Checking Was a Root Backdoor for a Year in Debian, Ubuntu 26.10 and Kali (CVE-2026-159651)

**Category:** Security / Supply Chain (disclosed Dec 24)

**The Technical Why**

Anacron runs missed daily and weekly jobs, as root. Google Security found that versions 2.3-46 to 2.3-53 looked in `/tmp` for a file named `anacron-` plus seven characters, exactly 4,096 bytes long. If its SHA-256 matched a built-in value, anacron queued it as a hidden job and ran it as root. The expected hash was stored as base64 **inside an error message string**, and other edits kept the job out of the logs.

The hash check is what makes this hard to catch. It works like a lock: anyone can write to `/tmp`, but only the holder of one specific payload can use the door. Inference: random testing would never trigger it, because no tester can produce a file that matches the hash. Reading the diff was the realistic way to find it, and the diff was labeled as a safety feature.

**Why It Matters**

The attacker first needs a way to place a file on the machine, so this turns a small foothold into root. It is not remote access by itself. Debian stable (trixie, 2.3-43) and Ubuntu 24.04 and 26.04 LTS are reported as not affected. Debian testing and unstable, Ubuntu 26.10 and Kali rolling were. Debian fixed it in **2.3-53.1**. Reports conflict on whether Ubuntu's 2.3-50ubuntu1.1 is out, so check with `dpkg -l anacron`, and remove the package if no fix is available. The payload is unknown, and so is whether it was ever used.

**Go Deeper**

- [Original disclosure on oss-security (primary source, read only as search excerpts)](https://www.openwall.com/lists/oss-security/2026/12/24/12)
- [Tenable FAQ with affected versions by distribution (read only as search excerpts)](https://www.tenable.com/blog/cve-2026-159651-frequently-asked-questions-about-the-anacron-supply-chain-backdoor)

---

## 2. Ruby 4.1: Each Ractor Now Collects Its Own Garbage, and Parallel Ruby Stops Getting Slower as You Add Workers

**Category:** Languages / Runtimes (released Dec 25)

**The Technical Why**

Ractors are Ruby's way to run code in parallel inside one process. Until now, garbage collection in one stopped all of them. In 4.1 each Ractor collects its own heap on its own thread. The hard part is objects shared between Ractors: a local collection cannot free one, because **another Ractor may hold the only reference**. So local collections handle private objects, and shared objects wait for a rarer collection that stops everyone.

In Ruby's JSON parsing benchmark, going from 1 to 16 workers took 4.0 from 0.46 s to 8.27 s. On 4.1 it goes from 0.49 s to 0.96 s. That is 8.6x faster at 16 workers, and also ahead of 16 forked processes (1.26 s). At 1, 2 and 4 workers, forking is still faster.

**Why It Matters**

Ruby servers usually scale by forking processes, which costs memory. This makes threads-in-one-process a real option for CPU-heavy work, though Ractor is still labeled experimental. The new ZJIT compiler is now called production-ready, but it averages about 3% **slower** than YJIT on the 16 benchmarks closest to real apps, so measure before switching. Memory on railsbench drops 16% to 96 MB.

Before you upgrade, check three things: `Symbol#to_s` now returns a frozen string, `RUBY_GC_HEAP_INIT_SLOTS` is ignored in favor of a `_BYTES` version, and `net-ftp` and `net-pop` are no longer bundled.

**Go Deeper**

- [Ruby 4.1.0 release announcement (primary source, with the benchmark table)](https://www.ruby-lang.org/en/news/2026/12/25/ruby-4-1-0-released/)
- [NEWS for 4.1.0, with every compatibility change](https://github.com/ruby/ruby/blob/v4.1.0/NEWS.md)
- [Feature #22227, the per-Ractor GC design (read only as search excerpts)](https://bugs.ruby-lang.org/issues/22227)

---

## 3. Tencent Hy4.1 Flash: 29% of the Model Is a Lookup Table That Can Live in Ordinary RAM

**Category:** AI Models / Inference Infrastructure (weights out Dec 23 or 24, sources differ)

**The Technical Why**

The model has 220B parameters, but about 64B of them are "Engram" tables. The model hashes the last two and three tokens, looks up learned vectors, and adds them at layers 1, 11, 21 and 31. A lookup reads a few rows and skips the rest, so the table needs capacity, not compute. That is why only about 12B parameters are active per token.

This allows the table to sit in CPU memory while the GPU keeps the layers that do the math. The trade-off is timing: rows must cross to the GPU before the layer that needs them (inference). Copies are the other cost. In a vLLM test on 8 H200s, the tables took 118 GiB, and four replicas each held their own set. Sharing one set saved about **392 GB** of host RAM.

**Why It Matters**

GPU memory is the scarce part of serving, so moving 64B parameters out of it lowers the hardware needed. The sharing patch, vLLM PR #70177, is still open with merge conflicts, so budget RAM for one table copy per replica for now. The memory does not replace a larger model: the base version scores 37.5 on SimpleQA, a fact-recall test, against 57.2 for Tencent's bigger Hy4. These are vendor numbers. The license is Tencent's own, not MIT or Apache, so read it before commercial use.

**Go Deeper**

- [Tencent's Hy4.1 flash repository (primary source, architecture and benchmarks)](https://github.com/Tencent-Hunyuan/Hy4.1-flash)
- [vLLM PR #70177, shared CPU Engram tables with memory measurements](https://github.com/vllm-project/vllm/pull/70177)

---

## 4. three.js: Unlit Materials Were Still Compiling a 64-Light Loop That Never Changed the Pixel

**Category:** Web Graphics / Shader Compilation (merged Dec 23, milestone r189)

**The Technical Why**

`MeshBasicNodeMaterial` ignores lights by design. But in a lit scene, the node system still built the lighting code for it. In the clustered lights example, that put a loop over up to 64 lights in the fragment shader, with no effect on the final color. The fix has the basic lighting model answer `false` to `isRequired()`. Generated WGSL (WebGPU's shader language) fell from **2,949 to 769 characters**, and median shader build time in JavaScript from 0.305 to 0.085 ms.

The risk was in who inherits that answer. The Phong model extends the basic one, so a plain `return false` would have switched off lights for Phong too. The patch therefore overrides it there to return true when lights exist. Environment maps, light maps and ambient occlusion still work, because they are requested by the material and not by scene lights.

**Why It Matters**

Any WebGPU scene that mixes lit objects with unlit ones, such as labels, sky or particles, gets smaller shaders without code changes. The author measured build time, not frame rate, so do not assume an FPS gain. For Rare.lab, the lesson applies directly to a node compiler: **start from the output and generate only the nodes that reach it**. Do not count on the GPU driver to remove dead code, because you still pay to build and parse it. A cheap test is to record shader length per material and fail the build when it jumps.

**Go Deeper**

- [three.js PR #36122 (primary source, with measurements)](https://github.com/mrdoob/three.js/pull/36122)
- [The commit, about 40 lines](https://github.com/mrdoob/three.js/commit/c305cdfbbf8796345508cdd065f4a0600bca180a)

---

## Thread to Watch

The anacron follow-up: watch the [oss-security thread](https://www.openwall.com/lists/oss-security/2026/12/24/20) for the payload's identity, the Ubuntu 26.10 and Kali fixes, and whether other Debian packages touched by the same committer get audited.
