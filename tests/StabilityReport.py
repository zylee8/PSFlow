#!/usr/bin/env python3
"""Deterministic synthetic logs. No console, Keychain, recording, or network."""
import csv
import io
import json
import sys
import tempfile
from contextlib import redirect_stderr
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0,str(Path(__file__).resolve().parent.parent/'tools'))
import stability as st

def sample(second,newer=False,padded=480):
    fields={k:0 for k in st.BASE+st.GAPS}
    fields.update(t=second,decoded=60*second,submitted=59*second,skipped=second,
                  height=1080,output=1080,hw=1,hevc=1,pcm=second*48000,rate=48000,
                  played=(48000-padded)*second,silence=padded*second,bytes=250000*second,
                  in50=second,in100=second,in_max=118.4,audio100=second,audio50=second,
                  audio_max=103.4,underflows=second if padded else 0,longsilence=padded)
    if newer:fields.update(queued=4800,resampled=0,refplay=second*43200,refpad=second*4800,refinvalid=0,
                           outcalls=94*second,outstamps=94*second,outbreaks=0,muted=1)
    return 'PSFlow sample '+' '.join(f'{k}={v}' for k,v in fields.items())+'\n'

def fake_log(duration,newer=False,padded=480):
    return ('PrivateFixtureIdentity=DO_NOT_EXPORT\n'
            f'PSFlow stability started seconds={duration} width=1920 fps=60 bitrate_kbps=15000 reconnect=0 mute=1\n'
            +''.join(sample(i,newer,padded) for i in range(1,duration+1)))

def main():
    with tempfile.TemporaryDirectory() as d:
        tmp=Path(d)
        base=tmp/'before.log';latest=tmp/'after.log'
        bad=tmp/'bad.log';failed=tmp/'failed.log'
        content=fake_log(120)
        complete='PSFlow check: completed saved=1 video=7200 audio_frames=5760000 decoder_errors=0\n'
        base.write_text(content+complete)
        latest.write_text(fake_log(60,True,0)+complete.replace('7200','3600').replace('5760000','2880000'))
        logs=[st.read_log(base),st.read_log(latest)]
        data=st.report_data(logs,['0.3.3','0.3.4'],2)
        before,after=data['sessions']
        assert before['native'] and before['hw'] and before['hevc'] and before['status']=='completed'
        assert before['decode']==60 and before['gpu']==59 and before['mbps']==2
        assert before['padding']==1 and before['audioSeconds']==1.2 and before['longAudio']==10
        assert before['queueMedian'] is None and after['queueMedian']==100 and after['queueP95']==100
        assert before['referencePadding'] is None and after['referencePadding']==10
        assert after['audioClockHz']==48000 and after['outputCallbacks']==5640
        assert after['outputBreaks']==0 and after['muteVerified'] and before['muteVerified'] is None
        assert before['outputBreaks'] is None and after['visibleMedian'] is None
        bad.write_text(latest.read_text().replace('visible=0','visible=1').replace('muted=1','muted=0'))
        observed=st.analyze(st.read_log(bad))
        assert observed['visibleIntervals']==59 and observed['visibleMedian']==0 and not observed['muteVerified']
        bad.write_text(latest.read_text().replace('refinvalid=0','refinvalid=1'))
        assert st.analyze(st.read_log(bad))['referencePadding'] is None
        bad.write_text(latest.read_text().replace('overflow=0','overflow=2'))
        excluded=st.analyze(st.read_log(bad))
        assert excluded['referencePadding'] is None and excluded['comparison'] is None
        # One actual overrun invalidates all subsequent counterfactual totals.
        # Keep the entire earlier eligible prefix and label it separately.
        bad.write_text(latest.read_text().replace(sample(60,True,0),
                         sample(60,True,0).replace('overflow=0','overflow=2').replace('refinvalid=0','refinvalid=1')))
        prefix=st.analyze(st.read_log(bad))
        assert prefix['referencePadding'] is None and prefix['comparison']=={'t':59,'old':10,'new':0,'complete':False}
        assert prefix['t']==60 and prefix['padding']==0 and prefix['overflow']==2
        assert prefix['audioEvents']==[{'t':60,'overflow':2,'jumps':0}]
        assert before['audioEvents']==after['audioEvents']==[]
        bad.write_text(latest.read_text().replace(sample(60,True,0),sample(60,True,0).replace('outbreaks=0','outbreaks=1')))
        assert st.analyze(st.read_log(bad))['audioEvents']==[{'t':60,'overflow':0,'jumps':1}]
        assert len(before['groups'])==12 and sum(g['in100'] for g in before['groups'])==120
        assert all(r['t']==60 for r in data['common']) and data['common'][1]['padding']==0
        assert before['localMs'] is None and before['visibleDelays']==0
        assert after['samples']==60
        csv_file=tmp/'report.csv';html=tmp/'report.html'
        st.write_csv(logs,csv_file);st.write_html(data,html)
        with csv_file.open(encoding='utf-8-sig',newline='') as f:
            rows=list(csv.DictReader(f))
        assert len(rows)==180 and rows[0]['queued']=='' and rows[-1]['queued']=='4800'
        assert all('DO_NOT_EXPORT' not in p.read_text() for p in [html,csv_file])
        raw=html.read_text().split('<script id="data" type="application/json">',1)[1].split('</script>',1)[0]
        assert json.loads(raw)==data and '__PSFLOW_MEASUREMENTS__' not in html.read_text()
        failed.write_text('PSFlow stopped at stage=4 issue=1\nPSFlow check: failed saved=1 video=0 audio_frames=0 decoder_errors=0\n')
        assert st.startup_failure(failed) and not st.startup_failure(base)
        bad.write_text(content+'PSFlow sample t=121 dec')
        assert st.read_log(bad,True)['status']=='partial'
        bad.write_text(content+'PSFlow stability end elapsed=120 by_request=0 can_retry=1 state=5 quit_code=10\n'
                      +'PSFlow stopped at stage=5 issue=1\nPSFlow check: failed saved=1 video=7200 audio_frames=5760000 decoder_errors=0\n')
        assert st.read_log(bad)['status']=='dropped' and not st.startup_failure(bad)
        bad.write_text(content+'PSFlow check: cancelled saved=1 video=7200 audio_frames=5760000 decoder_errors=0\n')
        assert st.read_log(bad)['status']=='interrupted'
        bad.write_text(content.replace('low=0','low=1')+complete)
        assert not st.analyze(st.read_log(bad))['native']
        for inval in [content,content.replace('reconnect=0','reconnect=1')+complete,
                      content.replace('seconds=120','seconds=1800')+complete,
                      content+content+complete,content+complete+sample(121),
                      content+sample(110)+complete,content+sample(121).replace('decoded=7260','decoded=0')+complete,
                      content.replace('rate=48000','rate=0x1234')+complete,
                      content.replace('visible=0','visible=2')+complete,
                      content.replace('in100=','in100=2 in100=')+complete,
                      content.replace('played=','absent_marker=')+complete]:
            bad.write_text(inval)
            try:st.read_log(bad)
            except ValueError:continue
            raise AssertionError('Accepted an invalid or truncated session')
        for args in [['--html',str(base)],['--csv',str(base)],['--version','</script>'],[str(base)]]:
            with patch.object(sys,'argv',['stability.py',str(base)]+args),redirect_stderr(io.StringIO()):
                try:st.main()
                except SystemExit as exc:
                    assert exc.code==2
                    continue
                raise AssertionError('Expected command line rejection')
        assert base.read_text()==content+complete
    print('PASS stability summary, jitter, silent padding, dropped vs interrupted, redaction and malformed logs')

if __name__=='__main__':main()
