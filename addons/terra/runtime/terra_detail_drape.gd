@tool
@icon("res://addons/terra/icon_terrain.svg")
class_name TerraDetailDrape
extends Node3D
## TS6c: детали на статике и на подвижных объектах — отдельный инструмент, не рельеф: листья / хвоя / мусор ложатся
## на сам объект (машину, бочку, крышу), земля на него не попадает. Узел — внутри объекта (объект — родитель или
## target), «Запечь»: «кожа» — копия граней объекта, приподнятая на lift вдоль нормали; каждая деталь лежит в
## плоскости своей грани (крыша, наклонное стекло, вертикальный борт) без растяжения. Где нет геометрии (дыры,
## проёмы) — деталей нет по построению. Необязательные ограничения: max_slope_deg (90 — и вертикаль, больше 90 —
## и низ), меньше деталей на крутом (slope_density). Координаты — объекта: едет вместе с ним, рисунок не скользит.
## Подвижный объект: при движении быстрее shed_speed и резких поворотах детали осыпаются (сначала с крутых граней);
## «Вернуть детали» — снова все. (Частицы падающих листьев — позже, с системой частиц.)

const SHADER := preload("res://addons/terra/shaders/terra_detail_drape.gdshader")

## Объект, на который ложатся детали (все MeshInstance3D внутри). Пусто — родитель.
@export var target: NodePath
## Рецепт слоя деталей ("detail": true).
@export var material_id := "detail_leaves"
@export_range(0.0, 1.0, 0.01) var density := 0.6:
	set(v):
		density = v
		_apply_density()
## Не класть на грани круче, градусы (0 — только горизонталь, 90 — и вертикаль, 180 — и снизу).
@export_range(0.0, 180.0, 1.0) var max_slope_deg := 90.0
## Насколько реже на крутом (0 — одинаково, 1 — на вертикали почти нет).
@export_range(0.0, 1.0, 0.01) var slope_density := 0.6
## Поднять над поверхностью, м (без мерцания с объектом).
@export_range(0.0, 0.02, 0.0005) var lift := 0.002
@export_group("Движение")
## Осыпаются при движении (подвижный объект).
@export var shed_on_move := true
## С какой скорости начинают осыпаться, м/с.
@export_range(0.0, 30.0, 0.1) var shed_speed := 2.0
## Доля, слетающая за метр пути сверх shed_speed (и за радиан резкого поворота).
@export_range(0.0, 1.0, 0.005) var shed_per_meter := 0.06
@export_group("")
@export_tool_button("Запечь") var bake_button = bake
@export_tool_button("Вернуть детали") var restore_button = restore

var remaining := 1.0          ## доля оставшихся (1 — все)
var last_stats := {}
var _mat: ShaderMaterial
var _prev_xf := Transform3D()
var _have_prev := false


func _target() -> Node:
	if not target.is_empty():
		return get_node_or_null(target)
	return get_parent()


## Грани всех MeshInstance3D внутри узла n (мировые координаты), кроме своей кожи.
func collect_triangles(n: Node) -> PackedVector3Array:
	var out := PackedVector3Array()
	_collect(n, out)
	return out


func _collect(n: Node, out: PackedVector3Array) -> void:
	if n == self:
		return
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		var mi := n as MeshInstance3D
		var xf := mi.global_transform
		for v in mi.mesh.get_faces():
			out.append(xf * v)
	for c in n.get_children():
		_collect(c, out)


## Множитель плотности грани с нормалью n (мир; 0 — не класть).
func face_factor(n: Vector3) -> float:
	var ang := rad_to_deg(acos(clampf(n.y, -1.0, 1.0)))
	if ang > max_slope_deg + 0.01:
		return 0.0
	return clampf(1.0 - slope_density * clampf(ang / 90.0, 0.0, 1.0), 0.0, 1.0)


## Запечь кожу. Возвращает число треугольников (0 — не на что лечь).
func bake() -> int:
	var tgt := _target()
	if tgt == null or not TerraMaterialLab.available():
		push_warning("TerraDetailDrape: нет объекта или terracore")
		return 0
	var tris := collect_triangles(tgt)
	var rec := TerraMaterialLab.recipe(material_id)
	if rec.is_empty():
		push_warning("TerraDetailDrape: нет рецепта %s" % material_id)
		return 0
	rec["detail"] = true
	var lab := TerraMaterialLab.new()
	lab.bake(rec, int(rec.get("res", 512)))
	var inv := global_transform.affine_inverse()
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var kept := 0
	var skipped := 0
	for t in range(0, tris.size() - 2, 3):
		var a := tris[t]
		var b := tris[t + 1]
		var c := tris[t + 2]
		var nn := (b - a).cross(c - a)
		if nn.length_squared() < 1e-14:
			continue
		# get_faces: обход по часовой (лицевая сторона Godot) — нормаль наружу с обратным знаком
		nn = -nn.normalized()
		var k := face_factor(nn)
		if k <= 0.0:
			skipped += 1
			continue
		var nl := (inv.basis * nn).normalized()
		for v in [a, b, c]:
			verts.append(inv * (v + nn * lift))
			norms.append(nl)
			cols.append(Color(1, 1, 1, k))
		kept += 1
	var old := get_node_or_null("Drape")
	if old != null:
		remove_child(old)
		old.queue_free()
	last_stats = {"triangles": kept, "skipped": skipped, "source_tris": tris.size() / 3}
	if kept == 0:
		return 0
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = cols
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	var al := lab.atlas("albedo")
	var nr := lab.atlas("normal")
	al.generate_mipmaps()
	nr.generate_mipmaps()
	_mat.set_shader_parameter("det_alb", ImageTexture.create_from_image(al))
	_mat.set_shader_parameter("det_nrm", ImageTexture.create_from_image(nr))
	_mat.set_shader_parameter("det_ext", ImageTexture.create_from_image(lab.atlas("extra")))
	var S := float(lab.res + 2 * TerraMaterialLab.GUTTER)
	_mat.set_shader_parameter("det_d", Vector4(0, lab.seed, lab.res / S, TerraMaterialLab.GUTTER / S))
	_mat.set_shader_parameter("inv_tile", 1.0 / lab.tile_m)
	var mi := MeshInstance3D.new()
	mi.name = "Drape"
	mi.mesh = mesh
	mi.material_override = _mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	if Engine.is_editor_hint() and get_tree() != null and get_tree().edited_scene_root != null:
		mi.owner = get_tree().edited_scene_root
	remaining = 1.0
	_apply_density()
	return kept


func restore() -> void:
	remaining = 1.0
	_apply_density()


func _apply_density() -> void:
	if _mat == null and is_inside_tree():
		var d := get_node_or_null("Drape") as MeshInstance3D
		if d != null:
			_mat = d.material_override as ShaderMaterial
	if _mat != null:
		_mat.set_shader_parameter("density", density * remaining)


func _ready() -> void:
	_apply_density()
	set_physics_process(not Engine.is_editor_hint())


## Осыпание: путь сверх shed_speed и резкие повороты уменьшают остаток (сначала пропадают детали с крутых граней —
## их порог ниже из-за множителя грани).
func shed_step(xf: Transform3D, dt: float) -> void:
	if not _have_prev:
		_prev_xf = xf
		_have_prev = true
		return
	var dist := xf.origin.distance_to(_prev_xf.origin)
	var speed := dist / maxf(dt, 1e-5)
	var turn := (_prev_xf.basis.inverse() * xf.basis).get_rotation_quaternion().get_angle()
	_prev_xf = xf
	if not shed_on_move or remaining <= 0.0:
		return
	var loss := 0.0
	if speed > shed_speed:
		loss += (speed - shed_speed) * dt * shed_per_meter
	if turn / maxf(dt, 1e-5) > 1.5:
		loss += turn * shed_per_meter
	if loss > 0.0:
		remaining = maxf(0.0, remaining - loss)
		_apply_density()


func _physics_process(dt: float) -> void:
	shed_step(global_transform, dt)
