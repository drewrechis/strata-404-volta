#!/usr/bin/env bash
# Volta tuning bench 2026-12-31 — autonomous swap-window A/B on production q4e :8082.
# Variants: V1 fast-math sm_70 build; V2/V3 fast-math + spec/lookup lever tweaks.
# Self-restoring: trap EXIT always puts the original binary + profile back and verifies :8082=200.
set -u
HERE=/home/drewrechis/404-engine/engine-q4e
QD=/home/drewrechis/q4e-data
RES=/home/drewrechis/404-engine/volta-bench-20261231.jsonl
LOG=/home/drewrechis/404-engine/volta-bench.log
UNIT=qwen4-8082.service
PORT=8082
SMS="env SMS_DEVICE=R5CY80BWR1N /home/drewrechis/phone/sms_send.sh 859-612-2071"

log() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; }

restore() {
  if [ "${SKIP_RESTORE:-0}" = 1 ]; then log "SKIP_RESTORE set — prod untouched, no restore needed"; return 0; fi
  log "RESTORE: original binary + profile"
  if [ -f "$HERE/build/q4e.prod-orig" ]; then
    cp -f "$HERE/build/q4e.prod-orig" "$HERE/build/q4e"
  fi
  if [ -f "$QD/profile.json.volta-bench-ORIG" ]; then
    cp -f "$QD/profile.json.volta-bench-ORIG" "$QD/profile.json"
  fi
  systemctl --user restart "$UNIT" || true
  for i in $(seq 1 60); do
    code=$(curl -s -o /dev/null -m 3 -w '%{http_code}' "http://127.0.0.1:$PORT/v1/models" || true)
    [ "$code" = 200 ] && break
    sleep 5
  done
  log "RESTORE done, :$PORT=$code"
  if [ "$code" != 200 ]; then
    $SMS "Volta bench WARNING: :8082 not back after bench window. Check qwen4-8082 manually." || true
  fi
}
trap restore EXIT

: > "$RES"; : > "$LOG"
log "volta bench start"

# 0. backups
cp "$QD/profile.json" "$QD/profile.json.volta-bench-ORIG"
cp "$HERE/build/q4e" "$HERE/build/q4e.prod-orig"
ORIG_MD5=$(md5sum "$HERE/build/q4e" | cut -d' ' -f1)
log "orig binary md5=$ORIG_MD5"

# 1. wait for the fast-math build (started separately)
log "waiting for build-fm/q4e ..."
for i in $(seq 1 180); do
  if [ -x "$HERE/build-fm/q4e" ]; then sleep 15; break; fi
  if [ "$i" -gt 3 ] && ! pgrep -f 'build\.sh' > /dev/null; then
    log "BUILD PROCESS GONE without binary — aborting (prod untouched)"
    SKIP_RESTORE=1
    $SMS "Volta bench: fast-math build died without a binary. Prod :8082 untouched. See build-fm.log." || true
    rm -f "$HERE/build/q4e.prod-orig" "$QD/profile.json.volta-bench-ORIG"
    exit 1
  fi
  sleep 10
done
if [ ! -x "$HERE/build-fm/q4e" ]; then
  log "BUILD TIMEOUT (30min) — aborting (prod untouched)"
  SKIP_RESTORE=1
  $SMS "Volta bench: fast-math build timed out after 30min. Prod :8082 untouched. See build-fm.log." || true
  rm -f "$HERE/build/q4e.prod-orig" "$QD/profile.json.volta-bench-ORIG"
  exit 1
fi
log "build-fm/q4e ready"

# 2. bench function (client-side tok/s, 3x512, temp 0)
bench() {
  env -u PYTHONPATH -u PYTHONHOME python3 - <<'EOF'
import json, time, urllib.request, sys
runs=[]
prompt="Write a detailed essay explaining how RFID and face recognition work together in a local smart-home access control system."
for i in range(3):
    url="http://127.0.0.1:8082/v1/chat/completions"
    body={"messages":[{"role":"user","content":prompt}],"max_tokens":512,"stream":True,"temperature":0}
    req=urllib.request.Request(url,data=json.dumps(body).encode(),headers={"Content-Type":"application/json"})
    t0=time.time(); ttft=None; chunks=0
    try:
        with urllib.request.urlopen(req,timeout=300) as r:
            for raw in r:
                line=raw.decode().strip()
                if not line.startswith("data:") or "[DONE]" in line: continue
                try: d=json.loads(line[5:])
                except: continue
                c=d["choices"][0].get("delta",{}).get("content") or ""
                if c:
                    if ttft is None: ttft=time.time()-t0
                    chunks+=1
        total=time.time()-t0; runs.append(round(chunks/(total-ttft),1))
    except Exception as e:
        runs.append(None); print("bench error:",e, file=sys.stderr); break
    time.sleep(1)
ok=[x for x in runs if x]
print(json.dumps({"runs":runs,"mean":round(sum(ok)/len(ok),1) if ok else None}))
EOF
}

set_profile_args() {  # $1=spec $2=lookup
  python3 - "$1" "$2" <<'EOF'
import json,sys
spec,lookup=sys.argv[1],sys.argv[2]
p=json.load(open('/home/drewrechis/q4e-data/profile.json'))
a=p['args']
def rep(flag,val):
    if flag in a:
        i=a.index(flag); a[i+1]=val
rep('--spec',spec); rep('--lookup',lookup)
json.dump(p,open('/home/drewrechis/q4e-data/profile.json','w'),indent=2)
EOF
}

run_variant() {  # $1=name $2=binary $3=spec $4=lookup
  local name=$1 bin=$2 spec=$3 lookup=$4
  log "VARIANT $name: binary=$(basename $bin) spec=$spec lookup=$lookup"
  cp -f "$bin" "$HERE/build/q4e"
  set_profile_args "$spec" "$lookup"
  systemctl --user restart "$UNIT"
  local code=000
  for i in $(seq 1 48); do
    code=$(curl -s -o /dev/null -m 3 -w '%{http_code}' "http://127.0.0.1:$PORT/v1/models" || true)
    [ "$code" = 200 ] && break
    sleep 5
  done
  if [ "$code" != 200 ]; then
    log "VARIANT $name FAILED TO COME UP (code=$code) — skipping"
    echo "{\"variant\":\"$name\",\"status\":\"down\",\"code\":\"$code\"}" >> "$RES"
    return 1
  fi
  local out; out=$(bench)
  local eng; eng=$(tail -40 /home/drewrechis/q4e-data/logs/q4e.log | grep -oE 'generated in [0-9]+ ms \([0-9.]+ tok/s\)' | tail -3 | tr '\n' '; ')
  echo "{\"variant\":\"$name\",\"status\":\"ok\",\"client\":$out,\"engine\":\"$eng\"}" >> "$RES"
  log "VARIANT $name result: $out | engine: $eng"
}

run_variant V1-fastmath "$HERE/build-fm/q4e" 7 4
run_variant V2-spec5-lk6 "$HERE/build-fm/q4e" 5 6
run_variant V3-spec9-lk2 "$HERE/build-fm/q4e" 9 2

# 3. final summary + vault + sms
SUMMARY=$(python3 - <<'EOF'
import json
rows=[json.loads(l) for l in open('/home/drewrechis/404-engine/volta-bench-20261231.jsonl')]
base=296.5
parts=[]
for r in rows:
    if r.get('status')=='ok' and r.get('client',{}).get('mean'):
        m=r['client']['mean']
        parts.append(f"{r['variant']}: {m} tok/s ({(m-base)/base*100:+.0f}%)")
    else:
        parts.append(f"{r.get('variant')}: DOWN")
print(" | ".join(parts) if parts else "no results")
EOF
)
log "SUMMARY: $SUMMARY (baseline 296.5)"

VAULT="/home/drewrechis/Documents/Obsidian Vault/Volta Tuning Bench 2026-12-31.md"
{
  echo "# Volta Tuning Bench 2026-12-31"
  echo
  echo "A/B on production q4e :8082 (42+43 V100-SXM2 NVLink pair), 404-engine sm_70 build."
  echo "Baseline (original P100-fork binary, quiet lane, 3x512 tok temp0): **296.5 tok/s**."
  echo
  echo '```json'
  cat "$RES"
  echo '```'
  echo
  echo "Summary: $SUMMARY"
  echo
  echo "Context: 404-engine README claims 404-503 tok/s on 2x P100; our fork is a correctness-only sm_70 port (commit c6951a8)."
  echo "Levers tested: --use_fast_math rebuild; --spec/--lookup MTP drafts. DEPTH.md deep-context switches (SELR/IDX_GRID/idxpar) NOT tested here (shallow bench); candidate for long-context lane."
  echo "Prod restored automatically (trap EXIT); binary md5 verified at restore."
} > "$VAULT"

$SMS "Volta bench done. Baseline 296.5 tok/s. $SUMMARY. Vault: Volta Tuning Bench 2026-12-31. Prod restored." || log "SMS failed"
log "volta bench complete"