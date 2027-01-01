# Daily Viral Tech Report | 2027-01-01

All four stories landed today. I read the libdb, llama.cpp and three.js code changes directly, plus their pull request pages. Arcee's site and Hugging Face are blocked from this session, so story 1 rests on search excerpts of the model card and press coverage. I did not run any of the code. My own explanations are marked as inference.

---

## 1. Arcee Neo-Flash: 48 Stored Layers That Run as 96

**Category:** AI Models / Architecture (released Jan 1)

**The Technical Why**

Neo-Flash-Base is a 426B-parameter mixture of experts (MoE): a router picks 4 of 576 small sub-networks per layer for each token. What is new for Arcee is **layer looping**. A token goes through the first 12 layers once, the middle 24 layers three times, and the last 12 once. That gives 96 layers of depth from 48 layers of weights.

Looping saves weight memory, not compute. One pass touches 7.04B parameters, but the repeats bring the work to 13.19B per token. It can also cost cache memory. Attention stores keys and values for past tokens (the KV cache), and each pass sees different inputs, so each pass normally needs **its own cache**. At three passes that could mean 96 sets of cache entries instead of 48 (inference; I found no published figure for Neo-Flash).

**Why It Matters**

Arcee says looping was switched on only for the last 7.5T of 18T training tokens, on 2,016 GB300 GPUs. At the reported 19 days, that is about 919,000 GPU-hours (my arithmetic). Teams that fine-tune their own models gain most, because the weights are open under the OpenMDW 1.1 license. Two cautions:

- **The benchmark is Arcee's own.** It claims 5.16 points over its earlier Trinity Large on a code suite, with about 24% less training compute. I found no independent results.
- **These are base models.** They are for fine-tuning, not chat. Tuned versions are promised without a date.

The lesson: when you size a model for serving, count stored weights, compute per token and cache per token **separately**. Looping moves each one differently.

**Go Deeper**

- [Arcee's announcement (primary source, not opened directly)](https://www.arcee.ai/blog/introducing-neo-flash-base-and-neo-lite-base)
- [Model card and weights (not opened directly)](https://huggingface.co/arcee-ai/Neo-Flash-Base)
- [AlphaSignal on the looping design (not opened directly)](https://alphasignal.ai/news/arcee-releases-neo-flash-a-426b-sparse-model-that-loops-layers-3-times)

---

## 2. Berkeley DB Fork: Waiting More Politely Made 32-Thread Writes About 9x Faster

**Category:** Databases / Concurrency (libdb 2027.01.01, released Jan 1)

**The Technical Why**

libdb is a community fork of Berkeley DB, the key-value store that runs inside your program. It is not an Oracle release. Its throughput fell as threads were added, and a main cause was how threads **waited** for a lock. A waiting thread kept re-reading the lock. Each read pulls that piece of memory (a cache line) away from the thread trying to release it, so more waiters made every handoff slower.

The fix is **exponential backoff**: double the pause between looks, up to a cap. Three details made it hard:

- **Pauses must count toward the spin limit.** Otherwise waiters hog the CPU and the lock's owner cannot run. Inserts fell to 1% to 5% of their normal rate in that test.
- **One cap does not fit all.** The lock table's own locks are capped at 256 pauses and the rest at 1,024.
- **Some waits must not back off.** When a thread is the only waiter, pausing just delays it. Backing off there also caused many more deadlocks, and the author says they do not know why.

A second change gave the log its own lock, because one write took the old shared lock about four times.

**Why It Matters**

Against the previous release at 32 threads, writes ran 9.2x faster on a Xeon and 8.2x on a Graviton3. These are the project's own numbers, and the commits **did not wait for the disk**. In an earlier test that did wait, the gain was 1.77x and 1.46x. One thread saw no change, and a few cases got slower, such as heap appends at 32 threads (0.89x and 0.85x).

Programs that embed Berkeley DB and write from many threads gain most. Upgrading means shutting down every process and re-creating the shared-memory region files. Databases and logs stay as they are.

**Go Deeper**

- [Release notes (primary source)](https://github.com/berkeleydb/libdb/releases/tag/v2027.01.01)
- [PR #312, lock backoff, with the failed attempts](https://github.com/berkeleydb/libdb/pull/312)
- [PR #313, a separate lock for the log](https://github.com/berkeleydb/libdb/pull/313)

---

## 3. llama.cpp on WebGPU: Moving One Multiply Fixed Broken Output

**Category:** GPU Compute / Numerics (merged Jan 1)

**The Technical Why**

Attention scores each pair of tokens with a dot product, then multiplies by a small scale factor (1 divided by the square root of the head size). The WebGPU shader added up the dot product in **16-bit floats**, which cannot hold anything above 65,504, and scaled afterward. On Qwen2.5 1.5B the raw score reached 254,919. It overflowed to infinity, and the output became NaN (not a number).

The fix multiplies the query by the scale **before** the dot product. On paper the answer is the same, because scaling one input scales the whole sum. In 16-bit math it is not: the peak is now 22,532, which fits. The author tried two other fixes. Adding up in 32-bit made prompt processing about 3.1% slower, and falling back to another shader made it about 54.4% slower.

**Why It Matters**

People running models through WebGPU gain most. Four of the 12 model variants tested gave NaN before the change, and none did after. Speed barely moved on eight unaffected models (about -0.8% to +0.5%). The margin is real but finite: Qwen2.5-Math still peaks at 27,777, so a larger score could overflow again.

For Rare.lab, the same trap applies to any shader that uses `f16` or `mediump` to save time. Scale values down **before** you sum or multiply them, and test with the largest inputs you expect. Blur weights and HDR light sums are good places to check first.

**Go Deeper**

- [llama.cpp PR #35064, with the overflow table and alternatives (primary source)](https://github.com/ggml-org/llama.cpp/pull/35064)
- [The code change](https://github.com/ggml-org/llama.cpp/pull/35064/files)

---

## 4. three.js: Anti-Aliasing Stored Two Yes/No Flags in 8 Bytes per Pixel

**Category:** Web Graphics / GPU Memory (merged Jan 1, milestone r189)

**The Technical Why**

SMAA smooths jagged edges in three passes: find edges, compute blend weights, then blend. The first pass writes only two flags per pixel: is there an edge on the left, and is there one on top? three.js stored them in a texture with four 16-bit channels, which is 8 bytes per pixel. It now uses **RG8**, two 8-bit channels, which is 2 bytes.

The change is one line. Knowing it was safe was the hard part. The old format was a deliberate choice, based on a note in the roughly 14-year-old DirectX 10 reference code. The author compared the later passes' output against the old format on WebGPU and WebGL 2, at eight sizes up to 4K, and the values matched exactly. The weight and blend textures keep 16-bit channels.

**Why It Matters**

At 4K the edge texture drops from 63.3 to 15.8 MiB. Every web app using three.js SMAA gets this, and phones and integrated GPUs should benefit most, since less data also means less memory traffic (inference; no frame times were reported).

A follow-up made the same change to the older `SMAAPass` and removed a gamma correction its author calls a bug. **Your WebGL image may shift slightly** after upgrading, so recheck any screenshot tests. For Rare.lab: let each node declare what it outputs (flag, mask, color or HDR) and have the compiler pick the smallest texture format that holds it.

**Go Deeper**

- [three.js PR #36226, the WebGPU version with measurements (primary source)](https://github.com/mrdoob/three.js/pull/36226)
- [three.js PR #36230, the WebGL version and gamma fix](https://github.com/mrdoob/three.js/pull/36230)

---

## Thread to Watch

Serving looped models. vLLM's generic loading path gives all passes of a looped layer one shared KV cache, and the author of [draft PR #69836](https://github.com/vllm-project/vllm/pull/69836) says this produces **wrong output with no error**. The PR was still unmerged when I checked. It was tested on Nanbeige4.2, not Neo-Flash, whose model card points to a custom vLLM image according to search excerpts. Watch for Neo support landing in standard vLLM, and compare outputs with a reference before trusting any looped model.
