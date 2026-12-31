@tool
class_name TerraLayers
extends RefCounted
## T5 (M1): слои материалов земли. Слой — проект материала из редактора blueprints (BpMaterial, файл .json) и размер
## плитки. id слоя (0…62) — то, что хранит карта слоёв тайлов (TerraControl: основа, накладка, доля); 63 — «авто».
## Список лежит в мире: world.meta["layers"] = [{id, name, material, tile}], сохраняется с миром (world.json).
## id слою даётся один раз и не меняется (покрашенное не «переезжает» при удалении соседнего слоя).
## Основной слой (world.meta["layers_base"] — id) — материал всей непокрашенной земли («авто»). Им становится первый
## добавленный слой; сменить — set_base(). Нет слоёв — земля рисуется временным материалом по уклону и высоте.

const MAX := 62
const KEY := "layers"
const KEY_BASE := "layers_base"
const KEY_INIT := "layers_init"
## Материал по умолчанию (решение пользователя 29.12: «основным будет грязь»): проект «Грязь» из набора примеров
## редактора материалов. Берётся из библиотеки проекта (папка материалов BpPaths), если он там уже есть под одним из
## этих имён; иначе проекты набора записываются туда (чтобы их можно было открыть и править в редакторе материалов).
const DEFAULT_PACK := "res://addons/blueprints/material/packs/mudRoad.json"
const DEFAULT_PROJECT := "Mud"
const DEFAULT_NAMES := ["Грязь", "Mud", "Багнюка"]
const DEFAULT_LAYER_NAME := "Грязь"

signal changed
signal rules_changed        ## только правила или порядок слоёв: карты перезапекать не нужно

var world: TerraWorld


func _init(w: TerraWorld = null) -> void:
	world = w


func list() -> Array:
	if world == null:
		return []
	var a: Variant = world.meta.get(KEY, [])
	return a if a is Array else []


func find(id: int) -> Dictionary:
	for l: Dictionary in list():
		if int(l.get("id", -1)) == id:
			return l
	return {}


## id основного слоя или −1 (нет: слоёв нет или основной не выбран).
func base() -> int:
	if world == null:
		return -1
	var b := int(world.meta.get(KEY_BASE, -1))
	return b if not find(b).is_empty() else -1


func set_base(id: int) -> void:
	if world == null or (id >= 0 and find(id).is_empty()):
		return
	world.meta[KEY_BASE] = id
	world.meta_dirty = true
	changed.emit()


## Мир без слоёв — один раз добавить основной слой «Грязь» (см. DEFAULT_PACK). Возвращает id или −1 (не нужно / нельзя).
## Один раз на мир (meta["layers_init"]): убрал пользователь все слои — заново не добавится.
func ensure_default() -> int:
	if world == null or not list().is_empty() or world.meta.get(KEY_INIT, false):
		return -1
	var path := default_material()
	if path == "":
		return -1
	world.meta[KEY_INIT] = true
	return add(path, DEFAULT_LAYER_NAME)


## Путь к проекту материала по умолчанию в библиотеке проекта; при необходимости записывает туда проекты набора.
static func default_material() -> String:
	var dir := BpPaths.dir("materials")
	if DirAccess.dir_exists_absolute(dir):
		var files := Array(DirAccess.get_files_at(dir))
		files.sort()
		for f: String in files:
			if f.ends_with(".json"):
				var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join(f)))
				if d is Dictionary and str((d as Dictionary).get("name", "")) in DEFAULT_NAMES:
					return dir.path_join(f)
	var arr: Variant = JSON.parse_string(FileAccess.get_file_as_string(DEFAULT_PACK)) if FileAccess.file_exists(DEFAULT_PACK) else null
	if not (arr is Array):
		return ""
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		return ""
	var out := ""
	for pr: Variant in arr:
		if not (pr is Dictionary) or not ((pr as Dictionary).get("blueprint") is Dictionary):
			continue
		var bp: Dictionary = pr["blueprint"]
		bp["name"] = pr["name"]
		var path := dir.path_join(BpGlsl.ident(str(bp.get("id", pr["name"]))) + ".json")
		if not FileAccess.file_exists(path):
			var f := FileAccess.open(path, FileAccess.WRITE)
			if f == null:
				continue
			f.store_string(BpSchema.stringify(bp, " "))
			f.close()
		if str(pr["name"]) == DEFAULT_PROJECT:
			out = path
	return out


## Добавить слой с проектом материала (путь к .json); возвращает id или −1 (мест нет).
func add(material: String, name := "", tile := 4.0) -> int:
	if world == null:
		return -1
	var used := {}
	for l: Dictionary in list():
		used[int(l.get("id", -1))] = true
	var id := -1
	for i in MAX + 1:
		if not used.has(i):
			id = i
			break
	if id < 0:
		return -1
	if name == "":
		name = material_name(material)
	var a := list().duplicate()
	a.append({"id": id, "name": name, "material": material, "tile": tile})
	world.meta[KEY] = a
	if a.size() == 1:
		world.meta[KEY_BASE] = id        # первый слой — основной
	world.meta_dirty = true
	changed.emit()
	return id


func remove(id: int) -> void:
	if world == null:
		return
	var a := []
	for l: Dictionary in list():
		if int(l.get("id", -1)) != id:
			a.append(l)
	world.meta[KEY] = a
	if int(world.meta.get(KEY_BASE, -1)) == id:
		# убран основной: основным становится первый из оставшихся
		world.meta[KEY_BASE] = int((a[0] as Dictionary).get("id", -1)) if not a.is_empty() else -1
	world.meta_dirty = true
	changed.emit()


func set_field(id: int, key: String, value: Variant) -> void:
	for l: Dictionary in list():
		if int(l.get("id", -1)) == id:
			l[key] = value
			world.meta_dirty = true
			changed.emit()
			return


## Правило слоя (TerraRules; {} — убрать).
func set_rule(id: int, rule: Dictionary) -> void:
	var l := find(id)
	if l.is_empty():
		return
	if rule.is_empty():
		l.erase(TerraRules.KEY)
	else:
		l[TerraRules.KEY] = rule
	world.meta_dirty = true
	rules_changed.emit()


## Сдвинуть слой в списке: −1 — выше, +1 — ниже (нижний по правилам кладётся поверх остальных). Карты слоёв от порядка
## не зависят: номер в массивах дан при запекании, слой знают по id.
func move(id: int, by: int) -> bool:
	var a := list().duplicate()
	for i in a.size():
		if int((a[i] as Dictionary).get("id", -1)) == id:
			var j := i + by
			if j < 0 or j >= a.size():
				return false
			var l: Dictionary = a[i]
			a[i] = a[j]
			a[j] = l
			world.meta[KEY] = a
			world.meta_dirty = true
			rules_changed.emit()
			return true
	return false


## Имя проекта материала из файла (поле name), иначе имя файла.
static func material_name(path: String) -> String:
	if FileAccess.file_exists(path):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if d is Dictionary and str((d as Dictionary).get("name", "")) != "":
			return str(d["name"])
	return path.get_file().get_basename()
