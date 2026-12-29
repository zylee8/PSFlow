from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from visual_stats import FIELDS, LABELS, DETAIL, DETAIL_LABELS, describe, intervals, parse

def sample(t,**args):
    v=dict.fromkeys(FIELDS,0)
    v.update(t=t,rx=int(t*60),height=1080,pending=2,visible=1,actual=60,originals=42,
             fresh=30,uniqueSynth=18,repeated=12,visual=48,age=35.1)
    v.update(args)
    return 'PSFlow metrics '+' '.join(f'{k}={n}' for k,n in v.items())+' private=NOT_FOR_EXPORT'

rows=list(intervals(['ignored line',sample(0),sample(1),sample(2,actual=0,fresh=0,
    originals=0,uniqueSynth=0,repeated=0,visual=-1),sample(3,visible=0),sample(0),sample(1)]))
assert len(rows)==4 and all(len(r)==len(LABELS) for r in rows)
assert 'NOT_FOR_EXPORT' not in str(rows)
d=describe(rows)
assert d['segments']==2 and d['effective_fps']==32 and d['visible_seconds']==3
assert d['excluded_repeats']==24 and d['local_median_ms']==35.1
assert rows[1][4] is None and rows[1][10] is None
assert all(r[-1] is None for r in rows)
dual=list(intervals([sample(0),sample(1,presentedFPS=60,lost=3,err=1),
                     sample(2,presentedFPS=62,visual=-1,lost=3,err=2)]))
assert dual[0][-1]==60 and dual[0][4]==48 and dual[1][-1]==62 and dual[1][4] is None
assert describe(dual)['missing']==3 and describe(dual)['decoder_errors']==2
detail=dict(avoided=6, cutBudget=1, cutDisplay=2, cutBusy=3, bypass=1, rushed=3, resets=2,
            gpuSamples=18, gpuMS=1.125, firstChanges=30, firstMS=22.123, submitToShowMS=25.500)
extra=list(intervals([sample(0),sample(1,avoided=4),sample(2,**detail),
                      sample(3,**{**detail,'firstChanges':0,'gpuSamples':0,'originals':0})],detail=True))
assert len(DETAIL)==len(DETAIL_LABELS) and len(extra[0])==len(LABELS)+len(DETAIL)
assert all(k is None for k in extra[0][len(LABELS):])
assert extra[1][len(LABELS):]==tuple(detail[k] for k in DETAIL)
assert extra[2][-1] is extra[2][-2] is extra[2][-4] is None
assert 'NOT_FOR_EXPORT' not in str(extra)
clock_only=dict(visual=-1, fresh=0, uniqueSynth=0, repeated=0, unknown=60, shownGenerated=27,
                presentedFPS=60, sourceHeight=1080, linked=1, outputHeight=1440, fx=1)
sources=list(intervals([sample(0,card=0,**clock_only),sample(1,card=0,**clock_only),
                        sample(2,card=1,**clock_only),sample(3,card=1,**clock_only),
                        sample(4,card=1,**{**clock_only,'sourceHeight':2160}),
                        sample(5,card=1,**{**clock_only,'sourceHeight':2160})],source=True))
assert len(sources)==3 and sources[2][0]==3 and sources[2][-6:]==(1,1,2160,27,1440,1)
assert describe(sources)['presented_fps']==60 and describe(sources)['effective_fps'] is None
assert not list(intervals([sample(0,visible=0),sample(1)]))[0][3]
for invalid in (sample(1,actual=55),sample(2,visual=-2),sample(1)+' visual=14',sample(1,age='nan'),
                sample(2,card=2),sample(2,linked=2),sample(2,shownGenerated=61),
                sample(1,**{**detail,'avoided':5}),sample(1,gpuMS=1.0),
                sample(1,**{**detail,'firstChanges':49}),sample(2,**{**detail,'firstMS':'nan'}),
                sample(1,presentedFPS=40),sample(1,presentedFPS=-2,visual=-1)):
    try:
        parse(invalid)
    except ValueError:
        continue
    raise AssertionError('accepted malformed counters')
print('PASS visual log counts, occlusion, visible stalls, new sessions, redaction and malformed input')
