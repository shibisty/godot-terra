@tool
class_name TerraFloraBake
extends TerraLayerBake
## Запекание проектов материалов для деревьев и камней: те же карты, что у слоёв земли (TerraLayerBake: плитка с
## мелкими уровнями, кэш user://terra_layer_cache), и все состояния материала, которые понимают растения
## (TerraFloraRoles) — и погода, и жизнь дерева. Проекты запекаются по одному; без окна карты берутся только из кэша.

const SIZE := 512
const STATES_VERSION := 1

var _queue: Array[TerraFloraMap] = []
var _working := false


func _init() -> void:
	super()
	size = SIZE
	_size = SIZE


## Поставить карты проекта в очередь (map.id — путь или имя).
func want(map: TerraFloraMap) -> void:
	_queue.append(map)
	busy = true
	if not _working:
		_work.call_deferred()


func _work() -> void:
	if _working or not is_inside_tree():
		return
	_working = true
	while not _queue.is_empty() and is_inside_tree():
		await _one(_queue.pop_front())
	if _baker != null:
		_baker.queue_free()
		_baker = null
	_working = false
	busy = false
	baked.emit()


func _one(map: TerraFloraMap) -> void:
	problems = []
	var path := TerraFloraProjects.stage(map.id)
	if path != "" and map.ready and map.staged == path and map.problem == "":
		return                              # проект не менялся
	map.staged = path
	if path == "":
		map.problem = "проекта материала «%s» нет" % map.id
		map.ready = true
		map.changed.emit()
		return
	var m := await _layer_base({"material": path, "name": map.id})
	if m.is_empty():
		map.problem = "; ".join(problems)
		map.ready = true
		map.changed.emit()
		return
	map.problem = ""
	map.poro = m["poro"]
	map.a = ImageTexture.create_from_image(m["a"])
	map.n = ImageTexture.create_from_image(m["n"])
	map.mean = _mean(m["a"])
	var hot := not m.has("da") or not FileAccess.file_exists(_states_path(m))
	if hot:
		map.changed.emit()                  # уже с картами, мелочь и состояния досчитываются
	if not m.has("da"):
		await _layer_details(m)
	map.det_a = _array(m["da"])
	map.det_n = _array(m["dn"])
	map.det_m = ImageTexture.create_from_image(m["m"]) if m["m"] != null else null
	var st := await _states(m)
	var sa: Array = []
	var sn: Array = []
	var slot := PackedInt32Array()
	map.k = PackedVector4Array()
	map.th = PackedVector2Array()
	map.state_mean = {}
	for r: StringName in TerraFloraRoles.ALL:
		var one: Dictionary = st.get(r, {})
		slot.append(-1 if one.is_empty() else sa.size())
		if one.is_empty():
			continue
		sa.append(one["a"])
		sn.append(one["n"])
		map.k.append(one["k"])
		map.th.append(one["th"])
		map.state_mean[r] = _state_mean(m["a"], one)
	map.slot = slot
	map.st_a = _array(sa)
	map.st_n = _array(sn)
	map.ready = true
	map.changed.emit()


static func _states_path(m: Dictionary) -> String:
	return "%s.flora%d_%d.states" % [m["key"], TerraLayerStates.VERSION, STATES_VERSION]


## Все состояния проекта, узнанные по имени канала: {роль: {a, n, k, th}}.
func _states(m: Dictionary) -> Dictionary:
	var path := _states_path(m)
	var side := (m["a"] as Image).get_width() / 2
	if FileAccess.file_exists(path):
		var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
		var d: Variant = f.get_var() if f != null else null
		if d is Dictionary:
			var got := {}
			for r: String in d:
				got[StringName(r)] = {"k": d[r]["k"], "th": d[r]["th"],
					"a": Image.create_from_data(side, side, true, Image.FORMAT_RGBA8, d[r]["a"]),
					"n": Image.create_from_data(side, side, true, Image.FORMAT_RGBA8, d[r]["n"])}
			return got
	if DisplayServer.get_name() == "headless":
		return {}
	var c := compile(m["main"], m["by_name"])
	var out := await TerraLayerStates.bake(self, c, m["a"], m["n"]) if not c.is_empty() else {}
	var raw := {}
	for r: StringName in out:
		raw[str(r)] = {"k": out[r]["k"], "th": out[r]["th"], "a": out[r]["a"].get_data(), "n": out[r]["n"].get_data()}
	DirAccess.make_dir_recursive_absolute(CACHE)
	var f := FileAccess.open_compressed(path + ".tmp", FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f != null:
		f.store_var(raw)
		f.close()
		DirAccess.rename_absolute(path + ".tmp", path)
	return out


## Код материала для запекания состояний: {res, ids: {роль: id канала}}; пусто — знакомых состояний нет.
static func compile(main: Dictionary, by_name: Dictionary) -> Dictionary:
	var res := BpMaterial.compile(main, BpMaterial.registry(), {"bake": true,
		"resolve": func(n: String) -> Variant:
			var b: Variant = by_name.get(n)
			if b == null:
				return null
			var kind := BpMaterial.graph_kind(b)
			return {"kind": kind, "blueprint": TerraLayerStates.dry_graph(b) if kind == "state" else b}})
	if res.get("hasErrors", false):
		return {}
	var ids := {}
	for st: Dictionary in res["states"]:
		var r := TerraFloraRoles.of(str(st["name"]))
		if r != &"" and not ids.has(r):
			ids[r] = st["id"]
	return {"res": res, "ids": ids} if not ids.is_empty() else {}


## Средний цвет карты (последний мип-уровень), линейный.
static func _mean(img: Image) -> Color:
	var d := img.get_data()
	var o := d.size() - 4
	return Color8(d[o], d[o + 1], d[o + 2]).srgb_to_linear()


static func _state_mean(base: Image, st: Dictionary) -> Color:
	var b := base.get_data()
	var s := (st["a"] as Image).get_data()
	var o := b.size() - 4
	var q := s.size() - 4
	var c := []
	for i in 3:
		c.append(clampf(b[o + i] / 255.0 * st["k"].x + (s[q + i] - 128) / 127.5, 0.0, 1.0))
	return Color(c[0], c[1], c[2]).srgb_to_linear()
