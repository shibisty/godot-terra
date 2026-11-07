@tool
@icon("res://addons/terra/icon_terrain.svg")
class_name TerraPlantZone
extends Node3D
## FL: зона растительности — узел внутри TerraForest. Окраска (клетки 2 м) хранится в осях самой зоны, поэтому
## зону можно выделить (в дереве сцены, кнопкой панели или кликом во вьюпорте) и обычным гизмо двигать (W),
## поворачивать вокруг вертикали (E) и растягивать по X / Z (R) — деревья едут вместе с ней, после отпускания
## раскладываются заново (рельеф, дороги, соседние зоны). Наклон и высота узла не учитываются.
## Порядок узлов — приоритет: зона ниже в дереве сцены перекрывает зоны выше.
## data — состав и разброс (как TerraForest.default_zone): name, color, species [{id, p}], min_dist, max_dist,
## age [от, до], vitality [от, до], dead, death [сухое, сгоревшее, трухлявое], mutation, variants, seed,
## collision, conform, road_margin.

const CELL := 2.0
const CHUNK := 32

@export var data: Dictionary = {}:
	set(v):
		data = v
		if is_inside_tree():
			var f := forest()
			if f != null:
				f._zone_params(self)
			update_overlay()
## Окраска: "cx,cz" → PackedByteArray CHUNK×CHUNK (1 — занято), в осях зоны.
@export var raster: Dictionary = {}:
	set(v):
		raster = v
		_bounds_ok = false
		if is_inside_tree():
			var f := forest()
			if f != null:
				f._zone_params(self)
			update_overlay()

## F4: правки скелета отдельных деревьев зоны (инструмент «Скелет»): ключ дерева ("x,z" в осях раскладки, см) →
## TerraPlant.bend_edits. Дерево с ключом строится отдельно (не пачкой), со своими правками.
@export var tree_edits: Dictionary = {}

## Подсветка выделенной зоны (видна и при выключенном «Показать зоны»).
var highlight := false:
	set(v):
		if highlight != v:
			highlight = v
			update_overlay()
			update_gizmos()

var _bounds_ok := false
var _bl := Rect2()           ## границы окраски в осях зоны (м)
var _xf := Transform3D()     ## оси зоны → оси леса (поворот вокруг Y, растяжение X / Z, сдвиг)
var _ixf := Transform3D()
var _bf := Rect2()           ## границы в осях леса
var _decal: Decal
var _tex: ImageTexture
var _ov_t := -1.0            ## > 0 — перерисовать подсветку через столько секунд


func _enter_tree() -> void:
	set_notify_local_transform(true)
	_sync_xf()
	var f := forest()
	if f != null:
		f._zone_entered(self)
	update_overlay()


func _exit_tree() -> void:
	var f := forest()
	if f != null:
		f._zone_exited(self)


func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		_sync_xf()
		var f := forest()
		if f != null:
			f._zone_moved(self)


func _process(dt: float) -> void:
	if _ov_t < 0.0:
		set_process(false)
		return
	_ov_t -= dt
	if _ov_t <= 0.0:
		_ov_t = -1.0
		update_overlay()


func forest() -> TerraForest:
	return get_parent() as TerraForest


func zone_name() -> String:
	return str(data.get("name", name))


func color() -> Color:
	return data.get("color", Color(0.3, 0.8, 0.4))


## Параметр зоны (с умолчанием TerraForest.default_zone).
func param(key: String) -> Variant:
	if data.has(key):
		return data[key]
	return TerraForest.default_zone(0).get(key)


static func ckey(cx: int, cz: int) -> String:
	return "%d,%d" % [cx, cz]


static func kparse(k: String) -> Vector2i:
	var a := k.split(",")
	return Vector2i(int(a[0]), int(a[1]))


func scale2() -> Vector2:
	return Vector2(maxf(0.01, absf(scale.x)), maxf(0.01, absf(scale.z)))


## Оси раскладки деревьев (поворот и сдвиг, без растяжения: расстояния между деревьями — в метрах).
func frame() -> Transform3D:
	return Transform3D(Basis(Vector3.UP, rotation.y), Vector3(position.x, 0.0, position.z))


func _sync_xf() -> void:
	var s := scale2()
	_xf = Transform3D(Basis(Vector3.UP, rotation.y) * Basis.from_scale(Vector3(s.x, 1.0, s.y)),
		Vector3(position.x, 0.0, position.z))
	_ixf = _xf.affine_inverse()
	_bf = _rect_xf(_xf, bounds_local())


static func _rect_xf(xf: Transform3D, r: Rect2) -> Rect2:
	var out := Rect2()
	var first := true
	for c in [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]:
		var p := xf * Vector3(c.x, 0.0, c.y)
		if first:
			out = Rect2(Vector2(p.x, p.z), Vector2.ZERO)
			first = false
		else:
			out = out.expand(Vector2(p.x, p.z))
	return out


## Границы окраски в осях зоны (по кускам, м).
func bounds_local() -> Rect2:
	if _bounds_ok:
		return _bl
	_bounds_ok = true
	if raster.is_empty():
		_bl = Rect2()
		_bf = Rect2()
		return _bl
	var lo := Vector2i(1 << 30, 1 << 30)
	var hi := -lo
	for k in raster:
		var c := kparse(k)
		lo = Vector2i(mini(lo.x, c.x), mini(lo.y, c.y))
		hi = Vector2i(maxi(hi.x, c.x), maxi(hi.y, c.y))
	var m := CELL * CHUNK
	_bl = Rect2(Vector2(lo) * m, Vector2(hi - lo + Vector2i.ONE) * m)
	_bf = _rect_xf(_xf, _bl)
	return _bl


## Границы в осях леса.
func bounds_forest() -> Rect2:
	if not _bounds_ok:
		_sync_xf()
	return _bf


## Границы в осях раскладки (frame).
func bounds_frame() -> Rect2:
	var bl := bounds_local()
	var s := scale2()
	return Rect2(bl.position * s, bl.size * s)


func is_empty() -> bool:
	return raster.is_empty()


func covered_local(lx: float, lz: float) -> bool:
	var gx := floori(lx / CELL)
	var gz := floori(lz / CELL)
	var k := ckey(floori(float(gx) / CHUNK), floori(float(gz) / CHUNK))
	var a = raster.get(k)
	if a == null:
		return false
	return (a as PackedByteArray)[posmod(gz, CHUNK) * CHUNK + posmod(gx, CHUNK)] != 0


## Занята ли точка (оси леса).
func covers(fx: float, fz: float) -> bool:
	if raster.is_empty() or not bounds_forest().grow(0.01).has_point(Vector2(fx, fz)):
		return false
	var l := _ixf * Vector3(fx, 0.0, fz)
	return covered_local(l.x, l.z)


## Занята ли точка осей раскладки (frame).
func covers_frame(u: float, v: float) -> bool:
	var s := scale2()
	return covered_local(u / s.x, v / s.y)


## Мазок в осях леса: круг (fx, fz, r) — занять (on) или освободить. before — снимок «до» изменённых кусков
## (только тех, которых в нём ещё нет; null — куска не было). Возвращает true, если что-то изменилось.
func paint(fx: float, fz: float, r: float, on: bool, before: Dictionary = {}) -> bool:
	var c := _ixf * Vector3(fx, 0.0, fz)
	var s := scale2()
	var rx := r / s.x
	var rz := r / s.y
	var v := 1 if on else 0
	var changed := false
	for gz in range(floori((c.z - rz) / CELL), floori((c.z + rz) / CELL) + 1):
		for gx in range(floori((c.x - rx) / CELL), floori((c.x + rx) / CELL) + 1):
			var dx := ((gx + 0.5) * CELL - c.x) * s.x
			var dz := ((gz + 0.5) * CELL - c.z) * s.y
			if dx * dx + dz * dz > r * r:
				continue
			var k := ckey(floori(float(gx) / CHUNK), floori(float(gz) / CHUNK))
			if not raster.has(k):
				if v == 0:
					continue
				if not before.has(k):
					before[k] = null
				var na := PackedByteArray()
				na.resize(CHUNK * CHUNK)
				raster[k] = na
				_bounds_ok = false
			elif not before.has(k):
				before[k] = (raster[k] as PackedByteArray).duplicate()
			var a: PackedByteArray = raster[k]
			var i := posmod(gz, CHUNK) * CHUNK + posmod(gx, CHUNK)
			if a[i] != v:
				a[i] = v
				raster[k] = a
				changed = true
	if changed:
		if not _bounds_ok:
			_sync_xf()
		var f := forest()
		if f != null:
			f._zone_painted(self, fx, fz, r)
		_overlay_soon()
	return changed


## Снимок кусков окраски (для отмены): ключ → PackedByteArray или null.
func snapshot(keys: Array) -> Dictionary:
	var out := {}
	for k in keys:
		out[k] = (raster[k] as PackedByteArray).duplicate() if raster.has(k) else null
	return out


func apply_snapshot(snap: Dictionary) -> void:
	for k in snap:
		if snap[k] == null:
			raster.erase(k)
		else:
			raster[k] = (snap[k] as PackedByteArray).duplicate()
	_bounds_ok = false
	_sync_xf()
	var f := forest()
	if f != null:
		f._zone_params(self)
	update_overlay()


## Убрать пустые куски.
func compact() -> void:
	for k in raster.keys():
		var a: PackedByteArray = raster[k]
		if a.count(0) == a.size():
			raster.erase(k)
	_bounds_ok = false
	_sync_xf()


## Площадь окраски, м² (в осях леса).
func area_m2() -> float:
	var n := 0
	for k in raster:
		n += CHUNK * CHUNK - (raster[k] as PackedByteArray).count(0)
	var s := scale2()
	return n * CELL * CELL * s.x * s.y


# ---------------- подсветка (декаль по рельефу: едет и поворачивается с узлом) ----------------

func _overlay_soon() -> void:
	if _ov_t < 0.0:
		_ov_t = 0.12
		set_process(true)


func update_overlay() -> void:
	if not is_inside_tree():
		return
	var f := forest()
	update_gizmos()
	var on := f != null and (f.show_zones or highlight) and not raster.is_empty()
	if not on:
		if _decal != null:
			_decal.visible = false
		return
	var bl := bounds_local()
	var c0 := Vector2i(roundi(bl.position.x / (CELL * CHUNK)), roundi(bl.position.y / (CELL * CHUNK)))
	var nw := roundi(bl.size.x / CELL)
	var nh := roundi(bl.size.y / CELL)
	var img := Image.create(nw, nh, false, Image.FORMAT_LA8)
	var bytes := PackedByteArray()
	bytes.resize(nw * nh * 2)
	for k in raster:
		var c := kparse(k) - c0
		var a: PackedByteArray = raster[k]
		for j in CHUNK:
			var row := ((c.y * CHUNK + j) * nw + c.x * CHUNK) * 2
			for i in CHUNK:
				if a[j * CHUNK + i] != 0:
					bytes[row + i * 2] = 255
					bytes[row + i * 2 + 1] = 255
	# край зоны — ярче заливки (контур читается и на пёстром рельефе)
	if nw * nh <= 120000:
		for y in nh:
			var row := y * nw
			for x in nw:
				var o := (row + x) * 2
				if bytes[o + 1] == 0:
					continue
				var edge := x == 0 or y == 0 or x == nw - 1 or y == nh - 1 or bytes[o - 1] == 0 or bytes[o + 3] == 0 \
					or bytes[o - nw * 2 + 1] == 0 or bytes[o + nw * 2 + 1] == 0
				if not edge:
					bytes[o + 1] = 120
	img.set_data(nw, nh, false, Image.FORMAT_LA8, bytes)
	if _decal == null:
		_decal = Decal.new()
		_decal.name = "overlay"
		_decal.normal_fade = 0.35
		_decal.upper_fade = 0.0
		_decal.lower_fade = 0.0
		add_child(_decal, false, Node.INTERNAL_MODE_BACK)
	if _tex == null or _tex.get_width() != nw or _tex.get_height() != nh:
		_tex = ImageTexture.create_from_image(img)
	else:
		_tex.update(img)
	_decal.texture_albedo = _tex
	var col := color()
	col.a = 0.85 if highlight else 0.55
	_decal.modulate = col
	_decal.albedo_mix = 1.0
	_decal.size = Vector3(bl.size.x, 6000.0, bl.size.y)
	_decal.position = Vector3(bl.get_center().x, -position.y / maxf(0.01, scale.y), bl.get_center().y)
	_decal.visible = true
