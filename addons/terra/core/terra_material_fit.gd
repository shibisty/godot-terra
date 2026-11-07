@tool
class_name TerraMaterialFit
extends RefCounted
## TS6c: «подбор по образцу» (раздел 23.9). Присланную текстуру (фото или набор PBR-карт: цвет, нормали, высота)
## не накладываем, а ищем настройки рецепта лаборатории, которые дают похожий материал: картинку и пробный тайл
## рецепта описываем одинаковыми числами (C++ texture_stats / material_probe: энергия по полосам масштаба в метрах,
## эксцесс — редкие объекты против ровного шума, направленность, квантили яркости, цвета по долям яркости) и
## подбираем числа слоёв (высоты, размеры, плотности, покрытие…) поиском по образцу: на каждом проходе все
## параметры ± шаг параллельно (material_probe_batch), лучший шаг и сумма удачных; шаг уменьшается. Сначала
## грубо (256 текселей на тайл), затем точнее (512). Цвет — отдельно: подгонка градиента и цветов слоёв по цветам
## долей яркости (по каналу c' = a·c^g). Размер образца в метрах задаёт пользователь (без него масштаб не
## определить). Фото: освещение неизвестно — высота солнца тоже подбирается (не сохраняется).

const BANDS := [0.008, 0.016, 0.032, 0.064, 0.128, 0.256, 0.512]
## [разрешение тайла, начальный шаг (доля диапазона), проходов не больше]
const STAGES_FAST := [[256, 0.2, 6]]
const STAGES_NORMAL := [[256, 0.2, 10], [512, 0.07, 3]]
const STAGES_FINE := [[256, 0.2, 14], [512, 0.08, 6]]
const STAGES_TEST := [[128, 0.2, 2]]

## Подбираемые числа слоя: [ключ, "log" | "lin", мин, макс].
const FIT_KEYS := {
	"noise": [["amp", "log", 0.0002, 0.05], ["scale", "log", 0.01, 0.6], ["patchiness", "lin", 0.0, 1.0]],
	"scatter": [["amp", "log", 0.0003, 0.04], ["scale", "log", 0.002, 0.2], ["density", "log", 0.5, 5000.0],
		["patchiness", "lin", 0.0, 1.0], ["patch_scale", "log", 0.08, 0.7], ["clump", "lin", 0.0, 0.9],
		["softness", "lin", 0.0, 1.0]],
	"stamp": [["amp", "log", 0.001, 0.06], ["density", "log", 0.05, 6.0], ["flatten", "lin", 0.0, 1.0],
		["rim", "lin", 0.0, 1.0], ["plasticity", "lin", 0.0, 1.0]],
	"round": [["strength", "lin", 0.0, 1.0], ["radius", "log", 0.002, 0.04], ["patchiness", "lin", 0.0, 1.0]],
	"crumble": [["amp", "log", 0.0005, 0.05], ["scale", "log", 0.008, 0.3], ["density", "lin", 0.05, 1.5],
		["gain", "lin", 0.2, 1.0], ["softness", "lin", 0.0, 1.0], ["sink", "lin", 0.0, 0.8],
		["patchiness", "lin", 0.0, 1.0], ["patch_scale", "log", 0.08, 0.7], ["cluster", "lin", 0.0, 1.0],
		["clump", "lin", 0.0, 0.9], ["spread", "lin", 0.0, 1.0], ["edge", "lin", 0.0, 1.0],
		["soft_var", "lin", 0.0, 1.0]],
	"cracks": [["amp", "log", 0.0003, 0.03], ["scale", "log", 0.01, 0.4], ["width", "log", 0.001, 0.02]],
	"ripples": [["amp", "log", 0.0005, 0.03], ["scale", "log", 0.02, 0.4]],
	"grain": [["scale", "log", 0.0001, 0.008], ["density", "lin", 0.0, 1.0]],
	"smooth": [["strength", "lin", 0.0, 1.0]],
	"puddles": [["level", "lin", -0.06, 0.02]],
}
const FIT_GLOBALS := [["cavity_dark", "lin", 0.0, 1.0], ["variation", "lin", 0.0, 0.5], ["var_scale", "log", 0.05, 0.6],
	["roughness", "lin", 0.2, 1.0], ["wet_patch", "lin", 0.3, 1.0], ["wet_scale", "log", 0.12, 0.9],
	["wetness", "lin", 0.0, 1.0]]

var progress := 0.0              ## 0..1
var status := ""
var cancel := false
var evals := 0
var best_score := INF
var best_rec := {}
var best_image: Image = null     ## проба лучшего (для показа во время подбора)
var sun_el := 40.0
var amb_tint := Color(1, 1, 1)   ## фото: цвет рассеянного света (тени синее) — оценка по образцу, не сохраняется
var amb_level := 0.22            ## фото: сила рассеянного света (глубокие тени — мало), подбирается, не сохраняется
var log_lines: PackedStringArray = []
var _mutex := Mutex.new()


# ---------------- образец ----------------

## Тип карты по имени файла: "color", "normal", "height", "rough", "ao" или "".
static func classify(path: String) -> String:
	var n := path.get_file().get_basename().to_lower()
	var toks := PackedStringArray()
	var cur := ""
	for ch in n:
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9"):
			cur += ch
		else:
			if cur != "":
				toks.append(cur)
			cur = ""
	if cur != "":
		toks.append(cur)
	var kinds := {"normal": ["normal", "normalgl", "normaldx", "nrm", "nor", "norm", "nmap"],
		"height": ["height", "disp", "displacement", "depth", "bump", "heightmap", "parallax"],
		"rough": ["rough", "roughness", "rgh", "gloss", "glossiness"],
		"ao": ["ao", "occlusion", "ambientocclusion", "cavity"],
		"color": ["color", "colour", "albedo", "basecolor", "diffuse", "diff", "col", "base", "basecol"]}
	for t in toks:
		for k in kinds:
			if t in kinds[k]:
				return k
	return ""


static func _load_img(path: String) -> Image:
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return null
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	return img


## Образец из файлов: одна картинка (фото) или набор карт (цвет + нормали / высота …). width_m — ширина образца
## в метрах; height_range_m — размах карты высот (м), если она есть. Возвращает {} при ошибке.
## Цвет считается альбедо (без света), если рядом есть карта нормалей или высот, или имя говорит «albedo / basecolor».
static func load_target(paths: PackedStringArray, width_m: float, height_range_m := 0.05) -> Dictionary:
	var t := {"width_m": maxf(0.01, width_m), "height_range": height_range_m, "albedo": false, "files": {}}
	var leftovers := []
	for p in paths:
		var k := classify(p)
		if k == "" :
			leftovers.append(p)
			continue
		if not (t["files"] as Dictionary).has(k):
			t["files"][k] = p
	if not (t["files"] as Dictionary).has("color") and not leftovers.is_empty():
		t["files"]["color"] = leftovers[0]
	var f: Dictionary = t["files"]
	if not f.has("color"):
		return {}
	t["color"] = _load_img(f["color"])
	if t["color"] == null:
		return {}
	if f.has("normal"):
		t["normal"] = _load_img(f["normal"])
	if f.has("height"):
		t["height"] = _load_img(f["height"])
	var cn := str(f["color"]).get_file().to_lower()
	t["albedo"] = t.has("normal") or t.has("height") or cn.contains("albedo") or cn.contains("basecolor")
	t["native_mpp"] = float(t["width_m"]) / float((t["color"] as Image).get_width())
	return t


## Образец из готовой картинки (тесты, вставка): img — RGBA8.
static func target_from_image(img: Image, width_m: float, albedo := false) -> Dictionary:
	var c := img.duplicate() as Image
	if c.is_compressed():
		c.decompress()
	c.convert(Image.FORMAT_RGBA8)
	return {"width_m": width_m, "height_range": 0.05, "albedo": albedo, "files": {}, "color": c,
		"native_mpp": width_m / float(c.get_width())}


static func _resized(img: Image, width_m: float, mpp: float) -> Image:
	var w := maxi(16, int(round(width_m / mpp)))
	var h := maxi(16, int(round(float(w) * img.get_height() / img.get_width())))
	var r := img.duplicate() as Image
	r.resize(w, h, Image.INTERPOLATE_LANCZOS if w < img.get_width() else Image.INTERPOLATE_CUBIC)
	return r


## Статистика образца при шаге mpp (м на пиксель) — как у пробы того же разрешения.
static func analyze(t: Dictionary, mpp: float) -> Dictionary:
	var c := TerraNative.core()
	var bands := PackedFloat32Array(BANDS)
	var out := {}
	var col := _resized(t["color"], t["width_m"], mpp)
	out["lum"] = c.call("texture_stats", col.get_data(), col.get_width(), col.get_height(),
		{"mpp": mpp, "bands": bands})
	out["image"] = col
	if t.has("normal") and t["normal"] != null:
		var nm := _resized(t["normal"], t["width_m"], mpp)
		var w := nm.get_width()
		var h := nm.get_height()
		var d := nm.get_data()
		var sx := PackedFloat32Array()
		var sz := PackedFloat32Array()
		sx.resize(w * h)
		sz.resize(w * h)
		for i in w * h:
			var nx := d[i * 4] / 127.5 - 1.0
			var ny := d[i * 4 + 1] / 127.5 - 1.0
			var nz := maxf(0.15, d[i * 4 + 2] / 127.5 - 1.0)
			sx[i] = -nx / nz
			sz[i] = -ny / nz
		var a: Dictionary = c.call("texture_stats", sx, w, h, {"mpp": mpp, "bands": bands, "delight": false})
		var b: Dictionary = c.call("texture_stats", sz, w, h, {"mpp": mpp, "bands": bands, "delight": false})
		var e: PackedFloat32Array = a["e"]
		var eb: PackedFloat32Array = b["e"]
		for i in e.size():
			if e[i] >= 0.0 and eb[i] >= 0.0:
				e[i] += eb[i]
		a["e"] = e
		out["slope"] = a
	if t.has("height") and t["height"] != null:
		var hm := _resized(t["height"], t["width_m"], mpp)
		var w2 := hm.get_width()
		var h2 := hm.get_height()
		var d2 := hm.get_data()
		var hv := PackedFloat32Array()
		hv.resize(w2 * h2)
		var hr := float(t.get("height_range", 0.05))
		for i in w2 * h2:
			hv[i] = d2[i * 4] / 255.0 * hr
		out["height"] = c.call("texture_stats", hv, w2, h2, {"mpp": mpp, "bands": bands, "delight": false})
	return out


# ---------------- сравнение ----------------

## Насколько статистика пробы c не похожа на образец t (меньше — лучше). min_lambda — полосы короче не считаем
## (образец там размыт: его исходный шаг крупнее).
static func score(c: Dictionary, t: Dictionary, min_lambda := 0.0, with_color := true) -> float:
	var s := 0.0
	s += _score_stats(c["lum"], t["lum"], min_lambda, 1.0)
	if t.has("slope") and c.has("slope"):
		s += _score_stats(c["slope"], t["slope"], min_lambda, 1.0, false)
	if t.has("height") and c.has("height"):
		s += _score_stats(c["height"], t["height"], min_lambda, 0.6, false)
	if with_color:
		var a: PackedFloat32Array = c["lum"]["rgb"]
		var b: PackedFloat32Array = t["lum"]["rgb"]
		for q in 3:
			s += 0.5 * pow(log(maxf(1e-3, a[q]) / maxf(1e-3, b[q])), 2.0)
	return s


static func _score_stats(c: Dictionary, t: Dictionary, min_lambda: float, w: float, shape := true) -> float:
	var s := 0.0
	var ec: PackedFloat32Array = c["e"]
	var et: PackedFloat32Array = t["e"]
	var kc: PackedFloat32Array = c["k"]
	var kt: PackedFloat32Array = t["k"]
	var cc: PackedFloat32Array = c["c"]
	var ct: PackedFloat32Array = t["c"]
	for i in mini(ec.size(), et.size()):
		if BANDS[i] < min_lambda or ec[i] < 0.0 or et[i] < 0.0:
			continue
		s += w * pow(log(maxf(1e-12, ec[i]) / maxf(1e-12, et[i])), 2.0)
		s += w * 0.12 * pow(log(maxf(1.0, kc[i]) / maxf(1.0, kt[i])), 2.0)
		s += w * 1.5 * pow(cc[i] - ct[i], 2.0)
		if c.has("s") and t.has("s"):
			# асимметрия (тёмные щели против светлых точек), местная направленность (линии), связь масштабов (края)
			s += w * 0.8 * pow(clampf(c["s"][i], -3.0, 3.0) - clampf(t["s"][i], -3.0, 3.0), 2.0)
			s += w * 3.0 * pow(float(c["lc"][i]) - float(t["lc"][i]), 2.0)
			if float(c["x"][i]) >= -0.5 and float(t["x"][i]) >= -0.5:
				s += w * 1.5 * pow(float(c["x"][i]) - float(t["x"][i]), 2.0)
		if c.has("ve") and t.has("ve") and float(c["ve"][i]) >= 0.0 and float(t["ve"][i]) >= 0.0:
			# неоднородность: где гуще / реже (ровная россыпь против пятен)
			s += w * 2.0 * pow(log(maxf(0.05, c["ve"][i]) / maxf(0.05, t["ve"][i])), 2.0)
	if shape:
		var qc: PackedFloat32Array = c["q"]
		var qt: PackedFloat32Array = t["q"]
		for i in mini(qc.size(), qt.size()):
			s += w * 3.0 * pow(qc[i] - qt[i], 2.0)
		s += w * 30.0 * pow(float(c.get("hi", 0.0)) - float(t.get("hi", 0.0)), 2.0)
	return s


# ---------------- параметры ----------------

## Подбираемые числа рецепта: [{layer (−1 — общий), key, log, lo, hi}].
static func param_specs(rec: Dictionary) -> Array:
	var out := []
	var layers: Array = rec.get("layers", [])
	for i in layers.size():
		var L: Dictionary = layers[i]
		if L.get("enabled", true) == false:
			continue
		for k in FIT_KEYS.get(str(L.get("op", "")), []):
			out.append({"layer": i, "key": k[0], "log": k[1] == "log", "lo": k[2], "hi": k[3]})
	for k in FIT_GLOBALS:
		out.append({"layer": -1, "key": k[0], "log": k[1] == "log", "lo": k[2], "hi": k[3]})
	return out


static func _default_of(rec: Dictionary, sp: Dictionary) -> float:
	if int(sp["layer"]) < 0:
		for g in TerraMaterialLab.GLOBALS:
			if g[0] == sp["key"]:
				return float(rec.get(sp["key"], g[5]))
		return float(rec.get(sp["key"], 0.5))
	var L: Dictionary = rec["layers"][sp["layer"]]
	if L.has(sp["key"]):
		return float(L[sp["key"]])
	for p in TerraMaterialLab.PARAMS.get(str(L.get("op", "")), []):
		if p[0] == sp["key"]:
			return float(p[5])
	return float(sp["lo"])


## Значение → доля диапазона 0..1 и обратно.
static func to_unit(sp: Dictionary, v: float) -> float:
	var lo: float = sp["lo"]
	var hi: float = sp["hi"]
	if sp["log"]:
		return clampf(log(maxf(v, lo) / lo) / log(hi / lo), 0.0, 1.0)
	return clampf((v - lo) / (hi - lo), 0.0, 1.0)


static func from_unit(sp: Dictionary, x: float) -> float:
	var lo: float = sp["lo"]
	var hi: float = sp["hi"]
	x = clampf(x, 0.0, 1.0)
	if sp["log"]:
		return lo * pow(hi / lo, x)
	return lo + (hi - lo) * x


static func vector_of(rec: Dictionary, specs: Array) -> PackedFloat32Array:
	var x := PackedFloat32Array()
	for sp in specs:
		x.append(to_unit(sp, _default_of(rec, sp)))
	return x


static func apply_vector(rec: Dictionary, specs: Array, x: PackedFloat32Array) -> Dictionary:
	var r := rec.duplicate(true)
	for i in specs.size():
		var sp: Dictionary = specs[i]
		var v := from_unit(sp, x[i])
		if int(sp["layer"]) < 0:
			r[sp["key"]] = v
		else:
			r["layers"][sp["layer"]][sp["key"]] = v
	return r


# ---------------- цвет ----------------

## Подогнать цвета рецепта (градиент и цвета слоёв) по цветам долей яркости. Яркость — общая гамма и усиление
## (c·(a·L^g)/L — оттенок цвета сохраняется), баланс белого — по каналу; за один вызов не больше ±15 % по каналу и
## гамма 0.75..1.33 (иначе повторные шаги раскачивают: цвета слоёв уходили в синеву).
static func fit_colors(rec: Dictionary, cand_bins: PackedFloat32Array, target_bins: PackedFloat32Array) -> Dictionary:
	var r := rec.duplicate(true)
	var nb := mini(cand_bins.size(), target_bins.size()) / 3
	if nb < 2:
		return r
	var lum := func(b: PackedFloat32Array, i: int) -> float:
		return maxf(0.004, 0.2126 * b[i * 3] + 0.7152 * b[i * 3 + 1] + 0.0722 * b[i * 3 + 2])
	var sx := 0.0
	var sy := 0.0
	var sxx := 0.0
	var sxy := 0.0
	for b in nb:
		var x := log(lum.call(cand_bins, b))
		var y := log(lum.call(target_bins, b))
		sx += x
		sy += y
		sxx += x * x
		sxy += x * y
	var den := nb * sxx - sx * sx
	var gg := clampf((nb * sxy - sx * sy) / den if absf(den) > 1e-9 else 1.0, 0.75, 1.33)
	var la := (sy - gg * sx) / nb
	var wb := [1.0, 1.0, 1.0]
	for q in 3:
		var acc := 0.0
		for b in nb:
			acc += log(maxf(0.004, target_bins[b * 3 + q]) / lum.call(target_bins, b)) - \
				log(maxf(0.004, cand_bins[b * 3 + q]) / lum.call(cand_bins, b))
		wb[q] = clampf(exp(acc / nb), 0.85, 1.18)
	var conv := func(c: Color) -> Color:
		var L := maxf(0.004, 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b)
		var k := exp(la) * pow(L, gg) / L
		return Color(clampf(c.r * k * wb[0], 0.0, 1.0), clampf(c.g * k * wb[1], 0.0, 1.0), clampf(c.b * k * wb[2], 0.0, 1.0))
	var stops: Array = r.get("gradient", [])
	for s in stops:
		s[1] = "#" + (conv.call(TerraMaterialLab._col(s[1])) as Color).to_html(false)
	for L in r.get("layers", []):
		if L is Dictionary and L.has("color"):
			L["color"] = "#" + (conv.call(TerraMaterialLab._col(L["color"])) as Color).to_html(false)
	return r


## Фото: оттенок тёмных долей против светлых — цвет света неба в тенях (солнце — белое). Иначе подгонка цвета
## альбедо тянет весь материал в синеву (тени на фото синее).
static func ambient_tint(bins: PackedFloat32Array) -> Color:
	var nb := bins.size() / 3
	if nb < 4:
		return Color(1, 1, 1)
	var d := Vector3(bins[0], bins[1], bins[2]) + Vector3(bins[3], bins[4], bins[5])
	var b := Vector3(bins[(nb - 1) * 3], bins[(nb - 1) * 3 + 1], bins[(nb - 1) * 3 + 2]) + \
		Vector3(bins[(nb - 2) * 3], bins[(nb - 2) * 3 + 1], bins[(nb - 2) * 3 + 2])
	var r := Vector3(d.x / maxf(b.x, 1e-4), d.y / maxf(b.y, 1e-4), d.z / maxf(b.z, 1e-4))
	var l := 0.2126 * r.x + 0.7152 * r.y + 0.0722 * r.z
	r /= maxf(l, 1e-4)
	return Color(clampf(r.x, 0.6, 1.6), clampf(r.y, 0.6, 1.6), clampf(r.z, 0.6, 1.6))


## Диапазон высот цвета (и POM) — по квантилям высот пробы, с запасом.
static func fit_height_range(rec: Dictionary, hq: PackedFloat32Array) -> Dictionary:
	if hq.size() < 7:
		return rec
	var lo := hq[0]
	var hi := hq[6]
	var span := maxf(0.002, hi - lo)
	var r := rec.duplicate(true)
	r["height_range"] = [snappedf(lo - span * 0.35, 0.0005), snappedf(hi + span * 0.35, 0.0005)]
	return r


# ---------------- подбор ----------------

func _probe(recs: Array, res: int, mode: int, slopes: bool, image := false) -> Array:
	var nd := []
	for r in recs:
		nd.append(TerraMaterialLab.to_native(r, res))
	var out: Array = TerraNative.core().call("material_probe_batch", nd, {"bands": PackedFloat32Array(BANDS),
		"mode": mode, "sun_el": sun_el, "sun_az": 315.0, "slopes": slopes, "image": image, "amb": amb_tint,
		"amb_level": amb_level})
	evals += recs.size()
	return out


func _log(s: String) -> void:
	_mutex.lock()
	status = s
	log_lines.append(s)
	_mutex.unlock()


## Шаблон: из списка рецептов (id) — самый похожий на образец (по строению, без цвета).
func pick_template(t: Dictionary, ids: Array) -> String:
	var mode := 1 if t.get("albedo", false) else 0
	var recs := []
	for id in ids:
		recs.append(TerraMaterialLab.recipe(id))
	var mpp := float(recs[0].get("tile_m", 2.0)) / 256.0
	var ta := analyze(t, mpp)
	var pr := _probe(recs, 256, mode, ta.has("slope"))
	var best := ""
	var bs := INF
	for i in ids.size():
		var mpp_i := float(recs[i].get("tile_m", 2.0)) / 256.0
		var tai := ta if is_equal_approx(mpp_i, mpp) else analyze(t, mpp_i)
		var s := score(pr[i], tai, float(t.get("native_mpp", 0.0)) * 6.0, false)
		if s < bs:
			bs = s
			best = ids[i]
	return best


## Подобрать рецепт к образцу t (load_target). opts: quality ("fast" | "normal" | "fine"), add_crumble (добавить
## слой «рыхлая земля», если его нет — подбор сам решит, нужен ли он). Долго (десятки проб) — из потока.
## Результат: {"recipe", "score", "evals", "sun_el", "image" (проба), "target_image"}.
func run(rec0: Dictionary, t: Dictionary, opts := {}) -> Dictionary:
	cancel = false
	evals = 0
	var rec := rec0.duplicate(true)
	rec.erase("extends")
	var albedo: bool = t.get("albedo", false)
	var mode := 1 if albedo else 0
	sun_el = 40.0
	amb_tint = Color(1, 1, 1)
	amb_level = 0.22
	if opts.get("add_crumble", true):
		var has := false
		for L in rec.get("layers", []):
			if L is Dictionary and str(L.get("op", "")) == "crumble" and L.get("enabled", true) != false:
				has = true
		if not has:
			var layers: Array = rec.get("layers", [])
			layers.insert(mini(1, layers.size()), {"id": "crumble", "op": "crumble", "scale": 0.04, "amp": 0.004,
				"octaves": 4, "density": 0.5, "gain": 0.6, "lacunarity": 1.8})
			rec["layers"] = layers
	# консистенция — начать с умеренной (с нуля поиск её не находит: малый шаг почти не меняет картинку)
	if not rec.has("wet_patch"):
		rec["wet_patch"] = 0.5
	if float(rec.get("wetness", -1.0)) < 0.0:
		rec["wetness"] = 0.4
	var stages: Array = opts.get("stages", {"fast": STAGES_FAST, "fine": STAGES_FINE, "test": STAGES_TEST}.get(
		str(opts.get("quality", "normal")), STAGES_NORMAL))
	var specs := param_specs(rec)
	var fit_sun := not albedo
	var x := vector_of(rec, specs)
	if fit_sun:
		x.append(inverse_lerp(20.0, 70.0, sun_el))
	var min_lambda := float(t.get("native_mpp", 0.0)) * 6.0
	var total := 0
	for st in stages:
		total += int(st[2])
	var done := 0
	var ta := {}
	for si in stages.size():
		var st: Array = stages[si]
		var res: int = st[0]
		var step: float = st[1]
		var mpp := float(rec.get("tile_m", 2.0)) / res
		ta = analyze(t, mpp)
		var slopes := ta.has("slope")
		if not albedo:
			amb_tint = ambient_tint(ta["lum"]["bins"])
		_log("Этап %d: тайл %d², шаг %.1f мм; образец %d×%d" % [si + 1, res, mpp * 1000.0,
			(ta["image"] as Image).get_width(), (ta["image"] as Image).get_height()])
		# цвет и диапазон высот — до поиска (иначе строение подстраивается под чужой цвет)
		rec = _color_pass(apply_vector(rec, specs, x), ta, res, mode, slopes, 2)
		var cur := _eval_x(rec, specs, x, fit_sun, res, mode, slopes, ta, min_lambda)
		var cur_s: float = cur[0]
		_set_best(cur_s, apply_vector(rec, specs, x), cur[1])
		for sweep in int(st[2]):
			if cancel:
				break
			# все параметры ± шаг — одной пачкой
			var cands := []
			var xs := []
			for i in x.size():
				for sg in [-1.0, 1.0]:
					var xn := x.duplicate()
					xn[i] = clampf(xn[i] + sg * step, 0.0, 1.0)
					if absf(xn[i] - x[i]) < 1e-5:
						continue
					xs.append([i, xn])
			var recs := []
			var els := []
			for c in xs:
				var xn: PackedFloat32Array = c[1]
				recs.append(apply_vector(rec, specs, xn.slice(0, specs.size())))
				els.append(lerpf(20.0, 70.0, xn[x.size() - 1]) if fit_sun else sun_el)
			var scores := _batch_scores(recs, els, res, mode, slopes, ta, min_lambda)
			var best_i := -1
			var best_s := cur_s
			var combo := x.duplicate()
			var improved := 0
			for k in xs.size():
				if scores[k] < cur_s - 1e-6:
					var i: int = xs[k][0]
					combo[i] = (xs[k][1] as PackedFloat32Array)[i]
					improved += 1
				if scores[k] < best_s:
					best_s = scores[k]
					best_i = k
			if best_i >= 0:
				var xb: PackedFloat32Array = xs[best_i][1]
				# сумма удачных шагов — часто ещё лучше
				if improved > 1:
					var cs := _eval_x(rec, specs, combo, fit_sun, res, mode, slopes, ta, min_lambda)
					if cs[0] < best_s:
						xb = combo
						best_s = cs[0]
				x = xb
				cur_s = best_s
				if fit_sun:
					sun_el = lerpf(20.0, 70.0, x[x.size() - 1])
			else:
				step *= 0.5
			done += 1
			progress = float(done) / float(total)
			_log("Этап %d, проход %d: несходство %.3f, шаг %.3f, проб %d" % [si + 1, sweep + 1, cur_s, step, evals])
			if cur_s < best_score:
				var rb := apply_vector(rec, specs, x)
				_set_best(cur_s, rb, null)
			if step < 0.01:
				break
		rec = apply_vector(rec, specs, x)
		rec = _color_pass(rec, ta, res, mode, slopes, 3)
		if cancel:
			break
	# итог: последний цвет, картинка пробы
	var fin := _probe([rec], int(stages[stages.size() - 1][0]), mode, ta.has("slope"), true)
	var fs := score(fin[0], ta, min_lambda)
	var img := Image.create_from_data(fin[0]["w"], fin[0]["h"], false, Image.FORMAT_RGBA8, fin[0]["image"])
	_set_best(fs, rec, img)
	progress = 1.0
	_log("Готово: несходство %.3f, проб %d%s" % [fs, evals, (", солнце %.0f°" % sun_el) if fit_sun else ""])
	return {"recipe": rec, "score": fs, "evals": evals, "sun_el": sun_el, "image": img, "target_image": ta["image"]}


func _set_best(s: float, rec: Dictionary, img: Variant) -> void:
	_mutex.lock()
	if s <= best_score or img != null:
		best_score = s
		best_rec = rec.duplicate(true)
		if img != null:
			best_image = img
	_mutex.unlock()


func get_best() -> Array:
	_mutex.lock()
	var r := [best_score, best_rec.duplicate(true), best_image, status, progress]
	_mutex.unlock()
	return r


func _eval_x(rec: Dictionary, specs: Array, x: PackedFloat32Array, fit_sun: bool, res: int, mode: int, slopes: bool,
		ta: Dictionary, min_lambda: float) -> Array:
	var r := apply_vector(rec, specs, x.slice(0, specs.size()))
	var el := lerpf(20.0, 70.0, x[x.size() - 1]) if fit_sun else sun_el
	var keep := sun_el
	sun_el = el
	var pr := _probe([r], res, mode, slopes, true)
	sun_el = keep
	var img := Image.create_from_data(pr[0]["w"], pr[0]["h"], false, Image.FORMAT_RGBA8, pr[0]["image"])
	return [score(pr[0], ta, min_lambda), img]


func _batch_scores(recs: Array, els: Array, res: int, mode: int, slopes: bool, ta: Dictionary,
		min_lambda: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(recs.size())
	# пробы с одной высотой солнца — одной пачкой
	var groups := {}
	for i in recs.size():
		var k := snappedf(float(els[i]), 0.01)
		if not groups.has(k):
			groups[k] = []
		groups[k].append(i)
	var keep := sun_el
	for k in groups:
		sun_el = k
		var idx: Array = groups[k]
		var sub := []
		for i in idx:
			sub.append(recs[i])
		var pr := _probe(sub, res, mode, slopes)
		for j in idx.size():
			out[idx[j]] = score(pr[j], ta, min_lambda)
	sun_el = keep
	return out


## Цвет: несколько шагов подгонки по цветам долей яркости; диапазон высот — по пробе.
func _color_pass(rec: Dictionary, ta: Dictionary, res: int, mode: int, slopes: bool, iters: int) -> Dictionary:
	var r := rec
	var pr := _probe([r], res, mode, slopes)
	r = fit_height_range(r, pr[0]["height"]["q"])
	if mode == 0:
		# глубина теней фото: сила рассеянного света — перебором (в тени на фото мелочь пропадает)
		var keep := amb_level
		var best := INF
		for al in [0.05, 0.09, 0.14, 0.22, 0.32]:
			amb_level = al
			var sc := score(_probe([r], res, mode, slopes)[0], ta)
			if sc < best:
				best = sc
				keep = al
		amb_level = keep
	pr = _probe([r], res, mode, slopes)
	var cur := score(pr[0], ta)
	for it in iters:
		if cancel:
			break
		var r2 := fit_colors(r, pr[0]["lum"]["bins"], ta["lum"]["bins"])
		var pr2 := _probe([r2], res, mode, slopes)
		var s2 := score(pr2[0], ta)
		if s2 >= cur:
			break      # цвет лучше не стал — оставить
		r = r2
		pr = pr2
		cur = s2
	return r
