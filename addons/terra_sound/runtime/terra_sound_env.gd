@tool
extends Node
## 21.11 (X2 + X3 — то, что в xrSound было probe среды net203/222 и ревербом net204/206): среда вокруг слушателя и
## реверберация по ней.
##  * Probe (X2): от слушателя 25 лучей физики (8 азимутов на 0°, 30°, 60° и вверх) и луч вниз, до probe_range;
##    игрок и персонажи (CharacterBody3D) пропускаются. Из попаданий — «ящик»: длина и ширина — суммы попаданий по
##    противоположным азимутам на 0° (промах — probe_range, это проём), высота — вверх + вниз (промах вверх — нет
##    крыши). Признаки, как в xrSound: крыша (вверх, ближе roof_range), доля стен (лучи на 0° ближе wall_range),
##    размер, вытянутость.
##  * Время реверберации (X3) — формула Эйринга с поглощением воздуха (ISO 354, 8.1.2 / ISO 3382):
##    T = 55,3·V / (c·(−S·ln(1 − ᾱ)) + 4·m·V), ᾱ = Σ Sᵢ·αᵢ / S по октавам 125 Гц … 4 кГц. Поверхности ящика: пол,
##    потолок и стены (по 1/8 периметра на азимут); у промаха α = 1 (проём, звук уходит), у попадания — α материала:
##    метаданные тела «terra_snd_alpha» (6 чисел 125 … 4000 Гц) или «terra_snd_material» (ключ MATERIALS), иначе
##    default_material. Рельеф (TerraCollider) — грунт по Delany–Bazley (σ ground_resistivity, падение под 45° —
##    допущение вместо усреднения по углам). m — поглощение воздуха AU1 (дБ/м → Нп/м: / 4,343), без AU1 — 0.
##    Таблица MATERIALS — справочные коэффициенты (sengpielaudio RT60 Coeff; R. Maher, EELE 217).
##  * Уровень хвоста: диффузное поле не зависит от расстояния до источника; энергия его к прямому звуку на 1 м —
##    16π/R, R = S·ᾱ/(1 − ᾱ) (постоянная помещения, Q = 1). Реверб — шина bus_name с AudioEffectReverb (патч AU3:
##    decay_time — ровно T, decay_hf_ratio = T(4 кГц) / T(250…500 Гц)); посыл — Area3D вокруг слушателя (uniformity 1:
##    посыл не падает с расстоянием до источника). Энергия отклика реверба на единичный импульс E — по гребёнкам
##    Freeverb (выход гребёнки — g·ФНЧ·z^−L / (1 − g·ФНЧ·z^−L), первый отсчёт уже g): E = 0,36·Σᵢ ⟨a²/(1 − a²)⟩ по
##    частоте, a(ω) = gᵢ·|H_ФНЧ(ω)| (wet_scale 0,6; всепропускающие энергию не меняют; совпадает с прямым счётом
##    отклика до 1 %). Посыл: хвост / прямой = route_gain·amount²·E, route_gain = 2,4 — замер стенда soil_env 21.11
##    (ящик 2,28, навес 2,55; панорама Godot: прямой L = R = 1/√2, посыл зоны — 0,5 на канал — вывести точно не
##    удалось) → reverb_amount = √(16π / (R·E·route_gain)).
##  * Открыто (все лучи — промах): ᾱ = 1 → T = 0, хвоста нет (эхо — отдельно, TerraSoundEcho).
##  * Лес (21.11): снаружи, если рядом стволы (TerraFloraTrees.trees_cached — деревья клеток коллизии, до
##    forest_radius), хвост — однократное рассеяние на стволах (как у Kaneko & Gamper 2021, «A fast forest reverberator
##    using single scattering cylinders»). Ствол — конус: радиус a₀·(1 − z/H) по высоте H (допущение формы), 6 отрезков.
##    Ширина рассеяния отрезка — жёсткий цилиндр: σ = (4/k)·Σ εₙ·J′ₙ(ka)² / (J′ₙ(ka)² + Y′ₙ(ka)²) (ряд Морса — Ингарда;
##    таблица CYL_SIG = σ/(4a) по ka посчитана scipy, у малых ka сходится с релеевским 3π²/16·(ka)³, у больших → 1).
##    Рассеяние считается во все стороны поровну (допущение): энергия от отрезка к прямому на 1 м — σ·dz / (4π·r⁴)
##    (источник у слушателя, r — до отрезка), задержка 2r/c, воздух по пути 2r (AU1). Гистограмма по 10 мс → спад
##    Шрёдера (T20 по октавам), уровень хвоста — сумма. Дальше forest_radius стволы не учтены (коллизия деревьев только
##    рядом с камерой; 1/r⁴ — дальние слабы, но хвост короче).
##  * Лес и записанный отклик (21.11, патч AU4 — AudioEffectConvolution): форма хвоста — записанные отклики леса Коли
##    (OpenAIR, CC BY 4.0: лето / зима — по снегу рельефа ≥ 0,5), хвост с 5 мс после прямого, энергия 1; громкость —
##    из модели однократного рассеяния выше (у Коли хвост к прямому на 1 м −25,5 / −27,2 дБ, у модели на стволах
##    стенда −27,3). Посыл √(E / conv_route_gain); без AU4 — Freeverb, как раньше.

const TRUNK_GROUP := &"terra_sound_trunk"   ## стволы не из флоры (стенд, постройки): Node3D у основания, метаданные
                                           ## «terra_trunk_r» (радиус у земли, м) и «terra_trunk_h» (высота, м)
const OCT6 := [125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0]
const MATERIALS := {
	"brick": [0.03, 0.03, 0.03, 0.04, 0.05, 0.07],       ## кирпич неоштукатуренный
	"concrete": [0.01, 0.01, 0.02, 0.02, 0.02, 0.02],    ## бетон литой, не крашеный
	"wood": [0.15, 0.11, 0.10, 0.07, 0.06, 0.07],        ## деревянный пол / доски
	"plywood": [0.28, 0.22, 0.17, 0.09, 0.10, 0.11],     ## фанера 1 см
	"glass": [0.35, 0.25, 0.18, 0.12, 0.07, 0.04],       ## оконное стекло
	"concrete_block": [0.36, 0.44, 0.31, 0.29, 0.39, 0.25], ## бетонный блок, грубый
}
## Freeverb Godot (servers/audio/effects/reverb_filter.cpp): длины гребёнок, с
## σ/(4a) жёсткого цилиндра по ka (ряд Морса — Ингарда, scipy 21.11)
const CYL_KA := [0.05, 0.07312, 0.1069, 0.1564, 0.2287, 0.3344, 0.489, 0.715, 1.046, 1.529, 2.236, 3.27, 4.782, 6.993,
	10.23, 14.95, 21.87, 31.98, 46.76, 68.38, 100.0]
const CYL_SIG := [0.0002313, 0.00072277, 0.0022549, 0.0070044, 0.021498, 0.063768, 0.17153, 0.36061, 0.51172, 0.60619,
	0.69941, 0.77155, 0.82748, 0.86854, 0.89994, 0.92361, 0.94153, 0.95513, 0.9655, 0.97342, 0.9795]
const COMB_S := [0.025306122448979593, 0.026938775510204082, 0.028956916099773241, 0.03074829931972789,
	0.032244897959183672, 0.03380952380952381, 0.035306122448979592, 0.036666666666666667]

@export var probe_range := 40.0            ## м
@export var roof_range := 25.0             ## м — крыша (как в xrSound)
@export var wall_range := 30.0             ## м — стены (как в xrSound)
@export var update_interval := 0.25        ## с
@export var smooth_time := 1.0             ## с — переход к новой среде (xrSound: ~1 с)
@export var default_material := "brick"
@export var ground_resistivity := 200.0    ## кПа·с/м² — грунт (класс D, как у эха)
@export var bus_name := &"TerraRoom"
@export var area_radius := 500.0           ## м — посыл в реверб у источников ближе
@export_flags_3d_physics var probe_mask := 0xFFFFFFFF
## Слой зоны посыла. У AudioStreamPlayer3D area_mask по умолчанию 0 — зоны он не ищет; узел добавляет этот слой
## всем 3D-звукам сцены (и новым).
@export_flags_3d_physics var send_layer := 1 << 19
@export var enabled := true
@export var flora: Node                    ## TerraFloraTrees — стволы для хвоста леса
@export var forest := true
@export var forest_radius := 40.0          ## м (коллизия деревьев — 40 м вокруг камеры)
@export var forest_max_trees := 300        ## ближайших стволов (21.11: в густом лесу клетки дают тысячи деревьев с
                                           ## подростом — расчёт на каждый probe ронял кадр до секунд, стенд «висел»)
@export var conv_route_gain := 2.4         ## хвост / прямой при посыле 1 и отклике с энергией 1 (проверка — soil_forest_env)
@export var ir_dir := "res://sounds/ir"
@export var forest_interval := 2.0         ## с — пересчёт хвоста леса (или сдвиг слушателя больше 3 м)

var _conv: Object = null                   ## AudioEffectConvolution (AU4) на той же шине
var _conv_season := ""
var _ir_meta := {}
var _forest_last := {}
var _forest_pos := Vector3.INF
var _forest_t := -1e9
@export var route_gain := 2.4              ## хвост / прямой при amount = 1 и E = 1 (замер soil_env 21.11)
@export var source_reverb := true          ## 22.11: реверб по среде источника (см. _src_update)
@export var source_range := 60.0           ## м — источники ближе
@export var source_probe_max := 8          ## ближайших источников с замером среды
@export var source_interval := 0.5         ## с — пересчёт среды источника
@export var slot_layers: Array[int] = [1 << 20, 1 << 21, 1 << 22]   ## слои физики своих зон (слоты; 21–23)
var src_info := {}                         ## id источника → последний расчёт (для отчётов)
var _slots := []                           ## {"layer", "area", "shape", "bus", "fx", "player", "amt", "want", "bus_name"}
var _players := []                         ## AudioStreamPlayer3D сцены (слабые ссылки)
var _src_t := 0.0

var last := {}                             ## последний замер: признаки, ящик, T по октавам, R, посыл
var _t := 0.0
var _bus := -1
var _fx: AudioEffectReverb = null
var _area: Area3D = null
var _cur := Vector3.ZERO                   ## x — T, y — отношение ВЧ, z — посыл (сглаженные)
var _want := Vector3.ZERO
var _has_decay := false


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	_has_decay = "decay_time" in AudioEffectReverb.new()
	_setup_bus()
	get_tree().node_added.connect(_on_node_added)
	for n in get_tree().root.find_children("*", "AudioStreamPlayer3D", true, false):
		_on_node_added(n)


func _on_node_added(n: Node) -> void:
	if n is AudioStreamPlayer3D:
		(n as AudioStreamPlayer3D).area_mask |= send_layer
		_players.append(weakref(n))


func _setup_bus() -> void:
	_bus = AudioServer.get_bus_index(bus_name)
	if _bus < 0:
		AudioServer.add_bus()
		_bus = AudioServer.bus_count - 1
		AudioServer.set_bus_name(_bus, bus_name)
		AudioServer.set_bus_send(_bus, &"Master")
	_fx = null
	for i in AudioServer.get_bus_effect_count(_bus):
		if AudioServer.get_bus_effect(_bus, i) is AudioEffectReverb:
			_fx = AudioServer.get_bus_effect(_bus, i)
	if _fx == null:
		_fx = AudioEffectReverb.new()
		AudioServer.add_bus_effect(_bus, _fx)
	if ClassDB.class_exists(&"AudioEffectConvolution"):
		_conv = null
		for i in AudioServer.get_bus_effect_count(_bus):
			if AudioServer.get_bus_effect(_bus, i).get_class() == "AudioEffectConvolution":
				_conv = AudioServer.get_bus_effect(_bus, i)
		if _conv == null:
			_conv = ClassDB.instantiate(&"AudioEffectConvolution")
			AudioServer.add_bus_effect(_bus, _conv)
		_conv.set("dry", 0.0)
		_conv.set("wet", 1.0)
		var mf := ir_dir + "/forest_ir.json"
		if FileAccess.file_exists(mf):
			var parsed = JSON.parse_string(FileAccess.get_file_as_string(mf))
			if parsed is Dictionary:
				_ir_meta = parsed
	_fx.dry = 0.0
	_fx.wet = 1.0
	_fx.predelay_feedback = 0.0
	_fx.spread = 1.0
	_fx.hipass = 0.0


func _process(dt: float) -> void:
	if Engine.is_editor_hint() or not enabled:
		return
	var lst := _listener()
	if lst == Vector3.INF:
		return
	_t += dt
	if _t >= update_interval:
		_t = 0.0
		last = probe(lst)
		_want = Vector3(float(last["t_lo"]), float(last["hf_ratio"]), float(last["amount"]))
	var k := 1.0 - exp(-dt / maxf(smooth_time, 1e-3))
	_cur = _cur.lerp(_want, k)
	_apply(lst)
	if source_reverb:
		_src_t += dt
		if _src_t >= source_interval:
			_src_t = 0.0
			_src_update(lst)
		_src_follow(lst, k)


func _listener() -> Vector3:
	var vp := get_viewport()
	if vp == null:
		return Vector3.INF
	var l3 := vp.get_audio_listener_3d()
	if l3 != null:
		return l3.global_position
	var cam := vp.get_camera_3d()
	return cam.global_position if cam != null else Vector3.INF


func _snow() -> float:
	var p := get_parent()
	if p != null and "terrain" in p and p.get("terrain") != null and "snow" in p.get("terrain"):
		return float(p.get("terrain").get("snow"))
	return 0.0


func _apply(lst: Vector3) -> void:
	if _fx == null:
		return
	var season := str(last.get("conv", ""))
	if _conv != null:
		for i in AudioServer.get_bus_effect_count(_bus):
			var fx := AudioServer.get_bus_effect(_bus, i)
			if fx == _conv:
				AudioServer.set_bus_effect_enabled(_bus, i, season != "")
			elif fx == _fx:
				AudioServer.set_bus_effect_enabled(_bus, i, season == "")
		if season != "" and season != _conv_season:
			_load_ir(season)
	var on := (_cur.x > 0.05 or str(last.get("conv", "")) != "") and _cur.z > 1e-3
	if _has_decay:
		_fx.set("decay_time", maxf(_cur.x, 0.05))
		_fx.set("decay_hf_ratio", clampf(_cur.y, 0.05, 1.0))
		_fx.set("decay_hf_reference", 4000.0)
	_fx.predelay_msec = clampf(float(last.get("predelay_ms", 20.0)), 1.0, 200.0)
	if _area == null:
		_area = Area3D.new()
		_area.name = "TerraRoomSend"
		var cs := CollisionShape3D.new()
		var sp := SphereShape3D.new()
		sp.radius = area_radius
		cs.shape = sp
		_area.add_child(cs)
		_area.monitoring = false
		_area.monitorable = true
		_area.collision_layer = send_layer
		_area.collision_mask = 0
		_area.reverb_bus_enabled = true
		_area.reverb_bus_name = bus_name
		_area.reverb_bus_uniformity = 1.0
		_area.priority = 1.0
		add_child(_area)
	_area.global_position = lst
	_area.reverb_bus_amount = _cur.z if on else 0.0
	AudioServer.set_bus_mute(_bus, not on)


## Замер среды в точке lst: признаки, ящик, T по октавам OCT6, R, посыл.
func probe(lst: Vector3) -> Dictionary:
	var sp := _space()
	var hits := []                                  # [азимут, угол, расстояние (INF — промах), α по октавам]
	for el in [0.0, 30.0, 60.0]:
		for ai in 8:
			var az := deg_to_rad(45.0 * ai)
			var e := deg_to_rad(el)
			var dv := Vector3(sin(az) * cos(e), sin(e), cos(az) * cos(e))
			hits.append([ai, el, _ray(sp, lst, dv)])
	var up := _ray(sp, lst, Vector3.UP)
	var down := _ray(sp, lst, Vector3.DOWN)
	var res := room_from_hits(hits, up, down, probe_range, roof_range, wall_range, _air_m(), _speed())
	if flora == null and get_parent() != null and "forest" in get_parent():
		var fo = get_parent().get("forest")                 # стенд: TerraForest.trees (лес строится позже узла)
		if fo != null and is_instance_valid(fo) and "trees" in fo and fo.get("trees") != null:
			flora = fo.get("trees")
	var has_flora := flora != null and is_instance_valid(flora) and flora.has_method("trees_cached")
	if forest and bool(res["outdoor"]) and (has_flora or get_tree().has_group(TRUNK_GROUP)):
		var now := Time.get_ticks_msec() * 0.001
		if _forest_pos == Vector3.INF or lst.distance_to(_forest_pos) > 3.0 or now - _forest_t > forest_interval:
			_forest_last = forest_tail(lst)
			_forest_pos = lst
			_forest_t = now
		var fr := _forest_last
		res["forest"] = fr
		if float(fr.get("t_lo", 0.0)) > 0.05:
			res["t"] = fr["t"]
			res["t_lo"] = fr["t_lo"]
			res["hf_ratio"] = fr["hf_ratio"]
			res["predelay_ms"] = fr["predelay_ms"]
			var season := "winter" if _snow() >= 0.5 else "summer"
			if _conv != null and _ir_meta.has(season):
				# записанный отклик (энергия 1): форма — Коли, громкость — модель
				res["conv"] = season
				res["ir"] = _ir_meta[season]
				res["amount"] = sqrt(float(fr["e_lo"]) / conv_route_gain)
			else:
				var ef := reverb_energy(float(fr["t_lo"]), float(fr["hf_ratio"]), 4000.0, AudioServer.get_mix_rate())
				res["e"] = ef
				res["amount"] = sqrt(float(fr["e_lo"]) / (ef * route_gain))
			res["r"] = 16.0 * PI / maxf(float(fr["e_lo"]), 1e-12)     # эквивалентная R: хвост / прямой на 1 м = 16π/R
			return res
	if float(res["t_lo"]) > 0.05:
		var e := reverb_energy(float(res["t_lo"]), float(res["hf_ratio"]), 4000.0, AudioServer.get_mix_rate())
		res["e"] = e
		res["amount"] = sqrt(16.0 * PI / (float(res["r"]) * e * route_gain))
	return res


## Луч: {"d": м или INF, "alpha": [6]}.
func _ray(sp: PhysicsDirectSpaceState3D, from: Vector3, dir: Vector3) -> Dictionary:
	if sp == null:
		return {"d": INF, "alpha": [1.0, 1.0, 1.0, 1.0, 1.0, 1.0]}
	var ex: Array[RID] = []
	for i in 4:
		var q := PhysicsRayQueryParameters3D.create(from, from + dir * probe_range, probe_mask, ex)
		q.hit_from_inside = false
		var h := sp.intersect_ray(q)
		if h.is_empty():
			break
		var o: Object = h["collider"]
		if o is CharacterBody3D or _tree_body(o) or (o is Node and (o as Node).is_in_group(TRUNK_GROUP)):
			ex.append(h["rid"])
			continue                                   # стволы — не стены помещения: их хвост — forest_tail
		var nrm: Vector3 = h.get("normal", -dir)
		if dir.y > -0.5 and _terrain(o) and nrm.y > 0.7:
			# 22.11: пологий рельеф (уклон < 45°) по лучу вбок или вверх — земля, не стена: на склоне 6° луч на 0° с
			# высоты глаз упирался в землю в 15 м — проём ящика и поле «закрывались» (стенд soil_env_src 01:14)
			ex.append(h["rid"])
			continue
		return {"d": from.distance_to(h["position"]), "alpha": _alpha_of(o, h.get("normal", -dir), dir)}
	return {"d": INF, "alpha": [1.0, 1.0, 1.0, 1.0, 1.0, 1.0]}


func _alpha_of(o: Object, _n: Vector3, _dir: Vector3) -> Array:
	if o.has_meta("terra_snd_alpha"):
		return o.get_meta("terra_snd_alpha")
	if o.has_meta("terra_snd_material") and MATERIALS.has(str(o.get_meta("terra_snd_material"))):
		return MATERIALS[str(o.get_meta("terra_snd_material"))]
	if _terrain(o):
		var a := []
		for f in OCT6:
			a.append(ECHO.absorption(float(f), ground_resistivity * 1000.0, 0.7071))
		return a
	return MATERIALS.get(default_material, MATERIALS["brick"])


const PATHS := preload("res://addons/terra_sound/runtime/terra_sound_paths.gd")
const ECHO := preload("res://addons/terra_sound/runtime/terra_sound_echo.gd")


static func _tree_body(o: Object) -> bool:
	if not (o is Node):
		return false
	var p := (o as Node).get_parent()
	return p != null and p.get_script() != null and str((p.get_script() as Script).resource_path).ends_with("terra_flora_trees.gd")


static func _terrain(o: Object) -> bool:
	return PATHS._is_terrain_body(o)


func _space() -> PhysicsDirectSpaceState3D:
	var vp := get_viewport()
	var w := vp.find_world_3d() if vp != null else null
	return w.direct_space_state if w != null else null


func _speed() -> float:
	return float(AudioServer.call("get_speed_of_sound")) if AudioServer.has_method("get_speed_of_sound") else 343.2


## Поглощение воздуха по октавам OCT6, Нп/м (AU1; без него — 0).
func _air_m() -> Array:
	var m := []
	for f in OCT6:
		m.append(float(AudioServer.call("get_air_absorption_db", float(f), 1.0)) / 4.343 if AudioServer.has_method("get_air_absorption_db") else 0.0)
	return m


## Чистый расчёт (стенд, тесты). hits — [азимут 0…7, угол, {"d", "alpha"}] для 24 лучей; up, down — {"d", "alpha"}.
static func room_from_hits(hits: Array, up: Dictionary, down: Dictionary, rng: float, roof_r: float, wall_r: float,
		air_m: Array, c: float) -> Dictionary:
	var hor := {}                                   # азимут → луч на 0°
	var by := {}                                    # "азимут:угол" → луч
	var hit_n := 0
	var wall_n := 0
	for h in hits:
		if float(h[2]["d"]) < INF:
			hit_n += 1
		by["%d:%d" % [int(h[0]), int(h[1])]] = h[2]
		if float(h[1]) == 0.0:
			hor[int(h[0])] = h[2]
			if float(h[2]["d"]) <= wall_r:
				wall_n += 1
	var h_up := minf(float(up["d"]), rng)
	var h_dn := minf(float(down["d"]), rng)
	var height := h_up + h_dn
	var roof := float(up["d"]) <= roof_r
	# протяжённость по азимуту: стена на 0°; нет — край крыши по лучам 30° и 60° (дальше — проём); ничего — rng
	var ext := []
	for ai in 8:
		var e0 := float(by.get("%d:0" % ai, {"d": INF})["d"])
		var e30 := float(by.get("%d:30" % ai, {"d": INF})["d"])
		var e60 := float(by.get("%d:60" % ai, {"d": INF})["d"])
		var x := rng
		if e0 < INF:
			x = e0
		elif e30 < INF:
			x = e30 * cos(deg_to_rad(30.0))
		elif e60 < INF:
			x = e60 * cos(deg_to_rad(60.0))
		elif roof:
			x = h_up * cos(deg_to_rad(60.0)) / sin(deg_to_rad(60.0))
		ext.append(minf(x, rng))
	var lx: float = float(ext[0]) + float(ext[4])
	var ly: float = float(ext[2]) + float(ext[6])
	var length := maxf(lx, ly)
	var width := minf(lx, ly)
	# снаружи (как в xrSound: нет крыши и стен меньше половины) — диффузного поля нет
	var outdoor := not roof and wall_n < 4
	var v := lx * ly * height
	var s_floor := lx * ly
	var s_wall := 2.0 * (lx + ly) * height / 8.0    # на азимут
	var s := 2.0 * s_floor + 8.0 * s_wall
	var t := []
	var r_const := []
	var abar_all := []
	for k in OCT6.size():
		var a := s_floor * _a(down, k) + s_floor * _a(up, k)
		for ai in 8:
			a += s_wall * (_a(hor[ai], k) if hor.has(ai) else 1.0)
		var abar := clampf(a / s, 0.0, 1.0)
		abar_all.append(abar)
		var m := float(air_m[k]) if k < air_m.size() else 0.0
		var den := c * (-s * log(maxf(1.0 - abar, 1e-6))) + 4.0 * m * v * c
		var tk := 55.3 * v / den if abar < 0.999 and not outdoor else 0.0
		t.append(tk)
		r_const.append(s * abar / maxf(1.0 - abar, 1e-6))
	var open_az := []                               # азимуты-проёмы (луч на 0° — промах)
	for ai in 8:
		if not hor.has(ai) or float(hor[ai]["d"]) >= INF:
			open_az.append(ai)
	var t_lo := 0.5 * (float(t[1]) + float(t[2]))   # 250 … 500 Гц
	var hf := float(t[5]) / t_lo if t_lo > 1e-3 else 1.0
	var r_mid := 0.5 * (float(r_const[1]) + float(r_const[2]))
	var amount := 0.0                               # посыл считает probe (нужны route_gain и частота микшера)
	var dmin := rng
	for h in hits:
		dmin = minf(dmin, float(h[2]["d"]))
	dmin = minf(dmin, float(up["d"]))
	return {"hits": hit_n, "walls": float(wall_n) / 8.0, "roof": roof, "outdoor": outdoor, "size": 0.5 * (lx + ly), "width": width,
		"length": length, "height": height, "elongation": length / maxf(width, 0.1), "v": v, "s": s,
		"abar": abar_all, "t": t, "t_lo": t_lo, "hf_ratio": clampf(hf, 0.05, 1.0), "r": r_mid, "amount": amount,
		"predelay_ms": 1000.0 * 2.0 * dmin / c, "box": [lx, ly, height], "ext": ext, "s_wall": s_wall, "s_floor": s_floor,
		"open_az": open_az, "open_up": float(up["d"]) >= INF}


static func _a(ray: Dictionary, k: int) -> float:
	if float(ray["d"]) >= INF:
		return 1.0
	var al: Array = ray["alpha"]
	return float(al[k]) if k < al.size() else 1.0


## Энергия импульсного отклика реверба AU3 (T на НЧ, отношение ВЧ на f_ref): 0,36·Σᵢ ⟨a²/(1 − a²)⟩, a = gᵢ·|H(ω)|;
## gᵢ и d — как Reverb::decay_coefs движка. Среднее по 64 частотам 0…fs/2.
static func reverb_energy(t: float, hf_ratio := 1.0, f_ref := 4000.0, fs := 48000.0) -> float:
	var e := 0.0
	for cs in COMB_S:
		var l := roundf(float(cs) * fs)
		var g := pow(10.0, -3.0 * l / (fs * t))
		var d := 0.0
		var ratio := clampf(hf_ratio, 0.05, 1.0)
		if ratio < 0.9999:
			var h := pow(10.0, -3.0 * l / (fs * t) * (1.0 / ratio - 1.0))
			var w := TAU * minf(f_ref, fs * 0.49) / fs
			var h2 := h * h
			var a := 1.0 - h2
			var b := 1.0 - h2 * cos(w)
			if a > 1e-12:
				d = clampf((b - sqrt(maxf(b * b - a * a, 0.0))) / a, 0.0, 0.9999)
		var sum := 0.0
		for k in 64:
			var wk := PI * (float(k) + 0.5) / 64.0
			var hh := (1.0 - d) * (1.0 - d) / (1.0 - 2.0 * d * cos(wk) + d * d)
			var a2 := g * g * hh
			sum += a2 / maxf(1.0 - a2, 1e-6)
		e += sum / 64.0
	return 0.36 * e


## Хвост леса у слушателя: {"n": стволов, "t": T20 по OCT6, "t_lo", "hf_ratio", "e": энергия хвоста к прямому на 1 м
## по OCT6, "e_lo", "predelay_ms"}.
func forest_tail(lst: Vector3) -> Dictionary:
	var c := clampf(_speed(), 300.0, 400.0)             # защита: до условий воздуха скорость может быть 0
	var air := _air_m()
	var bin := 0.01
	var nb := clampi(int(ceil(2.0 * forest_radius * 1.5 / c / bin)) + 2, 4, 200)
	var hist := []
	for k in OCT6.size():
		var h := PackedFloat64Array()
		h.resize(nb)
		hist.append(h)
	# стволы: [расстояние по горизонтали, основание (локально), радиус у земли, высота]
	var cands := []
	if flora != null and is_instance_valid(flora) and flora.has_method("trees_cached"):
		var org: Vector3 = flora.call("_origin")
		var cw := Vector2(lst.x + org.x, lst.z + org.z)
		var rect := Rect2(cw - Vector2(forest_radius, forest_radius), Vector2(2.0, 2.0) * forest_radius)
		var near := []
		for t in flora.call("trees_cached", rect):
			var dw := ((t["p"] as Vector2) - cw).length()          # ближайшие по мировым xz (дёшево)
			if dw <= forest_radius and dw >= 0.3:
				near.append([dw, t])
		near.sort_custom(func(x, y): return float(x[0]) < float(y[0]))
		if near.size() > forest_max_trees:
			near.resize(forest_max_trees)
		for pair in near:
			var t: Dictionary = pair[1]
			var v: Dictionary = flora.call("variant", int(t["sv"]))
			if v.is_empty() or int(v.get("kind", 0)) == 2 or str(v.get("debris", "")) != "":
				continue
			var sc := float(t["s"])
			var base: Vector3 = (flora.call("tree_transform", t) as Transform3D).origin
			cands.append([float(pair[0]), base, float(v.get("trunk_r", 0.2)) * sc, float(v.get("H", 10.0)) * sc])
	for nd in get_tree().get_nodes_in_group(TRUNK_GROUP):
		if not (nd is Node3D):
			continue
		var b3 := (nd as Node3D).global_position
		var dg := Vector2(b3.x - lst.x, b3.z - lst.z).length()
		if dg <= forest_radius and dg >= 0.3:
			cands.append([dg, b3, float(nd.get_meta("terra_trunk_r", 0.2)), float(nd.get_meta("terra_trunk_h", 10.0))])
	cands.sort_custom(func(x, y): return float(x[0]) < float(y[0]))
	if cands.size() > forest_max_trees:
		cands.resize(forest_max_trees)
	var n := 0
	var rmin := INF
	var asum := 0.0
	var hsum := 0.0
	for cd in cands:
		var a0 := float(cd[2])
		var hh := float(cd[3])
		if a0 < 0.02 or hh < 1.0:
			continue
		var base: Vector3 = cd[1]
		var dxz := Vector2(base.x - lst.x, base.z - lst.z).length()
		if dxz > forest_radius or dxz < 0.3:
			continue
		n += 1
		asum += a0
		hsum += hh
		for sgi in 6:
			var z0 := hh * float(sgi) / 6.0
			var z1 := hh * float(sgi + 1) / 6.0
			var zc := 0.5 * (z0 + z1)
			var a := a0 * (1.0 - zc / hh)
			var r := Vector2(dxz, base.y + zc - lst.y).length()
			rmin = minf(rmin, r)
			var tau := 2.0 * r / c
			var bi := int(tau / bin)
			if bi >= nb:
				continue
			for k in OCT6.size():
				var kw := TAU * float(OCT6[k]) / c
				var sig := 4.0 * a * _cyl(kw * a)
				var e := sig * (z1 - z0) / (4.0 * PI * pow(r, 4.0))
				e *= exp(-float(air[k]) * 2.0 * r) if k < air.size() else 1.0          # m — энергия, 1/м (дБ/м / 4,343)
				var hk: PackedFloat64Array = hist[k]
				hk[bi] += e
				hist[k] = hk
	var tt := []
	var ee := []
	for k in OCT6.size():
		var h: PackedFloat64Array = hist[k]
		var tot := 0.0
		for v2 in h:
			tot += v2
		ee.append(tot)
		tt.append(_t20_hist(h, bin))
	var t_lo := 0.5 * (float(tt[1]) + float(tt[2]))
	return {"n": n, "a_mean": asum / maxf(n, 1), "h_mean": hsum / maxf(n, 1), "t": tt, "e": ee, "t_lo": t_lo, "hf_ratio": clampf(float(tt[5]) / t_lo, 0.05, 1.0) if t_lo > 1e-3 else 1.0,
		"e_lo": 0.5 * (float(ee[1]) + float(ee[2])), "predelay_ms": 1000.0 * 2.0 * rmin / c if rmin < INF else 20.0}


static func _cyl(ka: float) -> float:
	if ka <= float(CYL_KA[0]):
		return float(CYL_SIG[0]) * pow(ka / float(CYL_KA[0]), 3.0)     # релеевский предел ∝ (ka)³
	if ka >= float(CYL_KA[-1]):
		return float(CYL_SIG[-1])
	for i in range(1, CYL_KA.size()):
		if ka <= float(CYL_KA[i]):
			var u := log(ka / float(CYL_KA[i - 1])) / log(float(CYL_KA[i]) / float(CYL_KA[i - 1]))
			return exp(lerpf(log(float(CYL_SIG[i - 1])), log(float(CYL_SIG[i])), u))
	return float(CYL_SIG[-1])


## T20 по гистограмме энергии (Шрёдер); не дошло до −25 дБ — по доступному наклону от −5 дБ.
static func _t20_hist(h: PackedFloat64Array, bin: float) -> float:
	var n := h.size()
	var edc := PackedFloat64Array()
	edc.resize(n + 1)
	edc[n] = 0.0
	for i in range(n - 1, -1, -1):
		edc[i] = edc[i + 1] + h[i]
	if edc[0] <= 0.0:
		return 0.0
	var a := -1
	var b := -1
	for i in n:
		var db := 10.0 * log(edc[i] / edc[0] + 1e-30) / log(10.0)
		if a < 0 and db <= -5.0:
			a = i
		if db <= -25.0:
			b = i
			break
		if edc[i + 1] > 0.0:
			b = i
	if a < 0 or b <= a:
		return 0.0
	var da := 10.0 * log(edc[a] / edc[0]) / log(10.0)
	var dbb := 10.0 * log(maxf(edc[b], 1e-300) / edc[0]) / log(10.0)
	if dbb >= da - 1.0:
		return 0.0
	return 60.0 * float(b - a) * bin / (da - dbb)


## Записанный отклик леса (forest_<season>.f32: float32 моно, 48 кГц, энергия 1) — в свёртку AU4.
func _load_ir(season: String) -> void:
	var m: Dictionary = _ir_meta.get(season, {})
	var path := ir_dir + "/" + str(m.get("file", ""))
	if not FileAccess.file_exists(path):
		push_warning("TerraSoundEnv: нет отклика " + path)
		_conv_season = season
		return
	var data := FileAccess.get_file_as_bytes(path).to_float32_array()
	_conv.call("set_impulse", data, PackedFloat32Array(), float(m.get("rate", 48000.0)))
	_conv_season = season


# --- 22.11: реверб по среде источника (в xrSound — шины сред источников, net207) ---
#
# Godot берёт посыл в реверб из зоны Area3D, в которой стоит источник; общая зона узла (вокруг слушателя) даёт всем
# источникам среду слушателя. Теперь у источников ближе source_range — свой замер среды (те же 26 лучей), и там, где
# среда источника другая, источник получает свою зону (слот: свой слой физики — area_mask источника на время слота
# только этот слой; сфера с центром у источника и радиусом до слушателя — Godot ослабляет посыл по расстоянию до
# ближайшей точки зоны, а она у слушателя: посыл не падает, как у общей зоны).
#  * Источник в помещении A, слушатель снаружи (или в другом помещении — не видит источник): хвост помещения A уходит
#    через его проёмы. Диффузное поле внутри: энергия к прямому на 1 м — 16π/R_A; через проём площади S уходит мощность
#    (I_диф/4)·S (поправка −6 дБ, ISO 12354-4 / EN 12354-4, звук помещения наружу) и излучается в полупространство:
#    хвост / прямой на 1 м = Σ 2·S_i / (R_A·r_i²) по проёмам, перед которыми слушатель (r_i — от середины проёма;
#    направленность проёма внутри полупространства не учтена — допущение). Шина слота — свой реверб с T помещения A.
#  * Слушатель в помещении B, источник снаружи: звук входит через проёмы B. Мощность в проём — I·S·cos θ
#    (I = W/(4π·r²), r — от источника до проёма, θ — к нормали проёма); диффузное поле 4P/(c·R_B): хвост / прямой на
#    1 м = Σ 4·S_i·cos θ_i / (R_B·r_i²). Шина — реверб слушателя (TerraRoom), посыл свой.
#  * Источник и слушатель в одном помещении (оба внутри, луч между ними свободен) или оба снаружи — общая зона.
# Проёмы — азимуты-промахи замера (площадь — доля стены на азимут ящика, s_wall), середина — на протяжённости ящика по
# азимуту; нет крыши — проём вверх площадью пола, середина — у источника (допущение). Потери пути от проёма до
# слушателя (земля, воздух) не учтены. Посыл: amount = √(отношение / (E·route_gain)), как у общей зоны.

func _src_room(p: Vector3) -> Dictionary:
	var sp := _space()
	var hits := []
	for el in [0.0, 30.0, 60.0]:
		for ai in 8:
			var az := deg_to_rad(45.0 * ai)
			var e := deg_to_rad(el)
			hits.append([ai, el, _ray(sp, p, Vector3(sin(az) * cos(e), sin(e), cos(az) * cos(e)))])
	var res := room_from_hits(hits, _ray(sp, p, Vector3.UP), _ray(sp, p, Vector3.DOWN), probe_range, roof_range, wall_range,
		_air_m(), _speed())
	res["openings"] = openings(res, p)
	return res


## Проёмы ящика: [середина, нормаль наружу, площадь м²].
static func openings(res: Dictionary, p: Vector3) -> Array:
	var out := []
	if bool(res.get("outdoor", true)):
		return out
	var ext: Array = res["ext"]
	for ai in res["open_az"]:
		var dv := Vector3(sin(deg_to_rad(45.0 * int(ai))), 0.0, cos(deg_to_rad(45.0 * int(ai))))
		out.append([p + dv * float(ext[int(ai)]), dv, float(res["s_wall"])])
	if bool(res["open_up"]):
		out.append([p, Vector3.UP, float(res["s_floor"])])
	return out


## Отношение хвоста к прямому на 1 м: из помещения (r — проёмы источника) наружу к точке q.
static func ratio_out(ops: Array, r_room: float, q: Vector3) -> float:
	var sum := 0.0
	for o in ops:
		var v: Vector3 = q - (o[0] as Vector3)
		if v.dot(o[1] as Vector3) <= 0.0:
			continue
		sum += 2.0 * float(o[2]) / (maxf(r_room, 1e-6) * maxf(v.length_squared(), 1.0))
	return sum


## Отношение хвоста к прямому на 1 м: снаружи (источник в q) в помещение через его проёмы.
static func ratio_in(ops: Array, r_room: float, q: Vector3) -> float:
	var sum := 0.0
	for o in ops:
		var v: Vector3 = q - (o[0] as Vector3)
		var ct := v.normalized().dot(o[1] as Vector3)
		if ct <= 0.0:
			continue
		sum += 4.0 * float(o[2]) * ct / (maxf(r_room, 1e-6) * maxf(v.length_squared(), 1.0))
	return sum


func _src_update(lst: Vector3) -> void:
	var alive := []
	var cand := []
	for w in _players:
		var n = w.get_ref()
		if n == null or not is_instance_valid(n) or not (n as Node).is_inside_tree():
			continue
		alive.append(w)
		var pl := n as AudioStreamPlayer3D
		var dd := pl.global_position.distance_to(lst)
		if dd <= source_range and dd > 0.5:
			cand.append([dd, pl])
	_players = alive
	cand.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	if cand.size() > source_probe_max:
		cand.resize(source_probe_max)
	var lst_in := not bool(last.get("outdoor", true))
	var lst_ops: Array = openings(last, lst) if lst_in and last.has("ext") else []
	var want := {}                                  # id → [режим, отношение, шина «src» / «room», среда]
	var sp := _space()
	for cd in cand:
		var pl: AudioStreamPlayer3D = cd[1]
		var q := pl.global_position
		var env_s := _src_room(q)
		var src_in := not bool(env_s["outdoor"])
		var los := true
		if sp != null:
			var rq := PhysicsRayQueryParameters3D.create(lst, q, probe_mask)
			var h := sp.intersect_ray(rq)
			los = h.is_empty() or (h["collider"] is CharacterBody3D)
		var info := {"mode": "общая", "src_in": src_in, "lst_in": lst_in, "los": los, "env": env_s}
		if src_in and not (lst_in and los) and float(env_s["t_lo"]) > 0.05:
			var rt := ratio_out(env_s["openings"], float(env_s["r"]), lst)
			info["mode"] = "из помещения"
			info["ratio"] = rt
			info["ops"] = env_s["openings"]
			if rt > 0.0:
				want[pl.get_instance_id()] = ["src", rt, env_s]
		elif lst_in and not src_in and float(last.get("t_lo", 0.0)) > 0.05 and not last.has("forest"):
			var rt2 := ratio_in(lst_ops, float(last["r"]), q)
			info["mode"] = "в помещение"
			info["ratio"] = rt2
			info["ops"] = lst_ops
			want[pl.get_instance_id()] = ["room", rt2, last]
		src_info[pl.get_instance_id()] = info
	# слоты: свободить ненужные, занять нужные
	for sl in _slots:
		var pl0 = sl["player"]
		if pl0 != null and (not is_instance_valid(pl0) or not want.has((pl0 as Object).get_instance_id())):
			_slot_free(sl)
	for id in want:
		var w: Array = want[id]
		var sl2 = null
		for sl in _slots:
			if sl["player"] != null and is_instance_valid(sl["player"]) and (sl["player"] as Object).get_instance_id() == id:
				sl2 = sl
		if sl2 == null:
			sl2 = _slot_take(instance_from_id(id) as AudioStreamPlayer3D)
		if sl2 == null:
			continue
		var env_w: Dictionary = w[2]
		var bus_n: StringName = sl2["bus_name"] if str(w[0]) == "src" else bus_name
		var e := reverb_energy(float(env_w["t_lo"]), float(env_w["hf_ratio"]), 4000.0, AudioServer.get_mix_rate())
		if str(w[0]) == "room" and _cur.x > 0.05:
			e = reverb_energy(_cur.x, _cur.y, 4000.0, AudioServer.get_mix_rate())   # как сейчас звучит шина слушателя
		sl2["want"] = sqrt(float(w[1]) / maxf(e * route_gain, 1e-12))
		(sl2["area"] as Area3D).reverb_bus_name = bus_n
		if str(w[0]) == "src":
			var fx: AudioEffectReverb = sl2["fx"]
			if _has_decay:
				fx.set("decay_time", maxf(float(env_w["t_lo"]), 0.05))
				fx.set("decay_hf_ratio", clampf(float(env_w["hf_ratio"]), 0.05, 1.0))
				fx.set("decay_hf_reference", 4000.0)
			fx.predelay_msec = clampf(float(env_w["predelay_ms"]), 1.0, 200.0)
		var inf: Dictionary = src_info.get(id, {})
		inf["bus"] = str(bus_n)
		inf["e"] = e
		inf["amount_want"] = float(sl2["want"])


func _slot_take(pl: AudioStreamPlayer3D) -> Variant:
	if pl == null:
		return null
	var free_sl = null
	for sl in _slots:
		if sl["player"] == null:
			free_sl = sl
			break
	if free_sl == null and _slots.size() < slot_layers.size():
		var i := _slots.size()
		var bn := StringName("%sSrc%d" % [str(bus_name), i])
		var bi := AudioServer.get_bus_index(bn)
		if bi < 0:
			AudioServer.add_bus()
			bi = AudioServer.bus_count - 1
			AudioServer.set_bus_name(bi, bn)
			AudioServer.set_bus_send(bi, &"Master")
		var fx := AudioEffectReverb.new()
		fx.dry = 0.0
		fx.wet = 1.0
		fx.predelay_feedback = 0.0
		fx.spread = 1.0
		fx.hipass = 0.0
		AudioServer.add_bus_effect(bi, fx)
		var ar := Area3D.new()
		ar.name = "TerraRoomSrc%d" % i
		var cs := CollisionShape3D.new()
		var sh := SphereShape3D.new()
		sh.radius = 1.0
		cs.shape = sh
		ar.add_child(cs)
		ar.monitoring = false
		ar.monitorable = true
		ar.collision_layer = int(slot_layers[i])
		ar.collision_mask = 0
		ar.reverb_bus_enabled = true
		ar.reverb_bus_uniformity = 1.0
		ar.reverb_bus_amount = 0.0
		add_child(ar)
		free_sl = {"layer": int(slot_layers[i]), "area": ar, "shape": sh, "bus": bi, "bus_name": bn, "fx": fx,
			"player": null, "amt": 0.0, "want": 0.0, "mask": 0}
		_slots.append(free_sl)
	if free_sl == null:
		return null
	free_sl["player"] = pl
	free_sl["mask"] = pl.area_mask
	free_sl["amt"] = 0.0
	pl.area_mask = int(free_sl["layer"])
	return free_sl


func _slot_free(sl: Dictionary) -> void:
	var pl = sl["player"]
	if pl != null and is_instance_valid(pl):
		(pl as AudioStreamPlayer3D).area_mask = int(sl["mask"])
	sl["player"] = null
	(sl["area"] as Area3D).reverb_bus_amount = 0.0


## Каждый кадр: зона слота — у источника, радиусом до слушателя; посыл сглажен, как у общей зоны.
func _src_follow(lst: Vector3, k: float) -> void:
	for sl in _slots:
		var pl = sl["player"]
		if pl == null or not is_instance_valid(pl):
			continue
		var q: Vector3 = (pl as AudioStreamPlayer3D).global_position
		var ar: Area3D = sl["area"]
		ar.global_position = q
		(sl["shape"] as SphereShape3D).radius = q.distance_to(lst) + 0.5
		sl["amt"] = lerpf(float(sl["amt"]), float(sl["want"]), k)
		ar.reverb_bus_amount = float(sl["amt"])
		var inf: Dictionary = src_info.get((pl as Object).get_instance_id(), {})
		inf["amount"] = float(sl["amt"])


## Для стенда: сразу пересчитать среды источников и выставить посыл без сглаживания.
func src_now() -> void:
	var lst := _listener()
	if lst == Vector3.INF:
		return
	last = probe(lst)
	_src_update(lst)
	for sl in _slots:
		sl["amt"] = float(sl["want"])
	_src_follow(lst, 1.0)
