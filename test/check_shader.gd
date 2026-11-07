extends SceneTree
## Компиляция шейдера рельефа (GLES3 / Vulkan): godot --path . --rendering-method gl_compatibility -s test/check_shader.gd — ошибки SHADER ERROR в выводе.
var n := 0
func _init() -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = PlaneMesh.new()
	var m := ShaderMaterial.new()
	m.shader = load("res://addons/terra/shaders/terra_terrain.gdshader")
	mi.material_override = m
	root.add_child(mi)
	var c := Camera3D.new()
	c.position = Vector3(0, 3, 3)
	root.add_child(c)
	c.look_at(Vector3.ZERO)
func _process(_d: float) -> bool:
	n += 1
	return n > 3
