#!/usr/bin/env python3
"""TS5: сверка полей Terrain Studio с независимым эталоном (офлайн, не входит в проект).
pysheds (GPL-3 — только как эталон, в проект не включается): заполнение впадин + MFD-сток; уклон — Horn на NumPy.
Вход — выгрузка test/export_fields.gd (dem.f32, flow.f32, slope.f32, meta.json).
  godot --headless --path . -s test/export_fields.gd -- /tmp/fields_ref
  python3 tools/terrain/fields_ref.py /tmp/fields_ref
Печатает корреляции (Спирмен) ln(сток) и уклона во внутренней части (без полосы у краёв области)."""
import json
import sys

import numpy as np


def spearman(a, b):
    ra = np.argsort(np.argsort(a)).astype(np.float64)
    rb = np.argsort(np.argsort(b)).astype(np.float64)
    ra -= ra.mean()
    rb -= rb.mean()
    return float((ra * rb).sum() / np.sqrt((ra * ra).sum() * (rb * rb).sum()))


def main():
    d = sys.argv[1] if len(sys.argv) > 1 else "/tmp/fields_ref"
    meta = json.load(open(d + "/meta.json"))
    W, L = meta["W"], meta["spacing"]
    dem = np.fromfile(d + "/dem.f32", dtype="<f4").reshape(W, W).astype(np.float64)
    flow = np.fromfile(d + "/flow.f32", dtype="<f4").reshape(W, W)
    slope = np.fromfile(d + "/slope.f32", dtype="<f4").reshape(W, W)
    # уклон Horn
    p = np.pad(dem, 1, mode="edge")
    a, b, c = p[:-2, :-2], p[:-2, 1:-1], p[:-2, 2:]
    dd, f = p[1:-1, :-2], p[1:-1, 2:]
    g, h, i = p[2:, :-2], p[2:, 1:-1], p[2:, 2:]
    gx = ((c + 2 * f + i) - (a + 2 * dd + g)) / (8 * L)
    gz = ((g + 2 * h + i) - (a + 2 * b + c)) / (8 * L)
    ref_slope = np.degrees(np.arctan(np.hypot(gx, gz)))
    # pysheds: заполнение + MFD
    from pysheds.sview import Raster, ViewFinder
    from pysheds.grid import Grid
    from affine import Affine
    vf = ViewFinder(affine=Affine(L, 0, 0, 0, -L, 0), shape=dem.shape, nodata=np.nan)
    r = Raster(dem, viewfinder=vf)
    grid = Grid(viewfinder=vf)
    filled = grid.fill_depressions(grid.fill_pits(r))
    flats = grid.resolve_flats(filled)
    fdir = grid.flowdir(flats, routing="mfd")
    acc = np.asarray(grid.accumulation(fdir, routing="mfd")) * L * L / L   # площадь (клетки) → м²/м
    # внутренняя часть центрального блока, без полосы 64 отсчёта у краёв блока
    s = slice(256 + 64, 4 * 256 - 64)
    m = np.isfinite(flow[s, s])
    ours_f = np.log(np.maximum(flow[s, s][m], 1e-3))
    ref_f = np.log(np.maximum(acc[s, s][m], 1e-3))
    print("slope: max |Δ| %.4f°, Spearman %.4f" % (np.nanmax(np.abs(slope[s, s] - ref_slope[s, s])),
                                                 spearman(slope[s, s][m], ref_slope[s, s][m])))
    print("ln(flow) vs pysheds MFD: Spearman %.3f, median |Δ| %.3f" % (spearman(ours_f, ref_f),
                                                                    float(np.median(np.abs(ours_f - ref_f)))))


if __name__ == "__main__":
    main()
