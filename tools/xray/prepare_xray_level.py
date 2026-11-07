#!/usr/bin/env python3
"""Уровень X-Ray (ЗП) -> папка для импорта в Terra (TerraXrayImport).

Вход - выход xray_level_export (<pre>.json, _h.f32, _s.u8, _m.rgba, _c.rgba, _w.f32, _r.f32, _rk.u8, _b.f32, _t.u16,
_k.u16, _trees.txt). Выход (папка out):
  level.json   - размеры, угол (в осях Terra), уровень воды, классы поверхностей, преобразование координат;
  height.r32   - f32, W × H, строки к +z Terra; дыры (дома) и поля вне уровня заполнены;
  covered.png  - где была земля уровня (белое) / заполнено (чёрное);
  control.u32  - слово control map Terra (base | overlay << 6 | blend << 12);
  classes.png  - палитра классов (просмотр), color.png - цвет террейна уровня;
  water.r32    - высота воды (NaN - нет);
  trees.json   - деревья [x, y, z, масштаб, угол, порода, высота] в осях Terra.

Оси: X-Ray левосторонняя (x вправо, y вверх, z вперёд), Godot правосторонняя - z Terra = −z X-Ray (карта не
зеркалится). Обратный перенос: z X-Ray = −z Terra.

python3 prepare_xray_level.py <pre> <out> [--conifer-litter]   (numpy, scipy, pillow)
"""
import json, os, sys, re
import numpy as np
from PIL import Image
from scipy import ndimage

pre, out = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
J = json.load(open(pre + '.json'))
W, H, cell = J['w'], J['h'], float(J['cell'])
def L(suf, t, c=1):
    a = np.fromfile(pre + suf, t)
    return a.reshape((H, W, c) if c > 1 else (H, W))
h = L('_h.f32', np.float32).astype(np.float64)
sh = L('_s.u8', np.uint8)
mk = L('_m.rgba', np.uint8, 4).astype(np.float32)
col = L('_c.rgba', np.uint8, 4)
wat = L('_w.f32', np.float32).astype(np.float64)
road = L('_r.f32', np.float32)
rk = L('_rk.u8', np.uint8)
built = L('_b.f32', np.float32)

# --- классы поверхностей (номера в библиотеке Terra) ---
CLASSES = [
    # id, имя, пресет поверхности Terra
    ('earth', 'Земля (Затон)', 'soil'),
    ('sand', 'Песок', 'beach_sand'),
    ('grass', 'Трава (дёрн)', 'turf'),
    ('cracked', 'Растрескавшаяся земля', 'clay'),
    ('asphalt', 'Асфальт', 'asphalt'),
    ('pebbles', 'Галька', 'gravel'),
    ('plates', 'Бетонные плиты', 'concrete_plates'),
    ('silt', 'Ил (под водой)', 'silt'),
    ('mud', 'Грязь (берег)', 'mud'),
    ('litter_conifer', 'Хвойная подстилка', 'litter_conifer'),
    ('litter_deciduous', 'Лиственная подстилка', 'litter_deciduous'),
    ('mud_dry', 'Подсохший ил (трещины)', 'mud_dry'),
]
CI = {c[0]: i for i, c in enumerate(CLASSES)}
NC = len(CLASSES)
# каналы маски по шейдеру террейна (detail R/G/B/A из shaders.xr): имя шейдера -> классы
SHADER_CH = {
    'zaton_asfalt': ['earth', 'asphalt', 'pebbles', 'plates'],
    'zaton_earth': ['earth', 'sand', 'grass', 'cracked'],
    'zaton_earth_2': ['earth', 'asphalt', 'grass', 'cracked'],
}
shaders = J['shaders']
wgt = np.zeros((NC, H, W), np.float32)
msum = np.maximum(mk.sum(axis=2), 1e-3)
for si, name in enumerate(shaders):
    if si == 0:
        continue
    key = name.split('\\')[-1]
    chans = SHADER_CH.get(key)
    if chans is None:
        print('нет каналов для шейдера', name, '- земля')
        chans = ['earth'] * 4
    m = sh == si
    for c in range(4):
        wgt[CI[chans[c]]][m] += mk[..., c][m] / msum[m]
land = sh > 0

# --- дыры (дома) и вне уровня: высота - гармоническое заполнение (Лаплас) от краёв земли ---
def fill(a, known, iters=400):
    a = a.copy()
    # начальное - ближайшая известная
    idx = ndimage.distance_transform_edt(~known, return_distances=False, return_indices=True)
    a[~known] = a[tuple(idx)][~known]
    # уточнение: размытие с закреплёнными известными, на пирамиде (быстро сходится)
    unk = ~known
    for s in (16, 8, 4, 2, 1):
        for _ in range(iters // 5 if s > 1 else iters):
            b = ndimage.uniform_filter(a, size=2 * s + 1, mode='nearest')
            a[unk] = b[unk]
    return a
hf = fill(h, land, 60)
# вне уровня (далеко от земли) - плавно к среднему краю: без обрыва, но и без выдуманного рельефа
d_out = ndimage.distance_transform_edt(~land) * cell
# дома: пол - по статике (бетон / асфальт вровень), если есть; иначе - заполнение
holes = (~land) & (d_out < 60)
print('земля %.1f%%, дыры (у земли) %.1f%%' % (land.mean() * 100, holes.mean() * 100))

# классы в дырах и у дорог статики
wgt_f = wgt.copy()
# дыры: ближайший класс земли (кроме домов - плиты)
idx = ndimage.distance_transform_edt(~land, return_distances=False, return_indices=True)
for c in range(NC):
    wgt_f[c][~land] = wgt[c][tuple(idx)][~land]
bh = (built > -1e29) & ~land
wgt_f[:, bh] = 0
wgt_f[CI['plates'], bh] = 1.0
# асфальт / бетон статики (дороги и площадки не из террейна): вровень с землёй
ra = rk == 1
rc = rk == 2
wgt_f[:, ra] *= 0.15
wgt_f[CI['asphalt'], ra] += 0.85
wgt_f[:, rc] *= 0.15
wgt_f[CI['plates'], rc] += 0.85
hf[(road > -1e29) & ~land] = road[(road > -1e29) & ~land]

# --- вода: уровень, ил под водой, грязь по берегу ---
has_w = wat > -1e29
lv, cnt = np.unique(np.round(wat[has_w], 1), return_counts=True)
water_level = float(lv[np.argmax(cnt)]) if lv.size else None
if water_level is not None:   # точнее - медиана основной глади (± 0.3 м от самого частого)
    ww = wat[has_w]
    water_level = round(float(np.median(ww[np.abs(ww - water_level) < 0.3])), 3)
print('уровень воды (чаще всего):', water_level, 'клеток воды', int(has_w.sum()))
depth = np.where(has_w, wat - hf, 0.0)
under = has_w & (depth > 0.02)
# у берега (до 3 м от воды, не выше 0.6 м над ней) - грязь
d_w = ndimage.distance_transform_edt(~under) * cell
shore = (~under) & (d_w < 3.0) & has_w.any() & (hf < (water_level or 0) + 0.6)
k_sh = np.clip(1.0 - d_w / 3.0, 0, 1) * shore
k_un = np.clip(depth / 0.15, 0, 1) * under
for c in range(NC):
    wgt_f[c] *= (1 - np.maximum(k_sh * 0.8, k_un))
wgt_f[CI['silt']] += k_un
wgt_f[CI['mud']] += k_sh * 0.8 + (under & (depth < 0.15)) * (1 - k_un)

# болотная чаша (до 1.5 м над водой, не дальше 80 м от неё): песок маски - мокрый песок с грязью, трещины - подсохший ил
if water_level is not None:
    d_any = ndimage.distance_transform_edt(~has_w) * cell
    basin = (hf < water_level + 1.5) & (d_any < 80)
    wgt_f[CI['mud']] += wgt_f[CI['sand']] * basin
    wgt_f[CI['sand']] *= ~basin
    wgt_f[CI['mud_dry']] += wgt_f[CI['cracked']] * basin
    wgt_f[CI['cracked']] *= ~basin
    print('болотная чаша: %.1f%% клеток' % (basin.mean() * 100))

# --- деревья: экземпляры (одно дерево - несколько видимых в одной точке) ---
trees = {}
for line in open(pre + '_trees.txt'):
    p = line.split()
    if len(p) < 7:
        continue
    x, y, z, s, a, ht = map(float, p[:6])
    shd = p[6]
    if not shd.startswith('flora'):
        continue
    tex = shd.split('/')[-1].split(',')[0].split('\\')[-1]
    key = (round(x, 1), round(z, 1))
    t = trees.setdefault(key, {'x': x, 'y': y, 'z': z, 's': s, 'a': a, 'h': 0.0, 'parts': []})
    t['h'] = max(t['h'], ht)
    t['parts'].append(tex)
def kind(parts):
    j = ' '.join(parts)
    if 'kamish' in j or 'kamysh' in j or 'osoka' in j or 'tina' in j:
        return 'reeds'
    if 'elka' in j:
        return 'spruce'
    if 'sosna' in j:
        return 'pine'
    if 'spil' in j:
        return 'stump'
    if 'vetka' in j or 'bark_a' in j or 'bark_sux' in j:
        return 'deciduous' if not ('sux' in j and 'vetkasux' in j) else 'deciduous_dry'
    return 'other'
tl = []
for t in trees.values():
    tl.append({'x': round(t['x'], 3), 'y': round(t['y'], 3), 'z': round(-t['z'], 3), 'scale': round(t['s'], 3),
               'yaw': round(-t['a'], 4), 'height': round(t['h'], 2), 'kind': kind(t['parts']), 'parts': sorted(set(t['parts']))})
kinds = {}
for t in tl:
    kinds[t['kind']] = kinds.get(t['kind'], 0) + 1
print('деревья:', len(tl), kinds)
# подстилка под кронами (необязательно): хвойные / лиственные по плотности стволов
if '--conifer-litter' in sys.argv or True:
    dens = {'c': np.zeros((H, W), np.float32), 'd': np.zeros((H, W), np.float32)}
    for t in tl:
        g = 'c' if t['kind'] in ('pine', 'spruce') else ('d' if t['kind'].startswith('deciduous') else None)
        if g is None:
            continue
        i = int(round((t['x'] - J['x0']) / cell)); j = int(round((-t['z'] - J['z0']) / cell))
        if 0 <= i < W and 0 <= j < H:
            dens[g][j, i] += 1
    for g, cls, r in (('c', 'litter_conifer', 5.0), ('d', 'litter_deciduous', 4.0)):
        dd = ndimage.gaussian_filter(dens[g], r / cell) * (2 * np.pi * (r / cell) ** 2)   # деревьев в радиусе ~r
        k = np.clip((dd - 0.6) / 1.5, 0, 1) * land * (~under) * (~ra) * (~rc)
        k *= (wgt_f[CI['asphalt']] + wgt_f[CI['plates']] < 0.3)
        for c in range(NC):
            wgt_f[c] *= (1 - 0.85 * k)
        wgt_f[CI[cls]] += 0.85 * k
        print(cls, 'клеток', int((k > 0.3).sum()))

# --- control: две сильнейшие поверхности и доля второй ---
order = np.argsort(-wgt_f, axis=0)
b = order[0]; o = order[1]
wb = np.take_along_axis(wgt_f, b[None], 0)[0]; wo = np.take_along_axis(wgt_f, o[None], 0)[0]
blend = np.clip(np.round(255 * wo / np.maximum(wb + wo, 1e-6)), 0, 255).astype(np.uint32)
blend[wo < 0.04] = 0
o = np.where(blend == 0, b, o)
ctrl = (b.astype(np.uint32) & 63) | ((o.astype(np.uint32) & 63) << 6) | (blend << 12)

# средний цвет террейна уровня по классу (sRGB 0..1, по доле класса) - для тонировки поверхностей (tint)
cls_color, cls_cells = [], []
cf = col[..., :3].astype(np.float64) / 255.0
for i in range(NC):
    wi = wgt_f[i] * land
    sw = float(wi.sum())
    cls_cells.append(int((b == i).sum()))
    cls_color.append([round(float((cf[..., q] * wi).sum() / sw), 4) for q in range(3)] if sw > 50 else None)

# --- запись в осях Terra (z = −z X-Ray: строки переворачиваются) ---
flip = lambda a: a[::-1].copy()
gx0 = int(round(J['x0'] / cell)); x1 = J['x0'] + (W - 1) * cell
z_t0 = -(J['z0'] + (H - 1) * cell)                # самый малый z Terra
gz0 = int(round(z_t0 / cell))
flip(hf.astype(np.float32)).tofile(os.path.join(out, 'height.r32'))
flip(ctrl).tofile(os.path.join(out, 'control.u32'))
flip(np.where(has_w, wat, np.nan).astype(np.float32)).tofile(os.path.join(out, 'water.r32'))
Image.fromarray(flip((land * 255).astype(np.uint8))).save(os.path.join(out, 'covered.png'))
Image.fromarray(flip(col[..., :3])).save(os.path.join(out, 'color.png'))
pal = np.array([[128, 112, 92], [214, 196, 150], [92, 130, 60], [170, 150, 120], [60, 60, 62], [130, 128, 122],
                [175, 172, 165], [70, 64, 52], [95, 70, 45], [120, 80, 40], [160, 110, 50], [140, 120, 90]], np.uint8)
cv = pal[b].astype(np.float32) * (1 - blend[..., None] / 255.0) + pal[o].astype(np.float32) * (blend[..., None] / 255.0)
Image.fromarray(flip(cv.astype(np.uint8))).save(os.path.join(out, 'classes.png'))
json.dump(tl, open(os.path.join(out, 'trees.json'), 'w'), ensure_ascii=False)
meta = {
    'source': 'xray', 'level': os.path.basename(pre), 'w': W, 'h': H, 'cell': cell,
    'gx0': gx0, 'gz0': gz0, 'x0': J['x0'], 'z0_terra': z_t0,
    'axes': 'terra.x = xray.x, terra.y = xray.y, terra.z = -xray.z',
    'height_range': [float(np.nanmin(hf)), float(np.nanmax(hf))],
    'water_level': water_level,
    'classes': [{'id': c[0], 'name': c[1], 'surface': c[2], 'color': cls_color[i], 'cells': cls_cells[i],
                 'calibrate': 'luma' if c[0].startswith('litter') else 'color'}
                for i, c in enumerate(CLASSES)],
    'shaders': {k: v for k, v in SHADER_CH.items()},
    'trees': kinds,
    'files': ['height.r32', 'control.u32', 'water.r32', 'covered.png', 'color.png', 'classes.png', 'trees.json'],
}
json.dump(meta, open(os.path.join(out, 'level.json'), 'w'), ensure_ascii=False, indent=1)
print('готово:', out, 'угол сетки Terra', gx0, gz0, 'размер', W, H)
