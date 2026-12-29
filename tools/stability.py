#!/usr/bin/env python3
"""Offline PSFlow stability report, using only numeric samples from the app."""
import argparse
import csv
import json
import math
import re
import statistics
from pathlib import Path

BASE = ('t decoded missing recovered errors bytes low height output hw hevc fx interp '
        'submitted skipped presented callbacks delay visible warn restricted pcm rate played '
        'underflows silence longsilence discarded overflow rss cpu').split()
GAPS = [stream + suffix for stream in ('in','dec','gpu','audio')
        for suffix in ('_max','_age','50','100','250','500','1000')]
EXTRA = ['queued','resampled']
REFERENCE = ['refplay','refpad','refinvalid']
OUTPUT = ['outcalls','outstamps','outbreaks','muted']
FIELDS = BASE + GAPS + EXTRA + REFERENCE + OUTPUT
VALUE = re.compile(r'[0-9]{1,20}(?:\.[0-9]{1,6})?')
DECIMALS = {'t','rss','delay','cpu'} | {k for k in GAPS if k.endswith(('_age','_max'))}
FLAGS = {'hw','hevc','fx','interp','visible','restricted','refinvalid','muted'}
HEADER = re.compile(r'PSFlow stability started seconds=([0-9]{1,5}) width=1920 fps=60 bitrate_kbps=([0-9]{1,6}) reconnect=0 mute=1')
COUNTERS = ('decoded missing recovered errors bytes low submitted skipped presented warn pcm '
            'played underflows silence longsilence discarded overflow').split()
COUNTERS += [k for k in GAPS if not k.endswith('_age')]

def number_fields(line):
    fields = {}
    for token in line.split():
        k,_,v=token.partition('=')
        if k not in FIELDS:
            continue
        if k in fields or not VALUE.fullmatch(v) or (k not in DECIMALS and '.' in v):
            raise ValueError('Invalid numeric sample')
        fields[k] = float(v) if '.' in v else int(v)
    if set(BASE+GAPS)-fields.keys() or any(set(group)&fields.keys() and
            not set(group)<=fields.keys() for group in (EXTRA,REFERENCE,OUTPUT)):
        raise ValueError('Sample is missing fields')
    if any(fields[k] not in (0,1) for k in FLAGS & fields.keys()):
        raise ValueError('Invalid sample flag')
    if fields['t']<=0 or fields['t']>14400:
        raise ValueError('Sample outside session duration')
    return fields

def read_log(path, allow_partial=False):
    rows=[]; expected=None; state='partial'; dropout=None; target=None
    contents=path.read_text(encoding='utf-8',errors='replace')
    # The writer uses multiple printf calls per record. Only an unfinished
    # final line can be ignored, and only in explicit preview mode.
    if allow_partial and not contents.endswith('\n'):
        contents=contents.rpartition('\n')[0]
    for line in contents.splitlines():
        if line.startswith('PSFlow stability started '):
            if expected is not None: raise ValueError('Use one file per run')
            header=HEADER.fullmatch(line)
            if not header or not 10<=int(header[1])<=10800:
                raise ValueError('Expected a native 1080p60 stability run')
            expected=int(header[1]);target=int(header[2])
        elif line.startswith('PSFlow sample '):
            if expected is None: raise ValueError('No session header')
            if dropout is not None or state!='partial': raise ValueError('Sample after session end')
            row=number_fields(line)
            if rows and (row.keys()!=rows[-1].keys() or row['t']<=rows[-1]['t'] or
                         any(row[k]<rows[-1][k] for k in COUNTERS+['resampled']+REFERENCE+OUTPUT[:3] if k in row)):
                raise ValueError('A sample or counter moved backwards')
            rows.append(row)
        elif line.startswith('PSFlow stability end '):
            dropout='by_request=0' in line.split() and 'state=5' in line.split()
        elif line.startswith('PSFlow check: completed '):
            if (dropout is not None or state!='partial' or not rows or rows[-1]['t']<expected or
                not rows[-1]['decoded'] or not rows[-1]['submitted'] or not rows[-1]['played']):
                raise ValueError('Inconsistent completion marker')
            state='completed'
        elif line.startswith('PSFlow check: incomplete '):state='incomplete'
        elif line.startswith(('PSFlow check: failed ','PSFlow check: cancelled ','PSFlow check: report_timeout ')):
            state='dropped' if dropout else 'interrupted'
    if not rows:raise ValueError('No active stream in this file')
    if state=='partial' and not allow_partial:raise ValueError('Session has not ended')
    return dict(rows=rows,expected=expected,status=state,target=target)

def startup_failure(path):
    text=path.read_text(encoding='utf-8',errors='replace')
    return ('PSFlow stability started ' not in text and 'PSFlow check: failed ' in text and
            'PSFlow stopped at stage=' in text and 'video=0 ' in text)

def ratio(n,d):return n/d if d else None

def audio_percent(difference):
    p=ratio(difference('silence')*100,difference('played')+difference('silence'))
    return round(p,4) if p is not None else None

def percentile(values,fraction):
    return sorted(values)[max(0,math.ceil(len(values)*fraction)-1)] if values else None

def reference_window(rows):
    """Longest valid prefix. Never resume the model after an overrun."""
    if 'refplay' not in rows[0]:return None
    last=None
    for r in rows:
        if r['overflow'] or r['refinvalid'] or r['restricted'] or r['rate'] not in (0,48000):
            break
        measured=r['played']+r['silence']
        modeled=r['refplay']+r['refpad']
        # Independent atomic counters can change by a hardware callback during
        # collection. Do not compare totals from materially different clocks.
        if abs(measured-modeled)>4096:break
        if r['rate']==48000 and r['t']>=10 and measured and modeled:
            last={'t':r['t'],'new':round(100*r['silence']/measured,4),
                  'old':round(100*r['refpad']/modeled,4),'complete':r is rows[-1]}
    return last

def analyze(log,version=None,limit=None):
    rows=log['rows']
    if limit:
        rows=[row for row in rows if row['t']<=limit]
    if not rows:raise ValueError('Time window contains no samples')
    final=rows[-1]; t=final['t']
    origin={k:0 for k in FIELDS}
    # End each group at the first actual sample at/after its ten-second mark.
    # Merge a tiny trailing fragment with the preceding group. Use measured
    # time differences throughout instead of assuming perfect 1 Hz timers.
    groups=[];start=origin;next_tick=10.
    for i,r in enumerate(rows):
        end=i==len(rows)-1
        if not end and (r['t']<next_tick or t-r['t']<4):continue
        dt=r['t']-start['t']
        def diff(k):return r[k]-start[k]
        groups.append({
            'lo':round(start['t'],3),'hi':round(r['t'],3),'decode':round(diff('decoded')/dt,3),
            'gpu':round(diff('submitted')/dt,3),'missing':diff('missing'),'skips':diff('skipped'),
            'in100':diff('in100'),'audio100':diff('audio100'),'underflows':diff('underflows'),
            'padding':audio_percent(diff),'mbps':round(diff('bytes')*8e-6/dt,3),
            'slow':diff('low'),'errors':diff('errors')})
        start=r;next_tick=(math.floor(r['t']/10)+1)*10
    # Visibility is sampled, not tracked continuously. Limit the diagnostic
    # median to contiguous visible ~1s intervals, retaining low or zero rates.
    visible_pairs=[(p,r) for p,r in zip(rows,rows[1:]) if p['visible'] and r['visible']
                   and .8<=r['t']-p['t']<=1.2 and not (p['restricted'] or r['restricted'])]
    visible_rates=[(r['presented']-p['presented'])/(r['t']-p['t']) for p,r in visible_pairs]
    displayed=[r for _,r in visible_pairs if r['callbacks'] and r['delay']>0]
    first_played=next((row for row in rows if row['played']),None)
    clock_hz=None
    if first_played and t-first_played['t']>=10 and not any(r['restricted'] for r in rows):
        total=final['played']+final['silence']-first_played['played']-first_played['silence']
        clock_hz=round(total/(t-first_played['t']),2)
    hidden_gaps=sum(r['gpu1000']-p['gpu1000'] for p,r in zip([origin]+rows,rows) if not r['visible'])
    audio_events=[]
    for p,r in zip([origin]+rows,rows):
        dropped=r['overflow']-p['overflow']
        jumps=r.get('outbreaks',0)-p.get('outbreaks',0)
        if dropped or jumps:
            audio_events.append({'t':r['t'],'overflow':dropped,'jumps':jumps})
    queue=[r['queued']*1000/r['rate'] for r in rows if 'queued' in r and r['rate']]
    rates={r['rate'] for r in rows if r['rate']}
    rate=max(rates) if len(rates)==1 else 0
    comparison=reference_window(rows)
    reference=comparison['old'] if comparison and comparison['complete'] else None
    stats={k:final[k] for k in COUNTERS}
    stats.update({
        'version':version,'t':round(t,3),'expected':log['expected'],'status':log['status'],
        'samples':len(rows),'rate':rate,'target':log['target'],'mbps':round(final['bytes']*8e-6/t,3),
        'decode':round(final['decoded']/t,3),'gpu':round(final['submitted']/t,3),
        'padding':audio_percent(final.__getitem__),'referencePadding':reference,'comparison':comparison,
        'outputCallbacks':final.get('outcalls'),'outputStamps':final.get('outstamps'),
        'outputBreaks':final.get('outbreaks') if final.get('outstamps') else None,
        'muteVerified':all(r.get('muted')==1 for r in rows) if 'muted' in final else None,
        'audioClockHz':clock_hz,'hiddenSubmitGaps':hidden_gaps,'audioEvents':audio_events,
        'audioSeconds':ratio(final['silence'],rate),'longAudio':ratio(final['longsilence']*1000,rate),
        'peakRss':max(r['rss'] for r in rows),'endRss':final['rss'],
        'visible':sum(bool(r['visible']) for r in rows),
        'visibleIntervals':len(visible_rates),
        'visibleMedian':statistics.median(visible_rates) if visible_rates else None,
        'localMs':statistics.median(r['delay'] for r in displayed) if displayed else None,
        'visibleDelays':len(displayed),
        'queueMedian':statistics.median(queue) if queue else None,'queueP95':percentile(queue,.95),
        'restricted':sum(bool(r['restricted']) for r in rows),
        'native':bool(final['submitted']) and all(not r['interp'] and not r['fx'] and r['output']==1080 and r['height']==1080
                     for r in rows if r['submitted']) and not final['low'],
        'hevc':bool(final['decoded']) and all(r['hevc'] for r in rows if r['decoded']),
        'hw':bool(final['decoded']) and all(r['hw'] for r in rows if r['decoded']),
        'maxSampleGap':round(max(r['t']-q['t'] for r,q in zip(rows,[origin]+rows)),3),
        'groups':groups})
    return stats

def report_data(logs,versions,start_failures=0):
    sessions=[analyze(log,v) for log,v in zip(logs,versions)]
    common=[]
    if len(sessions)>1:
        limit=math.floor(min(r['t'] for r in sessions)/60)*60
        if limit>=60:
            for log in logs:
                v=analyze(log,limit=limit)
                common.append({k:v[k] for k in ('padding','t','decode','gpu','missing','in100','audio100','underflows','audioSeconds')})
    return dict(sessions=sessions,failedStarts=start_failures,common=common)

def write_csv(logs,path):
    with path.open('w',encoding='utf-8-sig',newline='') as f:
        writer=csv.writer(f)
        writer.writerow(['run']+FIELDS)
        for index,log in enumerate(logs,1):
            for row in log['rows']:
                writer.writerow([index]+[row.get(k,'') for k in FIELDS])

def write_html(data,path):
    template=Path(__file__).with_name('stability-report.html').read_text(encoding='utf-8')
    # No path, raw log, name, host, image, audio or network identifier enters
    # the report. Everything other than the static template is enumerated.
    payload=json.dumps(data,separators=(',',':'),ensure_ascii=True,allow_nan=False).replace('<','\\u003c')
    if template.count('__PSFLOW_MEASUREMENTS__')!=1:raise ValueError('Invalid report template')
    path.write_text(template.replace('__PSFLOW_MEASUREMENTS__',payload),encoding='utf-8')

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('files',nargs='+',type=Path)
    parser.add_argument('--version',action='append',default=[])
    parser.add_argument('--failed-start',type=Path,action='append',default=[])
    parser.add_argument('--html',type=Path)
    parser.add_argument('--csv',type=Path)
    parser.add_argument('--partial',action='store_true')
    args=parser.parse_args()
    if len(args.files)>2:parser.error('Use one or two session logs')
    versions=args.version or [None]*len(args.files)
    if len(versions)!=len(args.files) or any(v and not re.fullmatch(r'\d{1,3}(?:\.\d{1,3}){1,2}',v) for v in versions):
        parser.error('Supply one numeric version for each run, or omit all versions')
    paths=args.files+args.failed_start+[p for p in (args.csv,args.html) if p]
    if len(set(p.resolve() for p in paths))!=len(paths) or any(
            p.exists() and q.exists() and p.samefile(q) for i,p in enumerate(paths) for q in paths[:i]):
        parser.error('Inputs and outputs must be distinct files')
    if not all(startup_failure(p) for p in args.failed_start):parser.error('Invalid failed-start log')
    logs=[read_log(p,args.partial) for p in args.files]
    data=report_data(logs,versions,len(args.failed_start))
    if args.csv:write_csv(logs,args.csv)
    if args.html:write_html(data,args.html)
    for i,s in enumerate(data['sessions'],1):
        print('Run',i,s['status'],*(f'{k}={s[k]}' for k in
            ('t','decoded','decode','gpu','missing','errors','in100','in_max','padding','underflows','native')))
    return 0 if args.partial or all(s['status']=='completed' for s in data['sessions']) else 1

if __name__=='__main__':
    raise SystemExit(main())
