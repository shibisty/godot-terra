@tool
class_name BpMaterialMeshes
extends RefCounted
## Меши просмотра материалов - те же, что в вебе (объектное пространство и UV веба; V в графе идёт вверх, поэтому
## UV хранится как (u, 1 - v), а BP_UV = (UV.x, 1 - UV.y)):
##   sphere, cube, plane - как у шейдеров;
##   ground - верх земли 4 × 4 м (z = 0, +z вверх, UV 0..1 на весь квадрат), сетка ground_cells²;
##   block - земля с боками глубиной 1 м и дном (UV боков 2..3, дна 3..4: вне квадрата - там нет следов);
##   trunk - ствол: радиус 0.35, высота 3 (U вокруг, V вверх).

## Клеток земли по стороне (у веба сетка уточняется под следами; здесь - ровная).
static var ground_cells := 256


static func make(kind: String) -> ArrayMesh:
	match kind:
		"cube":
			return BpShaderPreview._cube_mesh()
		"plane":
			return BpShaderPreview._plane_mesh()
		"ground":
			return _arrays_to_mesh(_ground())
		"block":
			return _arrays_to_mesh(_block(_ground()))
		"trunk":
			return _trunk()
	return BpShaderPreview._sphere_mesh()


static func _ground(side: float = 4.0) -> Dictionary:
	var n := ground_cells
	var pos := PackedVector3Array()
	var nor := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for y in n + 1:
		for x in n + 1:
			var u := float(x) / n
			var v := float(y) / n
			pos.append(Vector3((u - 0.5) * side, (v - 0.5) * side, 0))
			nor.append(Vector3(0, 0, 1))
			uv.append(Vector2(u, 1.0 - v))
	for y in n:
		for x in n:
			var a := y * (n + 1) + x
			var b := a + n + 1
			idx.append_array([a, a + 1, b, a + 1, b + 1, b])
	return {"pos": pos, "nor": nor, "uv": uv, "idx": idx}


## Бока и дно вокруг верха земли (как blockAround веба).
static func _block(top: Dictionary, side: float = 4.0, depth: float = 1.0, rows: int = 16, seg: int = 64) -> Dictionary:
	var pos: PackedVector3Array = top["pos"]
	var nor: PackedVector3Array = top["nor"]
	var uv: PackedVector2Array = top["uv"]
	var idx: PackedInt32Array = top["idx"]
	var h := side / 2
	var face := func(x0: float, y0: float, x1: float, y1: float, nx: float, ny: float) -> void:
		var base := pos.size()
		for r in rows + 1:
			for c in seg + 1:
				var t := float(c) / seg
				var z := -depth * r / rows
				pos.append(Vector3(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t, z))
				nor.append(Vector3(nx, ny, 0))
				uv.append(Vector2(2 + t * side / 4, 1.0 - (2 - z / 4)))
		for r in rows:
			for c in seg:
				var a := base + r * (seg + 1) + c
				var b := a + seg + 1
				idx.append_array([a, b, a + 1, a + 1, b, b + 1])
	face.call(-h, -h, h, -h, 0, -1)
	face.call(h, -h, h, h, 1, 0)
	face.call(h, h, -h, h, 0, 1)
	face.call(-h, h, -h, -h, -1, 0)
	var b0 := pos.size()
	for xy in [[-h, -h], [h, -h], [h, h], [-h, h]]:
		pos.append(Vector3(xy[0], xy[1], -depth))
		nor.append(Vector3(0, 0, -1))
		uv.append(Vector2(3 + (xy[0] + h) / 4, 1.0 - (3 + (xy[1] + h) / 4)))
	idx.append_array([b0, b0 + 2, b0 + 1, b0, b0 + 3, b0 + 2])
	return {"pos": pos, "nor": nor, "uv": uv, "idx": idx}


static func _trunk(around: int = 128, up: int = 160, r: float = 0.35, h: float = 3.0) -> ArrayMesh:
	var pos := PackedVector3Array()
	var nor := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for j in up + 1:
		for i in around + 1:
			var a := float(i) / around * TAU
			var x := sin(a)
			var z := cos(a)
			pos.append(Vector3(x * r, (float(j) / up - 0.5) * h, z * r))
			nor.append(Vector3(x, 0, z))
			uv.append(Vector2(float(i) / around, 1.0 - float(j) / up))
	for j in up:
		for i in around:
			var a := j * (around + 1) + i
			var b := a + around + 1
			idx.append_array([a, a + 1, b, a + 1, b + 1, b])
	return BpShaderPreview._make(pos, nor, uv, idx)


static func _arrays_to_mesh(d: Dictionary) -> ArrayMesh:
	return BpShaderPreview._make(d["pos"], d["nor"], d["uv"], d["idx"])
