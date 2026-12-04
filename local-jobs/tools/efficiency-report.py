#!/usr/bin/env python3
import json, glob, os, sys, time, collections, statistics
HOME = os.path.expanduser('~')
FM = os.environ.get('FM_HOME', os.getcwd())
days = int(sys.argv[1]) if len(sys.argv) > 1 else 7
cut = time.time() - days * 86400

def where(proj):
    if 'treehouse' in proj: return 'workers'
    if 'no-mistakes' in proj or 'nomistakes' in proj: return 'validation pipeline'
    if proj.endswith('workspace-firstmate'): return 'firstmate main + supervision host'
    return 'other'

tok = collections.Counter()
calls = collections.Counter()
for p in glob.glob(f'{HOME}/.claude/projects/*/*.jsonl'):
    if os.path.getmtime(p) < cut: continue
    w = where(os.path.basename(os.path.dirname(p)))
    for line in open(p, errors='ignore'):
        try: d = json.loads(line)
        except ValueError: continue
        m = d.get('message')
        if not isinstance(m, dict) or 'usage' not in m: continue
        u = m['usage']
        tok[w] += sum(u.get(k, 0) for k in ('input_tokens', 'cache_read_input_tokens', 'cache_creation_input_tokens', 'output_tokens'))
        calls[w] += 1

ev = []
ledger = os.path.join(FM, 'state', 'fleet-ledger.jsonl')
if os.path.exists(ledger):
    for line in open(ledger):
        try: e = json.loads(line)
        except ValueError: continue
        if e.get('ts', 0) >= cut: ev.append(e)
model = {}
start = {}
for e in ev:
    if e['event'] == 'task.dispatched' and e.get('kind') == 'ship':
        model[e['task']] = (e.get('model') or '?').replace('claude-', '')
        start.setdefault(e['task'], e['ts'])
dec = collections.Counter(); merged = set(); ready = {}
for e in ev:
    t = e.get('task')
    if t not in model: continue
    if e['event'] == 'task.status' and e.get('state') == 'needs-decision' and 'ask-user' in e.get('text', ''): dec[t] += 1
    if e['event'] == 'task.merged': merged.add(t)
    if e['event'] == 'task.pr_ready' and t not in ready: ready[t] = e['ts']

total = sum(tok.values()) or 1
print(f'# Firstmate fleet, last {days} days ({time.strftime("%Y-%m-%d")})\n')
print('## Tokens by where\n')
print('| Where | Tokens | Share | Calls |\n| --- | --- | --- | --- |')
for w, v in tok.most_common():
    print(f'| {w} | {v/1e6:.0f}M | {100*v/total:.0f}% | {calls[w]} |')
print('\n## Ship tasks by model\n')
print('| Model | Tasks | Merged | Review decisions per task | Median hours to PR |\n| --- | --- | --- | --- | --- |')
by = collections.defaultdict(list)
for t, m in model.items(): by[m].append(t)
for m, ts in sorted(by.items()):
    hrs = [(ready[t] - start[t]) / 3600 for t in ts if t in ready]
    med = f'{statistics.median(hrs):.1f}' if hrs else '-'
    print(f'| {m} | {len(ts)} | {sum(1 for t in ts if t in merged)} | {sum(dec[t] for t in ts)/len(ts):.1f} | {med} |')
print('\n## Most review rounds\n')
for t, n in dec.most_common(8):
    print(f'- {t} ({model[t]}): {n} decisions')
