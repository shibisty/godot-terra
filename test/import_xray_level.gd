extends SceneTree
## Перенос уровня X-Ray в Terra без редактора: мир + сцена для проверки.
## godot --headless --path . -s test/import_xray_level.gd -- <папка tools/xray> <папка мира> <сцена.tscn>
## пример: -- res://worlds/_xray/zaton res://worlds/zaton res://scenes/zaton.tscn

func _init() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() < 3:
		printerr("нужно: <подготовленная папка> <папка мира> <сцена.tscn>")
		quit(1)
		return
	var prep := a[0]
	var wdir := a[1]
	var scene_path := a[2]
	var r := TerraXrayImport.import_level(prep, wdir)
	if r.has("error"):
		printerr("импорт: ", r["error"])
		quit(1)
		return
	var meta: Dictionary = r["meta"]
	print("мир %s: %d тайлов L0, %d мс" % [wdir, r["tiles"], r["ms"]])
	var err := ResourceSaver.save(make_scene(meta, wdir), scene_path)
	print("сцена %s: %s" % [scene_path, error_string(err)])
	quit(0 if err == OK else 1)


## Сцена проверки: небо и солнце, рельеф (поверхности уровня, без зон — всё покрашено), вода, камера.
static func make_scene(meta: Dictionary, wdir: String) -> PackedScene:
	var root := Node3D.new()
	root.name = str(meta.get("level", "Level")).get_file().capitalize()
	var env := WorldEnvironment.new()
	env.name = "Environment"
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	e.sky = sky
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.ssao_enabled = true
	e.fog_enabled = true
	e.fog_density = 0.0004
	e.fog_aerial_perspective = 0.6
	env.environment = e
	root.add_child(env)
	env.owner = root
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-38, 35, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 600.0
	root.add_child(sun)
	sun.owner = root
	var t := TerraTerrain.new()
	t.name = "TerraTerrain"
	t.world_path = wdir
	t.create_if_missing = false
	t.use_zones = false
	t.planet_curvature = 0.0
	t.floating_origin_in_game = false
	t.surface_library = TerraXrayImport.library(meta)
	var wl = meta.get("water_level")
	if wl != null:
		t.water_level = float(wl)
	root.add_child(t)
	t.owner = root
	if wl != null:
		var water := MeshInstance3D.new()
		water.name = "Water"
		var pm := PlaneMesh.new()
		var cell := float(meta["cell"])
		var sx := float(meta["w"]) * cell
		var sz := float(meta["h"]) * cell
		pm.size = Vector2(sx, sz)
		pm.subdivide_width = 0
		water.mesh = pm
		var wm := StandardMaterial3D.new()
		wm.albedo_color = Color(0.16, 0.17, 0.11, 0.82)
		wm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		wm.roughness = 0.08
		wm.metallic_specular = 0.6
		water.material_override = wm
		water.position = Vector3(float(meta["gx0"]) * cell + sx * 0.5, float(wl), float(meta["gz0"]) * cell + sz * 0.5)
		root.add_child(water)
		water.owner = root
	var cam := TerraFlyCamera.new()
	cam.name = "Camera"
	cam.near = 0.1
	cam.far = 20000.0
	# над серединой уровня, вид на болота
	cam.position = Vector3(0, 120, 300)
	cam.rotation_degrees = Vector3(-25, 0, 0)
	cam.current = true
	root.add_child(cam)
	cam.owner = root
	var ps := PackedScene.new()
	ps.pack(root)
	return ps
