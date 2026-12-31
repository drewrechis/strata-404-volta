#!/usr/bin/env bash
# Depth-lever CONFIRMATION bench — interleaved windows, median-of-3, order-rotated.
# Candidates: V0-baseline, V1-SELR1, V2-SELDEEP4096, V7-selfast (first pass +3.4/+5.0/+6.9%).
# Adopt only if candidate >= +3% baseline median AND beats baseline in >=2 of 3 windows.
set -u
HERE=/home/drewrechis/404-engine
QD=/home/drewrechis/q4e-data
RES=$HERE/depth-confirm-20261231.jsonl
LOG=$HERE/depth-confirm.log
PROMPT=$HERE/depth_prompt.txt
UNIT=qwen4-8082.service
PORT=8082
SMS="env SMS_DEVICE=R5CY80BWR1N /home/drewrechis/phone/sms_send.sh 859-612-2071"
BASE_ON="qhead,rec,att1,joint,gdns,leap,leapflow@1-5,mix5,moez,solo,ehw,khead,dhead,kdense,kple,i2f@2-8,routerw,ehtwo,couple"

log() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; }
restore() {
  if [ "${SKIP_RESTORE:-0}" = 1 ]; then log "SKIP_RESTORE — prod untouched"; return 0; fi
  log "RESTORE original profile"
  [ -f "$QD/profile.json.depth-confirm-ORIG" ] && cp -f "$QD/profile.json.depth-confirm-ORIG" "$QD/profile.json"
  systemctl --user restart "$UNIT" || true
  code=000
  for i in $(seq 1 60); do
    code=$(curl -s -o /dev/null -m 3 -w '%{http_code}' "http://127.0.0.1:$PORT/v1/models" || true)
    [ "$code" = 200 ] && break; sleep 5
  done
  log "RESTORE done :$PORT=$code"
}
trap restore EXIT

: > "$RES"; : > "$LOG"
log "confirmation bench start"
cp "$QD/profile.json" "$QD/profile.json.depth-confirm-ORIG"
md5sum "$QD/profile.json" >> "$LOG"

set_env() {  # $1=env-json; resets from pristine backup first
  cp -f "$QD/profile.json.depth-confirm-ORIG" "$QD/profile.json"
  python3 - "$1" "$BASE_ON" <<'EOF'
import json, sys
ov = json.loads(sys.argv[1]); base_on = sys.argv[2]
p = json.load(open('/home/drewrechis/q4e-data/profile.json'))
env = p.setdefault('env', {})
env['Q4E_ON'] = base_on
for k, v in ov.items():
    if k == 'Q4E_ON_ADD': env['Q4E_ON'] = base_on + ',' + v
    else: env[k] = v
json.dump(p, open('/home/drewrechis/q4e-data/profile.json','w'), indent=2)
EOF
}

run3() {  # $1=variant name; prints median of 3 server-side pps runs
  python3 - "$1" <<'EOF'
import json, time, urllib.request, sys, statistics
variant = sys.argv[1]
text = open('/home/drewrechis/404-engine/depth_prompt.txt').read()
task = "\n\n---\nUsing none of the text above, write a 300-word original story about the sea.\n"
runs, ptok = [], 0
for i in range(3):
    body = {"messages":[{"role":"user","content":text+task}],"max_tokens":384,"temperature":0}
    req = urllib.request.Request("http://127.0.0.1:8082/v1/chat/completions",
        data=json.dumps(body).encode(), headers={"Content-Type":"application/json"})
    try:
        d = json.load(urllib.request.urlopen(req, timeout=900))
        pps = d.get("timings", {}).get("predicted_per_second")
        ptok = d.get("usage",{}).get("prompt_tokens",0)
        if pps: runs.append(round(float(pps),1))
    except Exception as e:
        print("run err:", e, file=sys.stderr)
    time.sleep(1)
med = round(statistics.median(runs),1) if runs else None
print(json.dumps({"variant":variant,"runs":runs,"median":med,"prompt_tokens":ptok}))
EOF
}

VARIANTS=('V0-baseline:{}' 'V1-SELR1:{"Q4E_SELR":"1"}' 'V2-SELDEEP4096:{"Q4E_SEL_DEEP":"4096"}' 'V7-selfast:{"Q4E_ON_ADD":"selfast","Q4E_SEL_DEEP":"2048","Q4E_SEL_BOUND":"0"}')

for W in 1 2 3; do
  # rotate order each window to cancel drift/thermal effects
  case $W in
    1) ORDER=(0 1 2 3);;
    2) ORDER=(1 2 3 0);;
    3) ORDER=(2 3 0 1);;
  esac
  for idx in "${ORDER[@]}"; do
    entry=${VARIANTS[$idx]}
    name=${entry%%:*}; ov=${entry#*:}
    log "W$W $name"
    set_env "$ov"
    systemctl --user restart "$UNIT"
    code=000
    for i in $(seq 1 48); do
      code=$(curl -s -o /dev/null -m 3 -w '%{http_code}' "http://127.0.0.1:$PORT/v1/models" || true)
      [ "$code" = 200 ] && break; sleep 5
    done
    if [ "$code" != 200 ]; then
      log "W$W $name DOWN — skip"
      echo "{\"window\":$W,\"variant\":\"$name\",\"status\":\"down\"}" >> "$RES"
      continue
    fi
    out=$(run3 "$name")
    echo "{\"window\":$W,\"variant\":\"$name\",\"status\":\"ok\",\"result\":$out}" >> "$RES"
    log "W$W $name -> $out"
  done
done

# decide
python3 - <<'EOF' > /home/drewrechis/404-engine/depth-confirm-decision.json
import json, statistics
rows = [json.loads(l) for l in open('/home/drewrechis/404-engine/depth-confirm-20261231.jsonl')]
ok = [r for r in rows if r.get('status')=='ok' and r.get('result',{}).get('median')]
by = {}
for r in ok: by.setdefault(r['variant'], []).append(r['result']['median'])
base = statistics.median(by['V0-baseline']) if 'V0-baseline' in by else None
out = {"baseline_median": base, "per_variant_medians": {k: statistics.median(v) for k,v in by.items()},
       "windows": {k: v for k,v in by.items()}, "adopt": None}
if base:
    candidates = []
    for v, meds in by.items():
        if v == 'V0-baseline': continue
        m = statistics.median(meds)
        wins = sum(1 for x in meds if x > base)
        gain = (m-base)/base*100
        out.setdefault('gains', {})[v] = {"median": m, "gain_pct": round(gain,1), "window_wins": f"{wins}/{len(meds)}"}
        if gain >= 3.0 and wins >= 2:
            candidates.append((m, v))
    if candidates:
        candidates.sort(reverse=True)  # adopt the BEST confirmed candidate, not first-in-dict
        m, v = candidates[0]
        out['adopt'] = v
        out['adopt_env'] = {"V1-SELR1": json.dumps({"Q4E_SELR":"1"}),
                            "V2-SELDEEP4096": json.dumps({"Q4E_SEL_DEEP":"4096"}),
                            "V7-selfast": json.dumps({"Q4E_ON_ADD":"selfast","Q4E_SEL_DEEP":"2048","Q4E_SEL_BOUND":"0"})}[v]
print(json.dumps(out, indent=1))
EOF
cat /home/drewrechis/404-engine/depth-confirm-decision.json | tee -a "$LOG"

ADOPT=$(python3 -c "import json;d=json.load(open('/home/drewrechis/404-engine/depth-confirm-decision.json'));print(d.get('adopt') or '')")
AENV=$(python3 -c "import json;d=json.load(open('/home/drewrechis/404-engine/depth-confirm-decision.json'));print(d.get('adopt_env') or '{}')")
if [ -n "$ADOPT" ]; then
  log "ADOPTING $ADOPT env=$AENV"
  cp -f "$QD/profile.json.depth-confirm-ORIG" "$QD/profile.json"
  python3 - "$AENV" "$BASE_ON" <<'EOF'
import json, sys
ov = json.loads(sys.argv[1]); base_on = sys.argv[2]
p = json.load(open('/home/drewrechis/q4e-data/profile.json'))
env = p.setdefault('env', {}); env['Q4E_ON'] = base_on
for k, v in ov.items():
    if k == 'Q4E_ON_ADD': env['Q4E_ON'] = base_on + ',' + v
    else: env[k] = v
json.dump(p, open('/home/drewrechis/q4e-data/profile.json','w'), indent=2)
EOF
  systemctl --user restart "$UNIT"
  code=000
  for i in $(seq 1 48); do
    code=$(curl -s -o /dev/null -m 3 -w '%{http_code}' "http://127.0.0.1:$PORT/v1/models" || true)
    [ "$code" = 200 ] && break; sleep 5
  done
  if [ "$code" = 200 ]; then log "ADOPTED and verified :$PORT=200"
  else log "ADOPT FAILED — reverting"; cp -f "$QD/profile.json.depth-confirm-ORIG" "$QD/profile.json"; systemctl --user restart "$UNIT"; fi
else
  log "NO ADOPTION — baseline stays"
fi
# Profile is now in its FINAL intended state (adopted / reverted / untouched baseline).
# The EXIT trap must NOT clobber it — volta_bench.sh had this SKIP_RESTORE guard, it was
# dropped here and the 05:23 trap wiped a verified adoption (found + re-adopted same night).
SKIP_RESTORE=1

# verdicts -> BENCH-LOG.md
python3 - <<'EOF'
import json
d = json.load(open('/home/drewrechis/404-engine/depth-confirm-decision.json'))
first = {}
for l in open('/home/drewrechis/404-engine/depth-bench-20261231.jsonl'):
    r = json.loads(l); first[r['variant']] = r['result']['mean']
lines = ["| 2026-12-31 | first pass (2 runs, 59,590 ctx) | " + " / ".join(f"{k} {v}" for k,v in first.items()) + " | V7-selfast +6.9% candidate |",
         "| 2026-12-31 | confirmation (median-of-3 x 3 windows, order-rotated) | " +
         " / ".join(f"{k} {v}" for k,v in d.get('per_variant_medians',{}).items()) +
         f" | adopt={d.get('adopt')} |"]
tbl = "\n".join(lines)
p = '/home/drewrechis/404-engine/BENCH-LOG.md'
s = open(p).read()
s += ("\n\n## Confirmation pass (interleaved median-of-3, 3 rotated windows)\n\n" + tbl +
      f"\n\nConfirmation decision: {json.dumps(d)}\n")
open(p,'w').write(s)
print('BENCH-LOG updated')
EOF

cd "$HERE" && git add BENCH-LOG.md depth-confirm-20261231.jsonl depth-confirm.log depth-confirm-decision.json depth-bench-20261231.jsonl depth-decision.json fix_depth_record.py 2>/dev/null
git commit -m "bench: depth-lever confirmation pass — interleaved median-of-3, 3 rotated windows" -m "Fixes first-pass JSONL escaping bug (decision parser had crashed on unescaped env quotes; no adoption had occurred). Verdicts in BENCH-LOG.md depth table." 2>&1 | tail -1
git push mine main 2>&1 | tail -1

$SMS "Depth-lever confirmation done. $(python3 -c "import json;d=json.load(open('/home/drewrechis/404-engine/depth-confirm-decision.json'));print('ADOPTED '+d['adopt'] if d.get('adopt') else 'No adoption - baseline stays')"). Details: BENCH-LOG.md + vault." || log "sms failed"
log "confirmation bench complete"