# Daily Viral Tech Report | 2026-12-26

A quiet holiday news day. Three stories were merged on Dec 25 or 26, and the Linux one was reported on Dec 23. I read the commits, pull requests and source files on GitHub. Phoronix was blocked from this session, so I read it only as search excerpts. My own explanations are marked as inference.

---

## 1. Linux 7.5 Merges Its First QUIC Code, but Opening a Connection Still Returns "Not Supported"

**Category:** Systems / Networking (mainline merge reported Dec 23)

**The Technical Why**

QUIC is the encrypted transport under HTTP/3. It runs over UDP and normally lives in a library inside each app. Linux now has a `net/quic` directory with streams, congestion control, packet encryption and connection ID handling. The design splits the work: **the kernel moves the data, and a userspace program does the TLS handshake**. Inference: certificate checks are complex and change often, so they are safer outside the kernel, while per-packet work gains from being inside it.

What merged is the parts, not a working protocol. In mainline `socket.c`, connect, accept, sendmsg and recvmsg all return `-EOPNOTSUPP`. The option is marked experimental and is off by default.

**Why It Matters**

The clearest winners are kernel clients such as SMB and NFS file sharing, which cannot easily call a userspace QUIC library. Do not expect a speedup yet. In the author's 100G tests with 64 KB messages, QUIC reached 3.83 Gbit/s against 7.95 for kernel TLS over TCP at MTU 1500, and 7.48 against 8.90 at MTU 9000. Much of the first gap comes from segmentation offload (GSO), where TCP hands down one large buffer that is cut into packets late. With GSO off, kernel TLS drops to 4.28.

**Go Deeper**

- [The socket infrastructure commit (primary source)](https://github.com/torvalds/linux/commit/53f14d30a2a348fdbc375b8e5a9269aa6d993d1c)
- [lxin/quic: the full out-of-tree version, with design and benchmark tables](https://github.com/lxin/quic)
- [Phoronix on the Linux 7.5 networking merge (read only as search excerpts)](https://www.phoronix.com/news/Linux-7.5-Networking)

---

## 2. PostgreSQL: A Standby That Crashed While Replaying DROP DATABASE Could Come Back With the Database Listed and Its Files Gone

**Category:** Databases / Crash Recovery (committed Dec 25)

**The Technical Why**

A standby replays the primary's log. It also stores a minimum recovery point, meaning "do not accept queries until you have replayed at least this far." When replaying a database drop, Postgres removed the replication slots and deleted the directories **without first moving that marker forward**. After a crash, the standby could declare itself consistent at a point before the drop. There the catalog still says the database is valid, but its files may already be gone.

The fix is one call, `XLogFlush(record->EndRecPtr)`, before anything is deleted. During recovery, that function advances the marker instead of writing log. The hard part is that log replay can redo a page change, but it cannot bring back a deleted directory. So the promise to replay past the drop must reach disk first. Dropping a table already did this.

**Why It Matters**

This affects teams that drop databases often on a replicated cluster, such as one database per tenant or per test run. The window is narrow: the standby must crash in the middle of the drop. The fix goes back to version 15, so look for it in the next minor releases. The rule applies to any system with a log: **before an action you cannot undo, durably record that recovery must go past it**. Deleting files from object storage after a metadata change has the same shape.

**Go Deeper**

- [Commit 7a473b4 (primary source, 7 lines added)](https://github.com/postgres/postgres/commit/7a473b4)
- [PostgreSQL source README on write-ahead logging and recovery](https://github.com/postgres/postgres/blob/master/src/backend/access/transam/README)

---

## 3. vLLM: Splitting One GPU Call Into Two Makes Mixed Batches Up to 2.7x Faster in Attention on Older NVIDIA Cards

**Category:** AI Infrastructure / Inference (merged Dec 26)

**The Technical Why**

An LLM server mixes two kinds of work in one batch. Prefill reads a whole prompt, perhaps thousands of tokens. Decode adds one token to a running reply. FlashAttention 2 sizes its GPU work grid by the **longest** query in the batch. One 2,000-token prompt therefore makes every one-token decode launch blocks of threads that mostly do nothing. The decodes also miss a fast path that exists only when every query is one token long.

The patch makes two calls, one for decodes and one for prefills. An extra call normally adds overhead, but here it costs less than the empty work it removes. One side effect: decodes now take a different code path, so results can differ in the last bit of precision. The GSM8K math score was level (0.759 before, 0.760 after).

**Why It Matters**

This helps teams serving on cards that use FlashAttention 2, such as the A100. FlashAttention 3 and 4 paths are unchanged. The author reports 1.8x to 2.7x on the attention kernel for mixed batches, but only **4.7% to 10.2%** more offline throughput, because attention is one part of each step. An RTX 4090 test with a 0.6B model showed no measurable end-to-end gain. Benchmark your own mix before you count on it.

**Go Deeper**

- [vLLM PR #58013 (primary source, with benchmarks from several GPUs)](https://github.com/vllm-project/vllm/pull/58013)
- [The merged commit, 78 lines in one file](https://github.com/vllm-project/vllm/commit/8a24dab)

---

## 4. three.js Adds Compare-and-Swap for Shaders, the Missing Piece for Hash Tables on the GPU

**Category:** Web Graphics / GPU Compute (merged Dec 26, milestone r189)

**The Technical Why**

Suppose thousands of shader threads insert into one hash table. If each checks that a slot is empty and then writes to it, two threads can both see "empty" and both claim it. TSL, the three.js shader language, now has `atomicCompareExchangeWeak(pointer, compare, value)`, which checks and writes as one step that no other thread can interrupt.

"Weak" is the trap. The call may fail **even when the slot was empty**. The result has two fields, so there are three cases:

- `exchanged` is true: you own the slot.
- `exchanged` is false and `old_value` is still 0: a false failure, so retry the same slot.
- `exchanged` is false and `old_value` is another key: the slot is taken, so move to the next one.

The compiler work was awkward too. WGSL does not let you write the name of the result type, so three.js has to keep it in an inferred `let`, and `toVar()` does not work on it.

**Why It Matters**

It lets web developers build sparse voxel grids, particle neighbor search and vertex deduplication without dropping to raw WGSL (these uses are my inference). It does not work on the WebGL 2 fallback. For Rare.lab, that means a node using it needs a **"WebGPU only" flag that the compiler checks before export**, so users get a clear message in the editor and not a broken effect on a customer's page. If you wrap it in a node, build in the retry and cap the number of attempts.

**Go Deeper**

- [three.js PR #36139 (primary source)](https://github.com/mrdoob/three.js/pull/36139)
- [The merged commit, with the retry example in the TSL guide](https://github.com/mrdoob/three.js/commit/f2397b4)

---

## Thread to Watch

Volumetric particles in three.js: [PR #36137](https://github.com/mrdoob/three.js/pull/36137), also merged today, renders fire and smoke with no voxel grid and no sorting. It lists no frame times, and the author plans to tune the defaults on weaker devices, so watch for those numbers before using it on phones.
