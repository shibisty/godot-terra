extends RefCounted
## VP1: покрытие кроны без видеокарты — сетки растения (generate_raw) растром сбоку (ортографически, вид вдоль −Z):
## листва, цветы, плоды — с альфой атласа (полное разрешение, порог 0.5 — как вблизи / с мип-уровнями покрытия),
## кора — непрозрачная. Растр n × n по квадрату вокруг растения, затем среднее блоками ss × ss (сглаживание
## «с запасом», как при рендере в 4×) → доля закрытого в пикселе. Для сравнения LOD с LOD 0 (test_plants).

## → {"f": PackedFloat32Array (листва, доля), "b": (кора), "n": сторона растра после сглаживания,
## "crown_row": строка низа кроны (выше — крона)}; frame — {"c": Vector2 середина, "s": сторона, м} (общий для LOD).
## organs: "twigs" — карточки листвы зимним атласом голых веточек (листопадные зимой) — в кору.
static func raster(raw: Dictionary, sp: Dictionary, frame: Dictionary, n := 96, ss := 2, organs := ["leaves", "flowers", "fruits"]) -> Dictionary:
	var N := n * ss
	var F := PackedByteArray()
	F.resize(N * N)
	var B := PackedByteArray()
	B.resize(N * N)
	var c: Vector2 = frame["c"]
	var side: float = frame["s"]
	var k_px := N / side
	var ox := c.x - side * 0.5
	var oy := c.y + side * 0.5          # верх кадра
	var params: Dictionary = raw.get("params", {})
	var fo: Dictionary = sp.get("foliage", {})
	var atl := {}
	var keep := 1.0
	if "leaves" in organs:
		var lk := float(params.get("atlas_k", params.get("leaf_cluster", 1.0))) / maxf(1.0, float(fo.get("cluster", 1.0)))
		var tex := TerraPlantLab.leaf_atlas(sp, 256, lk)
		atl["leaves"] = _alpha(tex)
	if "twigs" in organs:
		var tk := float(params.get("atlas_k", params.get("leaf_cluster", 1.0))) / maxf(1.0, float(fo.get("cluster", 1.0)))
		var tt := TerraPlantLab.leaf_atlas(sp, 256, tk, true)
		atl["twigs"] = _alpha(tt)
		keep = TerraPlantLab.twig_keep(tt, int(params.get("lod", 0)), float(raw["stats"].get("ghost_area", 0.0)), float(raw["stats"].get("card_area", 0.0)))
	if "flowers" in organs and not (raw.get("flowers", {}) as Dictionary).is_empty():
		var fs := float(params.get("flower_scale", 1.0))
		var ft := TerraPlantLab.flower_atlas(sp, 128, fs * fs)
		atl["flowers"] = _alpha(ft)
	for key in ["bark"] + organs:
		var m: Dictionary = raw.get("leaves" if key == "twigs" else key, {})
		if m.is_empty() or int(m.get("verts", 0)) == 0:
			continue
		var pos: PackedFloat32Array = m["pos"]
		var uv: PackedFloat32Array = m["uv"]
		var idx: PackedInt32Array = m["idx"]
		var a: Array = atl.get(key, [])
		var aw: int = a[1] if not a.is_empty() else 0
		var ah: int = a[2] if not a.is_empty() else 0
		var ad: PackedByteArray = a[0] if not a.is_empty() else PackedByteArray()
		var dst := B if key in ["bark", "twigs"] else F
		var c1: PackedFloat32Array = m.get("c1", PackedFloat32Array()) if key == "twigs" else PackedFloat32Array()
		for t in range(0, idx.size(), 3):
			var i0 := idx[t]
			var i1 := idx[t + 1]
			var i2 := idx[t + 2]
			if not c1.is_empty():
				# карточка с веточками — как в шейдере (v_leaf > twig_keep — пустая)
				var h := fposmod(sin(Vector3(c1[i0 * 4], c1[i0 * 4 + 1], c1[i0 * 4 + 2]).dot(Vector3(12.9898, 78.233, 37.719)) + 9.7 * (12.9898 + 78.233 + 37.719)) * 43758.5453, 1.0)
				if h > keep:
					continue
			var x0 := (pos[i0 * 3] - ox) * k_px
			var y0 := (oy - pos[i0 * 3 + 1]) * k_px
			var x1 := (pos[i1 * 3] - ox) * k_px
			var y1 := (oy - pos[i1 * 3 + 1]) * k_px
			var x2 := (pos[i2 * 3] - ox) * k_px
			var y2 := (oy - pos[i2 * 3 + 1]) * k_px
			var den := (y1 - y2) * (x0 - x2) + (x2 - x1) * (y0 - y2)
			if absf(den) < 1e-9:
				continue
			var bx0 := maxi(0, floori(minf(x0, minf(x1, x2))))
			var bx1 := mini(N - 1, ceili(maxf(x0, maxf(x1, x2))))
			var by0 := maxi(0, floori(minf(y0, minf(y1, y2))))
			var by1 := mini(N - 1, ceili(maxf(y0, maxf(y1, y2))))
			if bx1 < bx0 or by1 < by0:
				continue
			var u0 := uv[i0 * 2]
			var v0 := uv[i0 * 2 + 1]
			var u1 := uv[i1 * 2]
			var v1 := uv[i1 * 2 + 1]
			var u2 := uv[i2 * 2]
			var v2 := uv[i2 * 2 + 1]
			for py in range(by0, by1 + 1):
				var fy := py + 0.5
				for px in range(bx0, bx1 + 1):
					var o := py * N + px
					if dst[o] != 0:
						continue
					var fx := px + 0.5
					var w0 := ((y1 - y2) * (fx - x2) + (x2 - x1) * (fy - y2)) / den
					var w1 := ((y2 - y0) * (fx - x2) + (x0 - x2) * (fy - y2)) / den
					var w2 := 1.0 - w0 - w1
					if w0 < 0.0 or w1 < 0.0 or w2 < 0.0:
						continue
					if aw > 0:
						var tu := clampi(int((w0 * u0 + w1 * u1 + w2 * u2) * aw), 0, aw - 1)
						var tv := clampi(int((w0 * v0 + w1 * v1 + w2 * v2) * ah), 0, ah - 1)
						if ad[(tv * aw + tu) * 4 + 3] < 128:
							continue
					dst[o] = 1
	# сглаживание блоками ss × ss
	var f := PackedFloat32Array()
	var b := PackedFloat32Array()
	f.resize(n * n)
	b.resize(n * n)
	var inv := 1.0 / (ss * ss)
	for y in n:
		for x in n:
			var sf := 0
			var sb := 0
			for dy in ss:
				for dx in ss:
					var o := (y * ss + dy) * N + x * ss + dx
					sf += F[o]
					sb += B[o]
			f[y * n + x] = sf * inv
			b[y * n + x] = sb * inv
	var crown_row := clampi(int((oy - float(raw["stats"].get("crown_base", 0.0))) * k_px / ss), 0, n)
	return {"f": f, "b": b, "n": n, "crown_row": crown_row}


static func _alpha(tex: Texture2D) -> Array:
	if tex == null:
		return []
	var img := tex.get_image()
	if img == null:
		return []
	img = img.duplicate()
	if img.is_compressed():
		img.decompress()
	img.clear_mipmaps()
	img.convert(Image.FORMAT_RGBA8)
	return [img.get_data(), img.get_width(), img.get_height()]


## Кадр для растения (по LOD 0): середина и сторона квадрата, м.
static func frame_of(raw: Dictionary) -> Dictionary:
	var pos: PackedFloat32Array = raw["leaves"].get("pos", PackedFloat32Array()) if not (raw.get("leaves", {}) as Dictionary).is_empty() else PackedFloat32Array()
	var lo := Vector2(1e9, 1e9)
	var hi := Vector2(-1e9, -1e9)
	for key in ["bark", "leaves", "flowers"]:
		var m: Dictionary = raw.get(key, {})
		if m.is_empty():
			continue
		var p: PackedFloat32Array = m["pos"]
		for i in range(0, p.size(), 3):
			lo = Vector2(minf(lo.x, p[i]), minf(lo.y, p[i + 1]))
			hi = Vector2(maxf(hi.x, p[i]), maxf(hi.y, p[i + 1]))
	var s := maxf(hi.x - lo.x, hi.y - lo.y) * 1.08
	return {"c": (lo + hi) * 0.5, "s": s}


## Сравнение кандидата с эталоном (растры одного кадра): силуэт (размытие 3 × 3 > 0.2) — IoU в кроне; покрытие —
## средняя доля листвы в рамке силуэта эталона (кандидат / эталон); кора насквозь — доля пикселей силуэта эталона,
## где у эталона листва (≥ 0.5), а у кандидата видна кора без листвы; fill — доля силуэта эталона в его рамке (у
## редкой кроны — пучки, вайи — меньше: IoU силуэта там в основном шум растра).
## key — "f" (листва) или "b" (кора: голые лиственные зимой).
static func compare(ref: Dictionary, cand: Dictionary, key := "f") -> Dictionary:
	var n: int = ref["n"]
	var cr: int = ref["crown_row"]
	var sr := _sil(ref[key], n)
	var sc := _sil(cand[key], n)
	var inter := 0
	var uni := 0
	var nref := 0
	var x0 := n
	var x1 := -1
	var y0 := n
	var y1 := -1
	for y in cr:
		for x in n:
			var o := y * n + x
			var a := sr[o] != 0
			var b2 := sc[o] != 0
			inter += int(a and b2)
			uni += int(a or b2)
			if a:
				nref += 1
				x0 = mini(x0, x)
				x1 = maxi(x1, x)
				y0 = mini(y0, y)
				y1 = maxi(y1, y)
	var cov_r := 0.0
	var cov_c := 0.0
	var through := 0
	var ref_px := 0
	var fr: PackedFloat32Array = ref[key]
	var fc: PackedFloat32Array = cand[key]
	var bc: PackedFloat32Array = cand["b"] if key == "f" else PackedFloat32Array()
	for y in range(maxi(0, y0), mini(cr, y1 + 1)):
		for x in range(maxi(0, x0), x1 + 1):
			var o := y * n + x
			cov_r += fr[o]
			cov_c += fc[o]
			if fr[o] >= 0.5 and key == "f":
				ref_px += 1
				if bc[o] >= 0.5 and fc[o] < 0.25:
					through += 1
	return {"iou": float(inter) / maxf(1.0, uni), "cov": cov_c / maxf(1e-6, cov_r), "cov_ref": cov_r,
		"through": float(through) / maxf(1.0, ref_px),
		"fill": float(nref) / maxf(1.0, (x1 - x0 + 1) * (y1 - y0 + 1))}


static func _sil(f: PackedFloat32Array, n: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(n * n)
	for y in n:
		for x in n:
			var s := 0.0
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var yy := clampi(y + dy, 0, n - 1)
					var xx := clampi(x + dx, 0, n - 1)
					s += f[yy * n + xx]
			out[y * n + x] = 1 if s / 9.0 > 0.2 else 0
	return out
