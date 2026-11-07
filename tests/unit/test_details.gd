extends "res://tests/framework/test_case.gd"
## TS6c: слои деталей поверх рельефа (листья, хвоя, камни: объекты целиком — покрытие и число объекта), конструктор
## деталей из картинок, ширина перехода поверхностей, библиотека → параметры шейдера, бесшовность.


func before_each() -> void:
	if not TerraMaterialLab.available():
		skip("terracore not loaded")


func test_detail_bake_cover_and_rank() -> void:
	if _res["skip"] != "":
		return
	for id in ["detail_leaves", "detail_needles", "detail_stones", "detail_debris"]:
		var rec := TerraMaterialLab.recipe(id)
		assert_true(rec.get("detail", false), id + " is detail")
		var lab := TerraMaterialLab.new()
		assert_true(lab.bake(rec, 128), id)
		var a: PackedByteArray = lab.tiles[3]["albedo"]
		var e: PackedByteArray = lab.tiles[3]["extra"]
		var covered := 0
		var bad := 0
		for k in range(0, a.size(), 4):
			if a[k + 3] > 200:
				covered += 1
				if e[k] == 0:
					bad += 1
		assert_gt(covered, 50, id + ": objects cover texels")
		assert_lt(float(bad) / maxf(1, covered), 0.02, id + ": covered texels have object rank")


func test_sprites_constructor() -> void:
	if _res["skip"] != "":
		return
	var img := TerraMaterialLab.sprite_image("res://addons/terra/presets/details/leaf_oak.png")
	assert_not_null(img)
	assert_true(img.get_width() <= 128)
	var rec := {"detail": true, "tile_m": 1.0, "res": 128, "seed": 5, "height_range": [0.0, 0.01],
		"gradient": [[0, "#000000"], [1, "#000000"]], "variation": 0.0, "cavity_dark": 0.0,
		"sprites": [{"path": "res://addons/terra/presets/details/leaf_oak.png", "weight": 1, "size": 0.12}],
		"layers": [{"id": "s", "op": "sprites", "density": 60, "color_var": 0.0}]}
	var lab := TerraMaterialLab.new()
	assert_true(lab.bake(rec, 128))
	# там, где лист, — его цвет (рыжий), фон — чёрный градиент
	var a: PackedByteArray = lab.tiles[0]["albedo"]
	var orange := 0
	for k in range(0, a.size(), 4):
		if a[k + 3] > 200 and a[k] > a[k + 2] + 30:
			orange += 1
	assert_gt(orange, 100, "sprite colors baked")
	# швы: правое ребро тайла 0 = левое ребро тайла с тем же цветом углов
	var g := TerraMaterialLab.GUTTER
	var S := lab.tile_size()
	var worst := 0.0
	for t0 in 16:
		for t1 in 16:
			if ((t0 >> 1) & 1) != (t1 & 1) or ((t0 >> 3) & 1) != ((t1 >> 2) & 1):
				continue
			var h0: PackedFloat32Array = lab.tiles[t0]["height"]
			var h1: PackedFloat32Array = lab.tiles[t1]["height"]
			for j in range(g, S - g):
				for k in range(-g, g):
					worst = maxf(worst, absf(h0[j * S + g + lab.res + k] - h1[j * S + g + k]))
	assert_lt(worst, 1e-6, "sprites seamless")


func test_transitions_and_library_details() -> void:
	if _res["skip"] != "":
		return
	var lib := TerraSurfaceLibrary.default_library()
	assert_near(lib.surfaces[4].transition(), 0.1, 1e-6, "rock — sharp")
	assert_near(lib.surfaces[2].transition(), 3.0, 1e-6, "litter — wide")
	lib.surfaces[1].material_id = "mud_natural"
	assert_near(lib.surfaces[1].transition(), 1.0, 1e-6, "from recipe")
	lib.surfaces[1].transition_m = 0.4
	assert_near(lib.surfaces[1].transition(), 0.4, 1e-6, "own value wins")
	lib.surfaces[1].material_id = ""
	lib.detail_size = 1024
	var dl := TerraDetailLayer.new()
	dl.material_id = "detail_leaves"
	dl.source_surfaces = PackedInt32Array([2])
	dl.reach_m = 5.0
	lib.details = [dl]
	lib.build()
	assert_eq(int(lib.det_params["count"]), 1)
	assert_not_null(lib.det_albedo)
	assert_eq(lib.det_albedo.get_layers(), 1)
	assert_eq(int((lib.det_params["mask"] as PackedInt32Array)[0]), 4, "source bit 2")
	var b: Vector4 = (lib.det_params["b"] as PackedVector4Array)[0]
	assert_near(b.z, 5.0, 1e-6, "reach")
	var sp := lib.shader_params()
	assert_near((sp["g"][4] as Vector4).x, 0.1, 1e-6, "transition to shader")


func test_preview_detail_overlay() -> void:
	if _res["skip"] != "":
		return
	var V = load("res://addons/terra/editor/terra_material_3d.gd").new()
	add_child(V)
	var lab := TerraMaterialLab.new()
	var rec := TerraMaterialLab.recipe("mud_natural")
	assert_true(lab.bake(rec, 64))
	V.set_lab(lab, rec)
	V.set_detail("detail_stones")
	for i in 600:
		await frames(1)
		if V.det_lab != null:
			break
	assert_not_null(V.det_lab, "detail baked in background")
	assert_true(V.mat.get_shader_parameter("det_on"))
	assert_not_null(V.mat.get_shader_parameter("det_ext"))
	V.set_detail("")
	assert_false(V.mat.get_shader_parameter("det_on"))
	V.queue_free()
	await frames(1)


func _box(parent: Node, size: Vector3, pos: Vector3, rot_z := 0.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.rotation.z = rot_z
	parent.add_child(mi)
	return mi


func test_detail_drape_on_object() -> void:
	if _res["skip"] != "":
		return
	# «машина»: кузов, крыша и наклонное стекло 50°; кожа деталей — по граням (и по бортам, если не запрещено)
	var car := Node3D.new()
	add_child(car)
	_box(car, Vector3(4.0, 0.8, 1.8), Vector3(0, 0.6, 0))
	_box(car, Vector3(0.9, 0.05, 1.6), Vector3(1.0, 1.25, 0), deg_to_rad(-50.0))
	var d := TerraDetailDrape.new()
	d.material_id = "detail_stones"
	car.add_child(d)
	await frames(1)
	d.max_slope_deg = 0.0
	assert_eq(d.bake(), 2, "only horizontal: body top")
	d.max_slope_deg = 60.0
	assert_eq(d.bake(), 6, "top + glass 50° + its end facing 40°")
	d.max_slope_deg = 90.0
	var n90 := d.bake()
	assert_gt(n90, 6, "vertical sides too")
	assert_lt(n90, 24, "no undersides")
	d.max_slope_deg = 180.0
	assert_eq(d.bake(), 24, "everything")
	assert_gt(d.face_factor(Vector3.UP), d.face_factor(Vector3.RIGHT), "fewer on steep")
	# движение: быстрее порога — осыпаются
	d.restore()
	var xf := Transform3D()
	d.shed_step(xf, 0.016)
	for i in 60:
		xf.origin.x += 10.0 * 0.016     # 10 м/с
		d.shed_step(xf, 0.016)
	assert_lt(d.remaining, 0.8, "shed while moving")
	var r0 := d.remaining
	for i in 30:
		d.shed_step(xf, 0.016)          # стоит
	assert_eq(d.remaining, r0, "standing — no loss")
	d.restore()
	assert_eq(d.remaining, 1.0)
	car.queue_free()
	await frames(1)


func test_background_bake_and_preset_materials() -> void:
	if _res["skip"] != "":
		return
	# поверхность из пресета без своего материала — материал лаборатории пресета (суглинок → soil_loam)
	var st := TerraPresets.shared().surface_type("soil")
	st.material_id = ""
	assert_eq(st.lab_material(), "soil_loam", "preset material")
	st.use_preset_material = false
	assert_eq(st.lab_material(), "", "turned off")
	st.use_preset_material = true
	# фоновое запекание: build(false) не ждёт, по готовности — materials_ready и слой Ванга
	var lib := TerraSurfaceLibrary.new()
	lib.wang_size = 512
	lib.micro_size = 512
	lib.detail_size = 1024
	var gr := TerraPresets.shared().surface_type("gravel")
	lib.surfaces = [st, gr]
	TerraSurfaceLibrary._cache.clear()
	TerraSurfaceLibrary.background_bake = true
	var got := []
	lib.materials_ready.connect(func(): got.append(true))
	lib.build(false)
	TerraSurfaceLibrary.background_bake = false
	var first_layers := -1
	for i in 3000:
		await frames(1)
		if first_layers < 0 and not got.is_empty():
			first_layers = lib.wang_layers.size()
		if not lib.baking and not got.is_empty():
			break
	# по одному: после первого готового материала он уже на рельефе, остальные — потом
	assert_gt(first_layers, 0, "progressive: applied before the whole bake ends (or at the end)")
	assert_eq(lib.bake_done, lib.bake_total, "progress counted")
	# пересборки не чаще STEP_MS (готовые почти сразу — одной пересборкой, не по одной на материал)
	assert_between(float(got.size()), 1.0, float(lib.bake_total) - 1.0, "throttled rebuilds + final (fewer than materials)")
	assert_eq(lib.wang_layers.size(), 2, "both surfaces got lab materials")
	assert_gt(int(lib.det_params.get("count", 0)), 0, "suggested details (auto)")
