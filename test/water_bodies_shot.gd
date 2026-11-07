extends SceneTree
## WT3-WT5: кадры водоёмов на маленьком синтетическом рельефе (TerraTerrain, мир на диске /tmp/wb_world: кратер-озеро,
## долина с рекой и порогом, площадка с ямками-лужами): озеро «залить до перелива», река по Path3D, лужи после дождя.
## Волны - служебный источник FFT (моря в сцене нет) или море-погода (WEATHER=1).
## xvfb-run -a -s "-screen 0 1280x720x24" godot --resolution 1280x720 --path . -s test/water_bodies_shot.gd --
##   /tmp/water_bodies [виды: overview,lake,river,rapids,puddles]
## Окружение: BODIES=lake,river,puddles - только эти; LEVEL=м - уровень озера (иначе - до перелива); WEATHER=балл -
## море-погода (draw_sea выкл.); ZONES=1 - зоны поверхностей Terra.
## Кадр вида - <префикс>_<вид>.png.

const WORLD_DIR := "/tmp/wb_world"
const R := 640.0

var _out := "/tmp/water_bodies"
var _views: PackedStringArray = ["overview", "lake", "river", "rapids", "puddles"]
var _t: TerraTerrain
var _cam: Camera3D
var _lake: TerraLake
var _river: TerraRiver
var _pud: TerraPuddles
var _n := 0
var _vi := 0
var _wait := 0
var _ready_n := 0


## Рельеф (мир, м): равнина с наклоном, кратер-озеро в (0, 0), долина реки у x ~ 110 с порогом у z = 0, ямки у (40, 80).
static func height(x: float, z: float) -> float:
	var h := 3.0 + 0.004 * z + 0.5 * sin(x / 23.0) * cos(z / 31.0)
	var r := sqrt(x * x + z * z)
	h += -7.0 * exp(-pow(r / 35.0, 2.0)) + 2.0 * exp(-pow((r - 52.0) / 11.0, 2.0))
	var xc := 112.0 + 10.0 * sin(z / 45.0)
	var tr := exp(-pow((x - xc) / 11.0, 2.0))
	h += tr * (-4.5 + 0.012 * z + 0.9 * exp(-pow(z / 4.0, 2.0)))
	# площадка луж: выровнена, ямки 8-15 см
	var pz := Vector2(x - 40.0, z - 80.0)
	var flat := exp(-pz.length_squared() / (14.0 * 14.0))
	h = lerpf(h, 3.2 + 0.004 * z, flat * 0.9)
	var dims := [Vector2(-3, -2), Vector2(2.5, 1.5), Vector2(-1, 4), Vector2(5, -3.5), Vector2(-6, 3), Vector2(1, -6)]
	for i in dims.size():
		var d: Vector2 = pz - dims[i]
		h -= (0.09 + 0.012 * i) * exp(-d.length_squared() / (1.1 + 0.25 * i))
	return h


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		_out = a[0]
	if a.size() > 1:
		_views = a[1].split(",")
	_make_world()
	var root := Node3D.new()
	root.name = "Scene"
	get_root().add_child(root)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.25, 0.45, 0.75)
	sm.sky_horizon_color = Color(0.65, 0.74, 0.84)
	sm.ground_horizon_color = Color(0.65, 0.74, 0.84)
	sky.sky_material = sm
	e.background_mode = Environment.BG_SKY
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_energy = 1.25
	sun.light_color = Color(1.0, 0.96, 0.88)
	sun.rotation_degrees = Vector3(-32.0, 140.0, 0.0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 400.0
	root.add_child(sun)
	if OS.get_environment("WEATHER") != "":
		var o := TerraOcean.new()
		o.name = "Weather"
		o.draw_sea = false
		o.beaufort = float(OS.get_environment("WEATHER"))
		root.add_child(o)
	_t = TerraTerrain.new()
	_t.name = "Terrain"
	_t.world_path = WORLD_DIR
	_t.stream_radius = 1
	_t.collision_in_game = false
	_t.wetness = 0.25
	_t.use_zones = OS.get_environment("ZONES") != ""
	root.add_child(_t)
	var nob := OS.get_environment("NOBODIES") != ""
	var only := OS.get_environment("BODIES")
	_lake = TerraLake.new()
	_lake.name = "Lake"
	_lake.radius = 75.0
	_lake.preset = "svitiaz"
	if not nob and (only == "" or only.contains("lake")):
		_t.add_child(_lake)
	_lake.position = Vector3(-4.0, 0.0, 6.0)
	_river = TerraRiver.new()
	_river.name = "River"
	_river.width = 9.0
	_river.discharge = 14.0
	if not nob and (only == "" or only.contains("river")):
		_t.add_child(_river)
	var pts := PackedVector3Array()
	for i in 13:
		var z := -150.0 + 25.0 * i
		pts.append(Vector3(112.0 + 10.0 * sin(z / 45.0), 0.0, z))
	_river.ensure_path(pts)
	_pud = TerraPuddles.new()
	_pud.name = "Puddles"
	_pud.size = Vector2(26.0, 26.0)
	_pud.cell = 0.25
	_pud.fill = 0.85
	_pud.rain = 0.35
	if not nob and (only == "" or only.contains("puddles")):
		_t.add_child(_pud)
	_pud.position = Vector3(40.0, 0.0, 80.0)
	_cam = Camera3D.new()
	_cam.far = 4000.0
	_cam.fov = 60.0
	root.add_child(_cam)
	_cam.make_current()
	_set_view(_views[0])


## Мир на диске: тайлы уровней 0..5 вокруг начала (±R) из height(), дальше - ровный генератор.
func _make_world() -> void:
	if DirAccess.dir_exists_absolute(WORLD_DIR):
		OS.execute("rm", ["-rf", WORLD_DIR])
	var w := TerraWorld.create(WORLD_DIR, {"name": "wb", "n": 257, "spacing": 1.0, "levels": 8, "generator": {
		"type": "noise", "seed": 3, "base": 3.0, "continent_amp": 0.0, "mountain_amp": 0.0, "hills_amp": 0.0,
		"detail_amp": 0.0}})
	for lv in 6:
		var ts := w.tile_size(lv)
		var sp := w.spacing_at(lv)
		var c0 := w.tile_coord(lv, -R, -R)
		var c1 := w.tile_coord(lv, R, R)
		for tz in range(c0.y, c1.y + 1):
			for tx in range(c0.x, c1.x + 1):
				var t := TerraTile.create(lv, Vector2i(tx, tz), w.n)
				for j in w.n:
					for i in w.n:
						t.heights[j * w.n + i] = height(tx * ts + i * sp, tz * ts + j * sp)
				t.has_data = true
				w.insert(t)
				w.mark_dirty(t)
	w.save()
	print("world saved")


func _set_view(v: String) -> void:
	match v:
		"overview":
			_look(Vector3(55.0, 55.0, 175.0), Vector3(50.0, 0.0, 5.0))
		"lake":
			_look(Vector3(-38.0, 9.0, 62.0), Vector3(5.0, 0.0, -5.0))
		"lake_under":
			# WT9: камера под водой озера (уровень - по запросу воды у камеры, не уровень моря)
			_look(Vector3(-6.0, _lake.level - 1.6, 4.0), Vector3(14.0, _lake.level - 3.5, -8.0))
		"lake_line":
			_look(Vector3(-6.0, _lake.level + 0.05, 4.0), Vector3(14.0, _lake.level, -8.0))
		"river":
			_look(Vector3(92.0, 9.0, 52.0), Vector3(114.0, 0.0, -2.0))
		"puddles":
			_look(Vector3(41.0, height(41.0, 89.0) + 1.7, 89.0), Vector3(39.0, height(39.0, 79.0), 79.0))
		"puddles_top":
			_cam.position = Vector3(40.0, height(40.0, 80.0) + 16.0, 80.01)
			_cam.basis = Basis.looking_at(Vector3(0, -1, -0.001), Vector3.FORWARD)
		"rapids":
			var zc := -22.0
			var xc := 112.0 + 10.0 * sin(zc / 45.0)
			_look(Vector3(xc - 13.0, height(xc - 13.0, zc) + 2.5, zc), Vector3(112.0 + 10.0 * sin(6.0 / 45.0), height(112.0, 6.0), 6.0))


func _look(p: Vector3, target: Vector3) -> void:
	_cam.position = p
	_cam.basis = Basis.looking_at(target - p, Vector3.UP)


func _process(_d: float) -> bool:
	_n += 1
	if _n % 50 == 0:
		var wm := TerraWaterMap.existing(_t.world) if _t.world != null else null
		if wm != null:
			print("water map: tiles %d, build %.0f ms, busy %s" % [wm.tiles.size(), wm.build_ms, wm.busy()])
		print("frame ", _n, " cov ", _t.streamer.coverage(0) if _t.streamer else -1.0, " busy ", [_lake.busy(), _river.busy(), _pud.busy()], " wait ", _wait, " t ", Time.get_ticks_msec())
	if _n > 6000:
		print("timeout")
		return true
	if _t.streamer == null or _t.streamer.coverage(0) < 1.0:
		return false
	if _lake.level == 0.0 and _ready_n == 0 and _lake.is_inside_tree():
		if OS.get_environment("LEVEL") != "":
			_lake.level = float(OS.get_environment("LEVEL"))
		else:
			var lv := _lake.fill_to_spill()
			print("lake spill level ", lv)
	_ready_n += 1
	if _lake.busy() or _river.busy() or _pud.busy():
		return false
	_wait += 1
	if _wait < 45:
		return false
	if _lake.grid != null and _vi == 0:
		var g := _lake.grid
		var worst := 0.0
		var wp := Vector2.ZERO
		var lo := INF
		for k in g.h.size():
			var p := g.point(k % g.nx, k / g.nx)
			lo = minf(lo, g.h[k])
			var d := absf(g.h[k] - height(p.x, p.y))
			if d > worst:
				worst = d
				wp = p
		print("lake grid: min ", lo, " worst ", worst, " at ", wp, " origin ", _lake.origin_offset(), " frame ", _lake.frame().origin)
	var v := _views[_vi]
	var img := get_root().get_texture().get_image()
	var path := "%s_%s.png" % [_out, v]
	img.save_png(path)
	var uw: Underwater = null
	var src := TerraWater.wave_source()
	if src != null and src.underwater != null:
		uw = src.underwater
	if uw != null:
		print("underwater: depth %.2f frac %.2f kind %s" % [uw.depth, uw.under_frac, uw.water.get("kind", "")])
	print("saved ", path, " lake ", _lake.stats, " river ", _river.stats, " puddles ", _pud.stats,
		" src ", TerraWater.wave_source(), " fft ", TerraWater.wave_source() != null and TerraWater.wave_source().fft != null and TerraWater.wave_source().fft.gpu_ready)
	_vi += 1
	if _vi >= _views.size():
		return true
	_set_view(_views[_vi])
	_wait = 0
	return false
