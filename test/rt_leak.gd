extends SceneTree
## 13.11: замер роста видеобуферов в RT-пути (RT-тени солнца E20b/E20d, DDGI E12). Без RT и DDGI буферы стоят на
## ~400 МБ, с ними росли с каждым местом набора cover (686 → 1178 МБ). Камера ходит туда-обратно между двумя местами
## (A — у игрока, B — в 700 м): одни и те же места, рельеф и лес уже в кэшах, рост — только от пересборок.
## Фазы (каждая — 6 переходов, буферы после каждого):
##   1. как было: RT-лес и прокси рельефа создают новые MultiMesh / ArrayMesh на каждую пересборку;
##   2. reuse: те же узлы и сетки с новыми данными (TerraRtForest.reuse, TerraRtProxy.reuse);
##   3. без RT-леса (reuse);
##   4. без RT-леса и без прокси рельефа (RT-тени и DDGI — как в настройках).
## ПК: rt_leak.bat; итог — в консоли и user://shots/rtleak_<время>.txt.

const TRIPS := 6
const WARM := 2
const WAIT_MIN_MS := 7000
const WAIT_MAX_MS := 45000
const FOREST_RT := preload("res://addons/terra/runtime/terra_rt_forest.gd")
const PROXY_RT := preload("res://addons/terra/runtime/terra_rt_proxy.gd")

var _g: StandGame
var _state := "load"
var _t0 := 0
var _a := Vector2.ZERO
var _b := Vector2.ZERO
var _phase := -1
var _trip := 0
var _warm := 0
var _out := PackedStringArray()
var _ph_start := 0.0
var _prev := 0.0
var _path := ""

const PHASES := [
	{"name": "1. как было (новые MultiMesh и сетки на каждую пересборку)", "reuse": false, "forest": true, "proxy": true},
	{"name": "2. reuse (те же узлы и сетки)", "reuse": true, "forest": true, "proxy": true},
	{"name": "3. без RT-леса", "reuse": true, "forest": false, "proxy": true},
	{"name": "4. без RT-леса и прокси рельефа", "reuse": true, "forest": false, "proxy": false},
]


func _init() -> void:
	_path = "user://shots/rtleak_%s.txt" % Time.get_datetime_string_from_system().replace(":", "-")
	DirAccess.make_dir_recursive_absolute("user://shots")
	_start.call_deferred()
	_t0 = Time.get_ticks_msec()


func _start() -> void:
	StandSettings.load_and_apply()
	_g = load("res://stand/game.tscn").instantiate()
	get_root().add_child(_g)


func _left() -> String:
	return preload("res://test/veg_bench.gd").forest_left(_g.forest)


func _process(_d: float) -> bool:
	match _state:
		"load":
			if _g == null or not _g.built:
				return Time.get_ticks_msec() - _t0 > 600000
			_state = "forest"
			_t0 = Time.get_ticks_msec()
		"forest":
			if _left() == "" or Time.get_ticks_msec() - _t0 > 600000:
				_begin()
		"wait":
			var w := Time.get_ticks_msec() - _t0
			if w >= WAIT_MIN_MS and (_left() == "" or w > WAIT_MAX_MS):
				return _arrived()
	return false


func _begin() -> void:
	_g.toggle_free_cam()
	_g.free_cam.set_process_unhandled_input(false)
	_g.free_cam.set_process(false)
	_g.set_process_unhandled_input(false)
	var p := _g.player.global_position
	_a = Vector2(p.x, p.z)
	var to_summit := Vector2(StandGame.SUMMIT.x - p.x, StandGame.SUMMIT.z - p.z).normalized()
	_b = _a + Vector2(-to_summit.y, to_summit.x) * 700.0          # вдоль склона: та же высота, другой лес
	_out.append("Замер RT-буферов, %s; %s · %s" % [Time.get_datetime_string_from_system(), RenderingServer.get_video_adapter_name(),
		RenderingServer.get_current_rendering_driver_name()])
	_out.append("A (%.0f, %.0f), B (%.0f, %.0f); настройки: %s" % [_a.x, _a.y, _b.x, _b.y, _rt_settings()])
	_out.append("прогрев: %d перехода" % WARM)
	_go()


func _rt_settings() -> String:
	var parts := []
	for k in ["rt_shadows", "ddgi"]:
		parts.append("%s=%s" % [k, str(StandSettings.adv.get(k, "?"))])
	return ", ".join(parts)


func _go() -> void:
	var q := _b if (_trip + _warm) % 2 == 0 else _a
	_g.player.place_at(q.x, q.y)
	var y := _g.player.global_position.y + 1.6
	var dir := Vector3(StandGame.SUMMIT.x - q.x, 0, StandGame.SUMMIT.z - q.y).normalized()
	var eye := Vector3(q.x, y, q.y)
	_g.free_cam.look_at_from_position(eye, eye + dir * 50.0 + Vector3(0, -3, 0))
	_state = "wait"
	_t0 = Time.get_ticks_msec()


func _buf_mb() -> float:
	return Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0


func _counts() -> String:
	var tr: TerraFloraTrees = _g.forest.trees if _g.forest else null
	var rf = tr.rt_forest_node if tr else null
	var px = _g.terrain.proxy if _g.terrain else null
	return "RT-лес: сборок %s, крон %s; прокси: тайлов %s, сборок %s" % [str(rf.built) if rf else "-",
		str(rf.crown_count) if rf else "-", str(px.tile_count()) if px else "-", str(px.built) if px else "-"]


## Камера на месте, всё достроилось: записать буферы; следующий переход или фаза.
func _arrived() -> bool:
	var g := _g.player.global_position.y + 1.6
	_g.free_cam.global_position.y = g
	var mb := _buf_mb()
	if _phase < 0:
		_warm += 1
		_out.append("  прогрев %d: буферы %.0f МБ (текстуры %.0f); %s" % [_warm, mb,
			Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0, _counts()])
		if _warm < WARM:
			_go()
			return false
		return _next_phase(mb)
	_trip += 1
	_out.append("  переход %d: буферы %.0f МБ (%+.1f); %s" % [_trip, mb, mb - _prev, _counts()])
	_prev = mb
	_save()
	if _trip < TRIPS:
		_go()
		return false
	_out.append("  итог фазы: %+.1f МБ за %d переходов (%+.1f на переход)" % [mb - _ph_start, TRIPS, (mb - _ph_start) / TRIPS])
	return _next_phase(mb)


func _next_phase(mb: float) -> bool:
	_phase += 1
	if _phase >= PHASES.size():
		_out.append("готово")
		_save()
		print("\n".join(_out))
		print("rt_leak: ", ProjectSettings.globalize_path(_path))
		return true
	var ph: Dictionary = PHASES[_phase]
	FOREST_RT.reuse = bool(ph["reuse"])
	PROXY_RT.reuse = bool(ph["reuse"])
	var tr: TerraFloraTrees = _g.forest.trees if _g.forest else null
	if tr and tr.rt_forest != bool(ph["forest"]):
		tr.rt_forest = bool(ph["forest"])
	if _g.terrain and _g.terrain.rt_proxy != bool(ph["proxy"]):
		_g.terrain.rt_proxy = bool(ph["proxy"])
	_out.append(ph["name"] + ": начало %.0f МБ" % mb)
	_ph_start = mb
	_prev = mb
	_trip = 0
	_save()
	_go()
	return false


func _save() -> void:
	var f := FileAccess.open(_path, FileAccess.WRITE)
	if f:
		f.store_string("\n".join(_out) + "\n")
