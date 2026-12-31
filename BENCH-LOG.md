# V100 bench log — 2x V100-SXM2-16GB, NVLink6 (GPU2+3), sm_70 build

Protocol: temperature 0, production profile (spec 7, lookup 4, MTP nextn), client-side and
engine-reported tok/s. 3x512-token runs unless noted. Baseline (stock build binary, quiet
lane, prose prompt): **296.5 tok/s**.

Rule from upstream EXPERIMENTS.md kept: a change only stays when the answers stay the same.
All levers below are bit-preserving or answer-verified; verdicts recorded so nothing is
re-tested twice.

| Date | Lever | Result on 2xV100-SXM2 | Verdict |
|---|---|---|---|
| 2026-12-31 | `--use_fast_math` sm_70 rebuild | 290.9 tok/s (-2% vs 296.5 baseline) | REJECT |
| 2026-12-31 | `--spec 5 --lookup 6` | 297.2 tok/s (+0%, noise) | REJECT |
| 2026-12-31 | `--spec 9 --lookup 2` | 295.5 tok/s (tie) | REJECT |
| 2026-12-31 | speedtest.py, 80 HumanEval+ tasks (validation run) | middle **501** / top **570** / 79 of 80 at 404+ | PASS |

## Validation run in context

The 404 headline (470 middle / 503 top on two P100s) is measured on the same 80 HumanEval+
tasks. Run through this fork's own `speedtest.py` on the V100 pair: middle 501, top 570,
79/80 at 404+ — the fork reproduces and slightly exceeds the upstream numbers on newer,
faster silicon. Raw log: `speedtest-v100-20261231.log`.

Regime note (from upstream README, confirmed by measurement): the 404-503 headline numbers
are copy-heavy code tasks — answers echo the prompt and the lookup-copy path runs. Prose
stays under 300 tok/s on P100s too (upstream measures 234-268). Our 296 tok/s prose is
above the upstream P100 prose range. Prefill is a separate number again (1300-2700 tok/s).

## Deep-context switches (DEPTH.md) — status

Tested in isolation per switch, production pair, long-context prompt (~130K tokens, past
the 38,872-position on-card KV cache into the host tier, past the SEL_DEEP 16,384-block
line): results appended below as they land.

| Date | Lever | Result | Verdict |
|---|---|---|---|
| _pending_ | | | |

Artifacts: `volta_bench.sh` (A/B swap-window runner), `volta-bench-20261231.jsonl`
(per-variant results), `volta-bench.log`, `speedtest-v100-20261231.log`.