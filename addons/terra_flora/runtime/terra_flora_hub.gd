@tool
class_name TerraFloraHub
extends Node
## Общее для всех деревьев и камней: карты материалов (один набор на проект), погода, время года, ветер и время — в
## материалы. Своего состояния погоды нет: она берётся из узла TerraWeather (группа terra_weather), без него — из
## ползунков рельефа TerraTerrain. Узел создаётся сам с первым деревом или камнем и живёт в корне дерева сцены.

const BANDS := 6
const TERRAIN_GROUP := &"terra_terrain"
const WEATHER_GROUP := &"terra_weather"
## Ветер, при котором шейдер качает растения в полную силу, м/с (буря).
const STORM := 25.0
const WATCH := 2.0                      ## как часто смотреть, не сохранён ли проект материала, с

static var _one: TerraFloraHub

var bake := TerraFloraBake.new()
var maps := {}                          ## id проекта → TerraFloraMap
## Ручные значения для сцен без погоды: {"season", "wind": Vector2 м/с, "gust", "wet", "dry", "ice", "snow"}.
var manual := {}
var season := 0.55                      ## время года 0…1 (0 — 1 января)
var _mats: Array = []                   ## [WeakRef материала]
var _users := 0
var _last := {}
var _t := 0.0
var _watch := 0.0
var _mark := 0


static func shared() -> TerraFloraHub:
	if not is_instance_valid(_one):
		_one = TerraFloraHub.new()
		_one.name = "TerraFloraHub"
		_one.set_meta(&"terra_internal", true)
		(Engine.get_main_loop() as SceneTree).root.add_child.call_deferred(_one, false, Node.INTERNAL_MODE_BACK)
	return _one


func _init() -> void:
	bake.name = "Bake"
	add_child(bake)


## Дерево или камень вошли в сцену и вышли из неё; последний вышел — узел убирается (карты остаются в кэше на диске).
func enter() -> void:
	_users += 1


func leave() -> void:
	_users -= 1
	if _users <= 0:
		_close.call_deferred()


func _close() -> void:
	if _users <= 0 and is_inside_tree():
		if _one == self:
			_one = null
		queue_free()


## Карты проекта (путь или имя): одни на всех; запекаются по очереди.
func map(id: String) -> TerraFloraMap:
	if maps.has(id):
		return maps[id]
	var m := TerraFloraMap.new()
	m.id = id
	maps[id] = m
	bake.want(m)
	return m


## Библиотека материалов изменилась (проект сохранён в редакторе) — перечитать; что не менялось, не перепекается.
func refresh() -> void:
	for id: String in maps:
		bake.want(maps[id])


## Материал с flora_surface.gdshaderinc будет получать погоду, время года и ветер.
func bind(m: ShaderMaterial) -> void:
	_mats.append(weakref(m))
	for k: StringName in _last:
		m.set_shader_parameter(k, _last[k])


func _process(dt: float) -> void:
	push(dt)
	_watch -= dt
	if _watch <= 0.0:
		_watch = WATCH
		var mark := TerraFloraProjects.library_mark()
		if mark != _mark:
			if _mark != 0:
				refresh()
			_mark = mark


## Собрать состояние мира и раздать, что изменилось.
func push(dt := 0.0) -> void:
	if not is_inside_tree():
		return
	var v := gather(get_tree())
	season = v[&"season"]
	if (v[&"flora_wind"] as Vector4).z > 0.0:
		_t = fmod(_t + dt, 3600.0)
	v[&"flora_time"] = _t
	var ch := {}
	for k: StringName in v:
		if _last.get(k) != v[k]:
			ch[k] = v[k]
	if ch.is_empty():
		return
	_last = v
	_mats = _mats.filter(func(w: WeakRef) -> bool: return w.get_ref() != null)
	for w: WeakRef in _mats:
		var m: ShaderMaterial = w.get_ref()
		for k: StringName in ch:
			m.set_shader_parameter(k, ch[k])


## Значения для шейдеров: погода земли по высотным поясам (как TerraRenderer._push_states), время года, ветер.
func gather(tree: SceneTree) -> Dictionary:
	var s := PackedVector4Array()
	s.resize(BANDS)
	var step := 600.0
	var trend := Vector4.ONE
	var sn := season
	var wind := Vector2(1.5, 0.8)
	var gust := 0.4
	var oy := 0.0
	var sea := -1.0e6
	var tr := tree.get_first_node_in_group(TERRAIN_GROUP)
	if tr != null:
		var org: Variant = tr.get("origin")
		if org != null:
			oy = float(org.get("origin_y"))
		var wl: Variant = tr.get("water_level")
		if wl != null and float(wl) > -10000.0:
			sea = float(wl) - oy
		s.fill(Vector4(float(tr.get("wetness")), float(tr.get("dry")), float(tr.get("ice")), float(tr.get("snow"))).clampf(0.0, 1.0))
	var w := tree.get_first_node_in_group(WEATHER_GROUP)
	if w != null and not (w.get("state") as Dictionary).is_empty():
		var st: Dictionary = w.get("state")
		var g: Dictionary = st["ground"]
		s = g["s"]
		step = float(g["step"])
		trend = g["trend"]
		wind = w.call(&"wind_vector")
		gust = clampf((float(st.get("gust", 0.0)) / maxf(float(st.get("wind", 0.0)), 1.0) - 1.0) * 0.8, 0.1, 1.0)
		sn = season_of(WeatherClock.day_of_year(w.call(&"display_time")))
	if not manual.is_empty():
		sn = float(manual.get("season", sn))
		wind = manual.get("wind", wind)
		gust = float(manual.get("gust", gust))
		if manual.has("wet") or manual.has("snow") or manual.has("ice") or manual.has("dry"):
			s.fill(Vector4(float(manual.get("wet", 0.0)), float(manual.get("dry", 0.0)), float(manual.get("ice", 0.0)), float(manual.get("snow", 0.0))))
	var on := sea > -1.0e5
	for q in s:
		on = on or q != Vector4.ZERO
	var dir := wind.normalized() if wind.length() > 0.01 else Vector2.RIGHT
	var lying := PackedFloat32Array()
	for q in s:
		lying.append(q.w)
	return {&"flora_snow": lying, &"flora_snow_at": Vector2(step, oy), &"season": sn, &"flora_wind": Vector4(dir.x, dir.y, clampf(wind.length() / STORM, 0.0, 1.0), gust),
		&"terra_wx_on": on, &"terra_wx": s, &"terra_wx_step": step, &"terra_wx_trend": trend, &"terra_sea": sea, &"origin_y": oy}


## День года 1…366 → 0…1.
static func season_of(day: int) -> float:
	return clampf((day - 1) / 365.0, 0.0, 1.0)
