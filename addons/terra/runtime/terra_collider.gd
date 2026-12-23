@tool
class_name TerraCollider
extends Node
## TS2: коллизия рельефа (Jolt HeightMapShape3D) вокруг цели — тайлы уровня `level` (по умолчанию 0) в квадрате
## (2·radius+1)², из кэша мира (их туда кладёт TerraStreamer); нет тайла уровня — берётся самый подробный уровень
## выше с данными (DEM без подробного участка — тоже твёрдый). NaN — дыра (Jolt).
## Тела — StaticBody3D в группе сдвига начала (каждое сдвигается само; родитель — этот узел, он в нуле).
## Шаг уровня ≠ 1 м — равномерный масштаб тела (высоты делятся на шаг): Jolt его поддерживает.
## Изменённый тайл (tile_changed мира) пересобирается.

@export var target: Node3D = null
@export var radius := 1
@export var level := 0
@export var collision_layer := 1
@export var max_builds_per_frame := 2

var world: TerraWorld = null:
	set = set_world
var origin: TerraOrigin = null

var _bodies := {}          ## ключ ячейки (уровень level) → {"body": StaticBody3D, "src": ключ тайла-источника}
var built := 0
var cpu_us := 0


const HOLE := 3.4028234663852886e38    ## FLT_MAX — дыра в HeightMapShape3D (Jolt)


## Есть ли NaN (быстро: поиск тихого NaN 0x7FC00000 / 0xFFC00000 в байтах, иначе — перебор не нужен).
static func _has_nan(a: PackedFloat32Array) -> bool:
	var b := a.to_byte_array()
	var p1 := PackedByteArray([0, 0, 0xC0, 0x7F])
	var p2 := PackedByteArray([0, 0, 0xC0, 0xFF])
	return _find_bytes(b, p1) or _find_bytes(b, p2)


static func _find_bytes(b: PackedByteArray, p: PackedByteArray) -> bool:
	return b.hex_encode().find(p.hex_encode()) >= 0


func set_world(w: TerraWorld) -> void:
	if world != null and world.tile_changed.is_connected(_on_changed):
		world.tile_changed.disconnect(_on_changed)
	if world != null and world.holes_changed.is_connected(_on_holes):
		world.holes_changed.disconnect(_on_holes)
	clear()
	world = w
	if w != null:
		w.tile_changed.connect(_on_changed)
		w.holes_changed.connect(_on_holes)


func clear() -> void:
	for k in _bodies:
		(_bodies[k]["body"] as Node).queue_free()
	_bodies.clear()


func body_count() -> int:
	return _bodies.size()


func _process(_d: float) -> void:
	if world != null and target != null and is_instance_valid(target):
		update_now()


func update_now() -> void:
	var t0 := Time.get_ticks_usec()
	var p := target.global_position
	var wx := (origin.origin_x if origin else 0.0) + p.x
	var wz := (origin.origin_z if origin else 0.0) + p.z
	var c := world.tile_coord(level, wx, wz)
	var want := {}
	var builds := 0
	for dz in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var k := TerraWorld.make_key(level, c.x + dx, c.y + dz)
			want[k] = true
			var src := _source(c.x + dx, c.y + dz)
			var have = _bodies.get(k)
			if src == null:
				continue
			if have != null and have["src"] == src.key() and have["rev"] == src.get_instance_id() + src.heights.size():
				continue
			if builds >= max_builds_per_frame:
				continue
			_build(k, c.x + dx, c.y + dz, src)
			builds += 1
	for k in _bodies.keys():
		if not want.has(k):
			(_bodies[k]["body"] as Node).queue_free()
			_bodies.erase(k)
	cpu_us = Time.get_ticks_usec() - t0


## Тайл-источник для ячейки (level, x, z): сам тайл или самый подробный предок с данными (из кэша).
func _source(x: int, z: int) -> TerraTile:
	for lv in range(level, world.levels):
		var sh := lv - level
		var t := world.cached(lv, x >> sh, z >> sh)
		if t != null and t.has_data:
			return t
	return null


func _build(k: int, x: int, z: int, src: TerraTile) -> void:
	var n := world.n
	var sp := world.spacing_at(level)
	var data: PackedFloat32Array
	if src.level == level:
		data = src.heights
	else:
		# вырезать и интерполировать из грубого тайла-предка (билинейно)
		data = PackedFloat32Array()
		data.resize(n * n)
		var sh := src.level - level
		var f := float(1 << sh)
		var bx := float((x - ((x >> sh) << sh)) * (n - 1)) / f
		var bz := float((z - ((z >> sh) << sh)) * (n - 1)) / f
		for j in n:
			for i in n:
				data[j * n + i] = src.sample(bx + i / f, bz + j / f)
	var hs := data
	if sp != 1.0:
		hs = data.duplicate()
		for i in hs.size():
			hs[i] = hs[i] / sp
	# дыры: NaN → FLT_MAX — так дыру задаёт сам Jolt (jolt_height_map_shape_3d.cpp переводит NaN в FLT_MAX, но с NaN
	# в карте физика каждый кадр сыплет «Vector3 cannot be normalized» — на ПК 21.12 тест дыры из-за вывода шёл > 120 с)
	if _has_nan(hs):
		if sp == 1.0:
			hs = data.duplicate()     # data — тайл мира (упакованные массивы передаются по ссылке)
		for i in hs.size():
			if is_nan(hs[i]):
				hs[i] = HOLE
	# V3: дыры кусков объёма (там сталкивается сетка куска)
	var hm: PackedByteArray = world.holes.get(src.key(), PackedByteArray()) if src.level == 0 and level == 0 else PackedByteArray()
	if hm.size() == hs.size():
		if hs == data and sp == 1.0:
			hs = data.duplicate()
		for i in hs.size():
			if hm[i] != 0:
				hs[i] = HOLE
	var shape := HeightMapShape3D.new()
	shape.map_width = n
	shape.map_depth = n
	shape.map_data = hs
	var body: StaticBody3D
	var have = _bodies.get(k)
	if have != null:
		body = have["body"]
		for ch in body.get_children():
			ch.queue_free()
	else:
		body = StaticBody3D.new()
		body.name = "Col_%d_%d" % [x, z]
		body.collision_layer = collision_layer
		body.add_to_group(TerraOrigin.GROUP)
		add_child(body)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	# HeightMapShape3D центрирован: отсчёт (0,0) — в (−(n−1)/2, ·, −(n−1)/2)
	var half := (n - 1) * 0.5 * sp
	var ox := origin.origin_x if origin else 0.0
	var oy := origin.origin_y if origin else 0.0
	var oz := origin.origin_z if origin else 0.0
	body.global_transform = Transform3D(Basis().scaled(Vector3(sp, sp, sp)),
		Vector3(world.tile_origin_x(level, x) + half - ox, -oy, world.tile_origin_x(level, z) + half - oz))
	_bodies[k] = {"body": body, "src": src.key(), "rev": src.get_instance_id() + src.heights.size()}
	built += 1


## V3: дыры кусков объёма в тайле уровня 0 — пересобрать ячейку.
func _on_holes(key: int) -> void:
	for k in _bodies:
		if _bodies[k]["src"] == key:
			_bodies[k]["rev"] = -1


func _on_changed(t: TerraTile) -> void:
	# пересобрать ячейки, которые брали высоты из этого тайла
	for k in _bodies:
		if _bodies[k]["src"] == t.key():
			_bodies[k]["rev"] = -1
