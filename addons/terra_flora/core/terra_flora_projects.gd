@tool
class_name TerraFloraProjects
extends RefCounted
## Откуда растения и камни берут проекты материалов редактора: путь к файлу .json или имя из наборов примеров
## («Деревья», «Камни», «Мох»). По имени сначала ищется проект в библиотеке (папка материалов BpPaths) — то есть набор,
## открытый и поправленный в редакторе материалов, — и только потом сам набор примеров. В библиотеку ничего не пишется.
##
## Для запекания проект и всё, на что он ссылается (состояния, вложенные материалы), складываются в отдельную папку в
## user:// — имя папки по содержимому: правка чужого материала карты растения не перезапекает.

const PACKS := ["res://addons/blueprints/material/packs/trees.json", "res://addons/blueprints/material/packs/stones.json",
	"res://addons/blueprints/material/packs/moss.json"]
const STAGE := "user://terra_flora_materials"

static var _packs := {}                ## имя в наборе → {name, names, blueprint, pack}


static func packs() -> Dictionary:
	if _packs.is_empty():
		for path: String in PACKS:
			var a: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
			for p: Dictionary in (a if a is Array else []):
				_packs[p["name"]] = {"name": p["name"], "names": p.get("names", {}), "blueprint": p["blueprint"], "pack": path}
	return _packs


## Имена материалов наборов (не состояний) — подсказки инспектора.
static func names() -> PackedStringArray:
	var out := PackedStringArray()
	for n: String in packs():
		if (_packs[n]["blueprint"]["nodes"] as Array).any(func(x: Dictionary) -> bool: return x["type"] == "state.apply"):
			out.append(n)
	return out


## Отметка библиотеки: меняется, когда проект сохранён, добавлен или удалён.
static func library_mark() -> int:
	var dir := BpPaths.dir("materials")
	var h := 0
	if DirAccess.dir_exists_absolute(dir):
		for f in DirAccess.get_files_at(dir):
			if f.ends_with(".json"):
				h = hash([h, f, FileAccess.get_modified_time(dir.path_join(f))])
	return h


## Все проекты папки: {имя: граф}; path — путь самого проекта (для ссылок «по имени» и поиска).
static func _folder(dir: String) -> Dictionary:
	var out := {}
	if DirAccess.dir_exists_absolute(dir):
		for f in DirAccess.get_files_at(dir):
			if f.ends_with(".json"):
				var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join(f)))
				if d is Dictionary and d.has("nodes") and d.has("name"):
					d["_file"] = f
					out[str(d["name"])] = d
	return out


## Проект по пути или имени и всё, на что он ссылается: {name, graphs: {имя: граф}}; пусто — не найден.
static func collect(id: String) -> Dictionary:
	if id == "":
		return {}
	var main := ""
	var pool := {}
	if id.ends_with(".json"):
		pool = _folder(id.get_base_dir())
		for n: String in pool:
			if pool[n]["_file"] == id.get_file():
				main = n
	else:
		var p: Dictionary = packs().get(id, {})
		var lib := _folder(BpPaths.dir("materials"))
		for n: String in [id] + (p.get("names", {}) as Dictionary).values():
			if lib.has(n):
				pool = lib
				main = n
				break
		if main == "" and not p.is_empty():
			main = id
			for n: String in _packs:
				if _packs[n]["pack"] == p["pack"]:
					var bp: Dictionary = _packs[n]["blueprint"].duplicate(true)
					bp["name"] = n
					pool[n] = bp
	if main == "":
		return {}
	var graphs := {}
	var todo := [main]
	while not todo.is_empty():
		var n: String = todo.pop_back()
		if graphs.has(n) or not pool.has(n):
			continue
		graphs[n] = pool[n]
		for x: Dictionary in pool[n]["nodes"]:
			var pr: Dictionary = x.get("props", {}) if x.get("props") is Dictionary else {}
			match x["type"]:
				"mat.shader":
					todo.append(str(pr.get("shader", "")))
				"state.apply":
					todo.append(str(pr.get("state", "")))
	return {"name": main, "graphs": graphs}


## Сложить проект со ссылками в свою папку; возвращает путь к нему ("" — проекта нет).
static func stage(id: String) -> String:
	var c := collect(id)
	if c.is_empty():
		return ""
	var graphs: Dictionary = c["graphs"]
	var names := graphs.keys()
	names.sort()
	var files := {}
	var sig := ""
	for i in names.size():
		var g: Dictionary = graphs[names[i]].duplicate()
		for k: String in ["_file", "preview", "comments"]:         # на поверхность не влияют
			g.erase(k)
		files["%02d.json" % i] = JSON.stringify(g, " ", true)
		sig += files["%02d.json" % i]
	var dir := STAGE.path_join(sig.md5_text())
	DirAccess.make_dir_recursive_absolute(dir)
	for f: String in files:
		if not FileAccess.file_exists(dir.path_join(f)):
			var w := FileAccess.open(dir.path_join(f), FileAccess.WRITE)
			if w == null:
				return ""
			w.store_string(files[f])
			w.close()
	return dir.path_join("%02d.json" % names.find(c["name"]))
