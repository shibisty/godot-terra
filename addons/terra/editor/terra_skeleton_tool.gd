@tool
extends RefCounted
## F4: инструмент «Скелет» во вьюпорте 3D — точки изгиба веток, ствола и корней дерева (TerraPlant или дерево леса).
## Клик по дереву — выбрать (дерево леса выходит из пачки и строится отдельно, правки — в его зоне). Точки изгиба
## каждой ветви соединены по графу до ствола (основание ветви — на родителе). ЛКМ по точке и тянуть — сдвинуть
## (в плоскости экрана; Shift — вместе со всеми точками дальше по ветви), Delete — убрать точку, Ctrl+ЛКМ по ветви —
## добавить точку, R — сбросить правки ветви под курсором; клавиши 1–4 — показать уровни до 0…3, K — корни.
## Ветвь проходит через точки сама: колено или плавно — по резкости изгиба породы. Каждая правка — действие отмены.

var plugin: EditorPlugin
var plant: TerraPlant = null
var max_level := 1                ## уровни ветвей 0..max_level
var show_roots := true
var _overlay: MeshInstance3D = null
var _dots: MultiMeshInstance3D = null
var _pts := []                    ## [{key, t, local, global, flag, level, root, frame}]
var _lines := []                  ## [[индексы точек одной ветви]]
var _hover := -1
var _drag := -1
var _drag_set := []               ## индексы точек, которые едут (Shift — до конца ветви)
var _drag_plane := Plane()
var _drag_from := Vector3.ZERO
var _drag_to := Vector3.ZERO
var _cam: Camera3D = null
var _dirty := false
var _built_for := -1              ## instance id растения, для которого собран оверлей
var status := ""


func hide_overlay() -> void:
	for n in [_overlay, _dots]:
		if n != null and is_instance_valid(n):
			n.queue_free()
	_overlay = null
	_dots = null
	_pts = []
	_lines = []
	_hover = -1
	_drag = -1


func select(p: TerraPlant) -> void:
	hide_overlay()
	plant = p
	_built_for = -1
	_dirty = true
	_fsel = _forest_of(p) if p != null else []
	_lost_ms = 0


## 24.11: дерево леса — узел внутри куска раскладки; кусок пересобирается (правка зоны, рельефа рядом) — узел новый,
## выделение пропадало. Помним [лес, зона, ключ] и находим дерево снова (до LOST_WAIT_MS, пока кусок достраивается).
var _fsel: Array = []
var _lost_ms := 0
const LOST_WAIT_MS := 3000


func _all_plants(n: Node, out: Array) -> void:
	for c in n.get_children(true):
		if c is TerraPlant:
			out.append(c)
		_all_plants(c, out)


## Дерево под лучом: ось ствола ближе всего к лучу (в пределах полукроны).
func pick_plant(cam: Camera3D, pos: Vector2) -> TerraPlant:
	var root := EditorInterface.get_edited_scene_root()
	if root == null:
		return null
	var o := cam.project_ray_origin(pos)
	var d := cam.project_ray_normal(pos)
	var list := []
	_all_plants(root, list)
	var best: TerraPlant = null
	var bt := INF
	for p in list:
		var pl := p as TerraPlant
		if not pl.is_visible_in_tree():
			continue
		var h := float(pl.stats.get("height", 5.0)) * pl.global_transform.basis.get_scale().y
		var a := pl.global_position
		var b := a + pl.global_transform.basis.y.normalized() * h
		var cr := maxf(0.6, float(pl.stats.get("crown_radius", 1.0)) * pl.global_transform.basis.get_scale().x * 0.6)
		var cp := Geometry3D.get_closest_points_between_segments(o, o + d * cam.far, a, b)
		var dist: float = (cp[0] as Vector3).distance_to(cp[1])
		var t := (cp[0] as Vector3).distance_to(o)
		if dist < cr and t < bt:
			bt = t
			best = pl
	return best


func _forest_tree(cam: Camera3D, pos: Vector2) -> TerraPlant:
	# дерево леса в пачке (узла нет): по точке рельефа под курсором — вывести из пачки
	var t: TerraTerrain = plugin.terrain()
	if t == null:
		return null
	var h = t.raycast_local(cam.project_ray_origin(pos), cam.project_ray_normal(pos), cam.far)
	if h == null:
		return null
	return _promote(t.to_global(h))


## Дерево леса у точки gp — отдельным деревом (правки — в его зоне); узел TerraPlant или null.
func _promote(gp: Vector3) -> TerraPlant:
	var root := EditorInterface.get_edited_scene_root()
	for f in root.find_children("*", "TerraForest", true, false):
		var r: Dictionary = (f as TerraForest).tree_near(gp, 4.0)
		if r.is_empty():
			continue
		var z: TerraPlantZone = r["zone"]
		if not z.tree_edits.has(r["key"]):
			var ur := plugin.get_undo_redo()
			ur.create_action("Terra: скелет — дерево из пачки")
			ur.add_do_method(f, &"set_tree_edits", z, r["key"], [])
			ur.add_undo_method(f, &"set_tree_edits", z, r["key"], null)
			ur.commit_action()
		return (f as TerraForest).tree_node(z, r["key"])
	return null


func _forest_of(p: TerraPlant) -> Array:
	## [лес, зона, ключ] — если дерево из леса
	if p == null or not p.has_meta(&"forest_tree"):
		return []
	var n: Node = p.get_parent()
	while n != null and not (n is TerraForest):
		n = n.get_parent()
	if n == null:
		return []
	var f := n as TerraForest
	var key := str(p.get_meta(&"forest_tree"))
	for z in f.zone_nodes():
		if (z as TerraPlantZone).tree_edits.has(key) and f.tree_node(z, key) == p:
			return [f, z, key]
	return []


func input(cam: Camera3D, event: InputEvent) -> int:
	_cam = cam
	if event is InputEventKey and event.pressed:
		var k := event as InputEventKey
		match k.keycode:
			KEY_ESCAPE:
				if plant != null:
					select(null)
				else:
					plugin.set_tool(0)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			KEY_1, KEY_2, KEY_3, KEY_4:
				max_level = k.keycode - KEY_1
				_dirty = true
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			KEY_K:
				show_roots = not show_roots
				_dirty = true
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			KEY_DELETE, KEY_BACKSPACE:
				if _hover >= 0:
					_delete_point(_hover)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
			KEY_R:
				if _hover >= 0:
					_reset_stem(int(_pts[_hover]["key"]))
					return EditorPlugin.AFTER_GUI_INPUT_STOP
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return EditorPlugin.AFTER_GUI_INPUT_PASS
		if mb.pressed:
			if plant != null and is_instance_valid(plant) and mb.ctrl_pressed:
				if _add_point(cam, mb.position):
					return EditorPlugin.AFTER_GUI_INPUT_STOP
			_hover = _nearest_point(cam, mb.position)
			if _hover >= 0:
				_drag = _hover
				_drag_set = _tail(_hover) if mb.shift_pressed else [_hover]
				_drag_from = _pts[_hover]["global"]
				_drag_to = _drag_from
				_drag_plane = Plane(-cam.global_transform.basis.z, _drag_from)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			var p := pick_plant(cam, mb.position)
			if p != null and p.has_meta(&"forest_tree") and _forest_of(p).is_empty():
				p = _promote(p.global_position)      # дерево леса без правок — правки пойдут в его зону
			if p == null:
				p = _forest_tree(cam, mb.position)
			if p != null:
				select(p)
				EditorInterface.get_selection().clear()
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			return EditorPlugin.AFTER_GUI_INPUT_PASS
		elif _drag >= 0:
			var moved := _drag_to - _drag_from
			if moved.length() > 1e-4:
				_commit_move(_drag_set, moved)
			_drag = -1
			_drag_set = []
			return EditorPlugin.AFTER_GUI_INPUT_STOP
	elif event is InputEventMouseMotion:
		var mp := (event as InputEventMouseMotion).position
		if _drag >= 0:
			var hit = _drag_plane.intersects_ray(cam.project_ray_origin(mp), cam.project_ray_normal(mp))
			if hit != null:
				_drag_to = hit
				_update_dots()
				_update_lines()
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		var h := _nearest_point(cam, mp)
		if h != _hover:
			_hover = h
			_update_dots()
	return EditorPlugin.AFTER_GUI_INPUT_PASS


func process(_delta: float) -> void:
	if plant == null:
		return
	if not is_instance_valid(plant) or not plant.is_inside_tree():
		if _fsel.size() == 3 and is_instance_valid(_fsel[0]) and is_instance_valid(_fsel[1]):
			var np: TerraPlant = (_fsel[0] as TerraForest).tree_node(_fsel[1], _fsel[2])
			if np != null and np.is_inside_tree():
				hide_overlay()
				plant = np
				_built_for = -1
				_dirty = true
				_lost_ms = 0
				return
			if _lost_ms == 0:
				_lost_ms = Time.get_ticks_msec()
			if Time.get_ticks_msec() - _lost_ms < LOST_WAIT_MS:
				return
		hide_overlay()
		plant = null
		_fsel = []
		return
	if _dirty and not plant.building() and not plant._params.is_empty():
		_dirty = false
		_build()


# ---------------- точки и оверлей ----------------

func _build() -> void:
	var sk := plant.skeleton()
	var xf := plant.global_transform
	_pts = []
	_lines = []
	for s in sk:
		var lv := int(s["level"])
		var is_root := bool(s["root"])
		if is_root and (not show_roots or lv > 1):
			continue
		if not is_root and lv > max_level:
			continue
		var c: PackedFloat32Array = s["ctrl"]
		var line := []
		for i in range(0, c.size(), 5):
			var lp := Vector3(c[i + 1], c[i + 2], c[i + 3])
			line.append(_pts.size())
			_pts.append({"key": int(s["key"]), "t": c[i], "local": lp, "global": xf * lp, "flag": int(c[i + 4]),
				"level": lv, "root": is_root, "frame": s["frame"], "base": i == 0})
		_lines.append(line)
	_built_for = plant.get_instance_id()
	_hover = -1
	_make_nodes()
	_update_dots()
	_update_lines()
	var ne := plant.bend_edits.size()
	status = "скелет: %d ветвей, %d точек, правок %d" % [_lines.size(), _pts.size(), ne]


func _make_nodes() -> void:
	if _overlay == null or not is_instance_valid(_overlay):
		_overlay = MeshInstance3D.new()
		_overlay.name = "SkeletonLines"
		_overlay.mesh = ImmediateMesh.new()
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.vertex_color_use_as_albedo = true
		m.no_depth_test = true
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_overlay.material_override = m
		_overlay.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_overlay.top_level = true
	if _overlay.get_parent() != plant:
		if _overlay.get_parent() != null:
			_overlay.get_parent().remove_child(_overlay)
		plant.add_child(_overlay, false, Node.INTERNAL_MODE_BACK)
	_overlay.global_transform = Transform3D.IDENTITY
	if _dots == null or not is_instance_valid(_dots):
		_dots = MultiMeshInstance3D.new()
		_dots.name = "SkeletonPoints"
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		var sm := SphereMesh.new()
		sm.radius = 1.0
		sm.height = 2.0
		sm.radial_segments = 10
		sm.rings = 5
		mm.mesh = sm
		_dots.multimesh = mm
		var m2 := StandardMaterial3D.new()
		m2.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m2.vertex_color_use_as_albedo = true
		m2.no_depth_test = true
		_dots.material_override = m2
		_dots.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_dots.top_level = true
	if _dots.get_parent() != plant:
		if _dots.get_parent() != null:
			_dots.get_parent().remove_child(_dots)
		plant.add_child(_dots, false, Node.INTERNAL_MODE_BACK)
	_dots.global_transform = Transform3D.IDENTITY


func _col(p: Dictionary) -> Color:
	if int(p["flag"]) == 1:
		return Color(1.0, 0.25, 0.2)
	if int(p["flag"]) == 2:
		return Color(1.0, 0.3, 0.9)
	if p["root"]:
		return Color(0.95, 0.6, 0.25)
	return [Color(1, 1, 1), Color(1.0, 0.9, 0.3), Color(0.45, 1.0, 0.45), Color(0.4, 0.85, 1.0)][clampi(int(p["level"]), 0, 3)]


func _pos(i: int) -> Vector3:
	var g: Vector3 = _pts[i]["global"]
	if _drag >= 0 and i in _drag_set:
		return g + (_drag_to - _drag_from)
	return g


func _update_dots() -> void:
	if _dots == null or not is_instance_valid(_dots):
		return
	var mm := _dots.multimesh
	mm.instance_count = _pts.size()
	var h := float(plant.stats.get("height", 5.0)) * plant.global_transform.basis.get_scale().y
	var r0 := clampf(h * 0.006, 0.025, 0.2)
	for i in _pts.size():
		var p: Dictionary = _pts[i]
		var r := r0 * (1.0 if int(p["level"]) <= 1 else 0.6)
		if bool(p["base"]):
			r *= 0.6
		if i == _hover or (_drag >= 0 and i in _drag_set):
			r *= 1.8
		mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ONE * r), _pos(i)))
		mm.set_instance_color(i, Color(1, 1, 1) if i == _hover else _col(p))


func _update_lines() -> void:
	if _overlay == null or not is_instance_valid(_overlay):
		return
	var im := _overlay.mesh as ImmediateMesh
	im.clear_surfaces()
	if _lines.is_empty():
		return
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for line in _lines:
		if line.size() < 2:
			continue
		var c := _col(_pts[line[0]])
		c.a = 0.8
		for j in range(line.size() - 1):
			im.surface_set_color(c)
			im.surface_add_vertex(_pos(line[j]))
			im.surface_set_color(c)
			im.surface_add_vertex(_pos(line[j + 1]))
	im.surface_end()


func _nearest_point(cam: Camera3D, mp: Vector2, px := 9.0) -> int:
	var best := -1
	var bd := px
	var bz := INF
	for i in _pts.size():
		var g: Vector3 = _pts[i]["global"]
		if cam.is_position_behind(g) or bool(_pts[i]["base"]):
			continue
		var d := cam.unproject_position(g).distance_to(mp)
		var z := cam.global_position.distance_to(g)
		if d < bd or (absf(d - bd) < 2.0 and z < bz):
			bd = d
			bz = z
			best = i
	return best


## Точки ветви от i до конца (Shift — тянуть хвост).
func _tail(i: int) -> Array:
	var key := int(_pts[i]["key"])
	var t := float(_pts[i]["t"])
	var out := []
	for j in _pts.size():
		if int(_pts[j]["key"]) == key and float(_pts[j]["t"]) >= t - 1e-5:
			out.append(j)
	return out


# ---------------- правки ----------------

func _edits() -> Array:
	return plant.bend_edits.duplicate(true)


func _find(edits: Array, key: int, t: float, kinds: Array) -> int:
	for i in edits.size():
		var e: Dictionary = edits[i]
		if int(e["key"]) == key and absf(float(e["t"]) - t) < 1e-3 and int(e.get("kind", 0)) in kinds:
			return i
	return -1


func _commit_move(idx: Array, moved: Vector3) -> void:
	var inv := plant.global_transform.affine_inverse()
	var edits := _edits()
	for i in idx:
		var p: Dictionary = _pts[i]
		var g: Vector3 = p["global"]
		var dl: Vector3 = (p["frame"] as Basis).transposed() * (inv * (g + moved) - inv * g)
		var key := int(p["key"])
		var t := float(p["t"])
		var e := _find(edits, key, t, [0, 1])
		if e >= 0:
			edits[e]["d"] = (edits[e]["d"] as Vector3) + dl
		else:
			edits.append({"key": key, "t": t, "kind": 0, "d": dl})
	_apply(edits, "сдвинуть точку изгиба" if idx.size() == 1 else "сдвинуть ветвь от точки")


func _delete_point(i: int) -> void:
	var p: Dictionary = _pts[i]
	var key := int(p["key"])
	var t := float(p["t"])
	if t >= 0.999:
		status = "конец ветви не убирается (его можно сдвинуть)"
		return
	var edits := _edits()
	var e := _find(edits, key, t, [1])
	if e >= 0:
		edits.remove_at(e)
	else:
		var m := _find(edits, key, t, [0])
		if m >= 0:
			edits.remove_at(m)
		edits.append({"key": key, "t": t, "kind": 2, "d": Vector3.ZERO})
	_hover = -1
	_apply(edits, "убрать точку изгиба")


func _reset_stem(key: int) -> void:
	var edits := _edits().filter(func(e): return int(e["key"]) != key)
	if edits.size() == plant.bend_edits.size():
		return
	_apply(edits, "сбросить правки ветви")


## Ctrl+ЛКМ: новая точка на ветви под курсором (на отрезке между точками, доля длины — по экрану).
func _add_point(cam: Camera3D, mp: Vector2) -> bool:
	var best := []
	var bd := 8.0
	for line in _lines:
		for j in range(line.size() - 1):
			var a: Vector3 = _pts[line[j]]["global"]
			var b: Vector3 = _pts[line[j + 1]]["global"]
			if cam.is_position_behind(a) or cam.is_position_behind(b):
				continue
			var sa := cam.unproject_position(a)
			var sb := cam.unproject_position(b)
			var q := Geometry2D.get_closest_point_to_segment(mp, sa, sb)
			var d := q.distance_to(mp)
			if d < bd:
				bd = d
				var u := clampf(q.distance_to(sa) / maxf(1e-3, sa.distance_to(sb)), 0.05, 0.95)
				best = [line[j], line[j + 1], u]
	if best.is_empty():
		return false
	var pa: Dictionary = _pts[best[0]]
	var pb: Dictionary = _pts[best[1]]
	var t := lerpf(float(pa["t"]), float(pb["t"]), best[2])
	var edits := _edits()
	edits.append({"key": int(pa["key"]), "t": t, "kind": 1, "d": Vector3.ZERO})
	_apply(edits, "добавить точку изгиба")
	return true


func _apply(edits: Array, what: String) -> void:
	var ur := plugin.get_undo_redo()
	var old := plant.bend_edits.duplicate(true)
	var fz := _forest_of(plant)
	ur.create_action("Terra: скелет — %s" % what)
	if not fz.is_empty():
		ur.add_do_method(fz[0], &"set_tree_edits", fz[1], fz[2], edits)
		ur.add_undo_method(fz[0], &"set_tree_edits", fz[1], fz[2], old)
	else:
		var te: Array[Dictionary] = []
		te.assign(edits)
		var to: Array[Dictionary] = []
		to.assign(old)
		ur.add_do_property(plant, &"bend_edits", te)
		ur.add_undo_property(plant, &"bend_edits", to)
	ur.add_do_method(self, &"_mark_dirty")
	ur.add_undo_method(self, &"_mark_dirty")
	ur.commit_action()


func _mark_dirty() -> void:
	_dirty = true
