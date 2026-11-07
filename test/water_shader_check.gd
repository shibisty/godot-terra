extends SceneTree
## Компиляция шейдера водоёмов: xvfb-run godot --path . -s test/water_shader_check.gd - ошибки SHADER ERROR в выводе.
var n := 0
func _init() -> void:
	for p in ["res://addons/terra_water/shaders/inland_water.gdshader", "res://addons/terra_water/shaders/ocean_fft_clear.gdshader", "res://addons/terra_water/shaders/ocean_fft.gdshader"]:
		var mi := MeshInstance3D.new()
		mi.mesh = PlaneMesh.new()
		var m := ShaderMaterial.new()
		m.shader = load(p)
		mi.material_override = m
		root.add_child(mi)
	var c := Camera3D.new()
	root.add_child(c)
	c.look_at_from_position(Vector3(0, 3, 3), Vector3.ZERO)
func _process(_d: float) -> bool:
	n += 1
	return n > 3
