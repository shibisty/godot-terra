@tool
@icon("res://addons/terra/icon_terrain.svg")
class_name TerraArea
extends Node3D
## Раздел 22: область рельефа — контур пером (кривые Безье, как в Photoshop), дочерний узел TerraTerrain.
## Одновременно (1) маска для правил: зона / влажность / каменистость внутри контура с мягким краем — правила
## пересчитываются сами при правке контура или переносе узла; (2) кусок рельефа: поднять, выровнять, сгладить,
## размыть эрозией, захватить и перенести / скопировать с новым положением, поворотом и масштабом (стандартный
## гизмо Godot: W/E/R). Масштаб Y — масштаб высот куска, наклон узла — наклон куска.
##
## Контур — в локальных XZ узла: anchors (точки), handles_in / handles_out (смещения ручек от точки; ноль —
## угол). Перо: панель Terra → «Области» → «Перо» (клик — точка, тянуть — ручки, клик в первую — замкнуть).

signal area_changed

enum Kind { SELECTION, ZONE, WET, ROCK }
const KIND_NAMES := ["Только выделение", "Зона", "Влажность", "Каменистость"]

@export var anchors := PackedVector2Array():
	set(v):
		anchors = v
		_changed()
@export var handles_in := PackedVector2Array():
	set(v):
		handles_in = v
		_changed()
@export var handles_out := PackedVector2Array():
	set(v):
		handles_out = v
		_changed()
@export var closed := true:
	set(v):
		closed = v
		_changed()
@export_group("Правило")
## Что область делает с правилами поверхностей (выделение — ничего, только для операций с рельефом).
@export_enum("Только выделение", "Зона", "Влажность", "Каменистость") var kind := 0:
	set(v):
		kind = v
		_changed()
## Зона (id из набора зон рельефа) — для «Зона».
@export var zone_id := "":
	set(v):
		zone_id = v
		_changed()
## Сила 0..1: зона — доля подтягивания балла к максимуму; влажность / каменистость — множитель value.
@export_range(0.0, 1.0, 0.01) var strength := 1.0:
	set(v):
		strength = v
		_changed()
## Мягкий край, м (вес растёт от 0 на контуре до 1 на этой глубине внутрь).
@export_range(0.0, 1000.0, 0.5, "or_greater") var feather := 10.0:
	set(v):
		feather = v
		_changed()
## Влажность / каменистость: −1 (суше / мягче) … +1 (мокрее / каменистее).
@export_range(-1.0, 1.0, 0.01) var value := 1.0:
	set(v):
		value = v
		_changed()
## Зона: подавить остальные зоны внутри (иначе — только подтянуть свою, природные переходы остаются).
@export var exclusive := false:
	set(v):
		exclusive = v
		_changed()
@export_group("Рельеф")
## Уровень пирамиды, на котором правят операции с рельефом (0 — подробно).
@export_range(0, 12) var edit_level := 0
## Захваченный кусок рельефа (операции «Захватить» / «Перенести сюда» / «Вставить копию»; только на время
## сеанса редактора — в сцену не сохраняется, слишком велик).
var clip := {}

var _emit_queued := false


func _ready() -> void:
	set_notify_transform(true)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED:
		_changed()


func _enter_tree() -> void:
	var t := terrain()
	if t != null:
		t.areas_dirty = true


func _exit_tree() -> void:
	var t := terrain()
	if t != null:
		t.areas_dirty = true


func _changed() -> void:
	update_gizmos()
	var t := terrain() if is_inside_tree() else null
	if t != null:
		t.areas_dirty = true
	if _emit_queued or not is_inside_tree():
		return
	_emit_queued = true
	(func() -> void:
		_emit_queued = false
		area_changed.emit()).call_deferred()


## Рельеф, к которому относится область (ближайший предок TerraTerrain).
func terrain() -> TerraTerrain:
	var n := get_parent()
	while n != null:
		if n is TerraTerrain:
			return n
		n = n.get_parent()
	return null


func point_count() -> int:
	return anchors.size()


func handle_in(i: int) -> Vector2:
	return handles_in[i] if i < handles_in.size() else Vector2.ZERO


func handle_out(i: int) -> Vector2:
	return handles_out[i] if i < handles_out.size() else Vector2.ZERO


## Добавить точку (локальные XZ) с симметричными ручками out (in = −out).
func add_point(p: Vector2, out := Vector2.ZERO) -> void:
	var a := anchors.duplicate()
	var hi := _sized(handles_in, a.size())
	var ho := _sized(handles_out, a.size())
	a.append(p)
	hi.append(-out)
	ho.append(out)
	handles_in = hi
	handles_out = ho
	anchors = a


func set_point_handles(i: int, out: Vector2, in_h: Variant = null) -> void:
	var hi := _sized(handles_in, anchors.size())
	var ho := _sized(handles_out, anchors.size())
	ho[i] = out
	hi[i] = -out if in_h == null else in_h
	handles_in = hi
	handles_out = ho


func remove_last_point() -> void:
	if anchors.is_empty():
		return
	var n := anchors.size() - 1
	var a := anchors.duplicate()
	a.resize(n)
	var hi := _sized(handles_in, n + 1)
	var ho := _sized(handles_out, n + 1)
	hi.resize(n)
	ho.resize(n)
	handles_in = hi
	handles_out = ho
	anchors = a


static func _sized(a: PackedVector2Array, n: int) -> PackedVector2Array:
	var o := a.duplicate()
	if o.size() < n:
		var k := o.size()
		o.resize(n)
		for i in range(k, n):
			o[i] = Vector2.ZERO
	elif o.size() > n:
		o.resize(n)
	return o


## Контур ломаной в локальных XZ (кривые Безье разбиты так, чтобы отклонение было меньше tol м).
func outline(tol := 0.5) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := anchors.size()
	if n == 0:
		return out
	var segs := n if closed else n - 1
	out.append(anchors[0])
	for s in segs:
		var i0 := s
		var i1 := (s + 1) % n
		var p0 := anchors[i0]
		var p3 := anchors[i1]
		var p1 := p0 + handle_out(i0)
		var p2 := p3 + handle_in(i1)
		if handle_out(i0) == Vector2.ZERO and handle_in(i1) == Vector2.ZERO:
			if not (closed and i1 == 0):
				out.append(p3)
			continue
		# число частей по длине ломаной управляющих точек
		var L := p0.distance_to(p1) + p1.distance_to(p2) + p2.distance_to(p3)
		var k := clampi(int(ceil(sqrt(L / maxf(tol, 0.01)) * 2.0)), 2, 256)
		for q in range(1, k + 1):
			if q == k and closed and i1 == 0:
				break
			var t := float(q) / k
			var u := 1.0 - t
			out.append(p0 * (u * u * u) + p1 * (3.0 * u * u * t) + p2 * (3.0 * u * t * t) + p3 * (t * t * t))
	return out


## Преобразование узла в мировых координатах рельефа (сцена + плавающее начало).
func world_transform() -> Transform3D:
	var tr := global_transform if is_inside_tree() else transform
	var t := terrain()
	if t != null and t.origin != null:
		tr.origin += Vector3(t.origin.origin_x, t.origin.origin_y, t.origin.origin_z)
	return tr


## Контур в мировых XZ (м). Наклон узла учтён проекцией (точки контура — при локальной высоте 0).
func world_polygon(tol := 0.5) -> PackedVector2Array:
	var tr := world_transform()
	var out := PackedVector2Array()
	for p in outline(tol):
		var w := tr * Vector3(p.x, 0.0, p.y)
		out.append(Vector2(w.x, w.z))
	return out


## Мировой прямоугольник контура (x0, z0, x1, z1) или пусто.
func world_rect(margin := 0.0) -> Rect2:
	var poly := world_polygon(2.0)
	if poly.is_empty():
		return Rect2()
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	return r.grow(margin)


func is_valid_shape() -> bool:
	return anchors.size() >= 3 and closed


## Для правил: словарь (TerraZoneSet.pack) или пусто, если область ничего не меняет.
func rule_dict(zone_set) -> Dictionary:   ## zone_set: TerraZoneSet (зоны — с материалами, T5) или null
	if kind == Kind.SELECTION or not is_valid_shape() or not visible:
		return {}
	var zi := -1
	if kind == Kind.ZONE:
		if zone_set == null:
			return {}
		zi = zone_set.index_of(zone_id)
		if zi < 0:
			return {}
	var poly := world_polygon(maxf(0.25, feather * 0.1))
	var flat := PackedFloat64Array()
	for p in poly:
		flat.append(p.x)
		flat.append(p.y)
	return {"kind": kind - 1, "zone": zi, "strength": strength, "feather": feather, "value": value,
		"exclusive": exclusive, "poly": flat}
