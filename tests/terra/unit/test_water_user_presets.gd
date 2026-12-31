extends "res://tests/terra/framework/test_case.gd"
## WT11: ручные правки воды сохраняются со сценой (вся вода - water_custom, а не только id пресета); свой пресет -
## в res://presets/my_water.json (группа «Свои», с настройками волн и пены), виден морю и водоёмам; удаление.

const Dock := preload("res://addons/terra_water/editor/water_dock.gd")
const PATH := "res://presets/my_water.json"

var _had_file := false
var _backup := ""


func before_all() -> void:
	_had_file = FileAccess.file_exists(PATH)
	if _had_file:
		_backup = FileAccess.get_file_as_string(PATH)


func after_all() -> void:
	if _had_file:
		var f := FileAccess.open(PATH, FileAccess.WRITE)
		f.store_string(_backup)
		f.close()
	elif FileAccess.file_exists(PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))
	TerraOcean.reload_presets()


func test_custom_water_saved_with_scene() -> void:
	var o := TerraOcean.new()
	o.name = "Ocean"
	add_child(o)
	o.set_water_preset("baltic")
	o.set_water("clarity", 2.2)
	o.set_water("sand", 0.4)
	assert_eq(o.water_preset, "custom")
	assert_eq(o.water_base, "baltic")
	assert_near(float(o.water_custom["clarity"]), 2.2, 1e-6, "edits kept for saving")
	var root := Node3D.new()
	root.name = "R"
	remove_child(o)
	root.add_child(o)
	o.owner = root
	var ps := PackedScene.new()
	assert_eq(ps.pack(root), OK)
	root.free()
	var inst := ps.instantiate()
	add_child(inst)
	var o2 := inst.get_node("Ocean") as TerraOcean
	assert_eq(o2.water_preset, "custom")
	assert_near(float(o2.water.get("clarity", 0.0)), 2.2, 1e-6, "loaded water - the edited one")
	assert_near(float(o2.water.get("sand", 0.0)), 0.4, 1e-6)
	assert_near(o2.water_visibility(), o2.water_visibility(), 1e-9)
	var vis_custom := o2.water_visibility()
	o2.set_water_preset("baltic")
	assert_true(o2.water_custom.is_empty(), "a preset again - no custom edits")
	assert_ne(o2.water_visibility(), vis_custom, "edits changed the look")
	inst.free()


func test_user_preset_roundtrip() -> void:
	var o := TerraOcean.new()
	add_child(o)
	o.set_water_preset("atlantic")
	o.set_water("plankton", 0.7)
	o.wave_spread = 6.5
	assert_eq(o.save_user_preset("my_test_sea", "Моё море"), OK)
	assert_true(FileAccess.file_exists(PATH), "file written")
	assert_has(TerraOcean.user_presets(), "my_test_sea")
	assert_eq(o.water_preset, "my_test_sea", "the new preset is selected")
	assert_eq(TerraOcean.preset_name("my_test_sea", "ru"), "Моё море")
	var groups := []
	for g in TerraOcean.preset_groups():
		groups.append(g[0])
	assert_has(groups, "user", "group «Свои»")
	o.set_water_preset("atlantic")
	o.wave_spread = 2.0
	o.set_water_preset("my_test_sea")
	assert_near(float(o.water["plankton"]), 0.7, 1e-6, "water of the user preset")
	assert_near(o.wave_spread, 6.5, 1e-6, "its wave settings too")
	# вид воды пресета - запросом по id (подводный вид, водоёмы)
	assert_false(TerraWater.look_full("my_test_sea").is_empty())
	# встроенный id нельзя перезаписать
	assert_ne(o.save_user_preset("atlantic", "X"), OK)
	assert_eq(o.delete_user_preset("my_test_sea"), OK)
	assert_false(TerraOcean.user_presets().has("my_test_sea"), "deleted")
	o.free()


func test_dock_edits_and_saves() -> void:
	var o := TerraOcean.new()
	add_child(o)
	var d = Dock.new()
	add_child(d)
	d.bind(o)
	var s: HSlider = d.water_rows["clarity"]
	s.value = 1.7
	assert_eq(o.water_preset, "custom", "slider edit -> custom water")
	assert_near(float(o.water["clarity"]), 1.7, 1e-6)
	assert_eq(d.save_user_preset("Тест панели"), OK)
	assert_true(o.water_preset.begins_with("my_"), o.water_preset)
	var id := o.water_preset
	d.delete_user_preset()
	assert_false(TerraOcean.user_presets().has(id), "deleted from the dock")
	assert_eq(o.water_preset, "custom", "water stays as it was")
	assert_near(float(o.water["clarity"]), 1.7, 1e-6)
	d.free()
	o.free()
