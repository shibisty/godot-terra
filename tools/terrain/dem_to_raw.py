#!/usr/bin/env python3
"""TS1: подготовка DEM (SRTM, Copernicus GLO-30, GEBCO, любой растр GDAL) к импорту в мир Terrain Studio.

Делает:
  1) перепроецирование в метрическую систему (по умолчанию — зона UTM по центру растра, или --crs EPSG:xxxx);
  2) пересэмплирование на шаг, равный шагу уровня мира: world_spacing · 2^k (k подбирается к шагу источника,
     или --level) — тогда импорт ложится на сетку уровня без пересэмплирования в Godot;
  3) запись <out>.r32 (float32 little-endian, строки с севера на юг, NaN — нет данных) и <out>.json (размеры,
     шаг, уровень, левый верхний угол в метрах CRS, CRS).

В Godot: TerraIO.import_dem(world, "<out>.json") — мир получает геопривязку (meta.geo) при первом импорте,
следующие DEM той же CRS ложатся рядом. Ось x мира — на восток, z — на юг (север = −z, как «вперёд» в Godot).

Нужен rasterio (pip install rasterio — в колесе есть GDAL). Без него — вход .npy (уже в метрах) с --spacing.

Примеры:
  python tools/terrain/dem_to_raw.py N44E033.hgt out/crimea --world-spacing 1
  python tools/terrain/dem_to_raw.py dem.tif out/dem --world-spacing 1 --level 4 --crs EPSG:32636
  python tools/terrain/dem_to_raw.py heights.npy out/test --spacing 8 --origin 0,0
"""
import argparse
import json
import math
import sys

import numpy as np


def pick_level(src_spacing, world_spacing, level):
    if level is not None:
        return level
    return max(0, int(round(math.log2(max(src_spacing, 1e-9) / world_spacing))))


def utm_epsg(lon, lat):
    zone = int((lon + 180.0) // 6.0) + 1
    return ("EPSG:326%02d" if lat >= 0 else "EPSG:327%02d") % zone


def from_raster(path, args):
    import rasterio
    from rasterio.warp import Resampling, calculate_default_transform, reproject, transform_bounds

    with rasterio.open(path) as src:
        nodata = src.nodata
        if src.crs is None:
            sys.exit("source has no CRS")
        if args.crs:
            dst_crs = args.crs
        elif src.crs.is_projected:
            dst_crs = src.crs.to_string()
        else:
            l, b, r, t = transform_bounds(src.crs, "EPSG:4326", *src.bounds)
            dst_crs = utm_epsg((l + r) / 2.0, (b + t) / 2.0)
        transform, w, h = calculate_default_transform(src.crs, dst_crs, src.width, src.height, *src.bounds)
        src_spacing = abs(transform.a)
        level = pick_level(src_spacing, args.world_spacing, args.level)
        step = args.world_spacing * (2 ** level)
        # сетка: углы кратны шагу (соседние DEM стыкуются отсчёт в отсчёт)
        left = math.floor(transform.c / step) * step
        top = math.ceil(transform.f / step) * step
        right = transform.c + transform.a * w
        bottom = transform.f + transform.e * h
        width = int(math.ceil((right - left) / step)) + 1
        height = int(math.ceil((top - bottom) / step)) + 1
        dst = np.full((height, width), np.nan, dtype=np.float32)
        from rasterio.transform import Affine
        # центр пикселя приёмника = отсчёт сетки: сдвиг на полшага
        dst_transform = Affine(step, 0.0, left - step / 2.0, 0.0, -step, top + step / 2.0)
        reproject(source=rasterio.band(src, 1), destination=dst, src_transform=src.transform, src_crs=src.crs,
                  src_nodata=nodata, dst_transform=dst_transform, dst_crs=dst_crs, dst_nodata=np.nan,
                  resampling=Resampling.bilinear)
        return dst, {"crs": dst_crs, "left": left, "top": top, "spacing": step, "level": level,
                     "source_spacing": src_spacing}


def from_npy(path, args):
    a = np.load(path).astype(np.float32)
    if not args.spacing:
        sys.exit(".npy needs --spacing")
    level = pick_level(args.spacing, args.world_spacing, args.level)
    step = args.world_spacing * (2 ** level)
    if abs(step - args.spacing) > 1e-6 * step:
        sys.exit("--spacing %g is not world_spacing·2^k (%g); resample first" % (args.spacing, step))
    ox, oy = (float(v) for v in (args.origin or "0,0").split(","))
    return a, {"crs": args.crs or "local", "left": ox, "top": oy, "spacing": step, "level": level,
               "source_spacing": args.spacing}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("src")
    ap.add_argument("out", help="путь без расширения: будут out.r32 и out.json")
    ap.add_argument("--world-spacing", type=float, default=1.0, help="шаг уровня 0 мира, м (world.json spacing)")
    ap.add_argument("--level", type=int, default=None, help="уровень мира (по умолчанию — ближайший к шагу DEM)")
    ap.add_argument("--crs", default=None, help="целевая метрическая CRS (по умолчанию — UTM по центру)")
    ap.add_argument("--spacing", type=float, default=None, help="шаг .npy, м")
    ap.add_argument("--origin", default=None, help="левый верхний угол .npy (x,y м)")
    args = ap.parse_args()
    data, info = from_npy(args.src, args) if args.src.endswith(".npy") else from_raster(args.src, args)
    h, w = data.shape
    data.astype("<f4").tofile(args.out + ".r32")
    valid = data[~np.isnan(data)]
    info.update({"format": "terra-dem", "version": 1, "width": w, "height": h, "file": args.out.split("/")[-1] + ".r32",
                 "min": float(valid.min()) if valid.size else None, "max": float(valid.max()) if valid.size else None,
                 "world_spacing": args.world_spacing})
    with open(args.out + ".json", "w") as f:
        json.dump(info, f, indent=1)
    print("%s: %d x %d, step %.3f m (level %d), %s, %.1f .. %.1f m" % (args.out, w, h, info["spacing"], info["level"],
          info["crs"], info["min"] or 0, info["max"] or 0))


if __name__ == "__main__":
    main()
