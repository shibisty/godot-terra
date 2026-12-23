@tool
class_name TerraNative
extends RefCounted
## Выбор реализации горячих функций тайлов: C++ (terracore, GDExtension) или GDScript (TerraCodec).
## Объект TerraCore создаётся один раз и потокобезопасен (методы без состояния).
## TerraNative.force_gdscript = true — всегда GDScript (тесты сверки и отладка).

static var force_gdscript := false
static var _core: Object = null
static var _checked := false
static var _mutex := Mutex.new()


static func core() -> Object:
	if force_gdscript:
		return null
	if not _checked:
		_mutex.lock()
		if not _checked:
			if ClassDB.class_exists(&"TerraCore"):
				_core = ClassDB.instantiate(&"TerraCore")
			_checked = true
		_mutex.unlock()
	return _core


static func has_native() -> bool:
	return core() != null


static func describe() -> String:
	var c := core()
	return str(c.call("version")) if c != null else "GDScript (terracore not loaded)"


static func encode_heights(h: PackedFloat32Array, n: int, quantum: float) -> PackedByteArray:
	var c := core()
	return c.call("encode_heights", h, n, quantum) if c != null else TerraCodec.encode_heights(h, n, quantum)


static func decode_heights(data: PackedByteArray, n: int, quantum: float) -> PackedFloat32Array:
	var c := core()
	return c.call("decode_heights", data, n, quantum) if c != null else TerraCodec.decode_heights(data, n, quantum)


static func downsample_heights(children: Array, n: int) -> PackedFloat32Array:
	var c := core()
	if c != null:
		var a := []
		for ch in children:
			a.append(ch if ch != null else PackedFloat32Array())
		return c.call("downsample_heights", a, n)
	return TerraCodec.downsample_heights(children, n)


static func downsample_u32(children: Array, n: int) -> PackedInt32Array:
	var c := core()
	if c != null:
		var a := []
		for ch in children:
			a.append(ch if ch != null else PackedInt32Array())
		return c.call("downsample_u32", a, n)
	return TerraCodec.downsample_u32(children, n)


## Как downsample_u32, но где ребёнка нет — остаётся прежнее значение родителя.
static func downsample_merge_u32(children: Array, n: int, parent: PackedInt32Array) -> PackedInt32Array:
	var c := core()
	if c != null and c.has_method("downsample_merge_u32"):
		var a := []
		for ch in children:
			a.append(ch if ch != null else PackedInt32Array())
		return c.call("downsample_merge_u32", a, n, parent)
	var out := parent.duplicate()
	TerraCodec._downsample(children, n, out)
	return out


static func min_max(h: PackedFloat32Array) -> Vector3:
	var c := core()
	return c.call("min_max", h) if c != null else TerraCodec.min_max(h)


## Байты float32 для текстуры высот: NaN → sentinel (на GPU «нет данных» — порог, а не isnan).
static func gpu_heights(h: PackedFloat32Array, sentinel: float) -> PackedByteArray:
	var c := core()
	if c != null:
		return c.call("gpu_heights", h, sentinel)
	var out := h.duplicate()
	for i in out.size():
		if is_nan(out[i]):
			out[i] = sentinel
	return out.to_byte_array()


## Первые (n−1)² отсчётов тайла как байты float32 (слот GPU), NaN → sentinel.
static func gpu_tile(h: PackedFloat32Array, n: int, sentinel: float) -> PackedByteArray:
	var c := core()
	if c != null:
		return c.call("gpu_tile", h, n, sentinel)
	var m := n - 1
	var out := PackedFloat32Array()
	out.resize(m * m)
	for j in m:
		for i in m:
			var v := h[j * n + i]
			out[j * m + i] = sentinel if is_nan(v) else v
	return out.to_byte_array()


## Родитель из 4 детей поверх прежнего родителя (где у детей пусто — прежнее значение).
static func downsample_merge(children: Array, n: int, parent: PackedFloat32Array) -> PackedFloat32Array:
	var c := core()
	if c != null:
		var a := []
		for ch in children:
			a.append(ch if ch != null else PackedFloat32Array())
		return c.call("downsample_merge", a, n, parent)
	var d := TerraCodec.downsample_heights(children, n)
	var out := parent.duplicate()
	for i in d.size():
		if not is_nan(d[i]):
			out[i] = d[i]
	return out


## Кисть по набору тайлов одного уровня (только C++, параллельно по тайлам). Возвращает [изменено отсчётов,
## PackedInt32Array индексов изменённых тайлов, их новые массивы...] или [] без terracore.
## locks — по тайлу PackedByteArray n×n отсчётов, закрытых для сглаживания (terracore 0.67+), или пусто.
static func brush_apply(tiles: Array, coords: PackedInt64Array, n: int, params: PackedFloat64Array,
		stamp: PackedFloat32Array, locks := []) -> Array:
	var c := core()
	if c == null:
		return []
	if locks.is_empty():
		return c.call("brush_apply", tiles, coords, n, params, stamp)
	return c.call("brush_apply", tiles, coords, n, params, stamp, locks)
