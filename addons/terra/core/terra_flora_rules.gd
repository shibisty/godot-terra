@tool
class_name TerraFloraRules
extends RefCounted
## VP8 (claude/veg_perf_plan.md): правила флоры мира — единый источник размещения растений по всему миру: пояс
## (biome) в точке — по высоте над морем и уклону (грубый уровень высот bio_level), шумам крупного масштаба (поляны,
## сырость, сады и поля, рощи) и теплу (сторона света); пояс → состав, густота, размер, варианты видов по ярусам
## (canopy — деревья, under — подлесок и кусты, herb — травы и цветы). Размещение — детерминированное: сетка яруса
## (шаг step, сдвиг в клетке по хешу), хеш клетки → пояс, есть ли растение, вид, вариант, размер, поворот.
## Водоёмы (пруды, set_waters) — свой состав трав (water: кувшинки, кубышка, водоросли, тростник, рогоз) по глубине.
## Одни данные — три вычислителя: GPU (shaders/terra_flora.glsl.inc: деревья TerraFloraTrees, травы TerraGrass, карта
## полога), ЦП (здесь: коллизия стволов, проверки, оценки; повторяет GLSL построчно), дальше (M2) — C++ полога
## регионами. Данные — пресет presets/flora.json (+ свои в res://presets/my_flora.json), упаковка — pack():
## PackedFloat32Array из vec4 (раскладка — у pack; её читают terra_flora.glsl.inc и будущий C++).
## Хеш — 32-бит (lowbias32, как у травы на GPU): на ЦП — целые с маской 2^32; вещественные — float32 на GPU и
## float64 здесь: решения у самого порога (≈0.1–0.3 % точек) могут разойтись.
## VP9: ярусы pole (жердняк и подрост — молодые деревья видов пояса под пологом) и debris (мёртвая древесина и камни:
## валежник, пни, ветки, валуны, сухостой); куртины — густота яруса × clump (шум pb: чащи и прогалины; полог — наоборот:
## крупные деревья там, где подроста меньше); мелкие пятна трав — вход pa; растения не у стволов (canopy, pole) —
## по радиусу яруса или вида (валежник — дальше).

const PRESETS_PATH := "res://addons/terra/presets/flora.json"
const USER_PATH := "res://presets/my_flora.json"
const INPUTS := ["alt", "slope", "clear", "wet", "orch", "warm", "ga", "gb", "pa", "pb"]
const LAYERS := ["canopy", "under", "herb", "pole", "debris"]
const CANOPY := 0
const UNDER := 1
const HERB := 2
const POLE := 3              ## VP9: жердняк и подрост (молодые деревья видов пояса)
const DEBRIS := 4            ## VP9: мёртвая древесина и камни
const WOODY_LAYERS := [CANOPY, UNDER, POLE, DEBRIS]
const HABITATS := ["land", "shore", "submerged", "float"]
const HEADER := 12           ## vec4 заголовка
const BIOME_V4 := 7          ## vec4 на пояс
const ENTRY_V4 := 2          ## vec4 на запись состава
const MAX_FACTORS := 3
const MAX_VARIANTS := 8
const MAX_WATERS := 8
const MAX_CLEARINGS := 8
const NO_WATER := -1.0e9     ## глубина «воды нет»
const M32 := 0xffffffff
## Сдвиги хеша клетки для решений (как в terra_flora.glsl.inc)
const C_JX := 0xa511e9b3
const C_JZ := 0x63d83595
const C_BIOME := 0x68e31da4
const C_KEEP := 0x1b873593
const C_SPECIES := 0x9e3779b9
const C_VAR := 0x2545f491
const C_SCALE := 0x7f4a7c15
const C_ROT := 0x165667b1
const C_HERB := 0x4cf5ad43
const C_CLEAR := 0x6c8e9cf5

var id := ""
var name := ""
var data := {}
## Виды правил по порядку (глобальный номер — индекс): {id, form ("tree" / "shrub" / "herb"), group, habitat,
## variants: [{age, vitality, seed}], layers: {ярус: true}}
var species: Array = []
var species_index := {}      ## id → номер
## Пояса стопки по приоритету: [{id, name, when, layers: [{density, entries: [...]}]}]; после них — состав водоёмов
## (water, если есть в пресете: в стопке не участвует).
var biomes: Array = []
var water_biome := {}
var sea_level := 0.0
var bio_level := 4
var seed := 1
var steps := [7.0, 3.5, 0.45, 4.0, 8.0]        ## шаг сетки яруса, м
var jitters := [0.75, 0.8, 1.0, 0.8, 0.85]
var layer_seeds := [0, 0, 0, 0, 0]
var under_clear := 2.2
var pole_clear := 2.0         ## VP9: жердь — не ближе к стволу дерева canopy, м
var debris_clear := 1.2       ## VP9: мёртвая древесина и камни — не ближе к стволу (у вида может быть больше: clear)
var under_pole_clear := 1.0   ## VP9: подлесок — не ближе к жерди, м
## VP9: куртины — сила шума по ярусу (0 — ровно; 1 — чащи и прогалины: густота × 0..2.5)
var clumps := [0.0, 0.0, 0.0, 0.0, 0.0]
## GR1 (god_rays_plan.md, просветы полога): доля площади леса без деревьев полога - окна (шум pb, ~20 м; край мягкий).
## Замер test/gap_probe.gd (ядро широколиственного леса, солнце 35°): без окон земли под солнцем 1%, небо сверху 2.5%.
var canopy_gaps := 0.0
## VP9: густота древесных ярусов × (качество: подлесок, жердняк, мёртвая древесина реже) — не в данных правил: GPU
## получает её параметром прохода (TerraFloraTrees.layer_density), ЦП — отсюда.
var layer_k := [1.0, 1.0, 1.0, 1.0, 1.0]
var herb_variants := 2
var herb_age := [0.6, 1.0]
var herb_vitality := [0.7, 1.0]
## Водоёмы (пруды): [Vector4(x, z мира, радиус, уровень)] — глубина воды в точке = уровень − земля (ближе радиуса).
var waters: Array = []
## Поляны (без деревьев и кустов; травы — как в поясе): [Vector3(x, z мира, радиус)] — край мягкий (от 0.7 радиуса).
var clearings: Array = []
## 13.11: срубленные и сломанные деревья — точки кандидатов (мир x, z), которых больше нет (дерево заменено своей сеткой:
## пень, сломанное, падающее). В упаковке — после полян, радиус < 0 (точное совпадение места кандидата). Подпись правил
## не меняют (иначе — перестройка карт и травы): лес следит за cut_version.
const MAX_CUTS := 96
var cuts: Array = []
var cut_version := 0
var _packed := PackedFloat32Array()
var _sig := ""

# ---------------- загрузка ----------------

static var _presets := {}


## Пресеты флоры (встроенные + свои из res://presets/my_flora.json, свои перекрывают по id).
static func presets() -> Dictionary:
	if _presets.is_empty():
		for p in [PRESETS_PATH, USER_PATH]:
			if not FileAccess.file_exists(p):
				continue
			var j = JSON.parse_string(FileAccess.get_file_as_string(p))
			if j is Dictionary and (j as Dictionary).get("presets") is Dictionary:
				for k in j["presets"]:
					_presets[k] = j["presets"][k]
	return _presets


static func load_preset(pid := "island") -> TerraFloraRules:
	var d: Dictionary = presets().get(pid, {})
	if d.is_empty():
		push_warning("TerraFloraRules: нет пресета флоры «%s»" % pid)
		return null
	var r := from_dict(d)
	r.id = pid
	return r


static func from_dict(d: Dictionary) -> TerraFloraRules:
	var r := TerraFloraRules.new()
	r._parse(d.duplicate(true))
	return r


func _parse(d: Dictionary) -> void:
	data = d
	name = str(d.get("name", id))
	sea_level = float(d.get("sea_level", 0.0))
	bio_level = int(d.get("bio_level", 4))
	seed = int(d.get("seed", 1)) & 0xffffff
	var ly: Dictionary = d.get("layers", {})
	for li in LAYERS.size():
		var L: Dictionary = ly.get(LAYERS[li], {})
		steps[li] = maxf(0.05, float(L.get("step", steps[li])))
		jitters[li] = clampf(float(L.get("jitter", jitters[li])), 0.0, 1.0)
		layer_seeds[li] = (seed * 7 + li * 1013 + 17) & 0xffffff
	under_clear = float((ly.get("under", {}) as Dictionary).get("clear", under_clear))
	under_pole_clear = float((ly.get("under", {}) as Dictionary).get("pole_clear", under_pole_clear))
	pole_clear = float((ly.get("pole", {}) as Dictionary).get("clear", pole_clear))
	debris_clear = float((ly.get("debris", {}) as Dictionary).get("clear", debris_clear))
	for li in LAYERS.size():
		clumps[li] = clampf(float((ly.get(LAYERS[li], {}) as Dictionary).get("clump", 0.0)), 0.0, 2.0)
	canopy_gaps = clampf(float((ly.get("canopy", {}) as Dictionary).get("gaps", 0.0)), 0.0, 0.45)
	var vd: Dictionary = d.get("variants", {})
	var hv: Dictionary = vd.get("herbs", {})
	herb_variants = clampi(int(hv.get("count", 2)), 1, 3)
	herb_age = hv.get("age", herb_age)
	herb_vitality = hv.get("vitality", herb_vitality)
	species = []
	species_index = {}
	biomes = []
	for b in d.get("biomes", []):
		biomes.append(_parse_biome(b))
	water_biome = _parse_biome(d["water"]) if d.get("water") is Dictionary else {}
	# варианты древесных — по форме вида (деревья / кусты / мёртвая древесина), травы — свои (TerraGrass: зона флоры);
	# VP9: молодые (young) — у деревьев, растущих в ярусах pole и under (жердняк, подрост): их берут только записи с
	# возрастом в их пределах (у записей pole без возраста — только молодые); keep_only (проверки) — только эти древесные
	var keep: Array = vd.get("keep_only", [])
	for sp in species:
		var form: String = sp["form"]
		var key := "trees" if form == "tree" else ("debris" if form == "debris" else "shrubs")
		var vl: Array = vd.get(key, []) if form != "herb" else []
		var vs := []
		for vi in mini(vl.size(), MAX_VARIANTS):
			var v: Dictionary = vl[vi]
			vs.append({"age": float(v.get("age", 0.8)), "vitality": float(v.get("vitality", 0.9)), "seed": 1 + vi * 7,
				"young": false})
		if form == "tree" and ((sp["layers"] as Dictionary).has(POLE) or (sp["layers"] as Dictionary).has(UNDER)):
			var yl: Array = vd.get("young", [])
			for yi in yl.size():
				if vs.size() >= MAX_VARIANTS:
					break
				var v: Dictionary = yl[yi]
				vs.append({"age": float(v.get("age", 0.3)), "vitality": float(v.get("vitality", 0.92)),
					"seed": 3 + yi * 11, "young": true})
		if form != "herb" and vs.is_empty():
			vs = [{"age": 0.8, "vitality": 0.92, "seed": 1, "young": false}]
		if form != "herb" and not keep.is_empty() and not (sp["id"] in keep):
			vs = []
		sp["variants"] = vs
	_packed = PackedFloat32Array()
	_sig = ""


func _parse_biome(b: Dictionary) -> Dictionary:
	var bo := {"id": str(b.get("id", "")), "name": str(b.get("name", b.get("id", ""))), "when": [], "layers": []}
	for f in b.get("when", []):
		var fa: Array = f
		var ii := INPUTS.find(str(fa[0]))
		if ii < 0:
			push_warning("TerraFloraRules: неизвестный вход «%s» (пояс %s)" % [fa[0], bo["id"]])
			continue
		if (bo["when"] as Array).size() >= MAX_FACTORS:
			push_warning("TerraFloraRules: у пояса %s больше %d условий" % [bo["id"], MAX_FACTORS])
			break
		bo["when"].append([ii, float(fa[1]), float(fa[2]), maxf(1e-3, float(fa[3]) if fa.size() > 3 else 1e-3)])
	for li in LAYERS.size():
		var L: Dictionary = b.get(LAYERS[li], {})
		var lo := {"density": clampf(float(L.get("density", 0.0)), 0.0, 1.0), "entries": []}
		for e in L.get("species", []):
			var ed: Dictionary = e
			var si := _species(str(ed.get("id", "")), li)
			if si < 0:
				continue
			var pt: Array = ed.get("patch", [])
			var pi := INPUTS.find(str(pt[0])) if pt.size() >= 3 else -1
			var sc: Array = ed.get("scale", [0.85, 1.15])
			var plo := float(pt[1]) if pi >= 0 else 0.0
			var phi := float(pt[2]) if pi >= 0 else 1.0
			if absf(phi - plo) < 1e-4:
				phi = plo + 1e-4      # smoothstep на GPU — края различны
			lo["entries"].append({"sp": si, "w": maxf(0.0, float(ed.get("w", 1.0))), "patch": pi, "plo": plo,
				"phi": phi, "age": ed.get("age", []), "scale": [float(sc[0]), float(sc[1])], "layer": li})
		bo["layers"].append(lo)
	return bo


func _species(sid: String, layer: int) -> int:
	if species_index.has(sid):
		(species[species_index[sid]]["layers"] as Dictionary)[layer] = true
		return species_index[sid]
	var spec := TerraPlantLab.spec(sid)
	if spec.is_empty():
		push_warning("TerraFloraRules: нет вида «%s» в plants.json" % sid)
		return -1
	var form := str(spec.get("form", "tree"))
	if (form == "herb") != (layer == HERB) or (form == "debris") != (layer == DEBRIS):
		push_warning("TerraFloraRules: вид «%s» (%s) — не в своём ярусе %s" % [sid, form, LAYERS[layer]])
	var i := species.size()
	species.append({"id": sid, "form": form, "group": str(spec.get("group", "")),
		"habitat": str(spec.get("habitat", "land")), "variants": [], "layers": {layer: true},
		"clear": float((spec.get("debris", {}) as Dictionary).get("clear", 0.0)),
		"debris": str((spec.get("debris", {}) as Dictionary).get("type", ""))})
	species_index[sid] = i
	return i


## Древесные виды (номера) — для деревьев на GPU.
func woody() -> Array:
	var out := []
	for i in species.size():
		if species[i]["form"] != "herb":
			out.append(i)
	return out


## Травы и цветы (номера).
func herbs() -> Array:
	var out := []
	for i in species.size():
		if species[i]["form"] == "herb":
			out.append(i)
	return out


## Водоёмы (пруды): [Vector4(x, z мира, радиус, уровень)] или [{x, z, r, level}] — не больше MAX_WATERS.
func set_waters(list: Array) -> void:
	waters = []
	for w in list:
		if waters.size() >= MAX_WATERS:
			break
		if w is Vector4:
			waters.append(w)
		elif w is Dictionary:
			waters.append(Vector4(float(w["x"]), float(w["z"]), float(w["r"]), float(w["level"])))
	_packed = PackedFloat32Array()
	_sig = ""


## Поляны: [Vector3(x, z мира, радиус)] — деревьев и кустов нет (край — от 0.7 радиуса); не больше MAX_CLEARINGS.
func set_clearings(list: Array) -> void:
	clearings = []
	for c in list:
		if clearings.size() >= MAX_CLEARINGS:
			break
		clearings.append(c as Vector3)
	_packed = PackedFloat32Array()
	_sig = ""


## Убрать кандидата яруса в точке p (мир): точное место кандидата клетки (cpu_trees "p").
func add_cut(p: Vector2) -> void:
	for c in cuts:
		if (c as Vector2).distance_to(p) < 0.01:
			return
	cuts.append(p)
	while cuts.size() > MAX_CUTS:
		cuts.pop_front()
	_packed = PackedFloat32Array()
	cut_version += 1


func clear_cuts() -> void:
	if cuts.is_empty():
		return
	cuts.clear()
	_packed = PackedFloat32Array()
	cut_version += 1


func signature() -> String:
	if _sig == "":
		_sig = (var_to_str(data) + str(steps) + str(waters) + str(clearings) + str(clumps)).md5_text()
	return _sig


# ---------------- упаковка (общая для GPU и C++) ----------------

## Раскладка vec4 (номера — float, точны до 2^24):
##   H0 = (поясов стопки, видов, записей, bio_level)  H1 = (уровень моря, alt_jitter, зерно, есть состав водоёмов 1/0)
##   H2 = крупность шумов, м (alt, clear, wet, orch) H3 = (ga, gb, warm, полян)
##   H4 = тепло: (dir.x, dir.z, k / range, сила шума)
##   H5 = canopy (шаг, сдвиг, зерно, сила куртин)  H6 = under (шаг, сдвиг, зерно, under_clear)
##   H7 = herb (шаг, сдвиг, зерно, водоёмов)  H8 = pole (шаг, сдвиг, зерно, pole_clear)
##   H9 = debris (шаг, сдвиг, зерно, debris_clear)  H10 = сила куртин (under, herb, pole, debris)
##   H11 = (крупность шумов pa, pb, м; подлесок не ближе к жерди, м; 0)
##   пояс b с HEADER + b·7 (b = поясов стопки — состав водоёмов): B0 = (условий, густота canopy, under, herb),
##     B1 = (первая запись canopy, их число, первая under, число), B2 = (первая herb, число, первая pole, число),
##     B3 = (первая debris, число, густота pole, debris), B4..B6 — условия (вход, от, до, мягкость)
##   запись e с HEADER + (поясов + водоёмы?)·7 + e·2: E0 = (вид, вес, вход пятна (−1 — нет), от), E1 = (до, маска
##     вариантов, размер от, до)
##   вид s — после записей: (место обитания 0 суша / 1 берег / 2 под водой / 3 на воде, древесный 1/0, не ближе к
##     стволу, м (0 — по ярусу), мёртвая древесина 1/0)
##   водоём w — после видов: (x, z мира, радиус, уровень); поляна — после водоёмов: (x, z мира, радиус, 0)
func pack() -> PackedFloat32Array:
	if not _packed.is_empty():
		return _packed
	var nz: Dictionary = data.get("noise", {})
	var wm: Dictionary = data.get("warm", {})
	var wd: Array = wm.get("dir", [0.0, 1.0])
	var wdir := Vector2(float(wd[0]), float(wd[1])).normalized()
	var all := biomes.duplicate()
	if not water_biome.is_empty():
		all.append(water_biome)
	var entries := []
	var bl := []
	for b in all:
		var lay := []
		for li in LAYERS.size():
			var L: Dictionary = b["layers"][li]
			lay.append([entries.size(), (L["entries"] as Array).size()])
			entries.append_array(L["entries"])
		bl.append(lay)
	var f := PackedFloat32Array()
	f.append_array([biomes.size(), species.size(), entries.size(), bio_level])
	f.append_array([sea_level, float(data.get("alt_jitter", 0.0)), seed, 0.0 if water_biome.is_empty() else 1.0])
	f.append_array([float(nz.get("alt", 1000.0)), float(nz.get("clear", 250.0)), float(nz.get("wet", 800.0)),
		float(nz.get("orch", 500.0))])
	f.append_array([float(nz.get("ga", 230.0)), float(nz.get("gb", 310.0)), float(nz.get("warm", 3000.0)), clearings.size() + cuts.size()])
	f.append_array([wdir.x, wdir.y, float(wm.get("k", 0.0)) / maxf(1.0, float(wm.get("range", 1.0))),
		float(wm.get("noise", 0.0))])
	f.append_array([steps[0], jitters[0], layer_seeds[0], clumps[CANOPY]])
	f.append_array([steps[1], jitters[1], layer_seeds[1], under_clear])
	f.append_array([steps[2], jitters[2], layer_seeds[2], waters.size()])
	f.append_array([steps[3], jitters[3], layer_seeds[3], pole_clear])
	f.append_array([steps[4], jitters[4], layer_seeds[4], debris_clear])
	f.append_array([clumps[UNDER], clumps[HERB], clumps[POLE], clumps[DEBRIS]])
	f.append_array([float(nz.get("pa", 16.0)), float(nz.get("pb", 45.0)), under_pole_clear, canopy_gaps])
	for bi in all.size():
		var b: Dictionary = all[bi]
		var w: Array = b["when"]
		f.append_array([w.size(), b["layers"][CANOPY]["density"], b["layers"][UNDER]["density"], b["layers"][HERB]["density"]])
		f.append_array([bl[bi][CANOPY][0], bl[bi][CANOPY][1], bl[bi][UNDER][0], bl[bi][UNDER][1]])
		f.append_array([bl[bi][HERB][0], bl[bi][HERB][1], bl[bi][POLE][0], bl[bi][POLE][1]])
		f.append_array([bl[bi][DEBRIS][0], bl[bi][DEBRIS][1], b["layers"][POLE]["density"], b["layers"][DEBRIS]["density"]])
		for k in MAX_FACTORS:
			if k < w.size():
				f.append_array([w[k][0], w[k][1], w[k][2], w[k][3]])
			else:
				f.append_array([0.0, -1.0e9, 1.0e9, 1.0])
	for e in entries:
		f.append_array([e["sp"], e["w"], e["patch"], e["plo"]])
		f.append_array([e["phi"], _variant_mask(e), e["scale"][0], e["scale"][1]])
	for sp in species:
		f.append_array([maxi(0, HABITATS.find(str(sp["habitat"]))), 0.0 if sp["form"] == "herb" else 1.0,
			float(sp.get("clear", 0.0)), 1.0 if sp["form"] == "debris" else 0.0])
	for w in waters:
		var v: Vector4 = w
		f.append_array([v.x, v.y, v.z, v.w])
	for c in clearings:
		var v: Vector3 = c
		f.append_array([v.x, v.y, v.z, 0.0])
	for c in cuts:
		var v: Vector2 = c
		f.append_array([v.x, v.y, -CUT_R, 0.0])
	_packed = f
	return f


## Маска вариантов записи: варианты вида с возрастом в пределах age записи (±0.05); нет age — у записи яруса pole
## молодые (young), у остальных — взрослые; нет таких — все.
func _variant_mask(e: Dictionary) -> int:
	var vs: Array = species[e["sp"]]["variants"]
	var nv := maxi(1, vs.size()) if species[e["sp"]]["form"] != "herb" else herb_variants
	var all := (1 << nv) - 1
	if vs.is_empty():
		return all
	var ar: Array = e["age"]
	var m := 0
	for vi in vs.size():
		var v: Dictionary = vs[vi]
		if ar.size() >= 2:
			var a := float(v["age"])
			if a >= float(ar[0]) - 0.05 and a <= float(ar[1]) + 0.05:
				m |= 1 << vi
		elif bool(v.get("young", false)) == (int(e.get("layer", CANOPY)) == POLE):
			m |= 1 << vi
	return m if m != 0 else all


func vec4_count() -> int:
	return pack().size() / 4


func _nb_all() -> int:
	var f := pack()
	return int(f[0]) + int(f[7])


func _entry_base() -> int:
	return HEADER + _nb_all() * BIOME_V4


func _species_base() -> int:
	return _entry_base() + int(pack()[2]) * ENTRY_V4


# ---------------- хеш и шум (как terra_flora.glsl.inc) ----------------

## a · b mod 2^32 (a, b < 2^32) без переполнения int64.
static func mul32(a: int, b: int) -> int:
	return (a * (b & 0xffff) + (((a * (b >> 16)) & 0xffff) << 16)) & M32


static func hh(x: int) -> int:
	x &= M32
	x ^= x >> 16
	x = mul32(x, 0x7feb352d)
	x ^= x >> 15
	x = mul32(x, 0x846ca68b)
	x ^= x >> 16
	return x


static func u01(h: int) -> float:
	return float(h >> 8) * (1.0 / 16777216.0)


## Хеш клетки сетки яруса.
static func cell_hash(gx: int, gz: int, s: int) -> int:
	return hh(mul32(gx & M32, 0x9e3779b1) ^ hh((mul32(gz & M32, 0x85ebca77) + mul32(s & M32, 0xc2b2ae3d) + 0x27d4eb2f) & M32))


static func _lat(ix: int, iz: int, s: int) -> float:
	return u01(hh(mul32(ix & M32, 0x8da6b343) ^ hh((mul32(iz & M32, 0xd8163841) + s) & M32)))


## Шум значений (узлы — хеш, между ними — плавно, 5-я степень), 0..1.
static func vnoise(x: float, z: float, s: int) -> float:
	var ix := floori(x)
	var iz := floori(z)
	var u := x - float(ix)
	var v := z - float(iz)
	u = u * u * u * (u * (u * 6.0 - 15.0) + 10.0)
	v = v * v * v * (v * (v * 6.0 - 15.0) + 10.0)
	var a := _lat(ix, iz, s)
	var b := _lat(ix + 1, iz, s)
	var c := _lat(ix, iz + 1, s)
	var d := _lat(ix + 1, iz + 1, s)
	return lerpf(lerpf(a, b, u), lerpf(c, d, u), v)


## Две октавы шума крупностью sc м (вход i — своё зерно).
func noise2(x: float, z: float, sc: float, i: int) -> float:
	var s := (seed + (i + 1) * 0x1000193) & M32
	var a := vnoise(x / sc, z / sc, s)
	var b := vnoise((x + 517.3) / (sc * 0.43), (z - 291.7) / (sc * 0.43), s ^ 0x5bd1e995)
	return a * 0.62 + b * 0.38


static func _sstep(e0: float, e1: float, x: float) -> float:
	var t := clampf((x - e0) / (e1 - e0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


# ---------------- вычисление (как terra_flora.glsl.inc) ----------------

## Входы точки мира (x, z): hg — (высота уровня bio_level, ∂h/∂x, ∂h/∂z) → [alt, slope, clear, wet, orch, warm, ga, gb,
## pa, pb]; alt — над морем + шум поясов (alt_jitter, у моря слабее: × высота / 300 м); pa, pb (VP9) — мелкие пятна
## трав и куртины (чащи, прогалины).
func inputs_at(x: float, z: float, hg: Vector3) -> PackedFloat32Array:
	var f := pack()
	var o := 8
	var out := PackedFloat32Array()
	out.resize(INPUTS.size())
	# шум поясов — у моря слабее (пляж и берег — у самой воды): × высота / 300 м (до 1)
	var a0 := hg.x - f[4]
	out[0] = a0 + (noise2(x, z, f[o], 0) - 0.5) * f[5] * clampf(a0 / 300.0, 0.0, 1.0)
	out[1] = rad_to_deg(atan(Vector2(hg.y, hg.z).length()))
	out[2] = noise2(x, z, f[o + 1], 2)
	out[3] = noise2(x, z, f[o + 2], 3)
	out[4] = noise2(x, z, f[o + 3], 4)
	out[5] = 0.5 + (x * f[16] + z * f[17]) * f[18] + (noise2(x, z, f[o + 6], 5) - 0.5) * f[19]
	out[6] = noise2(x, z, f[o + 4], 6)
	out[7] = noise2(x, z, f[o + 5], 7)
	out[8] = noise2(x, z, f[44], 8)
	out[9] = noise2(x, z, f[45], 9)
	return out


## Доля пояса b в точке (Π условий).
func membership(b: int, inp: PackedFloat32Array) -> float:
	var f := pack()
	var o := (HEADER + b * BIOME_V4) * 4
	var m := 1.0
	for k in int(f[o]):
		var fo := o + 16 + k * 4
		var x := inp[int(f[fo])]
		var lo := f[fo + 1]
		var hi := f[fo + 2]
		var s := f[fo + 3]
		m *= _sstep(lo - s, lo + s, x) * (1.0 - _sstep(hi - s, hi + s, x))
	return m


## Пояс точки по стопке: случайное u (хеш клетки) — доля m верхнего пояса, остаток — дальше; −1 — пусто.
func biome_at(inp: PackedFloat32Array, h0: int) -> int:
	var u := u01(hh(h0 + C_BIOME))
	var nb := int(pack()[0])
	for b in nb:
		var m := membership(b, inp)
		if m >= 0.9999 or u < m:
			return b
		u = (u - m) / (1.0 - m)
	return -1


## Вероятности поясов в точке (без случайности; карта полога): [P(b)…], остаток — пусто.
func biome_probs(inp: PackedFloat32Array) -> PackedFloat32Array:
	var nb := int(pack()[0])
	var out := PackedFloat32Array()
	out.resize(nb)
	var rest := 1.0
	for b in nb:
		var m := minf(1.0, membership(b, inp))
		out[b] = rest * m
		rest *= 1.0 - m
	return out


func density(b: int, layer: int) -> float:
	var o := (HEADER + b * BIOME_V4) * 4
	if layer >= POLE:
		return pack()[o + 14 + (layer - POLE)]
	return pack()[o + 1 + layer]


## VP9: куртины — множитель густоты яруса в точке (шум pb: чащи и прогалины; полог — наоборот, мелкие пятна трав — pa),
## 0..2.5; сила 0 — 1.
func clump(layer: int, inp: PackedFloat32Array) -> float:
	return clump_raw(layer, inp) * (gap_keep(inp[9]) if layer == CANOPY else 1.0)


## Куртины без окон полога (GR1): для «ствол рядом» (_trunk_near) - окно у точки q не убирает дерево соседней клетки.
func clump_raw(layer: int, inp: PackedFloat32Array) -> float:
	var k: float = clumps[layer]
	if k <= 0.0:
		return 1.0
	var n := inp[8] if layer == HERB else inp[9]
	if layer == CANOPY:
		n = 1.0 - n
	return clampf(1.0 + k * (n - 0.5) * 4.0, 0.0, 2.5)


## GR1: окна полога - доля canopy_gaps площади, где шум pb выше порога (квантиль: pb распределён почти равномерно на
## 0.22..0.77, 0.49 - медиана, наклон ~0.6), край 0.04 (~3 м). 1 - дерево может расти, 0 - окно.
func gap_keep(pb: float) -> float:
	if canopy_gaps <= 0.0:
		return 1.0
	var t1 := 0.49 + (0.5 - canopy_gaps) * 0.6
	return 1.0 - _sstep(t1 - 0.04, t1, pb)


## Номер состава водоёмов (−1 — нет).
func water_index() -> int:
	return int(pack()[0]) if int(pack()[7]) > 0 else -1


func species_habitat(si: int) -> int:
	return int(pack()[(_species_base() + si) * 4])


## Растёт ли место обитания hab при глубине воды depth (как TerraForest.habitat_place; NO_WATER — воды нет: суша).
static func hab_ok(hab: int, depth: float) -> bool:
	if depth < -1.0e8:
		return hab == 0
	match hab:
		1: return depth < 1.0 and depth > -0.5
		2: return depth > 0.3
		3: return depth > 0.2 and depth < 3.0
	return depth < 0.05


func _patch(e: int, inp: PackedFloat32Array) -> float:
	var f := pack()
	var o := (_entry_base() + e * ENTRY_V4) * 4
	var w := f[o + 1]
	var pi := int(f[o + 2])
	if pi >= 0 and w > 0.0:
		var lo := f[o + 3]
		var hi := f[o + 4]
		var x := inp[pi]
		w *= _sstep(lo, hi, x) if lo < hi else 1.0 - _sstep(hi, lo, x)
	return w


## Записи яруса пояса: [первая, число].
func layer_entries(b: int, layer: int) -> Vector2i:
	var f := pack()
	var bo := (HEADER + b * BIOME_V4) * 4 + 4 + layer * 2
	return Vector2i(int(f[bo]), int(f[bo + 1]))


## Запись состава яруса пояса (номер записи) по весам с пятнами; depth > NO_WATER — только виды, растущие при этой
## глубине воды (водоёмы); −1 — нет.
func pick_entry(b: int, layer: int, inp: PackedFloat32Array, h0: int, depth := NO_WATER) -> int:
	var en := layer_entries(b, layer)
	var tot := 0.0
	for k in en.y:
		tot += _entry_w(en.x + k, inp, depth)
	if tot <= 0.0:
		return -1
	var r := u01(hh(h0 + C_SPECIES)) * tot
	for k in en.y:
		r -= _entry_w(en.x + k, inp, depth)
		if r < 0.0:
			return en.x + k
	return en.x + en.y - 1


func _entry_w(e: int, inp: PackedFloat32Array, depth: float) -> float:
	var w := _patch(e, inp)
	if depth > NO_WATER * 0.5 and not hab_ok(species_habitat(entry_species(e)), depth):
		return 0.0
	return w


func entry_species(e: int) -> int:
	return int(pack()[(_entry_base() + e * ENTRY_V4) * 4])


## Вариант по маске записи и хешу (k-й поставленный бит).
func entry_variant(e: int, h0: int) -> int:
	var m := int(pack()[(_entry_base() + e * ENTRY_V4) * 4 + 5])
	var cnt := 0
	for i in MAX_VARIANTS:
		if (m >> i) & 1 == 1:
			cnt += 1
	if cnt == 0:
		return 0
	var k := hh(h0 + C_VAR) % cnt
	for i in MAX_VARIANTS:
		if (m >> i) & 1 == 1:
			if k == 0:
				return i
			k -= 1
	return 0


func entry_scale(e: int, h0: int) -> float:
	var o := (_entry_base() + e * ENTRY_V4) * 4
	var f := pack()
	return lerpf(f[o + 6], f[o + 7], u01(hh(h0 + C_SCALE)))


## Глубина воды водоёмов в точке мира (x, z) при земле g (NO_WATER — не в водоёме).
func water_depth(x: float, z: float, g: float) -> float:
	var d := NO_WATER
	for w in waters:
		var v: Vector4 = w
		if Vector2(x - v.x, z - v.y).length() < v.z:
			d = maxf(d, v.w - g)
	return d


## Поляна в точке мира q (хеш клетки h0: край — вперемешку от 0.7 радиуса).
const CUT_R := 0.02


func in_clearing(q: Vector2, h0: int) -> bool:
	for c in cuts:
		if q.distance_to(c as Vector2) < CUT_R:
			return true
	for c in clearings:
		var v: Vector3 = c
		var d := q.distance_to(Vector2(v.x, v.y))
		if d < v.z and u01(hh(h0 + C_CLEAR)) < 1.0 - _sstep(0.7 * v.z, v.z, d):
			return true
	return false


## Место кандидата клетки (gx, gz) яруса (мир, м) и хеш клетки.
func cell_point(layer: int, gx: int, gz: int) -> Array:
	var st: float = steps[layer]
	var j: float = jitters[layer]
	var h0 := cell_hash(gx, gz, layer_seeds[layer])
	var q := Vector2((float(gx) + 0.5 * (1.0 - j) + j * u01(hh(h0 ^ C_JX))) * st,
		(float(gz) + 0.5 * (1.0 - j) + j * u01(hh(h0 ^ C_JZ))) * st)
	return [q, h0]


## Растение яруса в точке q (хеш h0, входы inp): номер записи или −1; biome — пояс (Array из одного числа).
## Густота древесных ярусов × куртины × layer_k (качество); подлесок, жердняк и мёртвая древесина — не у стволов.
func plant_at(layer: int, q: Vector2, h0: int, inp: PackedFloat32Array, biome: Array = []) -> int:
	var b := biome_at(inp, h0)
	if not biome.is_empty():
		biome[0] = b
	if b < 0:
		return -1
	var dk := 1.0 if layer == HERB else float(layer_k[layer])
	if u01(hh(h0 + (C_HERB if layer == HERB else C_KEEP))) >= density(b, layer) * clump(layer, inp) * dk:
		return -1
	var e := pick_entry(b, layer, inp, h0)
	if e < 0:
		return -1
	if layer != HERB and in_clearing(q, h0):
		return -1
	if layer != HERB and layer != CANOPY and _blocked(layer, q, b, inp, e):
		return -1
	return e


## VP9: не ближе к стволам: подлесок — к дереву canopy (under_clear) и жерди (under_pole_clear), жердь — к дереву
## canopy (pole_clear), мёртвая древесина и камни — к обоим (debris_clear или clear вида: валежник длиннее).
func _blocked(layer: int, q: Vector2, b: int, inp: PackedFloat32Array, e: int) -> bool:
	var rs := species_clear(entry_species(e))
	match layer:
		UNDER:
			return _trunk_near(CANOPY, q, b, inp, maxf(under_clear, rs), 2) \
				or _trunk_near(POLE, q, b, inp, maxf(under_pole_clear, rs), 2)
		POLE:
			return _trunk_near(CANOPY, q, b, inp, maxf(pole_clear, rs), 2)
		DEBRIS:
			var r := maxf(debris_clear, rs)
			var n := 3 if r > 0.5 * minf(steps[CANOPY], steps[POLE]) else 2
			return _trunk_near(CANOPY, q, b, inp, r, n) or _trunk_near(POLE, q, b, inp, r, n)
	return false


## Ствол яруса L ближе r к точке q — клетки вокруг (n = 2: 2×2 ближайших — хватает при r ≤ шаг / 2; 3: 3×3 — при
## r ≤ шаг); растёт ли дерево клетки — по густоте пояса b, куртинам и layer_k точки q (пояс и шум у соседней клетки
## почти те же: приближение, одинаковое на GPU и ЦП).
func _trunk_near(L: int, q: Vector2, b: int, inp: PackedFloat32Array, r: float, n: int) -> bool:
	# GR1: пояс клетки - свой (её хеш, входы точки q): полог широколиственного 0.36 против 0.72 смешанного - по поясу
	# точки q куст у края поясов вставал в ствол соседнего
	var ck := clump_raw(L, inp) * float(layer_k[L]) * 1.05      # запас: куртины у клетки - по входам точки q (±1-2%)
	if r <= 0.0 or ck <= 0.0:
		return false
	var st: float = steps[L]
	var gx := floori(q.x / st - 0.5) if n == 2 else floori(q.x / st) - 1
	var gz := floori(q.y / st - 0.5) if n == 2 else floori(q.y / st) - 1
	for dz in n:
		for dx in n:
			var cp := cell_point(L, gx + dx, gz + dz)
			if (cp[0] as Vector2).distance_to(q) >= r:
				continue
			var bc := biome_at(inp, int(cp[1]))
			if bc >= 0 and u01(hh(int(cp[1]) + C_KEEP)) < density(bc, L) * ck:
				return true
	return false


## Не ближе к стволу, м (мёртвая древесина: clear вида; 0 — по ярусу).
func species_clear(si: int) -> float:
	return pack()[(_species_base() + si) * 4 + 2]


## Растение клетки (gx, gz) яруса: {p (мир xz), sp (номер вида), id, var, scale, rot, biome, entry, h0} или {} — нет.
## sampler — Callable(x, z) → Vector3(высота уровня bio_level, ∂x, ∂z) (NAN — нет данных; world_sampler).
func eval_cell(layer: int, gx: int, gz: int, sampler: Callable) -> Dictionary:
	var cp := cell_point(layer, gx, gz)
	var q: Vector2 = cp[0]
	var h0: int = cp[1]
	var hg: Vector3 = sampler.call(q.x, q.y)
	if is_nan(hg.x):
		return {}
	var inp := inputs_at(q.x, q.y, hg)
	var bb := [-1]
	var e := plant_at(layer, q, h0, inp, bb)
	if e < 0:
		return {}
	var si := entry_species(e)
	return {"p": q, "sp": si, "id": species[si]["id"], "var": entry_variant(e, h0), "scale": entry_scale(e, h0),
		"rot": u01(hh(h0 + C_ROT)) * TAU, "biome": bb[0], "entry": e, "h0": h0, "hg": hg, "layer": layer}


## Растения яруса в прямоугольнике мира (по клеткам, место кандидата — внутри).
func points_in_rect(layer: int, rect: Rect2, sampler: Callable) -> Array:
	var st: float = steps[layer]
	var out := []
	for gz in range(floori(rect.position.y / st), floori(rect.end.y / st) + 1):
		for gx in range(floori(rect.position.x / st), floori(rect.end.x / st) + 1):
			var r := eval_cell(layer, gx, gz, sampler)
			if not r.is_empty() and rect.has_point(r["p"]):
				out.append(r)
	return out


## Травы: вид в точке мира (номер, −1 — нет) при хеше точки h0 (как трава на GPU, зона флоры); depth — глубина воды
## водоёма (water_depth; NO_WATER — не в водоёме): в водоёме и у самого уреза (глубже −0.6 м) — состав водоёмов.
func herb_at(x: float, z: float, hg: Vector3, h0: int, depth := NO_WATER) -> int:
	if is_nan(hg.x):
		return -1
	var inp := inputs_at(x, z, hg)
	var wi := water_index()
	if wi >= 0 and depth > -0.6:
		if u01(hh(h0 + C_HERB)) >= density(wi, HERB):
			return -1
		var ew := pick_entry(wi, HERB, inp, h0, depth)
		return entry_species(ew) if ew >= 0 else -1
	var e := plant_at(HERB, Vector2(x, z), h0, inp)
	return entry_species(e) if e >= 0 else -1


## Ожидаемая доля яруса по видам около точек (оценка ёмкостей): {номер вида: доля клеток}; pts — [[x, z, вес], …].
func expected_shares(layer: int, pts: Array, sampler: Callable) -> Dictionary:
	var out := {}
	var wsum := 0.0
	for p in pts:
		var x := float(p[0])
		var z := float(p[1])
		var w := float(p[2]) if p.size() > 2 else 1.0
		wsum += w
		var hg: Vector3 = sampler.call(x, z)
		if is_nan(hg.x):
			continue
		var inp := inputs_at(x, z, hg)
		var pb := biome_probs(inp)
		for b in pb.size():
			if pb[b] <= 0.0:
				continue
			var d := density(b, layer) * pb[b] * w
			if d <= 0.0:
				continue
			var en := layer_entries(b, layer)
			var tot := 0.0
			for k in en.y:
				tot += _patch(en.x + k, inp)
			if tot <= 0.0:
				continue
			for k in en.y:
				var si := entry_species(en.x + k)
				out[si] = float(out.get(si, 0.0)) + d * _patch(en.x + k, inp) / tot
	for k in out:
		out[k] = float(out[k]) / maxf(1e-9, wsum)
	return out


# ---------------- высоты на ЦП (как выборка уровня в terra_flora.glsl.inc) ----------------

## Выборка высот уровня lv мира (билинейно по тайлу, как текстура TerraGpuHeights) и уклон в ячейке: Callable(x, z) →
## Vector3(h, ∂h/∂x, ∂h/∂z); load — догружать тайлы (иначе — только кэш мира; нет — NAN).
static func world_sampler(world: TerraWorld, lv := 4, load := true) -> Callable:
	return func(x: float, z: float) -> Vector3:
		return coarse_at(world, x, z, lv, load)


static func coarse_at(world: TerraWorld, x: float, z: float, lv: int, load := true) -> Vector3:
	if world == null:
		return Vector3(NAN, 0.0, 0.0)
	lv = clampi(lv, 0, world.levels - 1)
	var c := world.tile_coord(lv, x, z)
	var t: TerraTile = world.get_tile(lv, c.x, c.y) if load else world.cached(lv, c.x, c.y)
	if t == null or not t.has_data:
		return Vector3(NAN, 0.0, 0.0)
	var sp := world.spacing_at(lv)
	var u := (x - float(c.x) * world.tile_size(lv)) / sp
	var v := (z - float(c.y) * world.tile_size(lv)) / sp
	var n := t.n
	var i := clampi(floori(u), 0, n - 2)
	var j := clampi(floori(v), 0, n - 2)
	var fu := u - float(i)
	var fv := v - float(j)
	var hs := t.heights
	var h00 := hs[j * n + i]
	var h10 := hs[j * n + i + 1]
	var h01 := hs[(j + 1) * n + i]
	var h11 := hs[(j + 1) * n + i + 1]
	if is_nan(h00 + h10 + h01 + h11):
		return Vector3(NAN, 0.0, 0.0)
	var h := lerpf(lerpf(h00, h10, fu), lerpf(h01, h11, fu), fv)
	return Vector3(h, lerpf(h10 - h00, h11 - h01, fv) / sp, lerpf(h01 - h00, h11 - h10, fu) / sp)
