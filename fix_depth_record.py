import json
rows = [
 ("V0-baseline", "{}", [218.8,219.3], 59590),
 ("V1-SELR1", json.dumps({"Q4E_SELR":"1"}), [226.7,226.6], 59590),
 ("V2-SELDEEP4096", json.dumps({"Q4E_SEL_DEEP":"4096"}), [224.0,236.2], 59590),
 ("V3-SELDEEP65536", json.dumps({"Q4E_SEL_DEEP":"65536"}), [204.5,225.3], 59590),
 ("V4-IDXGRID224", json.dumps({"Q4E_IDX_GRID":"224"}), [219.2,224.8], 59590),
 ("V5-idxpar", json.dumps({"Q4E_ON_ADD":"idxpar"}), [212.8,225.1], 59590),
 ("V6-scorep", json.dumps({"Q4E_ON_ADD":"scorep"}), [216.1,221.2], 59590),
 ("V7-selfast", json.dumps({"Q4E_ON_ADD":"selfast","Q4E_SEL_DEEP":"2048","Q4E_SEL_BOUND":"0"}), [228.7,239.8], 59590),
 ("V8-kvrows", json.dumps({"Q4E_ON_ADD":"kvrows"}), [213.4,223.4], 59590),
]
with open('/home/drewrechis/404-engine/depth-bench-20261231.jsonl','w') as f:
    for name, env, runs, pt in rows:
        f.write(json.dumps({"variant":name,"env":env,"status":"ok","result":{"runs":runs,"mean":round(sum(runs)/len(runs),1),"prompt_tokens":pt}})+"\n")
base = 219.1
best_env = json.dumps({"Q4E_ON_ADD":"selfast","Q4E_SEL_DEEP":"2048","Q4E_SEL_BOUND":"0"})
dec = {"pass":"first","baseline":base,"best":"V7-selfast","best_mean":234.2,
       "best_env":best_env,"gain_pct":round((234.2-base)/base*100,1),
       "all":{n:round(sum(r)/len(r),1) for n,_,r,_ in rows},
       "adopt":None,
       "note":"first pass; V7 +6.9% pending interleaved 3-run confirmation (prefix-cache warming confound: run2 always faster)"}
json.dump(dec, open('/home/drewrechis/404-engine/depth-decision.json','w'), indent=1)
print("jsonl+decision fixed")
for l in open('/home/drewrechis/404-engine/depth-bench-20261231.jsonl'):
    json.loads(l)
print("JSONL VALID")