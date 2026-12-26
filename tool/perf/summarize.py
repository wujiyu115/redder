#!/usr/bin/env python3
"""打印 Redder QA 性能日志的关键指标，不依赖设备或第三方包。"""
import re
import sys
from pathlib import Path

for name in sys.argv[1:]:
    p = Path(name)
    s = p.read_text()
    print(f'\n== {p.name} ==')
    if 'RDLAB' in s:
        for label, pat in [
            ('view', r'RDLAB (view \S+ head=\S+ first=\S+ [^\n]+)'),
            ('gap', r'RDLAB (gaps \S+ first380=\d+ count=\d+)'),
            ('frame', r'RDLAB (stat \S+ n=\d+ p95=\d+[^\n]*)'),
            ('query', r'RDLAB (query days=\d+ us=\d+)'),
            ('usage', r'RDLAB (usage query=\S+ rows=\d+ us=\d+)'),
            ('auto', r'RDLAB (auto moved=[^\n]+)'),
        ]:
            for m in re.findall(pat, s):
                print(label, m)
        for frame, ms in re.findall(r'RDLAB raster frame=(\d+) elapsed=(\d+)', s):
            print('raster', frame, round(int(ms) / 1000, 2), 'ms')
    if 'RDSTRESS' in s:
        done = 'done' if 'RDSTRESS done' in s else 'INCOMPLETE'
        print('stress', done)
        for k in ['seed10k', 'index10k', 'preview10k', 'apply1k', 'retry1k',
                  'all-page', 'filter_\\d+-page', 'searchFirst', 'searchMore',
                  'excerpts1k', 'export1k', 'reexport', 'parseVTT3k', 'range1k',
                  'hit-move']:
            for n, med, p95, mx in re.findall(
                    r'RDSTRESS us ' + k + r' n=(\d+) median=(\d+) p95=(\d+) max=(\d+)', s):
                vals = [f'{int(x) / 1000:.2f}' for x in (med, p95, mx)]
                print(k, 'n=' + n, 'median/p95/max=' + '/'.join(vals))
        for name, n, p95, mx, over in re.findall(
                r'RDSTRESS frame (\S+) n=(\d+) p95=(\d+) max=(\d+) over33=(\d+)', s):
            print(f'frame {name} n={n} p95={int(p95) / 1000:.2f} max={int(mx) / 1000:.2f} over33={over}')
        for section, hit, elapsed, visible in re.findall(
                r'RDSTRESS section (\d+) hit=(\d+) pos=\d+ visible=.*? elapsed=(\d+) targetVisible=(\w+)', s):
            print(f'section {section} hit={hit} elapsed={int(elapsed) / 1000:.2f} targetVisible={visible}')
