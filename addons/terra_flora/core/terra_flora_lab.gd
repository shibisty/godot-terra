@tool
class_name TerraFloraLab
extends RefCounted
## Дерево, куст или трава по признакам породы (presets: trees, shrubs, herbs): признаки → параметры генератора (C++, TerraFlora.plant_generate) →
## сетки коры, листвы, цветов и плодов в бюджете треугольников → атласы карточек (силуэт и жилки листа, хвоя, цветки).
## Возраст 0…1 (росток → старое), жизненность 1…0 (живое → сухое → мёртвое). LOD 0…2 — отдельные сетки.
## Перенесено из старой Terra (TerraPlantLab). Цвет, шероховатость и состояния поверхностей — не здесь: их даёт проект
## материала из редактора (TerraFloraMaterials), атлас листвы несёт только форму.
## Всё, кроме build_mesh и текстур, можно звать из рабочего потока.

const FILES := ["res://addons/terra_flora/presets/trees.json", "res://addons/terra_flora/presets/shrubs.json",
	"res://addons/terra_flora/presets/herbs.json", "res://addons/terra_flora/presets/debris.json"]

## Типы цветов (flowers.type): цветки с лепестками (яблоня), свеча (каштан, сирень), серёжка (дуб, берёза, ива),
## объёмная головка — лепестки вокруг середины (роза, ромашка).
const FLOWER_TYPES := ["none", "petals", "panicle", "catkin", "head"]
## Типы плодов (fruits.type); puff — пух одуванчика, spike — початок рогоза и колос.
const FRUIT_TYPES := ["none", "apple", "acorn", "capsule", "cone", "card", "puff", "spike"]
## Широкие листья трав и вайи вблизи — «галочкой»: глубина середины, доля ширины.
const HERB_FOLD := 0.18
const HERB_FOLD_WIDTH := 0.1
## Как умирает / умерло (сила — по жизненности: ниже — сильнее).
const DEATHS := ["dry", "burnt", "rotten"]
const DEATH_NAMES := ["сухое", "сгоревшее", "трухлявое"]
## Корни: признаки группы roots → параметры генератора.
const ROOT_KEYS := {"count": "root_count", "length": "root_length", "radius": "root_radius", "depth": "root_depth",
	"surface": "root_surface", "peek": "root_peek", "branch": "root_branch", "sinuous": "root_sinuous",
	"exposure": "root_exposure", "tap": "root_tap", "flow": "root_flow", "merge": "root_merge"}
## Мутации (редкое отклонение роста, своё зерно; вероятность — aging.mutation): 0 — нет.
const MUTATIONS := ["нет", "вилка (три вершины)", "извитой ствол", "сабля (лёг и поднялся)", "ведьмина метла", "кап",
	"карлик", "цвет листвы"]
const MONTHS := ["январь", "февраль", "март", "апрель", "май", "июнь", "июль", "август", "сентябрь", "октябрь",
	"ноябрь", "декабрь"]

static var _core: Object = null
static var _presets := {}
static var _tex_cache := {}
static var _quad_cache := {}
static var _mutex := Mutex.new()


## Генератор (GDExtension); null — библиотека не собрана (particles_native.bat).
static func native() -> Object:
	_mutex.lock()
	if _core == null and ClassDB.class_exists(&"TerraFlora"):
		_core = ClassDB.instantiate(&"TerraFlora")
	_mutex.unlock()
	return _core


static func available() -> bool:
	return native() != null


static func presets() -> Dictionary:
	_mutex.lock()
	if _presets.is_empty():
		for f: String in FILES:
			_presets.merge(TerraFloraPresets.load_file(f))
	_mutex.unlock()
	return _presets


## Признаки породы со всем, что она берёт у родителя ("extends"); пусто — такой породы нет.
static func spec(id: String) -> Dictionary:
	return TerraFloraPresets.resolved(presets(), id)


static func is_herb(sp: Dictionary) -> bool:
	return str(sp.get("form", "tree")) == "herb"


## Имена пород: трав или деревьев и кустов (и валежника с пнями).
static func names(herbs: bool) -> PackedStringArray:
	var out := PackedStringArray()
	for id: String in presets():
		var sp := spec(id)
		if is_herb(sp) == herbs and str((sp.get("debris", {}) as Dictionary).get("type", "")) != "rock":      # валуны строит TerraStone
			out.append(id)
	return out


static func age_name(age: float) -> String:
	if age < 0.08:
		return "росток"
	if age < 0.3:
		return "молодое"
	if age < 0.65:
		return "средневозрастное"
	if age < 0.88:
		return "взрослое"
	return "старое"


static func _c(v: Variant, def := Color.WHITE) -> Color:
	if v is Color:
		return v
	if v is String and (v as String).begins_with("#"):
		return Color.html(v)
	if v is Array and (v as Array).size() >= 3:
		return Color(float(v[0]), float(v[1]), float(v[2]))
	return def


## Признаки вида → параметры генератора (плоский словарь C++).
static func death_index(v: Variant) -> int:
	if v is int or v is float:
		return clampi(int(v), 0, DEATHS.size() - 1)
	return maxi(0, DEATHS.find(str(v)))


## opts: {"death": 0..2 / "dry" | "burnt" | "rotten", "ground": {"n", "size", "h": PackedFloat32Array}} —
## вид смерти и земля вокруг (в осях растения; корни ложатся по ней, у обрыва — свисают).
static func to_native(sp: Dictionary, age: float, vitality: float, seed: int, lod := 0, opts := {}) -> Dictionary:
	var g: Dictionary = sp.get("growth", {})
	var tr: Dictionary = sp.get("trunk", {})
	var cr: Dictionary = sp.get("crown", {})
	var fo: Dictionary = sp.get("foliage", {})
	var ag: Dictionary = sp.get("aging", {})
	var bk: Dictionary = sp.get("bark", {})
	var d := {"seed": seed, "age": age, "vitality": vitality, "lod": lod}
	for k in ["height", "height_var", "growth_k"]:
		if g.has(k):
			d[k] = float(g[k])
	for k in ["radius", "taper", "flare", "lean", "wiggle", "wiggle_freq"]:
		if tr.has(k):
			d[k] = float(tr[k])
	if tr.has("stems"):
		d["stems"] = int(tr["stems"])
	for k in ["node_step", "node_bulge"]:
		if tr.has(k):
			d[k] = float(tr[k])
	if tr.has("node_levels"):
		d["node_levels"] = int(tr["node_levels"])
	for k in ["crown_base", "crown_base_young", "prune", "split", "split_at"]:
		if cr.has(k):
			d[k] = float(cr[k])
	for k in ["shape", "shape_young", "levels"]:
		if cr.has(k):
			d[k] = int(cr[k])
	var ft := str(fo.get("type", "leaf"))
	d["leaf_type"] = 0 if ft == "none" else (2 if ft == "needle" else 1)
	var fmap := {"size": "leaf_size", "aspect": "leaf_aspect", "density": "leaf_density", "start": "leaf_start",
		"angle": "leaf_angle", "up": "leaf_up", "cluster": "leaf_cluster", "tip_bias": "leaf_tip_bias",
		"fold": "leaf_fold", "needle_radial": "needle_radial"}
	for k in fmap:
		if fo.has(k):
			d[fmap[k]] = float(fo[k])
	if fo.has("levels"):
		d["leaf_levels"] = int(fo["levels"])
	if fo.has("ranks"):
		d["leaf_ranks"] = int(fo["ranks"])
	# карточка — квадратная, как ячейка атласа: форма листа и хвои — в самой текстуре; лента злака — узкая
	d["leaf_aspect"] = clampf(float(fo.get("aspect", 0.08)), 0.02, 1.0) if ft == "blade" else 1.0
	if is_herb(sp):
		# трава — пучок лент от земли и стебли: группа herb → herb_*
		d["form"] = 1
		var hb: Dictionary = sp.get("herb", {})
		for k: String in hb:
			d["herb_" + k] = int(hb[k]) if k in ["blades", "stems"] else float(hb[k])
		if not hb.has("fold"):
			d["herb_fold"] = HERB_FOLD if ft == "frond" or (ft != "blade" and float(hb.get("width", 0.0)) >= HERB_FOLD_WIDTH) else 0.0
	for k in ["stub_len", "old_irregular", "dead_branches", "snag", "hollow", "hollow_size", "mutation"]:
		if ag.has(k):
			d[k] = float(ag[k])
	d["bark_tile"] = float(bk.get("tile", 0.6))
	var rt: Dictionary = sp.get("roots", {})
	for k in ROOT_KEYS:
		if rt.has(k):
			d[ROOT_KEYS[k]] = int(rt[k]) if k == "count" else float(rt[k])
	# изгибы: резкость в точках изгиба, ячейка поля стока; правки скелета
	var bn: Dictionary = sp.get("bends", {})
	if bn.has("sharp"):
		d["bend_sharp"] = float(bn["sharp"])
	if bn.has("flow_scale"):
		d["flow_scale"] = float(bn["flow_scale"])
	if not (opts.get("edits", []) as Array).is_empty():
		d["edits"] = opts["edits"]
	if bool(opts.get("skeleton", false)):
		d["skeleton"] = true
	d["death"] = death_index(opts.get("death", 0))
	d["mutation_force"] = int(opts.get("mutation", -1))
	if not (opts.get("obstacles", []) as Array).is_empty():
		d["obstacles"] = opts["obstacles"]
	var gr: Dictionary = opts.get("ground", {})
	if int(gr.get("n", 0)) >= 2:
		d["ground"] = gr["h"]
		d["ground_n"] = int(gr["n"])
		d["ground_size"] = float(gr["size"])
	var fl: Dictionary = sp.get("flowers", {})
	var fti := FLOWER_TYPES.find(str(fl.get("type", "none")))
	if fti > 0:
		d["flower_type"] = 2 if FLOWER_TYPES[fti] == "head" else 1
		var hmap := {"petals": "petal_n", "layers": "petal_layers", "petal_len": "petal_len", "petal_w": "petal_w",
			"cup": "petal_cup", "layer_cup": "petal_layer_cup", "curl": "petal_curl", "disc": "head_disc", "dome": "head_dome",
			"nod": "head_nod", "heads": "herb_heads"}
		for k: String in hmap:
			if fl.has(k):
				d[hmap[k]] = int(fl[k]) if k in ["petals", "layers", "heads"] else float(fl[k])
		d["flower_density"] = float(fl.get("density", 4.0))
		d["flower_size"] = float(fl.get("size", 0.1))
		d["flower_start"] = float(fl.get("start", 0.4))
		d["flower_up"] = float(fl.get("up", [0.0, 0.0, 1.0, -1.0, 0.0][fti]))
	var fr: Dictionary = sp.get("fruits", {})
	var fri := fruit_type(fr)
	if fri > 0:
		d["fruit_type"] = fri
		d["fruit_density"] = float(fr.get("density", 2.0))
		d["fruit_size"] = float(fr.get("size", 0.07))
		d["fruit_aspect"] = float(fr.get("aspect", 1.0))
		d["fruit_hang"] = float(fr.get("hang", 0.03))
		d["fruit_start"] = float(fr.get("start", 0.4))
	if fti > 0 or fri > 0:
		d["fruit_age"] = float(fr.get("age", fl.get("age", 0.3)))
	var lv := []
	for b in sp.get("branches", []):
		if b is Dictionary:
			var o := {}
			for k in b:
				if b[k] is float or b[k] is int:
					o[k] = float(b[k])
			lv.append(o)
	d["lv"] = lv
	return d


## Плоды: тип генератора (1…7), 0 — нет.
static func fruit_type(fr: Dictionary) -> int:
	return maxi(0, FRUIT_TYPES.find(str(fr.get("type", "none"))))


## Бюджет треугольников растения на LOD 0 / 1 / 2 (дерево выше ~20 м; ниже — меньше, tris_budget). Делится по
## поверхностям: кора — до SHARE_BARK (у листопадных — больше: зимой видна только кора), цветы — до SHARE_FLOWERS, плоды — до
## SHARE_FRUITS (на LOD 2 плодов нет), остальное — листва. Не влезает — листва и цветы крупнее и реже (площадь та же:
## на карточке больше листьев), плоды реже (на LOD 1 — и крупнее), кора — тонкие побеги проще, тончайшие без трубки
## (листва — на их месте).
const TRIS_BUDGET := [40000, 7500, 2400]
const SHARE_BARK := 0.3
const SHARE_BARK_DECIDUOUS := 0.35
const SHARE_BARK_NEEDLE := 0.22
## Доли остатка (после коры): цветы (серёжки, свечи — меньше: видны недолго), плоды (по LOD: на LOD 1 — точки) — не
## больше; остальное — листве.
const SHARE_FLOWERS := [0.35, 0.45, 0.45]
const SHARE_CATKINS := 0.15
const SHARE_FRUITS := [0.2, 0.08, 0.0]
## Цветов на LOD 0 до бюджета треугольников (карточек): реже — карточки крупнее, цвета на кроне столько же, сколько было.
const FLOWER_REF := 8000
## Наибольшая длина карточки листвы, доля высоты растения (LOD 0 / 1 / 2; хвоя — крестом, листья — одной): крупнее —
## крона из «пластин»; густая крона (ель: карточки в десятки слоёв) — реже, а не крупнее (на просвет не видно).
const CARD_MAX := [0.08, 0.16, 0.25]
const CARD_MAX_NEEDLE := [0.07, 0.1, 0.14]
## Негустая хвоя (сосна) — карточек реже: крупные карточки меньше перекрываются (покрытие против LOD 0 — по снимкам)
const NEEDLE_SPARSE := [0.85, 0.72, 0.55]
## … и не длиннее карточки вида × столько (мелкий лист берёзы: карточка — клок кроны, а не «папоротник» на метры);
## листьев на ней — сколько нужно (атлас гуще: atlas_k), крона не реже.
const CARD_MAX_BASE := [6.0, 14.0, 24.0]
## Побегов последнего уровня на LOD (ЦП и память генератора): больше — реже (длиннее не становятся), листья — на
## оставшихся. Один на всех LOD — скелет дальних LOD тот же, что у LOD 0 (листва — по тому же объёму кроны).
const TWIG_BUDGET := [5000, 5000, 5000]


## Бюджет треугольников растения высотой H на LOD. Ниже ~15 м LOD 0 легче (до ×0.6); LOD 1 и 2 — как у высоких: LOD
## по размеру на экране — дерево любой высоты включает их, когда оно той же высоты в пикселях.
static func tris_budget(lod: int, H: float) -> int:
	var k := clampf(0.5 + 0.5 * H / 15.0, 0.6, 1.0) if lod == 0 else 1.0
	return int(TRIS_BUDGET[clampi(lod, 0, 2)] * k)


## Сгенерировать: {bark, leaves, flowers, fruits — поверхности, stats, params, limb_lines, root_lines} в бюджете LOD.
## opts: {"death", "mutation", "ground", "obstacles", "budget_k" — бюджет ×, "no_budget", "full_cards"}.
static func generate_raw(sp: Dictionary, age: float, vitality: float, seed: int, lod := 0, opts := {}) -> Dictionary:
	var core := native()
	if core == null or sp.is_empty():
		return {}
	var d := to_native(sp, age, vitality, seed, lod, opts)
	lod = clampi(lod, 0, 2)
	if is_herb(sp):
		# у травы бюджета нет: генератор сам берёт на дальних LOD ленты реже и шире
		if lod == 2:
			d["fruit_scale"] = 1.0
		# стебель в миллиметры толщиной: граней и колец — на ступень меньше (bark_r — радиусы ступеней трубки), вдали — три грани
		d["bark_r"] = PackedFloat32Array([0.006, 0.0, 0.0] if lod == 0 else [9.0, 9.0, 0.0])
		if lod > 0:
			d["radial_max"] = 3
		var h: Dictionary = core.call("plant_generate", d)
		h["params"] = d
		return h
	var organs := []
	for k in ["flower_density", "fruit_density"]:
		if d.has(k):
			organs.append(k)
	# подбор бюджета — только счёт (count_only: без сетки, быстро и без памяти), сетка — один раз в конце
	d["count_only"] = true
	d["leaf_cluster_ref"] = maxf(1.0, float(d.get("leaf_cluster", 1.0)))
	var r: Dictionary = core.call("plant_generate", d)
	# 1) побеги последнего уровня (ЦП): реже, листья, цветы и плоды — на оставшихся
	var tb: int = TWIG_BUDGET[lod]
	for it in 4:
		var stems: Array = r["stats"]["stems"]
		var last := 0
		for i in range(stems.size() - 1, 0, -1):
			if int(stems[i]) > 0:
				last = i
				break
		var over_t := float(stems[last]) / tb if last >= 2 else 0.0
		if over_t <= 1.15:
			break
		var lv: Array = d["lv"]
		if last - 1 >= lv.size():
			break
		var L: Dictionary = lv[last - 1]
		L["count"] = float(L.get("count", 4.0)) / over_t
		# всё — на оставшиеся (прежде — не больше ×4: дальние LOD теряли листву и выглядели реже)
		d["leaf_density"] = float(d.get("leaf_density", 30.0)) * over_t
		for k in organs:
			d[k] = float(d[k]) * over_t
		r = core.call("plant_generate", d)
	# 2) треугольники по поверхностям (opts.no_budget — без: проверки генератора, полная сетка)
	if not bool(opts.get("no_budget", false)):
		r = _fit_tris(core, d, r, sp, lod, float(opts.get("budget_k", 1.0)))
	d.erase("count_only")
	# карточки листвы по форме — четырёхугольник вокруг закрытого в варианте атласа (того, что возьмут материалы)
	if not bool(opts.get("full_cards", false)):
		var fo: Dictionary = sp.get("foliage", {})
		var ka := float(d.get("atlas_k", d.get("leaf_cluster", 1.0))) / maxf(1.0, float(fo.get("cluster", 1.0)))
		var cq := card_quads(sp, ka, lod)
		if not cq.is_empty():
			d["card_quad"] = cq["quad"]
			d["card_quad_area"] = cq["area"]
	r = core.call("plant_generate", d)
	for k in ["card_quad", "card_quad_area"]:
		d.erase(k)
	r["params"] = d
	return r


## Карточки листвы по форме (plant_card_quads). Атлас вида при k (как у материалов: leaf_atlas) — в
## клетке CARD_QUAD_CELL пикс., у листопадных — вместе с веточками зимы (тот же квадрат зимой — голой веточкой; маска
## веточек — в 4 раза подробнее, по наибольшему в блоке);
## четырёхугольник наименьшей площади вокруг закрытого, с запасом CARD_QUAD_MARGIN (доля клетки по LOD: на дальних LOD
## атлас берётся с мелких мип-уровней — силуэт размыт). Любой поток; на атлас — один раз (кэш в памяти).
## → {quad: PackedFloat32Array 32, area: 4, cover: 4} или {} (нет ядра, нет листвы).
const CARD_QUAD_CELL := 64
const CARD_QUAD_MARGIN := [0.03, 0.05, 0.07]


static func card_quads(sp: Dictionary, k: float, lod: int) -> Dictionary:
	var core := native()
	var fo0: Dictionary = sp.get("foliage", {})
	var type := str(fo0.get("type", "leaf"))
	if type == "none":
		return {}
	var fo := _leaf_atlas_fo(sp, k, false)
	var se: Dictionary = sp.get("season", {})
	var winter := not bool(se.get("evergreen", true)) and type in ["leaf", "needle"]
	var key := "%s|%d|%d|%s" % [JSON.stringify(fo), CARD_QUAD_CELL, clampi(lod, 0, 2), str(winter)]
	_mutex.lock()
	var hit = _quad_cache.get(key)
	_mutex.unlock()
	if hit != null:
		return hit
	var img := _leaf_atlas_image(fo, CARD_QUAD_CELL, false)
	var data := img.get_data()
	if winter:
		# веточки тонкие (штрих ~2 пикс. при 256): маска — в 4 раза подробнее, наибольшее по блоку 4 × 4 (ни одна веточка
		# не теряется)
		var tw := _leaf_atlas_image(_leaf_atlas_fo(sp, k, true), CARD_QUAD_CELL * 4, true).get_data()
		var W := img.get_width()
		var W4 := W * 4
		for y in W:
			for x in W:
				var a := 0
				for dy in 4:
					var row := ((y * 4 + dy) * W4 + x * 4) * 4 + 3
					for dx in 4:
						a = maxi(a, tw[row + dx * 4])
				var i := (y * W + x) * 4 + 3
				data[i] = maxi(data[i], a)
	var r: Dictionary = core.call("plant_card_quads", data, img.get_width(), img.get_height(),
		{"cut": 128, "margin": float(CARD_QUAD_MARGIN[clampi(lod, 0, 2)])})
	if r.is_empty():
		return {}
	_mutex.lock()
	_quad_cache[key] = r
	_mutex.unlock()
	return r


## Бюджет треугольников (d — параметры генератора, r — счёт по ним) → d в бюджете (листва, цветы, плоды, ступени коры);
## → последний счёт.
static func _fit_tris(core: Object, d: Dictionary, r: Dictionary, sp: Dictionary, lod: int, bk := 1.0) -> Dictionary:
	var st: Dictionary = r["stats"]
	var T := int(tris_budget(lod, float(st.get("height", 10.0))) * clampf(bk, 0.1, 1.0))
	var nb := int(st.get("tris_bark_full", 0))
	var nl := int(st.get("tris_leaves", 0))
	var nfl := int(st.get("tris_flowers", 0))
	var nfr := int(st.get("tris_fruits", 0))
	if nb + nl + nfl + nfr <= T:
		return r
	var se: Dictionary = sp.get("season", {})
	var needle := int(d.get("leaf_type", 1)) == 2
	var deciduous := not bool(se.get("evergreen", true))
	var share_b := SHARE_BARK_DECIDUOUS if deciduous else (SHARE_BARK_NEEDLE if needle else SHARE_BARK)
	if float(d.get("node_step", 0.0)) > 0.0:
		share_b = 0.5      # стебли с узлами (бамбук) — главное в виде
	if lod >= 2:
		nfr = 0
	# LOD 0: листья без сгиба по жилке (2 треугольника вместо 4), если листва не влезает
	if lod == 0 and float(d.get("leaf_fold", 0.12)) > 0.0 and int(d.get("leaf_type", 1)) == 1 and nb + nl + nfl + nfr > T:
		d["leaf_fold"] = 0.0
		nl /= 2
	var bb := mini(nb, int(T * share_b))
	# остаток: плоды — до SHARE_FRUITS, цветы — до SHARE_FLOWERS, листва — остальное; лишнее у кого-то — другим
	var rest := T - bb
	var bfr := mini(nfr, int(rest * float(SHARE_FRUITS[lod])))
	var bfl := mini(nfl, int(rest * (SHARE_CATKINS if absf(float(d.get("flower_up", 0.0))) > 0.5 else float(SHARE_FLOWERS[lod]))))
	var bl := rest - bfr - bfl
	if bl > nl:
		var spare := bl - nl
		bl = nl
		var a1 := mini(spare, nfl - bfl)
		bfl += a1
		spare -= a1
		var a2 := mini(spare, nfr - bfr)
		bfr += a2
		spare -= a2
		bb = mini(nb, bb + spare)
	bl = maxi(bl, 1)
	# листва: крупнее и реже (не крупнее CARD_MAX высоты — дальше только реже)
	var lsz := maxf(0.01, float(d.get("leaf_size", 0.06)))
	var c0 := float(d.get("leaf_cluster", 1.0))
	var cap := minf(float((CARD_MAX_NEEDLE if needle else CARD_MAX)[lod]) * float(st.get("height", 10.0)),
		lsz * sqrt(maxf(1.0, float(d.get("leaf_cluster_ref", c0)))) * float(CARD_MAX_BASE[lod]))
	var kmax := pow(cap / lsz, 2.0)
	var dens0 := float(d.get("leaf_density", 30.0))
	if nl > bl:
		var kneed := c0 * float(nl) / bl
		if kneed > kmax and kmax > c0:
			d["leaf_cluster"] = kmax
			d["leaf_density"] = float(d.get("leaf_density", 30.0)) * kmax / kneed
		elif kneed > kmax:
			d["leaf_density"] = float(d.get("leaf_density", 30.0)) * float(bl) / nl
		else:
			d["leaf_cluster"] = kneed
		# атлас — гуще (листьев на карточке — сколько нужно): кроме хвои LOD 0 (кисти вблизи — как были)
		if kneed > float(d["leaf_cluster"]) * 1.2 and (lod >= 1 or not needle):
			d["atlas_k"] = minf(kneed, float(d["leaf_cluster"]) * 6.0)
		# хвоя: на крупной карточке атлас гуще (веточек и хвоинок ×√k) — покрытие растёт быстрее площади; у негустой
		# кроны (сосна) — карточек реже, чтобы крона вдали не стала сплошной (густая — ель — упирается в бюджет раньше)
		if needle:
			var ka := float(d.get("atlas_k", d["leaf_cluster"]))
			# гуще атлас хвои не бывает: веточек и хвоинок на карточке — до ~×3.5 (16 / 260)
			if dens0 * sqrt(c0 / clampf(ka, c0, 12.0 * c0)) < float(d["leaf_density"]):
				# негустая крона: атлас — почти как у карточки вида (кисть растянута, а не сплошная лапа), карточек реже
				ka = minf(ka, 3.0 * c0)
				d["atlas_k"] = ka
				d["leaf_density"] = minf(float(d["leaf_density"]), dens0 * sqrt(c0 / maxf(c0, ka)) * float(NEEDLE_SPARSE[lod]))
	# цветы: реже, карточки крупнее (на карточке больше цветков — атлас по flower_scale); 3D-головки — только реже
	if nfl > bfl and d.has("flower_density"):
		var q := float(bfl) / nfl
		d["flower_density"] = float(d["flower_density"]) * q
		var tpf := maxf(1.0, float(nfl) / maxi(1, int(st.get("flowers", 1))))
		var ref := minf(float(nfl) / tpf, FLOWER_REF)
		var now := float(bfl) / tpf
		if int(d.get("flower_type", 1)) == 1 and ref > now:
			d["flower_scale"] = minf([2.5, 4.0, 7.0][lod], sqrt(ref / now))
	# плоды: реже; на LOD 1 — и крупнее (иначе цвет плодов на кроне пропадает)
	if lod >= 2:
		d["fruit_density"] = 0.0
	elif nfr > bfr and d.has("fruit_density"):
		var q2 := float(bfr) / nfr
		d["fruit_density"] = float(d["fruit_density"]) * q2
		if lod >= 1:
			d["fruit_scale"] = minf(2.5, 1.0 / sqrt(q2))
	# кора: радиусы ступеней — подбор генератора по счёту побегов; с ними побеги чуть другие (кольца реже — толщина
	# дочерних у основания другая), поэтому — проверка счётом с заданными радиусами и, если надо, подбор под меньший бюджет
	d["bark_budget"] = bb
	d.erase("bark_r")
	r = core.call("plant_generate", d)
	d["bark_r"] = r["stats"].get("bark_r", PackedFloat32Array([0.0, 0.0, 0.0]))
	for it in 4:
		r = core.call("plant_generate", d)
		var l2 := int(r["stats"].get("tris_leaves", 0))
		var b2 := int(r["stats"].get("tris_bark", 0))
		var ok_l := l2 <= bl * 1.12 or l2 == 0
		var ok_b := b2 <= bb * 1.1 or b2 == 0
		# цветы и плоды: счёт без бюджета упирается в предохранитель генератора (60 / 20 тыс.) — поправка по факту
		var ok_o := true
		for o in [["tris_flowers", "flower_density", bfl], ["tris_fruits", "fruit_density", bfr]]:
			var have := int(r["stats"].get(o[0], 0))
			if have > int(o[2]) * 1.15 + 50 and d.has(o[1]):
				d[o[1]] = float(d[o[1]]) * float(o[2]) / have
				ok_o = false
		if ok_l and ok_b and ok_o:
			break
		# листва — до бюджета (число карточек от укрупнения меняется не точно пропорционально)
		if not ok_l:
			var kc := float(d.get("leaf_cluster", 1.0))
			if kc * l2 / bl <= kmax:
				d["leaf_cluster"] = kc * l2 / bl
			else:
				d["leaf_density"] = float(d.get("leaf_density", 30.0)) * float(bl) / l2
		if not ok_b:
			d["bark_budget"] = maxi(1, int(int(d["bark_budget"]) * float(bb) / b2))
			d.erase("bark_r")
			d["bark_r"] = (core.call("plant_generate", d) as Dictionary)["stats"].get("bark_r", PackedFloat32Array([0.0, 0.0, 0.0]))
	return r


const CUSTOM_FLAGS := (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) \
	| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
const SURFACES := ["bark", "leaves", "flowers", "fruits"]


static func _arrays(m: Dictionary) -> Array:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	for e: Array in [[Mesh.ARRAY_VERTEX, "pos"], [Mesh.ARRAY_NORMAL, "nrm"], [Mesh.ARRAY_TANGENT, "tan"], [Mesh.ARRAY_TEX_UV, "uv"],
			[Mesh.ARRAY_TEX_UV2, "uv2"], [Mesh.ARRAY_COLOR, "col"], [Mesh.ARRAY_CUSTOM0, "c0"], [Mesh.ARRAY_CUSTOM1, "c1"],
			[Mesh.ARRAY_CUSTOM2, "c2"], [Mesh.ARRAY_CUSTOM3, "c3"], [Mesh.ARRAY_INDEX, "idx"]]:
		arr[e[0]] = m.get(e[1])
	return arr


## Сетка растения (поверхности — кора, листва, цветы, плоды — какие есть, по имени) с материалами.
static func build_mesh(raw: Dictionary, mats: Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	for si in SURFACES.size():
		var k: String = SURFACES[si]
		var m: Dictionary = raw.get(k, {})
		if m.is_empty() or int(m.get("verts", 0)) == 0 or si >= mats.size() or mats[si] == null:
			continue
		var arr := _arrays(m)
		var fl := CUSTOM_FLAGS
		if arr[Mesh.ARRAY_CUSTOM2] != null:
			fl |= (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT) \
				| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT)
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, fl)
		mesh.surface_set_material(mesh.get_surface_count() - 1, mats[si])
		mesh.surface_set_name(mesh.get_surface_count() - 1, k)
	return mesh


## Сторона клетки атласа листвы, пикселей (атлас — 2 × 2 клетки).
const LEAF_CELL := 256
## Толщина штриха веточек зимнего атласа, пикс. на ячейку 256.
const TWIG_STROKE := 2.2
## Сбоку трубка закрывает больше карточки той же площади (карточки повёрнуты как попало); на LOD 1, 2 карточки
## крупнее — веточки на них видны лучше (подбор по снимкам со сглаживанием против LOD 0)
const TWIG_K := [1.6, 1.3, 0.9]


static func leaf_atlas(sp: Dictionary, cell := LEAF_CELL, k := 1.0, twigs := false) -> Texture2D:
	var fo := _leaf_atlas_fo(sp, k, twigs)
	var key := "leaf:%s:%d" % [JSON.stringify(fo), cell]
	_mutex.lock()
	var hit = _tex_cache.get(key)
	_mutex.unlock()
	if hit != null:
		return hit
	var core := native()
	var needle := str(fo.get("type", "leaf")) == "needle"
	var img := _leaf_atlas_image(fo, cell, twigs)
	# нормали карточек — выпуклое тело по силуэту (лист сложен к жилке, хвоинка — цилиндр) и жилки по рисунку
	var ntex: Texture2D = null
	if not twigs:
		var np := {"dome": 2.5, "vein": 0.0, "radius": maxf(1.0, cell / 128.0)} if needle \
			else {"dome": float(fo.get("leaf_dome", 7.0)), "vein": float(fo.get("leaf_veins", 4.0)), "radius": cell / 40.0}
		var nd: PackedByteArray = core.call("plant_card_normal", img.get_data(), img.get_width(), img.get_height(), np)
		if nd.size() == img.get_width() * img.get_height() * 4:
			var ni := Image.create_from_data(img.get_width(), img.get_height(), false, Image.FORMAT_RGBA8, nd)
			ni.generate_mipmaps()
			ntex = ImageTexture.create_from_image(ni)
	return _leaf_atlas_finish(img, ntex, key, twigs, fo)


## Признаки атласа листвы по k (во сколько раз карточка крупнее; ступени — как у кэша атласов): листьев / кистей
## на карточке больше. twigs — веточки зимы.
static func _leaf_atlas_fo(sp: Dictionary, k: float, twigs: bool) -> Dictionary:
	var fo: Dictionary = sp.get("foliage", {}).duplicate()
	if twigs:
		fo["twigs"] = TWIG_STROKE
		if str(fo.get("type", "leaf")) == "needle":
			# лиственница: голый побег с короткими боковыми веточками — рисует тот же генератор, что у листвы
			fo["type"] = "leaf"
			fo["cluster"] = maxi(6, int(fo.get("sprays", 0)))
	k = maxf(1.0, k)
	var steps := [1.0, 1.5, 2.0, 3.0, 4.5, 7.0, 10.0, 15.0, 24.0, 36.0, 55.0, 80.0, 120.0, 180.0]
	var kq := 1.0
	for st in steps:
		if st <= k * 1.2:
			kq = st
	if str(fo.get("type", "leaf")) == "needle":
		fo["sprays"] = clampi(roundi(float(fo.get("sprays", 0)) * sqrt(kq) + (sqrt(kq) - 1.0) * 2.0), 0, 16)
		fo["needles"] = clampi(roundi(float(fo.get("needles", 40)) * sqrt(kq)), 8, 260)
	else:
		fo["cluster"] = clampi(roundi(float(fo.get("cluster", 1)) * kq), 1, 400)
	return fo


## Картинка атласа 2×2 (RGBA8, сторона 2 · cell; серая, A — силуэт) по признакам fo — любой поток.
static func _leaf_atlas_image(fo: Dictionary, cell: int, twigs: bool) -> Image:
	if twigs:
		return twig_atlas(fo, cell)
	var core := native()
	var img := Image.create(cell * 2, cell * 2, false, Image.FORMAT_RGBA8)
	var base := Color(0.62, 0.62, 0.62)     # серый — цвет даёт шейдер (живой / сухой / мёртвый)
	var needle := str(fo.get("type", "leaf")) == "needle"
	for i in 4:
		var w := cell
		var h := cell
		var data: PackedByteArray
		if str(fo.get("type", "leaf")) == "blade":
			data = blade_card(w, h, fo, 23 + i * 37)
		elif str(fo.get("type", "leaf")) == "frond":
			data = frond_card(w, h, fo, 23 + i * 37)
		elif needle:
			w = int(cell * clampf(float(fo.get("aspect", 0.5)), 0.2, 1.0))
			data = core.call("plant_needle_card", w, h, int(fo.get("needles", 40)), float(fo.get("needle_spread", 40.0)),
				int(fo.get("sprays", 0)), base, 17 + i * 31)
		else:
			w = cell
			data = core.call("plant_leaf_card_ex", w, h, {"cluster": int(fo.get("cluster", 1)), "aspect": float(fo.get("aspect", 0.6)), "tip": float(fo.get("tip", 0.6)),
				"serration": float(fo.get("serration", 0.3)), "lobes": int(fo.get("lobes", 0)),
				"lobe_depth": float(fo.get("lobe_depth", 0.0)), "leaflets": int(fo.get("leaflets", 0)),
				"color": base, "seed": 23 + i * 37, "veins": float(fo.get("veins", 0.7)),
				"vein_slope": float(fo.get("vein_slope", 1.6)), "vein_noise": float(fo.get("vein_noise", 0.35)),
				"vein_detail": float(fo.get("vein_detail", 0.5)), "vein_pairs": int(fo.get("vein_pairs", 0)),
				"vein_angle": float(fo.get("vein_angle", 50.0))})
		var ci := Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, data)
		if w != cell:
			var pad := Image.create(cell, cell, false, Image.FORMAT_RGBA8)
			pad.blit_rect(ci, Rect2i(0, 0, w, h), Vector2i((cell - w) / 2, 0))
			ci = pad
		img.blit_rect(ci, Rect2i(0, 0, cell, cell), Vector2i((i % 2) * cell, (i / 2) * cell))
	return img


## Голые веточки зимы, 2×2 (A — силуэт): ветвление от низа к краям карточки. Вдали штрих тоньше точки рвался бы в
## пунктир, поэтому каждый мип-уровень нарисован заново: штрих не тоньше TWIG_TEXELS, самых мелких веточек нет.
## Веточек на карточке тогда занято больше — карточек с ними шейдер оставляет меньше (twig_cover).
const TWIG_TEXELS := 1.25
const TWIG_LEVELS := 7


static func twig_atlas(fo: Dictionary, cell: int) -> Image:
	var depth := 3 if int(fo.get("cluster", 1)) > 8 else 2
	depth = mini(depth, 3 if cell >= 128 else 2 if cell >= 48 else 1 if cell >= 12 else 0)
	var out := PackedByteArray()
	out.resize(cell * cell * 16)
	out.fill(158)
	for i in range(3, out.size(), 4):
		out[i] = 0
	for q in 4:
		var segs: Array = []
		_twig_branch(segs, 23 + q * 37, Vector2(0.5, 0.99), 0.0, 0.92, depth, float(fo.get("twigs", TWIG_STROKE)) / 256.0)
		for s: Array in segs:
			var a: Vector2 = s[0] * cell
			var b: Vector2 = s[1] * cell
			var half := maxf(float(s[2]) * cell, TWIG_TEXELS) * 0.5
			var m := half + 1.0
			for y in range(maxi(0, int(minf(a.y, b.y) - m)), mini(cell, int(maxf(a.y, b.y) + m) + 1)):
				# только пиксели у отрезка: его промежуток на этой строке
				var x0 := minf(a.x, b.x)
				var x1 := maxf(a.x, b.x)
				if absf(b.y - a.y) > 1.0:
					var t0 := clampf((y - m - a.y) / (b.y - a.y), 0.0, 1.0)
					var t1 := clampf((y + 1.0 + m - a.y) / (b.y - a.y), 0.0, 1.0)
					x0 = lerpf(a.x, b.x, t0)
					x1 = lerpf(a.x, b.x, t1)
				for x in range(maxi(0, int(minf(x0, x1) - m)), mini(cell, int(maxf(x0, x1) + m) + 1)):
					var c := Vector2(x + 0.5, y + 0.5)
					var k := clampf(half + 0.5 - c.distance_to(Geometry2D.get_closest_point_to_segment(c, a, b)), 0.0, 1.0)
					var i := (((q / 2) * cell + y) * cell * 2 + (q % 2) * cell + x) * 4 + 3
					out[i] = maxi(out[i], int(k * 255.0))
	return Image.create_from_data(cell * 2, cell * 2, false, Image.FORMAT_RGBA8, out)


## Побег и его боковые. Случайность — от места в ветвлении: у уровней с разной глубиной общие веточки совпадают.
static func _twig_branch(segs: Array, seed: int, from: Vector2, ang: float, length: float, depth: int, w: float) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	if segs.is_empty():
		ang = rng.randf_range(-0.08, 0.08)
	var to := from + Vector2(sin(ang), -cos(ang)) * length
	segs.append([from, to, w])
	if depth <= 0:
		return
	var n := 3 if length > 0.3 else 2
	for i in n:
		var t := (i + 0.6 + rng.randf_range(-0.2, 0.2)) / (n + 0.3)
		var a := ang + (1.0 if i % 2 else -1.0) * rng.randf_range(0.45, 0.9)
		_twig_branch(segs, seed * 7 + i + 1, from.lerp(to, t), a, length * rng.randf_range(0.42, 0.58) * (1.0 - 0.35 * t), depth - 1, w * 0.8)


## Веточки со своими мип-уровнями; мета cover — доля закрытого по уровням.
static func _twig_texture(img: Image, fo: Dictionary) -> ImageTexture:
	var data := PackedByteArray()
	var cover := PackedFloat32Array()
	var size := img.get_width()
	var level := img
	while true:
		var d := level.get_data()
		var on := 0
		for i in range(3, d.size(), 4):
			on += int(d[i] >= 128)
		if cover.size() < TWIG_LEVELS:
			cover.append(maxf(on * 4.0 / d.size(), 0.01))
		data.append_array(d)
		if size <= 1:
			break
		size /= 2
		if size >= 4:
			level = twig_atlas(fo, size / 2)
		else:
			level = level.duplicate()
			level.resize(size, size, Image.INTERPOLATE_BILINEAR)
	var tex := ImageTexture.create_from_image(Image.create_from_data(img.get_width(), img.get_height(), true, Image.FORMAT_RGBA8, data))
	tex.set_meta(&"cover", cover)
	return tex


static func _leaf_atlas_finish(img: Image, ntex: Texture2D, key: String, twigs: bool, fo: Dictionary) -> Texture2D:
	# прозрачные пиксели — средний цвет листвы (иначе чёрный фон подмешивается в мип-уровни и крона вдали темнеет),
	# мип-уровни — с тем же покрытием по порогу
	var tex: ImageTexture
	if twigs:
		tex = _twig_texture(img, fo)
	else:
		fill_transparent(img)
		tex = ImageTexture.create_from_image(coverage_mips(img, 0.5, true))
	if ntex != null:
		tex.set_meta(&"normal", ntex)
	_mutex.lock()
	_tex_cache[key] = tex
	_mutex.unlock()
	return tex


## Карточка ленты (лист злака, осоки, тростника, водоросли): во всю ширину, к концу сужается (tip — с какой доли
## длины), продольные жилки (veins — сколько), средняя жилка; низ (основание) — внизу картинки. Серый: цвет — шейдер.
static func blade_card(w: int, h: int, fo: Dictionary, seed: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(w * h * 4)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var tip := clampf(float(fo.get("tip", 0.7)) + rng.randf_range(-0.08, 0.08), 0.2, 0.95)
	var veins := maxf(2.0, float(fo.get("veins", 7.0)))
	var midrib := float(fo.get("midrib", 0.5))
	var wk := rng.randf_range(0.85, 1.0)
	for y in h:
		var along := 1.0 - (y + 0.5) / h
		var taper := 1.0 - pow(clampf((along - tip) / maxf(0.01, 1.0 - tip), 0.0, 1.0), 1.4)
		var hw := 0.5 * wk * (0.94 - 0.08 * along) * taper
		for x in w:
			var u := (x + 0.5) / w - 0.5
			var cov := clampf((hw - absf(u)) * w + 0.5, 0.0, 1.0)
			var lum := 0.62 * (0.94 + 0.06 * cos(u * TAU * veins))
			lum *= 1.0 + midrib * 0.12 * exp(-u * u / 0.0006)
			lum *= 0.96 + 0.08 * along
			var o := (y * w + x) * 4
			var b := int(clampf(lum, 0.0, 1.0) * 255.0)
			out[o] = b
			out[o + 1] = b
			out[o + 2] = b
			out[o + 3] = int(cov * 255.0)
	return out


## Карточка вайи папоротника (перистый лист на всю ленту травы): черешок (stipe — доля длины без перышек), рахис,
## пары перышек (pinnae) под углом pinna_angle ° к рахису, их длина — по огибающей (lanceolate — шире у середины:
## щитовник; deltoid — шире у основания: орляк), край перышка — долями (lobes); frond_aspect — ширина вайи / длина
## (лента травы растягивает ячейку на herb_width × herb_len). Серый: цвет — шейдер. Считается в половину размера.
static func frond_card(w: int, h: int, fo: Dictionary, seed: int) -> PackedByteArray:
	var w2 := maxi(8, w / 2)
	var h2 := maxi(8, h / 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var asp := clampf(float(fo.get("frond_aspect", 0.32)), 0.05, 1.0)
	var npair := clampi(int(fo.get("pinnae", 16)) + rng.randi_range(-1, 1), 4, 40)
	var stipe := clampf(float(fo.get("stipe", 0.15)), 0.0, 0.6)
	var ang := deg_to_rad(clampf(float(fo.get("pinna_angle", 62.0)) + rng.randf_range(-4.0, 4.0), 20.0, 88.0))
	var lobes := maxf(0.0, float(fo.get("lobes", 8.0)))
	var deltoid := str(fo.get("frond_shape", "lanceolate")) == "deltoid"
	var sa := sin(ang)
	var ca := cos(ang)
	var cot := ca / maxf(0.05, sa)
	var span := (1.0 - stipe - 0.03) / npair
	var img := PackedByteArray()
	img.resize(w2 * h2 * 4)
	for y in h2:
		var along := 1.0 - (y + 0.5) / h2
		for x in w2:
			var xr := ((x + 0.5) / w2 - 0.5) * asp          # поперёк, в длинах вайи
			var ax := absf(xr)
			var cov := 0.0
			var lum := 0.62
			# рахис (у основания толще)
			var rw := 0.006 * (1.4 - 0.8 * along)
			if ax < rw and along > 0.005:
				cov = 1.0
				lum = 0.5
			elif along > stipe:
				# перышко стороны знака xr: основание на рахисе ниже точки на |x| · ctg(угла)
				var tb := along - ax * cot
				var k0 := floori((tb - stipe) / span - 0.5)
				for k in range(k0, k0 + 3):
					if k < 0 or k >= npair:
						continue
					var t0 := stipe + (k + 0.5) * span + (0.5 * span if xr < 0.0 else 0.0) * 0.6
					var tp := (t0 - stipe) / maxf(0.01, 1.0 - stipe)
					var env := pow(1.0 - tp, 0.85) if deltoid else pow(maxf(0.0, sin(PI * pow(tp, 0.8))), 1.1)
					var L := maxf(0.004, env * 0.5 * asp / maxf(0.2, sa))
					var vx := ax
					var vy := along - t0
					var lam := vx * sa + vy * ca
					if lam < 0.0 or lam > L:
						continue
					var mu := -vx * ca + vy * sa
					var fr := lam / L
					var hw := L * 0.16 * pow(maxf(0.0, 1.0 - pow(fr, 1.8)), 0.6) + 0.002
					if lobes > 0.0:
						hw *= 0.68 + 0.32 * pow(cos(PI * lobes * fr), 2.0)
					if absf(mu) < hw:
						cov = 1.0
						lum = 0.62 * (0.92 + 0.08 * absf(mu) / hw) * (0.97 + 0.06 * fr)
						if absf(mu) < hw * 0.12:
							lum *= 0.9            # жилка перышка
						break
			var o := (y * w2 + x) * 4
			var b := int(clampf(lum, 0.0, 1.0) * 255.0)
			img[o] = b
			img[o + 1] = b
			img[o + 2] = b
			img[o + 3] = int(cov * 255.0)
	var im := Image.create_from_data(w2, h2, false, Image.FORMAT_RGBA8, img)
	im.resize(w, h, Image.INTERPOLATE_BILINEAR)
	return im.get_data()


## Атлас цветов 2×2: генератор (цветки / свеча / серёжка).
## k — во сколько раз карточка больше по площади (бюджет LOD): цветков на ней во столько же раз больше (тот же размер).
static func flower_atlas(sp: Dictionary, cell := 128, k := 1.0) -> Texture2D:
	var fl: Dictionary = sp.get("flowers", {}).duplicate()
	if k > 1.2:
		var steps := [1.0, 1.5, 2.0, 3.0, 4.5, 6.25]
		var kq := 1.0
		for stp in steps:
			if stp <= k * 1.15:
				kq = stp
		fl["cluster"] = clampi(roundi(float(fl.get("cluster", 5)) * kq), 1, 60)
		fl["copies"] = roundi(kq)
		cell = 256 if kq >= 2.0 else cell
	var key := "flower:%s:%d" % [JSON.stringify(fl), cell]
	_mutex.lock()
	var hit = _tex_cache.get(key)
	_mutex.unlock()
	if hit != null:
		return hit
	var core := native()
	var ti := maxi(1, FLOWER_TYPES.find(str(fl.get("type", "petals"))))
	var is_head: bool = FLOWER_TYPES[ti] in ["head", "panicle"]
	if FLOWER_TYPES[ti] == "panicle":
		cell = 256
	var img := _panicle_atlas(fl, cell) if FLOWER_TYPES[ti] == "panicle" else _head_atlas(fl, cell) if is_head else Image.create(cell * 2, cell * 2, false, Image.FORMAT_RGBA8)
	for i in (0 if is_head else 4):
		var data: PackedByteArray
		data = core.call("plant_flower_card", cell, cell, {"type": ti - 1, "petals": int(fl.get("petals", 5)),
				"cluster": int(fl.get("cluster", 5)), "petal": _c(fl.get("color", "#f4eee8")),
				"center": _c(fl.get("center", "#e2c25a")), "seed": 41 + i * 13})
		var ci := Image.create_from_data(cell, cell, false, Image.FORMAT_RGBA8, data)
		img.blit_rect(ci, Rect2i(0, 0, cell, cell), Vector2i((i % 2) * cell, (i / 2) * cell))
	fill_transparent(img)
	var tex := ImageTexture.create_from_image(coverage_mips(img, 0.5))
	_mutex.lock()
	_tex_cache[key] = tex
	_mutex.unlock()
	return tex


## Соцветия 2×2: видны отдельные цветки и просветы между ними. form: thyrse — рыхлая кисть (сирень, каштан, липа),
## spike — колос мутовками (люпин, лаванда), raceme — редкая кисть с бутонами вверху (иван-чай), plume — метёлка злака.
## copies — соцветий на карточке (дальние уровни: карточка крупнее, а соцветия того же размера).
static func _panicle_atlas(fl: Dictionary, cell: int) -> Image:
	var buf := PackedByteArray()
	buf.resize(cell * cell * 16)
	var copies := maxi(1, int(fl.get("copies", 1)))
	for q in 4:
		var rng := RandomNumberGenerator.new()
		rng.seed = 41 + q * 13
		for c in copies:
			var size := 1.0 / sqrt(float(copies))
			var at := Vector2(0.5, 0.98)
			if copies > 1:
				at = Vector2(lerpf(size * 0.45, 1.0 - size * 0.45, fposmod(c * 0.618 + rng.randf() * 0.1, 1.0)), lerpf(0.98, size, float(c) / (copies - 1)))
			_panicle(buf, cell, Vector2i(q % 2, q / 2), rng, fl, at, size)
	var img := Image.create_from_data(cell * 2, cell * 2, false, Image.FORMAT_RGBA8, buf)
	return img


static func _panicle(buf: PackedByteArray, cell: int, box: Vector2i, rng: RandomNumberGenerator, fl: Dictionary, at: Vector2, size: float) -> void:
	var form := str(fl.get("form", "thyrse"))
	var petal := _c(fl.get("color", "#f4eee8"))
	var center := _c(fl.get("center", "#e2c25a"))
	var stalk := Color(0.36, 0.42, 0.2) if form != "plume" else petal.darkened(0.25)
	var petals := clampi(int(fl.get("petals", 5)), 3, 6)
	var lean := rng.randf_range(-0.06, 0.06)
	# цветки: место (доли карточки), радиус, сжатие к оси взгляда, тень (сзади темнее), бутон
	var list: Array = []
	var axis := func(t: float) -> Vector2: return at + Vector2(lean * t * t, -0.94 * t) * size
	_blot_line(buf, cell, box, at, axis.call(0.97), 0.006 * size, stalk)
	match form:
		"spike":
			var rows := 15
			for r in rows:
				var t := 0.16 + 0.82 * float(r) / (rows - 1)
				var hw := 0.125 * pow(1.0 - pow(t, 3.0), 0.8) + 0.012
				for i in 7:
					var a := (i + 0.5 * (r % 2) + rng.randf_range(-0.2, 0.2)) / 7.0 * TAU
					var k := 1.0 - 0.65 * smoothstep(0.55, 1.0, t)
					list.append([axis.call(t) + Vector2(sin(a) * hw, rng.randf_range(-0.01, 0.01)) * size, 0.036 * k * size, 0.7, cos(a), t > 0.8])
		"raceme":
			for i in 34:
				var t := 0.12 + 0.86 * float(i) / 33.0
				var a := i * 2.4 + rng.randf_range(-0.3, 0.3)
				var bud := t > 0.66
				var hw := 0.17 * (1.0 - t) + 0.03
				var p: Vector2 = axis.call(t) + Vector2(sin(a) * hw, 0.25 * hw) * size
				_blot_line(buf, cell, box, axis.call(t), p, 0.003 * size, stalk.lerp(petal, 0.4))
				list.append([p, (0.016 if bud else 0.05 * (1.0 - 0.35 * t)) * size, rng.randf_range(0.55, 0.95), cos(a), bud])
		"plume":
			for i in 22:
				var t := 0.08 + 0.9 * float(i) / 21.0
				var side := (1.0 if i % 2 else -1.0) * rng.randf_range(0.35, 1.0)
				var tip: Vector2 = axis.call(t) + Vector2(side * 0.19 * pow(1.0 - t, 0.6) + side * 0.02, -0.11 * (1.0 - t) - 0.02) * size
				_blot_line(buf, cell, box, axis.call(t), tip, 0.0035 * size, stalk)
				for k in 7:
					var u := (k + 1.0) / 7.0
					var p := (axis.call(t) as Vector2).lerp(tip, u) + Vector2(rng.randf_range(-0.014, 0.014), rng.randf_range(-0.012, 0.012)) * size
					_blot(buf, cell, box, p, Vector2(0.008, 0.02) * size, side * 0.5 + rng.randf_range(-0.4, 0.4), (petal if k % 3 else center) * rng.randf_range(0.8, 1.1))
			return
		_:
			# рыхлая кисть: ярусы веточек, на каждой — горсть цветков; книзу шире, край рваный
			var tiers := 9
			for r in tiers:
				var t := 0.1 + 0.86 * pow(float(r) / (tiers - 1), 0.9)
				var wide := 0.3 * pow(1.0 - t, 0.7) * (0.75 + 0.25 * smoothstep(0.0, 0.25, t)) + 0.02
				var branches := 2 + int(round(4.0 * (1.0 - t)))
				for b in branches:
					var a := (b + rng.randf_range(0.0, 0.8)) / branches * TAU
					var tip: Vector2 = axis.call(t) + Vector2(sin(a) * wide * rng.randf_range(0.75, 1.12), -0.05 * (1.0 - t) + rng.randf_range(-0.02, 0.02)) * size
					_blot_line(buf, cell, box, axis.call(t), tip, 0.0035 * size, stalk)
					for k in 7:
						var p := (axis.call(t) as Vector2).lerp(tip, 1.0 - 0.15 * k * absf(sin(a))) + Vector2(rng.randf_range(-0.035, 0.035), rng.randf_range(-0.03, 0.03)) * size
						list.append([p, rng.randf_range(0.026, 0.036) * (1.0 - 0.45 * t) * size, rng.randf_range(0.6, 1.0), cos(a) + k * 0.05, false])
	list.sort_custom(func(a: Array, b: Array) -> bool: return a[3] < b[3])
	for f: Array in list:
		var shade := lerpf(0.55, 1.05, clampf(float(f[3]) * 0.5 + 0.5, 0.0, 1.0)) * rng.randf_range(0.92, 1.06)
		var r: float = f[1]
		if f[4]:
			_blot(buf, cell, box, f[0], Vector2(r, r * 1.5), rng.randf_range(-0.5, 0.5), petal.darkened(0.25) * shade)
			continue
		var turn := rng.randf() * TAU
		for k in petals:
			var a := turn + TAU * k / petals
			_blot(buf, cell, box, f[0] + Vector2(cos(a), sin(a) * float(f[2])) * r * 0.58, Vector2(r * 0.34, r * 0.5 * lerpf(0.75, 1.0, f[2])), a + PI * 0.5, petal * shade * (1.0 if k % 2 else 0.93))
		_blot(buf, cell, box, f[0], Vector2(r, r) * 0.2, 0.0, center * shade)


static func _blot_line(buf: PackedByteArray, cell: int, box: Vector2i, a: Vector2, b: Vector2, w: float, col: Color) -> void:
	_blot(buf, cell, box, (a + b) * 0.5, Vector2(maxf(w, 0.6 / cell), a.distance_to(b) * 0.5 + w), (b - a).angle() + PI * 0.5, col, true)


## Пятно-эллипс (или полоса) поверх нарисованного; места и размеры — доли карточки.
static func _blot(buf: PackedByteArray, cell: int, box: Vector2i, at: Vector2, half: Vector2, ang: float, col: Color, bar := false) -> void:
	var c := at * cell
	var h := (half * cell).max(Vector2(0.5, 0.5))
	var ca := cos(ang)
	var sa := sin(ang)
	var ex := absf(ca) * h.x + absf(sa) * h.y + 1.0
	var ey := absf(sa) * h.x + absf(ca) * h.y + 1.0
	var rgb := [clampi(int(col.r * 255.0), 0, 255), clampi(int(col.g * 255.0), 0, 255), clampi(int(col.b * 255.0), 0, 255)]
	for y in range(maxi(0, int(c.y - ey)), mini(cell, int(c.y + ey) + 1)):
		for x in range(maxi(0, int(c.x - ex)), mini(cell, int(c.x + ex) + 1)):
			var dx := x + 0.5 - c.x
			var dy := y + 0.5 - c.y
			var p := Vector2(ca * dx + sa * dy, ca * dy - sa * dx)
			var k := minf(h.x - absf(p.x), h.y - absf(p.y)) + 0.5 if bar else (1.0 - (p / h).length()) * minf(h.x, h.y) + 0.5
			if k <= 0.0:
				continue
			k = minf(k, 1.0)
			var i := ((box.y * cell + y) * cell * 2 + box.x * cell + x) * 4
			for q in 3:
				buf[i + q] = int(lerpf(buf[i + q], rgb[q], k)) if buf[i + 3] > 0 else rgb[q]
			buf[i + 3] = maxi(buf[i + 3], int(k * 255.0))


## 3D-головка цветка: атлас 2×2 — 0 лепесток, 1 диск (середина: трубчатые цветки точками), 2 лепесток (вариант), 3 —
## как 0. Лепесток: x — поперёк, вниз картинки — к основанию; форма petal_shape: round, oval, pointed, strap (ромашка),
## fringed (василёк — зубчатый край), notched (выемка на кончике); eye — пятно у основания (мак), color_base — тон у
## основания, veins — прожилки. Цвета — свои (шейдер — оттенок и увядание).
static func _head_atlas(fl: Dictionary, cell: int) -> Image:
	var img := Image.create(cell * 2, cell * 2, false, Image.FORMAT_RGBA8)
	var pc := _c(fl.get("color", "#f4eee8"))
	var pb := _c(fl.get("color_base", fl.get("color", "#f4eee8")))
	var eye: Variant = _c(fl["eye"]) if fl.has("eye") else null
	var eye_s := float(fl.get("eye_size", 0.2))
	var cc := _c(fl.get("center", "#e2c25a"))
	var cc2 := _c(fl.get("center2", fl.get("center", "#e2c25a")))
	var shape := str(fl.get("petal_shape", "round"))
	var veins := float(fl.get("veins", 0.3))
	for v in 3:
		var cx := 0 if v != 1 else cell
		var cy := 0 if v != 2 else cell
		var rng := RandomNumberGenerator.new()
		rng.seed = 91 + v * 17
		var jag := rng.randf_range(0.0, 6.28)
		for y in cell:
			var along := 1.0 - (y + 0.5) / cell
			for x in cell:
				var u := (x + 0.5) / cell - 0.5
				var col := Color(0, 0, 0, 0)
				if v == 1:
					# диск: круг, точки трубчатых цветков, середина темнее (center2)
					var r := Vector2(u, along - 0.5).length() / 0.48
					if r < 1.0:
						var dots := 0.85 + 0.15 * sin((x * 0.9 + y * 0.52) * 2.4) * sin((y * 0.9 - x * 0.52) * 2.4)
						var c0 := cc2.lerp(cc, smoothstep(0.25, 0.7, r))
						col = Color(c0.r * dots, c0.g * dots, c0.b * dots, clampf((1.0 - r) * cell * 0.25, 0.0, 1.0))
				else:
					var hw := 0.0
					var lim := 1.0
					match shape:
						"oval":
							hw = 0.4 * sqrt(maxf(0.0, 1.0 - pow((along - 0.52) / 0.48, 2.0)))
						"pointed":
							hw = 0.45 * pow(maxf(0.0, sin(PI * pow(along, 0.85))), 0.7)
						"strap":
							hw = 0.36 * minf(1.0, along * 5.0) * (1.0 if along < 0.88 else sqrt(maxf(0.0, 1.0 - pow((along - 0.88) / 0.12, 2.0))))
							lim = 1.0 - 0.06 * absf(sin(u * PI * 3.0 / 0.72))
						"fringed":
							hw = 0.46 * pow(along, 0.55)
							lim = 0.8 + 0.18 * absf(sin(u * PI * 7.0 + jag))
						"notched":
							hw = 0.48 * sqrt(maxf(0.0, 1.0 - pow((along - 0.5) / 0.5, 2.0))) * minf(1.0, 0.35 + along * 2.0)
							lim = 1.0 - 0.14 * exp(-u * u / 0.008)
						_:
							hw = 0.47 * sqrt(maxf(0.0, 1.0 - pow((along - 0.53) / 0.47, 2.0))) * minf(1.0, 0.3 + along * 2.5)
					var cov := clampf((hw - absf(u)) * cell + 0.5, 0.0, 1.0) * clampf((lim - along) * cell + 0.5, 0.0, 1.0)
					if cov > 0.0:
						var c1 := pb.lerp(pc, smoothstep(0.0, 0.6, along))
						if eye != null:
							c1 = (eye as Color).lerp(c1, smoothstep(eye_s * 0.7, eye_s * 1.15, along))
						var vk := 1.0 - veins * 0.12 * (0.5 + 0.5 * cos(u * PI * 14.0 / maxf(0.2, hw * 2.0 + 0.01)))
						var k := vk * (0.92 + 0.1 * along) * (0.96 + 0.04 * rng.randf() if v == 2 else 1.0)
						col = Color(c1.r * k, c1.g * k, c1.b * k, cov)
				img.set_pixel(cx + x, cy + y, col)
	img.blit_rect(img.get_region(Rect2i(0, 0, cell, cell)), Rect2i(0, 0, cell, cell), Vector2i(cell, cell))
	fill_transparent(img)
	return img


static func _v2(v: Variant, def: Vector2) -> Vector2:
	if v is Array and (v as Array).size() >= 2:
		return Vector2(float(v[0]), float(v[1]))
	return def


static func _v4(v: Variant, def: Vector4) -> Vector4:
	if v is Array and (v as Array).size() >= 4:
		return Vector4(float(v[0]), float(v[1]), float(v[2]), float(v[3]))
	return def


static func fill_transparent(img: Image) -> void:
	var d := img.get_data()
	var acc := Vector3.ZERO
	var n := 0.0
	for k in range(0, d.size(), 4):
		if d[k + 3] > 128:
			acc += Vector3(d[k], d[k + 1], d[k + 2])
			n += 1.0
	if n < 1.0:
		return
	acc /= n
	for k in range(0, d.size(), 4):
		var a := d[k + 3] / 255.0
		if a < 0.99:
			d[k] = int(lerpf(acc.x, d[k], a))
			d[k + 1] = int(lerpf(acc.y, d[k + 1], a))
			d[k + 2] = int(lerpf(acc.z, d[k + 2], a))
	img.set_data(img.get_width(), img.get_height(), false, img.get_format(), d)


## Мип-уровни с сохранением покрытия по порогу альфы (листва с альфа-тестом не «тает» вдали): на каждом уровне
## альфа умножается так, чтобы доля пикселей выше порога была как у полного разрешения.
## raw — в B кладётся альфа без этой поправки (серый рисунок листвы живёт в R и G): вдали по ней лист рассыпается на
## точки, а не слипается в пластину (flora_leaf.gdshader).
static func coverage_mips(src: Image, cut := 0.5, raw := false) -> Image:
	var img := src.duplicate() as Image
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	var w := img.get_width()
	var h := img.get_height()
	var data := PackedByteArray()
	var target := -1.0
	var cur := img
	while true:
		var d := cur.get_data()
		var hist := PackedInt32Array()
		hist.resize(256)
		for k in range(3, d.size(), 4):
			hist[d[k]] += 1
		var n := float(d.size() / 4)
		var cover := func(sc: float) -> float:
			var thr := int(ceil(cut * 255.0 / sc))
			var c := 0
			for a in range(clampi(thr, 0, 256), 256):
				c += hist[a]
			return c / n
		if raw:
			for k in range(0, d.size(), 4):
				d[k + 2] = d[k + 3]
		if target < 0.0:
			target = cover.call(1.0)
		else:
			var lo := 1.0
			var hi := 12.0
			for it in 18:
				var mid := (lo + hi) * 0.5
				if cover.call(mid) < target:
					lo = mid
				else:
					hi = mid
			var sc := (lo + hi) * 0.5
			if sc > 1.01:
				for k in range(3, d.size(), 4):
					d[k] = mini(255, int(d[k] * sc))
		data.append_array(d)
		if cur.get_width() == 1 and cur.get_height() == 1:
			break
		var nx := cur.duplicate() as Image
		nx.resize(maxi(1, cur.get_width() / 2), maxi(1, cur.get_height() / 2), Image.INTERPOLATE_BILINEAR)
		cur = nx
	return Image.create_from_data(w, h, true, Image.FORMAT_RGBA8, data)


## Отклик дерева на ветер: парусность листвы (жизненность; голое — 0.3) × гибкость ствола (высота / радиус:
## тонкое высокое — больше, толстое — меньше). Время года добавляет шейдер (листопадные зимой голые).
static func wind_response(sp: Dictionary, st: Dictionary, vitality: float) -> float:
	var fo: Dictionary = sp.get("foliage", {})
	var fol := 0.0 if str(fo.get("type", "leaf")) == "none" else smoothstep(0.12, 0.7, vitality)
	if int(st.get("leaves", 0)) == 0:
		fol = 0.0
	var H := maxf(0.5, float(st.get("height", 10.0)))
	var R := maxf(0.005, float(st.get("trunk_radius", 0.2)))
	var slender := (H / R) / 55.0
	return clampf(lerpf(0.3, 1.0, fol) * pow(slender, 0.7), 0.15, 2.2)


## Атласы листвы, веточек и цветов под вариант — заранее, в рабочем потоке: в главном это заняло бы до 1,5 с (замер
## старой Terra).
## Условия — как в TerraFloraMaterials.make.
static func prewarm_textures(sp: Dictionary, raw: Dictionary) -> void:
	if raw.is_empty():
		return
	var st: Dictionary = raw.get("stats", {})
	var fo: Dictionary = sp.get("foliage", {})
	var prm: Dictionary = raw.get("params", {})
	var k := float(prm.get("atlas_k", prm.get("leaf_cluster", 1.0))) / maxf(1.0, float(fo.get("cluster", 1.0)))
	leaf_atlas(sp, LEAF_CELL, k)
	var se: Dictionary = sp.get("season", {})
	if not bool(se.get("evergreen", true)) and float(st.get("ghost_area", 0.0)) > 0.0:
		leaf_atlas(sp, LEAF_CELL, k, true)
	var fl: Dictionary = sp.get("flowers", {})
	if FLOWER_TYPES.find(str(fl.get("type", "none"))) > 0:
		var fsc := float(prm.get("flower_scale", 1.0))
		flower_atlas(sp, 128, fsc * fsc)


## Доля карточек с веточками зимой (twig_tex — атлас веточек): площадь сбоку побегов без трубки против
## площади веточек на карточках.
static func twig_keep(twig_tex: Texture2D, lod: int, ghost_area: float, card_area: float) -> float:
	var tw_area := card_area * float(twig_tex.get_meta(&"cover")[0]) if twig_tex != null else 0.0
	return clampf(float(TWIG_K[clampi(lod, 0, 2)]) * ghost_area / maxf(1e-4, tw_area), 0.0, 1.0)
