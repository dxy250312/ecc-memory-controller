"""Independently validate both measured schedulers; never select only wins."""
from pathlib import Path
from collections import defaultdict
import csv, json, math, hashlib, sys

ROOT=Path(__file__).resolve().parents[1]
if not (ROOT/'evidence').is_dir():ROOT=ROOT/'outputs/ecc_memory_controller'
E=ROOT/'evidence'
OUT=E/'v3'
OUT.mkdir(exist_ok=True)

def read(name):
    with (E/name).open(encoding='utf-8-sig',newline='') as f: rows=list(csv.DictReader(f))
    assert rows and all(None not in r and None not in r.values() for r in rows),name
    return rows

def num(row,key):return float(row[key]) if '.' in row[key] else int(row[key])

def validate(prefix):
    table=read(prefix+'scrub_benchmark.csv')
    hist=read(prefix+'scrub_latency_histogram.csv')
    scans=read(prefix+'scrub_rounds.csv')
    faults=read(prefix+'scrub_fault_accumulation.csv')
    trace=read(prefix+'scrub_input_trace.csv')
    assert len(table)==8*19 and len(faults)==384
    index={(int(r['load']),int(r['case'])):r for r in table}
    assert len(index)==len(table)
    h=defaultdict(list); rounds=defaultdict(list); inputs=defaultdict(list)
    for r in hist:h[(int(r['load']),int(r['case']))].append((int(r['completed_latency_cycles']),int(r['count'])))
    for r in scans:rounds[(int(r['load']),int(r['case']))].append(r)
    for r in trace:inputs[int(r['load'])].append(r)
    for key,r in index.items():
        arrived,accepted,completed=[int(r[k]) for k in ['arrived','accepted','completed']]
        assert 0<=completed<=accepted<=arrived
        assert arrived-completed==int(r['unfinished'])
        assert arrived-accepted==int(r['not_accepted'])
        assert len(inputs[key[0]])==arrived
        assert math.isclose(1000*completed/int(r['window_cycles']),float(r['completed_per_1000_cycles']),abs_tol=1e-6)
        distribution=sorted(h[key]); n=sum(c for _,c in distribution)
        assert n==completed
        mean=sum(v*c for v,c in distribution)/n
        assert math.isclose(mean,float(r['mean_completed_latency']),abs_tol=1e-6)
        count=0;p99=-1
        for value,amount in distribution:
            count+=amount
            if p99<0 and count*100>=n*99:p99=value
        assert p99==int(r['p99_completed_latency'])
        assert len(rounds[key])==int(r['complete_rounds'])
        start=0;maximum=0;misses=0
        for s in rounds[key]:
            assert int(s['start_cycle'])==start
            duration=int(s['end_cycle'])-start
            assert duration==int(s['duration_cycles'])
            start=int(s['end_cycle']);maximum=max(maximum,duration)
            misses+=duration>int(r['budget'])
        assert maximum==int(r['max_complete_round_cycles'])
        assert misses==int(r['completed_round_deadline_misses'])
        assert int(r['scrub_completions'])//256==len(rounds[key])
        assert int(r['window_cycles'])-start==int(r['incomplete_round_age'])
        assert (int(r['max_observed_revisit_cycles'])==-1)==(int(r['paired_visits'])==0)
    for load in range(8):
        assert len({index[load,c]['sequence_fingerprint'] for c in range(19)})==1
        assert len({index[load,c]['arrived'] for c in range(19)})==1
    for f in faults:
        assert (int(f['first_repaired_before_second'])+int(f['ue_immediately_after_second']))==1
        assert int(f['ce_immediately_after_second'])==int(f['first_repaired_before_second'])
    return index,faults,trace

old,old_faults,old_trace=validate('reference_')
new_prefix='guarded_' if '--guarded' in sys.argv else 'checkpoint_' if '--checkpoint' in sys.argv else 'slack_'
new,new_faults,new_trace=validate(new_prefix)
assert old_trace==new_trace,'Policies did not receive identical immutable input traces'
ignore={'progress_urgent_cycles'}
for key,r in old.items():
    s=new[key]
    assert r['sequence_fingerprint']==s['sequence_fingerprint']
    if int(r['mode'])!=3 or r['feedback']=='0':
        assert {k:v for k,v in r.items() if k not in ignore}=={k:v for k,v in s.items() if k not in ignore},key

# The preserved V2 measurements must also remain reproducible after the refactor.
v2={(int(r['load']),int(r['case'])):r for r in read('scrub_benchmark.csv')}
assert len(v2)==64
for key,r in v2.items():assert r==old[key],('V2 reference changed',key)

metrics=['completed','completed_per_1000_cycles','mean_completed_latency','p99_completed_latency',
         'unfinished','oldest_unfinished_age','complete_rounds','max_complete_round_cycles',
         'incomplete_round_age','max_observed_revisit_cycles','max_right_censored_revisit_age',
         'completed_round_deadline_misses']
comparisons=[]
for load in range(8):
    for case in [11,12,14]:
        before,after=old[load,case],new[load,case]
        row=dict(load=load,case=case,budget=int(after['budget']),
                 reference={k:num(before,k) for k in metrics},
                 slack={k:num(after,k) for k in metrics})
        row['change_percent']={k:100*(num(after,k)/num(before,k)-1) for k in metrics if num(before,k)>0}
        comparisons.append(row)

fault_summary=[]
for case in range(16):
    def fsum(rows):
        g=[r for r in rows if int(r['case'])==case]
        return dict(conditions=len(g),repaired_before_second=sum(int(r['first_repaired_before_second']) for r in g),
                    double_immediately_after_second=sum(int(r['ue_immediately_after_second']) for r in g),
                    snapshot_collisions=sum(int(r['first_snapshot_collision']) or int(r['second_snapshot_collision']) for r in g))
    fault_summary.append(dict(case=case,reference=fsum(old_faults),slack=fsum(new_faults)))

# Global feasible fixed settings use one unchanged threshold across workloads.
# This is a measured full-round target, not a per-address worst-case guarantee.
fixed_global={}
for budget in [4096,8192]:
    fixed_global[str(budget)]=[c for c in range(19) if int(old[0,c]['mode'])==2 and all(
        int(old[l,c]['complete_rounds'])>0 and
        int(old[l,c]['max_complete_round_cycles'])<=budget and
        int(old[l,c]['incomplete_round_age'])<=budget and
        int(old[l,c]['unvisited_addresses'])==0 for l in range(8))]

results=dict(validation_passed=True,workloads=8,configs_per_policy=19,new_prefix=new_prefix,
             performance_cases_total=304,fault_cases_total=768,
             fixed_reference_reproduced_exactly=True,identical_input_trace=True,
             comparison=comparisons,fault_summary=fault_summary,
             globally_feasible_fixed_cases=fixed_global,
             limitations=['Finite-window completed-request latency includes queueing; unfinished requests are censored.',
                          'Completed round deadlines and same-address revisit intervals are distinct metrics.',
                          'Four additional workload shapes validate the first algorithm change; no universal superiority is claimed.'])
output_name='grouped_comparison.json' if new_prefix=='guarded_' else 'checkpoint_comparison.json' if new_prefix=='checkpoint_' else 'scheduler_comparison.json'
(OUT/output_name).write_text(json.dumps(results,indent=2)+'\n',encoding='utf-8')
for row in comparisons:
    if row['case']!=11:continue
    a,b=row['reference'],row['slack']
    print('load',row['load'],'P99',a['p99_completed_latency'],'->',b['p99_completed_latency'],
          'mean',a['mean_completed_latency'],'->',b['mean_completed_latency'],
          'round',a['max_complete_round_cycles'],'->',b['max_complete_round_cycles'],
          'revisit',a['max_observed_revisit_cycles'],'->',b['max_observed_revisit_cycles'])
print('PASS 304 performance cases, 768 fault conditions, exact V2 reproduction; fixed eligible',fixed_global)
