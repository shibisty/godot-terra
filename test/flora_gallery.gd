extends SceneTree
## VP9: снимок новых видов рядом (сетка LOD 0, лето) — проверка глазами форм и цветов (не тест). Нужно окно:
##   xvfb-run -a -s "-screen 0 1280x720x24" godot --resolution 1280x720 --path . -s test/flora_gallery.gd -- out=/path/gallery
##     [group=trees|shrubs|herbs|debris] [season=0.46]
## Каждый вид — по одному растению на ровной серой земле, подписи в журнале (порядок слева направо, сверху вниз).

const GROUPS := {
	"trees": ["beech", "hornbeam", "maple", "linden", "ash", "alder", "aspen", "rowan", "larch", "fir"],
	"shrubs": ["elder", "hawthorn", "blackthorn", "raspberry", "bramble", "hazel", "bilberry", "bracken", "male_fern"],
	"herbs": ["clover", "wood_sorrel", "lily_valley", "strawberry", "violet", "anemone", "nettle", "burdock", "cow_parsley",
		"yarrow", "st_johns_wort", "plantain", "timothy", "wood_reed", "moss", "grass_meadow"],
	"debris": ["log", "log_conifer", "stump", "stump_conifer", "branches", "boulder", "snag", "snag_birch"],
}

var _out := "user://gallery"
var _group := "trees"
var _season := 0.46
var _n := 0
var _cam: Camera3D


func _init() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=")
		if kv.size() == 2:
			match kv[0]:
				"out": _out = kv[1]
				"group": _group = kv[1]
				"season": _season = float(kv[1])
	var root := Node3D.new()
	get_root().add_child(root)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40.0, 150.0, 0.0)
	sun.light_energy = 1.6
	sun.shadow_enabled = true
	root.add_child(sun)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = Sky.new()
	e.sky.sky_material = ProceduralSkyMaterial.new()
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.environment = e
	root.add_child(env)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(400, 400)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.35, 0.33, 0.3)
	ground.material_override = gm
	root.add_child(ground)
	var ids: Array = GROUPS.get(_group, [])
	var cols := 5 if _group == "trees" else (5 if _group != "herbs" else 6)
	var sp: float = {"trees": 18.0, "shrubs": 4.5, "herbs": 0.9, "debris": 9.0}[_group]
	for i in ids.size():
		var id: String = ids[i]
		var spec := TerraPlantLab.spec(id)
		var vit := 0.0 if str(spec.get("form", "")) == "debris" else 0.95
		var r := TerraPlantLab.make(spec, 0.9, vit, 3, 0, {"no_near_needles": true})
		if r.is_empty():
			print("  no mesh: ", id)
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = r["mesh"]
		root.add_child(mi)
		mi.position = Vector3((i % cols - (cols - 1) * 0.5) * sp, 0.0, -(i / cols) * sp)
		TerraPlant.set_instance_state(mi, {"season": _season, "wind": 0.0})
		print("  %2d %-14s H %.2f tris %d" % [i, id, float(r["stats"].get("height", 0.0)), int(r["stats"].get("tris", 0))])
	_cam = Camera3D.new()
	_cam.fov = 50.0
	root.add_child(_cam)
	var rows := ceili(ids.size() / float(cols))
	var depth: float = rows * sp
	var w: float = cols * sp
	# вся сетка в кадре: сверху-спереди, под углом ~35°
	var dist := maxf(w, depth) * 0.62
	_cam.look_at_from_position(Vector3(0.0, dist * 0.55, sp * 0.8 + dist * 0.75), Vector3(0.0, sp * 0.15, -depth * 0.4))
	_cam.make_current()


func _process(_d: float) -> bool:
	_n += 1
	if _n == 6:
		DirAccess.make_dir_recursive_absolute(_out)
		var path := _out.path_join("gallery_%s.png" % _group)
		get_root().get_texture().get_image().save_png(path)
		print("saved ", path)
		quit(0)
		return true
	return false
