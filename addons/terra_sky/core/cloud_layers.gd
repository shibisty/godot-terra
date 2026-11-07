class_name CloudLayers
## WS1 (план погоды и облаков Terra): слои облаков по 10 родам ВМО вместо одного «рода 0..1» Mariner.
## Слой - словарь: genus (Ci Cc Cs Ac As Ns Sc St Cu Cb), species (вид / разновидность рода), coverage 0..1,
## base (м над уровнем моря), thickness (м), density (множитель, 1 - обычная для рода), wind_dir (откуда, °: 0 - с
## севера, -Z), wind_speed (м/с, снос слоя), seed, life 0..1 (фаза жизни: Cu humilis -> mediocris -> congestus, Cb -
## рост башни и наковальни), mammatus (вымя под наковальней Cb).
## Здесь - только данные и расчёты (без узлов): каталог родов, проверка, параметры формы для марша (render_params),
## упаковка в униформы (pack_march - объёмный марш CloudRenderer и шейдер неба, pack_high - 2D-слои верхнего яруса в
## шейдере неба), гало, сводка для света (summary) и оценка облачности над точкой на CPU (cover_at).
## Формы в марше (shaders/clouds/cloud_layers.gdshaderinc, KIND_*): пелена (St, As, Ns - плоский слой с мягкими
## волнами), клетки (Cu, Sc, Ac - ячейки Вороного с плоским основанием и куполом; валы - вытяжка ячеек), башня (Cb -
## ствол, наковальня по ветру высоты, mammatus), линза (Ac lenticularis - гладкие линзы, стоят на месте).
## Верхний ярус (Ci, Cc, Cs) - 2D-слои в шейдере неба (волокна по ветру, рябь, пелена), гало 22° при Cs.

const MAX_LAYERS := 6            ## слоёв всего (панель, погода)
const MAX_MARCH := 6             ## слоёв в объёмном марше (униформы)
const MAX_HIGH := 3              ## 2D-слоёв верхнего яруса
const MARCH_VEC4 := 6            ## vec4 на слой марша
const HIGH_VEC4 := 3             ## vec4 на верхний слой
const PRESETS_PATH := "res://addons/terra_sky/data/cloud_presets.json"
const SHAPE_PATH := "res://addons/terra_sky/data/clouds/shape_128.bin"
const DETAIL_PATH := "res://addons/terra_sky/data/clouds/detail_32.bin"

const KIND_SHEET := 0
const KIND_CELLS := 1
const KIND_TOWER := 2
const KIND_LENS := 3
const KIND_HIGH := 4

## флаги формы (E.w в униформах)
const F_MAMMATUS := 1
const F_ANVIL := 2
const F_CASTELLANUS := 4
const F_STACKED := 8
const F_RAGGED := 16

const GENERA := ["Ci", "Cc", "Cs", "Ac", "As", "Ns", "Sc", "St", "Cu", "Cb"]
## Роды: название, ярус, допустимая высота основания (м, умеренные широты), виды, значения по умолчанию.
const GENUS := {
	"Ci": {"ru": "Перистые", "la": "Cirrus", "tier": "high", "range": [5000.0, 13000.0],
		"species": ["fibratus", "uncinus"], "def": {"base": 8500.0, "thickness": 500.0, "coverage": 0.4, "wind_speed": 30.0}},
	"Cc": {"ru": "Перисто-кучевые", "la": "Cirrocumulus", "tier": "high", "range": [5000.0, 13000.0],
		"species": ["stratiformis", "undulatus"], "def": {"base": 7500.0, "thickness": 300.0, "coverage": 0.45, "wind_speed": 25.0}},
	"Cs": {"ru": "Перисто-слоистые", "la": "Cirrostratus", "tier": "high", "range": [5000.0, 13000.0],
		"species": ["nebulosus", "fibratus"], "def": {"base": 8000.0, "thickness": 800.0, "coverage": 0.9, "wind_speed": 30.0}},
	"Ac": {"ru": "Высококучевые", "la": "Altocumulus", "tier": "mid", "range": [2000.0, 7000.0],
		"species": ["stratiformis", "castellanus", "lenticularis", "undulatus"],
		"def": {"base": 3800.0, "thickness": 450.0, "coverage": 0.6, "wind_speed": 15.0}},
	"As": {"ru": "Высокослоистые", "la": "Altostratus", "tier": "mid", "range": [2000.0, 7000.0],
		"species": ["translucidus", "opacus"], "def": {"base": 3500.0, "thickness": 1500.0, "coverage": 1.0, "wind_speed": 15.0}},
	"Ns": {"ru": "Слоисто-дождевые", "la": "Nimbostratus", "tier": "low", "range": [200.0, 3000.0],
		"species": [], "def": {"base": 700.0, "thickness": 3500.0, "coverage": 1.0, "wind_speed": 10.0}},
	"Sc": {"ru": "Слоисто-кучевые", "la": "Stratocumulus", "tier": "low", "range": [300.0, 2500.0],
		"species": ["stratiformis", "undulatus"], "def": {"base": 1100.0, "thickness": 600.0, "coverage": 0.8, "wind_speed": 8.0}},
	"St": {"ru": "Слоистые", "la": "Stratus", "tier": "low", "range": [0.0, 2000.0],
		"species": ["nebulosus", "fractus"], "def": {"base": 350.0, "thickness": 400.0, "coverage": 1.0, "wind_speed": 5.0}},
	"Cu": {"ru": "Кучевые", "la": "Cumulus", "tier": "vertical", "range": [300.0, 3000.0],
		"species": ["humilis", "mediocris", "congestus"], "def": {"base": 1200.0, "thickness": 6000.0, "coverage": 0.35, "wind_speed": 6.0}},
	"Cb": {"ru": "Кучево-дождевые", "la": "Cumulonimbus", "tier": "vertical", "range": [300.0, 3000.0],
		"species": ["calvus", "capillatus"], "def": {"base": 900.0, "thickness": 10500.0, "coverage": 0.4, "wind_speed": 8.0}},
}
const SPECIES_RU := {"fibratus": "волокнистые", "uncinus": "когтевидные", "nebulosus": "туманообразные",
	"stratiformis": "слоистообразные", "castellanus": "башенковидные", "lenticularis": "чечевицеобразные",
	"undulatus": "волнистые", "translucidus": "просвечивающие", "opacus": "непросвечивающие", "fractus": "разорванные",
	"humilis": "плоские", "mediocris": "средние", "congestus": "мощные", "calvus": "лысые", "capillatus": "волосатые"}
## Ярусы по-русски (панель).
const TIER_RU := {"high": "верхний", "mid": "средний", "low": "нижний", "vertical": "вертикального развития"}
## Cu: высота купола от фазы жизни (м) - humilis до 0.3, mediocris до 0.6, congestus дальше (thickness - потолок
## конвекции, инверсия / тропопауза).
const CU_LIFE_H := [[0.0, 150.0], [0.3, 700.0], [0.6, 2000.0], [0.85, 5000.0], [1.0, 8000.0]]
## Cu: типичная фаза жизни вида (выбор вида в панели ставит её).
const CU_SPECIES_LIFE := {"humilis": 0.15, "mediocris": 0.45, "congestus": 0.75}

static var presets: Array = []       ## каталог пресетов (data/cloud_presets.json)
static var _preset_index := {}
static var _cov_slice := PackedFloat32Array()    ## срез шума формы (r) - карта покрытия для cover_at
static var _cov_n := 0


# ---------------- слои ----------------

## Новый слой рода с умолчаниями; поверх - over (любые ключи слоя).
static func make(genus: String, over := {}) -> Dictionary:
	var g: Dictionary = GENUS.get(genus, GENUS["Cu"])
	var d: Dictionary = g["def"]
	var sp: Array = g["species"]
	var l := {"genus": genus if GENUS.has(genus) else "Cu", "species": sp[0] if not sp.is_empty() else "",
		"coverage": d["coverage"], "base": d["base"], "thickness": d["thickness"], "density": 1.0,
		"wind_dir": 270.0, "wind_speed": d["wind_speed"], "seed": 0, "life": 0.5, "mammatus": false}
	if l["genus"] == "Cb":
		l["life"] = 1.0
		l["species"] = "capillatus"
	l.merge(over, true)
	if l["genus"] == "Cu" and not over.has("life"):
		l["life"] = CU_SPECIES_LIFE.get(str(l["species"]), 0.45)     # Cu: вид задаёт фазу жизни
	return normalize(l)


## Слой с полным набором ключей и значениями в пределах (неизвестный род -> Cu, вид не из рода -> первый).
static func normalize(src: Dictionary) -> Dictionary:
	var genus := str(src.get("genus", "Cu"))
	if not GENUS.has(genus):
		genus = "Cu"
	var g: Dictionary = GENUS[genus]
	var d: Dictionary = g["def"]
	var sp: Array = g["species"]
	var species := str(src.get("species", ""))
	if not sp.has(species):
		species = sp[0] if not sp.is_empty() else ""
	var life := clampf(float(src.get("life", CU_SPECIES_LIFE.get(species, 0.5))), 0.0, 1.0)
	return {"genus": genus, "species": species,
		"coverage": clampf(float(src.get("coverage", d["coverage"])), 0.0, 1.0),
		"base": clampf(float(src.get("base", d["base"])), 0.0, 16000.0),
		"thickness": clampf(float(src.get("thickness", d["thickness"])), 20.0, 14000.0),
		"density": clampf(float(src.get("density", 1.0)), 0.0, 4.0),
		"wind_dir": fposmod(float(src.get("wind_dir", 270.0)), 360.0),
		"wind_speed": clampf(float(src.get("wind_speed", d["wind_speed"])), 0.0, 120.0),
		"seed": int(src.get("seed", 0)), "life": life, "mammatus": bool(src.get("mammatus", false))}


## Ошибка в слое ("" - всё верно): род, вид, высота основания для рода, верх выше основания.
static func validate(l: Dictionary) -> String:
	var genus := str(l.get("genus", ""))
	if not GENUS.has(genus):
		return "unknown genus '%s'" % genus
	var g: Dictionary = GENUS[genus]
	var sp: Array = g["species"]
	if str(l.get("species", "")) != "" and not sp.has(str(l["species"])):
		return "%s: unknown species '%s'" % [genus, l["species"]]
	var r: Array = g["range"]
	var base := float(l.get("base", -1.0))
	if base < float(r[0]) or base > float(r[1]):
		return "%s: base %.0f m outside %.0f..%.0f" % [genus, base, r[0], r[1]]
	if float(l.get("thickness", 0.0)) <= 0.0:
		return "%s: top must be above base" % genus
	var c := float(l.get("coverage", -1.0))
	if c < 0.0 or c > 1.0:
		return "%s: coverage %.2f outside 0..1" % [genus, c]
	return ""


## Ярус рода: high, mid, low, vertical.
static func tier(genus: String) -> String:
	return str(GENUS.get(genus, {}).get("tier", "low"))


## Род рисуется 2D-слоем в шейдере неба (верхний ярус), а не в объёмном марше.
static func is_high(genus: String) -> bool:
	return tier(genus) == "high"


## Подпись слоя: «Cu humilis — Кучевые плоские».
static func title(l: Dictionary) -> String:
	var genus := str(l.get("genus", "Cu"))
	var sp := str(l.get("species", ""))
	if genus == "Cu":
		sp = cu_species(float(l.get("life", 0.5)))
	var ru := str(GENUS.get(genus, {}).get("ru", genus))
	if sp != "":
		return "%s %s — %s %s" % [genus, sp, ru, SPECIES_RU.get(sp, sp)]
	return "%s — %s" % [genus, ru]


## Cu: вид по фазе жизни (humilis -> mediocris -> congestus).
static func cu_species(life: float) -> String:
	if life < 0.3:
		return "humilis"
	if life < 0.6:
		return "mediocris"
	return "congestus"


## Cu: высота купола над основанием (м) по фазе жизни, не выше потолка thickness.
static func cu_height(life: float, thickness: float) -> float:
	var h := 0.0
	for i in CU_LIFE_H.size() - 1:
		var a: Array = CU_LIFE_H[i]
		var b: Array = CU_LIFE_H[i + 1]
		if life <= float(b[0]) or i == CU_LIFE_H.size() - 2:
			h = lerpf(float(a[1]), float(b[1]), clampf((life - float(a[0])) / (float(b[0]) - float(a[0])), 0.0, 1.0))
			break
	return minf(h, thickness)


## Куда дует ветер слоя (мир xz, единичный): «откуда» 0° - с севера (-Z) -> на юг (+Z).
static func wind_to(l: Dictionary) -> Vector2:
	var to := deg_to_rad(float(l.get("wind_dir", 270.0)) + 180.0)
	return Vector2(sin(to), -cos(to))


## Снос слоя за dt, м (лентикулярные стоят на месте - волна за хребтом).
static func drift_step(l: Dictionary, dt: float) -> Vector2:
	if str(l.get("genus", "")) == "Ac" and str(l.get("species", "")) == "lenticularis":
		return Vector2.ZERO
	return wind_to(l) * float(l.get("wind_speed", 0.0)) * dt


## Смещение узора по зерну, м.
static func seed_offset(seed_v: int) -> Vector2:
	return Vector2(fposmod(seed_v * 7919.37, 61000.0), fposmod(seed_v * 10473.91, 59000.0))


# ---------------- форма для марша ----------------

## Параметры формы слоя для марша и шейдера неба (KIND_* и числа формы).
## top - верх формы (м), sigma - ослабление 1/км, cell - размер ячейки (м), k - показатель купола (2 - купол, 5 -
## башенка) или радиус ствола Cb (м), stretch - вытяжка ячеек по ветру (<1 - валы поперёк ветра), fill - доля
## сплошной пелены под ячейками, und_amp / und_len - волны основания (м), shear - снос наковальни по ветру (м на м
## высоты), flags - F_*, det - масштаб детали (м), amb_dark - темнота низа (окружающий свет), anvil - радиус
## наковальни (м), noise - масштаб шума формы (м), erosion - сила эрозии деталью.
static func render_params(l: Dictionary) -> Dictionary:
	var genus := str(l["genus"])
	var sp := str(l["species"])
	var base := float(l["base"])
	var th := float(l["thickness"])
	var life := float(l["life"])
	var dens := float(l["density"])
	var p := {"kind": KIND_SHEET, "top": base + th, "sigma": 30.0 * dens, "cell": 6000.0, "k": 2.0, "stretch": 1.0,
		"fill": 0.0, "und_amp": 0.0, "und_len": 0.0, "shear": 0.0, "flags": 0, "det": 1500.0, "amb_dark": 0.5,
		"anvil": 0.0, "noise": 8000.0, "erosion": 0.5, "tau": 0.0, "hi_kind": 0, "boil": 0.0}
	# CL3: наклон по ветру высоты (м на м высоты) у кучевых - от скорости ветра слоя; подъём клубов (м/с)
	var ws := float(l.get("wind_speed", 0.0))
	match genus:
		"St":
			p.merge({"sigma": 26.0 * dens, "noise": 7000.0, "erosion": 0.35, "und_amp": th * 0.35, "amb_dark": 0.6,
				"det": 900.0}, true)
			if sp == "fractus":
				p.merge({"erosion": 0.9, "flags": F_RAGGED, "noise": 2500.0}, true)
		"Ns":
			p.merge({"sigma": 40.0 * dens, "noise": 16000.0, "erosion": 0.3, "und_amp": th * 0.08, "amb_dark": 2.4,
				"flags": F_RAGGED, "det": 1200.0}, true)
		"As":
			var opac := sp == "opacus"
			p.merge({"sigma": (9.0 if opac else 2.2) * dens, "noise": 22000.0, "erosion": 0.12, "und_amp": th * 0.12,
				"amb_dark": 1.2 if opac else 0.5, "det": 2500.0}, true)
		"Sc":
			p.merge({"kind": KIND_CELLS, "sigma": 28.0 * dens, "cell": 1800.0, "k": 2.0, "fill": 0.2, "erosion": 0.55,
				"noise": 4500.0, "det": 900.0, "amb_dark": 1.4, "stretch": 0.45 if sp == "undulatus" else 1.0,
				"shear": clampf(0.01 * ws, 0.0, 0.15), "boil": 0.25}, true)
		"Ac":
			match sp:
				"lenticularis":
					p.merge({"kind": KIND_LENS, "sigma": 24.0 * dens, "cell": 9000.0, "stretch": 2.6, "erosion": 0.08,
						"noise": 6000.0, "det": 2500.0, "amb_dark": 0.4, "flags": F_STACKED}, true)
				"castellanus":
					p.merge({"kind": KIND_CELLS, "sigma": 22.0 * dens, "cell": 800.0, "k": 5.0, "fill": 0.3,
						"erosion": 0.6, "noise": 1600.0, "det": 450.0, "amb_dark": 0.6, "flags": F_CASTELLANUS,
						"shear": clampf(0.02 * ws, 0.0, 0.3), "boil": 0.8}, true)
				"undulatus":
					p.merge({"kind": KIND_CELLS, "sigma": 20.0 * dens, "cell": 650.0, "k": 2.0, "fill": 0.3,
						"stretch": 0.3, "erosion": 0.6, "noise": 1600.0, "det": 450.0, "amb_dark": 0.5}, true)
				_:
					p.merge({"kind": KIND_CELLS, "sigma": 22.0 * dens, "cell": 700.0, "k": 2.0, "fill": 0.0,
						"erosion": 0.6, "noise": 1700.0, "det": 450.0, "amb_dark": 0.9}, true)
		"Cu":
			var h := cu_height(life, th)
			p.merge({"kind": KIND_CELLS, "top": base + maxf(h, 60.0), "sigma": 32.0 * dens,
				"cell": lerpf(1300.0, 2800.0, smoothstep(0.1, 0.9, life)), "k": lerpf(2.0, 4.5, smoothstep(0.3, 0.9, life)),
				"erosion": 0.65, "noise": 2600.0, "det": 800.0, "amb_dark": 0.6 + 0.9 * life,
				"shear": clampf(0.02 * ws, 0.0, 0.3), "boil": lerpf(0.6, 2.5, smoothstep(0.2, 0.9, life))}, true)
		"Cb":
			var top := base + th * lerpf(0.55, 1.0, life)
			var cap := sp == "capillatus"
			var fl := (F_ANVIL if cap else 0) | (F_MAMMATUS if bool(l["mammatus"]) and cap else 0)
			p.merge({"kind": KIND_TOWER, "top": top, "sigma": 38.0 * dens, "cell": 40000.0,
				"k": 3200.0 + 3000.0 * life, "anvil": lerpf(5000.0, 18000.0, smoothstep(0.4, 1.0, life)) if cap else 0.0,
				"shear": 0.45, "flags": fl, "erosion": 0.5, "noise": 5000.0, "det": 1400.0, "amb_dark": 2.2,
				"boil": lerpf(2.0, 5.0, life)}, true)
		"Ci":
			p.merge({"kind": KIND_HIGH, "tau": 0.45 * dens, "hi_kind": 1 if sp == "uncinus" else 0}, true)
		"Cc":
			p.merge({"kind": KIND_HIGH, "tau": 0.5 * dens, "hi_kind": 2, "stretch": 0.35 if sp == "undulatus" else 1.0}, true)
		"Cs":
			p.merge({"kind": KIND_HIGH, "tau": 0.28 * dens, "hi_kind": 4 if sp == "fibratus" else 3}, true)
	return p


## Слои марша (без верхнего яруса и пустых) в униформы: PackedVector4Array по MARCH_VEC4 на слой, и их число.
## drifts - снос слоёв (м, по индексу в layers). Раскладка - shaders/clouds/cloud_layers.gdshaderinc.
static func pack_march(layers: Array, drifts: Array) -> Array:
	var out := PackedVector4Array()
	out.resize(MAX_MARCH * MARCH_VEC4)
	var n := 0
	for i in layers.size():
		var l: Dictionary = layers[i]
		if is_high(str(l["genus"])) or float(l["coverage"]) <= 0.001 or float(l["density"]) <= 0.0 or n >= MAX_MARCH:
			continue
		var p := render_params(l)
		var dr: Vector2 = (drifts[i] if i < drifts.size() else Vector2.ZERO) + seed_offset(int(l["seed"]))
		var w := wind_to(l)
		var o := n * MARCH_VEC4
		out[o] = Vector4(float(l["base"]), float(p["top"]), float(p["sigma"]), float(l["coverage"]))
		out[o + 1] = Vector4(float(p["kind"]), float(p["cell"]), float(p["k"]), float(p["stretch"]))
		out[o + 2] = Vector4(dr.x, dr.y, w.x, w.y)
		out[o + 3] = Vector4(float(p["erosion"]), float(l["life"]), float(int(l["seed"]) % 997), float(p["fill"]))
		# CL3: у клеток и башен y - подъём клубов (у пелены - длина волны основания)
		var ey := float(p["und_len"]) if int(p["kind"]) == KIND_SHEET else float(p["boil"])
		out[o + 4] = Vector4(float(p["und_amp"]), ey, float(p["shear"]), float(p["flags"]))
		out[o + 5] = Vector4(float(p["det"]), float(p["amb_dark"]), float(p["anvil"]), float(p["noise"]))
		n += 1
	return [out, n]


## Верхний ярус (Ci, Cc, Cs) в униформы шейдера неба: [PackedVector4Array, число]. На слой: (высота, покрытие,
## оптическая толща, вид формы), (снос x, z, ветер x, z), (вытяжка, зерно, толщина, 0).
static func pack_high(layers: Array, drifts: Array) -> Array:
	var out := PackedVector4Array()
	out.resize(MAX_HIGH * HIGH_VEC4)
	var n := 0
	for i in layers.size():
		var l: Dictionary = layers[i]
		if not is_high(str(l["genus"])) or float(l["coverage"]) <= 0.001 or n >= MAX_HIGH:
			continue
		var p := render_params(l)
		var dr: Vector2 = (drifts[i] if i < drifts.size() else Vector2.ZERO) + seed_offset(int(l["seed"]))
		var w := wind_to(l)
		var o := n * HIGH_VEC4
		out[o] = Vector4(float(l["base"]) + float(l["thickness"]) * 0.5, float(l["coverage"]), float(p["tau"]), float(p["hi_kind"]))
		out[o + 1] = Vector4(dr.x, dr.y, w.x, w.y)
		out[o + 2] = Vector4(float(p["stretch"]), float(int(l["seed"]) % 997), float(l["thickness"]), 0.0)
		n += 1
	return [out, n]


## Сила гало 22° (0..1): плотная сплошная пелена Cs; ниже плотные облака его закрывают (это делает шейдер).
static func halo_strength(layers: Array) -> float:
	var h := 0.0
	for l in layers:
		if str(l["genus"]) == "Cs":
			var tau := float(render_params(l)["tau"])
			h = maxf(h, smoothstep(0.45, 0.9, float(l["coverage"])) * clampf(tau / 0.2, 0.0, 1.0))
	return h


## Оптическая непрозрачность слоя «в среднем по небу» (для света): доля закрытого неба x непрозрачность рода.
static func layer_opacity(l: Dictionary) -> float:
	var p := render_params(l)
	var cov := float(l["coverage"])
	if int(p["kind"]) == KIND_HIGH:
		return cov * (1.0 - exp(-float(p["tau"])))
	var depth := (float(p["top"]) - float(l["base"])) * 0.001 * float(p["sigma"]) * 0.5
	var op := 1.0 - exp(-depth)
	match int(p["kind"]):
		KIND_CELLS:
			cov *= 0.75 if float(p["fill"]) <= 0.0 else 1.0
		KIND_TOWER, KIND_LENS:
			cov *= 0.5
	return clampf(cov * op, 0.0, 1.0)


## Сводка для света и неба: cover - доля закрытого неба (0..1), sun_k - сколько прямого света доходит в среднем
## (как cloud_k Mariner), storm - «штормовость» неба 0..1 (тёмный низ, дымка; Ns, Cb, плотные St).
static func summary(layers: Array) -> Dictionary:
	var clear := 1.0
	var storm := 0.0
	for l in layers:
		var op := layer_opacity(l)
		clear *= 1.0 - op
		var g := str(l["genus"])
		var c := float(l["coverage"])
		match g:
			"Ns":
				storm = maxf(storm, c * 0.85)
			"Cb":
				storm = maxf(storm, c * float(l["life"]) * 1.2)
			"St":
				storm = maxf(storm, c * 0.3)
			"As":
				storm = maxf(storm, c * (0.35 if str(l["species"]) == "opacus" else 0.1))
			"Sc":
				storm = maxf(storm, c * 0.2)
	var cover := 1.0 - clear
	return {"cover": cover, "sun_k": lerpf(1.0, 0.15, cover * cover), "storm": clampf(storm, 0.0, 1.0)}


# ---------------- облачность над точкой (CPU) ----------------

## Доля закрытого облаками неба над точкой мира (x, z), 0..1 - оценка для других систем (тени, свет, погода):
## следы слоёв на высоте их основания (пелена - карта покрытия и шум, клетки и башни - те же ячейки, что в марше).
static func cover_at(layers: Array, drifts: Array, x: float, z: float) -> float:
	var clear := 1.0
	for i in layers.size():
		var l: Dictionary = layers[i]
		if float(l["coverage"]) <= 0.001:
			continue
		var dr: Vector2 = (drifts[i] if i < drifts.size() else Vector2.ZERO) + seed_offset(int(l["seed"]))
		clear *= 1.0 - layer_cover_at(l, Vector2(x, z) - dr)
	return clampf(1.0 - clear, 0.0, 1.0)


## След одного слоя в точке q (уже со сносом), 0..1.
static func layer_cover_at(l: Dictionary, q: Vector2) -> float:
	var p := render_params(l)
	var cov := float(l["coverage"])
	var kind := int(p["kind"])
	var cmap := _cov_map(q, cov)
	match kind:
		KIND_SHEET, KIND_HIGH:
			var n := _slice(q / float(p["noise"]) + Vector2(0.31, 0.77))
			var d := clampf(remap(lerpf(n, 1.0, cov * cov), 1.0 - cmap, 1.0, 0.0, 1.0), 0.0, 1.0) * cmap
			var op := 1.0 - exp(-float(p["tau"])) if kind == KIND_HIGH else 1.0 - exp(-(float(p["top"]) - float(l["base"])) * 0.001 * float(p["sigma"]) * 0.3)
			return clampf(smoothstep(0.0, 0.25, d) * op, 0.0, 1.0)
		KIND_CELLS, KIND_LENS:
			var w := wind_to(l)
			var u := q.dot(w)
			var v := q.dot(Vector2(-w.y, w.x))
			var cell := float(p["cell"])
			var st := float(p["stretch"])
			var g := Vector2(u / (cell * st), v / cell) if kind == KIND_CELLS else Vector2(u / cell, v / (cell * st))
			var cl := clampf(cov + (_slice(q / 48000.0) - 0.67) * 2.5 * (1.0 - cov), 0.0, 1.0)
			var pa := clampf(cl * 1.6, 0.0, 1.0) if kind == KIND_CELLS else cl
			var best := 0.0
			var gi := g.floor()
			for yy in range(-1, 2):
				for xx in range(-1, 2):
					var id := gi + Vector2(xx, yy)
					var h := hash42(id + Vector2(float(int(l["seed"]) % 997) * 17.0, 0.0))
					if h.x > pa:
						continue
					var fp := id + Vector2(0.2 + 0.6 * h.y, 0.2 + 0.6 * h.z) - g
					var r := lerpf(0.3, 0.5, h.w) * lerpf(0.8, 1.15, cl) if kind == KIND_CELLS else lerpf(0.22, 0.38, h.w)
					if kind == KIND_CELLS and int(p["flags"]) & F_CASTELLANUS:
						r *= 0.65
					best = maxf(best, 1.0 - fp.length() / r)
			var fill := float(p["fill"]) * cl
			return clampf(maxf(smoothstep(0.0, 0.15, best), fill), 0.0, 1.0)
		KIND_TOWER:
			var cell := float(p["cell"])
			var g := q / cell
			var gi := g.floor()
			var best := 0.0
			var w := wind_to(l)
			for yy in range(-1, 2):
				for xx in range(-1, 2):
					var id := gi + Vector2(xx, yy)
					var h := hash42(id + Vector2(float(int(l["seed"]) % 997) * 17.0, 0.0))
					if h.x > cov:
						continue
					var c := (id + Vector2(0.25 + 0.5 * h.y, 0.25 + 0.5 * h.z)) * cell
					best = maxf(best, 1.0 - (q - c).length() / float(p["k"]))
					var ar := float(p["anvil"])
					if ar > 0.0:
						var dq := q - c - w * (ar * 0.55 + float(p["shear"]) * (float(p["top"]) - float(l["base"])) * 0.5)
						var au := dq.dot(w) / ar
						var av := dq.dot(Vector2(-w.y, w.x)) / (ar * 0.55)
						best = maxf(best, 1.0 - Vector2(au, av).length())
			return clampf(smoothstep(0.0, 0.1, best), 0.0, 1.0)
	return 0.0


## Центры облаков-ячеек слоя (Cb - башни, линзы, клетки Cu / Sc / Ac) в квадрате вокруг точки center (мир, м) с
## полустороной radius: [Vector2 мира] - для молний, полос дождя, прицела камеры. Пелены и верхний ярус - [].
static func cell_centers(l: Dictionary, drift: Vector2, center: Vector2, radius: float) -> Array:
	var p := render_params(l)
	var kind := int(p["kind"])
	if kind != KIND_CELLS and kind != KIND_TOWER and kind != KIND_LENS:
		return []
	var dr := drift + seed_offset(int(l["seed"]))
	var cov := float(l["coverage"])
	var cell := float(p["cell"])
	var st := float(p["stretch"])
	var w := wind_to(l)
	var wp := Vector2(-w.y, w.x)
	var out := []
	var q0 := center - dr
	# сетка ячеек - в осях ветра (кроме башен) с вытяжкой
	var su := cell * (st if kind == KIND_CELLS else 1.0)
	var sv := cell * (st if kind == KIND_LENS else 1.0)
	var n := int(ceil(radius / minf(su, sv))) + 1
	var g0 := Vector2(q0.dot(w) / su, q0.dot(wp) / sv) if kind != KIND_TOWER else q0 / cell
	g0 = g0.floor()
	for yy in range(-n, n + 1):
		for xx in range(-n, n + 1):
			var id := g0 + Vector2(xx, yy)
			var h := hash42(id + Vector2(float(int(l["seed"]) % 997) * 17.0, 0.0))
			var c: Vector2
			if kind == KIND_TOWER:
				if h.x > cov:
					continue
				c = (id + Vector2(0.25 + 0.5 * h.y, 0.25 + 0.5 * h.z)) * cell
			else:
				var g := id + Vector2(0.2 + 0.6 * h.y, 0.2 + 0.6 * h.z)
				c = w * (g.x * su) + wp * (g.y * sv)
				var cl := clampf(cov + (_slice(c / 48000.0) - 0.67) * 2.5 * (1.0 - cov), 0.0, 1.0)
				var pa := clampf(cl * 1.6, 0.0, 1.0) if kind == KIND_CELLS else cl
				if h.x > pa:
					continue
			c += dr
			if absf(c.x - center.x) <= radius and absf(c.y - center.y) <= radius:
				out.append(c)
	return out


## Карта покрытия (как в марше): крупный масштаб шума формы, 48 км.
static func _cov_map(q: Vector2, cov: float) -> float:
	var wc := _slice(q / 48000.0)
	return clampf(remap(wc, 1.0 - cov * 1.25, 1.15 - cov * 0.6, 0.0, 1.0), 0.0, 1.0) * clampf(cov * 1.6, 0.0, 1.0)


static func remap(v: float, a: float, b: float, c: float, d: float) -> float:
	return c + (v - a) / maxf(b - a, 1e-4) * (d - c)


## Хэш ячейки 2D -> 4 числа 0..1 (тот же, что cl_hash42 в шейдере).
static func hash42(p: Vector2) -> Vector4:
	p = Vector2(fposmod(p.x, 4096.0), fposmod(p.y, 4096.0))
	var a := Vector4(_fr(p.x * 0.1031), _fr(p.y * 0.1030), _fr(p.x * 0.0973), _fr(p.y * 0.1099))
	var dd := a.x * (a.w + 33.33) + a.y * (a.z + 33.33) + a.z * (a.x + 33.33) + a.w * (a.y + 33.33)
	a += Vector4(dd, dd, dd, dd)
	return Vector4(_fr((a.x + a.y) * a.z), _fr((a.x + a.z) * a.y), _fr((a.y + a.z) * a.w), _fr((a.z + a.w) * a.x))


static func _fr(v: float) -> float:
	return v - floorf(v)


## Срез r шума формы на высоте 0.37 тайла (карта покрытия), билинейно, с повтором; без файла - 0.5.
static func _slice(uv: Vector2) -> float:
	if _cov_n == 0:
		_load_slice()
	if _cov_n <= 1:
		return 0.5
	var n := _cov_n
	var x := fposmod(uv.x * n - 0.5, n)
	var y := fposmod(uv.y * n - 0.5, n)
	var x0 := int(x)
	var y0 := int(y)
	var fx := x - x0
	var fy := y - y0
	var x1 := (x0 + 1) % n
	var y1 := (y0 + 1) % n
	var a := lerpf(_cov_slice[y0 * n + x0], _cov_slice[y0 * n + x1], fx)
	var b := lerpf(_cov_slice[y1 * n + x0], _cov_slice[y1 * n + x1], fx)
	return lerpf(a, b, fy)


## Шум формы облаков: {"n": размер, "data": RGBA8 n^3} (запечённый Перлин-Уорли, сжат zstd) или пусто.
static func load_noise(path: String) -> Dictionary:
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return {}
	var n := f.get_32()
	if n <= 0 or n > 512:
		return {}
	var data := f.get_buffer(n * n * n * 4)
	if data.size() != n * n * n * 4:
		return {}
	return {"n": n, "data": data}


## Срез карты покрытия (r на высоте 0.37 тайла 3D-шума: x - по u, z - по w) - один раз.
static func _load_slice(noise := {}) -> void:
	if noise.is_empty():
		noise = load_noise(SHAPE_PATH)
	if noise.is_empty():
		_cov_n = 1
		return
	var n: int = noise["n"]
	var data: PackedByteArray = noise["data"]
	var yy := clampi(int(0.37 * n), 0, n - 1)
	_cov_slice.resize(n * n)
	for z in n:
		for x in n:
			_cov_slice[z * n + x] = data[((z * n + yy) * n + x) * 4] / 255.0
	_cov_n = n


## Срез карты покрытия из уже загруженного шума (TerraSky грузит шум один раз).
static func set_noise(noise: Dictionary) -> void:
	if _cov_n <= 1 and not noise.is_empty():
		_load_slice(noise)


# ---------------- пресеты ----------------

## Каталог пресетов (data/cloud_presets.json): [{id, ru, en, layers: [...]}].
static func load_presets() -> Array:
	if not presets.is_empty():
		return presets
	var f := FileAccess.open(PRESETS_PATH, FileAccess.READ)
	if f == null:
		push_warning("CloudLayers: нет " + PRESETS_PATH)
		return presets
	var j = JSON.parse_string(f.get_as_text())
	if j is Dictionary and j.get("presets") is Array:
		presets = j["presets"]
	_preset_index.clear()
	for i in presets.size():
		_preset_index[str(presets[i].get("id", ""))] = i
	return presets


## Пресет по id или пусто.
static func preset(id: String) -> Dictionary:
	load_presets()
	return presets[_preset_index[id]] if _preset_index.has(id) else {}


## Слои пресета (полные, проверенные normalize) или [] для неизвестного id.
static func preset_layers(id: String) -> Array:
	var p := preset(id)
	var out := []
	for l in p.get("layers", []):
		out.append(make(str(l.get("genus", "Cu")), l))
	return out


## id пресетов по порядку каталога.
static func preset_ids() -> Array:
	load_presets()
	return presets.map(func(p): return str(p.get("id", "")))
