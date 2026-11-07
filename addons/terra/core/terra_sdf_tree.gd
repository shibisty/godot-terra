@tool
class_name TerraSdfTree
extends RefCounted
## V0.4 / V1: ствол, толстые ветви и корни одним SDF (terracore sdf_mesh_lines: гладкое объединение конусов вдоль
## осей, гребни-желоба по сечению с закруткой, наплывы) → сетка без швов на стыках. Кора — шейдер
## terra_trunk_pom.gdshader (объём TerraVolume, POM, uv по углу вокруг оси — без развёртки).
## Эталон V1 — старый кривой можжевельник (по картинке SpeedTree пользователя): ствол-арка, второй ствол,
## корни-подпорки, длинная ветвь вбок, обломанные сучки.

## Линии: [{pts: PackedFloat32Array (x, y, z, r), flute_amp, flute_n, twist, r_ref}] → ArrayMesh (CUSTOM0..2).
static func build(lines: Array, params := {}) -> Dictionary:
	var core := TerraNative.core()
	if core == null or not core.has_method("sdf_mesh_lines"):
		return {}
	var r: Dictionary = core.call("sdf_mesh_lines", lines, params)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = r["pos"]
	arr[Mesh.ARRAY_NORMAL] = r["nrm"]
	arr[Mesh.ARRAY_CUSTOM0] = r["c0"]
	arr[Mesh.ARRAY_CUSTOM1] = r["c1"]
	arr[Mesh.ARRAY_CUSTOM2] = r["c2"]
	arr[Mesh.ARRAY_CUSTOM3] = r["c3"]
	arr[Mesh.ARRAY_INDEX] = r["idx"]
	var fmt := (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) \
		| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT) \
		| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT) \
		| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT)
	var m := ArrayMesh.new()
	if (r["idx"] as PackedInt32Array).size() > 0:
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, fmt)
	return {"mesh": m, "verts": (r["pos"] as PackedVector3Array).size(), "tris": (r["idx"] as PackedInt32Array).size() / 3,
		"blocks": r["blocks"], "ms": r["ms"]}


## Линия по контрольным точкам (Катмулл — Ром) с шагом step, радиус — по точкам; wobble — извилистость (м).
static func _line(ctrl: Array, step: float, wobble: float, seed: int, extra := {}) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var pts := PackedFloat32Array()
	var n := ctrl.size()
	var ph := Vector3(rng.randf() * 10.0, rng.randf() * 10.0, rng.randf() * 10.0)
	var total := 0.0
	for i in n - 1:
		total += (ctrl[i + 1][0] as Vector3).distance_to(ctrl[i][0])
	var s := 0.0
	for i in n - 1:
		var p0: Vector3 = ctrl[maxi(0, i - 1)][0]
		var p1: Vector3 = ctrl[i][0]
		var p2: Vector3 = ctrl[i + 1][0]
		var p3: Vector3 = ctrl[mini(n - 1, i + 2)][0]
		var r1: float = ctrl[i][1]
		var r2: float = ctrl[i + 1][1]
		var k := maxi(2, ceili(p1.distance_to(p2) / step))
		for j in k:
			if i < n - 2 and j == k:
				continue
			var t := float(j) / k
			var p := 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t * t
				+ (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t * t * t)
			var sl := s + p1.distance_to(p2) * t
			var fade := minf(1.0, sl / 0.3)
			p += Vector3(sin(sl * 2.3 + ph.x) + 0.5 * sin(sl * 5.1 + ph.y), 0.4 * sin(sl * 3.7 + ph.z),
				cos(sl * 2.9 + ph.y) + 0.5 * sin(sl * 4.3 + ph.x)) * wobble * fade
			pts.append_array([p.x, p.y, p.z, lerpf(r1, r2, t)])
		s += p1.distance_to(p2)
	var last: Vector3 = ctrl[n - 1][0]
	pts.append_array([last.x, last.y, last.z, ctrl[n - 1][1]])
	var d := {"pts": pts, "flute_amp": 0.0, "flute_n": 0, "twist": 0.0}
	d.merge(extra, true)
	return d


## Эталон: старый можжевельник (≈ 4 × 2.5 × 3 м). Ось Y — вверх, земля — y = 0.
static func juniper_reference(seed := 1) -> Array:
	var L := []
	var trunk := {"flute_amp": 0.26, "flute_n": 6, "twist": 1.6}
	var limb := {"flute_amp": 0.14, "flute_n": 5, "twist": 1.2}
	var root := {"flute_amp": 0.08, "flute_n": 4, "twist": 0.5}
	# ствол-арка: от земли слева, вверх, дугой вправо и вниз, укореняется
	L.append(_line([[Vector3(-0.9, -0.15, 0.0), 0.476], [Vector3(-0.85, 0.5, 0.05), 0.406], [Vector3(-0.55, 1.35, 0.1), 0.336],
		[Vector3(0.1, 1.75, 0.05), 0.280], [Vector3(0.7, 1.35, -0.05), 0.280], [Vector3(0.95, 0.6, 0.0), 0.322],
		[Vector3(1.0, -0.15, 0.05), 0.420]], 0.05, 0.06, seed, trunk))
	# второй ствол: от правого корня вверх, обломан
	L.append(_line([[Vector3(1.25, -0.15, 0.3), 0.448], [Vector3(1.3, 0.6, 0.35), 0.378], [Vector3(1.2, 1.4, 0.3), 0.280],
		[Vector3(1.35, 2.0, 0.25), 0.210], [Vector3(1.55, 2.25, 0.2), 0.140]], 0.05, 0.05, seed + 1, trunk.merged({"broken": 0.9})))
	# длинная ветвь от вершины арки влево вниз (несёт крону)
	L.append(_line([[Vector3(-0.2, 1.7, 0.05), 0.188], [Vector3(-1.0, 1.65, -0.2), 0.150], [Vector3(-1.9, 1.3, -0.4), 0.112],
		[Vector3(-2.7, 0.9, -0.3), 0.075], [Vector3(-3.4, 0.7, -0.1), 0.044]], 0.05, 0.08, seed + 2, limb))
	# ветви вверх от арки и второго ствола
	L.append(_line([[Vector3(0.3, 1.7, 0.0), 0.150], [Vector3(0.4, 2.2, -0.2), 0.112], [Vector3(0.2, 2.6, -0.3), 0.075],
		[Vector3(0.35, 2.9, -0.2), 0.044]], 0.05, 0.06, seed + 3, limb))
	L.append(_line([[Vector3(1.3, 1.7, 0.3), 0.125], [Vector3(0.9, 2.2, 0.6), 0.088], [Vector3(0.6, 2.5, 0.9), 0.050]],
		0.05, 0.05, seed + 4, limb))
	# обломанные сучки
	L.append(_line([[Vector3(-0.7, 1.2, 0.15), 0.08], [Vector3(-1.0, 1.25, 0.45), 0.065]], 0.04, 0.02, seed + 5, limb.merged({"broken": 1.2})))
	L.append(_line([[Vector3(0.9, 1.0, 0.0), 0.07], [Vector3(1.25, 1.05, -0.3), 0.055]], 0.04, 0.02, seed + 6, limb.merged({"broken": 1.2})))
	# корни-подпорки: расходятся по земле, местами уходят в неё
	var rr := [[Vector3(-0.9, 0.05, 0.0), [Vector3(-1.5, 0.0, 0.4), Vector3(-2.1, -0.08, 0.7)]],
		[Vector3(-0.9, 0.05, 0.0), [Vector3(-1.4, 0.02, -0.5), Vector3(-1.8, -0.1, -1.0)]],
		[Vector3(-0.85, 0.05, 0.0), [Vector3(-0.4, 0.0, 0.6), Vector3(-0.1, -0.08, 1.0)]],
		[Vector3(1.0, 0.05, 0.05), [Vector3(0.6, 0.0, 0.6), Vector3(0.3, -0.06, 1.1)]],
		[Vector3(1.25, 0.05, 0.3), [Vector3(1.8, 0.0, 0.6), Vector3(2.3, -0.08, 0.9)]],
		[Vector3(1.25, 0.05, 0.3), [Vector3(1.6, 0.02, -0.2), Vector3(2.0, -0.1, -0.6)]],
		[Vector3(1.0, 0.05, 0.05), [Vector3(1.1, 0.0, -0.5), Vector3(0.9, -0.08, -1.0)]]]
	for i in rr.size():
		var e: Array = rr[i]
		var p0: Vector3 = e[0]
		var p1: Vector3 = e[1][0] + Vector3(0, 0.12, 0)        # корень выгибается над землёй
		var p2: Vector3 = (e[1][1] as Vector3) * 1.3
		p2.y = -0.3                                              # кончик уходит в землю
		var p15 := p1.lerp(p2, 0.6)
		p15.y = 0.03                                             # до того стелется по земле
		p1.y = 0.07
		L.append(_line([[p0, 0.24], [p0.lerp(p1, 0.5) + Vector3(0, 0.06, 0), 0.17], [p1, 0.13], [p15, 0.1], [p2, 0.07]],
			0.04, 0.06, seed + 10 + i, root))
	return L
