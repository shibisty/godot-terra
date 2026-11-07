@tool
class_name TerraVolumeFit
extends RefCounted
## M3: подбор объёма коры (TerraVolume) по фото. Фото и «фото» бейка (цвет × небо × AO + солнце × тень по горизонту)
## описываются одной статистикой (TerraMaterialFit.analyze: энергия по полосам масштаба в метрах, пятнистость,
## направленность, асимметрия — тёмные щели, квантили, цвета по долям яркости) и сравниваются (TerraMaterialFit.score).
## Форма — случайный спуск по признакам объёма на малом разрешении, затем цвета: тёмные доли → щели, светлые → верх.
##   var r := TerraVolumeFit.fit_photo("res://photos/bark_pine.png", 0.3, TerraVolume.preset("pine"), 40)
##   r["params"] — признаки для TerraVolume.bake, r["score"], r["history"]

## Подбираемые признаки: [ключ, нижняя, верхняя, логарифмическая шкала]
const SPECS := [
	["plate", 0.006, 0.08, true], ["ridge", 1.0, 5.0, false], ["aspect", 1.0, 9.0, true],
	["fissure_depth", 0.004, 0.035, true], ["fissure_w", 0.0006, 0.012, true], ["v_shape", 0.0, 1.0, false], ["undercut", 0.0, 0.006, false],
	["fragment", 0.0, 1.0, false], ["warp", 0.0, 0.8, false], ["plate_hvar", 0.0005, 0.008, true],
	["dome", 0.0005, 0.01, true], ["strands", 0.0, 0.002, false], ["branch", 0.0, 1.0, false],
	["flake", 0.0, 1.0, false], ["ribbons", 0.0, 0.8, false], ["fibre_contrast", 0.0, 1.0, false],
	["streak_mix", 0.0, 1.0, false], ["color_var", 0.0, 0.35, false], ["weather", 0.0, 1.0, false],
	["plate_noise", 0.0002, 0.004, true], ["sec_depth", 0.1, 0.9, false], ["sec_w", 0.4, 2.0, false],
	["shoulder", 0.0005, 0.006, true], ["jitter", 0.3, 1.0, false],
	["block_h", 0.0, 0.008, false], ["tilt", 0.0, 0.15, false], ["scales", 0.0, 0.6, false],
	# свет снимка — тоже подбирается (боковое солнце или пасмурно)
	["render_az", 0.0, 6.2831853, false], ["render_el", 0.25, 1.4, false], ["render_amb", 0.25, 0.9, false],
]
## Берёза — свои признаки (береста, пятна, чечевички)
const SPECS_BIRCH := [
	["patches", 0.05, 0.6, false], ["lenticels", 0.1, 1.0, false], ["lenticel_len", 0.004, 0.03, true],
	["lenticel_gap", 0.004, 0.03, true], ["plate", 0.006, 0.05, true], ["fissure_depth", 0.003, 0.02, true],
	["fissure_w", 0.0006, 0.005, true], ["aspect", 0.5, 4.0, true], ["warp", 0.0, 0.8, false],
	["color_var", 0.0, 0.3, false], ["render_az", 0.0, 6.2831853, false], ["render_el", 0.25, 1.4, false],
	["render_amb", 0.25, 0.9, false],
]

const SUN_AZ := 0.6
const SUN_EL := 0.7
const AMB := 0.7


static func _to_u(sp: Array, v: float) -> float:
	if sp[3]:
		return clampf(log(maxf(v, 1e-6) / sp[1]) / log(sp[2] / sp[1]), 0.0, 1.0)
	return clampf((v - sp[1]) / (sp[2] - sp[1]), 0.0, 1.0)


static func _from_u(sp: Array, u: float) -> float:
	u = clampf(u, 0.0, 1.0)
	if sp[3]:
		return sp[1] * pow(sp[2] / sp[1], u)
	return lerpf(sp[1], sp[2], u)


## «Фото» бейка: изображение RGBA8 и шаг (м на пиксель).
static func render(params: Dictionary, res := 128) -> Dictionary:
	var p := params.duplicate()
	p["res"] = res
	p["ao_rays"] = 10
	p["render_az"] = float(params.get("render_az", SUN_AZ))
	p["render_el"] = float(params.get("render_el", SUN_EL))
	p["render_amb"] = float(params.get("render_amb", AMB))
	var r := TerraVolume.bake_raw(p)
	if r.is_empty():
		return {}
	var img := Image.create_from_data(r["w"], r["h"], false, Image.FORMAT_RGBA8, r["render"])
	return {"image": img, "mpp": float(r["texel"])}


static func _stats(img: Image, mpp: float) -> Dictionary:
	var c := TerraNative.core()
	return {"lum": c.call("texture_stats", img.get_data(), img.get_width(), img.get_height(),
		{"mpp": mpp, "bands": PackedFloat32Array(TerraMaterialFit.BANDS)})}


static func _score(params: Dictionary, tstats: Dictionary, min_lambda: float, res: int) -> Array:
	var rr := render(params, res)
	if rr.is_empty():
		return [1e9, {}]
	var cs := _stats(rr["image"], rr["mpp"])
	return [TerraMaterialFit.score(cs, tstats, min_lambda, true), cs]


## Цвета: оттенок — прямо из фото (светлые доли → верх, средние → полосы, тёмные → щели), яркость — поправкой
## по отношению долей фото и пробы (не копится: оттенок каждый раз берётся из фото).
static func fit_colors(params: Dictionary, cand_bins: PackedFloat32Array, target_bins: PackedFloat32Array) -> Dictionary:
	var p := params.duplicate()
	var nb := mini(cand_bins.size(), target_bins.size()) / 3
	if nb < 4:
		return p
	var avg := func(b: PackedFloat32Array, b0: int, b1: int) -> Vector3:
		var acc := Vector3.ZERO
		for i in range(b0, b1):
			acc += Vector3(b[i * 3], b[i * 3 + 1], b[i * 3 + 2])
		return acc / maxf(1, b1 - b0)
	var L := func(v: Vector3) -> float:
		return maxf(0.004, 0.2126 * v.x + 0.7152 * v.y + 0.0722 * v.z)
	var adj := func(key: String, b0: int, b1: int, def: Color) -> void:
		var tv: Vector3 = avg.call(target_bins, b0, b1)
		var cv: Vector3 = avg.call(cand_bins, b0, b1)
		var c: Color = p.get(key, def)
		var cl: float = L.call(Vector3(c.r, c.g, c.b))
		var k := clampf(L.call(tv) / L.call(cv), 0.7, 1.4)
		var hue: Vector3 = tv / L.call(tv)
		var nl := clampf(cl * k, 0.02, 0.9)
		p[key] = Color(clampf(hue.x * nl, 0.0, 1.0), clampf(hue.y * nl, 0.0, 1.0), clampf(hue.z * nl, 0.0, 1.0))
	adj.call("c_top", nb / 2, nb, Color(0.45, 0.4, 0.34))
	adj.call("c_streak", nb / 4, nb * 3 / 4, Color(0.3, 0.24, 0.18))
	adj.call("c_fissure", 0, maxi(1, nb / 4), Color(0.18, 0.13, 0.1))
	return p


## Подбор: фото (путь или Image), ширина фото в метрах, начальные признаки, число проб формы.
static func fit_photo(photo: Variant, width_m: float, start: Dictionary, iters := 40, res := 112, seed := 1,
		radius := 0.15) -> Dictionary:
	var img: Image = photo if photo is Image else Image.load_from_file(ProjectSettings.globalize_path(str(photo)))
	if img == null:
		return {}
	var t := TerraMaterialFit.target_from_image(img, width_m)
	var p0 := start.duplicate()
	var mpp := float(p0.get("size_x", 0.3)) / res
	var ta := TerraMaterialFit.analyze(t, mpp)
	var tstats := {"lum": ta["lum"]}
	var min_lambda := maxf(2.5 * float(t["native_mpp"]), 2.5 * mpp)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var best := p0
	var r0 := _score(best, tstats, min_lambda, res)
	var best_s: float = r0[0]
	# сначала цвета (иначе форма подстраивается под чужую яркость)
	for k in 2:
		best = fit_colors(best, r0[1]["lum"]["bins"], tstats["lum"]["bins"])
		r0 = _score(best, tstats, min_lambda, res)
	best_s = r0[0]
	var hist := [best_s]
	var stepu := 0.08
	var specs: Array = []
	for sp in (SPECS_BIRCH if float(p0.get("patches", 0.0)) > 0.0 else SPECS):
		# признаки, которых у породы нет (чешуи, ленты, блоки), не включаются подбором
		if sp[0] in ["scales", "ribbons", "block_h", "tilt", "flake"] and float(p0.get(sp[0], 0.0)) <= 0.0:
			continue
		specs.append(sp)
	# форма — только рядом с пресетом породы (±radius в долях шкалы): статистика не различает «объём» и
	# «рисунок линиями», без привязки к пресету подбор уходит в похожие по числам, но не по виду
	var u0 := {}
	for sp in specs:
		u0[sp[0]] = _to_u(sp, float(p0.get(sp[0], _from_u(sp, 0.5))))
	# свет — сначала перебором по сторонам и высоте (дальше уточняется спуском)
	for az in [0.0, 1.57, 3.14, 4.71]:
		# не выше ~40°: свет сверху «съедает» рельеф, статистика его любит, а глаз — нет
		for el in [0.4, 0.7]:
			var c0 := best.duplicate()
			c0["render_az"] = az
			c0["render_el"] = el
			var rl := _score(c0, tstats, min_lambda, res)
			if rl[0] < best_s:
				best = c0
				best_s = rl[0]
	hist.append(best_s)
	for it in iters:
		var cand := best.duplicate()
		var n := 1 + rng.randi() % 3
		for j in n:
			var sp: Array = specs[rng.randi() % specs.size()]
			var u := _to_u(sp, float(cand.get(sp[0], _from_u(sp, 0.5)))) + rng.randfn(0.0, stepu)
			if not str(sp[0]).begins_with("render_"):
				u = clampf(u, float(u0[sp[0]]) - radius, float(u0[sp[0]]) + radius)
			cand[sp[0]] = _from_u(sp, u)
		var r := _score(cand, tstats, min_lambda, res)
		if r[0] < best_s:
			best = fit_colors(cand, r[1]["lum"]["bins"], tstats["lum"]["bins"])
			best_s = _score(best, tstats, min_lambda, res)[0]
		hist.append(best_s)
		stepu = maxf(0.03, stepu * 0.98)
	return {"params": best, "score": best_s, "history": hist, "target": ta["image"]}
