class_name TerraGrassCards
extends RefCounted
## 27.11: дёрн карточками — сетка кустика для TerraGrass: несколько скрещённых плоскостей, травинки рисует шейдер
## terra_grass_card.gdshader. Вид — plants.json: "card": {"count": карточек у LOD 0, "width": ширина (м),
## "height_k": высота карточки к высоте вида, "spread": разброс оснований (м), "blades": травинок поперёк карточки}.
## Карточка — 2 × 2 клетки (гнётся от ветра), верх отклонён в сторону нормали до ±0.35 высоты.

const SHADER_PATH := "res://addons/terra/shaders/terra_grass_card.gdshader"
static var _mats := {}
static var count_k := 1.0   ## 28.11: множитель числа карточек (замер: veg_bench ADV card_k)


static func wanted(sp: Dictionary) -> bool:
	return sp.get("card", null) is Dictionary and int((sp["card"] as Dictionary).get("count", 0)) > 0


## Высота карточки (м) — высота вида × height_k.
static func card_height(sp: Dictionary) -> float:
	return float((sp.get("growth", {}) as Dictionary).get("height", 0.22)) * float((sp["card"] as Dictionary).get("height_k", 1.15))


static func material(sp: Dictionary) -> ShaderMaterial:
	var c: Dictionary = sp["card"]
	var fo: Dictionary = sp.get("foliage", {})
	var fl: Dictionary = sp.get("flowers", {})
	var key := "%s|%s|%s|%s|%s|%s|%s" % [str(fo.get("color", "")), str(fo.get("color_dry", "")), str(c.get("blades", 22)),
		str(c.get("style", 0)), str(c.get("width", 0.3)), str(card_height(sp)), str(fl.get("color", ""))]
	if _mats.has(key):
		return _mats[key]
	var m := ShaderMaterial.new()
	m.shader = load(SHADER_PATH)
	if fo.has("color"):
		m.set_shader_parameter("color_live", Color(str(fo["color"])))
	if fo.has("color_dry"):
		m.set_shader_parameter("color_dry", Color(str(fo["color_dry"])))
	m.set_shader_parameter("blades", float(c.get("blades", 22)))
	m.set_shader_parameter("style", int(c.get("style", 0)))
	m.set_shader_parameter("card_size", Vector2(float(c.get("width", 0.3)), card_height(sp)))
	if fl.has("color"):
		m.set_shader_parameter("color_flower", Color(str(fl["color"])))
	if c.has("wind"):
		m.set_shader_parameter("wind_m", float(c["wind"]))
	_mats[key] = m
	return m


static func build(sp: Dictionary, seed: int, lod: int) -> ArrayMesh:
	var c: Dictionary = sp["card"]
	var n := maxi(1, int(round(float(c.get("count", 7)) * count_k)))
	if lod == 1:
		n = maxi(2, int(ceil(n * 0.6)))
	elif lod >= 2:
		n = maxi(2, n / 3)
	var w := float(c.get("width", 0.3))
	var h := card_height(sp)
	var lean_k := float(c.get("lean", 0.7))
	var hvar := float(c.get("height_var", 0.175))
	var spread := float(c.get("spread", 0.16))
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var vs := PackedVector3Array()
	var ns := PackedVector3Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var idx := PackedInt32Array()
	for i in n:
		var a := (float(i) + rng.randf()) / float(n) * PI
		var dir := Vector3(cos(a), 0.0, sin(a))
		var nn := Vector3(-dir.z, 0.0, dir.x)
		var o := Vector3(rng.randf_range(-spread, spread), 0.0, rng.randf_range(-spread, spread))
		var hh := h * rng.randf_range(1.0 - hvar, 1.0 + hvar)
		var lean := nn * rng.randf_range(-lean_k, lean_k) * hh
		var card_seed := rng.randf() * 100.0
		var b := vs.size()
		for r in 3:
			var t := float(r) / 2.0
			for s in [-0.5, 0.5]:
				vs.append(o + dir * (float(s) * w) + Vector3(0.0, hh * t, 0.0) + lean * t * t)
				ns.append(nn)
				uv.append(Vector2(float(s) + 0.5, t))
				uv2.append(Vector2(card_seed, 0.0))
		for r in 2:
			var q := b + r * 2
			idx.append_array(PackedInt32Array([q, q + 2, q + 1, q + 1, q + 2, q + 3]))
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = vs
	arr[Mesh.ARRAY_NORMAL] = ns
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_TEX_UV2] = uv2
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	m.surface_set_material(0, material(sp))
	return m
