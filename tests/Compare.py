"""Validate a complete playback comparison and export its numeric trial data."""
import collections
import csv
import json
import math
import statistics
import sys
from pathlib import Path

CASES = [
    (90, 0, 1, 30), (90, 1, 1, 30), (90, 4, 1, 30), (90, 2, 1, 30),
    (90, 3, 1, 30), (90, 0, 1, 60), (60, 0, 1, 30), (120, 0, 1, 30),
    (60, 0, 1, 60), (90, 0, 0, 30), (90, 1, 0, 30), (90, 0, 1, 0),
]
KEYS = ['target', 'burst', 'paired', 'source']
VERSIONS = {'old': '0.5.1', 'release': '0.5.2'}
PATTERNS = ['匀速', '117 ms 间隔', '小幅抖动', '133 ms 间隔', '补帧受阻']
OPTIONAL = ('gpuMS', 'gpuSamples', 'submitToShowMS', 'cutBudget', 'cutDisplay',
            'cutBusy', 'bypass', 'rushed', 'resets')


def require(ok, text):
    if not ok:
        raise ValueError(text)


def parse(path):
    rows = []
    groups = {case: collections.defaultdict(list) for case in CASES}
    for i, line in enumerate(Path(path).read_text().splitlines()):
        parts = dict(token.split('=', 1) for token in line.split())
        version = parts.pop('version')
        row = {key: float(value) if '.' in value else int(value) for key, value in parts.items()}
        require(all(math.isfinite(v) and v >= 0 for v in row.values()), 'invalid numeric sample')
        case = tuple(row[key] for key in KEYS)
        cycle, j = divmod(i // 2, len(CASES))
        tag = 'release' if (cycle + j + i) % 2 else 'old'
        require(tag == version and row['round'] == cycle and case == CASES[j], 'order or pairing')
        require(row['elapsed'] == 5 and row['err'] == 0, 'window or decode error')
        require(row['peakQueue'] <= 2 and row['queued'] <= 7 and row['maxSubmit'] <= 26.01, 'queue bound')
        require(row['counted'] == round(row['changed'] * row['elapsed']), 'changed count')
        require(row['repeated'] + row['counted'] == round(row['shown'] * row['elapsed']), 'presentation count')
        require(math.isclose(row['originals'] + row['useful'], row['changed'], abs_tol=0.001), 'change split')
        require(row['over25'] >= row['over50'] >= row['over100'], 'gap thresholds')
        if row['source'] == 0:
            require(not row['changed'] and not row['firstCount'], 'static scene changed')
        if row['source'] == row['target'] == 60:
            require(not row['useful'], 'interpolated 60 to 60')
        if version == 'release':
            require(all(k in row for k in OPTIONAL), 'missing timing detail')
            require(row['cutBudget'] + row['cutBusy'] + row['cutDisplay'] == row['reduced'], 'reduction total')
        if row['burst'] == 4:
            require(row['slowJobs'] and (version == 'old' or row['bypass']), 'missing delay injection')
        groups[case][version].append(row)
        rows.append(dict(sequence=i + 1, version=VERSIONS[version], pattern=PATTERNS[row['burst']], **row))
    require(len(rows) == 6 * len(CASES), 'expected three runs per version per case')
    require(len({row['display'] for row in rows}) == 1, 'refresh rate changed')
    return rows, groups


def export(rows, path):
    headers = list(dict.fromkeys(key for row in rows for key in row))
    with Path(path).open('x', encoding='utf-8-sig', newline='') as handle:
        writer = csv.DictWriter(handle, headers)
        writer.writeheader()
        for row in rows:
            if not row['firstCount']:
                row = dict(row, firstMean='', first95='', gap50='', gap95='')
            writer.writerow(row)


def render(rows, path):
    template = Path(__file__).with_name('comparison.html').read_text()
    # Only numeric fields and two mapped labels are put into the offline page.
    data = json.dumps(rows, ensure_ascii=False, allow_nan=False, separators=(',', ':'))
    with Path(path).open('x', encoding='utf-8') as handle:
        handle.write(template.replace('/*TRIALS*/[]', data.replace('<', r'\u003c')))


if __name__ == '__main__':
    rows, groups = parse(sys.argv[1])
    export(rows, sys.argv[2])
    render(rows, Path(sys.argv[2]).with_suffix('.html'))
    print('target pattern A/B source | changes/s | changed originals/s | original ms | original p95 ms | total gaps >=50 ms')
    for case, group in groups.items():
        values = []
        for key in ('changed', 'originals', 'meanMS', 'p95', 'over50'):
            aggregate = sum if key == 'over50' else statistics.median
            values.append('/'.join(f'{aggregate(r[key] for r in group[v]):.2f}' for v in VERSIONS))
        print(*case, ' | '.join(values))
