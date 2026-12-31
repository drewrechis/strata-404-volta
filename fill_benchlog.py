
import json
rows = [
 ("V0-baseline","{}",219.1),("V1-SELR1",'{"Q4E_SELR":"1"}',226.6),
 ("V2-SELDEEP4096",'{"Q4E_SEL_DEEP":"4096"}',230.1),("V3-SELDEEP65536",'{"Q4E_SEL_DEEP":"65536"}',214.9),
 ("V4-IDXGRID224",'{"Q4E_IDX_GRID":"224"}',222.0),("V5-idxpar",'{"Q4E_ON_ADD":"idxpar"}',218.9),
 ("V6-scorep",'{"Q4E_ON_ADD":"scorep"}',218.6),("V7-selfast",'{"Q4E_ON_ADD":"selfast","Q4E_SEL_DEEP":"2048","Q4E_SEL_BOUND":"0"}',234.2),
 ("V8-kvrows",'{"Q4E_ON_ADD":"kvrows"}',218.4),
]
base=219.1
lines=[]
for n,e,m in rows:
    g=(m-base)/base*100
    v="baseline" if n=="V0-baseline" else ("CANDIDATE +%.1f%% (pending confirm)"%g if g>=3.0 else "REJECT (<3%%)"%() if False else ("REJECT (%+.1f%%)"%g))
    lines.append("| 2026-12-31 | %s `%s` | %.1f tok/s @ 59,590 ctx (%+.1f%%) | %s |"%(n,e,m,g,v))
tbl="\n".join(lines)
p="/home/drewrechis/404-engine/BENCH-LOG.md"
s=open(p).read()
s=s.replace("| _pending_ | | | |", tbl)
s+="\n\n> First pass = 2 runs/variant, temp 0, server-side predicted_per_second. Confound: run-2 always faster (prefix-cache warming), so >=3% candidates (V1 +3.4, V2 +5.0, V7 +6.9) need the interleaved median-of-3 confirmation pass before adoption. Runner: depth_confirm.sh.\n"
open(p,"w").write(s)
print("BENCH-LOG filled")
