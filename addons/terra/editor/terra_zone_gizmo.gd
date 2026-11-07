@tool
extends EditorNode3DGizmoPlugin
## Гизмо зоны растений (TerraPlantZone): контур окраски, положенный на рельеф (как контур в UE). Выделенная
## зона — ярко-оранжевым, прочие — приглушённо. Пустая зона — крест в её начале (сюда красить).

var plugin: EditorPlugin = null


func _init() -> void:
	create_material("zone", Color(1.0, 0.55, 0.1), false, true)
	create_material("zone_sel", Color(1.0, 0.75, 0.2), false, true)
	create_material("zone_dim", Color(1.0, 0.6, 0.2, 0.35), false, true)


func _get_gizmo_name() -> String:
	return "TerraPlantZone"


func _has_gizmo(node: Node3D) -> bool:
	return node is TerraPlantZone


func _redraw(gizmo: EditorNode3DGizmo) -> void:
	gizmo.clear()
	var z := gizmo.get_node_3d() as TerraPlantZone
	if z == null or not z.is_inside_tree() or z.forest() == null:
		return
	var f := z.forest()
	var t := f.terrain()
	var sel := false
	if Engine.is_editor_hint():
		sel = EditorInterface.get_selection().get_selected_nodes().has(z)
	if not sel and not z.highlight and not f.show_zones:
		return
	var inv := z.global_transform.affine_inverse()
	var fx := f.global_transform
	var hc := {}
	var drape := func(lx: float, lz: float) -> Vector3:
		var k := Vector2(lx, lz)
		if hc.has(k):
			return hc[k]
		var fp: Vector3 = z._xf * Vector3(lx, 0.0, lz)
		var g: Vector3 = fx * fp
		if t != null and t.world != null:
			var tl := t.to_local(g)
			var w := t.local_to_world(Vector3(tl.x, 0.0, tl.z))
			var h := float(t.world.height_at(w[0], w[2]))
			if not is_nan(h):
				tl.y = h - float(t.local_to_world(Vector3.ZERO)[1]) + 0.5
				g = t.to_global(tl)
		var r := inv * g
		hc[k] = r
		return r
	var lines := PackedVector3Array()
	var C := TerraPlantZone.CELL
	var N := TerraPlantZone.CHUNK
	for key in z.raster:
		var c := TerraPlantZone.kparse(key)
		var a: PackedByteArray = z.raster[key]
		for j in N:
			for i in N:
				if a[j * N + i] == 0:
					continue
				var gx := c.x * N + i
				var gz := c.y * N + j
				var x0 := gx * C
				var z0 := gz * C
				# граница — там, где сосед свободен
				if not _cov(z, a, i - 1, j, gx - 1, gz):
					lines.append(drape.call(x0, z0)); lines.append(drape.call(x0, z0 + C))
				if not _cov(z, a, i + 1, j, gx + 1, gz):
					lines.append(drape.call(x0 + C, z0)); lines.append(drape.call(x0 + C, z0 + C))
				if not _cov(z, a, i, j - 1, gx, gz - 1):
					lines.append(drape.call(x0, z0)); lines.append(drape.call(x0 + C, z0))
				if not _cov(z, a, i, j + 1, gx, gz + 1):
					lines.append(drape.call(x0, z0 + C)); lines.append(drape.call(x0 + C, z0 + C))
	if lines.is_empty():
		# пустая зона: крест 10 м в её начале
		for d in [Vector2(5, 0), Vector2(0, 5)]:
			lines.append(drape.call(-d.x, -d.y))
			lines.append(drape.call(d.x, d.y))
	gizmo.add_lines(lines, get_material("zone_sel" if sel else ("zone" if z.highlight else "zone_dim"), gizmo))


func _cov(z: TerraPlantZone, a: PackedByteArray, i: int, j: int, gx: int, gz: int) -> bool:
	var N := TerraPlantZone.CHUNK
	if i >= 0 and j >= 0 and i < N and j < N:
		return a[j * N + i] != 0
	return z.covered_local((gx + 0.5) * TerraPlantZone.CELL, (gz + 0.5) * TerraPlantZone.CELL)
