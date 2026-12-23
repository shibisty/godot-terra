@tool
@icon("res://addons/terra/icon_terrain.svg")
class_name TerraVolumeCutter
extends Node3D
## V3: фигура объёма — шар, цилиндр или конус в сцене (потомок TerraTerrain), видна полупрозрачной. Её двигают и
## поворачивают обычным гизмо Godot (W — по оси-направляющей, E — поворот); в редакторе всё, через что фигура прошла,
## вырезается (копать) или насыпается — по её граням, а не от камеры. Ведёт плагин (`TerraVolumeEdit`): сдвиг за
## кадр — проход фигуры от прежнего положения к новому (отпечатки с шагом ≤ трети меньшего размера), одно действие
## отмены — на непрерывное движение (пауза 0.6 с). Ось цилиндра и конуса — локальная −Z узла (вперёд), длина `length`,
## центр — в узле; у конуса `radius` — сзади, `radius2` — спереди.

enum Shape { SPHERE, CYLINDER, CONE }
const SHAPE_NAMES := ["Шар", "Цилиндр", "Конус"]

@export_enum("Шар", "Цилиндр", "Конус") var shape := 1:
	set(v):
		shape = v
		_update_mesh()
@export_range(0.25, 200.0, 0.05, "or_greater") var radius := 2.5:
	set(v):
		radius = v
		_update_mesh()
## Конус: радиус спереди (вершина — 0).
@export_range(0.0, 200.0, 0.05, "or_greater") var radius2 := 0.5:
	set(v):
		radius2 = v
		_update_mesh()
## Цилиндр и конус: длина вдоль оси (−Z), м.
@export_range(0.25, 500.0, 0.05, "or_greater") var length := 4.0:
	set(v):
		length = v
		_update_mesh()
## Насыпать вместо «копать».
@export var add := false:
	set(v):
		add = v
		_update_mesh()
## Мягкость стыка с рельефом, м.
@export_range(0.0, 10.0, 0.05) var smooth := 0.4
## Неровность стенок, м (3D-шум).
@export_range(0.0, 5.0, 0.01) var rough := 0.05
## Резать при движении (выключено — фигуру можно переставить, ничего не трогая).
@export var carve := true
## Ось — по движению: при перетаскивании фигура сама разворачивается осью (−Z) туда, куда её ведут, — сечение прохода
## = круг фигуры (круглый тоннель), куда бы её ни тянули. Выключено — фигура едет как стоит (вбок — «плита» с ровным
## дном: так ведёт себя цилиндр, сдвинутый поперёк оси).
@export var follow_motion := true
@export_tool_button("Вырезать здесь") var _b_cut = func(): stamp_requested = true

static var all: Array = []               ## фигуры в дереве (плагин обходит)
var stamp_requested := false
var last_xform := Transform3D()           ## положение, до которого вырезано (плагин)
var have_last := false
var _mi: MeshInstance3D
static var _mat_dig: StandardMaterial3D = null
static var _mat_add: StandardMaterial3D = null


func _enter_tree() -> void:
	if not all.has(self):
		all.append(self)


func _exit_tree() -> void:
	all.erase(self)
	have_last = false


func _ready() -> void:
	_update_mesh()


## Рельеф, которому принадлежит фигура.
func terrain() -> Node:
	var p := get_parent()
	while p != null and not p.has_method(&"areas"):
		p = p.get_parent()
	return p


func _update_mesh() -> void:
	if not is_inside_tree():
		return
	if _mi == null:
		_mi = MeshInstance3D.new()
		_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_mi, false, Node.INTERNAL_MODE_FRONT)
	_mi.visible = Engine.is_editor_hint()
	var m: Mesh
	match shape:
		Shape.SPHERE:
			var sm := SphereMesh.new()
			sm.radius = radius
			sm.height = 2.0 * radius
			m = sm
		_:
			var cm := CylinderMesh.new()
			cm.bottom_radius = radius
			cm.top_radius = radius if shape == Shape.CYLINDER else maxf(radius2, 0.001)
			cm.height = length
			m = cm
	_mi.mesh = m
	# CylinderMesh — вдоль +Y: верх (top_radius) — вперёд, к −Z
	_mi.transform = Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3.ZERO) if shape != Shape.SPHERE else Transform3D()
	_mi.material_override = _material(add)


static func _material(is_add: bool) -> StandardMaterial3D:
	if is_add and _mat_add != null:
		return _mat_add
	if not is_add and _mat_dig != null:
		return _mat_dig
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.no_depth_test = false
	m.albedo_color = Color(0.3, 0.8, 0.3, 0.35) if is_add else Color(1.0, 0.45, 0.2, 0.35)
	if is_add:
		_mat_add = m
	else:
		_mat_dig = m
	return m


## Правка terracore для фигуры в положении xf (мировые м: узел рельефа — в нуле, начало координат — origin).
func op_at(xf: Transform3D, origin := Vector3.ZERO, seed := 1) -> Dictionary:
	var c := xf.origin + origin
	var o := {"op": 1 if add else 0, "r": radius, "smooth": smooth, "rough": rough,
		"rough_scale": maxf(0.5, 0.6 * radius), "seed": seed}
	if shape == Shape.SPHERE:
		o["shape"] = 0
		o["a"] = c
		return o
	var fwd := -xf.basis.z.normalized()
	o["shape"] = 4
	o["a"] = c - fwd * (0.5 * length)
	o["b"] = c + fwd * (0.5 * length)
	o["r2"] = radius if shape == Shape.CYLINDER else radius2
	return o


## Базис «ось −Z — по направлению dir» (верх — мировой; почти вертикальный ход — верх по +Z).
static func basis_along(dir: Vector3) -> Basis:
	var d := dir.normalized()
	var up := Vector3.UP if absf(d.y) < 0.98 else Vector3.BACK
	return Basis.looking_at(d, up)


## Проход фигуры от a к b: отпечатки с шагом 0.5 м (не меньше 1/8 меньшего размера; не больше 96 отпечатков),
## положение и поворот — между a и b. Редкие отпечатки (треть размера) давали ступени по стенкам.
func sweep_ops(a: Transform3D, b: Transform3D, origin := Vector3.ZERO) -> Array:
	# шаг отпечатков: гребешок между соседними отпечатками круглого сечения ≈ шаг² / (8·r) ≤ 3 см → шаг = √(0.24·r);
	# цилиндр и конус — ещё и не больше половины длины (вдоль оси отпечатки перекрываются — без ступеней).
	# Был 0.5 м при любом радиусе: у цилиндра 20 м — сотни правок на проход, отпечаток шёл секунды (22.12 05:53)
	var rmin := radius if shape != Shape.CONE else maxf(0.25, minf(radius, radius2))
	var step := maxf(0.5, sqrt(0.24 * rmin))
	if shape != Shape.SPHERE:
		step = maxf(0.5, minf(step, length * 0.5))
	var d := a.origin.distance_to(b.origin)
	var ang := a.basis.get_rotation_quaternion().angle_to(b.basis.get_rotation_quaternion())
	var n := clampi(ceili(maxf(d, ang * (length * 0.5 if shape != Shape.SPHERE else 0.0)) / step), 1, 96)
	var out := []
	var qa := a.basis.get_rotation_quaternion()
	var qb := b.basis.get_rotation_quaternion()
	for i in range(1, n + 1):
		var t := float(i) / n
		var xf := Transform3D(Basis(qa.slerp(qb, t)), a.origin.lerp(b.origin, t))
		out.append(op_at(xf, origin, randi() % 100000))
	return out
