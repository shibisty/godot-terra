@tool
class_name TerraPresets
extends RefCounted
## TS6b: библиотека пресетов — три уровня с наследованием (JSON):
##   поверхности (surfaces.json) → зоны (zones.json, ссылаются на поверхности) → ландшафты (landscapes.json: стопка
##   слоёв + зоны + переходы + климат).
## Пресет хранит только отличия от родителя ("extends"): словари сливаются по ключам, списки словарей с "id" — по id,
## остальные списки заменяются целиком. Встроенные — addons/terra/presets/*.json; свои — res://presets/*.json (те же
## три вида, по полю "kind"; пресет с тем же id перекрывает встроенный). build(id) → библиотека поверхностей и набор
## зон для TerraTerrain; save_landscape — сохранить текущие настройки как ландшафт-наследник (только отличия).

const BUILTIN_DIR := "res://addons/terra/presets"
const USER_DIR := "res://presets"
const USER_FILE := "res://presets/my_landscapes.json"
const RECIPES := {"soil": 0, "mud": 1, "litter": 2, "grass": 3, "rock": 4, "gravel": 5, "beach_sand": 6,
	"desert_sand": 7, "snow": 8}
const LAYER_IDS := ["rock", "scree", "soil", "alluvium", "sediment", "cover", "snow"]

var surfaces := {}       ## id → словарь (как в файле)
var zones := {}
var landscapes := {}
var brushes := {}        ## TS3+: пресеты кисти рельефа (brushes.json)
var materials := {}      ## TS6c: рецепты «Лаборатории материалов» (materials.json)
var roads := {}          ## TS11: виды дорог (roads.json): профиль, материал, старение
var rocks := {}          ## RK1: породы камней (rocks.json): признаки генератора и материал
var plants := {}         ## FL: виды и породы растений (plants.json): признаки для генератора
var flora := {}          ## VP8: правила флоры мира (flora.json): пояса и состав (читает TerraFloraRules)
var sources := {}        ## "вид:id" → файл
var errors := PackedStringArray()

static var _shared: TerraPresets = null


## Общий экземпляр (перечитать — reload = true).
static func shared(reload := false) -> TerraPresets:
	if _shared == null or reload:
		_shared = TerraPresets.new()
		_shared.load_dir(BUILTIN_DIR)
		_shared.load_dir(USER_DIR)
	return _shared


func load_dir(dir: String) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	var files := Array(d.get_files())
	files.sort()
	for f in files:
		if str(f).get_extension() == "json":
			load_file(dir.path_join(f))


func load_file(path: String) -> bool:
	var txt := FileAccess.get_file_as_string(path)
	var j = JSON.parse_string(txt)
	if not (j is Dictionary) or str(j.get("format", "")) != "terra-presets":
		errors.append("%s: не файл пресетов terra" % path)
		return false
	var kind := str(j.get("kind", ""))
	var target: Dictionary
	match kind:
		"surfaces":
			target = surfaces
		"zones":
			target = zones
		"landscapes":
			target = landscapes
		"brushes":
			target = brushes
		"materials":
			target = materials
		"roads":
			target = roads
		"plants":
			target = plants
		"rocks":
			target = rocks
		"flora":
			target = flora
		_:
			errors.append("%s: неизвестный вид «%s»" % [path, kind])
			return false
	var pr = j.get("presets", {})
	if pr is Dictionary:
		for id in pr:
			target[id] = pr[id]
			sources["%s:%s" % [kind, id]] = path
	return true


# ---------------- наследование ----------------

## Слить over поверх base (копия): словари — по ключам, списки словарей с id — по id, прочее — замена.
static func merge(base: Variant, over: Variant) -> Variant:
	if base is Dictionary and over is Dictionary:
		var out: Dictionary = (base as Dictionary).duplicate(true)
		for k in over:
			if k == "extends":
				continue
			out[k] = merge(out[k], over[k]) if out.has(k) else _dup(over[k])
		return out
	if base is Array and over is Array and _is_id_list(base) and _is_id_list(over):
		var out: Array = (base as Array).duplicate(true)
		for item in over:
			var idx := -1
			for i in out.size():
				if str(out[i].get("id", "")) == str(item.get("id", "")):
					idx = i
					break
			if idx >= 0:
				out[idx] = merge(out[idx], item)
			else:
				out.append(_dup(item))
		return out
	return _dup(over)


static func _dup(v: Variant) -> Variant:
	return v.duplicate(true) if v is Dictionary or v is Array else v


static func _is_id_list(a: Array) -> bool:
	if a.is_empty():
		return false
	for x in a:
		if not (x is Dictionary) or not (x as Dictionary).has("id"):
			return false
	return true


func _table(kind: String) -> Dictionary:
	match kind:
		"surfaces":
			return surfaces
		"zones":
			return zones
		"brushes":
			return brushes
		"materials":
			return materials
		"roads":
			return roads
		"plants":
			return plants
		"rocks":
			return rocks
	return landscapes


## Пресет со всеми предками; {} — нет такого (или цикл наследования).
func resolved(kind: String, id: String, _depth := 0) -> Dictionary:
	var t := _table(kind)
	if not t.has(id) or _depth > 16:
		return {}
	var own: Dictionary = t[id]
	var parent := str(own.get("extends", ""))
	var base := resolved(kind, parent, _depth + 1) if parent != "" else {}
	var out: Dictionary = merge(base, own)
	out.erase("extends")
	return out


## [[id, имя], …] ландшафтов (порядок файлов).
func landscape_list() -> Array:
	var out := []
	for id in landscapes:
		out.append([id, str(resolved("landscapes", id).get("name", id))])
	return out


## [[id, имя], …] пресетов кисти.
func brush_list() -> Array:
	var out := []
	for id in brushes:
		out.append([id, str(resolved("brushes", id).get("name", id))])
	return out


## [[id, имя, группа], …] видов и пород растений — по группам (TerraPlantLab.GROUPS), внутри — как в файле.
func plant_list() -> Array:
	var out := []
	for id in plants:
		var r := resolved("plants", id)
		out.append([id, str(r.get("name", id)), str(r.get("group", ""))])
	var order := {}
	for i in TerraPlantLab.GROUPS.size():
		order[TerraPlantLab.GROUPS[i][0]] = i
	var idx := {}
	for i in out.size():
		idx[out[i][0]] = i
	out.sort_custom(func(a, b):
		var ga: int = order.get(a[2], 99)
		var gb: int = order.get(b[2], 99)
		return ga < gb if ga != gb else int(idx[a[0]]) < int(idx[b[0]]))
	return out


## [[id, имя, группа], …] пород камней — в порядке файла.
func rock_list() -> Array:
	var out := []
	for id in rocks:
		var r := resolved("rocks", id)
		out.append([id, str(r.get("name", id)), str(r.get("group", ""))])
	return out


## [[id, имя], …] видов дорог.
func road_list() -> Array:
	var out := []
	for id in roads:
		out.append([id, str(resolved("roads", id).get("name", id))])
	return out


## [[id, имя], …] рецептов материалов.
func material_list() -> Array:
	var out := []
	for id in materials:
		out.append([id, str(resolved("materials", id).get("name", id))])
	return out


## Сохранить рецепт материала (полный, без extends) в res://presets/my_materials.json.
func save_material(id: String, d: Dictionary) -> Error:
	var e := _save_user("materials", "my_materials.json", id, d)
	if e == OK:
		materials[id] = d
	return e


## Сохранить пресет кисти (словарь TerraBrush.preset_dict) в res://presets/my_brushes.json.
func save_brush(id: String, d: Dictionary) -> Error:
	var e := _save_user("brushes", "my_brushes.json", id, d)
	if e == OK:
		brushes[id] = d
	return e


func _save_user(kind: String, file: String, id: String, d: Dictionary) -> Error:
	var path := USER_DIR.path_join(file)
	DirAccess.make_dir_recursive_absolute(USER_DIR)
	var data := {"format": "terra-presets", "kind": kind, "version": 1, "presets": {}}
	if FileAccess.file_exists(path):
		var old = JSON.parse_string(FileAccess.get_file_as_string(path))
		if old is Dictionary and old.get("presets") is Dictionary:
			data["presets"] = old["presets"]
	data["presets"][id] = d
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(data, "\t", false))
	f.close()
	return OK


# ---------------- сборка ----------------

static func curve_from(d: Dictionary) -> TerraFieldCurve:
	var f := str(d.get("f", "slope"))
	var fi: int = TerraZoneSet.F.get(f, 0)
	var w := float(d.get("w", 1.0))
	if d.has("band"):
		var b: Array = d["band"]
		return TerraFieldCurve.make(fi, b[0], b[1], b[2], b[3], w)
	if d.has("above"):
		var a: Array = d["above"]
		return TerraFieldCurve.above(fi, a[0], a[1], w)
	if d.has("below"):
		var b2: Array = d["below"]
		return TerraFieldCurve.below(fi, b2[0], b2[1], w)
	return TerraFieldCurve.make(fi, float(d.get("from_0", 0.0)), float(d.get("from_1", 0.0)), float(d.get("to_1", 0.0)),
		float(d.get("to_0", 0.0)), w)


static func curve_dict(c: TerraFieldCurve) -> Dictionary:
	var fname := ""
	for k in TerraZoneSet.F:
		if TerraZoneSet.F[k] == c.field:
			fname = k
	var d := {"f": fname}
	var lo := c.from_1 > c.from_0
	var hi := c.to_0 > c.to_1
	if lo and hi:
		d["band"] = [c.from_0, c.from_1, c.to_1, c.to_0]
	elif lo:
		d["above"] = [c.from_0, c.from_1]
	elif hi:
		d["below"] = [c.to_1, c.to_0]
	else:
		d["band"] = [0.0, 0.0, 0.0, 0.0]
	if c.weight != 1.0:
		d["w"] = c.weight
	return d


static func _color(v: Variant, def: Color) -> Color:
	if v is Array and (v as Array).size() >= 3:
		return Color(v[0], v[1], v[2])
	return def


func surface_type(id: String) -> TerraSurfaceType:
	var d := resolved("surfaces", id)
	if d.is_empty():
		return null
	var s := TerraSurfaceType.new()
	s.name = str(d.get("name", id))
	s.resource_name = s.name
	s.preset_id = id
	s.procedural = RECIPES.get(str(d.get("recipe", "soil")), 0)
	s.seed = int(d.get("seed", 1))
	s.scale_m = float(d.get("scale_m", 3.0))
	s.color = _color(d.get("color"), Color(0.5, 0.5, 0.5))
	s.porosity = float(d.get("porosity", 0.5))
	s.height_contrast = float(d.get("height_contrast", 1.0))
	s.normal_strength = float(d.get("normal_strength", 1.0))
	s.roughness_mul = float(d.get("roughness_mul", 1.0))
	s.macro_variation = float(d.get("macro_variation", 0.3))
	s.hue_shift = float(d.get("hue", 0.0))
	s.saturation = float(d.get("sat", 1.0))
	s.value = float(d.get("val", 1.0))
	s.material_id = str(d.get("material", ""))
	return s


## Ландшафт → {"library": TerraSurfaceLibrary, "zone_set": TerraZoneSet, "climate": {}, "water_level": float|null,
## "render": {}, "name": …}; {} — нет такого.
func build(landscape_id: String) -> Dictionary:
	var L := resolved("landscapes", landscape_id)
	if L.is_empty():
		return {}
	var lib := TerraSurfaceLibrary.new()
	var sid := {}           ## id поверхности → индекс в библиотеке
	var add_surface := func(id: String) -> int:
		if id == "":
			return -1
		if sid.has(id):
			return sid[id]
		var st := surface_type(id)
		if st == null:
			errors.append("ландшафт %s: нет поверхности «%s»" % [landscape_id, id])
			return -1
		if lib.surfaces.size() >= TerraSurfaceLibrary.MAX_SURFACES:
			errors.append("ландшафт %s: больше %d поверхностей" % [landscape_id, TerraSurfaceLibrary.MAX_SURFACES])
			return -1
		lib.surfaces.append(st)
		sid[id] = lib.surfaces.size() - 1
		return sid[id]
	var zs := TerraZoneSet.new()
	var lid := []
	for ld in L.get("layers", []):
		var d: Dictionary = ld
		var l := TerraLayer.new()
		l.id = str(d.get("id", ""))
		l.name = str(d.get("name", l.id))
		l.resource_name = l.name
		l.surface = maxi(0, add_surface.call(str(d.get("surface", "soil"))))
		l.thickness = float(d.get("thickness", 1.0))
		l.cover_at = float(d.get("cover_at", 0.1))
		l.noise = float(d.get("noise", 0.0))
		l.noise_scale = float(d.get("noise_scale", 20.0))
		l.deposit_k = float(d.get("deposit_k", 0.0))
		l.erode_k = float(d.get("erode_k", 0.0))
		l.rock_k = float(d.get("rock_k", 0.0))
		var cs: Array[TerraFieldCurve] = []
		for cd in d.get("curves", []):
			cs.append(curve_from(cd))
		l.curves = cs
		zs.layers.append(l)
		lid.append(l.id)
	for zd in L.get("zones", []):
		var entry: Dictionary = zd
		var zid := str(entry.get("id", ""))
		var pid := str(entry.get("preset", zid))
		var base := resolved("zones", pid)
		if base.is_empty():
			errors.append("ландшафт %s: нет зоны «%s»" % [landscape_id, pid])
			continue
		var over := entry.duplicate(true)
		over.erase("id")
		over.erase("preset")
		var d: Dictionary = merge(base, over)
		var z := TerraZone.new()
		z.id = zid
		z.preset_id = pid
		z.name = str(d.get("name", zid))
		z.resource_name = z.name
		z.color = _color(d.get("color"), Color(0.5, 0.6, 0.4))
		z.enabled = bool(d.get("enabled", true))
		z.bias = float(d.get("bias", 0.0))
		var cs: Array[TerraFieldCurve] = []
		for cd in d.get("curves", []):
			cs.append(curve_from(cd))
		z.curves = cs
		var sc: Array[float] = []
		var su: Array[int] = []
		var ly: Dictionary = d.get("layers", {})
		for i in lid.size():
			var o: Dictionary = ly.get(lid[i], {})
			sc.append(float(o.get("scale", 1.0)))
			su.append(add_surface.call(str(o["surface"])) if o.has("surface") else -1)
		z.layer_scale = sc
		z.layer_surface = su
		z.relief = (d.get("relief", {}) as Dictionary).duplicate(true)
		zs.zones.append(z)
	var tr: Dictionary = L.get("transitions", {})
	for k in ["sharpness", "ragged", "ragged_scale", "sinuosity", "sinuosity_scale", "min_patch"]:
		if tr.has(k):
			zs.set(k, float(tr[k]))
	if L.has("zone_level"):
		zs.level = int(L["zone_level"])
	# «авто» встроенных правил шейдера (если правила зон не посчитаны) — ближайшие по смыслу поверхности
	lib.auto_grass = sid.get("turf", 0)
	lib.auto_soil = sid.get("soil", 0)
	lib.auto_rock = sid.get("granite", sid.get("limestone", sid.get("shale", 0)))
	lib.auto_snow = sid.get("snow", -1)      # 14.11: нет поверхности «снег» — снега-слоя нет (0 делал снегом первую поверхность: «Фудзи 2» весь белый)
	lib.auto_sand = sid.get("beach_sand", sid.get("gravel", 0))
	zs.resource_name = str(L.get("name", landscape_id))
	return {"library": lib, "zone_set": zs, "climate": L.get("climate", {}), "water_level": L.get("water_level"),
		"render": L.get("render", {}), "name": str(L.get("name", landscape_id)), "id": landscape_id}


# ---------------- обратно в словарь и сохранение ----------------

## Набор зон + библиотека (+ климат) → словарь ландшафта (полный).
static func landscape_dict(zs: TerraZoneSet, lib: TerraSurfaceLibrary, extra := {}) -> Dictionary:
	var sname := func(i: int) -> String:
		if lib == null or i < 0 or i >= lib.surfaces.size() or lib.surfaces[i] == null:
			return ""
		var s: TerraSurfaceType = lib.surfaces[i]
		return s.preset_id if s.preset_id != "" else s.name
	var layers := []
	var lids := []
	for i in zs.layers.size():
		var l: TerraLayer = zs.layers[i]
		var id := l.id if l.id != "" else "layer%d" % i
		lids.append(id)
		var cs := []
		for c in l.curves:
			cs.append(curve_dict(c))
		layers.append({"id": id, "name": l.name, "surface": sname.call(l.surface), "thickness": l.thickness,
			"cover_at": l.cover_at, "noise": l.noise, "noise_scale": l.noise_scale, "curves": cs,
			"deposit_k": l.deposit_k, "erode_k": l.erode_k, "rock_k": l.rock_k})
	var zones_out := []
	for z in zs.zones:
		var cs := []
		for c in z.curves:
			cs.append(curve_dict(c))
		var ly := {}
		for i in lids.size():
			var o := {}
			var s := z.layer_scale[i] if i < z.layer_scale.size() else 1.0
			if s != 1.0:
				o["scale"] = s
			var su := z.layer_surface[i] if i < z.layer_surface.size() else -1
			if su >= 0:
				o["surface"] = sname.call(su)
			if not o.is_empty():
				ly[lids[i]] = o
		var zd := {"id": z.id if z.id != "" else z.name, "name": z.name, "color": [z.color.r, z.color.g, z.color.b],
			"enabled": z.enabled, "bias": z.bias, "curves": cs, "layers": ly}
		if z.preset_id != "" and z.preset_id != zd["id"]:
			zd["preset"] = z.preset_id
		if not z.relief.is_empty():
			zd["relief"] = z.relief.duplicate(true)
		zones_out.append(zd)
	var d := {"layers": layers, "zones": zones_out, "transitions": {"sharpness": zs.sharpness, "ragged": zs.ragged,
		"ragged_scale": zs.ragged_scale, "sinuosity": zs.sinuosity, "sinuosity_scale": zs.sinuosity_scale,
		"min_patch": zs.min_patch}}
	for k in extra:
		d[k] = extra[k]
	return d


## Отличия cur от base (для наследника): только изменённые ключи; списки с id — по элементам.
static func diff(base: Variant, cur: Variant) -> Variant:
	if base is Dictionary and cur is Dictionary:
		var out := {}
		for k in cur:
			if not (base as Dictionary).has(k):
				out[k] = _dup(cur[k])
				continue
			var dv = diff(base[k], cur[k])
			if dv != null:
				out[k] = dv
		return out if not out.is_empty() else null
	if base is Array and cur is Array and _is_id_list(cur) and (base.is_empty() or _is_id_list(base)):
		var out := []
		for item in cur:
			var found = null
			for b in base:
				if str(b.get("id", "")) == str(item.get("id", "")):
					found = b
			if found == null:
				out.append(_dup(item))
			else:
				var dv = diff(found, item)
				if dv != null:
					(dv as Dictionary)["id"] = item["id"]
					out.append(dv)
		return out if not out.is_empty() else null
	if _same(base, cur):
		return null
	return _dup(cur)


static func _same(a: Variant, b: Variant) -> bool:
	if (a is float or a is int) and (b is float or b is int):
		return absf(float(a) - float(b)) < 1e-5
	if a is Array and b is Array:
		if (a as Array).size() != (b as Array).size():
			return false
		for i in (a as Array).size():
			if not _same(a[i], b[i]):
				return false
		return true
	if a is Dictionary and b is Dictionary:
		return diff(a, b) == null and diff(b, a) == null
	return a == b


## Сохранить текущие настройки как ландшафт id (наследник parent, только отличия) в res://presets/my_landscapes.json.
func save_landscape(id: String, p_name: String, parent: String, zs: TerraZoneSet, lib: TerraSurfaceLibrary,
		extra := {}) -> Error:
	var cur := landscape_dict(zs, lib, extra)
	var entry := {}
	var pb := build(parent) if parent != "" else {}
	if not pb.is_empty():
		var base := landscape_dict(pb["zone_set"], pb["library"], _extra_of(resolved("landscapes", parent)))
		var dv = diff(base, cur)
		entry = dv if dv is Dictionary else {}
		entry["extends"] = parent
	else:
		entry = cur
	entry["name"] = p_name
	DirAccess.make_dir_recursive_absolute(USER_DIR)
	var data := {"format": "terra-presets", "kind": "landscapes", "version": 1,
		"comment": "Свои ландшафты (TerraPresets.save_landscape): только отличия от родителя.", "presets": {}}
	if FileAccess.file_exists(USER_FILE):
		var old = JSON.parse_string(FileAccess.get_file_as_string(USER_FILE))
		if old is Dictionary and old.get("presets") is Dictionary:
			data["presets"] = old["presets"]
	data["presets"][id] = entry
	var f := FileAccess.open(USER_FILE, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(data, "\t", false))
	f.close()
	landscapes[id] = entry
	sources["landscapes:" + id] = USER_FILE
	return OK


static func _extra_of(L: Dictionary) -> Dictionary:
	var e := {}
	for k in ["climate", "water_level", "render"]:
		if L.has(k):
			e[k] = L[k]
	return e
