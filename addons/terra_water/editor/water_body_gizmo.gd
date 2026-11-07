@tool
extends EditorNode3DGizmoPlugin
## WT3-WT5: гизмо водоёмов. Озеро (TerraLake): контур воды (граница маски на уровне), круг радиуса заливки, ручки -
## уровень (над точкой узла, тянуть вверх-вниз) и радиус (на круге); отмена - Ctrl+Z. Лужи (TerraPuddles): участок.
## Река - точки оси правятся инструментами её Path3D (свой гизмо Godot).

var plugin: EditorPlugin = null

const H_LEVEL := 0
const H_RADIUS := 1


func _init() -> void:
	create_material("outline", Color(0.25, 0.75, 1.0), false, true)
	create_material("radius", Color(0.3, 0.6, 1.0, 0.45), false, true)
	create_material("area", Color(0.4, 0.8, 1.0, 0.7), false, true)
	create_handle_material("handles")


func _get_gizmo_name() -> String:
	return "TerraWaterBody"


func _has_gizmo(node: Node3D) -> bool:
	return node is TerraLake or node is TerraPuddles


## Точка осей рельефа -> локальные узла.
static func _loc(b: TerraWaterBody, p: Vector3) -> Vector3:
	return b.global_transform.affine_inverse() * (b.frame() * p)


func _redraw(gizmo: EditorNode3DGizmo) -> void:
	gizmo.clear()
	var b := gizmo.get_node_3d() as TerraWaterBody
	if b == null or not b.is_inside_tree():
		return
	var fp := b.frame_position()
	if b is TerraLake:
		var lk := b as TerraLake
		var lv := lk.level
		var circ := PackedVector3Array()
		var seg := 64
		for i in seg:
			var a0 := TAU * i / seg
			var a1 := TAU * (i + 1) / seg
			circ.append(_loc(b, Vector3(fp.x + cos(a0) * lk.radius, lv, fp.z + sin(a0) * lk.radius)))
			circ.append(_loc(b, Vector3(fp.x + cos(a1) * lk.radius, lv, fp.z + sin(a1) * lk.radius)))
		# стойка от точки узла до уровня
		circ.append(_loc(b, Vector3(fp.x, fp.y, fp.z)))
		circ.append(_loc(b, Vector3(fp.x, lv, fp.z)))
		gizmo.add_lines(circ, get_material("radius", gizmo))
		var ol := outline_lines(lk)
		if not ol.is_empty():
			gizmo.add_lines(ol, get_material("outline", gizmo))
		var hs := PackedVector3Array([_loc(b, Vector3(fp.x, lv, fp.z)), _loc(b, Vector3(fp.x + lk.radius, lv, fp.z))])
		gizmo.add_handles(hs, get_material("handles", gizmo), PackedInt32Array([H_LEVEL, H_RADIUS]))
	elif b is TerraPuddles:
		var pd := b as TerraPuddles
		var hx := pd.size.x * 0.5
		var hz := pd.size.y * 0.5
		var y := fp.y + 0.2
		var c := [Vector3(fp.x - hx, y, fp.z - hz), Vector3(fp.x + hx, y, fp.z - hz), Vector3(fp.x + hx, y, fp.z + hz),
			Vector3(fp.x - hx, y, fp.z + hz)]
		var ln := PackedVector3Array()
		for i in 4:
			ln.append(_loc(b, c[i]))
			ln.append(_loc(b, c[(i + 1) % 4]))
		gizmo.add_lines(ln, get_material("area", gizmo))


## Граница маски озера на уровне воды (отрезки, локальные узла); не больше ~20 тыс. отрезков.
static func outline_lines(lk: TerraLake) -> PackedVector3Array:
	var out := PackedVector3Array()
	var g := lk.grid
	if g == null or lk.mask.is_empty():
		return out
	var lv := lk.level + 0.05
	var s := g.step * 0.5
	for j in g.nz:
		for i in g.nx:
			if lk.mask[j * g.nx + i] == 0:
				continue
			var p := g.point(i, j)
			if i + 1 >= g.nx or lk.mask[j * g.nx + i + 1] == 0:
				out.append(_loc(lk, Vector3(p.x + s, lv, p.y - s)))
				out.append(_loc(lk, Vector3(p.x + s, lv, p.y + s)))
			if i == 0 or lk.mask[j * g.nx + i - 1] == 0:
				out.append(_loc(lk, Vector3(p.x - s, lv, p.y - s)))
				out.append(_loc(lk, Vector3(p.x - s, lv, p.y + s)))
			if j + 1 >= g.nz or lk.mask[(j + 1) * g.nx + i] == 0:
				out.append(_loc(lk, Vector3(p.x - s, lv, p.y + s)))
				out.append(_loc(lk, Vector3(p.x + s, lv, p.y + s)))
			if j == 0 or lk.mask[(j - 1) * g.nx + i] == 0:
				out.append(_loc(lk, Vector3(p.x - s, lv, p.y - s)))
				out.append(_loc(lk, Vector3(p.x + s, lv, p.y - s)))
			if out.size() > 40000:
				return out
	return out


func _get_handle_name(_gizmo: EditorNode3DGizmo, id: int, _secondary: bool) -> String:
	return "Уровень" if id == H_LEVEL else "Радиус"


func _get_handle_value(gizmo: EditorNode3DGizmo, id: int, _secondary: bool) -> Variant:
	var lk := gizmo.get_node_3d() as TerraLake
	if lk == null:
		return null
	return lk.level if id == H_LEVEL else lk.radius


func _set_handle(gizmo: EditorNode3DGizmo, id: int, _secondary: bool, cam: Camera3D, pt: Vector2) -> void:
	var lk := gizmo.get_node_3d() as TerraLake
	if lk == null:
		return
	var fr := lk.frame()
	var inv := fr.affine_inverse()
	var o := inv * cam.project_ray_origin(pt)
	var d := (inv.basis * cam.project_ray_normal(pt)).normalized()
	var fp := lk.frame_position()
	if id == H_LEVEL:
		# вертикальная плоскость через точку узла, лицом к камере
		var n := Vector3(d.x, 0.0, d.z)
		if n.length_squared() < 1e-8:
			return
		n = n.normalized()
		var den := d.dot(n)
		if absf(den) < 1e-6:
			return
		var k := (Vector3(fp.x, 0.0, fp.z) - o).dot(n) / den
		lk.level = snappedf((o + d * k).y, 0.01)
	else:
		if absf(d.y) < 1e-6:
			return
		var k := (lk.level - o.y) / d.y
		if k <= 0.0:
			return
		var q := o + d * k
		lk.radius = maxf(Vector2(q.x - fp.x, q.z - fp.z).length(), 2.0)
	lk.update_gizmos()


func _commit_handle(gizmo: EditorNode3DGizmo, id: int, _secondary: bool, restore: Variant, cancel: bool) -> void:
	var lk := gizmo.get_node_3d() as TerraLake
	if lk == null:
		return
	var key := "level" if id == H_LEVEL else "radius"
	if cancel or plugin == null:
		if cancel:
			lk.set(key, restore)
		return
	var ur: EditorUndoRedoManager = plugin.get_undo_redo()
	ur.create_action("Озеро: " + ("уровень" if id == H_LEVEL else "радиус"))
	ur.add_do_property(lk, key, lk.get(key))
	ur.add_undo_property(lk, key, restore)
	ur.add_do_method(lk, "update_gizmos")
	ur.add_undo_method(lk, "update_gizmos")
	ur.commit_action()
