extends SceneTree
## Листва вблизи: godot --path . -s test/plant_leaf_shot.gd -- <вид> <out.png> [back]
## LEAFOLD=1 — как было до V6–V8 (без разброса цвета, без объёма листа, хвоя без нормалей от оси).
## back — против солнца (просвет).
var _f := 0
var _out := ""
func _init():
	var a := OS.get_cmdline_user_args()
	var id := a[0] if a.size() > 0 else "oak"
	_out = a[1] if a.size() > 1 else "/tmp/claude-0/shots/leaf.png"
	var back := a.size() > 2 and a[2] == "back"
	var sp := TerraPlantLab.spec(id)
	var fo: Dictionary = sp["foliage"]
	if OS.get_environment("LEAFOLD") != "":
		fo["fold"] = 0.0
		fo["needle_radial"] = 0.0
		fo["leaf_bump"] = 0.0
		for k in ["hue_var", "sat_var", "val_var", "sun_shade", "spots", "dry_edges", "chewed", "top_gloss", "under_light"]:
			fo[k] = 0.0
	if OS.get_environment("KEEPFL") == "":
		sp.erase("flowers")
		sp.erase("fruits")
	var r := TerraPlantLab.make(sp, 0.7, 1.0, 5, 0)
	var st: Dictionary = r["stats"]
	var root := Node3D.new()
	get_root().add_child(root)
	var mi := MeshInstance3D.new()
	mi.mesh = r["mesh"]
	root.add_child(mi)
	TerraPlant.set_instance_state(mi, {"wind": 0.0, "season": float(OS.get_environment("SEASON")) if OS.get_environment("SEASON") != "" else 0.5})
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = Sky.new()
	e.sky.sky_material = ProceduralSkyMaterial.new()
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35, 160 if back else (float(OS.get_environment("SUN_Y")) if OS.get_environment("SUN_Y") != "" else -20.0), 0)
	sun.shadow_enabled = true
	root.add_child(sun)
	# 24.11: опыт «просвет листвы» — LEAF_SSS=1: вариант шейдера листа с TERRA_LEAF_SSS; солнце — в глобальную
	# terra_canopy_sun (в игре её ставит TerraSky): L.x / L.y, L.z / L.y, доля прямого света, начало карты полога
	var sd := Basis.from_euler(sun.rotation).z      # узел ещё не в дереве: global_transform пустой
	RenderingServer.global_shader_parameter_set(&"terra_canopy_sun", Vector4(sd.x / maxf(sd.y, 0.05), sd.z / maxf(sd.y, 0.05), 0.8, 1e6))
	if OS.get_environment("LEAF_SSS") == "1":
		var done := {}
		for si in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(si)
			if m is ShaderMaterial and (m as ShaderMaterial).shader != null and "leaf_tex" in (m as ShaderMaterial).shader.code \
					and "TERRA_LEAF_SSS" in (m as ShaderMaterial).shader.code:
				var src: Shader = (m as ShaderMaterial).shader
				if not done.has(src):
					var sh := Shader.new()
					sh.code = src.code.replace("shader_type spatial;", "shader_type spatial;\n#define TERRA_LEAF_SSS")
					done[src] = sh
				(m as ShaderMaterial).shader = done[src]
				if OS.get_environment("LEAF_SSS_DBG") != "":
					(m as ShaderMaterial).set_shader_parameter("leaf_sss_dbg", int(OS.get_environment("LEAF_SSS_DBG")))
				for k in ["LEAF_SSS_A", "LEAF_SSS_B"]:
					if OS.get_environment(k) != "":
						var p := OS.get_environment(k).split_floats(",")
						if p.size() == 3:
							(m as ShaderMaterial).set_shader_parameter("leaf_sss" if k == "LEAF_SSS_A" else "leaf_sss_crown", Vector3(p[0], p[1], p[2]))
		print("leaf sss: шейдеров ", done.size())
	var H := float(st["height"])
	var R := maxf(1.0, float(st.get("crown_radius", H * 0.3)))
	var cam := Camera3D.new()
	cam.fov = 45.0
	root.add_child(cam)
	var near := float(OS.get_environment("LEAF_DIST")) if OS.get_environment("LEAF_DIST") != "" else 3.5
	var ty := float(OS.get_environment("LEAF_Y")) if OS.get_environment("LEAF_Y") != "" else 0.6
	var tx := float(OS.get_environment("LEAF_X")) if OS.get_environment("LEAF_X") != "" else 0.7
	var target := Vector3(R * tx, H * ty, 0)
	cam.look_at_from_position(target + Vector3(near, 0.4, near * 0.4), target)
	cam.make_current()
	print("%s h %.1f crown %.1f" % [id, H, R])
func _process(_d):
	_f += 1
	if _f == 8:
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out)
		return true
	return false
