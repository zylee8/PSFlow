#!/usr/bin/env python3
"""Summarize opt-in interactive PSFlow metrics without copying untrusted log text."""
import argparse
import csv
import math
from pathlib import Path
import re
from statistics import median

PREFIX = "PSFlow metrics "
# Clock time and addresses are deliberately excluded from exports.
FIELDS = ("t", "rx", "lost", "err", "rx100", "rx250", "show100", "show250",
          "change100", "change250", "actual", "fresh", "uniqueSynth", "repeated",
          "unknown", "visual", "visible", "originals", "age", "pending", "skipped", "height")
CUMULATIVE = FIELDS[1:10]
DETAIL = ("cutBudget", "cutDisplay", "cutBusy", "bypass", "rushed", "resets",
          "gpuSamples", "gpuMS", "firstChanges", "firstMS", "submitToShowMS")
DETAIL_LABELS = ("时间不足削减张数", "显示积压削减张数", "GPU忙削减张数", "补帧未等完直出组数",
                 "紧急处理组数", "重置参考组数", "补帧GPU计时组数", "补帧GPU均值毫秒",
                 "首张变化计时组数", "首张变化均值毫秒", "原帧准备提交到上屏均值毫秒")
LABELS = ("会话段", "相对秒", "时长秒", "窗口可见", "旧版变化 fps", "有效原帧",
          "有效补帧", "重复未计入", "无法取样", "上屏回调", "原帧本地平均毫秒",
          "最多排队原帧", "跳过原帧", "解码高度", "到达间隔≥100ms", "到达间隔≥250ms",
          "上屏间隔≥100ms", "上屏间隔≥250ms", "变化间隔≥100ms", "变化间隔≥250ms",
          "接收缺帧", "解码错误", "最近一秒上屏张数")
NUMBER = re.compile(r'-?[0-9]{1,18}(?:\.[0-9]{1,6})?')
SOURCE = ("card", "linked", "sourceHeight", "shownGenerated", "outputHeight", "fx")
SOURCE_LABELS = ("采集卡输入", "保留串流", "来源高度", "实际上屏补帧", "输出高度", "启用超分")


def parse(line):
    if not line.startswith(PREFIX):
        return None
    values = {}
    for part in line[len(PREFIX):].split():
        key, _, value = part.partition('=')
        if key not in FIELDS and key not in DETAIL and key not in SOURCE and key not in ('presentedFPS', 'avoided'):
            continue
        if key in values or not NUMBER.fullmatch(value):
            raise ValueError("invalid counter")
        if key in ('t', 'age', 'gpuMS', 'firstMS', 'submitToShowMS'):
            v = float(value)
        else:
            if '.' in value:
                raise ValueError("expected an integer counter")
            v = int(value)
        if v < (-1 if key in ('visual', 'presentedFPS') else 0):
            raise ValueError("negative counter")
        values[key] = v
    if (not all(k in values for k in FIELDS) or
            any(values.get(k,0)>1 for k in ('visible','card','linked','fx')) or
            values.get('shownGenerated',0)>values['actual'] or
            ('presentedFPS' in values and values['visual'] > values['presentedFPS']) or
            values['actual'] != sum(values[k] for k in ('fresh', 'uniqueSynth', 'repeated', 'unknown'))):
        raise ValueError("incomplete or inconsistent frame counters")
    if any(k in values for k in DETAIL):
        if (not all(k in values for k in DETAIL) or
                sum(values[k] for k in DETAIL[:3]) != values.get('avoided') or
                values['firstChanges'] > values['fresh'] + values['uniqueSynth']):
            raise ValueError("inconsistent timing counters")
    return values


def detail_columns(current):
    if 'gpuSamples' not in current:
        return (None,) * len(DETAIL)
    # A period with no completed work is not a zero-millisecond measurement.
    requires = {'gpuMS': 'gpuSamples', 'firstMS': 'firstChanges', 'submitToShowMS': 'originals'}
    return tuple(current[k] if k not in requires or current[requires[k]] else None for k in DETAIL)


def intervals(lines, detail=False, source=False):
    """Skip first samples and never bridge counter resets or new sessions."""
    previous = None
    session = 1
    for line_no, line in enumerate(lines, 1):
        try:
            current = parse(line)
        except ValueError:
            raise ValueError(f"Invalid metrics at line {line_no}") from None
        if current is None:
            continue
        if previous is not None:
            dt = round(current['t'] - previous['t'], 6)
            if (dt <= 0 or any(current[k] < previous[k] for k in CUMULATIVE) or
                    any(previous.get(k)!=current.get(k) for k in ('card','linked','sourceHeight'))):
                session += 1
            else:
                delta = {k:current[k] - previous[k] for k in CUMULATIVE}
                yield (session, current['t'], dt, current['visible'] and previous['visible'],
                       current['visual'] if current['visual'] >= 0 else None,
                       current['fresh'], current['uniqueSynth'], current['repeated'],
                       current['unknown'], current['actual'], current['age'] if current['originals'] else None,
                       current['pending'], current['skipped'], current['height'],
                       *(delta[k] for k in CUMULATIVE[3:]), delta['lost'], delta['err'],
                       current.get('presentedFPS') if current.get('presentedFPS',-1)>=0 else None,
                       *(detail_columns(current) if detail else ()),
                       *((current.get(k) for k in SOURCE) if source else ()))
        previous = current


def describe(rows):
    if not rows:
        raise ValueError('No complete measurement intervals')
    # Exclude only macOS-reported occlusion from the visible-time average.
    # Retain visible stalls (including zero callbacks), never impute missing frames.
    shown = [r for r in rows if r[3]]
    seconds = sum(r[2] for r in shown)
    count = sum(r[5]+r[6] for r in shown)
    ages = [r[10] for r in shown if r[10] is not None]
    return dict(intervals=len(rows), seconds=round(sum(r[2] for r in rows),3),
                visible_seconds=round(seconds,3),
                presented_fps=round(sum(r[9] for r in shown)/seconds,2) if seconds else None,
                effective_fps=round(count/seconds,2) if seconds and not any(r[8] for r in shown) else None,
                local_median_ms=round(median(ages),2) if ages else None,
                local_p95_ms=sorted(ages)[math.ceil(len(ages)*.95)-1] if ages else None,
                peak_queue=max(r[11] for r in rows), excluded_repeats=sum(r[7] for r in shown),
                unavailable=sum(r[8] for r in shown), segments=max(r[0] for r in rows),
                missing=sum(r[20] for r in rows), decoder_errors=sum(r[21] for r in rows))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('log', type=Path)
    parser.add_argument('--csv',type=Path)
    parser.add_argument('--detail', action='store_true',
                        help='append timing and interpolation decisions to CSV, blank for legacy logs')
    parser.add_argument('--source', action='store_true',
                        help='append source and presentation counters when present')
    args=parser.parse_args()
    if args.csv and args.csv.resolve()==args.log.resolve():
        parser.error('Choose a separate CSV path')
    try:
        with args.log.open(encoding='utf-8',errors='replace') as handle:
            rows=list(intervals(handle, detail=args.detail, source=args.source))
        result=describe(rows)
    except ValueError as error:
        parser.error(str(error))
    if args.csv:
        with args.csv.open('w',newline='',encoding='utf-8-sig') as handle:
            writer=csv.writer(handle)
            writer.writerow(LABELS + (DETAIL_LABELS if args.detail else ()) + (SOURCE_LABELS if args.source else ()))
            writer.writerows(rows)
    for key,value in result.items():
        print(f'{key}={value if value is not None else "unavailable"}')


if __name__=='__main__':
    main()
