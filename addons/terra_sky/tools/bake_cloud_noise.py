# Terra (аддон «Облака»): копия инструмента Mariner для справки о каналах шума. data/clouds/*.bin - те же объёмы
# в виде FileAccess (zstd): uint32 n, затем RGBA8 n^3 (x быстрее, потом y, потом z) - читает CloudLayers.load_noise.
# Запекание 3D-шума облаков (как X-Ray DG net548): тайлящиеся текстуры
#   форма 128^3 RGBA8: r - Перлин-Уорли (fbm Перлина 4 окт. частоты 4, «размыт» fbm Уорли), g/b/a - Уорли (1 - F1,
#                       fbm 3 окт.) частот 4 / 8 / 16;
#   деталь 32^3 RGBA8: r/g/b - Уорли частот 2 / 4 / 8.
# Выход: assets/textures/clouds/shape_128.png и detail_32.png - слои 3D-текстуры, уложенные сеткой (столбцы x строки),
# собирает их scripts/fx/cloud_noise.gd в ImageTexture3D.
import numpy as np, os
from PIL import Image
rng = np.random.default_rng(0x1c02a475)

def worley(n, freq, seed):
    """1 - F1 (расстояние до ближайшей точки), тайлится с периодом n; freq клеток на тайл."""
    r = np.random.default_rng(seed)
    pts = r.random((freq, freq, freq, 3))            # точка в каждой клетке (доля клетки)
    c = (np.arange(n) + 0.5) / n * freq              # координаты в клетках
    out = np.empty((n, n, n), np.float32)
    gx, gy = np.meshgrid(c, c, indexing="ij")       # x, y
    for zi in range(n):
        z = c[zi]
        best = np.full((n, n), 9.0, np.float32)
        cx = np.floor(gx).astype(int); cy = np.floor(gy).astype(int); cz = int(np.floor(z))
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                for dz in (-1, 0, 1):
                    ix = cx + dx; iy = cy + dy; iz = cz + dz
                    p = pts[ix % freq, iy % freq, iz % freq]
                    d = (ix + p[..., 0] - gx) ** 2 + (iy + p[..., 1] - gy) ** 2 + (iz + p[..., 2] - z) ** 2
                    best = np.minimum(best, d)
        out[:, :, zi] = np.sqrt(best)
    return np.clip(1.0 - out, 0.0, 1.0)

def worley_fbm(n, freq, seed):
    return worley(n, freq, seed) * 0.625 + worley(n, freq * 2, seed + 1) * 0.25 + worley(n, freq * 4, seed + 2) * 0.125

def perlin(n, freq, seed):
    """Улучшенный Перлин, тайлится (градиенты по модулю freq)."""
    r = np.random.default_rng(seed)
    g = r.normal(size=(freq, freq, freq, 3)); g /= np.linalg.norm(g, axis=-1, keepdims=True)
    c = (np.arange(n) + 0.5) / n * freq
    X, Y, Z = np.meshgrid(c, c, c, indexing="ij")
    i0 = np.floor(X).astype(int); j0 = np.floor(Y).astype(int); k0 = np.floor(Z).astype(int)
    fx = X - i0; fy = Y - j0; fz = Z - k0
    fade = lambda t: t * t * t * (t * (t * 6 - 15) + 10)
    u, v, w = fade(fx), fade(fy), fade(fz)
    def dot(di, dj, dk):
        gg = g[(i0 + di) % freq, (j0 + dj) % freq, (k0 + dk) % freq]
        return gg[..., 0] * (fx - di) + gg[..., 1] * (fy - dj) + gg[..., 2] * (fz - dk)
    lerp = lambda a, b, t: a + (b - a) * t
    x00 = lerp(dot(0, 0, 0), dot(1, 0, 0), u); x10 = lerp(dot(0, 1, 0), dot(1, 1, 0), u)
    x01 = lerp(dot(0, 0, 1), dot(1, 0, 1), u); x11 = lerp(dot(0, 1, 1), dot(1, 1, 1), u)
    return lerp(lerp(x00, x10, v), lerp(x01, x11, v), w).astype(np.float32)

def perlin_fbm(n, freq, octaves, seed):
    s = np.zeros((n, n, n), np.float32); a = 1.0; tot = 0.0
    for o in range(octaves):
        s += perlin(n, freq * 2 ** o, seed + o) * a; tot += a; a *= 0.5
    return s / tot * 0.5 + 0.5

def remap(v, a, b, c, d):
    return c + (v - a) / np.maximum(b - a, 1e-4) * (d - c)

def pack(vol4, path):
    n = vol4.shape[0]
    cols = int(np.ceil(np.sqrt(n)))
    rows = int(np.ceil(n / cols))
    img = np.zeros((rows * n, cols * n, 4), np.uint8)
    for z in range(n):
        r, c = divmod(z, cols)
        img[r * n:(r + 1) * n, c * n:(c + 1) * n] = (np.clip(vol4[:, :, z].transpose(1, 0, 2), 0, 1) * 255 + 0.5).astype(np.uint8)
    Image.fromarray(img, "RGBA").save(path, optimize=True)
    print(path, img.shape, "cols", cols)

out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "out")
os.makedirs(out, exist_ok=True)
N = 128
pf = perlin_fbm(N, 4, 4, 11)
w4 = worley_fbm(N, 4, 100); w8 = worley_fbm(N, 8, 200); w16 = worley_fbm(N, 16, 300)
pw = np.clip(remap(pf, w4 - 1.0, 1.0, 0.0, 1.0), 0, 1)      # Перлин-Уорли
shape = np.stack([pw, w4, w8, w16], -1)
print("shape means", shape.reshape(-1, 4).mean(0))
pack(shape, os.path.join(out, "shape_128.png"))
M = 32
detail = np.stack([worley_fbm(M, 2, 400), worley_fbm(M, 4, 500), worley_fbm(M, 8, 600), np.ones((M, M, M), np.float32)], -1)
print("detail means", detail.reshape(-1, 4).mean(0))
pack(detail, os.path.join(out, "detail_32.png"))
