@tool
class_name BpMaterialMeshIO
extends RefCounted
## Свои меши для просмотра материалов: чтение OBJ и glTF (.glb, .gltf), библиотека <папка данных BpPaths>/meshes, экспорт .glb (меш со
## следами и картами материала) и .obj (только геометрия). Как в вебе: меш ставится в начало координат и
## масштабируется так, что его самая большая сторона - 2 (размер сферы просмотра); V развёртки - вверх, как в OBJ
## (у glTF V = 0 сверху картинки). Порт material-editor/src/mesh/io.ts (чтение OBJ - то же правило: v, vt, vn, f
## веерами, отрицательные индексы; группы и материалы пропускаются); glTF читает и пишет GLTFDocument Godot.

static var LIBRARY: String:
	get:
		return BpPaths.dir("meshes")

## Ошибки чтения: коды веба (app.meshBad_<код>).
const BAD_EMPTY := "empty"
const BAD_FORMAT := "format"


## Меш из файла: { mesh: ArrayMesh } или { error: код }.
static func import_file(path: String) -> Dictionary:
	var ext := path.get_extension().to_lower()
	var data: Dictionary
	if ext == "obj":
		data = parse_obj(FileAccess.get_file_as_string(path))
	elif ext == "glb" or ext == "gltf":
		data = _parse_gltf(path)
	else:
		return {"error": BAD_FORMAT}
	if data.has("error"):
		return data
	return {"mesh": _to_mesh(fit(data, 2.0))}


## Wavefront OBJ -> { pos, nor (или пусто), uv (V вверх), idx (против часовой стрелки) } или { error }.
static func parse_obj(text: String) -> Dictionary:
	var v := PackedFloat32Array()
	var vt := PackedFloat32Array()
	var vn := PackedFloat32Array()
	var pos := PackedVector3Array()
	var uv := PackedVector2Array()
	var nor := PackedVector3Array()
	var idx := PackedInt32Array()
	var seen := {}
	var normals := true
	var bad := false
	for raw in text.split("\n"):
		var line := raw.strip_edges()
		if line == "" or line.begins_with("#"):
			continue
		var parts := line.split(" ", false)
		match parts[0]:
			"v":
				if parts.size() < 4:
					return {"error": BAD_FORMAT}
				v.append_array([parts[1].to_float(), parts[2].to_float(), parts[3].to_float()])
			"vt":
				vt.append_array([parts[1].to_float(), parts[2].to_float() if parts.size() > 2 else 0.0])
			"vn":
				vn.append_array([parts[1].to_float(), parts[2].to_float(), parts[3].to_float()])
			"f":
				var f: Array = []
				for token in parts.slice(1):
					if seen.has(token):
						f.append(seen[token])
						continue
					var abc := token.split("/")
					var pi := _obj_index(abc[0], v.size() / 3)
					var ti := _obj_index(abc[1] if abc.size() > 1 else "", vt.size() / 2)
					var ni := _obj_index(abc[2] if abc.size() > 2 else "", vn.size() / 3)
					if pi < 0 or pi * 3 >= v.size():
						bad = true
						break
					pos.append(Vector3(v[pi * 3], v[pi * 3 + 1], v[pi * 3 + 2]))
					uv.append(Vector2(vt[ti * 2], vt[ti * 2 + 1]) if ti >= 0 and ti * 2 + 1 < vt.size() else Vector2.ZERO)
					if ni >= 0 and ni * 3 + 2 < vn.size():
						nor.append(Vector3(vn[ni * 3], vn[ni * 3 + 1], vn[ni * 3 + 2]))
					else:
						normals = false
						nor.append(Vector3.ZERO)
					seen[token] = pos.size() - 1
					f.append(pos.size() - 1)
				if bad:
					return {"error": BAD_FORMAT}
				for i in range(1, f.size() - 1):
					idx.append_array([f[0], f[i], f[i + 1]])
	if idx.is_empty():
		return {"error": BAD_EMPTY}
	return {"pos": pos, "nor": nor if normals else PackedVector3Array(), "uv": uv, "idx": idx}


static func _obj_index(s: String, n: int) -> int:
	if not s.is_valid_int():
		return -1
	var i := s.to_int()
	return n + i if i < 0 else i - 1


## glTF 2.0 через GLTFDocument: все примитивы всех узлов-мешей с их преобразованиями; первая развёртка.
static func _parse_gltf(path: String) -> Dictionary:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		return {"error": BAD_FORMAT}
	var root := doc.generate_scene(state)
	if root == null:
		return {"error": BAD_FORMAT}
	var out := {"pos": PackedVector3Array(), "nor": PackedVector3Array(), "uv": PackedVector2Array(), "idx": PackedInt32Array()}
	_collect(root, Transform3D.IDENTITY, out)
	root.free()
	if out["idx"].is_empty():
		return {"error": BAD_EMPTY}
	return out


static func _collect(node: Node, parent: Transform3D, out: Dictionary) -> void:
	var xf := parent
	if node is Node3D:
		xf = parent * (node as Node3D).transform
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		var mesh: Mesh = (node as MeshInstance3D).mesh
		var nbasis := xf.basis.inverse().transposed()
		for s in mesh.get_surface_count():
			if mesh.surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var a := mesh.surface_get_arrays(s)
			var vp: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var vn: Variant = a[Mesh.ARRAY_NORMAL]
			var vt: Variant = a[Mesh.ARRAY_TEX_UV]
			var ix: Variant = a[Mesh.ARRAY_INDEX]
			var base: int = out["pos"].size()
			for i in vp.size():
				out["pos"].append(xf * vp[i])
				out["nor"].append((nbasis * vn[i]).normalized() if vn is PackedVector3Array and i < vn.size() else Vector3.ZERO)
				# у Godot UV - как в glTF (V = 0 сверху), это и есть UV мешей просмотра
				out["uv"].append(vt[i] if vt is PackedVector2Array and i < vt.size() else Vector2.ZERO)
			var tri := PackedInt32Array(ix) if ix is PackedInt32Array and not ix.is_empty() else PackedInt32Array(range(vp.size()))
			# треугольники Godot - по часовой стрелке; здесь - против (как у OBJ и мешей веба)
			for i in range(0, tri.size() - 2, 3):
				out["idx"].append_array([base + tri[i], base + tri[i + 2], base + tri[i + 1]])
				out["gltf"] = true
	for c in node.get_children():
		_collect(c, xf, out)


## В начало координат, самая большая сторона - size; нормали - если их нет.
static func fit(d: Dictionary, size: float) -> Dictionary:
	var pos: PackedVector3Array = d["pos"]
	var box := AABB(pos[0], Vector3.ZERO)
	for p in pos:
		box = box.expand(p)
	var k := size / maxf(box.size[box.size.max_axis_index()], 1e-9)
	var c := box.get_center()
	var out := PackedVector3Array()
	out.resize(pos.size())
	for i in pos.size():
		out[i] = (pos[i] - c) * k
	var r := d.duplicate()
	r["pos"] = out
	if d["nor"].size() != pos.size() or d["nor"].has(Vector3.ZERO):
		r["nor"] = compute_normals(out, d["idx"])
	return r


## Нормали вершин: сумма нормалей граней (взвешенных площадью).
static func compute_normals(pos: PackedVector3Array, idx: PackedInt32Array) -> PackedVector3Array:
	var n := PackedVector3Array()
	n.resize(pos.size())
	for i in range(0, idx.size() - 2, 3):
		var f := (pos[idx[i + 1]] - pos[idx[i]]).cross(pos[idx[i + 2]] - pos[idx[i]])
		for j in 3:
			n[idx[i + j]] += f
	for i in n.size():
		n[i] = n[i].normalized() if n[i].length_squared() > 0 else Vector3.UP
	return n


## Данные (UV: OBJ - V вверх, glTF - как в Godot) -> меш просмотра.
static func _to_mesh(d: Dictionary) -> ArrayMesh:
	var uv := PackedVector2Array(d["uv"])
	if not d.get("gltf", false):
		for i in uv.size():
			uv[i] = Vector2(uv[i].x, 1.0 - uv[i].y)
	return BpShaderPreview._make(d["pos"], d["nor"], uv, d["idx"])


# ---------------------------------------------------------------------------- библиотека

static func names() -> Array:
	var out: Array = []
	if DirAccess.dir_exists_absolute(LIBRARY):
		for f in DirAccess.get_files_at(LIBRARY):
			if f.ends_with(".res"):
				out.append(f.get_basename())
	out.sort()
	return out


## Сохранить в библиотеку под именем файла (без расширения); возвращает имя.
static func store(name: String, mesh: ArrayMesh) -> String:
	DirAccess.make_dir_recursive_absolute(LIBRARY)
	var n := name.strip_edges().validate_filename()
	if n == "":
		n = "mesh"
	ResourceSaver.save(mesh, LIBRARY.path_join(n + ".res"))
	return n


static func load_mesh(name: String) -> ArrayMesh:
	var path := LIBRARY.path_join(name.validate_filename() + ".res")
	if not FileAccess.file_exists(path):
		return null
	return ResourceLoader.load(path, "ArrayMesh", ResourceLoader.CACHE_MODE_IGNORE) as ArrayMesh


static func remove(name: String) -> void:
	var path := LIBRARY.path_join(name.validate_filename() + ".res")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


# ---------------------------------------------------------------------------- экспорт

## Меш, сдвинутый картой следов по нормали (rim − depth в UV веба, билинейно, как сэмплирует GPU) - путь «CPU» веба:
## только следы, без смещения из графа. y_up: земля (z вверх в объектном пространстве) - в ось Y вверх.
static func displaced(mesh: Mesh, deform: BpDeformMap, y_up: bool) -> Dictionary:
	var a := mesh.surface_get_arrays(0)
	var pos := PackedVector3Array(a[Mesh.ARRAY_VERTEX])
	var nor: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
	var uv: PackedVector2Array = a[Mesh.ARRAY_TEX_UV]
	var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
	for i in pos.size():
		var w := Vector2(uv[i].x, 1.0 - uv[i].y)
		if deform != null and w.x >= 0.0 and w.x <= 1.0 and w.y >= 0.0 and w.y <= 1.0:
			pos[i] += nor[i] * _deform_h(deform, w)
	# треугольники меша - по часовой стрелке (Godot); для расчёта нормалей и записи - против
	var ccw := PackedInt32Array()
	ccw.resize(idx.size())
	for i in range(0, idx.size() - 2, 3):
		ccw[i] = idx[i]
		ccw[i + 1] = idx[i + 2]
		ccw[i + 2] = idx[i + 1]
	var n := compute_normals(pos, ccw)
	if y_up:
		var r := Basis(Vector3.RIGHT, -PI / 2)
		for i in pos.size():
			pos[i] = r * pos[i]
			n[i] = r * n[i]
	return {"pos": pos, "nor": n, "uv": uv, "idx": ccw}


static func _deform_h(d: BpDeformMap, uv: Vector2) -> float:
	var s := BpDeformMap.SIZE
	var x := clampf(uv.x * s - 0.5, 0.0, s - 1.0)
	var y := clampf(uv.y * s - 0.5, 0.0, s - 1.0)
	var x0 := int(x)
	var y0 := int(y)
	var x1 := mini(x0 + 1, s - 1)
	var y1 := mini(y0 + 1, s - 1)
	var fx := x - x0
	var fy := y - y0
	var h := func(xx: int, yy: int) -> float:
		var i := (yy * s + xx) * 4
		return d.data[i + 1] - d.data[i]
	return lerpf(lerpf(h.call(x0, y0), h.call(x1, y0), fx), lerpf(h.call(x0, y1), h.call(x1, y1), fx), fy)


## .obj: v (как есть), vt (V вверх), vn, f (с 1, против часовой стрелки).
static func write_obj(d: Dictionary, path: String, name: String = "mesh") -> Error:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_line("# Terra material editor")
	f.store_line("o " + name)
	for p in d["pos"]:
		f.store_line("v %s %s %s" % [p.x, p.y, p.z])
	for t in d["uv"]:
		f.store_line("vt %s %s" % [t.x, 1.0 - t.y])
	for n in d["nor"]:
		f.store_line("vn %s %s %s" % [n.x, n.y, n.z])
	var idx: PackedInt32Array = d["idx"]
	for i in range(0, idx.size() - 2, 3):
		var a := idx[i] + 1
		var b := idx[i + 1] + 1
		var c := idx[i + 2] + 1
		f.store_line("f %d/%d/%d %d/%d/%d %d/%d/%d" % [a, a, a, b, b, b, c, c, c])
	f.close()
	return OK


## .glb: меш с PBR-материалом (цвет, нормали, затенение-шероховатость-металл), картинки - внутри файла.
static func write_glb(d: Dictionary, maps: Dictionary, path: String, name: String = "mesh") -> Error:
	var root := Node3D.new()
	root.name = name
	var mi := MeshInstance3D.new()
	mi.name = name
	mi.mesh = BpShaderPreview._make(d["pos"], d["nor"], d["uv"], d["idx"])
	var mat := StandardMaterial3D.new()
	if maps.has("albedo"):
		mat.albedo_texture = ImageTexture.create_from_image(maps["albedo"])
	if maps.has("normal"):
		mat.normal_enabled = true
		mat.normal_texture = ImageTexture.create_from_image(maps["normal"])
	if maps.has("orm"):
		# одна картинка R затенение, G шероховатость, B металл - как хочет glTF
		var orm := ImageTexture.create_from_image(maps["orm"])
		mat.ao_enabled = true
		mat.ao_texture = orm
		mat.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
		mat.roughness = 1.0
		mat.roughness_texture = orm
		mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
		mat.metallic = 1.0
		mat.metallic_texture = orm
		mat.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	(mi.mesh as ArrayMesh).surface_set_material(0, mat)
	root.add_child(mi)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_scene(root, state)
	if err == OK:
		err = doc.write_to_filesystem(state, path)
	root.free()
	return err
