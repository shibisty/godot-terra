extends "res://tests/terra/framework/test_case.gd"
## WT10: перенос Mariner tests/unit/test_crest_lip.gd.
## W13, правка 30.10 (2): язык волны-убийцы - отдельная сетка CrestLip: срезы вдоль гребня x точки языка, в игре
## после RogueWave.spawn - видна, разложена под ширину фронта; без волны - скрыта. Стёкла (W15 без жидкости MPM):
## отрезок снаружи внутрь через стекло - попадание с u, v в стекле; мимо и изнутри - нет.


## Terra (WT10): море - узел TerraOcean (в Mariner - автозагрузка Ocean), свой на каждый тест; тесты с судном,
## жидкостью, грузом и сценой игры Mariner не перенесены (их нет в Terra).
var Ocean: TerraOcean


func _new_ocean() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
	Ocean = TerraOcean.new()
	add_child(Ocean)



func test_mesh_layout() -> void:
	var m := CrestLip.build_mesh(192.0, 650.0, 48)
	var n := m.surface_get_array_len(0)
	var ns := n / 48
	print("    lip mesh: %d sections x 48 points, %d triangles" % [ns, m.surface_get_array_index_len(0) / 3])
	assert_eq(n % 48, 0)
	assert_eq(m.surface_get_array_index_len(0), (ns - 1) * 47 * 6)
	var v: PackedVector3Array = m.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	assert_near(v[0].x, -0.9 * 650.0, 0.01)
	assert_near(v[n - 1].x, 0.9 * 650.0, 0.01)
	assert_eq(v[47].y, 47.0)
	assert_lte_i(ns, CrestLip.MAX_SECTIONS)


func assert_lte_i(a: int, b: int) -> void:
	assert_true(a <= b, "%d <= %d" % [a, b])



func before_each() -> void:
	_new_ocean()


func after_each() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
