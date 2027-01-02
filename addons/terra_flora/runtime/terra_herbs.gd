@tool
class_name TerraHerbs
extends Node3D
## Куртина травы или цветов: порода, участок, густота. Пучки — несколько готовых сеток (VARIANTS) в трёх уровнях
## детализации, расставленные клетками CELL через MultiMesh: тысячи стеблей — десятки отрисовок. Время года, погода и
## ветер — у мира (TerraFloraHub); цвет и состояния — у проекта материала, как у деревьев (TerraTree).
## Корни садятся на рельеф TerraTerrain, если он есть в сцене, иначе — на плоскость узла. Размер участка 0 — один пучок.

signal built

const VARIANTS := 3
## Клетка — одна коробка отсечения и своя дальность уровней. Сторона — от высоты травы (CELL высот, в пределах
## CELL_M, м) и во столько раз больше на уровнях 0…2: вблизи клетка крупнее дальности уровня рисовала бы подробные
## пучки там, где их уже сменили простые.
const CELL := 3.3
const CELL_M := Vector2(1.5, 8.0)
const CELL_LOD := [1, 2, 6]
## Размер пучка на экране, пикселей, ниже которого — следующий уровень; ниже последнего — не рисуется.
const LOD_PIXELS := Vector3(170.0, 60.0, 9.0)
const MAX_PLANTS := 60000
const LOW := 0.45                       ## ниже этого, м, пучок считается таким: низкий ковёр видно листьями, а не ростом

@export_enum("grass_meadow") var species := "grass_meadow":
	set(v):
		species = v
		_queue()
## Стороны участка, м: эллипс с неровным краем.
@export var size := Vector2(6.0, 6.0):
	set(v):
		size = v.max(Vector2.ZERO)
		_place()
## Пучков на квадратный метр; 0 — сколько нужно, чтобы порода сомкнулась.
@export_range(0.0, 40.0, 0.1) var density := 0.0:
	set(v):
		density = v
		_place()
## 0 — росток, 1 — взрослое.
@export_range(0.0, 1.0, 0.01) var age := 0.85:
	set(v):
		age = v
		_queue()
@export_range(0.0, 1.0, 0.01) var health := 1.0:
	set(v):
		health = v
		_queue()
@export var seed := 1:
	set(v):
		seed = v
		_queue()
## Круче этого, градусов, не растёт.
@export_range(5.0, 90.0, 1.0) var max_slope := 50.0:
	set(v):
		max_slope = v
		_place()
@export_group("Материалы")
## Проект из редактора материалов вместо породного: имя из библиотеки или пакета, либо путь.
@export var leaf_material := "":
	set(v):
		leaf_material = v
		_queue()
@export var stem_material := "":
	set(v):
		stem_material = v
		_queue()
@export_group("Детализация")
@export_range(0.3, 4.0, 0.05) var lod_scale := 1.0:
	set(v):
		lod_scale = v
		_queue()
## −1 — по размеру на экране, 0…2 — всегда этот уровень.
@export_range(-1, 2) var force_lod := -1:
	set(v):
		force_lod = v
		_queue()

var stats := {}                         ## height, radius, plants, tris: треугольников в пучке по уровням
var problem := ""

static var _shared := {}                ## ключ → WeakRef(Built)

var _built: Built
var _cells: Array = []                  ## [MultiMeshInstance3D, уровень (−1 — тень), полразмера клетки]
var _dirty := false
var _unplaced := false
var _task := -1
var _result: Array = []
var _task_key := ""
var _vk := 0.0
var _check := 0.0


class Built:
	extends RefCounted
	var meshes: Array = []              ## вариант → [сетка уровня 0…2]
	var height := 0.0
	var radius := 0.0
	var tris := PackedInt32Array([0, 0, 0])


func _validate_property(p: Dictionary) -> void:
	if p["name"] == "species":
		p["hint_string"] = ",".join(TerraFloraLab.names(true))
	elif p["name"] in ["leaf_material", "stem_material"]:
		p["hint"] = PROPERTY_HINT_ENUM_SUGGESTION
		p["hint_string"] = ",".join(TerraFloraProjects.names())


func _enter_tree() -> void:
	TerraFloraHub.shared().enter()
	_queue()


func _exit_tree() -> void:
	_wait_task()
	TerraFloraHub.shared().leave()


func _queue() -> void:
	if _dirty or not is_inside_tree():
		return
	_dirty = true
	_start.call_deferred()


func building() -> bool:
	return _dirty or _task >= 0 or _unplaced


func _start() -> void:
	if not _dirty or not is_inside_tree() or _task >= 0:
		return
	_dirty = false
	var key := str([species, snappedf(age, 0.001), snappedf(health, 0.001), seed, leaf_material, stem_material, lod_scale, force_lod])
	var w: WeakRef = _shared.get(key)
	if w != null and w.get_ref() != null:
		_built = w.get_ref()
		_place()
		return
	var sp := TerraFloraLab.spec(species)
	problem = ""
	if not TerraFloraLab.available():
		problem = "нет генератора растений: соберите библиотеку (particles_native.bat)"
	elif sp.is_empty() or not TerraFloraLab.is_herb(sp):
		problem = "нет травы «%s»" % species
	if problem != "":
		push_warning("TerraHerbs: " + problem)
		return
	_task_key = key
	_result = []
	var out := _result
	var a := age
	var h := health
	var sd := seed
	_task = WorkerThreadPool.add_task(func() -> void: _generate(sp, a, h, sd, out), false, "Terra: трава")


static func _generate(sp: Dictionary, a: float, h: float, sd: int, out: Array) -> void:
	for v in VARIANTS:
		var raws := []
		for lod in 3:
			raws.append(TerraFloraLab.generate_raw(sp, a, h, sd * 31 + v, lod))
		out.append(raws)
	TerraFloraLab.prewarm_textures(sp, out[0][0])


func _wait_task() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


## Дождаться сборки (тесты, запекание сцен).
func build_now() -> void:
	for i in 2:
		_start()
		_finish()
	_spread()


func _finish() -> void:
	if _task < 0:
		return
	_wait_task()
	if _dirty:
		_start.call_deferred()
		return
	var sp := TerraFloraLab.spec(species)
	var b := Built.new()
	var mats := []                       # материал один на уровень: варианты отличаются только сеткой
	for lod in 3:
		var raw: Dictionary = _result[0][lod]
		if raw.is_empty():
			problem = "генератор не построил траву"
			push_warning("TerraHerbs: " + problem)
			return
		mats.append(TerraTree.materials(sp, raw, lod, {"age": age, "vitality": health, "death": 0, "seed": seed, "moss": 0.0,
			"bark": stem_material, "leaf": leaf_material}))
	for v in VARIANTS:
		var ms := []
		for lod in 3:
			var raw: Dictionary = _result[v][lod]
			ms.append(TerraFloraLab.build_mesh(raw, mats[lod]))
			TerraTree.share_lod(ms[lod])
			if v == 0:
				for s: String in TerraFloraLab.SURFACES:
					b.tris[lod] += (raw.get(s, {}).get("idx", PackedInt32Array()) as PackedInt32Array).size() / 3
		b.meshes.append(ms)
		b.height = maxf(b.height, float(_result[v][0]["stats"]["height"]))
		b.radius = maxf(b.radius, float(_result[v][0]["stats"]["crown_radius"]))
	_result = []
	_shared[_task_key] = weakref(b)
	_built = b
	_place()


func height() -> float:
	return float(stats.get("height", 0.0))


## Пересадить: рельеф под куртиной изменился или узел передвинули.
func replant() -> void:
	_place()


func _place() -> void:
	if _built == null or _unplaced or not is_inside_tree():
		return
	_unplaced = true
	_spread.call_deferred()


func _spread() -> void:
	if not _unplaced or not is_inside_tree():
		return
	_unplaced = false
	for c: Array in _cells:
		(c[0] as Node).free()
	_cells.clear()
	var at := places()
	var side := clampf(maxf(LOW, _built.height) * CELL, CELL_M.x, CELL_M.y)
	for lod in 3:
		var by_cell := {}
		for t: Transform3D in at:
			# вариант — у мелкой клетки: на всех уровнях пучок тот же, а отрисовок вблизи втрое меньше
			var c := Vector2i(floori(t.origin.x / side), floori(t.origin.z / side))
			var q := int(CELL_LOD[lod])
			var k := Vector3i(floori(float(c.x) / q), floori(float(c.y) / q), posmod(hash(c), VARIANTS))
			if not by_cell.has(k):
				by_cell[k] = []
			by_cell[k].append(t)
		for k: Vector3i in by_cell:
			var xf: Array = by_cell[k]
			var box := AABB((xf[0] as Transform3D).origin, Vector3.ZERO)
			for t: Transform3D in xf:
				box = box.expand(t.origin)
			var half := box.size.length() * 0.5
			_cells.append([_patch(_built.meshes[k.z][lod], xf), lod, half])
			if lod == 1:
				# тень уровней 0 и 1 — от простой сетки: травинка в карте теней мельче её точки. Дальше тени нет
				var sh := _patch(_built.meshes[k.z][2], xf)
				sh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
				_cells.append([sh, -1, half])
	stats = {"height": _built.height, "radius": _built.radius, "plants": at.size(), "tris": _built.tris, "cells": _cells.size()}
	_vk = 0.0
	_ranges()
	built.emit()


func _patch(mesh: Mesh, xf: Array) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xf.size()
	for i in xf.size():
		mm.set_instance_transform(i, xf[i])
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.extra_cull_margin = _built.height * 0.5
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi, false, Node.INTERNAL_MODE_BACK)
	return mi


## Где стоят пучки, в осях узла: клетки со случайным сдвигом — без проплешин и без сетки, к краю участка реже.
func places() -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	if size.x < 0.05 or size.y < 0.05:
		_plant(out, 0.0, 0.0, rng)
		return out
	var d := density if density > 0.0 else natural_density()
	d = minf(d, MAX_PLANTS / maxf(0.01, size.x * size.y))
	var step := 1.0 / sqrt(d)
	var nx := maxi(1, ceili(size.x / step))
	var nz := maxi(1, ceili(size.y / step))
	for iz in nz:
		for ix in nx:
			var x := (ix + rng.randf()) / nx - 0.5
			var z := (iz + rng.randf()) / nz - 0.5
			var q := rng.randf()
			var rim := 0.5 * (0.86 + 0.1 * sin(atan2(z, x) * 3.0 + seed) + 0.04 * sin(atan2(z, x) * 7.0 + seed * 2.3))
			var r := Vector2(x, z).length() / rim
			if r + (q - 0.5) * 0.3 < 1.0:
				_plant(out, x * size.x, z * size.y, rng)
	return out


## Пучков на метр, при которых порода смыкается: пучок накрывает круг с радиусом от основания до кончиков листьев.
func natural_density() -> float:
	var hb: Dictionary = TerraFloraLab.spec(species).get("herb", {})
	var r := maxf(0.04, lerpf(float(hb.get("spread", 0.05)), maxf(_built.radius if _built != null else 0.2, 0.04), 0.4))
	return clampf(1.6 / (PI * r * r), 0.3, 14.0)


func _plant(out: Array[Transform3D], x: float, z: float, rng: RandomNumberGenerator) -> void:
	var turn := rng.randf() * TAU
	var k := rng.randf_range(0.8, 1.2)
	var y := 0.0
	var up := Vector3.UP
	var tr := get_tree().get_first_node_in_group(TerraFloraHub.TERRAIN_GROUP) if is_inside_tree() else null
	if tr != null and tr.has_method(&"height_local"):
		var w := global_transform * Vector3(x, 0.0, z)
		var h := float(tr.call(&"height_local", w.x, w.z, 0, -1, true))
		if not is_nan(h):
			var hx := float(tr.call(&"height_local", w.x + 0.5, w.z, 0, -1, true))
			var hz := float(tr.call(&"height_local", w.x, w.z + 0.5, 0, -1, true))
			var n := Vector3(h - hx, 0.5, h - hz).normalized()
			if n.y < cos(deg_to_rad(max_slope)):
				return
			y = to_local(Vector3(w.x, h, w.z)).y
			up = (global_basis.inverse() * n).normalized().lerp(Vector3.UP, 0.6).normalized()     # стебли тянутся вверх и на склоне
	var b := Basis(Quaternion(Vector3.UP, up)) * Basis(Vector3.UP, turn)
	out.append(Transform3D(b.scaled(Vector3.ONE * k), Vector3(x, y, z)))


func _process(dt: float) -> void:
	if _task >= 0:
		if WorkerThreadPool.is_task_completed(_task):
			_finish()
		return
	_check -= dt
	if _check <= 0.0:
		_check = TerraTree.CHECK
		if absf(TerraTree.view_k(self) / maxf(_vk, 1e-3) - 1.0) > 0.03:
			_ranges()


func _ranges() -> void:
	if _built == null or not is_inside_tree():
		return
	_vk = TerraTree.view_k(self)
	var H := maxf(LOW, maxf(_built.height, _built.radius))
	var px := LOD_PIXELS / lod_scale
	for lod in 3:
		for ms: Array in _built.meshes:
			TerraTree.span_mesh(ms[lod], TerraTree.edge(H, _vk, px, lod - 1), TerraTree.edge(H, _vk, px, lod), force_lod >= 0)
	for c: Array in _cells:
		var lod: int = c[1]
		(c[0] as Node3D).visible = force_lod < 0 or lod < 0 or lod == force_lod
		TerraTree.cull(c[0], TerraTree.edge(H, _vk, px, lod - 1), TerraTree.edge(H, _vk, px, 1 if lod < 0 else lod), H, c[2], force_lod >= 0)
