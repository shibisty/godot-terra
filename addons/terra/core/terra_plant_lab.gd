@tool
class_name TerraPlantLab
extends RefCounted
## FL: «Лаборатория растений» — растение по признакам вида / породы (presets/plants.json, свои — res://presets/):
## пресет (признаки по группам) → параметры генератора terracore (plant_generate) → сетки коры и листвы с атрибутами
## ветра, роста, слома и приминания (terra_plant.gdshaderinc) → материалы (кора — рецепт лаборатории материалов,
## листва — карточки листьев / хвои из признаков). Состояние — возраст 0..1 (росток → старое) и жизненность 1..0
## (живое → сухое → мёртвое). LOD 0..2 — отдельные сетки (меньше побегов и листьев, грубее трубки).

const BARK_SHADER := preload("res://addons/terra/shaders/terra_plant_bark.gdshader")
const LEAF_SHADER := preload("res://addons/terra/shaders/terra_plant_leaf.gdshader")
const NEEDLE_SHADER := preload("res://addons/terra/shaders/terra_plant_needle.gdshader")
const FLOWER_SHADER := preload("res://addons/terra/shaders/terra_plant_flower.gdshader")
const FRUIT_SHADER := preload("res://addons/terra/shaders/terra_plant_fruit.gdshader")
## Группы видов (поле group пресета): порядок и имена в списках.
const GROUPS := [["trees", "Деревья"], ["shrubs", "Кусты"], ["flowers", "Цветы"], ["grasses", "Травы"],
	["ferns", "Папоротники и ягодники"], ["water", "Водные"], ["debris", "Мёртвая древесина и камни"], ["", "Прочие"]]
## VP9: мёртвая древесина и камни (form "debris", debris.type): валежник (ствол без кроны лёжа), пень, сухостой (мёртвое
## дерево с обломанной вершиной), ворох веток (сухой куст лёжа), валун (своя сетка, кора — рецепт камня).
const DEBRIS_TYPES := ["log", "stump", "snag", "branches", "rock"]


## Список видов по группам в OptionButton (заголовки групп — разделители; metadata пункта — id). → индекс пункта id.
static func fill_species_option(ob: OptionButton, selected := "") -> int:
	ob.clear()
	var sel := -1
	var cur := "\u0000"
	for it in TerraPresets.shared().plant_list():
		var g := str(it[2]) if (it as Array).size() > 2 else ""
		if g != cur:
			cur = g
			var gname := "Прочие"
			for e in GROUPS:
				if e[0] == g:
					gname = e[1]
			ob.add_separator(gname)
		ob.add_item(str(it[1]))
		ob.set_item_metadata(ob.item_count - 1, it[0])
		if str(it[0]) == selected:
			sel = ob.item_count - 1
	if sel >= 0:
		ob.select(sel)
	return sel


## Типы цветов (flowers.type): цветки с лепестками (яблоня), свеча (каштан, сирень), серёжка (дуб, берёза, ива).
const FLOWER_TYPES := ["none", "petals", "panicle", "catkin", "head"]
const FLOWER_NAMES := ["нет", "цветки", "свеча", "серёжка", "головка (3D)"]
## Типы плодов (fruits.type); card — свои картинки (fruits.sprites).
const FRUIT_TYPES := ["none", "apple", "acorn", "capsule", "cone", "card", "puff", "spike"]
const FRUIT_NAMES := ["нет", "яблоко / шар", "жёлудь", "колючая коробочка", "шишка", "картинка", "пух (одуванчик)", "початок (рогоз)"]
const MONTHS := ["январь", "февраль", "март", "апрель", "май", "июнь", "июль", "август", "сентябрь", "октябрь",
	"ноябрь", "декабрь"]
const SHAPES := ["Конус", "Шар", "Полушар", "Цилиндр", "Конус-цилиндр", "Пламя", "Обратный конус", "Зонтик"]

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

## Состояния по жизненности (подписи ползунка).
const STATES := [[1.0, "живое"], [0.6, "ослабленное"], [0.35, "сухое"], [0.0, "мёртвое"]]

static var _tex_cache := {}
static var _mutex := Mutex.new()

## VP9: кэш на диске (user://terra_cache/flora): массивы генератора (generate_raw), атласы листвы, цветов, плодов и кора
## лаборатории материалов — по ключу «содержимое пресета вида и параметры + версия лаборатории (CACHE_VERSION) и
## terracore»: правка вида, генератора или ядра — заново. Включают те, кто строит много видов (TerraFloraTrees, трава):
## тёплый запуск — без генератора и атласов. Свои картинки (sprites) — не кэшируются (файлы могут измениться).
const CACHE_DIR := "user://terra_cache/flora"
const CACHE_VERSION := "vp10.2"
## VP10c: сечение широких трав «галочкой» (plant_lab.cpp herb_fold): глубина середины — доля ширины ленты; у трав
## шире HERB_FOLD_WIDTH (м) и у вай — по умолчанию (злаки и узкие листья — плоские: их много, а линии перегиба на них
## не видно).
const HERB_FOLD := 0.18
const HERB_FOLD_WIDTH := 0.1
static var disk_cache := false
static var cache_stats := {"hit": 0, "miss": 0, "write": 0}
static var _cache_tag := ""
static var _cache_dir_ok := false
static var _cache_mutex := Mutex.new()


## Метка версии кэша: лаборатория + terracore.
static func cache_tag() -> String:
	if _cache_tag == "":
		var c := TerraNative.core()
		_cache_tag = CACHE_VERSION + "|" + (str(c.call("version")) if c != null and c.has_method("version") else "gd")
	return _cache_tag


static func _cache_file(kind: String, key: String) -> String:
	return CACHE_DIR.path_join("%s_%s.bin" % [kind, (key + "|" + cache_tag()).md5_text()])


## Прочесть из кэша (любой поток): значение или null.
static func cache_load(kind: String, key: String) -> Variant:
	if not disk_cache:
		return null
	var path := _cache_file(kind, key)
	if not FileAccess.file_exists(path):
		_cache_count("miss")
		return null
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		_cache_count("miss")
		return null
	var v = f.get_var(false)
	f.close()
	_cache_count("hit" if v != null else "miss")
	return v


## Записать в кэш (любой поток): во временный файл, затем переименовать (читатель не увидит половину файла).
static func cache_save(kind: String, key: String, v: Variant) -> void:
	if not disk_cache:
		return
	_cache_mutex.lock()
	if not _cache_dir_ok:
		DirAccess.make_dir_recursive_absolute(CACHE_DIR)
		_cache_dir_ok = true
	_cache_mutex.unlock()
	var path := _cache_file(kind, key)
	var tmp := path + ".%d.tmp" % (Time.get_ticks_usec() % 1000000)
	var f := FileAccess.open_compressed(tmp, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return
	f.store_var(v, false)
	f.close()
	DirAccess.rename_absolute(tmp, path)
	_cache_count("write")


## Ключ кэша массивов генератора.
static func raw_cache_key(sp: Dictionary, age: float, vitality: float, seed: int, lod: int, opts: Dictionary) -> String:
	return "%s|%.4f|%.4f|%d|%d|%s" % [JSON.stringify(sp), age, vitality, seed, lod, JSON.stringify(opts)]


## Забыть запись кэша (проверки).
static func cache_forget(kind: String, key: String) -> void:
	var path := _cache_file(kind, key)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


## Уборка кэша на диске (раз за запуск, до сборки): файлы прошлых версий и правок не читаются, но лежат — больше
## max_mb → удалить самые старые по времени записи, пока не станет 3/4 предела; брошенные .tmp — сразу.
## → {files, mb (после), removed}.
static func cache_prune(max_mb := 1024.0) -> Dictionary:
	var out := {"files": 0, "mb": 0.0, "removed": 0}
	var dir := DirAccess.open(CACHE_DIR)
	if dir == null:
		return out
	var files := []
	var total := 0
	for fn in dir.get_files():
		var p := CACHE_DIR.path_join(fn)
		if fn.ends_with(".tmp"):
			DirAccess.remove_absolute(p)
			out["removed"] += 1
			continue
		var f := FileAccess.open(p, FileAccess.READ)
		var sz := f.get_length() if f != null else 0
		if f != null:
			f.close()
		files.append([FileAccess.get_modified_time(p), sz, p])
		total += sz
	if total > max_mb * 1048576.0:
		files.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
		var i := 0
		while total > max_mb * 0.75 * 1048576.0 and i < files.size():
			DirAccess.remove_absolute(files[i][2])
			total -= int(files[i][1])
			out["removed"] += 1
			i += 1
		files = files.slice(i)
	out["files"] = files.size()
	out["mb"] = total / 1048576.0
	return out


static func _cache_count(k: String) -> void:
	_cache_mutex.lock()
	cache_stats[k] = int(cache_stats.get(k, 0)) + 1
	_cache_mutex.unlock()


## Картинка ↔ данные кэша.
static func _img_pack(img: Image) -> Array:
	return [img.get_width(), img.get_height(), img.get_format(), img.has_mipmaps(), img.get_data()] if img != null else []


static func _img_unpack(a: Variant) -> Image:
	if not (a is Array) or (a as Array).size() < 5:
		return null
	return Image.create_from_data(int(a[0]), int(a[1]), bool(a[3]), int(a[2]) as Image.Format, a[4])


## Текстура атласа из кэша на диске: {tex, normal (или нет), cover} или пусто.
static func _tex_disk(key: String) -> Dictionary:
	var v = cache_load("tex", key)
	if not (v is Dictionary):
		return {}
	var img := _img_unpack(v.get("img"))
	if img == null:
		return {}
	var tex := ImageTexture.create_from_image(img)
	var nrm := _img_unpack(v.get("nrm"))
	if nrm != null:
		tex.set_meta(&"normal", ImageTexture.create_from_image(nrm))
	if v.has("cover"):
		tex.set_meta(&"cover", float(v["cover"]))
	return {"tex": tex}


static func _tex_disk_save(key: String, tex: Texture2D) -> void:
	if not disk_cache or tex == null:
		return
	var d := {"img": _img_pack(tex.get_image())}
	if tex.has_meta(&"normal"):
		d["nrm"] = _img_pack((tex.get_meta(&"normal") as Texture2D).get_image())
	if tex.has_meta(&"cover"):
		d["cover"] = float(tex.get_meta(&"cover"))
	cache_save("tex", key, d)


static func available() -> bool:
	var c := TerraNative.core()
	return c != null and c.has_method("plant_generate")


static func spec(id: String) -> Dictionary:
	return TerraPresets.shared().resolved("plants", id).duplicate(true)


static func state_name(vitality: float) -> String:
	var best := ""
	var bd := 9.0
	for s in STATES:
		if absf(float(s[0]) - vitality) < bd:
			bd = absf(float(s[0]) - vitality)
			best = s[1]
	return best


## Время года 0..1 → «июль, начало» и т. п.
static func season_name(s: float) -> String:
	var m := fposmod(s, 1.0) * 12.0
	var mi := clampi(int(m), 0, 11)
	var part := m - mi
	return "%s, %s" % [MONTHS[mi], "начало" if part < 0.34 else ("середина" if part < 0.67 else "конец")]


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
	# FL5: трава — пучок лент (+ стебли): группа herb → herb_*
	if str(sp.get("form", "tree")) == "herb":
		d["form"] = 1
		var hb: Dictionary = sp.get("herb", {})
		for k in hb:
			d["herb_" + str(k)] = int(hb[k]) if str(k) in ["blades", "stems"] else float(hb[k])
		# VP10c: широкие травы (вайи, листья шире HERB_FOLD_WIDTH) — сечение ленты «галочкой» на LOD 0 (своё — herb.fold)
		if not hb.has("fold"):
			var ftp := str(sp.get("foliage", {}).get("type", "leaf"))
			d["herb_fold"] = HERB_FOLD if ftp == "frond" or (ftp != "blade" and float(hb.get("width", 0.0)) >= HERB_FOLD_WIDTH) else 0.0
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
	# карточка — квадратная, как ячейка атласа (форма листа / хвои — в самой текстуре); лента (злак, тростник) — узкая:
	# ширина карточки = длина × aspect (текстура ленты — во всю ширину ячейки)
	d["leaf_aspect"] = clampf(float(fo.get("aspect", 0.08)), 0.02, 1.0) if ft == "blade" else 1.0
	for k in ["stub_len", "old_irregular", "dead_branches", "snag", "hollow", "hollow_size", "mutation"]:
		if ag.has(k):
			d[k] = float(ag[k])
	d["bark_tile"] = float(bk.get("tile", 0.6))
	var rt: Dictionary = sp.get("roots", {})
	for k in ROOT_KEYS:
		if rt.has(k):
			d[ROOT_KEYS[k]] = int(rt[k]) if k == "count" else float(rt[k])
	# F4: изгибы (резкость в точках изгиба, ячейка поля стока), правки скелета, скелет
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
		# 3D-головка: лепестки вокруг диска (цветы, роза, подсолнух)
		var hmap := {"petals": "petal_n", "layers": "petal_layers", "petal_len": "petal_len", "petal_w": "petal_w",
			"cup": "petal_cup", "layer_cup": "petal_layer_cup", "curl": "petal_curl", "disc": "head_disc", "dome": "head_dome",
			"nod": "head_nod", "heads": "herb_heads"}
		for k in hmap:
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


## Плоды: тип генератора (1..5); свои картинки — карточки (5).
static func fruit_type(fr: Dictionary) -> int:
	var t := FRUIT_TYPES.find(str(fr.get("type", "none")))
	if t > 0 and t != 5 and not (fr.get("sprites", []) as Array).is_empty() and bool(fr.get("use_sprites", true)):
		return 5
	return maxi(0, t)


## VP1: бюджет треугольников растения на LOD 0 / 1 / 2 (дерево выше ~20 м; ниже — меньше, tris_budget). Делится по
## поверхностям: кора — до SHARE_BARK (у листопадных — больше: зимой видна только кора), цветы — до SHARE_FLOWERS, плоды — до
## SHARE_FRUITS (на LOD 2 плодов нет), остальное — листва. Не влезает — листва и цветы крупнее и реже (площадь та же:
## на карточке больше листьев), плоды реже (на LOD 1 — и крупнее), кора — тонкие побеги проще, тончайшие без трубки
## (листва — на их месте). Травы (form herb) — без бюджета.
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
## VP1: негустая хвоя (сосна) — карточек реже: крупные карточки меньше перекрываются (покрытие против LOD 0 — по снимкам)
const NEEDLE_SPARSE := [0.85, 0.72, 0.55]
## … и не длиннее карточки вида × столько (мелкий лист берёзы: карточка — клок кроны, а не «папоротник» на метры);
## листьев на ней — сколько нужно (атлас гуще: atlas_k), крона не реже.
const CARD_MAX_BASE := [6.0, 14.0, 24.0]
## Побегов последнего уровня на LOD (ЦП и память генератора): больше — реже (длиннее не становятся), листья — на
## оставшихся. VP1: один на всех LOD — скелет дальних LOD тот же, что у LOD 0 (листва — по тому же объёму кроны).
const TWIG_BUDGET := [5000, 5000, 5000]
## Прежний бюджет карточек LOD 0 — размер кистей хвои вблизи (как до VP1: кисть = карточка того бюджета).
const NEAR_TUFT_CARDS := 24000


## Бюджет треугольников растения высотой H на LOD. Ниже ~15 м LOD 0 легче (до ×0.6); LOD 1 и 2 — как у высоких: LOD
## по размеру на экране — дерево любой высоты включает их, когда оно той же высоты в пикселях.
static func tris_budget(lod: int, H: float) -> int:
	var k := clampf(0.5 + 0.5 * H / 15.0, 0.6, 1.0) if lod == 0 else 1.0
	return int(TRIS_BUDGET[clampi(lod, 0, 2)] * k)


## Сгенерировать: {"bark": {...}, "leaves": {...}, "stats": {...}} (массивы terracore), в пределах бюджета LOD.
## opts.budget_k (VP9) — бюджет треугольников LOD 0 × (жердняк, подрост: вблизи их меньше видно), budget_k_far — LOD 1–2 ×
## (жердняк и кусты: в густом лесу их сотни); мёртвая древесина и
## камни (form "debris") — _debris_raw.
static func generate_raw(sp: Dictionary, age: float, vitality: float, seed: int, lod := 0, opts := {}) -> Dictionary:
	if not available():
		return {}
	var ck := ""
	if disk_cache and not opts.has("edits") and not opts.has("obstacles") and not opts.has("ground") and not opts.has("skeleton"):
		ck = raw_cache_key(sp, age, vitality, seed, lod, opts)
		var v = cache_load("raw", ck)
		if v is Dictionary and (v as Dictionary).has("stats"):
			# объёмная кора — испечь (или взять из её кэша) здесь, в потоке: материалы в главном потоке возьмут готовое
			var bv := str((sp.get("bark", {}) as Dictionary).get("volume", ""))
			if bv != "" and not bool(opts.get("no_bark_bake", false)):
				bark_volume_images(bv)
			return v
	var r := _debris_raw(sp, age, vitality, seed, lod, opts) if str(sp.get("form", "tree")) == "debris" or sp.has("cover") \
		else _generate_raw(sp, age, vitality, seed, lod, opts)
	if ck != "" and not r.is_empty():
		cache_save("raw", ck, r)
	return r


static func _generate_raw(sp: Dictionary, age: float, vitality: float, seed: int, lod := 0, opts := {}) -> Dictionary:
	var core := TerraNative.core()
	# V3: объёмную кору вида — испечь здесь (в потоке леса), материалы в главном потоке возьмут готовое
	var bvid := str((sp.get("bark", {}) as Dictionary).get("volume", ""))
	if bvid != "" and not bool(opts.get("no_bark_bake", false)):
		bark_volume_images(bvid)
	var d := to_native(sp, age, vitality, seed, lod, opts)
	lod = clampi(lod, 0, 2)
	var tree := int(d.get("form", 0)) == 0
	var organs := []
	for k in ["flower_density", "fruit_density"]:
		if d.has(k):
			organs.append(k)
	# подбор бюджета — только счёт (count_only: без сетки, быстро и без памяти), сетка — один раз в конце
	d["count_only"] = true
	if tree:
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
		# VP1: всё — на оставшиеся (прежде — не больше ×4: дальние LOD теряли листву и выглядели реже)
		d["leaf_density"] = float(d.get("leaf_density", 30.0)) * over_t
		for k in organs:
			d[k] = float(d[k]) * over_t
		r = core.call("plant_generate", d)
	# хвоя вблизи: кисти — как до бюджета треугольников (карточки LOD 0 того бюджета: размер и число)
	var tufts := lod == 0 and int(d.get("leaf_type", 1)) == 2 and not bool(opts.get("no_near_needles", false))
	var cards0 := float(r["stats"]["leaves"])
	var tuft_k := float(d.get("leaf_cluster", 1.0)) * maxf(1.0, cards0 / NEAR_TUFT_CARDS)
	# 2) треугольники по поверхностям (opts.no_budget — без: проверки генератора, полная сетка)
	if tree and not bool(opts.get("no_budget", false)):
		r = _fit_tris(core, d, r, sp, lod, float(opts.get("budget_k", 1.0)) if lod == 0 else float(opts.get("budget_k_far", 1.0)))
	d.erase("count_only")
	if tufts:
		d["needle_tufts"] = true
		d["tuft_cluster"] = tuft_k
		d["tuft_n"] = minf(cards0, NEAR_TUFT_CARDS) / maxf(1.0, float(r["stats"]["leaves"]))
	# VP10: карточки листвы по форме — четырёхугольник вокруг закрытого в варианте атласа (того, что возьмут материалы)
	if not bool(opts.get("full_cards", false)):
		var fo: Dictionary = sp.get("foliage", {})
		var ka := float(d.get("atlas_k", d.get("leaf_cluster", 1.0))) / maxf(1.0, float(fo.get("cluster", 1.0)))
		var cq := card_quads(sp, ka, lod)
		if not cq.is_empty():
			d["card_quad"] = cq["quad"]
			d["card_quad_area"] = cq["area"]
	r = core.call("plant_generate", d)
	for k in ["needle_tufts", "tuft_cluster", "tuft_n", "card_quad", "card_quad_area"]:
		d.erase(k)
	r["params"] = d
	return r


## VP10: карточки листвы по форме (terracore plant_card_quads). Атлас вида при k (как у материалов: leaf_atlas) — в
## клетке CARD_QUAD_CELL пикс., у листопадных — вместе с веточками зимы (тот же квадрат зимой — голой веточкой; маска
## веточек — в 4 раза подробнее, по наибольшему в блоке);
## четырёхугольник наименьшей площади вокруг закрытого, с запасом CARD_QUAD_MARGIN (доля клетки по LOD: на дальних LOD
## атлас берётся с мелких мип-уровней — силуэт размыт). Любой поток; на атлас — один раз (кэш в памяти).
## → {quad: PackedFloat32Array 32, area: 4, cover: 4} или {} (нет ядра, свои картинки листьев, нет листвы).
const CARD_QUAD_CELL := 64
const CARD_QUAD_MARGIN := [0.03, 0.05, 0.07]
static var _quad_cache := {}


static func card_quads(sp: Dictionary, k: float, lod: int) -> Dictionary:
	var core := TerraNative.core()
	if core == null or not core.has_method("plant_card_quads"):
		return {}
	var fo0: Dictionary = sp.get("foliage", {})
	var type := str(fo0.get("type", "leaf"))
	if type == "none" or not sprite_list(fo0).is_empty():
		return {}
	var fo := _leaf_atlas_fo(sp, k, false)
	var se: Dictionary = sp.get("season", {})
	var winter := not bool(se.get("evergreen", true)) and type == "leaf"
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
	var deciduous := not bool(se.get("evergreen", true)) and not needle
	var share_b := SHARE_BARK_NEEDLE if needle else (SHARE_BARK_DECIDUOUS if deciduous else SHARE_BARK)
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


static func _arrays(m: Dictionary) -> Array:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	var pos: PackedFloat32Array = m["pos"]
	var nrm: PackedFloat32Array = m["nrm"]
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	v.resize(pos.size() / 3)
	n.resize(pos.size() / 3)
	for i in v.size():
		v[i] = Vector3(pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2])
		n[i] = Vector3(nrm[i * 3], nrm[i * 3 + 1], nrm[i * 3 + 2])
	var uv: PackedFloat32Array = m["uv"]
	var uv2: PackedFloat32Array = m["uv2"]
	var u := PackedVector2Array()
	var u2 := PackedVector2Array()
	u.resize(v.size())
	u2.resize(v.size())
	for i in v.size():
		u[i] = Vector2(uv[i * 2], uv[i * 2 + 1])
		u2[i] = Vector2(uv2[i * 2], uv2[i * 2 + 1])
	var cf: PackedFloat32Array = m["col"]
	var col := PackedColorArray()
	col.resize(v.size())
	for i in v.size():
		col[i] = Color(cf[i * 4], cf[i * 4 + 1], cf[i * 4 + 2], cf[i * 4 + 3])
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = n
	arr[Mesh.ARRAY_TANGENT] = m["tan"]
	arr[Mesh.ARRAY_TEX_UV] = u
	arr[Mesh.ARRAY_TEX_UV2] = u2
	arr[Mesh.ARRAY_COLOR] = col
	arr[Mesh.ARRAY_CUSTOM0] = m["c0"]
	arr[Mesh.ARRAY_CUSTOM1] = m["c1"]
	if m.has("c2") and (m["c2"] as PackedFloat32Array).size() == v.size() * 4:
		arr[Mesh.ARRAY_CUSTOM2] = m["c2"]
		arr[Mesh.ARRAY_CUSTOM3] = m["c3"]
	arr[Mesh.ARRAY_INDEX] = m["idx"]
	return arr


const CUSTOM_FLAGS := (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) \
	| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)


const SURFACES := ["bark", "leaves", "flowers", "fruits"]


## Сетка растения (поверхности — кора, листва, цветы, плоды — какие есть, по имени) с материалами.
static func build_mesh(raw: Dictionary, mats: Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	for si in SURFACES.size():
		var k: String = SURFACES[si]
		var m: Dictionary = raw.get(k, {})
		if m.is_empty() or int(m.get("verts", 0)) == 0 or si >= mats.size() or mats[si] == null:
			continue
		# 24.11: массивы сетки — готовые из рабочего потока (prewarm_textures), иначе — здесь. _arrays — циклы GDScript
		# по всем вершинам: у LOD 0 это и были 30–100 мс «сетки» в главном потоке (журнал 24.11).
		var arr: Array = m["_arr"] if m.has("_arr") else _arrays(m)
		var fl := CUSTOM_FLAGS
		if arr[Mesh.ARRAY_CUSTOM2] != null:
			fl |= (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT) \
				| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT)
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, fl)
		mesh.surface_set_material(mesh.get_surface_count() - 1, mats[si])
		mesh.surface_set_name(mesh.get_surface_count() - 1, k)
	return mesh


# ---------------- VP9: мёртвая древесина и камни ----------------

## Мёртвая древесина и камни: генератор дерева (жизненность — варианта: мёртвое) и поворот (валежник, ворох веток) или
## своя сетка (валун). stats: height — наибольший размер (м: по нему — LOD и дальность, как у дерева), trunk_radius,
## crown_radius — половина размаха по горизонтали; debris — тип.
static func _debris_raw(sp: Dictionary, age: float, vitality: float, seed: int, lod := 0, opts := {}) -> Dictionary:
	var db := debris_of(sp)
	var kind := str(db.get("type", "log"))
	var r: Dictionary
	if kind == "rock":
		r = _rock_group_raw(sp, seed, lod) if _count_range(db).y > 1 else _rock_raw(sp, seed, lod)
	else:
		var o := opts.duplicate()
		if not o.has("death") or int(o.get("death", 0)) == 0:
			o["death"] = str(db.get("death", "rotten"))
		r = _generate_raw(sp, age, vitality, seed, lod, o)
		if r.is_empty():
			return r
		var st: Dictionary = r["stats"]
		var H := float(st.get("height", 1.0))
		var R0 := float(st.get("trunk_radius", 0.1))
		if kind == "log":
			# ствол лёжа вдоль +X, центр — в начале; лежит на земле (низ — на глубине sink варианта, TerraFloraTrees)
			_xform_raw(r, Basis(Vector3(0, -1, 0), Vector3(1, 0, 0), Vector3(0, 0, 1)), Vector3(-0.5 * H, R0, 0.0))
		elif kind == "branches":
			# сухой куст лёжа (наклон tilt °): ворох веток
			var tl := deg_to_rad(float(db.get("tilt", 78.0)))
			_xform_raw(r, Basis(Vector3(0, 0, 1), -tl), Vector3(0.0, 0.08, 0.0))
		_debris_stats(r)
	r["stats"]["debris"] = kind
	return r


## DC1.1: описание мёртвой древесины и камней вида — «debris» (ярус debris) или «cover» (покров у земли в ярусе трав:
## мелкие камни, подушки мха; вид — form herb, сетку строит генератор камней).
static func debris_of(sp: Dictionary) -> Dictionary:
	var d = sp.get("debris", sp.get("cover", {}))
	return d if d is Dictionary else {}


## Число штук в группе (count: число или [от, до]) → Vector2i(от, до).
static func _count_range(db: Dictionary) -> Vector2i:
	var c = db.get("count", 1)
	if c is Array and (c as Array).size() >= 2:
		return Vector2i(maxi(1, int(c[0])), maxi(1, int(c[1])))
	return Vector2i(maxi(1, int(c)), maxi(1, int(c)))


## DC1.1: группа камней (россыпь щебня, гроздь подушек мха) одной сеткой: count штук разной формы (своё зерно) и
## размера (size — доля от размера вида, [от, до]), разбросаны в круге spread × размер вида, утоплены в землю на долю
## sink своей высоты (не лежат сверху); крупный — у середины. Варианты вида — разные группы.
static func _rock_group_raw(sp: Dictionary, seed: int, lod: int) -> Dictionary:
	var db := debris_of(sp)
	var cr := _count_range(db)
	var rng := RandomNumberGenerator.new()
	rng.seed = 104729 * seed + 31
	var n := rng.randi_range(cr.x, cr.y)
	var H := float((sp.get("growth", {}) as Dictionary).get("height", 0.2))
	var sz: Array = db.get("size", [0.35, 1.0])
	var spread := float(db.get("spread", 2.5)) * H
	var sink := float(db.get("sink", 0.25))
	var out := {}
	for i in n:
		var r := _rock_raw(sp, seed * 17 + i * 7 + 3, lod)
		var k := lerpf(float(sz[0]), float(sz[1]), pow(rng.randf(), 1.6)) if i > 0 else float(sz[1])
		var a := rng.randf() * TAU
		var d := spread * sqrt(rng.randf()) * (0.35 if i == 0 else 1.0)
		var h := float((r["stats"] as Dictionary).get("top", H)) * k
		var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * k)
		_xform_raw(r, b, Vector3(cos(a) * d, -sink * h * rng.randf_range(0.5, 1.0), sin(a) * d))
		if out.is_empty():
			out = r
		else:
			_append_surface(out["bark"], r["bark"])
	_debris_stats(out)
	var st: Dictionary = out["stats"]
	var bk: Dictionary = out["bark"]
	st["tris_bark"] = (bk["idx"] as PackedInt32Array).size() / 3
	st["tris_bark_full"] = st["tris_bark"]
	st["trunk_radius"] = st["crown_radius"]
	return out


## Добавить к поверхности a (массивы генератора) поверхность b (те же ключи; индексы — со сдвигом).
static func _append_surface(a: Dictionary, b: Dictionary) -> void:
	var base := int(a.get("verts", 0))
	for k in ["pos", "nrm", "tan", "uv", "uv2", "col", "c0", "c1"]:
		if a.get(k) is PackedFloat32Array and b.get(k) is PackedFloat32Array:
			var x: PackedFloat32Array = a[k]
			x.append_array(b[k])
			a[k] = x
	var idx: PackedInt32Array = a["idx"]
	for i in (b["idx"] as PackedInt32Array):
		idx.append(i + base)
	a["idx"] = idx
	a["verts"] = base + int(b.get("verts", 0))


## Размеры после поворота: высота — наибольший размер, полуразмах по горизонтали, низ.
static func _debris_stats(r: Dictionary) -> void:
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	for k in SURFACES:
		var m: Dictionary = r.get(k, {})
		if m.is_empty() or int(m.get("verts", 0)) == 0:
			continue
		var pos: PackedFloat32Array = m["pos"]
		for i in range(0, pos.size(), 3):
			var v := Vector3(pos[i], pos[i + 1], pos[i + 2])
			lo = lo.min(v)
			hi = hi.max(v)
	if lo.x == INF:
		return
	var st: Dictionary = r["stats"]
	var ext := hi - lo
	st["height"] = maxf(ext.y, maxf(ext.x, ext.z))
	st["crown_radius"] = 0.5 * Vector2(maxf(absf(lo.x), absf(hi.x)), maxf(absf(lo.z), absf(hi.z))).length() * 1.4
	st["top"] = hi.y


## Поворот массивов генератора на b и сдвиг off: точки (pos; опоры главной ветви CUSTOM0 — у ветвей; места крепления
## CUSTOM1), направления (нормали, касательные, ось трубки CUSTOM3). Ветер у мёртвой древесины выключен (группы).
static func _xform_raw(r: Dictionary, b: Basis, off: Vector3) -> void:
	for k in SURFACES:
		var m: Dictionary = r.get(k, {})
		if m.is_empty() or int(m.get("verts", 0)) == 0:
			continue
		var pos: PackedFloat32Array = m["pos"]
		var nrm: PackedFloat32Array = m["nrm"]
		for i in range(0, pos.size(), 3):
			var v := b * Vector3(pos[i], pos[i + 1], pos[i + 2]) + off
			pos[i] = v.x
			pos[i + 1] = v.y
			pos[i + 2] = v.z
			var n := b * Vector3(nrm[i], nrm[i + 1], nrm[i + 2])
			nrm[i] = n.x
			nrm[i + 1] = n.y
			nrm[i + 2] = n.z
		m["pos"] = pos
		m["nrm"] = nrm
		var tan = m.get("tan")
		if tan is PackedFloat32Array:
			var t: PackedFloat32Array = tan
			for i in range(0, t.size(), 4):
				var v := b * Vector3(t[i], t[i + 1], t[i + 2])
				t[i] = v.x
				t[i + 1] = v.y
				t[i + 2] = v.z
			m["tan"] = t
		for ck in ["c0", "c1", "c3"]:
			if not (m.get(ck) is PackedFloat32Array):
				continue
			var c: PackedFloat32Array = m[ck]
			for i in range(0, c.size(), 4):
				if ck == "c0" and c[i + 3] == 0.0:
					continue          # ствол — опоры нет; корни: x — землистость
				if ck == "c3" and c[i + 3] < 0.5:
					continue
				var v := Vector3(c[i], c[i + 1], c[i + 2])
				v = b * v if ck == "c3" else b * v + off
				c[i] = v.x
				c[i + 1] = v.y
				c[i + 2] = v.z
			m[ck] = c


## Валун: икосфера (LOD 0 / 1 / 2 — 3 / 2 / 1 деления), сдвиг по шуму (крупные бугры и мелкие сколы), сплюснут, низ
## срезан (лежит); кора — рецепт камня вида (bark.material), мох сверху — шейдер коры. Атрибуты — как у ствола без
## ветра и роста.
static func _rock_raw(sp: Dictionary, seed: int, lod: int) -> Dictionary:
	var db := debris_of(sp)
	var R := float((sp.get("growth", {}) as Dictionary).get("height", 1.2)) * 0.5
	var rng := RandomNumberGenerator.new()
	rng.seed = 7919 * seed + 13
	var hv := float((sp.get("growth", {}) as Dictionary).get("height_var", 0.25))
	R *= 1.0 + rng.randf_range(-hv, hv)
	var sq := Vector3(rng.randf_range(0.9, 1.25), float(db.get("flat", 0.62)) * rng.randf_range(0.85, 1.15), rng.randf_range(0.75, 1.05))
	var rough := float(db.get("rough", 0.22))
	var verts: Array[Vector3] = []
	var faces: Array[Vector3i] = []
	var t := (1.0 + sqrt(5.0)) / 2.0
	for v in [Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0), Vector3(0, -1, t), Vector3(0, 1, t),
			Vector3(0, -1, -t), Vector3(0, 1, -t), Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1)]:
		verts.append((v as Vector3).normalized())
	for f in [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6],
			[7, 1, 8], [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7],
			[9, 8, 1]]:
		faces.append(Vector3i(f[0], f[1], f[2]))
	var sdv: Array = db.get("subdiv", [3, 2, 1])      # DC1.1: мелкие камни покрова — проще (их тысячи)
	var subdiv: int = int(sdv[clampi(lod, 0, sdv.size() - 1)])
	for it in subdiv:
		var mid := {}
		var nf: Array[Vector3i] = []
		for f in faces:
			var ab := _ico_mid(verts, mid, f.x, f.y)
			var bc := _ico_mid(verts, mid, f.y, f.z)
			var ca := _ico_mid(verts, mid, f.z, f.x)
			nf.append_array([Vector3i(f.x, ab, ca), Vector3i(f.y, bc, ab), Vector3i(f.z, ca, bc), Vector3i(ab, bc, ca)])
		faces = nf
	var sd := seed * 131 + 7
	var pts := PackedVector3Array()
	pts.resize(verts.size())
	var low := 0.0
	for i in verts.size():
		var d: Vector3 = verts[i]
		# бугры (шум значений по направлению) и сколы — одинаковы на всех LOD (та же точка сферы)
		var n1 := TerraFloraRules.vnoise(d.x * 1.7 + d.z * 0.6 + 11.0, d.y * 1.7 - d.z * 0.9 + 5.0, sd) - 0.5
		var n2 := TerraFloraRules.vnoise(d.x * 4.3 + d.y * 1.1 + 3.0, d.z * 4.3 - d.y * 0.7 + 17.0, sd + 1) - 0.5
		var n3 := TerraFloraRules.vnoise(d.z * 9.1 + d.x * 2.0 + 1.0, d.y * 9.1 + 29.0, sd + 2) - 0.5
		var k := 1.0 + rough * (1.6 * n1 + 0.7 * n2 + 0.25 * n3)
		var p := Vector3(d.x * sq.x, d.y * sq.y, d.z * sq.z) * R * k
		pts[i] = p
		low = minf(low, p.y)
	# низ срезан (лежит на земле): ниже −0.55 высоты — к плоскости
	var cut := low * 0.55
	for i in pts.size():
		if pts[i].y < cut:
			pts[i].y = lerpf(cut, pts[i].y, 0.15)
	var nrm := PackedVector3Array()
	nrm.resize(pts.size())
	for f in faces:
		var fn := (pts[f.z] - pts[f.x]).cross(pts[f.y] - pts[f.x])
		nrm[f.x] += fn
		nrm[f.y] += fn
		nrm[f.z] += fn
	var nv := pts.size()
	var pos := PackedFloat32Array()
	var nf32 := PackedFloat32Array()
	var tan := PackedFloat32Array()
	var uv := PackedFloat32Array()
	var uv2 := PackedFloat32Array()
	var col := PackedFloat32Array()
	var c0 := PackedFloat32Array()
	var c1 := PackedFloat32Array()
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	for i in nv:
		var p := pts[i] - Vector3(0.0, cut, 0.0)
		var n := nrm[i].normalized()
		var tg := n.cross(Vector3.UP if absf(n.y) < 0.95 else Vector3.RIGHT).normalized()
		pos.append_array([p.x, p.y, p.z])
		nf32.append_array([n.x, n.y, n.z])
		tan.append_array([tg.x, tg.y, tg.z, 1.0])
		uv.append_array([-1.0, p.y])     # x < 0 — камень (шейдер коры: без земли по низу и без волокон)
		uv2.append_array([0.0, 1.0])
		# затенение (a): низ темнее; b — не сухая ветвь
		col.append_array([0.0, 0.5, 0.0, lerpf(0.65, 1.0, clampf(p.y / maxf(0.1, 2.0 * R * sq.y), 0.0, 1.0))])
		c0.append_array([0.0, 0.0, 0.0, 0.0])
		c1.append_array([0.0, 0.0, 0.0, 0.0])
		lo = lo.min(p)
		hi = hi.max(p)
	var idx := PackedInt32Array()
	for f in faces:
		idx.append_array([f.x, f.z, f.y])
	var bark := {"pos": pos, "nrm": nf32, "tan": tan, "uv": uv, "uv2": uv2, "col": col, "c0": c0, "c1": c1, "idx": idx,
		"verts": nv}
	var ext := hi - lo
	var st := {"height": maxf(ext.y, maxf(ext.x, ext.z)), "top": hi.y, "trunk_radius": 0.5 * maxf(ext.x, ext.z),
		"crown_radius": 0.5 * Vector2(maxf(absf(lo.x), absf(hi.x)), maxf(absf(lo.z), absf(hi.z))).length() * 1.2,
		"leaves": 0, "tris_bark": faces.size(), "tris_bark_full": faces.size(), "tris_leaves": 0, "tris_flowers": 0,
		"tris_fruits": 0, "stems": [0, 0, 0, 0]}
	return {"bark": bark, "leaves": {}, "flowers": {}, "fruits": {}, "stats": st,
		"params": {"lod": lod, "seed": seed, "rock": true}}


static func _ico_mid(verts: Array[Vector3], mid: Dictionary, a: int, b: int) -> int:
	var key := Vector2i(mini(a, b), maxi(a, b))
	if mid.has(key):
		return mid[key]
	verts.append((verts[a] + verts[b]).normalized())
	mid[key] = verts.size() - 1
	return verts.size() - 1


# ---------------- текстуры ----------------

## VP11: варианты шейдеров E16 (сборка Mariner) — собрать в главном потоке до сборки растений в потоках.
static func prewarm_shaders() -> void:
	for sh in [BARK_SHADER, LEAF_SHADER, FLOWER_SHADER, FRUIT_SHADER]:
		TerraEngine.e16_shader(sh)      # 14.11: и листва — вариант AA1 (край альфы), G4 и др.
	for sh in [LEAF_SHADER, FLOWER_SHADER, FRUIT_SHADER]:
		TerraEngine.plain_shader(sh)    # 25.11: вариант без каймы — для дальних LOD (TerraEngine.strip_fringe)


## VP11: размах высоты коры, м (A альбедо — высота 0..1): объёмная кора — метка бейка «bark_depth» (hmax − hmin),
## тайл лаборатории — размах height_range рецепта × relief.scale; в пределах 3 мм … 6 см.
static func bark_depth_of(alb: Texture2D, material_id: String) -> float:
	if alb != null and alb.has_meta(&"bark_depth"):
		return clampf(float(alb.get_meta(&"bark_depth")), 0.003, 0.06)
	var rec := TerraMaterialLab.recipe(material_id)
	var hr: Array = rec.get("height_range", [-0.01, 0.01])
	var sc := float(TerraMaterialLab.relief_of(rec)["scale"]) if not rec.is_empty() else 1.0
	return clampf((float(hr[1]) - float(hr[0])) * sc, 0.003, 0.06) if hr.size() == 2 else 0.02


## Кора: тайл 0 рецепта лаборатории (все углы одного цвета — тайл стыкуется сам с собой: можно повторять).
static func bark_textures(material_id: String, res := 256) -> Array:
	var key := "bark:%s:%d" % [material_id, res]
	_mutex.lock()
	var hit = _tex_cache.get(key)
	_mutex.unlock()
	if hit != null:
		return hit
	var out := []
	var rec := TerraMaterialLab.recipe(material_id)
	var dk := "bark:%s:%d:%s" % [material_id, res, var_to_str(rec)]
	var dv = cache_load("tex", dk) if not rec.is_empty() else null
	if dv is Array and (dv as Array).size() == 2:
		for a in dv:
			var im := _img_unpack(a)
			if im != null:
				out.append(ImageTexture.create_from_image(im))
		if out.size() == 2:
			_mutex.lock()
			_tex_cache[key] = out
			_mutex.unlock()
			return out
		out = []
	if not rec.is_empty() and TerraMaterialLab.available():
		var lab := TerraMaterialLab.new()
		if lab.bake(rec, res):
			var S := lab.tile_size()
			var g := TerraMaterialLab.GUTTER
			var out_imgs := []
			for ch in ["albedo", "normal"]:
				var full := Image.create_from_data(S, S, false, Image.FORMAT_RGBA8, lab.tiles[0][ch])
				var img := full.get_region(Rect2i(g, g, lab.res, lab.res))
				img.generate_mipmaps()
				out_imgs.append(ImageTexture.create_from_image(img))
			out = out_imgs
			cache_save("tex", dk, [_img_pack(out[0].get_image()), _img_pack(out[1].get_image())])
	_mutex.lock()
	_tex_cache[key] = out
	_mutex.unlock()
	return out


## V3: объёмная кора вида — пресет вкладки «Кора» (TerraVolume; свой пресет из res://presets/bark/volume_presets.json
## перекрывает встроенный, поэтому доработка пресета сразу доходит до деревьев). Бейк — в потоке (деревья леса строятся
## в WorkerThreadPool), кэш — в памяти и на диске (user://terra_cache/bark, ключ — признаки пресета + версия terracore:
## изменили пресет — перепекается). Карты переложены под кору дерева: x — вдоль волокон (у объёма — y), нормаль
## (R, G — как у лаборатории), B — AO объёма, A — шероховатость. tile — м на тайл (вдоль, поперёк).
## → {"albedo": Image, "nrm": Image, "tile": Vector2} или пусто (нет terracore / пресета).
const BARK_VOLUME_RES := 256
const BARK_CACHE_DIR := "user://terra_cache/bark"
static var _bark_bake_mutex := Mutex.new()


static func bark_volume_key(pid: String, res := BARK_VOLUME_RES) -> String:
	var p := TerraVolume.preset(pid)
	var ver := str(TerraNative.core().call("version")) if TerraNative.core() != null and TerraNative.core().has_method("version") else ""
	return ("%s|%d|%s|%s" % [pid, res, ver, var_to_str(p)]).md5_text()


static func bark_volume_images(pid: String, res := BARK_VOLUME_RES) -> Dictionary:
	if pid == "" or not TerraVolume.available():
		return {}
	var key := "barkvol:" + bark_volume_key(pid, res)
	_mutex.lock()
	var hit = _tex_cache.get(key)
	_mutex.unlock()
	if hit != null:
		return hit
	# одна выпечка за раз (сама выпечка многопоточная); тот же пресет из другого потока — ждёт и берёт готовое
	_bark_bake_mutex.lock()
	_mutex.lock()
	hit = _tex_cache.get(key)
	_mutex.unlock()
	if hit != null:
		_bark_bake_mutex.unlock()
		return hit
	var out := _bark_volume_load(key)
	if out.is_empty():
		out = _bark_volume_bake(pid, res)
		if not out.is_empty():
			_bark_volume_save(key, out)
	_mutex.lock()
	_tex_cache[key] = out
	_mutex.unlock()
	_bark_bake_mutex.unlock()
	return out


static func _bark_volume_bake(pid: String, res: int) -> Dictionary:
	var p := TerraVolume.preset(pid)
	p["res"] = res
	var r := TerraVolume.bake_raw(p)
	if r.is_empty():
		return {}
	var w: int = r["w"]      # поперёк (вокруг ствола)
	var h: int = r["h"]      # вдоль волокон
	var alb: PackedByteArray = r["albedo"]
	var nrm: PackedByteArray = r["normal"]
	var ao: PackedByteArray = r["ao"]
	var rg: PackedByteArray = r["rough"]
	# VP11: A альбедо — высота коры 0..1 (hmin … hmax) для параллакса; размах — «depth», м
	var hh: PackedFloat32Array = r.get("height", PackedFloat32Array())
	var hmin := 1e9
	var hmax := -1e9
	for v in hh:
		hmin = minf(hmin, v)
		hmax = maxf(hmax, v)
	var hk := 255.0 / maxf(hmax - hmin, 1e-6)
	var a2 := PackedByteArray()
	var n2 := PackedByteArray()
	a2.resize(w * h * 4)
	n2.resize(w * h * 4)
	# переложить: новый x = вдоль (старый y), новый y = поперёк (старый x); нормаль — каналы местами
	for y in w:
		for x in h:
			var si := x * w + y
			var di := (y * h + x) * 4
			a2[di] = alb[si * 3]
			a2[di + 1] = alb[si * 3 + 1]
			a2[di + 2] = alb[si * 3 + 2]
			a2[di + 3] = clampi(int(roundf((hh[si] - hmin) * hk)), 0, 255) if hh.size() == w * h else 255
			n2[di] = nrm[si * 3 + 1]
			n2[di + 1] = nrm[si * 3]
			n2[di + 2] = ao[si]
			n2[di + 3] = rg[si]
	var ai := Image.create_from_data(h, w, false, Image.FORMAT_RGBA8, a2)
	var ni := Image.create_from_data(h, w, false, Image.FORMAT_RGBA8, n2)
	return {"albedo": ai, "nrm": ni, "tile": Vector2(float(p.get("size_y", 0.6)), float(p.get("size_x", 0.3))),
		"depth": maxf(hmax - hmin, 0.0) if hh.size() == w * h else 0.0}


## Имя файла кэша по ключу: без «:» и прочих символов, запрещённых в именах файлов Windows.
static func _bark_cache_name(key: String) -> String:
	return key.replace(":", "_").validate_filename()


static func _bark_volume_load(key: String) -> Dictionary:
	var base := BARK_CACHE_DIR.path_join(_bark_cache_name(key))
	if not FileAccess.file_exists(base + "_a.png") or not FileAccess.file_exists(base + "_n.png") \
			or not FileAccess.file_exists(base + ".json"):
		return {}
	var ai := Image.load_from_file(ProjectSettings.globalize_path(base + "_a.png"))
	var ni := Image.load_from_file(ProjectSettings.globalize_path(base + "_n.png"))
	var js = JSON.parse_string(FileAccess.get_file_as_string(base + ".json"))
	if ai == null or ni == null or not (js is Dictionary):
		return {}
	if not (js as Dictionary).has("depth"):
		return {}       # VP11: кэш до высоты в A альбедо — перепечь (несколько секунд на пресет)
	ai.convert(Image.FORMAT_RGBA8)
	ni.convert(Image.FORMAT_RGBA8)
	return {"albedo": ai, "nrm": ni, "tile": Vector2(float(js.get("along", 0.6)), float(js.get("across", 0.3))),
		"depth": float(js.get("depth", 0.0))}


static func _bark_volume_save(key: String, d: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(BARK_CACHE_DIR))
	var base := ProjectSettings.globalize_path(BARK_CACHE_DIR.path_join(_bark_cache_name(key)))
	(d["albedo"] as Image).save_png(base + "_a.png")
	(d["nrm"] as Image).save_png(base + "_n.png")
	var f := FileAccess.open(base + ".json", FileAccess.WRITE)
	if f:
		var t: Vector2 = d["tile"]
		f.store_string(JSON.stringify({"along": t.x, "across": t.y, "depth": float(d.get("depth", 0.0))}))
		f.close()


## Пресет объёмной коры изменили (вкладка «Кора», «Сохранить пресет») — перепечь и подменить карты во всех
## материалах коры этого пресета под root (деревья, пачки леса, кэш сеток — материалы общие). → сколько материалов.
static func refresh_bark(root: Node, pid: String) -> int:
	if root == null:
		return 0
	var tx := bark_volume_textures(pid)
	if tx.size() != 3:
		return 0
	var mats := {}
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children(true):
			stack.append(c)
		var mesh: Mesh = null
		if n is MeshInstance3D:
			mesh = (n as MeshInstance3D).mesh
		elif n is MultiMeshInstance3D and (n as MultiMeshInstance3D).multimesh != null:
			mesh = (n as MultiMeshInstance3D).multimesh.mesh
		if mesh == null:
			continue
		for si in mesh.get_surface_count():
			var m := mesh.surface_get_material(si) as ShaderMaterial
			if m != null and str(m.get_meta(&"bark_volume", "")) == pid:
				mats[m] = true
	for m in mats:
		var sm: ShaderMaterial = m
		sm.set_shader_parameter("bark_alb", tx[0])
		sm.set_shader_parameter("bark_nrm", tx[1])
		sm.set_shader_parameter("bark_tile2", tx[2])
		sm.set_shader_parameter("bark_mean", mean_color(tx[0]))
	return mats.size()


## Текстуры объёмной коры (главный поток): [albedo, nrm, tile (вдоль, поперёк, м)] или пусто.
static func bark_volume_textures(pid: String, res := BARK_VOLUME_RES) -> Array:
	var key := "barkvoltex:" + bark_volume_key(pid, res)
	_mutex.lock()
	var hit = _tex_cache.get(key)
	_mutex.unlock()
	if hit != null:
		return hit
	var im := bark_volume_images(pid, res)
	var out := []
	if not im.is_empty():
		var ai: Image = (im["albedo"] as Image).duplicate()
		var ni: Image = (im["nrm"] as Image).duplicate()
		ai.generate_mipmaps()
		ni.generate_mipmaps()
		var at := ImageTexture.create_from_image(ai)
		if float(im.get("depth", 0.0)) > 0.0:
			at.set_meta(&"bark_depth", float(im["depth"]))
		out = [at, ImageTexture.create_from_image(ni), im["tile"]]
	_mutex.lock()
	_tex_cache[key] = out
	_mutex.unlock()
	return out


## Средний цвет текстуры (линейный: каждый пиксель sRGB → линейный, затем среднее; каждый 5-й пиксель) — для коры
## стыков (одинаковой по обе стороны шва) и вокселей. Было resize(1, 1) — выборка середины, не среднее (до ±65 %).
## Кэш — по текстуре (текстуры коры — из _tex_cache, одни и те же объекты).
static var _mean_cache := {}


static func mean_color(tex: Texture2D) -> Color:
	if tex == null:
		return Color(0.35, 0.3, 0.25)
	var key := tex.get_instance_id()
	_mutex.lock()
	var hit = _mean_cache.get(key)
	_mutex.unlock()
	if hit != null:
		return hit
	var img := tex.get_image()
	if img == null:
		return Color(0.35, 0.3, 0.25)
	img = img.duplicate()
	if img.is_compressed():
		img.decompress()
	img.clear_mipmaps()
	img.convert(Image.FORMAT_RGBA8)
	var d := img.get_data()
	var lut := PackedFloat32Array()
	lut.resize(256)
	for i in 256:
		var c := i / 255.0
		lut[i] = c / 12.92 if c <= 0.04045 else pow((c + 0.055) / 1.055, 2.4)
	var s := Vector3.ZERO
	var n := 0
	for i in range(0, d.size(), 4 * 5):
		s += Vector3(lut[d[i]], lut[d[i + 1]], lut[d[i + 2]])
		n += 1
	s /= maxi(1, n)
	var out := Color(s.x, s.y, s.z)
	_mutex.lock()
	_mean_cache[key] = out
	_mutex.unlock()
	return out


## VP1: толщина штриха веточек зимнего атласа, пикс. на ячейку 256.
const TWIG_STROKE := 2.2
## VP1: сбоку трубка закрывает больше карточки той же площади (карточки повёрнуты как попало); на LOD 1, 2 карточки
## крупнее — веточки на них видны лучше (подбор по снимкам со сглаживанием против LOD 0)
const TWIG_K := [1.6, 1.3, 0.9]


## Атлас листвы 2×2 (варианты) по признакам: листья — форма (вытянутость, заострённость, зубчатость, листьев на
## карточке), хвоя — кисть (хвоинок, угол).
## k — во сколько раз карточка крупнее (бюджет LOD): листьев / веточек на карточке во столько же раз больше.
## twigs — VP1: те же карточки голыми веточками (листопадные зимой, terra_plant_leaf.gdshader).
## 26.11: сторона клетки атласа листьев и веточек, пикс. (атлас — 2 × 2 клетки). 256 — как было; для проверки
## «листва ближних крон размазана» — переменная окружения TERRA_LEAF_CELL (512 / 1024). Ставить до сборки растений.
static var leaf_cell := maxi(64, int(OS.get_environment("TERRA_LEAF_CELL"))) if OS.get_environment("TERRA_LEAF_CELL") != "" else 256


static func leaf_atlas(sp: Dictionary, cell := 256, k := 1.0, twigs := false) -> Texture2D:
	var fo := _leaf_atlas_fo(sp, k, twigs)
	var key := "leaf:%s:%d" % [JSON.stringify(fo), cell]
	_mutex.lock()
	var hit = _tex_cache.get(key)
	_mutex.unlock()
	if hit != null:
		return hit
	var cacheable := sprite_list(fo).is_empty()
	if cacheable:
		var dt := _tex_disk(key)
		if not dt.is_empty():
			_mutex.lock()
			_tex_cache[key] = dt["tex"]
			_mutex.unlock()
			return dt["tex"]
	var core := TerraNative.core()
	var needle := str(fo.get("type", "leaf")) == "needle"
	var img := _leaf_atlas_image(fo, cell, twigs)
	# V7 / V8: нормали карточек — выпуклое тело по силуэту (лист сложен к жилке, хвоинка — цилиндр) и жилки по рисунку
	var ntex: Texture2D = null
	if core.has_method("plant_card_normal") and not twigs:
		var np := {"dome": 2.5, "vein": 0.0, "radius": maxf(1.0, cell / 128.0)} if needle \
			else {"dome": float(fo.get("leaf_dome", 7.0)), "vein": float(fo.get("leaf_veins", 4.0)), "radius": cell / 40.0}
		var nd: PackedByteArray = core.call("plant_card_normal", img.get_data(), img.get_width(), img.get_height(), np)
		if nd.size() == img.get_width() * img.get_height() * 4:
			var ni := Image.create_from_data(img.get_width(), img.get_height(), false, Image.FORMAT_RGBA8, nd)
			ni.generate_mipmaps()
			ntex = ImageTexture.create_from_image(ni)
	return _leaf_atlas_finish(img, ntex, key, cacheable, twigs)


## Признаки атласа листвы по k (во сколько раз карточка крупнее; ступени — как у кэша атласов): листьев / кистей
## на карточке больше. twigs — веточки зимы.
static func _leaf_atlas_fo(sp: Dictionary, k: float, twigs: bool) -> Dictionary:
	var fo: Dictionary = sp.get("foliage", {}).duplicate()
	if twigs:
		fo["twigs"] = TWIG_STROKE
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


## Картинка атласа 2×2 (RGBA8, сторона 2 · cell; серая, A — силуэт) по признакам fo — любой поток (нет картинок
## листьев вида: sprite_list).
static func _leaf_atlas_image(fo: Dictionary, cell: int, twigs: bool) -> Image:
	var core := TerraNative.core()
	var img := Image.create(cell * 2, cell * 2, false, Image.FORMAT_RGBA8)
	var base := Color(0.62, 0.62, 0.62)     # серый — цвет даёт шейдер (живой / сухой / мёртвый)
	var needle := str(fo.get("type", "leaf")) == "needle"
	var sprites := sprite_list(fo)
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
		elif not sprites.is_empty() and not twigs:
			# свои картинки листьев: на карточке веточкой (цвет — из картинки, шейдер даёт оттенок состояния)
			var cl := int(fo.get("cluster", 1))
			data = core.call("plant_sprite_card", w, h, sprites, cl, 0 if cl <= 1 else 1, 23 + i * 37)
		else:
			w = cell
			data = core.call("plant_leaf_card_ex", w, h, {"cluster": int(fo.get("cluster", 1)), "twigs": float(fo.get("twigs", 0.0)),
				"aspect": float(fo.get("aspect", 0.6)), "tip": float(fo.get("tip", 0.6)),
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


static func _leaf_atlas_finish(img: Image, ntex: Texture2D, key: String, cacheable: bool, twigs: bool) -> Texture2D:
	# прозрачные пиксели — средний цвет листвы (иначе чёрный фон подмешивается в мип-уровни и крона вдали темнеет),
	# мип-уровни — с тем же покрытием по порогу
	var cover := 0.0
	if twigs:
		# доля закрытого веточками (выборка через 3 пикселя)
		var dd := img.get_data()
		var nn := 0
		var on := 0
		for i in range(3, dd.size(), 12):
			nn += 1
			on += int(dd[i] >= 128)
		cover = float(on) / maxi(1, nn)
	fill_transparent(img)
	var tex := ImageTexture.create_from_image(coverage_mips(img, 0.5))
	if twigs:
		tex.set_meta(&"cover", cover)
	if ntex != null:
		tex.set_meta(&"normal", ntex)
	if cacheable:
		_tex_disk_save(key, tex)
	_mutex.lock()
	_tex_cache[key] = tex
	_mutex.unlock()
	return tex


## FL5: карточка ленты (лист злака, осоки, тростника, водоросли): во всю ширину, к концу сужается (tip — с какой доли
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


## VP9: карточка вайи папоротника (перистый лист на всю ленту травы): черешок (stipe — доля длины без перышек), рахис,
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


## Свои картинки группы (листва / цветы / плоды): [{path, weight, scale}] → [{w, h, rgba, weight, scale}] для
## terracore plant_sprite_card. Пусто — генерировать.
static func sprite_list(group: Dictionary) -> Array:
	var out := []
	if not bool(group.get("use_sprites", true)):
		return out
	for it in group.get("sprites", []):
		var path := ""
		var wgt := 1.0
		var sc := 1.0
		if it is String:
			path = it
		elif it is Dictionary:
			path = str(it.get("path", ""))
			wgt = float(it.get("weight", 1.0))
			sc = float(it.get("scale", 1.0))
		var img := TerraMaterialLab.sprite_image(path)
		if img == null:
			continue
		out.append({"w": img.get_width(), "h": img.get_height(), "rgba": img.get_data(), "weight": wgt, "scale": sc})
	return out


## Атлас цветов 2×2: генератор (цветки / свеча / серёжка) или свои картинки (flowers.sprites).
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
		cell = 256 if kq >= 2.0 else cell
	var key := "flower:%s:%d" % [JSON.stringify(fl), cell]
	_mutex.lock()
	var hit = _tex_cache.get(key)
	_mutex.unlock()
	if hit != null:
		return hit
	var core := TerraNative.core()
	var sprites := sprite_list(fl)
	if sprites.is_empty():
		var dt := _tex_disk(key)
		if not dt.is_empty():
			_mutex.lock()
			_tex_cache[key] = dt["tex"]
			_mutex.unlock()
			return dt["tex"]
	var ti := maxi(1, FLOWER_TYPES.find(str(fl.get("type", "petals"))))
	if FLOWER_TYPES[ti] == "head" and sprites.is_empty():
		var htex := ImageTexture.create_from_image(coverage_mips(_head_atlas(fl, cell), 0.5))
		_tex_disk_save(key, htex)
		_mutex.lock()
		_tex_cache[key] = htex
		_mutex.unlock()
		return htex
	var img := Image.create(cell * 2, cell * 2, false, Image.FORMAT_RGBA8)
	for i in 4:
		var data: PackedByteArray
		if not sprites.is_empty():
			var cl := int(fl.get("cluster", 1))
			data = core.call("plant_sprite_card", cell, cell, sprites, cl, 0 if cl <= 1 else 2, 41 + i * 13)
		else:
			data = core.call("plant_flower_card", cell, cell, {"type": ti - 1, "petals": int(fl.get("petals", 5)),
				"cluster": int(fl.get("cluster", 5)), "petal": _c(fl.get("color", "#f4eee8")),
				"center": _c(fl.get("center", "#e2c25a")), "seed": 41 + i * 13})
		var ci := Image.create_from_data(cell, cell, false, Image.FORMAT_RGBA8, data)
		img.blit_rect(ci, Rect2i(0, 0, cell, cell), Vector2i((i % 2) * cell, (i / 2) * cell))
	fill_transparent(img)
	var tex := ImageTexture.create_from_image(coverage_mips(img, 0.5))
	if sprites.is_empty():
		_tex_disk_save(key, tex)
	_mutex.lock()
	_tex_cache[key] = tex
	_mutex.unlock()
	return tex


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


## Плод-картинка (fruits.sprites): одна по центру.
static func fruit_card(sp: Dictionary, cell := 128) -> Texture2D:
	var fr: Dictionary = sp.get("fruits", {})
	var sprites := sprite_list(fr)
	if sprites.is_empty():
		return null
	var key := "fruit:%s:%d" % [JSON.stringify(fr.get("sprites", [])), cell]
	_mutex.lock()
	var hit = _tex_cache.get(key)
	_mutex.unlock()
	if hit != null:
		return hit
	var data: PackedByteArray = TerraNative.core().call("plant_sprite_card", cell, cell, sprites, 1, 0, 7)
	var img := Image.create_from_data(cell, cell, false, Image.FORMAT_RGBA8, data)
	fill_transparent(img)
	var tex := ImageTexture.create_from_image(coverage_mips(img, 0.5))
	_mutex.lock()
	_tex_cache[key] = tex
	_mutex.unlock()
	return tex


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
static func coverage_mips(src: Image, cut := 0.5) -> Image:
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


## V6 / V7: вид листвы — ползунки вида (foliage), значения по умолчанию.
const LEAF_LOOK := {
	"hue_var": 0.03,        # разброс тона листа (± доля круга)
	"sat_var": 0.15,        # разброс насыщенности
	"val_var": 0.15,        # разброс яркости
	"branch_var": 0.5,      # доля разброса, общая для ветки (соседние листья похожи)
	"sun_shade": 0.5,       # листья света (снаружи — светлее, желтее) / тени (внутри — темнее, гуще)
	"spots": 0.04,          # доля листьев с пятнами
	"dry_edges": 0.06,      # доля листьев с подсохшим краем
	"chewed": 0.04,         # доля погрызенных листьев
	"top_gloss": 0.55,      # глянец верха (0 — матовый)
	"under_light": 0.25,    # низ листа светлее и матовее
	"translucency": 0.45,   # просвет (на просвет — желтее)
}


## Материалы [кора, листва, цветы, плоды] вида (цветов / плодов нет — null) (общие для всех экземпляров; состояние экземпляра — instance-параметры).
## leaf_k — во сколько раз карточки крупнее заданных (бюджет LOD).
## state: {"death", "vitality"} — нагар (сгоревшее), отслоившаяся кора (трухлявое), мох.
static func materials(sp: Dictionary, height: float, leaf_k := 1.0, state := {}) -> Array:
	var bk: Dictionary = sp.get("bark", {})
	var fo: Dictionary = sp.get("foliage", {})
	var wd: Dictionary = sp.get("wind", {})
	var bm := ShaderMaterial.new()
	# VP11: на сборке Mariner (E16) — вариант коры с самозатенением параллакса через тень солнца (собран заранее в
	# главном потоке: TerraFloraTrees / prewarm_shaders)
	bm.shader = TerraEngine.e16_cached(BARK_SHADER)
	# V3: объёмная кора вида (пресет вкладки «Кора»), иначе — тайл лаборатории материалов
	var bv := bark_volume_textures(str(bk.get("volume", ""))) if str(bk.get("volume", "")) != "" else []
	var bt := [bv[0], bv[1]] if bv.size() == 3 else bark_textures(str(bk.get("material", "bark_pine")))
	if bv.size() == 3:
		bm.set_shader_parameter("bark_tile2", bv[2])
		bm.set_meta(&"bark_volume", str(bk.get("volume", "")))
	if bt.size() == 2:
		bm.set_shader_parameter("bark_mean", mean_color(bt[0]))
		# VP11: размах высоты коры для параллакса (A альбедо — высота 0..1): у объёмной — из бейка, у тайла
		# лаборатории — размах высот рецепта
		bm.set_shader_parameter("bark_depth", bark_depth_of(bt[0], str(bk.get("material", "bark_pine"))))
		bm.set_shader_parameter("bark_alb", bt[0])
		bm.set_shader_parameter("bark_nrm", bt[1])
		bm.set_shader_parameter("bark_tex", true)
	bm.set_shader_parameter("tint", _c(bk.get("tint", "#ffffff")))
	bm.set_shader_parameter("tint_top", _c(bk.get("tint_top", "#ffffff")))
	bm.set_shader_parameter("top_from", float(bk.get("top_from", 0.5)))
	bm.set_shader_parameter("top_blend", float(bk.get("top_blend", 0.25)))        # 28.11: ширина перехода (градация по стволу)
	bm.set_shader_parameter("tint_base", _c(bk.get("tint_base", "#ffffff")))
	bm.set_shader_parameter("base_to", float(bk.get("base_to", 0.06)))
	bm.set_shader_parameter("dead_tint", _c(bk.get("dead_tint", "#999999")))
	bm.set_shader_parameter("twig_tint", _c(bk.get("twig_tint", "#ffffff")))
	var di := death_index(state.get("death", 0))
	var kill := 1.0 - smoothstep(0.0, 0.7, float(state.get("vitality", 1.0)))
	bm.set_shader_parameter("char_k", kill if di == 1 else 0.0)
	bm.set_shader_parameter("char_h", 0.2 + 0.6 * kill)
	bm.set_shader_parameter("rot_k", kill if di == 2 else 0.0)
	# сухое мёртвое: кора тоже понемногу отваливается
	bm.set_shader_parameter("peel_k", kill * 0.6 if di == 0 else 0.0)
	bm.set_shader_parameter("bark_tile", float(bk.get("tile", 0.6)))
	bm.set_shader_parameter("trunk_r", float(state.get("trunk_r", 0.3)))
	bm.set_shader_parameter("tree_age", float(state.get("age", 0.7)))
	bm.set_shader_parameter("young_r", _v2(bk.get("young_radius"), Vector2(0.012, 0.05)))
	bm.set_shader_parameter("young_color", _c(bk.get("young_color", "#6b5444")))
	bm.set_shader_parameter("inner_color", _c(bk.get("inner_color", "#9e7352")))
	bm.set_shader_parameter("wood_color", _c(bk.get("wood_color", "#8c7354")))
	bm.set_shader_parameter("moss", clampf(float(bk.get("moss", 0.15)) + (0.35 * kill if di == 2 else 0.0) - (0.3 * kill if di == 1 else 0.0), 0.0, 1.0))
	bm.set_shader_parameter("moss_color", _c(bk.get("moss_color", "#566f2c")))
	var lm := ShaderMaterial.new()
	lm.shader = TerraEngine.e16_cached(LEAF_SHADER)
	var latlas := leaf_atlas(sp, leaf_cell, leaf_k)
	lm.set_shader_parameter("leaf_tex", latlas)
	if latlas != null and latlas.has_meta(&"normal"):
		lm.set_shader_parameter("leaf_nrm", latlas.get_meta(&"normal"))
		lm.set_shader_parameter("leaf_bump", float(fo.get("leaf_bump", 0.7)))
	# V6: разброс цвета листьев, листья света / тени, пятна, подсохшие края, погрызы; V7: верх / низ, просвет
	var is_needle := str(fo.get("type", "leaf")) == "needle"
	var is_frond := str(fo.get("type", "leaf")) == "frond"
	for kk in LEAF_LOOK:
		var dv: float = LEAF_LOOK[kk]
		if is_needle and kk in ["spots", "dry_edges", "chewed", "hue_var"]:
			dv = 0.0 if kk != "hue_var" else 0.015    # хвоя: пятна и края — не по карточке кисти
		elif is_frond and kk in ["dry_edges", "chewed"]:
			dv = 0.0    # VP9: вайя — край у каждого перышка: «подсохший край» и погрызы окрасили бы её всю
		lm.set_shader_parameter(kk, float(fo.get(kk, dv)))
	var live := _c(fo.get("color", "#5f8031"))
	if int(state.get("mutation", 0)) == 7:
		# мутация цвета: пурпурная или золотистая листва (по зерну)
		live = Color(0.45, 0.16, 0.2) if int(state.get("seed", 0)) % 2 == 0 else Color(0.72, 0.68, 0.22)
	lm.set_shader_parameter("color_live", live)
	lm.set_shader_parameter("color_dry", _c(fo.get("color_dry", "#c49a2f")))
	lm.set_shader_parameter("color_dead", _c(fo.get("color_dead", "#6e5c40")))
	var se: Dictionary = sp.get("season", {})
	if not bool(se.get("evergreen", true)) and not is_needle and float(state.get("ghost_area", 0.0)) > 0.0:
		# VP1: листопадные зимой — часть карточек голыми веточками (вместо тонких побегов без трубки: бюджет коры)
		var tt := leaf_atlas(sp, leaf_cell, leaf_k, true)
		var keep := twig_keep(tt, int(state.get("lod", 0)), float(state.get("ghost_area", 0.0)), float(state.get("card_area", 0.0)))
		lm.set_shader_parameter("winter_twigs", true)
		lm.set_shader_parameter("twig_tex", tt)
		lm.set_shader_parameter("twig_keep", keep)
		lm.set_shader_parameter("twig_color", _c(bk.get("young_color", "#6b5444")).darkened(0.2))
		lm.set_meta(&"twig_keep", keep)
	lm.set_shader_parameter("autumn", _v2(se.get("autumn"), Vector2(0.74, 0.82)))
	lm.set_shader_parameter("color_autumn", _c(se.get("color_autumn", "#c78c2a")))
	lm.set_shader_parameter("color_spring", _c(se.get("color_spring", "#8cb33f")))
	if not sprite_list(fo).is_empty():
		lm.set_shader_parameter("tex_color", 1.0)
	var out := [bm, lm, null, null]
	TerraSnow.register(bm)
	TerraSnow.register(lm)
	if str(sp.get("form", "tree")) == "herb":
		# VP10b: травы-ленты (злаки, осоки) и прочие травы (широкие листья, вайи) — свой срез тени к кончикам
		lm.set_meta(&"herb_blade", str(fo.get("type", "leaf")) == "blade")
		_herb_register(lm)
	var fl: Dictionary = sp.get("flowers", {})
	if FLOWER_TYPES.find(str(fl.get("type", "none"))) > 0:
		var fm := ShaderMaterial.new()
		fm.shader = TerraEngine.e16_cached(FLOWER_SHADER)
		fm.set_shader_parameter("flower_tex", flower_atlas(sp, 128, float(state.get("flower_k", 1.0))))
		fm.set_shader_parameter("bloom", _v4(fl.get("window"), Vector4(0.3, 0.34, 0.37, 0.4)))
		fm.set_shader_parameter("spread", float(fl.get("spread", 0.02)))
		fm.set_shader_parameter("color_faded", _c(fl.get("color_faded", "#8c7350")))
		out[2] = fm
	var fr: Dictionary = sp.get("fruits", {})
	var frt := fruit_type(fr)
	if frt > 0:
		var rm := ShaderMaterial.new()
		rm.shader = TerraEngine.e16_cached(FRUIT_SHADER)
		rm.set_shader_parameter("fruit_type", frt)
		rm.set_shader_parameter("fruit", _v4(fr.get("window"), Vector4(-1, 0, 0, 0)))
		rm.set_shader_parameter("spread", float(fr.get("spread", 0.03)))
		rm.set_shader_parameter("color_unripe", _c(fr.get("color_unripe", "#7f9e3a")))
		rm.set_shader_parameter("color_ripe", _c(fr.get("color_ripe", "#b8352a")))
		rm.set_shader_parameter("color_cup", _c(fr.get("color_cup", "#c79a3a")))
		rm.set_shader_parameter("blush", float(fr.get("blush", 0.6)))
		rm.set_shader_parameter("fruit_drop_y", float(fr.get("hang", 0.03)) + float(fr.get("size", 0.07)) * float(fr.get("aspect", 1.0)))
		if frt == 5:
			rm.set_shader_parameter("fruit_tex", fruit_card(sp))
		out[3] = rm
	for m in out:
		if m == null:
			continue
		m.set_shader_parameter("plant_height", height)
		m.set_shader_parameter("wind_trunk", float(wd.get("trunk", 0.4)))
		m.set_shader_parameter("wind_branch", float(wd.get("branch", 0.6)))
		m.set_shader_parameter("wind_leaf", float(wd.get("leaf", 0.6)))
		m.set_shader_parameter("wind_root", float(wd.get("root", 0.25)))
		m.set_shader_parameter("wind_resp", float(state.get("wind_resp", 1.0)))
		# листва по времени года — и для парусности (ветер у голого дерева слабее)
		m.set_shader_parameter("evergreen", bool(se.get("evergreen", true)) or str(fo.get("type", "leaf")) == "none")
		m.set_shader_parameter("leaf_out", _v2(se.get("leaf_out"), Vector2(0.28, 0.36)))
		m.set_shader_parameter("leaf_fall", _v2(se.get("leaf_fall"), Vector2(0.8, 0.9)))
		# VP10: LOD сетки — дальние LOD и тень дешевле в вершинном проходе (terra_plant.gdshaderinc: plant_lod); травы —
		# −1 (качаются поворотом ленты от корня: дешёвый путь оставил бы их неподвижными)
		m.set_shader_parameter("plant_lod", -1 if str(sp.get("form", "tree")) == "herb" else int(state.get("lod", 0)))
	return out


## VP10: листва трав — карта полога над ними (TerraFloraTrees: terra_flora_map.glsl, a — покрытие кронами; угол x, z и
## сторона окна в мировых м, сила): под пологом рассеянный свет трав меньше (terra_plant_leaf.gdshader herb_canopy).
## Материалы трав регистрируются при создании (слабые ссылки), карта — всем, и новым тоже.
static var _herb_mats: Array = []
static var _herb_canopy: Texture2D = null
static var _herb_canopy_rect := Vector4(0.0, 0.0, 1.0, 0.0)
static var _herb_canopy_ao := 0.45
## VP10b: тень трав (TerraGrass: настройка «Тени травы»): доля лент растения, отбрасывающих тень (1 — все, как в
## X-Ray; VP10 — ½), и срез тени к кончикам (terra_plant_leaf.gdshader herb_shadow_thin: x — ниже этой доли высоты
## все ленты, y — крутизна спада к кончикам; y = 0 — без среза, как в VP10) у трав-лент и у прочих трав.
const HERB_THIN_BLADE := Vector2(0.2, 3.0)
const HERB_THIN_BROAD := Vector2(0.4, 1.5)
## VP10b: тень трав — только в ближнем каскаде солнца (каскад шире этого радиуса, м, — без тени трав; шейдер
## herb_shadow_cascade); 1e6 — во всех (как в VP10).
const HERB_CASCADE := 100.0
static var _herb_keep := 1.0
static var _herb_thin_blade := HERB_THIN_BLADE
static var _herb_thin_broad := HERB_THIN_BROAD
static var _herb_cascade := HERB_CASCADE
## VP10c: режим разбора вида трав (terra_plant_leaf.gdshader herb_dbg; 0 — как есть).
static var _herb_dbg := 0
## 14.11: рассеянный свет у основания трав (terra_plant_leaf.gdshader herb_ao_base; было 0.62).
static var _herb_ao_base := 0.4


static func _herb_register(m: ShaderMaterial) -> void:
	_herb_mats.append(weakref(m))
	_herb_push(m)


static func _herb_push(m: ShaderMaterial) -> void:
	m.set_shader_parameter("herb_canopy", _herb_canopy)
	m.set_shader_parameter("herb_canopy_rect", _herb_canopy_rect if _herb_canopy != null else Vector4(0.0, 0.0, 1.0, 0.0))
	m.set_shader_parameter("herb_canopy_ao", _herb_canopy_ao)
	m.set_shader_parameter("herb_shadow_keep", _herb_keep)
	m.set_shader_parameter("herb_dbg", _herb_dbg)
	m.set_shader_parameter("herb_ao_base", _herb_ao_base)
	m.set_shader_parameter("herb_shadow_thin", _herb_thin_blade if bool(m.get_meta(&"herb_blade", true)) else _herb_thin_broad)
	m.set_shader_parameter("herb_shadow_cascade", _herb_cascade)


## VP10b: тень трав — всем материалам трав (и созданным позже): keep — доля лент растения, отбрасывающих тень;
## thin_blade / thin_broad — срез тени к кончикам у трав-лент и у прочих (Vector2(от доли высоты, крутизна); y = 0 —
## без среза); cascade — радиус каскада солнца (м), шире которого тени трав нет (только ближний каскад).
static func set_herb_shadow(keep: float, thin_blade: Vector2, thin_broad: Vector2, cascade := HERB_CASCADE) -> void:
	_herb_keep = clampf(keep, 0.0, 1.0)
	_herb_thin_blade = thin_blade
	_herb_thin_broad = thin_broad
	_herb_cascade = cascade
	_herb_refresh()


## VP10b: доля лент, отбрасывающих тень на доле высоты растения t (0 — у земли, 1 — верх) при срезе thin — как в
## terra_plant_leaf.gdshader: ниже thin.x — все, выше — (1 − s)^k, s = (t − x) / (1 − x), k = thin.y (0 — все).
static func herb_shadow_share(t: float, thin: Vector2) -> float:
	if thin.y <= 0.0 or t <= thin.x:
		return 1.0
	var s := clampf((t - thin.x) / maxf(1e-6, 1.0 - thin.x), 0.0, 1.0)
	return pow(1.0 - s, thin.y)


## VP10b: срез тени ленты (доля высоты; 2 — без среза) по её зерну u ∈ [0, 1) — как в шейдере:
## c = x + (1 − x) · (1 − u^(1/k)), доля лент со срезом выше t — herb_shadow_share(t).
static func herb_shadow_cut(u: float, thin: Vector2) -> float:
	if thin.y <= 0.0:
		return 2.0
	return thin.x + (1.0 - thin.x) * (1.0 - pow(u, 1.0 / thin.y))


## VP10c: режим разбора вида трав — всем материалам трав (и созданным позже): 0 — как есть, 1–9 — см.
## terra_plant_leaf.gdshader (herb_dbg).
static func set_herb_debug(mode: int) -> void:
	_herb_dbg = clampi(mode, 0, 12)
	_herb_refresh()


static func herb_debug() -> int:
	return _herb_dbg


## 14.11: рассеянный свет у основания трав (доля; 0.62 — как было до 14.11) — всем материалам трав.
static func set_herb_ao_base(v: float) -> void:
	_herb_ao_base = clampf(v, 0.05, 1.0)
	_herb_refresh()


static func herb_ao_base() -> float:
	return _herb_ao_base


## Тень трав сейчас: {keep, thin_blade, thin_broad, cascade}.
static func herb_shadow() -> Dictionary:
	return {"keep": _herb_keep, "thin_blade": _herb_thin_blade, "thin_broad": _herb_thin_broad, "cascade": _herb_cascade}


static func _herb_refresh() -> void:
	var alive := []
	for w in _herb_mats:
		var m = (w as WeakRef).get_ref()
		if m != null:
			_herb_push(m)
			alive.append(w)
	_herb_mats = alive


## Карта полога над травами (tex = null — выкл.): rect — угол x, z и сторона окна (мировые м), w — 1.
static func set_herb_canopy(tex: Texture2D, rect: Vector4, ao := 0.45) -> void:
	_herb_canopy = tex
	_herb_canopy_rect = rect
	_herb_canopy_ao = ao
	_herb_refresh()


## Материалов трав зарегистрировано (живых).
static func herb_materials() -> int:
	var n := 0
	for w in _herb_mats:
		if (w as WeakRef).get_ref() != null:
			n += 1
	return n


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


## Растение целиком: {"mesh": ArrayMesh, "materials": [кора, листва], "stats": {...}, "ms": время}.
static func make(id_or_spec: Variant, age: float, vitality: float, seed: int, lod := 0, opts := {}) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var sp: Dictionary = spec(id_or_spec) if id_or_spec is String else id_or_spec
	if sp.is_empty():
		return {}
	var raw := generate_raw(sp, age, vitality, seed, lod, opts)
	if raw.is_empty():
		return {}
	var r := finish(sp, raw, age, vitality, seed, opts)
	r["ms"] = Time.get_ticks_msec() - t0
	return r


## Готовые массивы генератора (generate_raw — можно в потоке) → сетка с материалами (главный поток).
## 24.11: атласы листвы (и веточек зимой, цветов) под вариант — заранее, в рабочем потоке (лес: задача варианта).
## В главном потоке finish их только берёт из кэша: замер 24.11 — сборка варианта берёзы 0,9–1,5 с в главном потоке
## (вариант со своим атласом). Атласы и кэш (_tex_cache под _mutex) — для любого потока (см. _leaf_atlas_image).
## Условия — как в materials().
static func prewarm_textures(sp: Dictionary, raw: Dictionary) -> void:
	if raw.is_empty():
		return
	var st: Dictionary = raw.get("stats", {})
	var fo: Dictionary = sp.get("foliage", {})
	var prm: Dictionary = raw.get("params", {})
	var k := float(prm.get("atlas_k", prm.get("leaf_cluster", 1.0))) / maxf(1.0, float(fo.get("cluster", 1.0)))
	leaf_atlas(sp, leaf_cell, k)
	var se: Dictionary = sp.get("season", {})
	var is_needle := str(fo.get("type", "leaf")) == "needle"
	if not bool(se.get("evergreen", true)) and not is_needle and float(st.get("ghost_area", 0.0)) > 0.0:
		leaf_atlas(sp, leaf_cell, k, true)
	var fl: Dictionary = sp.get("flowers", {})
	if FLOWER_TYPES.find(str(fl.get("type", "none"))) > 0:
		var fsc := float(prm.get("flower_scale", 1.0))
		flower_atlas(sp, 128, fsc * fsc)
	for sk in SURFACES:
		var m: Dictionary = raw.get(sk, {})
		if not m.is_empty() and int(m.get("verts", 0)) > 0 and not m.has("_arr"):
			m["_arr"] = _arrays(m)


static func finish(sp: Dictionary, raw: Dictionary, age: float, vitality: float, seed: int, opts := {}) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var st: Dictionary = raw["stats"]
	var fo: Dictionary = sp.get("foliage", {})
	var k := float(raw["params"].get("atlas_k", raw["params"].get("leaf_cluster", 1.0))) / maxf(1.0, float(fo.get("cluster", 1.0)))
	st["leaf_k"] = k
	st["wind_resp"] = wind_response(sp, st, vitality)
	var fsc := float(raw["params"].get("flower_scale", 1.0))
	var mats := materials(sp, float(st.get("height", 10.0)), k, {"death": opts.get("death", 0), "vitality": vitality,
		"wind_resp": st["wind_resp"], "age": age, "trunk_r": float(st.get("trunk_radius", 0.3)),
		"mutation": int(st.get("mutation", 0)), "seed": seed, "flower_k": fsc * fsc,
		"lod": int(raw["params"].get("lod", 0)), "ghost_area": float(st.get("ghost_area", 0.0)),
		"card_area": float(st.get("card_area", 0.0))})
	var t1 := Time.get_ticks_msec()
	var mesh := build_mesh(raw, mats)
	var t2 := Time.get_ticks_msec()
	if t2 - t0 >= 30:
		print("Terra: растение %s — материалы %d мс, сетка %d мс" % [str(sp.get("id", "?")), t1 - t0, t2 - t1])
	var tris := 0
	var verts := 0
	for sk in SURFACES:
		var m: Dictionary = raw.get(sk, {})
		if not m.is_empty():
			tris += (m["idx"] as PackedInt32Array).size() / 3
			verts += int(m.get("verts", 0))
	st["tris"] = tris
	st["verts"] = verts
	var out := {"mesh": mesh, "materials": mats, "stats": st, "root_lines": raw.get("root_lines", []),
		"limb_lines": raw.get("limb_lines", []), "params": raw.get("params", {}),
		"ms": Time.get_ticks_msec() - t0}
	var tf: PackedFloat32Array = raw.get("tufts", PackedFloat32Array())
	if tf.size() >= 21 and mats.size() > 1 and mats[1] != null:
		# хвоя вблизи: MultiMesh кистей (по варианту атласа) и материал хвоинок — по материалу хвои
		out["near"] = {"multimeshes": needle_multimeshes(fo, tf), "material": needle_material(mats[1], sp)}
	return out


## VP1: доля карточек с веточками зимой (twig_tex — атлас веточек): площадь сбоку побегов без трубки против
## площади веточек на карточках.
static func twig_keep(twig_tex: Texture2D, lod: int, ghost_area: float, card_area: float) -> float:
	var tw_area := card_area * float(twig_tex.get_meta(&"cover", 0.05)) if twig_tex != null else 0.0
	return clampf(float(TWIG_K[clampi(lod, 0, 2)]) * ghost_area / maxf(1e-4, tw_area), 0.0, 1.0)


# ---------------- хвоя вблизи: настоящие хвоинки геометрией ----------------

## Доля хвоинок кисти карточки, которые строятся геометрией (меньше — легче вершинный проход вблизи).
const NEAR_NEEDLE_K := 1.0
## Вершин хвоинок вблизи на растение (кисти ближе — первыми; остальные — карточками)
const NEAR_VERT_BUDGET := 2500000
static var _tuft_cache := {}


## 4 варианта кисти хвои (как карточки атласа: побег, хвоинки, у «лапки» — боковые веточки) — в объёме. Оси: x —
## вбок, y — вдоль кисти (0 — основание, 1 — кончик), z — нормаль карточки; единица — длина кисти. UV.x = 1 —
## побег (цвет побега), UV.y — доля вдоль.
static func needle_tuft_meshes(fo: Dictionary) -> Array:
	var key := JSON.stringify([fo.get("needles", 40), fo.get("needle_spread", 40), fo.get("sprays", 0),
		fo.get("aspect", 0.5), fo.get("size", 0.3), NEAR_NEEDLE_K])
	if _tuft_cache.has(key):
		return _tuft_cache[key]
	var out := []
	var nn := int(fo.get("needles", 40))
	var spread := deg_to_rad(float(fo.get("needle_spread", 40.0)))
	var sprays := int(fo.get("sprays", 0))
	var aspect := clampf(float(fo.get("aspect", 0.5)), 0.2, 1.0)
	var card := maxf(0.05, float(fo.get("size", 0.3)))
	var hw := 0.0016 / card        # полуширина хвоинки у основания (≈ 2 мм: тоньше — мельче пикселя вблизи), в длинах кисти
	var tw := 0.0013 / card        # полуширина побега (под хвоей почти не виден)
	for vi in 4:
		var rng := RandomNumberGenerator.new()
		rng.seed = 17 + vi * 31
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var shoot := func(a: Vector3, b: Vector3, n: int, L0: float) -> void:
			var ax := (b - a).normalized()
			var ref := Vector3.FORWARD if absf(ax.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT
			var px := ax.cross(ref).normalized()
			var py := ax.cross(px)
			# побег — два скрещённых узких прямоугольника
			for q in 2:
				var sd := (px if q == 0 else py) * tw
				var nrm := py if q == 0 else -px
				for v in [[a - sd, 0.0], [a + sd, 0.0], [b + sd * 0.5, 1.0], [a - sd, 0.0], [b + sd * 0.5, 1.0], [b - sd * 0.5, 1.0]]:
					st.set_color(Color.WHITE)
					st.set_uv(Vector2(1.0, v[1]))
					st.set_normal(nrm)
					st.add_vertex(v[0])
			for i in maxi(4, roundi(n * NEAR_NEEDLE_K)):
				var t := rng.randf_range(0.03, 0.98)
				var p0 := a.lerp(b, t)
				var az := rng.randf() * TAU
				var out_dir := (px * cos(az) + py * sin(az))
				var ang := spread + deg_to_rad(rng.randf_range(-14.0, 14.0))
				var dir := (ax * cos(ang) + out_dir * sin(ang)).normalized()
				var L := L0 * rng.randf_range(0.75, 1.15) * (0.7 + 0.3 * sin(PI * clampf(t * 1.05, 0.0, 1.0)))
				var tip := p0 + dir * L
				var side := dir.cross(out_dir).normalized()
				var side2 := dir.cross(side).normalized()
				var n0 := (out_dir * 0.75 + dir * 0.1 + ax * 0.15).normalized()
				# хвоинка — два скрещённых клина (видна с любой стороны; у настоящей — 2–4 грани)
				for sd in [side, side2]:
					for v in [p0 - sd * hw, p0 + sd * hw, tip]:
						st.set_color(Color.WHITE)
						st.set_uv(Vector2(0.0, (v as Vector3).y))
						st.set_normal(n0)
						st.add_vertex(v)
		var top := Vector3(rng.randf_range(-0.02, 0.02), 0.97, rng.randf_range(-0.02, 0.02))
		if sprays <= 0:
			shoot.call(Vector3.ZERO, top, nn, 0.22)
		else:
			shoot.call(Vector3.ZERO, top, nn / 2, 0.13)
			for i in sprays:
				var t := (i + 0.6) / (sprays + 0.4)
				var a := top * (t * 0.92)
				var ln := 0.46 * aspect * (1.0 - 0.55 * t) * rng.randf_range(0.8, 1.05)
				var az := i * 2.39996 + rng.randf_range(-0.3, 0.3)
				var dir := (Vector3(cos(az), 0.0, sin(az)) * 0.85 + Vector3.UP * 0.55).normalized()
				shoot.call(a, a + dir * ln, maxi(4, nn / 2), 0.13 * 0.8)
		var m := st.commit()
		out.append(m)
	_tuft_cache[key] = out
	return out


## Кисти LOD 0 (генератор, needle_tufts) → данные MultiMesh по вариантам атласа: buffer (на кисть — преобразование
## 12, цвет 4, custom 4: оси кисти × длина; время появления, фаза, здоровье, затенение; опора главной ветви и её
## длина), pos — основания кистей (выбор ближних к камере — TerraPlant), mesh — кисть варианта.
static func needle_multimeshes(fo: Dictionary, tf: PackedFloat32Array) -> Array:
	var meshes := needle_tuft_meshes(fo)
	var bufs := [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]
	var poss := [PackedVector3Array(), PackedVector3Array(), PackedVector3Array(), PackedVector3Array()]
	for i in range(0, tf.size() - 20, 21):
		var v := clampi(int(tf[i + 18]), 0, 3)
		var at := Vector3(tf[i], tf[i + 1], tf[i + 2])
		var d := Vector3(tf[i + 3], tf[i + 4], tf[i + 5]).normalized()
		var n0 := Vector3(tf[i + 6], tf[i + 7], tf[i + 8]).normalized()
		var side := n0.cross(d).normalized()
		n0 = d.cross(side)
		var sz := tf[i + 9]
		var x := side * sz
		var y := d * sz
		var z := n0 * sz
		# MultiMesh 3D: строки 3×4 (x.x, y.x, z.x, o.x, …), цвет, custom
		var b: PackedFloat32Array = bufs[v]
		b.append_array(PackedFloat32Array([x.x, y.x, z.x, at.x, x.y, y.y, z.y, at.y,
			x.z, y.z, z.z, at.z, tf[i + 17], tf[i + 12], tf[i + 11], tf[i + 19], tf[i + 13], tf[i + 14], tf[i + 15],
			tf[i + 16]]))
		bufs[v] = b
		var ps: PackedVector3Array = poss[v]
		ps.append(at + y * 0.5)
		poss[v] = ps
	var out := []
	for v in 4:
		out.append({"mesh": meshes[v], "buffer": bufs[v], "pos": poss[v]})
	return out


## Вершин на кисть варианта (бюджет хвоинок вблизи).
static func tuft_verts(m: Mesh) -> int:
	return (m.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() if m != null and m.get_surface_count() > 0 else 0


## Материал хвоинок — по материалу хвои (те же цвета, разброс, ветер и рост).
static func needle_material(lm: ShaderMaterial, sp: Dictionary) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = NEEDLE_SHADER
	for u in NEEDLE_SHADER.get_shader_uniform_list():
		var nm: StringName = u["name"]
		var v = lm.get_shader_parameter(nm)
		if v != null:
			m.set_shader_parameter(nm, v)
	TerraSnow.register(m)
	var bk: Dictionary = sp.get("bark", {})
	m.set_shader_parameter("twig_color", _c(bk.get("young_color", "#6b5444")))
	# яркость как у карточек: у них цвет × яркость текстуры (tex_tint) — средняя по силуэту хвои атласа
	var tex: Texture2D = lm.get_shader_parameter("leaf_tex")
	var tint := float(lm.get_shader_parameter("tex_tint") if lm.get_shader_parameter("tex_tint") != null else 1.0)
	if tex != null:
		m.set_shader_parameter("albedo_k", lerpf(1.0, atlas_lum(tex) / 0.35, tint))
	return m


## Средняя линейная яркость (0.3, 0.55, 0.15) непрозрачных пикселей текстуры (по уменьшенной копии).
static func atlas_lum(tex: Texture2D) -> float:
	var img := tex.get_image()
	if img == null:
		return 0.35
	img = img.duplicate()
	if img.is_compressed():
		img.decompress()
	img.resize(64, 64, Image.INTERPOLATE_BILINEAR)
	var s := 0.0
	var n := 0
	for y in 64:
		for x in 64:
			var c := img.get_pixel(x, y)
			if c.a < 0.5:
				continue
			var l := c.srgb_to_linear()
			s += l.r * 0.3 + l.g * 0.55 + l.b * 0.15
			n += 1
	return s / n if n > 0 else 0.35


## F4: скелет растения по параметрам генератора (r["params"] сетки): побеги с точками изгиба — как в сетке
## (те же ключи, те же правки), только счёт — без сетки.
static func skeleton_of(params: Dictionary) -> Array:
	if params.is_empty() or not available():
		return []
	var d := params.duplicate()
	d["skeleton"] = true
	d["count_only"] = true
	var r: Dictionary = TerraNative.core().call("plant_generate", d)
	return r.get("skeleton", [])
