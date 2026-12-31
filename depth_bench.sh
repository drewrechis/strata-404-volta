#!/usr/bin/env bash
# Depth-lever bench 2026-12-31 — DEPTH.md switches, isolation order per collective.
# Production pair 42+43, engine :8082. Long prompt (~55K tokens, past 38,872-pos card
# cache into host KV tier). Server-side predicted_per_second, 2 runs per variant, temp 0.
# Self-restoring trap; auto-adopts single best lever if >=3% over baseline; commits BENCH-LOG.
set -u
HERE=/home/drewrechis/404-engine
QD=/home/drewrechis/q4e-data
RES=$HERE/depth-bench-20261231.jsonl
LOG=$HERE/depth-bench.log
PROMPT=$HERE/depth_prompt.txt
UNIT=qwen4-8082.service
PORT=8082
SMS="env SMS_DEVICE=R5CY80BWR1N /home/drewrechis/phone/sms_send.sh 859-612-2071"
BASE_ON="qhead,rec,att1,joint,gdns,leap,leapflow@1-5,mix5,moez,solo,ehw,khead,dhead,kdense,kple,i2f@2-8,routerw,ehtwo,couple"

log() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; }
restore() {
  if [ "${SKIP_RESTORE:-0}" = 1 ]; then log "SKIP_RESTORE — prod untouched"; return 0; fi
  log "RESTORE original profile"
  [ -f "$QD/profile.json.depth-bench-ORIG" ] && cp -f "$QD/profile.json.depth-bench-ORIG" "$QD/profile.json"
  systemctl --user restart "$UNIT" || true
  local code=000
  for i in $(seq 1 60); do
    code=$(curl -s -o /dev/null -m 3 -w '%{http_code}' "http://127.0.0.1:$PORT/v1/models" || true)
    [ "$code" = 200 ] && break; sleep 5
  done
  log "RESTORE done :$PORT=$code"
  [ "$code" != 200 ] && $SMS "Depth bench WARNING: :8082 not back. Check qwen4-8082." || true
}
trap restore EXIT

: > "$RES"; : > "$LOG"
log "depth bench start"
cp "$QD/profile.json" "$QD/profile.json.depth-bench-ORIG"

# ---- 1. build diverse long prompt (~55K tokens; target 220-260KB of shuffled real text)
python3 - <<'EOF'
import glob, random, os
random.seed(404)
files = []
for pat in ('/usr/lib/python3.*/this.py','/usr/lib/python3.*/__hello__.py','/usr/share/doc/*/copyright',
            '/usr/share/common-licenses/*','/usr/lib/python3*/encodings/*.py'):
    files += [f for f in glob.glob(pat) if os.path.getsize(f) > 200]
lines = []
for f in files[:400]:
    try:
        for ln in open(f, errors='ignore'):
            ln = ln.strip()
            if len(ln) > 40: lines.append(ln)
    except Exception: pass
random.shuffle(lines)
out, size = [], 0
i = 0
while size < 240000 and lines:
    ln = lines[i % len(lines)]; i += 1
    out.append(ln); size += len(ln) + 1
open('/home/drewrechis/404-engine/depth_prompt.txt','w').write('\n'.join(out))
print('prompt bytes:', size, 'lines:', len(out))
EOF
log "prompt built: $(wc -c < $PROMPT) bytes"

# ---- 2. calibrate token count against live engine, adjust slice to 45-65K tokens
TOK=$(python3 - <<'EOF'
import json, urllib.request
text = open('/home/drewrechis/404-engine/depth_prompt.txt').read()
body = {"messages":[{"role":"user","content":text[:200000]+"\nWrite one word."}],"max_tokens":1,"temperature":0}
req = urllib.request.Request("http://127.0.0.1:8082/v1/chat/completions", data=json.dumps(body).encode(), headers={"Content-Type":"application/json"})
try:
    d = json.load(urllib.request.urlopen(req, timeout=600))
    print(d.get("usage",{}).get("prompt_tokens",0))
except Exception as e:
    print(0); print("calib err:", e)
EOF
)
log "prompt_tokens ~ $TOK"
if [ "${TOK:-0}" -lt 45000 ] || [ "${TOK:-0}" -gt 65000 ]; then
  # crude rescale: chars/token ratio
  python3 - "$TOK" <<'EOF'
import sys
tok = int(sys.argv[1])
text = open('/home/drewrechis/404-engine/depth_prompt.txt').read()
if tok > 0:
    target_chars = int(len(text) * 55000 / tok)
    open('/home/drewrechis/404-engine/depth_prompt.txt','w').write(text[:max(50000,target_chars)])
    print('rescaled to', max(50000,target_chars), 'chars')
EOF
fi

# ---- 3. bench helpers
set_env() {  # $1=json dict of env overrides; ALWAYS starts from the pristine backup
  cp -f "$QD/profile.json.depth-bench-ORIG" "$QD/profile.json"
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

depth_bench() {  # prints json {runs:[...], mean:.., prompt_tokens:..}
  python3 - <<'EOF'
import json, time, urllib.request, sys
text = open('/home/drewrechis/404-engine/depth_prompt.txt').read()
task = "\n\n---\nUsing none of the text above, write a 300-word original story about the sea.\n"
runs = []; ptok = 0
for i in range(2):
    body = {"messages":[{"role":"user","content":text+task}],"max_tokens":384,"temperature":0}
    req = urllib.request.Request("http://127.0.0.1:8082/v1/chat/completions",
        data=json.dumps(body).encode(), headers={"Content-Type":"application/json"})
    t0 = time.time()
    try:
        d = json.load(urllib.request.urlopen(req, timeout=900))
        tt = d.get("timings", {})
        pps = tt.get("predicted_per_second")
        ptok = d.get("usage",{}).get("prompt_tokens",0)
        if pps: runs.append(round(float(pps),1))
        else:
            n = d["choices"][0]["message"].get("content","")
            runs.append(round(len(n.split())*4/(time.time()-t0),1) if n else None)
    except Exception as e:
        runs.append(None); print("depth bench err:", e, file=sys.stderr); break
    time.sleep(1)
ok = [x for x in runs if x]
print(json.dumps({"runs":runs,"mean":round(sum(ok)/len(ok),1) if ok else None,"prompt_tokens":ptok}))
EOF
}

run_variant() {  # $1=name $2=env-json
  local name=$1 ov=$2 code=000
  log "VARIANT $name env=$ov"
  set_env "$ov"
  systemctl --user restart "$UNIT"
  for i in $(seq 1 48); do
    code=$(curl -s -o /dev/null -m 3 -w '%{http_code}' "http://127.0.0.1:$PORT/v1/models" || true)
    [ "$code" = 200 ] && break; sleep 5
  done
  if [ "$code" != 200 ]; then
    log "VARIANT $name DOWN ($code) — skip"
    echo "{\"variant\":\"$name\",\"env\":\"$ov\",\"status\":\"down\"}" >> "$RES"
    return 1
  fi
  local out; out=$(depth_bench)
  echo "{\"variant\":\"$name\",\"env\":\"$ov\",\"status\":\"ok\",\"result\":$out}" >> "$RES"
  log "VARIANT $name result: $out"
}

# ---- 4. variants, isolation order per collective
run_variant V0-baseline        '{}'
run_variant V1-SELR1           '{"Q4E_SELR":"1"}'
run_variant V2-SELDEEP4096     '{"Q4E_SEL_DEEP":"4096"}'
run_variant V3-SELDEEP65536    '{"Q4E_SEL_DEEP":"65536"}'
run_variant V4-IDXGRID224      '{"Q4E_IDX_GRID":"224"}'
run_variant V5-idxpar          '{"Q4E_ON_ADD":"idxpar"}'
run_variant V6-scorep          '{"Q4E_ON_ADD":"scorep"}'
run_variant V7-selfast         '{"Q4E_ON_ADD":"selfast","Q4E_SEL_DEEP":"2048","Q4E_SEL_BOUND":"0"}'
run_variant V8-kvrows          '{"Q4E_ON_ADD":"kvrows"}'

# ---- 5. decide: adopt best if >=3% over baseline and healthy; write verdicts; commit+push
python3 - <<'EOF' > /home/drewrechis/404-engine/depth-decision.json
import json
rows = [json.loads(l) for l in open('/home/drewrechis/404-engine/depth-bench-20261231.jsonl')]
ok = [r for r in rows if r.get('status')=='ok' and r.get('result',{}).get('mean')]
base = next((r['result']['mean'] for r in ok if r['variant']=='V0-baseline'), None)
out = {"adopt": None, "reason": "no results"}
if ok and base:
    best = max(ok, key=lambda r: r['result']['mean'])
    gain = (best['result']['mean']-base)/base*100
    out = {"baseline": base, "best": best['variant'], "best_mean": best['result']['mean'],
           "best_env": best['env'], "gain_pct": round(gain,1),
           "all": {r['variant']: r['result']['mean'] for r in ok},
           "adopt": best['variant'] if (best['variant'] != 'V0-baseline' and gain >= 3.0) else None}
print(json.dumps(out))
EOF
cat /home/drewrechis/404-engine/depth-decision.json | tee -a "$LOG"

# adopt winner if any (write its env onto pristine profile, restart, verify)
ADOPT=$(python3 -c "import json;d=json.load(open('/home/drewrechis/404-engine/depth-decision.json'));print(d.get('adopt') or '')")
if [ -n "$ADOPT" ]; then
  log "ADOPTING $ADOPT"
  AENV=$(python3 -c "import json;d=json.load(open('/home/drewrechis/404-engine/depth-decision.json'));print(d['best_env'])")
  cp -f "$QD/profile.json.depth-bench-ORIG" "$QD/profile.json"
  python3 - "$AENV" "$BASE_ON" <<'EOF'
import json, sys
ov = json.loads(sys.argv[1]); base_on = sys.argv[2]
p = json.load(open('/home/drewrechis/q4e-data/profile.json'))
env = p.setdefault('env', {}); env['Q4E_ON'] = base_on
for k, v in ov.items():
    env['Q4E_ON'] = base_on + ',' + v if k == 'Q4E_ON_ADD' else env.get(k)
    if k != 'Q4E_ON_ADD': env[k] = v
json.dump(p, open('/home/drewrechis/q4e-data/profile.json','w'), indent=2)
EOF
  systemctl --user restart "$UNIT"
  code=000
  for i in $(seq 1 48); do
    code=$(curl -s -o /dev/null -m 3 -w '%{http_code}' "http://127.0.0.1:$PORT/v1/models" || true)
    [ "$code" = 200 ] && break; sleep 5
  done
  if [ "$code" = 200 ]; then log "ADOPTED, :$PORT=200"
  else log "ADOPT FAILED to come up — reverting to baseline profile"; cp -f "$QD/profile.json.depth-bench-ORIG" "$QD/profile.json"; systemctl --user restart "$UNIT"; fi
fi

# verdicts into BENCH-LOG.md
python3 - <<'EOF'
import json
d = json.load(open('/home/drewrechis/404-engine/depth-decision.json'))
rows = [json.loads(l) for l in open('/home/drewrechis/404-engine/depth-bench-20261231.jsonl')]
base = d.get('baseline')
lines = []
for r in rows:
    if r.get('status')=='ok':
        m = r['result']['mean']; pt = r['result'].get('prompt_tokens',0)
        g = f"{(m-base)/base*100:+.1f}%" if base and m else "?"
        v = 'KEEP (adopted)' if r['variant']==d.get('adopt') else ('baseline' if r['variant']=='V0-baseline' else 'REJECT (<3%)')
        lines.append(f"| 2026-12-31 | {r['variant']} `{r['env']}` | {m} tok/s @ {pt} ctx ({g}) | {v} |")
    else:
        lines.append(f"| 2026-12-31 | {r['variant']} | engine did not come up | REJECT (down) |")
tbl = '\n'.join(lines)
p = '/home/drewrechis/404-engine/BENCH-LOG.md'
s = open(p).read()
s = s.replace('| _pending_ | | | |', tbl)
s += f"\n\nDepth-bench decision: baseline {base} tok/s; adopt={d.get('adopt')}; gain={d.get('gain_pct')}%; all={d.get('all')}\n"
open(p,'w').write(s)
print('BENCH-LOG updated')
EOF

cd "$HERE" && git add BENCH-LOG.md depth_bench.sh depth-bench-20261231.jsonl depth-bench.log depth-decision.json 2>/dev/null
git commit -m "bench: DEPTH.md deep-context levers on 2xV100 (~55K ctx) — verdicts per collective pull-order" -m "See BENCH-LOG.md depth table + depth-decision.json. Runner: depth_bench.sh (self-restoring, isolation order SELR/SEL_DEEP/IDX_GRID/idxpar/scorep/selfast/kvrows)." 2>&1 | tail -1
git push mine main 2>&1 | tail -1

# ---- 6. summary + vault + BENCH-LOG table + sms
python3 - <<'EOF' > /home/drewrechis/404-engine/depth-summary.txt
import json
rows = [json.loads(l) for l in open('/home/drewrechis/404-engine/depth-bench-20261231.jsonl')]
base = next((r['result']['mean'] for r in rows if r.get('variant')=='V0-baseline' and r.get('status')=='ok'), None)
lines = []
for r in rows:
    if r.get('status')=='ok':
        m = r['result']['mean']; pt = r['result'].get('prompt_tokens',0)
        g = f"{(m-base)/base*100:+.1f}%" if base and m else "?"
        lines.append(f"| 2026-12-31 | {r['variant']} ({r['env']}) | {m} tok/s @ {pt} ctx ({g}) | see verdict |")
    else:
        lines.append(f"| 2026-12-31 | {r['variant']} | engine did not come up | REJECT (down) |")
print('\n'.join(lines))
EOF
log "summary rows written"

$SMS "Depth-lever bench done (9 variants, ~55K ctx). Results in BENCH-LOG.md + vault. Will report verdict." || log "sms failed"
log "depth bench complete"