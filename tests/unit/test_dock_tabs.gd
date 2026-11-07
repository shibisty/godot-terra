extends "res://tests/framework/test_case.gd"
## Панель Terra: разделы разложены по вкладкам (у каждой своя прокрутка), над вкладками — какой рельеф, под ними —
## инспектор; show_tab переключает.

const Dock := preload("res://addons/terra/editor/terra_dock.gd")


func test_tabs() -> void:
	var d = Dock.new()
	add_child(d)
	var tabs: TabContainer = d._tabs
	assert_eq(tabs.get_tab_count(), 9)
	var names := []
	for i in tabs.get_tab_count():
		names.append(tabs.get_tab_title(i))
		var page := (tabs.get_tab_control(i) as ScrollContainer).get_child(0) as VBoxContainer
		assert_gt(page.get_child_count() + (page.get_child(0).get_child_count() if page.get_child_count() == 1 else 0), 2, "page %s filled" % names[i])
	assert_eq(names, ["Мир", "Кисти", "Области", "Зоны", "Эрозия", "Поля", "Дороги", "Растения", "Кора"])
	d.show_tab("Области")
	assert_eq(d.current_tab_title(), "Области")
	assert_true(d._b_status.get_parent() == d._header, "status above tabs")
	assert_true(d._inspector.get_parent() == d._footer, "inspector below tabs")
	d.queue_free()
	await frames(1)


## Генератор «спектр»: строки спектра видны только у него; форма → словарь генератора; предпросмотр.
func test_spectral_generator_form() -> void:
	var d = Dock.new()
	add_child(d)
	d._gen_type.selected = 0
	d._gen_rows()
	assert_false(d._spec_nodes[0].visible, "spectral rows hidden for noise")
	assert_false(d._isl_nodes[0].visible, "island rows hidden for noise")
	d._gen_type.selected = 2
	d._gen_rows()
	assert_true(d._spec_nodes[0].visible, "spectral rows shown")
	d._spec["spec_wavelength"].value = 1500.0
	var g: Dictionary = d._gen_dict()
	assert_eq(g["type"], "spectral")
	assert_near(float(g["spec_wavelength"]), 1500.0, 1e-6, "form → generator")
	# подписи постоянные: значение — в поле справа, не в подписи
	var lab: Label = d._spec["spec_wavelength"].get_parent().get_child(d._spec["spec_wavelength"].get_index() - 1)
	assert_eq(lab.text, "Хребты: шаг между ними, м", "static label")
	if TerraNative.core() != null and TerraNative.core().has_method("spectral_field"):
		d._spectral_preview()
		assert_true(d._spec_preview.visible and d._spec_preview.texture != null, "preview")
	d.queue_free()
	await frames(1)


## Эрозия: модель «горы по стоку» — свои ползунки (зрелость, огибающая …), у «труб» — свои.
func test_erosion_model_rows() -> void:
	var d = Dock.new()
	add_child(d)
	d._e_model.selected = 0
	d._erosion_rows()
	assert_true(d._e_pipe_nodes[0].visible, "pipes rows")
	assert_false(d._e_spl_nodes[0].visible, "no stream power rows for pipes")
	d._e_model.selected = 1
	d._erosion_rows()
	assert_false(d._e_pipe_nodes[0].visible, "pipes rows hidden")
	assert_true(d._e_spl_nodes[0].visible, "stream power rows")
	assert_true(d._e.has("maturity") and d._e.has("env_height"), "maturity and envelope sliders")
	d._e_model.selected = 2
	d._erosion_rows()
	assert_true(d._e_micro_nodes[0].visible, "microrelief rows")
	d._e_model.selected = 3
	d._erosion_rows()
	assert_true(d._e_dune_nodes[0].visible, "dune rows")
	assert_false(d._e_micro_nodes[0].visible, "no microrelief rows for dunes")
	d._e_model.selected = 4
	d._erosion_rows()
	assert_true(d._e_glacier_nodes[0].visible, "glacier rows")
	d._e_model.selected = 5
	d._erosion_rows()
	assert_true(d._e_snow_nodes[0].visible, "snow rows")
	assert_false(d._e_glacier_nodes[0].visible, "no glacier rows for snow")
	d._e_model.selected = 6
	d._erosion_rows()
	assert_true(d._e_fault_nodes[0].visible, "fault rows")
	assert_false(d._e_snow_nodes[0].visible, "no snow rows for faults")
	d._e_model.selected = 7
	d._erosion_rows()
	assert_true(d._e_volcano_nodes[0].visible, "volcano rows")
	assert_false(d._e_fault_nodes[0].visible, "no fault rows for volcanoes")
	d._e_volcano.selected = 3
	d._volcano_preset(3)
	var vd: Dictionary = d.volcano_dict()
	assert_eq(vd["type"], "caldera", "volcano type from the form")
	assert_gt(float(vd["caldera_r"]), 0.0, "caldera preset sets the caldera")
	d._e_model.selected = 8
	d._erosion_rows()
	assert_true(d._e_karst_nodes[0].visible, "karst rows")
	assert_false(d._e_volcano_nodes[0].visible, "no volcano rows for karst")
	var kd: Dictionary = d.karst_dict()
	assert_eq(kd["cave"], "branch", "branching cave by default")
	assert_gt(float(kd["r_max"]), float(kd["r_min"]), "passages widen downstream")
	assert_false(d._e_spl_nodes[0].visible, "no stream power rows for microrelief")
	d.queue_free()
	await frames(1)


## Пласты: выбор пачки ставит наклон и размыв без поднятия; словарь пластов — в параметры гор по стоку.
func test_strata_form() -> void:
	var d = Dock.new()
	add_child(d)
	assert_true(d.strata_dict().is_empty(), "homogeneous by default")
	var ci := TerraErosionJob.STRATA_IDS.find("cuesta")
	d._e_strata.selected = ci
	d._strata_preset(ci)
	assert_near(d._e["st_dip"].value, 7.0, 1e-6, "cuesta dip")
	assert_near(d._e["uplift"].value, 0.0, 1e-6, "erosion only")
	var sd: Dictionary = d.strata_dict()
	assert_eq((sd["layers"] as Array).size(), 2, "layers")
	assert_near(float(sd["dip"]), 7.0, 1e-6)
	d.queue_free()
	await frames(1)


class FakePlugin:
	var t: TerraTerrain
	func terrain():
		return t


## Поверхности: способ снега (пресет → ползунки частей; ползунок → отличия в snow_tune), переходы → рельеф.
func test_snow_style_and_blend_rows() -> void:
	var d = Dock.new()
	add_child(d)
	var fp := FakePlugin.new()
	fp.t = TerraTerrain.new()
	d.plugin = fp
	var idx := -1
	for i in d._sn_style.item_count:
		if d._sn_style.get_item_metadata(i) == "wind":
			idx = i
	d._sn_style.selected = idx
	d._on_snow_style(idx)
	assert_eq(fp.t.snow_style, "wind", "preset to terrain")
	assert_near(d._sn_fine["curv"].value, float(TerraSnow.STYLES["wind"]["curv"]), 1e-6, "fine sliders follow preset")
	d._sn_fine["edge"].value = 0.12
	assert_near(float(fp.t.snow_tune.get("edge", -1.0)), 0.12, 1e-6, "fine slider → tune")
	assert_eq(fp.t.snow_tune.size(), 1, "only differences stored")
	d._sn_nmode.selected = 2
	d._sn_nmode.item_selected.emit(2)
	assert_eq(int(fp.t.snow_tune.get("nmode", -1)), 2, "normal mode → tune")
	d._bl_mode.item_selected.emit(1)
	assert_eq(fp.t.blend_mode, 1, "blend mode → terrain")
	d._bl["blend_noise"].value = 0.4
	assert_near(fp.t.blend_noise, 0.4, 1e-6, "blend noise → terrain")
	var lab: Label = d._sn_fine["edge"].get_parent().get_parent().get_child(d._sn_fine["edge"].get_parent().get_index() - 1)
	assert_eq(lab.text, "…край", "static label")
	fp.t.free()
	TerraSnow.set_style("settled")
	d.queue_free()
	await frames(1)
