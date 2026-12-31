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

Tested in isolation per switch, production pair, long-context prompt (59,590 tokens
measured, past the 38,872-position on-card KV cache into the host tier; below the
SEL_DEEP default 16,384-block = 65,536-position line, which is why the SEL_DEEP
variants matter): results appended below as they land.

| Date | Lever | Result | Verdict |
|---|---|---|---|
| 2026-12-31 | V0-baseline `{}` | 219.1 tok/s @ 59,590 ctx (+0.0%) | baseline |
| 2026-12-31 | V1-SELR1 `{"Q4E_SELR":"1"}` | 226.6 tok/s @ 59,590 ctx (+3.4%) | CANDIDATE +3.4% (pending confirm) |
| 2026-12-31 | V2-SELDEEP4096 `{"Q4E_SEL_DEEP":"4096"}` | 230.1 tok/s @ 59,590 ctx (+5.0%) | CANDIDATE +5.0% (pending confirm) |
| 2026-12-31 | V3-SELDEEP65536 `{"Q4E_SEL_DEEP":"65536"}` | 214.9 tok/s @ 59,590 ctx (-1.9%) | REJECT (-1.9%) |
| 2026-12-31 | V4-IDXGRID224 `{"Q4E_IDX_GRID":"224"}` | 222.0 tok/s @ 59,590 ctx (+1.3%) | REJECT (+1.3%) |
| 2026-12-31 | V5-idxpar `{"Q4E_ON_ADD":"idxpar"}` | 218.9 tok/s @ 59,590 ctx (-0.1%) | REJECT (-0.1%) |
| 2026-12-31 | V6-scorep `{"Q4E_ON_ADD":"scorep"}` | 218.6 tok/s @ 59,590 ctx (-0.2%) | REJECT (-0.2%) |
| 2026-12-31 | V7-selfast `{"Q4E_ON_ADD":"selfast","Q4E_SEL_DEEP":"2048","Q4E_SEL_BOUND":"0"}` | 234.2 tok/s @ 59,590 ctx (+6.9%) | CANDIDATE +6.9% (pending confirm) |
| 2026-12-31 | V8-kvrows `{"Q4E_ON_ADD":"kvrows"}` | 218.4 tok/s @ 59,590 ctx (-0.3%) | REJECT (-0.3%) |

Artifacts: `volta_bench.sh` (A/B swap-window runner), `volta-bench-20261231.jsonl`
(per-variant results), `volta-bench.log`, `speedtest-v100-20261231.log`.

> First pass = 2 runs/variant, temp 0, server-side predicted_per_second. Confound: run-2 always faster (prefix-cache warming), so >=3% candidates (V1 +3.4, V2 +5.0, V7 +6.9) need the interleaved median-of-3 confirmation pass before adoption. Runner: depth_confirm.sh.


## Confirmation pass (interleaved median-of-3, 3 rotated windows)

| 2026-12-31 | first pass (2 runs, 59,590 ctx) | V0-baseline 219.1 / V1-SELR1 226.6 / V2-SELDEEP4096 230.1 / V3-SELDEEP65536 214.9 / V4-IDXGRID224 222.0 / V5-idxpar 218.9 / V6-scorep 218.6 / V7-selfast 234.2 / V8-kvrows 218.4 | V7-selfast +6.9% candidate |
| 2026-12-31 | confirmation (median-of-3 x 3 windows, order-rotated) | V0-baseline 224.1 / V1-SELR1 236.7 / V2-SELDEEP4096 239.4 / V7-selfast 238.0 | adopt=V2-SELDEEP4096 |

Confirmation decision: {"baseline_median": 224.1, "per_variant_medians": {"V0-baseline": 224.1, "V1-SELR1": 236.7, "V2-SELDEEP4096": 239.4, "V7-selfast": 238.0}, "windows": {"V0-baseline": [192.0, 224.1, 226.4], "V1-SELR1": [227.1, 237.4, 236.7], "V2-SELDEEP4096": [240.8, 233.6, 239.4], "V7-selfast": [240.4, 235.4, 238.0]}, "adopt": "V2-SELDEEP4096", "gains": {"V1-SELR1": {"median": 236.7, "gain_pct": 5.6, "window_wins": "3/3"}, "V2-SELDEEP4096": {"median": 239.4, "gain_pct": 6.8, "window_wins": "3/3"}, "V7-selfast": {"median": 238.0, "gain_pct": 6.2, "window_wins": "3/3"}}, "adopt_env": "{\"Q4E_SEL_DEEP\": \"4096\"}"}
