# 404 Engine — V100 / Volta Port (`strata-404-volta`)

**Qwen 4 35B at 404 tokens per second and more — originally on two Tesla P100 cards from 2016; this fork ports it to V100 / Volta (sm_70), see the "V100 / Volta Port" section below.**

> **The original build needs two Tesla P100 16 GB cards. This fork also runs on V100 / Volta (sm_70) — it is no longer P100-only.** Two P40s? [Scream](https://github.com/Megla123/Scream-P100) has a build for your cards.

404 Engine is the Q4E engine of [Scream-P100](https://github.com/Megla123/Scream-P100) with its writing part rewritten for the P100. The model file stays the same, and so do the answers: at temperature 0 all 80 test answers match the original engine word for word.

## V100 / Volta Port (This Fork)

**strata-404-volta** ports the original P100 engine to NVIDIA V100 (Volta, sm_70). The only source change required was fixing two inline-asm instructions in `engine-q4e/src/q4e_rec.cuh` (`vote.any.pred` → `vote.sync.any.pred`, semantically identical in warp-converged loops). Build with:

```bash
ARCH=sm_70 Q4E_SASSFIX=0 bash engine-q4e/build.sh
```

`check.sh` is the upstream P100 pre-check and rejects V100 cards — on V100, build directly with the command above (driver 580, CUDA 12.x).

**Production hardware:** 2× V100-16GB SXM2 (NVLink).

**Measured performance (upstream speedtest protocol, 20 tasks, temp 0):**
- **489.6 median tok/s** (+39% vs the 353 tok/s split-engine baseline)
- **307 tok/s prose** through the server stack
- **20/20 answers word-for-word identical** to the P100 build

The P100 benchmarks, requirements, and documentation below are the original engine's record and remain accurate as historical reference. This fork runs on V100 / Volta and does not require P100 hardware.

## Speed

### This fork — V100 / Volta (2× V100-SXM2 16 GB, NVLink)

| Metric | tok/s |
|---|---|
| Median (upstream speedtest, 20 tasks, temp 0) | **489.6** |
| Prose (through server stack) | **307** |
| vs. split-engine baseline (353 tok/s) | **+39%** |

20/20 answers word-for-word identical to the P100 build.

### Original P100 build (upstream)

Two P100s, 175 W a card, one chat, temperature 0, through the server, tokens per second:

| Test | 404 Engine |
|---|---|
| 80 short Python tasks (HumanEval+), middle speed | **470** |
| The same 80 tasks, fastest / how many reach 404 | **503** / 79 |
| Python file edit | **468** |
| Snake game, first 512 tokens / whole game | **391** / 355* |
| New Python program | **341** |
| C++ program | **328** |
| Reasoning | **339-372** |
| Prose | **234-268** |

**29 December:** the engine now copies at most 4 repeated words at a time instead of 7 (`--lookup`). That took the 80 tasks from 401 to 470 and a file edit from 389 to 468, with the same answers word for word. Found by Moez2705, a viewer on YouTube. Thank you. Already installed? Update, then run `profile404.py` again.

*Whole game, Python program, C++, reasoning and prose were measured on 28 December with the old setting. The video and the white paper show the old speeds too.

Answers in the 80 tasks repeat part of the question, and edits copy most of the file, so both run faster than wholly new text. 75 of the 80 tasks are solved correctly.

The same 80 tasks on the same two cards: llama.cpp 45 (standard settings, 28 Dec 2026), Strata 0.1.74 96 (4 Dec), Scream's split engine 248, Scream's Q4E 268, 404 Engine 470. These projects keep improving, so look at their pages for today's numbers.

## What you need (this fork — V100 / Volta)

- Two NVIDIA Tesla V100 16 GB (SXM2 with NVLink, or PCIe with P2P)
- NVIDIA driver 580 and CUDA 12.9 (tested configuration)
- Linux x86-64, 64 GB of RAM, about 40 GB of free disk
- gcc, CMake 3.22+, git, Python 3.10+

> **Note:** `check.sh` is the original P100 pre-check and will reject V100 cards. Skip it for this fork — build directly (see Install).

### Original P100 build (upstream)

- Two Tesla P100 16 GB (PCIe), each ideally in a PCIe 3.0 x16 slot, with "Above 4G Decoding" on in the BIOS
- P2P: the two cards must be able to reach each other's memory directly. `nvidia-smi topo -p2p r` should say `OK` between them. On a board with two CPUs, put both cards in slots of the same CPU.
- Real airflow: these cards have no fans
- Linux x86-64, 64 GB of RAM, about 40 GB of free disk
- NVIDIA driver 580 (the last branch for this card) and CUDA 12.x (tested: 12.9; CUDA 13 can't build for the P100)
- gcc (tested: 13.3), CMake 3.22+, git, Python 3.10+

## Install

### V100 / Volta build (this fork)

```bash
ARCH=sm_70 Q4E_SASSFIX=0 bash engine-q4e/build.sh   # build the engine for V100 (sm_70)
bash setup.sh /data/qwen4-35b                       # downloads the server and the model (36 GB)
python3 profile404.py /data/qwen4-35b               # writes the 404 Engine settings
bash run.sh /data/qwen4-35b --config /data/qwen4-35b/profile-404.json
```

> **Skip `check.sh`** — it is the original P100 pre-check and will reject V100 GPUs. It is not required for this fork.

### Original P100 build (upstream)

```bash
bash check.sh                                    # checks cards, driver, CUDA, memory; stops if something is missing
bash engine-q4e/build.sh                         # defaults to ARCH=sm_60 (P100)
bash setup.sh /data/qwen4-35b                    # downloads the server and the model (36 GB)
python3 profile404.py /data/qwen4-35b            # writes the 404 Engine settings
bash run.sh /data/qwen4-35b --config /data/qwen4-35b/profile-404.json
```

### Long chats: 256K tokens

```bash
python3 profile404.py /data/qwen4-35b --long     # writes profile-404-long.json
bash run.sh /data/qwen4-35b --config /data/qwen4-35b/profile-404-long.json
```

256K tokens of context instead of 64K, for about 7 GB more RAM and 2-3 % less speed in short chats. Reading 258,000 tokens took 2 minutes 6 seconds. The answers in our tests were the same, word for word. Installed before 29 December? Update and run `bash engine-q4e/build.sh` again: the engine now looks for text to copy in the whole chat, not only in the last 64K tokens. That took copying a file from about 90,000 tokens back from 330 to 400 tokens per second. The long context and this change come from Moez2705.

The server speaks the OpenAI API on `http://127.0.0.1:8080/v1`.

## Test your speed

```bash
python3 speedtest.py --port 8080
```

It runs the 80 tasks and prints one line with your cards, power limit, middle speed and top speed. Tell us what you get.

## What makes it fast

1. **Loading before it is needed.** The weights of the next step are on their way while the present step still calculates.
2. **Code that fits.** One layer's kernels were 141 KB, and the card keeps 128 KB of code close by. Now they fit.
3. **The right number of guesses.** Before every step the engine picks how many words to guess by what gives the most good tokens per millisecond, up to 7.
4. **Skipping what can't win.** A rough score rules out nearly all 248,320 words; only a few hundred get the exact one.

Everything we tried, with the numbers and the failures: `EXPERIMENTS.md`. The white paper: https://doi.org/10.5281/zenodo.25764960

## Limits

- This model file only: Qwen4-35B-A3B UD-Q4_K_XL. Tested with Unsloth's UD-Q4_K_XL file from before 28 December. The installer downloads that exact file.
- One chat at a time, 64K tokens of context (256K with `--long`), no pictures
- Tested only with P2P between the cards. Without it (`Q4E_XCHG=host`) the 404 settings can stop with illegal memory access errors. Until that is fixed, start with `--config DATA/profile-one.json`: Scream's own one-chat settings, slower.
- Prose stays under 300 tokens per second
- Long chats are slower: 284-293 on code behind 4K to 32K tokens, measured with a slightly older version

## Citing

If you use 404 Engine or its methods, please cite Junk GPU Lab, "404 Engine", version 1.0.0 (2026), and Scream-P100, which it is built on. Details: `CITATION.cff`. White paper: [doi:10.5281/zenodo.25764960](https://doi.org/10.5281/zenodo.25764960).

## Thanks

llama.cpp and ggml, Strata and sFNX, Scream-P100, and Unsloth for the model file. MIT licence. `LICENSE` and `NOTICE.md` say what is whose.
