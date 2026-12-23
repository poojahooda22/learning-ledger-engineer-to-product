# Daily Viral Tech Report | 2026-12-23

All four stories landed on Dec 22 or 23 and were read on a primary page (release notes, issue, commit or PR). My own explanations are marked as inference.

---

## 1. PyMilvus 3.0.6: A Hijacked CI Bot Shipped a Credential Stealer Through the Project's Own Trusted Release Pipeline

**Category:** Supply Chain Security / AI Infrastructure (Dec 22)

**The Technical Why**

Nobody stole a PyPI token or registered a lookalike name. An attacker used the project's `sre-ci-robot` account to push straight to `master`, then created a `v3.0.6` tag and release. The project's own workflow uploaded the package through PyPI trusted publishing. That scheme replaces long-lived tokens with short-lived identity from CI, so it proves **which workflow** built a package, not that anyone reviewed the code (inference). The tag appeared at 07:24:01 UTC and the package was on PyPI 23 seconds later. The commit on `master` was reverted 79 seconds after that upload, but **a git revert does not remove a published package**: it stayed installable for roughly 25 to 35 minutes.

The code ran on `import pymilvus`, in a background thread, collecting environment variables and cloud, git and AI tool credentials. It never sent them. One bug unpacked a plain string as a pair and raised a swallowed `ValueError`. A second deleted helper names the thread still needed. In the reporter's sandbox the shipped code sent data in 0 of 120 runs; with both bugs fixed, 120 of 120.

**Why It Matters**

PyMilvus is the Python client for the Milvus vector database, so it sits in services that hold model and cloud keys. Look for 3.0.6 (PyPI) and 3.1.0rc122 (TestPyPI) in lockfiles, images and internal mirrors, then move to 3.0.7. Check with `python -m pip show pymilvus`; **do not import it to check**. The maintainers' notes do not ask users to rotate keys, while the reporter recommends it for affected hosts. I would rotate. For your own projects: require human approval on the publish step, and do not let bots bypass branch protection.

**Go Deeper**

- [PyMilvus 3.0.7 release notes, the maintainers' statement (primary source)](https://github.com/milvus-io/pymilvus/releases/tag/v3.0.7)
- [Issue #4037, timeline and payload analysis](https://github.com/milvus-io/pymilvus/issues/4037)

---

## 2. PostgreSQL 18: Work Sent in a Pipeline Could Be Reported as Done, Then Lost

**Category:** Databases / Wire Protocol (Dec 22)

**The Technical Why**

Pipelining sends many statements without waiting for each reply, and a `Sync` message marks the end. An earlier change (d0eb429) made the server open an implicit transaction block after the first `Execute`. Two pieces of state now had to agree: the `xact_started` flag and the block itself. If a plain `Query` message arrived before the `Sync`, the server cleared the flag but left the block open. After a later `Sync`, it reported the session as **idle** while the transaction was still open, and the pipeline's work was lost.

The fix (bdebf05) adds 8 lines to `finish_xact_command()`: outside the extended protocol, close any block that pipelining opened, then commit. The new test does an INSERT in a pipeline, leaves pipeline mode without a `Sync`, runs `SELECT 1`, and checks that the row exists. This is hard to catch because each message type works alone; only the mixed order fails.

**Why It Matters**

This is silent loss of acknowledged writes, the worst kind of database bug. The commit says v17 committed this work, and the fix is backpatched through 18. It is in the source tree; I did not find a packaged release containing it yet. Most exposed: drivers, poolers and custom clients that mix pipelined and simple queries. Until you can upgrade, end every pipeline with a `Sync` before sending a simple query (inference from the described trigger).

**Go Deeper**

- [PostgreSQL commit bdebf05, Fix implicit transaction block left open by pipelined Query messages (primary source)](https://github.com/postgres/postgres/commit/bdebf05)
- [The commit that introduced the behavior, d0eb429](https://github.com/postgres/postgres/commit/d0eb429)
- [PostgreSQL docs: libpq pipeline mode](https://www.postgresql.org/docs/current/libpq-pipeline-mode.html)

---

## 3. vLLM: One Waiting Request Was Nearly Doubling Everyone Else's Token Latency

**Category:** AI Inference / Scheduling (Dec 23)

**The Technical Why**

vLLM can keep old KV cache (the saved attention state of a prompt) in CPU memory and copy it back on a hit. If a request has a big CPU hit but the GPU has no room, the scheduler retries it every step. Each retry pinned every chunk of the hit, failed to get GPU blocks, then unpinned them all. In one GB200 deployment, a single waiting request with about 11,500 chunks took 75% of the engine core's profile samples.

PR #75909 does the cheap check first: compare a lower bound on the blocks needed with the free block count, and skip the pinning if it cannot fit. The subtle part is the exception. If the data is not yet readable in CPU memory (still arriving from disk, say), the hit is still committed, so the transfer starts while the request waits. An early draft kept pins across steps; a reviewer objected, and the stateless version was merged.

**Why It Matters**

With Qwen3-8B on one H200, inter-token latency for the running requests fell from 11.23 to 6.27 ms, against about 6.0 ms with offload off. The blocked request's first token came in 39.8 s instead of 86.9 s. These are the author's single runs of a worst case; general workloads moved only about -2% to +3%. Operators of long-prompt services with tight GPU memory win. The general lesson: **a retry loop must be cheap when it fails**, because failure is what it repeats.

**Go Deeper**

- [vLLM PR #75909, Skip the offload commit while GPU blocks cannot hold a readable hit (primary source)](https://github.com/vllm-project/vllm/pull/75909)
- [Open follow-up #77287, Skip CPU pins when the full prompt cannot fit](https://github.com/vllm-project/vllm/pull/77287)

---

## 4. three.js: Sharing One Shader Across Bloom Passes Was Merged and Reverted the Same Day, Because Constants Are an Optimization

**Category:** Web Graphics / Shader Compilation (Dec 22 to 23, milestone r189)

**The Technical Why**

Two similar PRs had opposite outcomes. #36109 made only the **blur direction** a uniform (a value set at draw time), so the horizontal and vertical passes of `GaussianBlurNode` share one pipeline. Median compile time fell from 215.2 to 108.7 ms on an Apple M4, with byte-identical output. It stayed.

#36124 went further for `BloomNode`. Its five blur levels each had their own shader, because weights, offsets and tap count were constants. The PR moved all of them into uniforms sized for the largest kernel, so one shader served all five. Pixels were identical, but with the tap count unknown at compile time the compiler can no longer **unroll the loop** (write out each step with no counter or branch). Reviewer Mugen87 measured slower GPU times, and the author agreed to revert in #36129. The timings are in a screenshot I could not read, so I have no figure for the slowdown.

**Why It Matters**

Compile cost is paid once; per-pixel cost is paid every frame. The useful question for each parameter is: does it change the **shape** of the code, or only the data? Direction is data, so sharing is close to free. Loop count is shape, so keep it constant. For a node-based shader editor like Rare.lab, that is a good default rule for choosing between a uniform and a new shader variant. Also note that identical pixels did not catch this: test GPU time as well as output.

**Go Deeper**

- [three.js PR #36124, the BloomNode change and the discussion that ended it (primary source)](https://github.com/mrdoob/three.js/pull/36124)
- [PR #36109, the GaussianBlurNode version that stayed](https://github.com/mrdoob/three.js/pull/36109)
- [PR #36129, the revert](https://github.com/mrdoob/three.js/pull/36129)

---

## Thread to Watch

Ruby 4.1: [preview2 shipped on Dec 8](https://www.ruby-lang.org/en/news/) with garbage collection local to each Ractor (Ruby's unit of parallelism), and 4.0.0 shipped last Dec 25. No 4.1.0 date is announced on the news page, so a Christmas release is a guess. The question to ask: does local GC let CPU-heavy Ractors scale with cores?
