extends "res://tests/framework/test_case.gd"
## VP10: лес дешевле и исправления вида — группы деревьев не пропадают при ходе вперёд (ёмкость с запасом и заранее,
## соседи по цепочке представлений видны, новая группа видна сразу), воксели раньше (начало по voxel_start, круглые
## пятна), тени дешевле (тень сеткой — только ближние, мелкие — ближе), вершинный проход дальних LOD и теней дешевле
## (plant_lod), травы: мягкий переход света и тени (доля лент в тени, полог над травой — карта полога). Сам ход вперёд
## по кадрам (что нарисовано) — test/flora_gpu_check.gd motion=1 (нужно окно).


## Деревья без GPU с одним вариантом (сетки — коробки, воксели — 5 уровней): для логики групп.
func _trees() -> TerraFloraTrees:
	var tr := TerraFloraTrees.new()
	add_child(tr)
	var box := BoxMesh.new()
	var lv := []
	for k in 5:
		lv.append({"count": 100 >> k, "cell": 0.5 * (1 << k), "material": ShaderMaterial.new(), "mesh": box})
	tr._sv = [{"sp": 0, "id": "oak", "vi": 0, "state": "ready", "vox": "ready", "vfirst": 2, "vshadow": 3, "vlevels": lv,
		"kind": 0, "H": 20.0, "trunk_r": 0.3, "crown_r": 6.0, "meshes": [box, box, box], "surfaces": [1, 1, 1],
		"tris": [12, 12, 12], "cards": [0.0, 0.0, 0.0], "cells": [0.5, 1.0, 2.0, 4.0, 8.0], "young": false,
		"debris": "", "bound": Vector2(10.0, 12.0), "place": Vector4(0.0, 0.2, 0.0, 1.0)}]
	tr._groups = []
	for i in TerraFloraTrees.SLOTS:
		tr._groups.append({})
	tr._counts.resize(TerraFloraTrees.SLOTS)
	tr._counts.fill(0)
	tr._want.resize(TerraFloraTrees.SLOTS)
	tr._want.fill(0)
	return tr


func _fake_group(cap: int, seen := -100000) -> Dictionary:
	return {"cap": cap, "inst": RID(), "mm": RID(), "count": 0, "slot": 0, "seen_t": seen}


func _counts(c: Array) -> PackedByteArray:
	return PackedInt32Array(c).to_byte_array()


func test_chains_of_representations() -> void:
	var tr := _trees()
	var ch := tr._chains(tr._sv[0])
	assert_eq(ch[0], [0, 1, 2, TerraFloraTrees.VOX0 + 2, TerraFloraTrees.VOX0 + 3, TerraFloraTrees.VOX0 + 4],
		"visible chain: LOD 0, 1, 2, voxels from the first level")
	assert_eq(ch[1], [TerraFloraTrees.SH_MESH, TerraFloraTrees.SH_VOX], "shadow chain")
	tr.voxels = false
	assert_eq(tr._chains(tr._sv[0])[0], [0, 1, 2], "without voxels — meshes only")
	tr.queue_free()


## Ёмкость — с запасом (растёт, когда заполнено больше GROW_AT), соседи непустой группы по цепочке — с ёмкостью
## заранее и видны, недавно непустая — видна ещё LINGER_MS, давно пустая без непустых соседей — скрыта.
func test_capacity_headroom_seed_and_show() -> void:
	var tr := _trees()
	var now := Time.get_ticks_msec()
	var V := TerraFloraTrees.VOX0
	tr._groups[1] = _fake_group(100)
	tr._groups[2] = _fake_group(64)
	tr._groups[V + 3] = _fake_group(64, now - 300)
	tr._groups[V + 4] = _fake_group(64)
	tr._groups[TerraFloraTrees.SH_MESH] = _fake_group(40)
	var c := []
	c.resize(TerraFloraTrees.SLOTS)
	c.fill(0)
	c[1] = 90                       # LOD 1: 90 из 100 — больше GROW_AT
	c[TerraFloraTrees.SH_MESH] = 10
	tr._relayout = false
	tr._apply_counts(_counts(c))
	assert_true(tr._relayout, "relayout requested")
	assert_eq(tr._want[1], int(90 * TerraFloraTrees.GROW_K) + 64, "LOD 1 grows before overflow")
	assert_eq(tr._want[0], TerraFloraTrees.SEED_CAP + 90 / 4, "LOD 0 (missing neighbour) seeded")
	assert_eq(tr._want[2], 64, "LOD 2 (existing neighbour) keeps capacity")
	assert_eq(tr._want[TerraFloraTrees.SH_VOX], TerraFloraTrees.SEED_CAP + 10 / 4, "voxel shadow seeded next to mesh shadow")
	assert_true(bool(tr._groups[1]["show"]), "non-empty group shown")
	assert_true(bool(tr._groups[2]["show"]), "empty neighbour of a non-empty group shown (trees arrive there next pass)")
	assert_true(bool(tr._groups[V + 3]["show"]), "recently non-empty group lingers")
	assert_false(bool(tr._groups[V + 4]["show"]), "long empty group without non-empty neighbours hidden")
	assert_eq(int(tr._groups[1]["count"]), 90, "count from readback")
	tr.queue_free()


## Соседи — и через неиспользуемое представление: у мелких (ветки: клетка вокселя крошечная, начало вокселей выше порога
## LOD 1 → 2) дерево переходит из вокселей сразу в LOD 1.
func test_neighbors_skip_unused_lod2() -> void:
	var tr := _trees()
	tr._vk = 704.0
	tr.lod_scale = 1.5
	tr.voxel_px = 2.0
	var e: Dictionary = tr._sv[0]
	e["H"] = 2.4
	e["cells"] = [0.04, 0.08, 0.16, 0.32, 0.64]
	e["vfirst"] = 0
	var nb := tr._neighbors(0)
	assert_true((nb.get(1, []) as Array).has(TerraFloraTrees.VOX0 + 1) or (nb.get(1, []) as Array).has(TerraFloraTrees.VOX0),
		"LOD 1 neighbours a voxel level (LOD 2 unused): %s" % str(nb))
	assert_true((nb.get(0, []) as Array).has(1), "LOD 0 ↔ LOD 1")
	tr.queue_free()


## Перестройка группы (новая ёмкость): новая группа видна сразу (её заполнит проход этого же кадра) с числом из
## последних счётчиков — раньше она ждала следующего чтения (при 5 кадрах/с — до секунды без этих деревьев).
func test_relayout_keeps_group_visible() -> void:
	var tr := _trees()
	tr._groups[1] = _fake_group(100)
	tr._groups[1]["show"] = true
	tr._groups[1]["mesh"] = tr._sv[0]["meshes"][1]
	tr._groups[1]["mat"] = null
	tr._ngroups = tr._groups.size()
	tr._counts[1] = 120
	tr._want[1] = 244
	tr._counts[0] = 0
	tr._want[0] = 0
	tr._gpu_layout()
	var g: Dictionary = tr._groups[1]
	assert_eq(int(g.get("cap", 0)), 244, "recreated with new capacity")
	assert_true(bool(g.get("show", false)), "shown immediately")
	assert_eq(int(g.get("count", 0)), 120, "count from last readback")
	assert_true(bool(g.get("vis", false)), "instance visible after layout")
	assert_true(tr._groups[0].is_empty(), "no group without demand")
	tr.queue_free()


## Перестройка не ждёт счётчиков прошлого прохода (при ходьбе проход каждые 2 м — ожидание откладывало ёмкость).
func test_relayout_not_gated_by_readback() -> void:
	var src := FileAccess.get_file_as_string("res://addons/terra/runtime/terra_flora_trees.gd")
	assert_false(src.contains("if _relayout and not _rb_busy:"), "layout not gated by pending readback")
	assert_false(src.contains("RenderingServer.instance_set_visible(inst, false)\n\treturn g"), "new group not hidden at creation")


## Воксели начинаются раньше: клетка первого уровня на экране — voxel_start · voxel_px (было 2).
func test_voxel_start_threshold() -> void:
	var tr := _trees()
	tr.voxel_px = 2.0
	var e: Dictionary = tr._sv[0]
	tr.lod_pixels = Vector4(400.0, 140.0, 10.0, 8.0)
	assert_near(tr.voxel_start, 2.5, 1e-6, "default start: 2.5 voxels")
	assert_near(tr._pv(e), 2.5 * 2.0 * 20.0 / 2.0, 1e-3, "start = voxel_start · voxel_px · H / first cell")
	tr.voxel_start = 2.0
	assert_near(tr._pv(e), 2.0 * 2.0 * 20.0 / 2.0, 1e-3, "VP9 start")
	# жердняк и подрост — раньше (под пологом крупные пятна не видны)
	e["kind"] = 1
	assert_near(tr._pv(e), 2.0 * float(TerraFloraTrees.VOX_START_K[1]) * 2.0 * 20.0 / 2.0, 1e-3, "pole start × VOX_START_K")
	assert_gt(float(TerraFloraTrees.VOX_START_K[1]), 1.0, "pole voxels sooner")
	assert_eq(float(TerraFloraTrees.VOX_START_K[0]), 1.0, "canopy — as set")
	e["kind"] = 0
	var gs := FileAccess.get_file_as_string("res://addons/terra/shaders/terra_flora_gen.glsl")
	assert_true(gs.contains("P.lk1.y * A.w * P.view.y * A.x"), "GPU: start from lk1.y × kind factor (A.w)")
	# вдали грубее: уровень по вокселю × far_coarse ниже far_thin.x, плавно до × 1 к 3 · far_thin.x (как GPU)
	tr.far_thin = Vector3(16.0, 0.42, 1.0)
	tr.far_coarse = 1.25
	assert_near(tr._vpx(10.0), 2.0 * 1.25, 1e-4, "far — coarser")
	assert_near(tr._vpx(100.0), 2.0, 1e-4, "near — as set")
	assert_true(gs.contains("vpx *= mix(P.thin.w, 1.0, smoothstep(P.thin.x, 3.0 * P.thin.x, hk))"), "GPU: same far ramp")
	var hz := FileAccess.get_file_as_string("res://addons/terra/shaders/terra_flora_hiz.glsl")
	assert_true(hz.contains("if (far > P.misc2.y)"), "Hi-Z: near occluder block does not cull")
	var vs := FileAccess.get_file_as_string("res://addons/terra/shaders/terra_plant_voxel.gdshader")
	assert_true(vs.contains("uniform float vox_round") and vs.contains("1.0 - 0.5 * dot(v_cr, v_cr)"), "round soft splats")
	tr.queue_free()


## Тени дешевле: сеткой — только ближние (порог ×3 у деревьев), мелкие — ближе; вид без тени — доля 0 (замер).
func test_shadow_knobs() -> void:
	assert_gt(float(TerraFloraTrees.SH_MESH_K[0]), float(TerraFloraTrees.SH_MESH_K_VP9[0]) * 1.5, "canopy mesh shadows nearer")
	for k in range(1, 3):
		assert_lt(float(TerraFloraTrees.SHADOW_K[k]), float(TerraFloraTrees.SHADOW_K_VP9[k]), "%s — shorter shadows" % TerraFloraTrees.KINDS[k])
		assert_gt(float(TerraFloraTrees.SH_MESH_K[k]), float(TerraFloraTrees.SH_MESH_K_VP9[k]), "%s — voxel shadows sooner" % TerraFloraTrees.KINDS[k])
	var tr := _trees()
	assert_near(tr._shadow_share(1), float(TerraFloraTrees.SHADOW_K[1]), 1e-6, "pole share")
	tr.shadow_kinds = 0b1101
	assert_near(tr._shadow_share(1), 0.0, 1e-6, "pole shadows off")
	assert_between(tr.shadow_mesh_keep, 0.5, 0.8, "shadow mesh keeps part of the cards")
	var ls := FileAccess.get_file_as_string("res://addons/terra/shaders/terra_plant_leaf.gdshader")
	assert_true(ls.contains("instance uniform float shadow_keep : instance_index(12)"), "leaf: shadow card share")
	var vs := FileAccess.get_file_as_string("res://addons/terra/shaders/terra_plant_voxel.gdshader")
	assert_true(vs.contains("float vgrow = IN_SHADOW_PASS ? vox_shadow_grow : vox_grow;"), "voxel shadow quad without grow")
	assert_near(tr._shadow_share(0), 1.0, 1e-6, "trees still cast")
	tr.queue_free()


## Вершинный проход: дальние LOD (≥ 1) и тень — без второго plant_move_free (лист — за местом крепления), кора — без
## пересчёта нормали; травы (plant_lod −1) — всегда полный (лента качается поворотом от корня).
func test_cheap_far_lod_vertex_pass() -> void:
	var inc := FileAccess.get_file_as_string("res://addons/terra/shaders/terra_plant.gdshaderinc")
	assert_true(inc.contains("uniform int plant_lod") and inc.contains("void plant_deform_rigid_lod(")
		and inc.contains("void plant_deform_lod("), "LOD-aware deform")
	for f in ["terra_plant_leaf.gdshader", "terra_plant_bark.gdshader", "terra_plant_flower.gdshader", "terra_plant_fruit.gdshader"]:
		var s := FileAccess.get_file_as_string("res://addons/terra/shaders/" + f)
		assert_true(s.contains("plant_lod >= 1 || (IN_SHADOW_PASS && plant_lod >= 0)"), "%s: cheap on far LOD and shadow" % f)
	if not TerraPlantLab.available():
		skip("нет terracore")
		return
	var sp := TerraPlantLab.spec("oak")
	var m2 := TerraPlantLab.materials(sp, 20.0, 4.0, {"lod": 2})
	assert_eq(int((m2[1] as ShaderMaterial).get_shader_parameter("plant_lod")), 2, "tree LOD 2 material")
	assert_eq(int((m2[0] as ShaderMaterial).get_shader_parameter("plant_lod")), 2, "bark LOD 2 material")
	var mh := TerraPlantLab.materials(TerraPlantLab.spec("grass_meadow"), 0.6, 1.0, {"lod": 1})
	assert_eq(int((mh[1] as ShaderMaterial).get_shader_parameter("plant_lod")), -1, "herb: full wind always")


## Травы: мягкий переход света и тени — тень отбрасывает доля лент, затенение по высоте мягче, под пологом рассеянный
## свет меньше (карта полога — материалам трав, и созданным позже).
func test_herb_soft_shading_and_canopy() -> void:
	var s := FileAccess.get_file_as_string("res://addons/terra/shaders/terra_plant_leaf.gdshader")
	assert_true(s.contains("uniform float herb_shadow_keep") and s.contains("> herb_shadow_keep"), "herb shadow thinning")
	# 14.11: основание трав — настройка herb_ao_base (0.4; до 14.11 — всегда 0.62: в тени полога трава без объёма)
	assert_true(s.contains("herb_ao_base + (1.0 - herb_ao_base) * smoothstep(0.3, 1.0, v_ao)"), "height shading for herbs")
	assert_near(TerraPlantLab.herb_ao_base(), 0.4, 0.001, "herb base ambient")
	assert_true(s.contains("herb_canopy_rect.w > 0.5") and s.contains("AO = ao_leaf * (1.0 - herb_canopy_ao * cov)"), "canopy occlusion")
	if not TerraPlantLab.available():
		skip("нет terracore")
		return
	var tex := ImageTexture.create_from_image(Image.create(4, 4, false, Image.FORMAT_RGBA8))
	var mh := TerraPlantLab.materials(TerraPlantLab.spec("wood_sorrel"), 0.1, 1.0, {"lod": 0})
	var lm: ShaderMaterial = mh[1]
	TerraPlantLab.set_herb_canopy(tex, Vector4(10.0, 20.0, 300.0, 1.0), 0.4)
	assert_eq(lm.get_shader_parameter("herb_canopy"), tex, "canopy map pushed")
	assert_eq(lm.get_shader_parameter("herb_canopy_rect"), Vector4(10.0, 20.0, 300.0, 1.0), "rect pushed")
	assert_near(float(lm.get_shader_parameter("herb_canopy_ao")), 0.4, 1e-6, "strength pushed")
	var later: ShaderMaterial = TerraPlantLab.materials(TerraPlantLab.spec("violet"), 0.1, 1.0, {"lod": 0})[1]
	assert_eq(later.get_shader_parameter("herb_canopy"), tex, "new herb material gets the map")
	var tm: ShaderMaterial = TerraPlantLab.materials(TerraPlantLab.spec("oak"), 20.0, 1.0, {"lod": 0})[1]
	assert_eq(tm.get_shader_parameter("herb_canopy"), null, "tree leaves — no canopy map")
	TerraPlantLab.set_herb_canopy(null, Vector4.ZERO)
	assert_eq(lm.get_shader_parameter("herb_canopy_rect").w, 0.0, "off")
	assert_gt(TerraPlantLab.herb_materials(), 1, "herb materials registered")


## veg_bench: «сцена» — по запросу (SCENE=1), новые фазы VP10.
func test_veg_bench_phases() -> void:
	var s := FileAccess.get_file_as_string("res://test/veg_bench.gd")
	assert_true(s.contains("OS.get_environment(\"SCENE\") == \"1\""), "scene phases opt-in")
	for ph in ["nopoleshadow", "shadow_vp9", "vox_vp9"]:
		assert_true(s.contains("[\"%s\"," % ph), "phase %s" % ph)
	var b := FileAccess.get_file_as_bytes("res://veg_bench.bat")
	assert_true(b.get_string_from_utf8().contains("\r\n"), "veg_bench.bat — CRLF")
	assert_true(b.get_string_from_utf8().contains("SCENE=1"), "veg_bench.bat mentions SCENE=1")


## Карточки листвы по форме (terracore plant_card_quads): четырёхугольник вокруг закрытого в варианте атласа — те же
## 4 вершины, площадь меньше (хвоя, кусты), картинка на месте (UV угла — его место в клетке); кэш — новая версия.
func test_shaped_leaf_cards() -> void:
	assert_ne(TerraPlantLab.CACHE_VERSION, "vp9.2", "cache version bumped (stale arrays with full cards not reused)")
	if not TerraPlantLab.available() or not TerraNative.core().has_method("plant_card_quads"):
		skip("нет terracore 0.48")
		return
	var sp := TerraPlantLab.spec("spruce")
	var cq := TerraPlantLab.card_quads(sp, 4.5, 1)
	assert_eq((cq["quad"] as PackedFloat32Array).size(), 32, "4 variants × 4 corners")
	for vi in 4:
		var a := float(cq["area"][vi])
		assert_between(a, float(cq["cover"][vi]), 1.0, "variant %d: quad covers at least the alpha" % vi)
		for k in 8:
			assert_between(float(cq["quad"][vi * 8 + k]), 0.0, 1.0, "corner inside the cell")
	var o := {"no_near_needles": true, "budget_k": 0.8}
	var r := TerraPlantLab.generate_raw(sp, 0.85, 1.0, 5, 1, o)
	var st: Dictionary = r["stats"]
	assert_lt(float(st["card_area_drawn"]), float(st["card_area"]) * 0.95, "spruce LOD 1: drawn card area smaller")
	var full := TerraPlantLab.generate_raw(sp, 0.85, 1.0, 5, 1, {"no_near_needles": true, "budget_k": 0.8, "full_cards": true})
	assert_eq(int(r["stats"]["tris_leaves"]), int(full["stats"]["tris_leaves"]), "same triangles")
	assert_near(float(full["stats"]["card_area_drawn"]), float(full["stats"]["card_area"]), 1e-3, "full cards: drawn = area")
	# UV угла — его место в клетке: у полных карточек все углы — в углах клетки варианта, у карточек по форме — не все
	assert_gt(_off_corner(r["leaves"]["uv"]), 0, "shaped corners leave the cell corners")
	assert_eq(_off_corner(full["leaves"]["uv"]), 0, "full cards: corners on the cell corners")


## Углов карточек (UV) не в углах клетки атласа 2×2 (первые 2000 вершин).
func _off_corner(uv: PackedFloat32Array) -> int:
	var n := 0
	for i in range(0, mini(uv.size(), 4000), 2):
		var u := fmod(uv[i] + 1e-4, 0.5)
		var v := fmod(uv[i + 1] + 1e-4, 0.5)
		if (u > 0.002 and u < 0.498) or (v > 0.002 and v < 0.498):
			n += 1
	return n
