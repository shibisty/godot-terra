@tool
extends EditorNode3DGizmoPlugin
## Гизмо области (TerraArea): контур, положенный на рельеф, и ручки — точки (квадраты) и ручки кривых (круги,
## с линиями к своей точке). Ручки тянутся по рельефу (луч из камеры); ручка кривой — с зеркальной парой (Alt —
## без пары, «излом»). Перенос / поворот / масштаб всего контура — обычным гизмо Godot (W / E / R).

var plugin: EditorPlugin = null


func _init() -> void:
	create_material("outline", Color(1.0, 0.82, 0.2), false, true)
	create_material("outline_sel", Color(1.0, 0.95, 0.5), false, true)
	create_material("handle_line", Color(0.6, 0.85, 1.0, 0.8), false, true)
	create_handle_material("anchors")
	create_handle_material("ctrl", true)


func _get_gizmo_name() -> String:
	return "TerraArea"


func _has_gizmo(node: Node3D) -> bool:
	return node is TerraArea


## Локальная точка контура (x, z) → локальная точка узла на поверхности рельефа (+ подъём lift м).
func _drape(a: TerraArea, t: TerraTerrain, gtr: Transform3D, inv: Transform3D, p: Vector2, lift: float) -> Vector3:
	var g := gtr * Vector3(p.x, 0.0, p.y)
	if t != null and t.world != null:
		var ox := t.origin.origin_x if t.origin else 0.0
		var oy := t.origin.origin_y if t.origin else 0.0
		var oz := t.origin.origin_z if t.origin else 0.0
		var h := t.world.height_at(g.x + ox, g.z + oz)
		if not is_nan(h):
			g.y = h - oy
	g.y += lift
	return inv * g


func _redraw(gizmo: EditorNode3DGizmo) -> void:
	gizmo.clear()
	var a := gizmo.get_node_3d() as TerraArea
	if a == null or not a.is_inside_tree():
		return
	var t := a.terrain()
	var gtr := a.global_transform
	var inv := gtr.affine_inverse()
	var lift := 0.4
	var sp := 1.0
	if t != null and t.world != null:
		sp = t.world.spacing_at(0)
	var o := a.outline(maxf(0.2, sp * 0.5))
	if o.size() >= 2:
		var lines := PackedVector3Array()
		var segs := o.size() if a.closed else o.size() - 1
		var sc := maxf(gtr.basis.x.length(), gtr.basis.z.length())
		for s in segs:
			var p0 := o[s]
			var p1 := o[(s + 1) % o.size()]
			# ломаная — с шагом ~2 отсчёта, чтобы лечь на рельеф
			var k := clampi(int(p0.distance_to(p1) * sc / (2.0 * sp)), 1, 200)
			var prev := _drape(a, t, gtr, inv, p0, lift)
			for q in range(1, k + 1):
				var cur := _drape(a, t, gtr, inv, p0.lerp(p1, float(q) / k), lift)
				lines.append(prev)
				lines.append(cur)
				prev = cur
		gizmo.add_lines(lines, get_material("outline_sel" if _selected(a) else "outline", gizmo))
	# ручки
	var n := a.point_count()
	var anc := PackedVector3Array()
	var ids := PackedInt32Array()
	var ctl := PackedVector3Array()
	var cids := PackedInt32Array()
	var hl := PackedVector3Array()
	for i in n:
		var pa := _drape(a, t, gtr, inv, a.anchors[i], lift)
		anc.append(pa)
		ids.append(i)
		for side in 2:
			var hv := a.handle_out(i) if side == 0 else a.handle_in(i)
			if hv == Vector2.ZERO:
				continue
			var ph := _drape(a, t, gtr, inv, a.anchors[i] + hv, lift)
			ctl.append(ph)
			cids.append(n + i if side == 0 else 2 * n + i)
			hl.append(pa)
			hl.append(ph)
	if not hl.is_empty():
		gizmo.add_lines(hl, get_material("handle_line", gizmo))
	if not anc.is_empty():
		gizmo.add_handles(anc, get_material("anchors", gizmo), ids)
	if not ctl.is_empty():
		gizmo.add_handles(ctl, get_material("ctrl", gizmo), cids)


func _selected(a: TerraArea) -> bool:
	return EditorInterface.get_selection().get_selected_nodes().has(a)


func _get_handle_name(gizmo: EditorNode3DGizmo, id: int, _secondary: bool) -> String:
	var n := (gizmo.get_node_3d() as TerraArea).point_count()
	if id < n:
		return "Точка %d" % id
	return "Ручка %d (%s)" % [id % n, "выход" if id < 2 * n else "вход"]


func _get_handle_value(gizmo: EditorNode3DGizmo, _id: int, _secondary: bool) -> Variant:
	var a := gizmo.get_node_3d() as TerraArea
	return [a.anchors.duplicate(), a.handles_in.duplicate(), a.handles_out.duplicate()]


## Точка экрана → локальные XZ узла (по рельефу; мимо — по плоскости узла).
func screen_to_local(a: TerraArea, cam: Camera3D, pos: Vector2) -> Variant:
	var from := cam.project_ray_origin(pos)
	var dir := cam.project_ray_normal(pos)
	var t := a.terrain()
	var hit: Variant = null
	if t != null and t.world != null:
		hit = t.raycast_local(from, dir, cam.far)
	if hit == null:
		var pl := Plane(a.global_transform.basis.y.normalized(), a.global_position)
		hit = pl.intersects_ray(from, dir)
	if hit == null:
		return null
	var l: Vector3 = a.global_transform.affine_inverse() * (hit as Vector3)
	return Vector2(l.x, l.z)


func _set_handle(gizmo: EditorNode3DGizmo, id: int, _secondary: bool, cam: Camera3D, pos: Vector2) -> void:
	var a := gizmo.get_node_3d() as TerraArea
	var p = screen_to_local(a, cam, pos)
	if p == null:
		return
	var n := a.point_count()
	if id < n:
		var an := a.anchors.duplicate()
		an[id] = p
		a.anchors = an
	else:
		var i := id % n
		var v: Vector2 = p - a.anchors[i]
		var broken := Input.is_key_pressed(KEY_ALT)
		if id < 2 * n:
			var other := a.handle_in(i)
			var mirrored := -v.normalized() * maxf(other.length(), 0.0) if other != Vector2.ZERO else -v
			a.set_point_handles(i, v, other if broken else mirrored)
		else:
			var other_o := a.handle_out(i)
			var mirrored_o := -v.normalized() * other_o.length() if other_o != Vector2.ZERO else -v
			a.set_point_handles(i, other_o if broken else mirrored_o, v)


func _commit_handle(gizmo: EditorNode3DGizmo, _id: int, _secondary: bool, restore: Variant, cancel: bool) -> void:
	var a := gizmo.get_node_3d() as TerraArea
	if cancel:
		_restore(a, restore)
		return
	var ur := plugin.get_undo_redo() if plugin else null
	if ur == null:
		return
	var now := [a.anchors.duplicate(), a.handles_in.duplicate(), a.handles_out.duplicate()]
	ur.create_action("Terra: контур области")
	ur.add_do_method(self, &"_restore", a, now)
	ur.add_undo_method(self, &"_restore", a, restore)
	ur.commit_action(false)


func _restore(a: TerraArea, v: Array) -> void:
	if a == null or not is_instance_valid(a):
		return
	a.handles_in = v[1]
	a.handles_out = v[2]
	a.anchors = v[0]
