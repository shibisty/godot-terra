extends SceneTree
## DC1.1: покров у земли (щебень, подушки мха, кочки) — снимок рядом: строки — виды, столбцы — LOD 0 / 1 / 2.
## xvfb-run -a godot --rendering-driver vulkan -s res://test/cover_shot.gd -- sp=stones_small,moss_cushion,tussock out=/tmp/cover.png

var _args := {"sp": "stones_small,moss_cushion,tussock", "out": "/tmp/cover.png", "season": "0.6", "w": "1280", "h": "720", "var": "0", "actor": ""}
var _vp: SubViewport
var _t := 0


func _init() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=")
		if kv.size() == 2:
			_args[kv[0]] = kv[1]
	_vp = SubViewport.new()
	_vp.size = Vector2i(int(_args["w"]), int(_args["h"]))
	_vp.own_world_3d = true
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_vp)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.55, 0.7, 0.9)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.6, 0.7, 0.85)
	env.ambient_light_energy = 0.5
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	_vp.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45, -30, 0)
	sun.shadow_enabled = true
	_vp.add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(40, 40)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.32, 0.3, 0.24)
	ground.material_override = gm
	_vp.add_child(ground)
	var ids: PackedStringArray = _args["sp"].split(",")
	for row in ids.size():
		var sp := TerraPlantLab.spec(ids[row])
		for lod in 3:
			for vi in 2:
				var raw := TerraPlantLab.generate_raw(sp, 0.8, 0.9, 3 + vi * 11 + int(_args["var"]), lod, {})
				var f := TerraPlantLab.finish(sp, raw, 0.8, 0.9, 3 + vi * 11, {"lod": lod})
				var mi := MeshInstance3D.new()
				mi.mesh = f["mesh"]
				var tris := 0
				for s in (f["mesh"] as Mesh).get_surface_count():
					tris += ((f["mesh"] as Mesh).surface_get_arrays(s)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
				print(ids[row], " lod ", lod, " var ", vi, " tris ", tris)
				mi.position = Vector3((lod - 1) * 1.6 + (vi - 0.5) * 0.7, 0.0, -float(row) * 1.3)
				_vp.add_child(mi)
				mi.set_instance_shader_parameter("plant_state", Vector4(1.0, float(_args["season"]), 0.0, 0.0))
	if _args["actor"] != "":
		var a: PackedStringArray = _args["actor"].split(":")
		RenderingServer.global_shader_parameter_set(&"terra_actor", Vector4(float(a[0]), 0.0, float(a[1]), 0.42))
		RenderingServer.global_shader_parameter_set(&"terra_actor_k", Vector4(1.0, 1.9, 0.0, 0.0))
	var cam := Camera3D.new()
	cam.fov = 45.0
	_vp.add_child(cam)
	cam.look_at_from_position(Vector3(0, 1.6, 2.2), Vector3(0, 0.0, -1.3 * (ids.size() - 1) * 0.5))


func _process(_dt: float) -> bool:
	_t += 1
	if _t > 20:
		_vp.get_texture().get_image().save_png(_args["out"])
		print("saved")
		return true
	return false
