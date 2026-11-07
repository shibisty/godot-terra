extends SceneTree
## GPU: godot --path . --rendering-method gl_compatibility -s test/check_wang_hash.gd (xvfb-run на сервере)
# Проверка: хеш раскладки тайлов Ванга в шейдере рельефа = C++ material_tile_index (GPU, без рельефа).
var n := 0
var vp: SubViewport
func _init() -> void:
	var src := FileAccess.get_file_as_string("res://addons/terra/shaders/terra_terrain.gdshader")
	var a := src.find("uint wang_mix(")
	var b := src.find("void fragment()")
	var funcs := src.substr(a, b - a)
	var sh := Shader.new()
	sh.code = "shader_type canvas_item;\nuniform float lay_seed = 3.0;\n" + funcs + """
void fragment() {
	vec2 p = floor(FRAGCOORD.xy) - 32.0;
	vec2 w = wang_uv(p + 0.5, vec4(0.0, lay_seed, 1.0, 0.0));
	// атлас: (t + 0.5·0 + f) / 4 → тайл = floor(w·4)
	vec2 t = floor(w * 4.0);
	COLOR = vec4((t.x + 4.0 * t.y) / 15.0, 0.0, 0.0, 1.0);
}
"""
	vp = SubViewport.new()
	vp.size = Vector2i(64, 64)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var cr := ColorRect.new()
	cr.size = Vector2(64, 64)
	var m := ShaderMaterial.new()
	m.shader = sh
	cr.material = m
	vp.add_child(cr)
	root.add_child(vp)
func _process(_d: float) -> bool:
	n += 1
	if n < 4:
		return false
	var img := vp.get_texture().get_image()
	var bad := 0
	for y in 64:
		for x in 64:
			var want: int = TerraNative.core().call("material_tile_index", x - 32, y - 32, 3)
			var got := roundi(img.get_pixel(x, y).r * 15.0)
			if got != want:
				bad += 1
	print("wang hash mismatches: %d / 4096" % bad)
	return true
