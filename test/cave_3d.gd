extends SceneTree
## Карст и пещеры в 3D. xvfb-run … -s test/cave_3d.gd -- out.png [surface|cast|mouth|inside|tube]
##   surface — плато с воронками и увалами; cast — «слепок» ходов пещеры (стены изнутри, цвет — глубина);
##   mouth — выход пещеры к источнику на склоне долины; inside — в ходе с налобным фонарём; tube — слепок лавовой трубки.
var _n := 0
var _out := ""
const N := 300
const CELL := 2.0


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0]
	var mode := a[1] if a.size() > 1 else "cast"
	var core = TerraNative.core()
	var h := _plateau(mode == "tube" or mode == "tubein")
	var res := {}
	if mode == "tube" or mode == "tubein":
		res = core.call("lava_tube", h, N, N, {"cell": CELL, "x": 80.0, "z": 300.0, "length": 900.0, "r": 5.0,
			"roof": 4.0, "skylights": 5.0, "sinuosity": 0.4, "seed": 3})
	else:
		var k: Dictionary = core.call("karst_surface", h, N, N, {"cell": CELL, "density": 110.0, "r_min": 4.0,
			"r_max": 24.0, "uvala": 0.35, "seed": 2})
		h = k["heights"]
		var dl: PackedFloat32Array = k["dolines"]
		var order := []
		for q in range(0, dl.size(), 4):
			order.append(q)
		order.sort_custom(func(x, y): return dl[x + 2] > dl[y + 2])
		var inl := PackedFloat32Array()
		for q in order.slice(0, 8):
			inl.append_array([dl[q], dl[q + 1], dl[q + 2] * dl[q + 2] / 100.0])
		res = core.call("cave_network", h, N, N, {"cell": CELL, "js": 22.0, "bed": 8.0, "dip": 2.0, "dip_dir": 200.0,
			"roof": 10.0, "depth": 90.0, "r_min": 1.0, "r_max": 4.5, "inlets": inl, "seed": 4, "chambers": 0.6,
			"levels": 3 if mode in ["levels", "mouths", "stream"] else 1, "level_drop": 22.0})
	print("length ", res.get("length"), " segs ", (res["segs"] as PackedFloat32Array).size() / 8)
	var root := Node3D.new()
	get_root().add_child(root)
	var half := N * CELL * 0.5
	var feats := TerraCaves.features(res, Vector3(half, 0, half), {} if mode in ["cast", "tube", "levels"] else TerraCaves.DECOR)
	var cam := Camera3D.new()
	cam.far = 5000.0
	cam.fov = 55.0
	root.add_child(cam)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35, -130, 0)
	sun.light_energy = 1.2
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 1500.0
	root.add_child(sun)
	var we := WorldEnvironment.new()
	var en := Environment.new()
	en.background_mode = Environment.BG_COLOR
	en.background_color = Color(0.62, 0.74, 0.88)
	en.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	en.ambient_light_color = Color(0.55, 0.6, 0.7)
	en.ambient_light_energy = 0.35
	we.environment = en
	root.add_child(we)
	var sp: Vector3 = res.get("spring", Vector3()) - Vector3(half, 0, half)
	match mode:
		"surface":
			root.add_child(_terrain_mesh(h, Rect2()))
			sun.rotation_degrees = Vector3(-22, -120, 0)
			cam.look_at_from_position(Vector3(-120, 520, 330), Vector3(0, 280, 20))
		"cast", "tube", "levels":
			var lo := INF
			var hi := -INF
			for f in feats:
				lo = minf(lo, (f["a"] as Vector3).y)
				hi = maxf(hi, (f["a"] as Vector3).y)
			_cave_meshes(root, feats, h, 1.0, true, lo, hi, Rect2())
			var c := Vector3(0, (lo + hi) * 0.5, 0)
			if mode == "tube":
				cam.look_at_from_position(Vector3(-60, hi + 120, 200), Vector3(30, lo, 0))
			else:
				cam.look_at_from_position(Vector3(-120, hi + 150, 330), c + Vector3(80, 0, 120))
			en.background_color = Color(0.1, 0.1, 0.12)
			sun.shadow_enabled = false
		"chamber", "tubein":
			# зал (или лавовая трубка изнутри): фонарь, натёки, глыбы, ровное дно
			var cc := Vector3.ZERO
			var cr := 0.0
			var ax := Vector3.FORWARD
			if mode == "chamber":
				for f in feats:
					if f["kind"] == "chamber" and f["r"] > cr:
						cr = f["r"]
						cc = f["a"]
			else:
				var f0: Dictionary = feats[feats.size() / 2]
				cc = f0["a"]
				cr = f0["r"]
				ax = ((f0["b"] as Vector3) - (f0["a"] as Vector3)).normalized()
			var area := Rect2(floorf(cc.x / 32.0) * 32.0 - 32.0, floorf(cc.z / 32.0) * 32.0 - 32.0, 96.0, 96.0)
			_cave_meshes(root, feats, h, 0.25, false, 0.0, 0.0, area)
			var eye: Vector3
			var look: Vector3
			if mode == "chamber":
				eye = cc + Vector3(cr * 0.75, -cr * 0.25, cr * 0.2)
				look = cc + Vector3(-cr * 0.5, -cr * 0.45, -cr * 0.1)
			else:
				eye = cc - ax * 6.0 + Vector3(0, -0.3, 0)
				look = cc + ax * 20.0 + Vector3(0, -0.6, 0)
			cam.fov = 75.0
			cam.look_at_from_position(eye, look)
			var lamp := OmniLight3D.new()
			lamp.omni_range = 60.0
			lamp.light_energy = 3.0
			lamp.shadow_enabled = true
			lamp.position = eye + Vector3(0.4, 0.6, 0.2)
			root.add_child(lamp)
			en.ambient_light_energy = 0.03
			sun.visible = false
		"mouth", "inside", "mouths", "stream":
			# у источника: куски с настоящим рельефом, вокруг — карта высот (ярусы — все устья)
			var area := Rect2(floorf(sp.x / 32.0) * 32.0 - 32.0, floorf(sp.z / 32.0) * 32.0 - 32.0, 96.0, 96.0)
			for m in (res.get("springs", PackedVector3Array()) as PackedVector3Array):
				var mm := m - Vector3(half, 0, half)
				area = area.merge(Rect2(floorf(mm.x / 32.0) * 32.0 - 32.0, floorf(mm.z / 32.0) * 32.0 - 32.0, 96.0, 96.0))
			var rects := _cave_meshes(root, feats, h, 0.5, false, 0.0, 0.0, area)
			root.add_child(_terrain_mesh(h, Rect2(), rects))
			var axis := _spring_axis(feats, sp)
			if mode == "mouth" or mode == "mouths":
				var out := Vector3(-axis.x, 0, -axis.z).normalized()
				var eye := sp + out * (22.0 if mode == "mouth" else 70.0)
				eye.y = _h(h, eye.x + half, eye.z + half) + (2.0 if mode == "mouth" else 12.0)
				cam.fov = 65.0
				cam.look_at_from_position(eye, sp + Vector3(0, 0.5 if mode == "mouth" else 18.0, 0))
				sun.rotation_degrees = Vector3(-25, rad_to_deg(atan2(out.x, out.z)) + 20.0, 0)
			else:
				var eye := sp + axis * 16.0 + Vector3(0, -1.2, 0)
				var look := sp + axis * 40.0 + Vector3(0, -3.0, 0)
				if mode == "stream":
					# вдоль ручья, по течению, над водой
					var st: Array = feats.filter(func(f): return f["kind"] == "stream" \
						and (f["a"] as Vector3).distance_to(sp) > 18.0 and (f["a"] as Vector3).distance_to(sp) < 40.0)
					var f0: Dictionary = st[0]
					var sa: Vector3 = f0["a"]
					var sb: Vector3 = f0["b"]
					var d := (sb - sa).normalized()
					var wy := sa.y - float(f0["r"]) + float(f0["water"])
					eye = Vector3(sa.x, wy + 1.4, sa.z) - d * 3.0
					look = Vector3(sb.x, wy + 0.3, sb.z) + d * 8.0
				cam.fov = 75.0
				cam.look_at_from_position(eye, look)
				var lamp := OmniLight3D.new()
				lamp.omni_range = 40.0
				lamp.light_energy = 2.5
				lamp.shadow_enabled = true
				lamp.position = eye + Vector3(0.3, 0.4, 0)
				root.add_child(lamp)
				en.ambient_light_energy = 0.02
	cam.make_current()


## Направление хода внутрь от источника.
func _spring_axis(feats: Array, sp: Vector3) -> Vector3:
	for f in feats:
		if f["kind"] == "spring" and (f["b"] as Vector3).distance_to(sp) < 0.1:
			return ((f["a"] as Vector3) - (f["b"] as Vector3)).normalized()
	return Vector3.FORWARD


static func _h(h: PackedFloat32Array, x: float, z: float) -> float:
	var fx := clampf(x / CELL, 0.0, N - 1.001)
	var fz := clampf(z / CELL, 0.0, N - 1.001)
	var i := int(fx)
	var j := int(fz)
	var ax := fx - i
	var az := fz - j
	return lerpf(lerpf(h[j * N + i], h[j * N + i + 1], ax), lerpf(h[(j + 1) * N + i], h[(j + 1) * N + i + 1], ax), az)


func _terrain_mesh(h: PackedFloat32Array, hole: Rect2, holes: Array = []) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := N * CELL * 0.5
	for j in N - 1:
		for i in N - 1:
			var cx := i * CELL - half + CELL * 0.5
			var cz := j * CELL - half + CELL * 0.5
			if hole.has_area() and hole.grow(-0.01).has_point(Vector2(cx, cz)):
				continue
			var skip := false
			for hr in holes:
				if (hr as Rect2).grow(-0.01).has_point(Vector2(cx, cz)):
					skip = true
					break
			if skip:
				continue
			for q in [[i, j], [i + 1, j], [i, j + 1], [i + 1, j], [i + 1, j + 1], [i, j + 1]]:
				var k: int = q[1] * N + q[0]
				st.set_color(Color(0.42, 0.5, 0.3).lerp(Color(0.62, 0.6, 0.55), clampf((h[k] - 240.0) / 80.0, 0.0, 1.0)))
				st.add_vertex(Vector3(q[0] * CELL - half, h[k], q[1] * CELL - half))
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.95
	mi.material_override = m
	return mi


## Куски-кубы по признакам (как TerraCaves.place) → сетки voxel_build. cast — рельеф «бесконечно» высок: видны только
## стены ходов (изнутри, двусторонне), цвет по глубине; иначе — настоящий рельеф (area — только в этом прямоугольнике).
func _cave_meshes(root: Node3D, feats: Array, h: PackedFloat32Array, cell: float, cast: bool, lo: float, hi: float,
		area: Rect2) -> Array:
	var surf_rects := []
	var holder := Node3D.new()
	var half := N * CELL * 0.5
	var list := feats
	if area.has_area():
		list = feats.filter(func(f): return area.grow(10.0).has_point(Vector2((f["a"] as Vector3).x, (f["a"] as Vector3).z)) \
			or (f["shape"] == "capsule" and area.grow(10.0).has_point(Vector2((f["b"] as Vector3).x, (f["b"] as Vector3).z))))
	var hf := func(x: float, z: float) -> float: return 1.0e5 if cast else _h(h, x + half, z + half)
	var r := TerraCaves.place(holder, list, 32.0, cell, 2000, null, hf)
	var core = TerraNative.core()
	var mat := StandardMaterial3D.new()
	mat.roughness = 0.9
	if cast:
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.vertex_color_use_as_albedo = true
	else:
		mat.albedo_color = Color(0.6, 0.57, 0.52)
	var tris := 0
	var speleo := 0
	for ch in r["new"]:
		var c: TerraVoxelChunk = ch
		var d := c.dims()
		var hs := PackedFloat32Array()
		hs.resize((d.x + 1) * (d.z + 1))
		for k in d.z + 1:
			for i in d.x + 1:
				var wx := c.position.x + i * c.cell
				var wz := c.position.z + k * c.cell
				if area.has_area() and not area.has_point(Vector2(wx, wz)) and not cast:
					hs[k * (d.x + 1) + i] = hf.call(wx, wz) - c.position.y
				else:
					hs[k * (d.x + 1) + i] = hf.call(wx, wz) - c.position.y
		if area.has_area() and not area.intersects(Rect2(c.position.x, c.position.z, c.size.x, c.size.z)):
			continue
		# кусок с поверхностью рельефа — карта высот здесь не рисуется
		var hmin := INF
		var hmax := -INF
		for v in hs:
			hmin = minf(hmin, v)
			hmax = maxf(hmax, v)
		if hmax > 0.0 and hmin < c.size.y:
			surf_rects.append(Rect2(c.position.x, c.position.z, c.size.x - c.cell, c.size.z - c.cell))
		var b: Dictionary = core.call("voxel_build", {"nx": d.x, "ny": d.y, "nz": d.z, "cell": c.cell, "origin": Vector3.ZERO,
			"heights": hs, "ops": c.native_ops(), "noise_origin": c.position, "return_density": true})
		if not cast and c.speleothems > 0.0:
			var sp: Dictionary = core.call("speleothems", b["density"], d, c.cell, {"world": c.position,
				"density": c.speleothems, "own": Vector2(c.size.x - c.cell, c.size.z - c.cell), "lava": c.speleo_lava, "seed": 7})
			if int(sp["count"]) > 0:
				var sa := []
				sa.resize(Mesh.ARRAY_MAX)
				sa[Mesh.ARRAY_VERTEX] = sp["pos"]
				sa[Mesh.ARRAY_NORMAL] = sp["nrm"]
				sa[Mesh.ARRAY_INDEX] = sp["idx"]
				var sm := ArrayMesh.new()
				sm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sa)
				var smi := MeshInstance3D.new()
				smi.mesh = sm
				smi.material_override = TerraVoxelChunk.speleo_material(c.speleo_lava)
				smi.position = c.position
				root.add_child(smi)
				speleo += int(sp["count"])
		var pos: PackedVector3Array = b["pos"]
		if pos.is_empty() or (b["idx"] as PackedInt32Array).is_empty():
			continue
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = pos
		arr[Mesh.ARRAY_NORMAL] = b["nrm"]
		arr[Mesh.ARRAY_INDEX] = b["idx"]
		if cast:
			var cols := PackedColorArray()
			cols.resize(pos.size())
			for q in pos.size():
				var t := clampf((pos[q].y + c.position.y - lo) / maxf(1.0, hi - lo), 0.0, 1.0)
				cols[q] = Color(0.2, 0.45, 0.95).lerp(Color(0.95, 0.75, 0.35), t)
			arr[Mesh.ARRAY_COLOR] = cols
		var am := ArrayMesh.new()
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		tris += (b["idx"] as PackedInt32Array).size() / 3
		var mi := MeshInstance3D.new()
		mi.mesh = am
		mi.material_override = mat
		mi.position = c.position
		root.add_child(mi)
	if not cast:
		var wm := TerraCaves.water_mesh(list)
		if wm != null:
			var wi := MeshInstance3D.new()
			wi.mesh = wm
			wi.material_override = TerraCaves.water_material()
			root.add_child(wi)
	print("chunks ", (r["new"] as Array).size(), " tris ", tris, " speleothems ", speleo)
	holder.free()
	return surf_rects


func _process(_d: float) -> bool:
	_n += 1
	if _n == 6:
		get_root().get_texture().get_image().save_png(_out)
		print("saved ", _out)
		return true
	return false


static func _plateau(slope: bool) -> PackedFloat32Array:
	var h := PackedFloat32Array()
	h.resize(N * N)
	var g := FastNoiseLite.new()
	g.seed = 5
	g.frequency = 0.004
	var g2 := FastNoiseLite.new()
	g2.seed = 6
	g2.frequency = 0.03
	for j in N:
		for i in N:
			var x := i * CELL
			var z := j * CELL
			var v: float
			if slope:
				v = 400.0 - x * 0.12 + g.get_noise_2d(x, z) * 6.0 + g2.get_noise_2d(x, z) * 0.8
			else:
				v = 300.0 + g.get_noise_2d(x, z) * 25.0 + g2.get_noise_2d(x, z) * 0.5
				v -= 70.0 * exp(-pow((z - 560.0) / 70.0, 2.0)) * smoothstep(0.0, 300.0, x)
			h[j * N + i] = v
	return h
