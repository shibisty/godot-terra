extends SceneTree
const _Cards := preload("res://addons/terra/core/terra_plant_cards.gd")
## IM1: проверка импостеров на одном виде (контейнер, xvfb): сетка LOD 0, сетка LOD 2 и импостер рядом при ~120 и
## ~60 пикс. высоты; атлас (слои tex0 / tex1) — в PNG. Аргументы: sp=pine (вид), season=0.55, out=/tmp/imp.
## xvfb-run -a godot --rendering-driver vulkan -s res://test/impostor_shot.gd -- sp=apple season=0.8
## IM2: mode=cards — карточки ветвей против LOD 0 / LOD 1 при ~250 пикс. (px=250).

var _args := {"mode": "imp", "px": "", "bake_lod": "0", "sp": "pine", "season": "0.55", "out": "/tmp/imp", "w": "960", "h": "540", "age": "0.7"}
var _baker: TerraImpostorBaker
var _built := {}
var _meshes := []
var _phase := 0
var _t := 0
var _vp: SubViewport
var _prep := {}


func _init() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=")
		if kv.size() == 2:
			_args[kv[0]] = kv[1]
	DirAccess.make_dir_recursive_absolute(_args["out"])
	var sp := TerraPlantLab.spec(_args["sp"])
	for lod in ([0, 1] if _args["mode"] == "cards" else [0, 2]):
		var raw := TerraPlantLab.generate_raw(sp, float(_args["age"]), 1.0, 3, lod, {"no_near_needles": true})
		var f := TerraPlantLab.finish(sp, raw, float(_args["age"]), 1.0, 3, {})
		_meshes.append(f["mesh"])
	print("LOD0 tris ", _meshes[0].get_faces().size() / 3, ", LOD2 tris ", _meshes[1].get_faces().size() / 3)
	_baker = TerraImpostorBaker.new()
	root.add_child(_baker)
	_baker.baked.connect(_on_baked)
	var mats := []
	for s in (_meshes[0] as Mesh).get_surface_count():
		mats.append((_meshes[0] as Mesh).surface_get_material(s))
	var keys := TerraPlantImpostor.keys_for(mats)
	print("keys ", keys)
	_t = Time.get_ticks_msec()
	# bake_lod=2 — запекание из LOD 2 (llvmpipe: 64 копии LOD 0 × 3 прохода — минуты на кадр)
	var src: Mesh = _meshes[1] if _args["bake_lod"] != "0" else _meshes[0]
	if _args["mode"] == "cards":
		_prep = _Cards.prepare(src)
		print("clusters ", (_prep["clusters"] as Array).size(), ", cards ", (_prep["cards"] as Array).size(), ", dens ", _prep["dens"])
		_baker.bake_items(_prep["items"], _prep["cam"], _Cards.SIZE, keys)
	else:
		_baker.bake(src, keys)


func _on_baked(_id: int, res: Dictionary) -> void:
	print("baked in ", Time.get_ticks_msec() - _t, " ms, sphere ", res["sphere"])
	for k in (res["t0"] as Array).size():
		(res["t0"][k] as Image).save_png("%s/atlas0_k%d.png" % [_args["out"], k])
		(res["t1"][k] as Image).save_png("%s/atlas1_k%d.png" % [_args["out"], k])
	if _args["mode"] == "cards":
		res["sphere"] = TerraPlantImpostor.sphere_of(_meshes[0])
	_built = TerraPlantImpostor.build(res, _args.get("compress", "1") == "1")
	print("built bytes ", _built.get("bytes", 0))
	_scene()


func _scene() -> void:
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
	env.ambient_light_energy = 0.6
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	_vp.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, -30, 0)
	sun.shadow_enabled = true
	_vp.add_child(sun)
	var sph: Vector4 = _built["sphere"]
	var H := sph.y + sph.w
	var cam := Camera3D.new()
	cam.fov = 60.0
	# две строки: вблизи (~120 пикс. высоты) и дальше (~60): слева LOD 0, середина LOD 2, справа импостер
	var tpx := float(_args["px"]) if _args["px"] != "" else (250.0 if _args["mode"] == "cards" else 120.0)
	var d1 := H / (tpx / float(_args["h"]) * 2.0 * tan(deg_to_rad(30.0)))
	cam.position = Vector3(0, sph.y, d1)
	_vp.add_child(cam)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(400, 400)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.3, 0.35, 0.2)
	ground.material_override = gm
	_vp.add_child(ground)
	var mats := []
	for s in (_meshes[0] as Mesh).get_surface_count():
		mats.append((_meshes[0] as Mesh).surface_get_material(s))
	var imp_mat := _Cards.material(_built, mats) if _args["mode"] == "cards" else TerraPlantImpostor.material(_built, mats)
	var quad: Mesh = _Cards.cards_mesh(_prep["clusters"], _prep["cards"], _prep["dens"]) if _args["mode"] == "cards" else TerraPlantImpostor.quad_mesh(sph)
	var season := float(_args["season"])
	for row in 2:
		var z := 0.0 if row == 0 else -d1
		for col in 3:
			var mi := MeshInstance3D.new()
			if col == 2:
				mi.mesh = quad
				mi.material_override = imp_mat
			else:
				mi.mesh = _meshes[0] if col == 0 else _meshes[1]
			var spread := H * 0.9
			mi.position = Vector3((col - 1) * spread + (0.0 if row == 0 else 0.45 * H), 0, z)
			_vp.add_child(mi)
			mi.set_instance_shader_parameter("plant_state", Vector4(1.0, season, 0.0, 0.0))
			mi.set_instance_shader_parameter("plant_wind", Vector4(1.0, 0.0, 0.0, 0.4))
	_phase = 1
	_t = 0


var _fr := 0


func _process(_dt: float) -> bool:
	_fr += 1
	if _fr % 10 == 0:
		print("frame ", _fr, " ", Time.get_ticks_msec() / 1000.0, " s, baker busy ", _baker.busy())
	if _phase == 1:
		_t += 1
		if _t > 30:
			var img := _vp.get_texture().get_image()
			img.save_png("%s/%s_%s_%s.png" % [_args["out"], "cards" if _args["mode"] == "cards" else "compare", _args["sp"], _args["season"]])
			print("saved compare")
			return true
	return false
