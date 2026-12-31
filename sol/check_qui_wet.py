#!/usr/bin/env python3
"""Annual means of an ELM-Wet run (h0, monthly or yearly) and a pass/fail on vegetation survival and soil carbon drift.
Usage: python3 check_qui_wet.py <run directory> [case name]
Vegetation passes if GPP in every year after the second stays above 50% of the best earlier year.
Soil carbon drift: total soil C change over the last 20 years, % per year (runs of 40 years or more)."""
import glob, os, sys
from collections import defaultdict
import numpy as np
import netCDF4 as nc
run = sys.argv[1]; case = sys.argv[2] if len(sys.argv) > 2 else os.path.basename(run.rstrip('/').removesuffix('/run'))
S = 86400 * 365
V = {'GPP': S, 'TLAI': 1, 'TOTVEGC': 1, 'TOTSOMC': 1, 'SMINN': 1, 'FPG': 1, 'FCH4': S * 1000}   # FCH4 kgC -> gC
acc = defaultdict(lambda: defaultdict(list))
files = sorted(glob.glob(f'{run}/{case}.elm.h0.*.nc'))
if not files: sys.exit(f'no h0 files for {case} in {run}')
for f in files:
    with nc.Dataset(f) as d:
        b = np.asarray(d['time_bounds'][:]); y0 = int(d['time'].units.split()[2].split('-')[0])
        for i, (a, e) in enumerate(b):
            if e <= a: continue
            y = y0 + int((a + e) / 2 // 365)
            for v, k in V.items():
                if v in d.variables: acc[y][v].append((float(np.ma.mean(d[v][i])) * k, e - a))
ys = [y for y in sorted(acc) if sum(w for _, w in acc[y]['GPP']) > 360]
if not ys: sys.exit('no complete year')
T = {v: np.array([np.average([x for x, _ in acc[y][v]], weights=[w for _, w in acc[y][v]]) if acc[y][v] else np.nan for y in ys]) for v in V}
print('year ' + ' '.join(f'{v:>9}' for v in V) + '   (GPP, FCH4 gC m-2 yr-1; pools g m-2)')
for i, y in enumerate(ys):
    if len(ys) <= 30 or i < 5 or i % 10 == 0 or i >= len(ys) - 3:
        print(f'{y:4d} ' + ' '.join(f'{T[v][i]:9.3f}' for v in V))
g = T['GPP']; bad = [ys[i] for i in range(2, len(ys)) if not g[i] > 0.5 * np.nanmax(g[:i])]
if len(ys) < 4: print('VEGETATION: too short to judge')
else: print('VEGETATION: ' + ('PASS' if not bad else f'FAIL, GPP drop in {bad[:10]}'))
if len(ys) >= 40:
    c = T['TOTSOMC']; print(f'SOIL C: {100 * (c[-1] / c[-21] - 1) / 20:+.3f} % per year over the last 20 years')
