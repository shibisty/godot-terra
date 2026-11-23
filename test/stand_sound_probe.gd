extends RefCounted
## 20.11: стенд патча движка AU1 (звук на открытом месте) в наборе soil_sound (stand_shots.gd, ключ вида "snd").
## Источник AudioStreamPlayer3D ставится перед камерой на 20 / 300 / 1000 м, его выход пишется отдельной шиной
## «AU1 Probe» (AudioEffectRecord; фоновые звуки стенда в запись не попадают) и разбирается:
##  * тоны — сумма 7 синусов 250 Гц … 12 кГц: потеря каждой частоты относительно 20 м без воздуха (окно Ханна,
##    Гёрцель) против ожидаемой — фильтра движка (6 звеньев на срезе get_air_cutoff_hz) и ISO 9613-1;
##  * задержка — в той же записи, что опорный хлопок на 20 м без задержки (оба стартуют в одном шаге физики,
##    разброс кадра не мешает): между их началами ожидается d / c (21.11: раньше опора была в другой записи —
##    при кадре 59 мс старт плавал на 10–43 мс);
##  * на слух — хлопки 20 / 300 / 1000 м с воздухом и 1000 м без него, wav в папку прогона.
## Затухание громкости по расстоянию выключено (ATTENUATION_DISABLED): меняется только тембр, иначе 1 км не слышно.
## Режим "path" (A5, вид с "snd": "path"): вокруг камеры ищутся открытое место, место за холмом и место за лесом;
## источник там под управлением TerraSoundPaths (группа «terra_sound_path», воздух выключен); запись против опоры —
## потеря по частотам против ожидаемой у голоса (ослабление + ФНЧ) и против модели ISO 9613-2 по октавам.

const BANDS := [250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 12000.0]
const TONE_LEN := 0.6
const SHOT_LEN := 0.5
const BUS := "AU1 Probe"
const AIR_STAGES := 8            ## как AudioAir::AIR_STAGES в движке (21.11: было 6)
const FLOOR_DB := -40.0          ## как AudioAir::FIT_FLOOR_DB: глубже — не сравнивается (маскируется)

var root: Window
var dir := ""
var summary := ""
var ok := true

var _cases: Array = []
var _ci := -1
var _phase := ""
var _t := 0.0
var _bus := -1
var _rec: AudioEffectRecord
var _player: AudioStreamPlayer3D
var _ref: AudioStreamPlayer3D     ## опорный хлопок 20 м без задержки — в одной записи со случаем задержки
var _tone: AudioStreamWAV
var _shot: AudioStreamWAV
var _click: AudioStreamWAV
var _rate := 48000.0
var _res := {}                   ## имя случая → {"onset": с, "bands": [дБ], "cut": Гц, "c": м/с}
var _csv := PackedStringArray(["случай;частота_Гц;замер_дБ;фильтр_дБ;iso_дБ"])
var _lines := PackedStringArray()
var _sound_proc := true
var _sound: Node
var mode := "air"
var _game: Node
var _echo_x := PackedFloat32Array()
var _echo_rate := 48000.0
var _spots := {}                 ## режим path: имя → {"pos": Vector3, "r": path_loss, "f": fit_voice}
const PATHS := preload("res://addons/terra_sound/runtime/terra_sound_paths.gd")
const ECHO_GROUP := &"terra_sound_echo"


func _init(p_root: Window, p_dir: String, p_sound: Node, p_game: Node = null, p_mode := "air") -> void:
	root = p_root
	dir = p_dir
	_sound = p_sound
	_game = p_game
	mode = p_mode
	var c20 := [20.0, 50.0]
	var frost := [-5.0, 60.0]
	_cases = [
		{"name": "tone_20_dry", "sig": "tone", "d": 20.0, "air": 0.0, "cond": c20},
		{"name": "tone_300_dry", "sig": "tone", "d": 300.0, "air": 0.0, "cond": c20},
		{"name": "tone_20", "sig": "tone", "d": 20.0, "air": 1.0, "cond": c20},
		{"name": "tone_100", "sig": "tone", "d": 100.0, "air": 1.0, "cond": c20},
		{"name": "tone_300", "sig": "tone", "d": 300.0, "air": 1.0, "cond": c20},
		{"name": "tone_1000", "sig": "tone", "d": 1000.0, "air": 1.0, "cond": c20},
		{"name": "tone_300_frost", "sig": "tone", "d": 300.0, "air": 1.0, "cond": frost},
		{"name": "tone_300_lp700", "sig": "tone", "d": 300.0, "air": 0.0, "cond": c20, "lp": 700.0},
		{"name": "shot_20_nodelay", "sig": "shot", "d": 20.0, "air": 1.0, "delay": false, "cond": c20, "wav": true},
		{"name": "shot_343", "sig": "shot", "d": 343.2, "air": 1.0, "delay": true, "cond": c20},
		{"name": "shot_300", "sig": "shot", "d": 300.0, "air": 1.0, "delay": true, "cond": c20, "wav": true},
		{"name": "shot_1000", "sig": "shot", "d": 1000.0, "air": 1.0, "delay": true, "cond": c20, "wav": true},
		{"name": "shot_1000_noair", "sig": "shot", "d": 1000.0, "air": 0.0, "delay": true, "cond": c20, "wav": true},
	]


## Шаг за кадр; true — замер закончен (summary, ok заполнены).
func step(dt: float) -> bool:
	if mode == "thunder":
		return _thunder_step(dt)
	if _ci < 0:
		if not AudioServer.has_method("set_air_conditions"):
			summary = "AU1: движок без патча — замер звука пропущен"
			ok = false
			return true
		_setup()
		if mode.begins_with("echo"):
			# эхо от склонов: хлопок в 30 м впереди, воздух выключен (сравнение с расчётом узла без воздуха), задержка
			# включена; запись 4 с — прямой и эхо в одной записи
			# щелчок (спад 4 мс), не хлопок: эха кратера приходят через 0,09–0,26 с, хвост хлопка (60 мс) их глушил;
			# без опорного хлопка — «прямой» в записи только свой
			_cases = [{"name": "echo_shot", "sig": "click", "d": 30.0, "air": 0.0, "delay": true, "cond": [20.0, 50.0],
				"echo": true, "wav": true, "extra": 3.5, "ref": false}]
			if mode == "echo_forest":
				# 21.11: эхо кромки леса — полог стенда (cover_override узла эха): полоса 200 × 60 м в 80 м за камерой
				_cases[0]["edge"] = true
			if mode == "echo_wall":
				# X4: бетонная стена 30 × 10 м в 40 м за камерой (на ровном месте) — отражение от геометрии
				_cases[0]["wall"] = true
		if mode == "hearing":
			# X5: тон до и после 5 импульсов по 116 дБА SEL у уха; запись — шина Master (эквалайзер слуха на ней первый),
			# фоновые петли стенда на паузе
			var hn: Node = _game.get("sound_hearing") if _game != null else null
			if hn == null:
				summary = "X5: нет узла SoundHearing — замер пропущен"
				ok = false
				_lines.append(summary)
				_teardown()
				return true
			hn.call("reset")
			# 22.11: писк на Master при калибровке 100 дБ SPL — около −88 дБFS, в 16 битах записи это 1 младший разряд
			# (прогон 01:16: −92,5 при −87). Для замера — 60 дБ SPL при 0 дБFS (логика та же), потом — как было
			_fs_prev = float(hn.get("full_scale_spl"))
			hn.set("full_scale_spl", 60.0)
			_pause_bg(true)
			_cases = [
				{"name": "hear_before", "sig": "tone", "d": 2.0, "air": 0.0, "cond": [20.0, 50.0], "mrec": true, "extra": 1.0},
				{"name": "hear_after", "sig": "tone", "d": 2.0, "air": 0.0, "cond": [20.0, 50.0], "mrec": true, "wav": true, "extra": 1.0, "impulses": [116.0, 116.0, 116.0, 116.0, 116.0]},
			]
		if mode == "env" or mode == "env_real" or mode.begins_with("forest"):
			# X2 + X3: щелчок в 2 м перед камерой в ящике из фанеры 6 × 8 × 3 м (пол — рельеф), под навесом 4 × 4 м
			# на 2,5 м и в поле; записи — шина пробы (прямой) и шина реверба TerraRoom
			var envn: Node = _game.get("sound_env") if _game != null else null
			if envn == null or not ("decay_time" in AudioEffectReverb.new()):
				summary = "X2/X3: нет узла SoundEnv или движок без патча AU3 — замер пропущен"
				ok = false
				_lines.append(summary)
				_teardown()
				return true
			_env_smooth = float(envn.get("smooth_time"))
			envn.set("smooth_time", 0.05)
			_cases = [
				{"name": "env_box", "sig": "click", "d": 2.0, "air": 0.0, "cond": [20.0, 50.0], "room": "box", "extra": 5.0},
				{"name": "env_shelter", "sig": "click", "d": 2.0, "air": 0.0, "cond": [20.0, 50.0], "room": "shelter", "extra": 2.0},
				{"name": "env_open", "sig": "click", "d": 2.0, "air": 0.0, "cond": [20.0, 50.0], "room": "open", "extra": 2.0},
			]
			if mode == "forest":
				# лес: хвост однократного рассеяния на стволах вокруг (стенд — хвойный пояс), без построек
				_cases = [{"name": "env_forest", "sig": "click", "d": 2.0, "air": 1.0, "cond": [20.0, 50.0], "room": "trunks", "extra": 3.0}]
			if mode == "env_real":
				# 22.11: среда там, где стоит камера (постройки стенда с телами физики), без своих построек
				_cases = [{"name": "env_here", "sig": "click", "d": 2.0, "air": 0.0, "cond": [20.0, 50.0], "room": "real", "extra": 2.0}]
			if mode == "forest_real" or mode == "forest_winter":
				# 21.11: настоящий лес Terra (деревья флоры у камеры, без стволов стенда); зима — снег рельефа 0,8
				# (отклик Коли «зима»), погода на время замера снег не раздаёт
				_cases = [{"name": "env_" + mode, "sig": "click", "d": 2.0, "air": 1.0, "cond": [20.0, 50.0], "room": "real", "extra": 3.0}]
				if mode == "forest_winter":
					_snow_set(0.8)
		if mode == "env_src":
			# 22.11: реверб по среде источника — ящик фанеры 6 × 8 × 3 м без одной стены: источник в ящике, камера
			# снаружи в 10 м от проёма; камера в ящике, источник снаружи в 10 м от проёма; оба в ящике
			var envq: Node = _game.get("sound_env") if _game != null else null
			if envq == null or not envq.has_method("src_now"):
				summary = "реверб по источнику: нет узла SoundEnv с src_now — замер пропущен"
				ok = false
				_lines.append(summary)
				_teardown()
				return true
			_env_smooth = float(envq.get("smooth_time"))
			envq.set("smooth_time", 0.05)
			_cases = [
				{"name": "src_in_box", "sig": "click", "d": 14.0, "air": 0.0, "cond": [20.0, 50.0], "room": "box_src", "src": true, "extra": 2.0},
				{"name": "lst_in_box", "sig": "click", "d": 14.0, "air": 0.0, "cond": [20.0, 50.0], "room": "box_lst", "src": true, "extra": 2.0},
				{"name": "both_in_box", "sig": "click", "d": 2.0, "air": 0.0, "cond": [20.0, 50.0], "room": "box_lst", "src": true, "extra": 2.0},
			]
		if mode == "path":
			_cases = _path_cases()
			if _cases.size() < 2:
				summary = "A5 звук: вокруг камеры нет ни холма, ни леса на пути — замер пропущен"
				ok = false
				_lines.append(summary)
				_teardown()
				return true
		_ci = 0
		_phase = "start"
	if _ci >= _cases.size():
		return true
	var c: Dictionary = _cases[_ci]
	match _phase:
		"start":
			AudioServer.call("set_air_conditions", float(c["cond"][0]), float(c["cond"][1]))
			var cam := root.get_viewport().get_camera_3d()
			var fw := -cam.global_transform.basis.z
			_player.global_position = cam.global_position + fw * float(c["d"])
			_player.stream = _tone if str(c["sig"]) == "tone" else (_click if str(c["sig"]) == "click" else _shot)
			_player.set("air_absorption", float(c["air"]))
			_player.set("propagation_delay", bool(c.get("delay", false)))
			_player.set("lowpass_cutoff_hz", float(c.get("lp", 0.0)))
			_ref.global_position = cam.global_position + fw * 20.0
			_path_leave()
			_set_wind(c)
			var pn0: Node = _game.get("sound_paths") if _game != null else null
			if pn0 != null:
				pn0.set("stability_override", str(c.get("stab", "")))
			if c.has("pos"):
				_player.global_position = c["pos"]
			if c.has("build"):
				_build_obstacle(c["build"] as Dictionary)
			if c.has("impulses"):
				for sel in c["impulses"]:
					_game.get("sound_hearing").call("add_impulse", float(sel))
			if c.has("room"):
				_build_room(str(c["room"]))
				_t = 0.0
				_phase = "settle"
				return false
			if bool(c.get("echo", false)):
				_player.add_to_group(ECHO_GROUP)
			if c.has("edge"):
				var cam3 := root.get_viewport().get_camera_3d()
				var fw3 := -cam3.global_transform.basis.z
				fw3.y = 0.0
				fw3 = fw3.normalized()
				var o3 := cam3.global_position
				var echo_n: Node = _game.get("sound_echo")
				echo_n.set("cover_override", func(x: float, z: float) -> float:
					var v := Vector2(x - o3.x, z - o3.z)
					var along := -v.dot(Vector2(fw3.x, fw3.z))
					var across := absf(v.dot(Vector2(-fw3.z, fw3.x)))
					return 1.0 if along >= 80.0 and along <= 140.0 and across <= 100.0 else 0.0)
			if c.has("wall"):
				var cam2 := root.get_viewport().get_camera_3d()
				var fw2 := -cam2.global_transform.basis.z
				fw2.y = 0.0
				fw2 = fw2.normalized()
				var wc := cam2.global_position - fw2 * 40.0
				_room_box(wc, Vector3(30.0, 10.0, 0.5), "concrete")
				(_room_bodies[-1] as Node3D).look_at(wc + fw2, Vector3.UP)
				_t = 0.0
				_phase = "settle"
				return false
			if bool(c.get("path", false)):
				_player.add_to_group(PATHS.GROUP)
				_t = 0.0
				_phase = "settle"           # узел пути выставит громкость и срез (сглаживание 0,25 с)
				return false
			_rec.set_recording_active(true)
			if c.has("mrec"):
				_mrec_start()
			_t = 0.0
			_phase = "play"
		"settle":
			_t += dt
			if _t > 1.5:
				if c.has("src"):
					var envs: Node = _game.get("sound_env")
					envs.call("src_now")
					var si: Dictionary = (envs.get("src_info") as Dictionary).get(_player.get_instance_id(), {})
					_room_rec_start(StringName(str(si.get("bus", "TerraRoom"))))
				elif c.has("room"):
					_room_rec_start()
				_rec.set_recording_active(true)
				_t = 0.0
				_phase = "play"
		"play":
			_player.play()          # кадром позже начала записи: начало записи не съедает звук
			if bool(c.get("delay", false)) and bool(c.get("ref", true)):
				_ref.play()         # тот же кадр — тот же шаг физики на старте
			_phase = "rec"
		"rec":
			_t += dt
			var c_snd := float(AudioServer.call("get_speed_of_sound"))
			var dur := (TONE_LEN if str(c["sig"]) == "tone" else SHOT_LEN) + (float(c["d"]) / c_snd if bool(c.get("delay", false)) else 0.0) \
				+ float(c.get("extra", 0.0))
			if _t > dur + 0.5:
				_rec.set_recording_active(false)
				_player.stop()
				_ref.stop()
				if c.has("build") and _player.has_meta("terra_path"):
					var rl: Dictionary = _player.get_meta("terra_path")
					var sp0: Dictionary = _spots.get(str(c["name"]), {})
					sp0["r"] = rl
					sp0["f"] = PATHS.fit_voice(rl["bands"], "lowpass_cutoff_hz" in _player, "peak_eq_db" in _player)
					_spots[str(c["name"])] = sp0
				if bool(c.get("path", false)):
					c["vol"] = _player.volume_db
					c["lp"] = float(_player.get("lowpass_cutoff_hz")) if "lowpass_cutoff_hz" in _player else 0.0
					c["eq"] = [float(_player.get("peak_eq_hz")), float(_player.get("peak_eq_db")), float(_player.get("peak_eq_q"))] \
						if "peak_eq_db" in _player else [500.0, 0.0, 1.0]
				if c.has("room"):
					_room_analyze(c)
				elif c.has("mrec"):
					_mrec.set_recording_active(false)
					_analyze(c, _mrec.get_recording())
				else:
					_analyze(c, _rec.get_recording())
				_path_leave()
				_ci += 1
				_phase = "start"
				if _ci >= _cases.size():
					if mode == "hearing":
						_report_hearing()
					elif mode == "env" or mode == "env_src" or mode == "env_real" or mode.begins_with("forest"):
						_report_env()
					elif mode.begins_with("echo"):
						_report_echo()
					elif mode == "path":
						_report_path()
					else:
						_report()
					_teardown()
					return true
	return false


func _setup() -> void:
	_rate = AudioServer.get_mix_rate()
	_bus = AudioServer.get_bus_index(BUS)
	if _bus < 0:
		AudioServer.add_bus()
		_bus = AudioServer.bus_count - 1
		AudioServer.set_bus_name(_bus, BUS)
		AudioServer.set_bus_send(_bus, &"Master")
		_rec = AudioEffectRecord.new()
		_rec.format = AudioStreamWAV.FORMAT_16_BITS
		AudioServer.add_bus_effect(_bus, _rec)
	else:
		_rec = AudioServer.get_bus_effect(_bus, 0) as AudioEffectRecord
	_player = AudioStreamPlayer3D.new()
	_player.bus = BUS
	_player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
	_player.max_distance = 0.0
	_player.max_db = 0.0
	_player.attenuation_filter_db = 0.0         # штатная полка ВЧ выключена — меряется только фильтр AU1
	_player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	root.add_child(_player)
	_ref = _player.duplicate() as AudioStreamPlayer3D
	root.add_child(_ref)
	_tone = _make_tone()
	_shot = _make_shot()
	_click = _make_shot(0.004)
	_ref.stream = _shot
	_ref.set("air_absorption", 1.0)
	_ref.set("propagation_delay", false)
	# фоновые звуки стенда сами отдают воздух погоды — на время замера стоят
	if _sound != null:
		_sound_proc = _sound.is_processing()
		_sound.set_process(false)


func _teardown() -> void:
	_path_leave()
	var pn1: Node = _game.get("sound_paths") if _game != null else null
	if pn1 != null:
		pn1.set("stability_override", "")
	_set_wind({})
	if _player != null:
		_player.queue_free()
	if _ref != null:
		_ref.queue_free()
	if _sound != null:
		_sound.set_process(_sound_proc)
	# 22.11: усиление и запись шины реверба — убрать (каждый вид добавлял свои: на втором виде хвост +30 дБ сверх
	# поправки, на третьем — +60 и до 0 дБFS)
	_room_rec_drop()
	FileAccess.open(dir + ("/sound_au1.csv" if mode == "air" else ("/sound_a5.csv" if mode == "path" else "/sound_%s.csv" % mode)), FileAccess.WRITE).store_string("\n".join(_csv) + "\n")


## Сумма синусов BANDS по 0.1, фазы постоянные (не случайные: прогоны сравнимы), вход и выход 5 мс.
func _make_tone() -> AudioStreamWAV:
	var n := int(TONE_LEN * _rate)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var t := float(i) / _rate
		var x := 0.0
		for k in BANDS.size():
			x += 0.1 * sin(TAU * float(BANDS[k]) * t + 0.7 * k)
		x *= clampf(t / 0.005, 0.0, 1.0) * clampf((TONE_LEN - t) / 0.005, 0.0, 1.0)
		data.encode_s16(i * 2, int(clampf(x, -1.0, 1.0) * 32767.0))
	return _wav(data)


## Хлопок: шум с крутым фронтом (0.3 мс) и спадом 60 мс — широкая полоса, как выстрел издали.
func _make_shot(tau := 0.06) -> AudioStreamWAV:
	var n := int(SHOT_LEN * _rate)
	var data := PackedByteArray()
	data.resize(n * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1311
	for i in n:
		var t := float(i) / _rate
		var env := clampf(t / 0.0003, 0.0, 1.0) * exp(-t / tau)
		data.encode_s16(i * 2, int(clampf(rng.randf_range(-0.8, 0.8) * env, -1.0, 1.0) * 32767.0))
	return _wav(data)


func _wav(data: PackedByteArray) -> AudioStreamWAV:
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = int(_rate)
	w.stereo = false
	w.data = data
	return w


func _analyze(c: Dictionary, w: AudioStreamWAV) -> void:
	var name := str(c["name"])
	if w == null:
		_lines.append("%s: пустая запись" % name)
		ok = false
		return
	if bool(c.get("wav", false)):
		w.save_to_wav(dir + "/sound_%s.wav" % name)
	var x := _mono(w)
	if bool(c.get("echo", false)):
		_echo_x = x
		_echo_rate = float(w.mix_rate)
	var peak := 0.0
	for v in x:
		peak = maxf(peak, absf(v))
	var onset := -1.0
	for i in x.size():
		if absf(x[i]) > 0.1 * peak:
			onset = float(i) / float(w.mix_rate)
			break
	var onset2 := -1.0                   # случай задержки: начало хлопка источника после опорного
	if bool(c.get("delay", false)) and onset >= 0.0:
		var a2 := int((onset + 0.25) * float(w.mix_rate))
		var p2 := 0.0
		for i in range(a2, x.size()):
			p2 = maxf(p2, absf(x[i]))
		for i in range(a2, x.size()):
			if absf(x[i]) > 0.3 * p2:
				onset2 = float(i) / float(w.mix_rate)
				break
	var r := {"onset": onset, "onset2": onset2, "peak": peak, "cut": float(AudioServer.call("get_air_cutoff_hz", float(c["d"]))),
		"c": float(AudioServer.call("get_speed_of_sound"))}
	if str(c["sig"]) == "tone" and onset >= 0.0:
		var a := int((onset + 0.1) * float(w.mix_rate))
		var n := int(0.4 * float(w.mix_rate))
		var bands := []
		var flr := []
		for f in BANDS:
			bands.append(_goertzel_db(x, a, n, float(f), float(w.mix_rate)))
			# фон: то же окно после конца тона (TONE_LEN + 0,1 с)
			flr.append(_goertzel_db(x, int((onset + TONE_LEN + 0.1) * float(w.mix_rate)), n, float(f), float(w.mix_rate)))
		r["bands"] = bands
		r["floor"] = flr
		var hn0: Node = _game.get("sound_hearing") if _game != null else null
		if c.has("mrec") and hn0 != null and float(hn0.get("tinnitus_hz")) > 0.0:
			# 22.11: писк — в окне после тона (там только он), RMS дБFS: Ганн — |X| = A·n/4
			var g := _goertzel_db(x, int((onset + TONE_LEN + 0.1) * float(w.mix_rate)), n, float(hn0.get("tinnitus_hz")), float(w.mix_rate))
			r["tin"] = g - 20.0 * log(float(n) / 4.0) / log(10.0) - 3.0103
			r["tin_gen"] = float(hn0.get("tinnitus_db"))
	_res[name] = r


func _mono(w: AudioStreamWAV) -> PackedFloat32Array:
	var d := w.data
	var ch := 2 if w.stereo else 1
	var n := d.size() / (2 * ch)
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var s := 0.0
		for k in ch:
			s += float(d.decode_s16((i * ch + k) * 2))
		out[i] = s / (32768.0 * ch)
	return out


## Уровень частоты f на отрезке [a, a + n) с окном Ханна, дБ.
func _goertzel_db(x: PackedFloat32Array, a: int, n: int, f: float, rate: float) -> float:
	n = mini(n, x.size() - a)
	if n <= 16:
		return -200.0
	var w := TAU * f / rate
	var cw := 2.0 * cos(w)
	var s1 := 0.0
	var s2 := 0.0
	for i in n:
		var win := 0.5 - 0.5 * cos(TAU * float(i) / float(n - 1))
		var s0 := x[a + i] * win + cw * s1 - s2
		s2 = s1
		s1 = s0
	var p := s1 * s1 + s2 * s2 - cw * s1 * s2
	return 10.0 * log(maxf(p, 1e-30)) / log(10.0)


## Ослабление фильтра воздуха движка на частоте f: AIR_STAGES однополюсных звеньев (как AudioAir::filter_db).
func _filter_db(cut: float, f: float, stages: int) -> float:
	if cut <= 0.0 or cut >= _rate * 0.45:
		return 0.0
	var a := 1.0 - exp(-TAU * cut / _rate)
	var w := TAU * f / _rate
	var re := 1.0 - (1.0 - a) * cos(w)
	var im := (1.0 - a) * sin(w)
	return float(stages) * 20.0 * log(a / sqrt(re * re + im * im)) / log(10.0)


func _report() -> void:
	var ref: Dictionary = _res.get("tone_20_dry", {})
	if not ref.has("bands"):
		summary = "AU1: нет опорной записи тонов (20 м без воздуха)"
		ok = false
		return
	var rb: Array = ref["bands"]
	var worst := 0.0
	var worst_iso := 0.0
	for c in _cases:
		var name := str(c["name"])
		if str(c["sig"]) != "tone" or name == "tone_20_dry" or not _res.has(name) or not _res[name].has("bands"):
			continue
		var r: Dictionary = _res[name]
		var b: Array = r["bands"]
		var d := float(c["d"])
		AudioServer.call("set_air_conditions", float(c["cond"][0]), float(c["cond"][1]))
		var line := "%s (%s °C, %s %%, срез %.0f Гц):" % [name, c["cond"][0], c["cond"][1], float(r["cut"]) if float(c["air"]) > 0.0 else 0.0]
		for k in BANDS.size():
			var f: float = BANDS[k]
			var got := float(b[k]) - float(rb[k])
			var exp_f := 0.0
			if float(c["air"]) > 0.0:
				exp_f += _filter_db(float(r["cut"]), f, AIR_STAGES)
			if c.has("lp"):
				exp_f += _filter_db(float(c["lp"]), f, 2)
			var iso := -float(AudioServer.call("get_air_absorption_db", f, d)) if float(c["air"]) > 0.0 else 0.0
			_csv.append("%s;%d;%.2f;%.2f;%.2f" % [name, int(f), got, exp_f, iso])
			line += " %s %.1f (ф %.1f, ISO %.1f);" % [_fname(f), got, exp_f, iso]
			if exp_f > FLOOR_DB:
				worst = maxf(worst, absf(got - exp_f))
			if iso < 0.0 and (iso > FLOOR_DB or exp_f > FLOOR_DB):
				worst_iso = maxf(worst_iso, absf(maxf(got, FLOOR_DB) - maxf(iso, FLOOR_DB)))
		_lines.append(line)
	# задержка: начало хлопка источника против опорного хлопка 20 м в той же записи (опора тоже идёт 20 м — 0 с)
	var dl := PackedStringArray()
	var worst_ms := 0.0
	for nm in ["shot_343", "shot_300", "shot_1000", "shot_1000_noair"]:
		if not _res.has(nm) or float(_res[nm]["onset2"]) < 0.0:
			dl.append("%s нет" % nm)
			continue
		var cc: Dictionary = {}
		for c in _cases:
			if str(c["name"]) == nm:
				cc = c
		var got := float(_res[nm]["onset2"]) - float(_res[nm]["onset"])
		var want := float(cc["d"]) / float(_res[nm]["c"])
		worst_ms = maxf(worst_ms, absf(got - want) * 1000.0)
		dl.append("%s %.3f с (ждём %.3f)" % [nm, got, want])
	_lines.append("задержка (от опорного хлопка в той же записи): " + ", ".join(dl))
	AudioServer.call("set_air_conditions", 20.0, 50.0)
	ok = worst < 1.5 and worst_ms < 5.0 and worst_iso < 6.0
	summary = "AU1 звук: %s — фильтр против расчёта до %.1f дБ, против ISO 9613-1 до %.1f дБ (до %.0f дБ), задержка до %.1f мс; c=%.1f м/с (20 °C)" % [
		"норма" if ok else "ПРОВЕРИТЬ", worst, worst_iso, FLOOR_DB, worst_ms, float(AudioServer.call("get_speed_of_sound"))]
	_lines.insert(0, summary)


func _fname(f: float) -> String:
	return ("%d кГц" % int(f / 1000.0)) if f >= 1000.0 else ("%d Гц" % int(f))


func lines() -> PackedStringArray:
	return _lines


# --- режим path (A5) ---

func _path_leave() -> void:
	if _obstacle != null and is_instance_valid(_obstacle):
		_obstacle.queue_free()
	_obstacle = null
	for b in _room_bodies:
		if is_instance_valid(b):
			(b as Node).queue_free()
	_room_bodies.clear()
	if _player == null:
		return
	if _player.is_in_group(ECHO_GROUP):
		_player.remove_from_group(ECHO_GROUP)
	if _player.is_in_group(PATHS.GROUP):
		_player.remove_from_group(PATHS.GROUP)
	for m in ["terra_path_t", "terra_path", "terra_path_want", "terra_path_cur", "terra_path_base_db"]:
		if _player.has_meta(m):
			_player.remove_meta(m)
	_player.volume_db = 0.0
	if "lowpass_cutoff_hz" in _player:
		_player.set("lowpass_cutoff_hz", 0.0)
	if "peak_eq_db" in _player:
		_player.set("peak_eq_db", 0.0)
	for m in ["terra_path_want_eq", "terra_path_cur_eq"]:
		if _player.has_meta(m):
			_player.remove_meta(m)


## Места вокруг камеры: 36 направлений × 100…500 м, источник на 1,7 м над землёй. Холм — больше всего экрана при
## листве < 10 м; лес — больше всего листвы при открытой прямой; открыто — меньше всего потерь (не ближе 200 м).
func _path_cases() -> Array:
	var pn: Node = _game.get("sound_paths") if _game != null else null
	var terrain: Node = _game.get("terrain") if _game != null else null
	if pn == null or terrain == null:
		_lines.append("A5: у стенда нет SoundPaths или рельефа")
		return []
	var hf: Callable = pn.call("_height_fn")
	var cf: Callable = pn.call("_cover_fn")
	_lines.append("A5: карта полога %s" % ("есть" if cf.is_valid() else "нет (лес не учитывается)"))
	var cam := root.get_viewport().get_camera_3d()
	var lst := cam.global_position
	var c_snd := float(AudioServer.call("get_speed_of_sound")) if AudioServer.has_method("get_speed_of_sound") else 343.2
	var best := {"open": [INF, null], "ridge": [0.0, null], "forest": [0.0, null], "far": [INF, null]}
	for az in range(0, 360, 10):
		var dv := Vector3(sin(deg_to_rad(az)), 0.0, cos(deg_to_rad(az)))
		for dist in range(100, 1001, 50):
			var q := lst + dv * float(dist)
			var g := float(hf.call(q.x, q.z))
			if is_nan(g):
				continue
			var src := Vector3(q.x, g + 1.7, q.z)
			var r: Dictionary = PATHS.path_loss(src, lst, hf, cf, c_snd, float(pn.get("canopy_top")), float(pn.get("step_m")))
			var dzm := 0.0
			var tot := 0.0
			for k in range(1, 7):
				dzm += float(r["dz"][k]) / 6.0
				tot += float(r["bands"][k]) / 6.0
			var e := {"pos": src, "r": r, "az": az, "dist": dist}
			if dist <= 500 and float(r["df"]) < 10.0 and dzm > float(best["ridge"][0]):
				best["ridge"] = [dzm, e]
			if dist <= 500 and float(r["z"]) <= 0.0 and float(r["df"]) > float(best["forest"][0]):
				best["forest"] = [float(r["df"]), e]
			if dist >= 200 and dist <= 500 and tot < float(best["open"][0]):
				best["open"] = [tot, e]
			if dist >= 900 and tot < float(best["far"][0]):
				best["far"] = [tot, e]
	var cases := [{"name": "path_ref", "sig": "tone", "d": 20.0, "air": 0.0, "cond": [20.0, 50.0]}]
	# температура: дальнее место (900–1000 м, меньше всего потерь), штиль, класс устойчивости вручную — A (ясный
	# полдень), D, F (ясная ночь)
	var ef = best["far"][1]
	if ef != null:
		for cls in ["A", "D", "F"]:
			var dcdz: float = 331.3 / (2.0 * 273.15 * sqrt(1.0 + 20.0 / 273.15)) * PATHS.class_dtdz(str(cls))
			var rt: Dictionary = PATHS.path_loss(ef["pos"], lst, hf, cf, c_snd, float(pn.get("canopy_top")), float(pn.get("step_m")),
				Vector3.ZERO, float(pn.get("wind_beta")), float(pn.get("wind_ref_h")), float(pn.get("shadow_cap_db")),
				float(pn.get("ground_g")), pn.call("_g_fn"), dcdz)
			var nm2: String = "path_far_" + str(cls)
			_spots[nm2] = {"pos": ef["pos"], "r": rt, "f": PATHS.fit_voice(rt["bands"], "lowpass_cutoff_hz" in _player, "peak_eq_db" in _player),
				"az": ef["az"], "dist": ef["dist"]}
			cases.append({"name": nm2, "sig": "tone", "d": float(ef["dist"]), "air": 0.0, "cond": [20.0, 50.0],
				"pos": ef["pos"], "path": true, "wind": [0.0, 0.0], "stab": cls})
	else:
		_lines.append("A5: дальнего места (900–1000 м) нет")
	for nm in ["open", "ridge", "forest"]:
		var e = best[nm][1]
		var need := {"open": -1.0, "ridge": 2.0, "forest": 20.0}
		if e == null or (nm != "open" and float(best[nm][0]) < float(need[nm])):
			_lines.append("A5: %s — подходящего места нет" % nm)
			continue
		var f: Dictionary = PATHS.fit_voice(e["r"]["bands"], "lowpass_cutoff_hz" in _player, "peak_eq_db" in _player)
		_spots["path_" + nm] = {"pos": e["pos"], "r": e["r"], "f": f, "az": e["az"], "dist": e["dist"]}
		cases.append({"name": "path_" + nm, "sig": "tone", "d": float(e["dist"]), "air": 0.0, "cond": [20.0, 50.0],
			"pos": e["pos"], "path": true, "wind": [0.0, 0.0]})
		# A4: на открытом месте — ветер 10 м/с против звука (от слушателя к источнику) и по звуку
		if nm == "open":
			var hv: Vector3 = (e["pos"] as Vector3) - lst
			hv.y = 0.0
			hv = hv.normalized()
			for wd in [["path_upwind", 1.0], ["path_downwind", -1.0]]:
				var to := hv * float(wd[1])                       # куда дует
				var from_deg := rad_to_deg(atan2(to.x, -to.z)) - 180.0
				var rw: Dictionary = PATHS.path_loss(e["pos"], lst, hf, cf, c_snd, float(pn.get("canopy_top")),
					float(pn.get("step_m")), to * 10.0, float(pn.get("wind_beta")), float(pn.get("wind_ref_h")),
					float(pn.get("shadow_cap_db")))
				_spots[wd[0]] = {"pos": e["pos"], "r": rw, "f": PATHS.fit_voice(rw["bands"], "lowpass_cutoff_hz" in _player, "peak_eq_db" in _player),
					"az": e["az"], "dist": e["dist"]}
				cases.append({"name": wd[0], "sig": "tone", "d": float(e["dist"]), "air": 0.0, "cond": [20.0, 50.0],
					"pos": e["pos"], "path": true, "wind": [10.0, from_deg]})
	# X1: препятствия-геометрия — стена 12 × 4 м (0,3 м) в 10 м перед камерой, источник в 20 м за ней; столб 0,4 м
	# (уже λ ниже 1 кГц — низкие проходят); деревянный щит 20 кг/м² (сквозь — закон массы)
	var fh := -cam.global_transform.basis.z
	fh.y = 0.0
	fh = fh.normalized()
	var wc := lst + fh * 10.0
	var gw := float(hf.call(wc.x, wc.z))
	var sq := lst + fh * 20.0
	var gs := float(hf.call(sq.x, sq.z))
	if not is_nan(gw) and not is_nan(gs):
		var spos := Vector3(sq.x, gs + 1.7, sq.z)
		for ob in [["path_wall", Vector3(12.0, 5.0, 0.3), 0.0], ["path_post", Vector3(0.4, 4.0, 0.4), 0.0],
				["path_board", Vector3(12.0, 5.0, 0.05), 20.0]]:
			_spots[ob[0]] = {"pos": spos, "r": {}, "f": {}, "az": int(rad_to_deg(atan2(fh.x, fh.z))), "dist": 20}
			cases.append({"name": ob[0], "sig": "tone", "d": 20.0, "air": 0.0, "cond": [20.0, 50.0], "pos": spos,
				"path": true, "wind": [0.0, 0.0],
				"build": {"c": Vector3(wc.x, gw - 1.0 + float((ob[1] as Vector3).y) * 0.5, wc.z), "size": ob[1], "dir": fh, "mass": ob[2]}})
	return cases


var _obstacle: StaticBody3D = null

## Препятствие стенда: коробка size (ширина поперёк dir, высота, толщина вдоль dir) с центром c.
func _build_obstacle(b: Dictionary) -> void:
	_obstacle = StaticBody3D.new()
	_obstacle.name = "SoundObstacle"
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	var sz: Vector3 = b["size"]
	bx.size = Vector3(sz.x, sz.y, sz.z)
	cs.shape = bx
	_obstacle.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = bx.size
	mi.mesh = bm
	_obstacle.add_child(mi)
	if float(b.get("mass", 0.0)) > 0.0:
		_obstacle.set_meta("terra_snd_mass", float(b["mass"]))
	root.add_child(_obstacle)
	var dv: Vector3 = b["dir"]
	_obstacle.global_transform = Transform3D(Basis.looking_at(dv, Vector3.UP), b["c"])


## Ветер случая (A4) через TerraRain.wind_override: [м/с, откуда °]; {} или [0, 0] — штиль; в конце — как было.
var _wind0 = null
func _set_wind(c: Dictionary) -> void:
	var rf: Node = _game.get("rain_fx") if _game != null else null
	if rf == null or not ("wind_override" in rf):
		return
	if _wind0 == null:
		_wind0 = rf.get("wind_override")
	if c.is_empty() or not c.has("wind"):
		rf.set("wind_override", _wind0)
		return
	var w: Array = c["wind"]
	rf.set("wind_override", Vector4(float(w[0]), float(w[1]), float(w[0]), 0.0))


func _report_path() -> void:
	var ref: Dictionary = _res.get("path_ref", {})
	if not ref.has("bands"):
		summary = "A5 звук: нет опорной записи"
		ok = false
		_lines.insert(0, summary)
		return
	var rb: Array = ref["bands"]
	var worst := 0.0
	var parts := PackedStringArray()
	for c in _cases:
		var nm := str(c["name"])
		if nm == "path_ref" or not _res.has(nm) or not _res[nm].has("bands"):
			continue
		var sp: Dictionary = _spots[nm]
		var r: Dictionary = sp["r"]
		if r.is_empty():
			_lines.append("%s: узел пути не посчитал источник — пропущено" % nm)
			continue
		var f: Dictionary = sp["f"]
		var b: Array = _res[nm]["bands"]
		var gain := -float(c.get("vol", 0.0))
		var lp := float(c.get("lp", 0.0))
		var eq: Array = c.get("eq", [500.0, 0.0, 1.0])
		var line := "%s: %d°, %d м, z=%.2f м, лес %.0f м, тень (ветер и температура) с %s м, вершина %.1f м над лучом, выступ рельефа %.1f м; голос %+.1f дБ, срез %.0f Гц, провал %.1f дБ на %.0f Гц Q %.1f (подбор %+.1f дБ, %.0f Гц, провал %.1f, ошибка против ISO %.1f дБ):" % [
			nm, int(sp["az"]), int(sp["dist"]), float(r["z"]), float(r["df"]),
			("%.0f" % float(r["xs"])) if float(r.get("xs", INF)) < 1e8 else "-",
			float(r.get("top_e", 0.0)), float(r.get("hump", 0.0)),
			-gain, lp, float(eq[1]), float(eq[0]), float(eq[2]), -float(f["gain_db"]), float(f["cutoff"]), float(f["peak_db"]), float(f["rms"])]
		for k in BANDS.size():
			var fr: float = BANDS[k]
			var got := float(b[k]) - float(rb[k])
			var want := -gain + (_filter_db(lp, fr, 2) if lp > 0.0 else 0.0) + PATHS.peak_db(float(eq[0]), float(eq[1]), float(eq[2]), fr, _rate)
			var oi := PATHS.OCT.find(fr)
			var model := -float(r["bands"][oi]) if oi >= 0 else NAN
			_csv.append("%s;%d;%.2f;%.2f;%.2f" % [nm, int(fr), got, want, model])
			line += " %s %.1f (голос %.1f, ISO %s);" % [_fname(fr), got, want, ("%.1f" % model) if not is_nan(model) else "-"]
			if want > FLOOR_DB:
				worst = maxf(worst, absf(got - want))
		if r.has("ob_info"):
			var oi2: Dictionary = r["ob_info"]
			line += " препятствие: %d тел (%s), ширина %.1f м, верх %.1f м над лучом, толщина %.2f м, z верх/лево/право %s, экран %s" % [
				int(oi2.get("n", 0)), str(oi2.get("names", "")), float(oi2.get("width", 0.0)), float(oi2.get("top", 0.0)),
				float(oi2.get("e", 0.0)), str(oi2.get("z", [])), str(r.get("ob", []))]
		_lines.append(line)
		parts.append("%s %+.1f дБ / %.0f Гц / провал %.1f на %.0f" % [nm.trim_prefix("path_"), -gain, lp, float(eq[1]), float(eq[0])])
	var pn: Node = _game.get("sound_paths") if _game != null else null
	if pn != null:
		var dc := float(pn.call("_temp_dcdz"))
		_lines.append("A5: температура — класс устойчивости %s, dc/dz %+.4f с⁻¹ (%s); в штиль тень от температуры с %s м" % [
			str(pn.get("last_class")), dc, "звук прижимается к земле" if dc > 0.0 else "звук уходит вверх",
			("%.0f" % (sqrt(2.0 * 343.2 / -dc) * 2.0 * sqrt(1.7))) if dc < -1e-4 else "-"])
	ok = worst < 1.5
	summary = "A5 звук: %s — голос против ожидаемого до %.1f дБ; %s" % ["норма" if ok else "ПРОВЕРИТЬ", worst, ", ".join(parts)]
	_lines.insert(0, summary)


# --- режим echo ---

## Пик в окне [t − 2 мс, t + 12 мс] записи (щелчок гаснет за ~20 мс).
func _win_peak(t: float) -> float:
	var a := maxi(int((t - 0.002) * _echo_rate), 0)
	var b := mini(int((t + 0.012) * _echo_rate), _echo_x.size())
	var p := 0.0
	for i in range(a, b):
		p = maxf(p, absf(_echo_x[i]))
	return p


## Запись через полосовой фильтр (RBJ, Q 1,41 — октава) на частоте f.
func _band(x: PackedFloat32Array, f: float) -> PackedFloat32Array:
	var w0 := TAU * f / _echo_rate
	var alpha := sin(w0) / (2.0 * 1.41)
	var a0 := 1.0 + alpha
	var b0 := alpha / a0
	var b2 := -alpha / a0
	var a1 := -2.0 * cos(w0) / a0
	var a2 := (1.0 - alpha) / a0
	var y := PackedFloat32Array()
	y.resize(x.size())
	var x1 := 0.0
	var x2 := 0.0
	var y1 := 0.0
	var y2 := 0.0
	for i in x.size():
		var v := b0 * x[i] + b2 * x2 - a1 * y1 - a2 * y2
		x2 = x1
		x1 = x[i]
		y2 = y1
		y1 = v
		y[i] = v
	return y


## Энергия в окне [t − 2 мс, t + 20 мс].
func _win_energy(y: PackedFloat32Array, t: float) -> float:
	var a := maxi(int((t - 0.002) * _echo_rate), 0)
	var b := mini(int((t + 0.020) * _echo_rate), y.size())
	var e := 0.0
	for i in range(a, b):
		e += y[i] * y[i]
	return e


func _report_echo() -> void:
	var node: Node = _game.get("sound_echo") if _game != null else null
	if node == null or _echo_x.is_empty():
		summary = "эхо: нет узла SoundEcho или записи"
		ok = false
		_lines.insert(0, summary)
		return
	var list: Array = node.get("last")
	var r: Dictionary = _res.get("echo_shot", {})
	var t0 := float(r.get("onset", -1.0))
	if t0 < 0.0:
		summary = "эхо: нет прямого звука в записи"
		ok = false
		_lines.insert(0, summary)
		return
	# сравнение по октавам 500 Гц / 1 кГц / 2 кГц: энергия окна эха к окну прямого (щелчок широкополосный — пик
	# всей записи зависит от энергии выше 8 кГц, которой расчёт не касается)
	var fq := [500.0, 1000.0, 2000.0]
	var ys := []
	var e0 := []
	for f in fq:
		var y := _band(_echo_x, f)
		ys.append(y)
		e0.append(_win_energy(y, t0))
	var worst := 0.0
	var parts := PackedStringArray()
	for e in list:
		var te := t0 + float(e["delay"])
		var f: Dictionary = e["fit"]
		var line := (("эхо кромки леса (%s): " % str(e["edge_info"])) if e.has("edge_info") else (("эхо от тела %s, площадь %.0f м²: " % [str(e["body"]), float(e.get("area", 0.0))]) if e.has("body") else "")) + "эхо: направление (%.2f, %.2f), путь %.0f м, задержка %.3f с, лучей %d, зеркально %s, σ %.0f кПа·с/м²; голос %+.1f дБ, срез %.0f, провал %.1f на %.0f; по октавам запись (голос, модель):" % [
			(e["dir"] as Vector3).x, (e["dir"] as Vector3).z, float(e["r1"]) + float(e["r2"]), float(e["delay"]), int(e["rays"]),
			str(e["specular"]), float(e["sigma"]), -float(f["gain_db"]), float(f["cutoff"]), float(f["peak_db"]), float(f["peak_hz"])]
		for k in fq.size():
			var fr: float = fq[k]
			var got := 10.0 * log(maxf(_win_energy(ys[k], te), 1e-20) / maxf(float(e0[k]), 1e-20)) / log(10.0)
			var voice := -float(f["gain_db"]) + _filter_db(float(f["cutoff"]), fr, 2) + PATHS.peak_db(float(f["peak_hz"]), float(f["peak_db"]), float(f["peak_q"]), fr, _rate)
			var model := -float(e["bands"][PATHS.OCT.find(fr)])
			worst = maxf(worst, absf(got - voice))
			line += " %s %.1f (%.1f, %.1f);" % [_fname(fr), got, voice, model]
		_lines.append(line)
		parts.append("%.2f с" % float(e["delay"]))
	var st: Dictionary = node.get("stats")
	_lines.append("эхо, лучи: %d, упёрлись в склон %d (пологих %d, не видят источник или слушателя %d), эхо раньше 50 мс %d, слабее −40 дБ %d (после слияния); выше луча рельеф поднимается до %.0f м; земля под слушателем %.1f м" % [
		int(st.get("rays", 0)), int(st.get("hit", 0)), int(st.get("flat", 0)), int(st.get("unseen", 0)), int(st.get("early", 0)),
		int(st.get("weak", 0)), float(st.get("max_rise", 0.0)), float(st.get("ground", 0.0))])
	_lines.append("эхо от геометрии (X4): лучей физики %d, попали в тела %d" % [int(st.get("geo_rays", 0)), int(st.get("geo_hit", 0))])
	_lines.append("эхо кромки леса: лучей %d, упёрлись в полог %d (из них без деревьев за кромкой %d)%s" % [int(st.get("edge_rays", 0)),
		int(st.get("edge_hit", 0)), int(st.get("edge_empty", 0)), "" if mode != "echo_edge" else "; полог — карта флоры Terra, древостой — деревья флоры"])
	if _game != null and _game.get("sound_echo") != null:
		_game.get("sound_echo").set("cover_override", Callable())
	var quiet := 10.0 * log(maxf(_win_energy(ys[1], t0 + 1.5), 1e-30) / maxf(float(e0[1]), 1e-20)) / log(10.0)
	ok = not list.is_empty() and worst < 3.0
	summary = "эхо: %s — %d эха (%s), запись против голоса эха по октавам 0,5–2 кГц до %.1f дБ (допуск 3); фон после эха %+.0f дБ" % [
		"норма" if ok else "ПРОВЕРИТЬ", list.size(), ", ".join(parts), worst, quiet]
	_lines.insert(0, summary)


# --- режим env (X2 + X3): среда и реверб ---

## Энергия записи — сумма квадратов по обоим каналам (хвост в каналах не согласован — среднее его занижает).
func _energy(w: AudioStreamWAV) -> float:
	if w == null:
		return 0.0
	var d := w.data
	var e := 0.0
	for i in d.size() / 2:
		var v := float(d.decode_s16(i * 2)) / 32768.0
		e += v * v
	return e

var _room_bodies: Array = []
var _room_rec: AudioEffectRecord = null
var _room_amp: AudioEffectAmplify = null
var _room_rec_bus := &"TerraRoom"
const ROOM_REC_GAIN := 30.0                ## дБ — усиление шины реверба перед записью (только лес: хвост тихий)


func _rec_gain() -> float:
	return ROOM_REC_GAIN if mode.begins_with("forest") else 0.0
var _env_smooth := 1.0
var _env_res := {}


func _room_box(c: Vector3, size: Vector3, mat: String) -> void:
	var b := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = size
	cs.shape = bx
	b.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	b.add_child(mi)
	b.set_meta("terra_snd_material", mat)
	root.add_child(b)
	b.global_position = c
	_room_bodies.append(b)


## Ящик (фанера 6 × 8 м, потолок 3 м, пол — рельеф) или навес (крыша 4 × 4 м на 2,5 м) вокруг камеры; open — ничего.
func _build_room(kind: String) -> void:
	var cam := root.get_viewport().get_camera_3d()
	var p := cam.global_position
	var hf: Callable = (_game.get("sound_paths") as Node).call("_height_fn") if _game != null and _game.get("sound_paths") != null else Callable()
	var g := float(hf.call(p.x, p.z)) if hf.is_valid() else p.y - 1.7
	if is_nan(g):
		g = p.y - 1.7
	if kind == "box":
		var w := 6.0
		var l := 8.0
		var h := 3.0
		var t := 0.2
		_room_box(Vector3(p.x - w * 0.5 - t * 0.5, g + h * 0.5 - 0.5, p.z), Vector3(t, h + 1.0, l + 2.0 * t), "plywood")
		_room_box(Vector3(p.x + w * 0.5 + t * 0.5, g + h * 0.5 - 0.5, p.z), Vector3(t, h + 1.0, l + 2.0 * t), "plywood")
		_room_box(Vector3(p.x, g + h * 0.5 - 0.5, p.z - l * 0.5 - t * 0.5), Vector3(w, h + 1.0, t), "plywood")
		_room_box(Vector3(p.x, g + h * 0.5 - 0.5, p.z + l * 0.5 + t * 0.5), Vector3(w, h + 1.0, t), "plywood")
		_room_box(Vector3(p.x, g + h + t * 0.5, p.z), Vector3(w + 2.0 * t, t, l + 2.0 * t), "plywood")
	elif kind == "trunks":
		# лес стенда: стволы 0,2 м × 20 м по сетке 5 м со сдвигом (≈ 400 на га — спелый лес), до 40 м, не ближе 2 м
		var rng := RandomNumberGenerator.new()
		rng.seed = 2111
		for iz in range(-8, 9):
			for ix in range(-8, 9):
				var q := Vector2(p.x + ix * 5.0 + rng.randf_range(-1.5, 1.5), p.z + iz * 5.0 + rng.randf_range(-1.5, 1.5))
				var dq := q.distance_to(Vector2(p.x, p.z))
				if dq > 40.0 or dq < 2.0:
					continue
				var gq := float(hf.call(q.x, q.y)) if hf.is_valid() else g
				if is_nan(gq):
					gq = g
				var tb := StaticBody3D.new()
				var tcs := CollisionShape3D.new()
				var cyl := CylinderShape3D.new()
				cyl.radius = 0.2
				cyl.height = 20.0
				tcs.shape = cyl
				tcs.position = Vector3(0, 10.0, 0)
				tb.add_child(tcs)
				var tm := MeshInstance3D.new()
				var cm := CylinderMesh.new()
				cm.top_radius = 0.02
				cm.bottom_radius = 0.2
				cm.height = 20.0
				tm.mesh = cm
				tm.position = Vector3(0, 10.0, 0)
				tb.add_child(tm)
				tb.set_meta("terra_trunk_r", 0.2)
				tb.set_meta("terra_trunk_h", 20.0)
				tb.add_to_group(&"terra_sound_trunk")
				root.add_child(tb)
				tb.global_position = Vector3(q.x, gq, q.y)
				_room_bodies.append(tb)
	elif kind == "box_src" or kind == "box_lst":
		# 22.11: ящик без стены к камере (box_src — вокруг источника) или от камеры (box_lst — вокруг камеры)
		var fw := -cam.global_transform.basis.z
		fw.y = 0.0
		fw = fw.normalized()
		var ctr := p + fw * 14.0 if kind == "box_src" else p
		var gc := float(hf.call(ctr.x, ctr.z)) if hf.is_valid() else g
		if is_nan(gc):
			gc = g
		var od := -fw if kind == "box_src" else fw          # наружу через проём
		var ax := Vector3(signf(od.x), 0, 0) if absf(od.x) > absf(od.z) else Vector3(0, 0, signf(od.z))
		var w2 := 6.0
		var l2 := 8.0
		var h2 := 3.0
		var t2 := 0.2
		var walls := [
			[Vector3(-1, 0, 0), Vector3(ctr.x - w2 * 0.5 - t2 * 0.5, gc + h2 * 0.5 - 0.5, ctr.z), Vector3(t2, h2 + 1.0, l2 + 2.0 * t2)],
			[Vector3(1, 0, 0), Vector3(ctr.x + w2 * 0.5 + t2 * 0.5, gc + h2 * 0.5 - 0.5, ctr.z), Vector3(t2, h2 + 1.0, l2 + 2.0 * t2)],
			[Vector3(0, 0, -1), Vector3(ctr.x, gc + h2 * 0.5 - 0.5, ctr.z - l2 * 0.5 - t2 * 0.5), Vector3(w2, h2 + 1.0, t2)],
			[Vector3(0, 0, 1), Vector3(ctr.x, gc + h2 * 0.5 - 0.5, ctr.z + l2 * 0.5 + t2 * 0.5), Vector3(w2, h2 + 1.0, t2)],
		]
		for wl in walls:
			if (wl[0] as Vector3).dot(ax) > 0.5:
				continue
			_room_box(wl[1], wl[2], "plywood")
		_room_box(Vector3(ctr.x, gc + h2 + t2 * 0.5, ctr.z), Vector3(w2 + 2.0 * t2, t2, l2 + 2.0 * t2), "plywood")
		if kind == "box_src":
			_player.global_position = Vector3(ctr.x, gc + 1.5, ctr.z)
	elif kind == "shelter":
		_room_box(Vector3(p.x, g + 2.5 + 0.1, p.z), Vector3(4.0, 0.2, 4.0), "wood")


func _room_rec_start(bus := &"TerraRoom") -> void:
	var rb := AudioServer.get_bus_index(bus)
	if rb < 0:
		return
	if _room_rec != null and _room_rec_bus != bus:
		_room_rec_drop()
	if _room_rec == null:
		# 21.11: хвост леса начинается около −62 дБFS — в 16 битах (дно −96) от него оставалось 34 дБ, спад Шрёдера
		# обрезался (T20 0,57 с при 1,1 у отклика). Перед записью +ROOM_REC_GAIN дБ, в разборе — обратно.
		_room_amp = AudioEffectAmplify.new()
		_room_amp.volume_db = _rec_gain()
		AudioServer.add_bus_effect(rb, _room_amp)
		_room_rec = AudioEffectRecord.new()
		_room_rec.format = AudioStreamWAV.FORMAT_16_BITS
		AudioServer.add_bus_effect(rb, _room_rec)
		_room_rec_bus = bus
	_room_rec.set_recording_active(true)


## 22.11: снять усиление и запись с шины реверба (каждый вид добавлял свои: на втором виде хвост +30 дБ сверх
## поправки, на третьем — +60 и до 0 дБFS).
func _room_rec_drop() -> void:
	var rb := AudioServer.get_bus_index(_room_rec_bus)
	if rb >= 0:
		for k in range(AudioServer.get_bus_effect_count(rb) - 1, -1, -1):
			var fx := AudioServer.get_bus_effect(rb, k)
			if fx == _room_amp or fx == _room_rec:
				AudioServer.remove_bus_effect(rb, k)
	_room_amp = null
	_room_rec = null


## Schroeder: время спада −5 … −25 дБ × 3 (T20), с; 0 — нет спада.
func _t20(y: PackedFloat32Array, from: int) -> float:
	var n := y.size()
	if from >= n:
		return 0.0
	var edc := PackedFloat64Array()
	edc.resize(n - from + 1)
	edc[n - from] = 0.0
	for i in range(n - 1, from - 1, -1):
		edc[i - from] = edc[i - from + 1] + float(y[i]) * float(y[i])
	if edc[0] <= 0.0:
		return 0.0
	var a := -1
	var b := -1
	for i in edc.size():
		var db := 10.0 * log(edc[i] / edc[0] + 1e-30) / log(10.0)
		if a < 0 and db <= -5.0:
			a = i
		if b < 0 and db <= -25.0:
			b = i
			break
	if a < 0 or b <= a:
		return 0.0
	return 3.0 * float(b - a) / _echo_rate


func _room_analyze(c: Dictionary) -> void:
	var nm := str(c["name"])
	var envn: Node = _game.get("sound_env")
	var info: Dictionary = (envn.get("last") as Dictionary).duplicate(true)
	var si2: Dictionary = {}
	if c.has("src"):
		si2 = ((envn.get("src_info") as Dictionary).get(_player.get_instance_id(), {}) as Dictionary).duplicate(true)
		if str(si2.get("mode", "")) == "из помещения":
			var es: Dictionary = si2.get("env", {})
			for kk in es:
				info[kk] = es[kk]
		info["src"] = si2
	_rec.set_recording_active(false)
	var dw := _rec.get_recording()
	var dry := _mono(dw)
	var wet := PackedFloat32Array()
	var ew := 0.0
	if _room_rec != null:
		_room_rec.set_recording_active(false)
		var rw := _room_rec.get_recording()
		if rw != null:
			wet = _mono(rw)
			ew = _energy(rw) * pow(10.0, -_rec_gain() / 10.0)
			rw.save_to_wav("%s/sound_%s_wet.wav" % [dir, nm])        # хвост — для разбора
	_echo_rate = _rate
	var r := {"info": info}
	# прямой: энергия записи пробы; хвост: энергия шины реверба
	var ed := _energy(dw)
	var on := -1
	for i in dry.size():
		if on < 0 and absf(dry[i]) > 0.05:
			on = i
	r["e_dry"] = ed
	r["e_wet"] = ew
	r["ratio_db"] = 10.0 * log(ew / maxf(ed, 1e-20) + 1e-20) / log(10.0) if ew > 0.0 else -INF
	# ожидаемое: хвост / прямой = 16π·d² / R; у пробы затухание с расстоянием выключено — прямой как на 1 м
	var dd := 1.0
	r["want_db"] = 10.0 * log(16.0 * PI * dd * dd / maxf(float(info.get("r", 1e9)), 1e-6)) / log(10.0) if float(info.get("t_lo", 0.0)) > 0.05 else -INF
	if si2.has("ratio"):
		r["want_db"] = 10.0 * log(maxf(float(si2["ratio"]), 1e-20)) / log(10.0)   # 22.11: из / в помещение через проёмы
	r["t500"] = _t20(_band(wet, 500.0), maxi(on, 0)) if not wet.is_empty() else 0.0
	r["t4k"] = _t20(_band(wet, 4000.0), maxi(on, 0)) if not wet.is_empty() else 0.0
	# диагностика: видит ли точка источника зону посыла, шина реверба, параметры
	var spc := root.get_viewport().find_world_3d().direct_space_state
	var pq := PhysicsPointQueryParameters3D.new()
	pq.position = _player.global_position
	pq.collide_with_areas = true
	pq.collide_with_bodies = false
	pq.collision_mask = _player.area_mask
	var areas := PackedStringArray()
	for h in spc.intersect_point(pq, 8):
		var o: Object = h["collider"]
		if o is Area3D:
			areas.append("%s (реверб %s, посыл %.2f)" % [(o as Area3D).name, str((o as Area3D).reverb_bus_name), (o as Area3D).reverb_bus_amount])
	var rb := AudioServer.get_bus_index(&"TerraRoom")
	var fx_s := "-"
	if rb >= 0:
		for k in AudioServer.get_bus_effect_count(rb):
			var fx := AudioServer.get_bus_effect(rb, k)
			if fx is AudioEffectReverb:
				fx_s = "decay %.2f с, ВЧ %.2f, wet %.2f, dry %.2f" % [float(fx.get("decay_time")), float(fx.get("decay_hf_ratio")), (fx as AudioEffectReverb).wet, (fx as AudioEffectReverb).dry]
	var ar: Area3D = envn.get("_area")
	var ar_s := "нет"
	if ar != null and is_instance_valid(ar):
		ar_s = "%s в дереве %s, слой %d, мониторинг %s/%s, центр %s, до источника %.1f м" % [ar.name, str(ar.is_inside_tree()),
			ar.collision_layer, str(ar.monitoring), str(ar.monitorable), str(ar.global_position), ar.global_position.distance_to(_player.global_position)]
	r["diag"] = "энергия прямого " + str(ed) + ", хвоста " + str(ew) + "; зоны в точке источника (маска плеера " + str(_player.area_mask) + "): " + \
		(", ".join(areas) if not areas.is_empty() else "нет") + "; зона узла: " + ar_s + "; шина TerraRoom " + str(rb) + \
		(" (заглушена)" if rb >= 0 and AudioServer.is_bus_mute(rb) else "") + ", реверб: " + fx_s
	_env_res[nm] = r


## 21.11: снег рельефа на время замера (лето / зима отклика леса — по terrain.snow ≥ 0,5); < 0 — вернуть как было.
var _snow_prev := [-1.0, true]


func _snow_set(v: float) -> void:
	var tn: Node = _game.get("terrain") if _game != null else null
	var w: Node = _game.get("weather") if _game != null else null
	if tn == null:
		return
	if v >= 0.0:
		_snow_prev = [float(tn.get("snow")), bool(w.get("drive_terrain")) if w != null and "drive_terrain" in w else true]
		if w != null and "drive_terrain" in w:
			w.set("drive_terrain", false)
		tn.set("snow", v)
	else:
		tn.set("snow", float(_snow_prev[0]))
		if w != null and "drive_terrain" in w:
			w.set("drive_terrain", bool(_snow_prev[1]))


func _report_env() -> void:
	var envn: Node = _game.get("sound_env")
	if envn != null:
		envn.set("smooth_time", _env_smooth)
	if mode == "forest_winter":
		_snow_set(-1.0)
	var worst_t := 0.0
	var worst_l := 0.0
	var parts := PackedStringArray()
	for c in _cases:
		var nm := str(c["name"])
		if not _env_res.has(nm):
			continue
		var r: Dictionary = _env_res[nm]
		var i: Dictionary = r["info"]
		var line_ir := ""
		var t: Array = i.get("t", [])
		var t_lo := float(i.get("t_lo", 0.0))
		var t_hf := t_lo * float(i.get("hf_ratio", 1.0))
		if i.has("ir"):
			# свёртка с откликом Коли (AU4): ожидаемое T — T20 того же файла отклика тем же фильтром и Шрёдером, что и
			# запись (22.11: T20 из forest_ir.json — свой разбор исходной записи 96 кГц с отсечкой шума — для зимы на
			# 500 Гц 1,67 с, а у файла этим разбором 1,18: сравнивать запись с ним — разные методы)
			var to: Array = (i["ir"] as Dictionary).get("t20_oct", [])
			if to.size() >= 6:
				t_lo = float(to[2])
				t_hf = float(to[5])
			var envn2: Node = _game.get("sound_env")
			var irp := str(envn2.get("ir_dir")) + "/" + str((i["ir"] as Dictionary).get("file", "")) if envn2 != null else ""
			if irp != "" and FileAccess.file_exists(irp):
				var irx := FileAccess.get_file_as_bytes(irp).to_float32_array()
				var t_file := [_t20(_band(irx, 500.0), 0), _t20(_band(irx, 4000.0), 0)]
				line_ir = " (у файла отклика тем же разбором %.2f / %.2f с; в forest_ir.json %.2f / %.2f с)" % [float(t_file[0]), float(t_file[1]), t_lo, t_hf]
				t_lo = float(t_file[0])
				t_hf = float(t_file[1])
		var line := "%s: лучей с попаданием %d из 24, крыша %s, стен %.2f, %s; ящик %s м, V %.0f м³, S %.0f м², ᾱ %s; T Эйринга по октавам 125…4к %s с; R %.1f м²; посыл %.2f; задержка %.1f мс" % [
			nm, int(i.get("hits", 0)), "да" if bool(i.get("roof", false)) else "нет", float(i.get("walls", 0.0)),
			"снаружи" if bool(i.get("outdoor", false)) else "внутри", str(i.get("box", [])), float(i.get("v", 0.0)),
			float(i.get("s", 0.0)), str(i.get("abar", [])), str(t), float(i.get("r", 0.0)), float(i.get("amount", 0.0)),
			float(i.get("predelay_ms", 0.0))]
		line += "; запись: T 500 Гц %.2f с (задано %.2f), T 4 кГц %.2f с (задано %.2f); хвост / прямой %.1f дБ (16π·d²/R: %s)" % [
			float(r["t500"]), t_lo, float(r["t4k"]), t_hf, float(r["ratio_db"]),
			("%.1f дБ" % float(r["want_db"])) if float(r["want_db"]) > -INF else "хвоста нет"]
		if i.has("src"):
			var sx: Dictionary = i["src"]
			var ops: Array = sx.get("ops", [])
			var so := 0.0
			for o in ops:
				so += float(o[2])
			line += "; источник: среда «%s» (источник %s, слушатель %s, видят друг друга %s), шина %s, посыл %.3f (хотели %.3f), E %.3f, проёмов %d (%.1f м²)" % [
				str(sx.get("mode", "?")), "внутри" if bool(sx.get("src_in", false)) else "снаружи", "внутри" if bool(sx.get("lst_in", false)) else "снаружи",
				str(sx.get("los", false)), str(sx.get("bus", "общая зона")), float(sx.get("amount", 0.0)), float(sx.get("amount_want", 0.0)), float(sx.get("e", 0.0)),
				ops.size(), so]
		if i.has("conv"):
			line += "; хвост — свёртка с откликом Коли (%s)%s" % [str(i["conv"]), line_ir]
		if i.has("forest"):
			var fo: Dictionary = i["forest"]
			line += "; лес: стволов %d (r̄ у земли %.2f м, H̄ %.1f м), T по октавам %s с, хвост к прямому на 1 м по октавам %s" % [int(fo.get("n", 0)),
				float(fo.get("a_mean", 0.0)), float(fo.get("h_mean", 0.0)), str(fo.get("t", [])), str(fo.get("e", []))]
		line += "; " + str(r.get("diag", ""))
		_lines.append(line)
		if t_lo > 0.1:
			worst_t = maxf(worst_t, absf(float(r["t500"]) - t_lo) / t_lo)
			if float(r["want_db"]) > -INF and float(r["ratio_db"]) > -INF:
				worst_l = maxf(worst_l, absf(float(r["ratio_db"]) - float(r["want_db"])))
		parts.append("%s T %.2f с, хвост %+.1f дБ" % [nm.trim_prefix("env_"), float(r["t500"]), float(r["ratio_db"])])
	ok = worst_t < 0.15 and worst_l < 3.0
	summary = "X2/X3 среда и реверб: %s — T записи против заданного до %.0f %%, уровень хвоста против 16π·d²/R до %.1f дБ; %s" % [
		"норма" if ok else "ПРОВЕРИТЬ", worst_t * 100.0, worst_l, ", ".join(parts)]
	_lines.insert(0, summary)


# --- режим thunder (A6, 22.11): гром по Few и Ribner & Roy ---

var _th_phase := ""
var _th_t := 0.0
var _th_wait := 0.0
var _th_info := {}
var _th_img := -1                          ## кадров до снимка вспышки (1: снимается кадр с первым ударом)
var _th_flashes := 0


func _thunder_step(dt: float) -> bool:
	var tn: Node = _game.get("sound_thunder") if _game != null else null
	if tn == null:
		summary = "гром: нет узла SoundThunder — замер пропущен"
		ok = false
		_lines.append(summary)
		return true
	if _th_phase == "":
		_thunder_calc(tn)
		# слышимый удар: 1 км впереди камеры, E_l 10⁶ Дж/м, тот же канал (зерно 2211)
		var cam := root.get_viewport().get_camera_3d()
		var fw := -cam.global_transform.basis.z
		fw.y = 0.0
		fw = fw.normalized()
		var q := cam.global_position + fw * 1000.0
		var hf: Callable = (_game.get("sound_paths") as Node).call("_height_fn") if _game.get("sound_paths") != null else Callable()
		var g := float(hf.call(q.x, q.z)) if hf.is_valid() else cam.global_position.y - 1.7
		tn.set("rate_override", 0.0)
		tn.connect("thunder_ready", func(info): _th_info = info, CONNECT_ONE_SHOT)
		tn.connect("flash", func(_p):
			_th_flashes += 1
			if _th_img < 0:
				_th_img = 1)
		tn.call("strike", Vector3(q.x, g if not is_nan(g) else cam.global_position.y - 1.7, q.z), 2211, 1.0e6)
		_th_phase = "wait"
		_th_t = 0.0
		return false
	_th_t += dt
	if _th_img > 0:
		_th_img -= 1
		if _th_img == 0:
			root.get_viewport().get_texture().get_image().save_png(dir + "/thunder_flash.png")
	if _th_phase == "wait":
		if not _th_info.is_empty():
			_th_phase = "play"
			_th_wait = float(_th_info["dur"]) + 1.5
			_th_t = 0.0
		elif _th_t > 30.0:
			_lines.append("гром: удар 1 км — сборка не закончилась за 30 с")
			ok = false
			return true
		return false
	if _th_phase == "play" and _th_t < _th_wait:
		return false
	_lines.append("гром, удар 1 км впереди (слышен на кадре, запись Master — _audio.wav): первая волна через %.2f с, длится %.1f с, пик %.1f дБ, SEL %.1f дБ, громкость %.1f дБFS (сжато на %.1f дБ — пик не выше −3 дБFS) при %.0f дБ SPL на 0 дБFS, сборка %.2f с; вспышек (ударов) %d, снимок — thunder_flash.png" % [
		float(_th_info.get("t_first", 0.0)), float(_th_info.get("dur", 0.0)), float(_th_info.get("peak_db", 0.0)),
		float(_th_info.get("sel_db", 0.0)), float(_th_info.get("volume_db", 0.0)), float(_th_info.get("cut_db", 0.0)),
		float((_game.get("sound_hearing") as Node).get("full_scale_spl")) if _game.get("sound_hearing") != null else 100.0,
		float(_th_info.get("render_s", 0.0)), _th_flashes])
	return true


## Сверки с источниками и гром на 0,3…30 км (тот же канал 3 км, E_l 10⁶ Дж/м, 30 °C, Γ 9,8 K/км).
func _thunder_calc(tn: Node) -> void:
	var scr: Script = tn.get_script()
	var bad := PackedStringArray()
	# Few, табл. 4.1: R_c = √(E_l / (π·P₀))
	var t41 := [[1e4, 1e5, 0.18], [1e5, 1e5, 0.56], [1e6, 1e5, 1.78], [1e5, 6e4, 0.73], [1e5, 3e4, 1.03], [1e6, 3e4, 3.26]]
	var w41 := 0.0
	for r in t41:
		w41 = maxf(w41, absf(sqrt(float(r[0]) / (PI * float(r[1]))) - float(r[2])))
	# Few, табл. 4.2: L_g по ур. 4.4 (θ 0° и 60°, H₀ 1 / 8 км)
	var rcs := [0.2, 0.4, 0.6, 0.8, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5]
	var t42 := {"0:1000": [0.24, 0.45, 0.65, 0.84, 1.03, 1.49, 1.93, 2.35, 2.77, 3.17],
		"0:8000": [0.26, 0.51, 0.74, 0.96, 1.18, 1.72, 2.24, 2.75, 3.25, 3.74],
		"60:1000": [0.25, 0.47, 0.69, 0.89, 1.10, 1.59, 2.06, 2.52, 2.98, 3.42],
		"60:8000": [0.28, 0.53, 0.77, 1.01, 1.25, 1.81, 2.37, 2.91, 3.44, 3.97]}
	var w42 := 0.0
	for key in t42:
		var th := deg_to_rad(float(str(key).split(":")[0]))
		var h0 := float(str(key).split(":")[1])
		for i in rcs.size():
			var lg := float(scr.call("pulse_len", float(rcs[i]), h0 / cos(th), h0))
			w42 = maxf(w42, absf(lg - float(t42[key][i])))
	# Few, ур. 4.8: при 30 °C, Γ 9,8 K/км, h 5 км — l = 25 км («гром редко слышен дальше 25 км», Fleagle 1949)
	var l48 := sqrt(4.0 * 303.15 * 5000.0 / 0.0098) / 1000.0
	# удлинение за первый километр (Few: «примерно вдвое в первом километре, дальше почти постоянно»), R_c 0,56 м
	var rc := 0.56
	var k1 := float(scr.call("pulse_len", rc, 1000.0, 1000.0)) / (0.53 * rc)
	var k8 := float(scr.call("pulse_len", rc, 8000.0, 8000.0)) / (0.53 * rc)
	var src_ok := w41 <= 0.01 and w42 <= 0.006 and absf(l48 - 25.0) < 0.5
	_lines.append("гром, сверка формул: R_c против табл. 4.1 Few — до %.3f м; L_g (ур. 4.4) против табл. 4.2 — до %.3f м; l касательного луча (ур. 4.8, 30 °C, 9,8 K/км, 5 км) %.1f км (Few: 25); удлинение R_c 0,56 м: 1 км ×%.2f, 8 км ×%.2f (Few: «вдвое в первом км, дальше почти постоянно»)" % [
		w41, w42, l48, k1, k8])
	if not src_ok:
		bad.append("формулы")
	# гром на расстояниях
	var air: Array = tn.call("_air_table")
	var rate := 16000.0
	_echo_rate = rate
	var tex_worst := 0.0
	var csv := PackedStringArray(["км;пик_дБ;SEL_дБ;длится_с;в_тени;L_ср_м;пик_окт_Гц;16;31.5;63;125;250;500;1000;2000;4000"])
	var oct := [16.0, 31.5, 63.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0]
	var prev_pk := INF
	var mono := true
	for km in [0.3, 1.0, 3.0, 10.0, 20.0, 30.0]:
		var rng := RandomNumberGenerator.new()
		rng.seed = 2211
		var ch: PackedVector3Array = scr.call("channel", Vector3.ZERO, 3000.0, 3.0, 16.0, rng)
		var res: Dictionary = scr.call("compose", ch, Vector3(km * 1000.0, 1.7, 0.0), {"e_l": 1.0e6, "eta": 0.0018, "c": 343.2,
			"rate": int(rate), "t0": 303.15, "lapse": 0.0098, "p_ground": 101325.0, "air": air, "seed": 2211})
		var tx: Dictionary = res.get("texture", {})
		var be: Array = tx.get("band_err_db", [])
		var bw := 0.0
		var bn := 0
		for v in be:
			if not is_nan(float(v)):
				bw = maxf(bw, absf(float(v)))
				bn += 1
		tex_worst = maxf(tex_worst, bw)
		var ck: Dictionary = res.get("clap", {})
		var cts := PackedStringArray()
		for v in (ck.get("times", PackedFloat32Array()) as PackedFloat32Array):
			cts.append("%.3f" % v)
		_lines.append("гром %.1f км, раскат (шум с огибающей физики, τ 0,3 с): энергия по октавам против физики до %.2f дБ (полос не тише 20 дБ от громкой: %d из 9); эксцесс октавы %s (щелчки — десятки, шум — 3): физика %.1f → звук %.1f; ударов %d (с: %s), всплеск пик %.1f дБ, раскат 1–3 с %.1f дБ (RMS), воздух на %.0f м; пик физики %.1f дБ → звука %.1f дБ" % [
			km, bw, bn, (["16", "31,5", "63", "125", "250", "500", "1000", "2000", "4000"][clampi(int(tx.get("kurt_band", 0)), 0, 8)] + " Гц") if int(tx.get("kurt_band", -1)) >= 0 else "— (выше 250 Гц нет полос не тише 20 дБ)",
			float(tx.get("kurt_phys", 0.0)), float(tx.get("kurt_out", 0.0)), int(ck.get("strokes", 0)), ", ".join(cts),
			float(ck.get("peak_db", 0.0)), float(ck.get("rumble_db", 0.0)), float(ck.get("r", 0.0)), float(res.get("phys_peak_db", 0.0)), float(res["peak_db"])])
		var pcm: PackedFloat32Array = res["pcm"]
		var en := []
		var best := 0
		for k in oct.size():
			var y := _band(pcm, float(oct[k]))
			var e := 0.0
			for v in y:
				e += v * v
			en.append(e)
			if e > float(en[best]):
				best = k
		var ed := PackedStringArray()
		for e in en:
			ed.append("%.0f" % (10.0 * log(maxf(float(e), 1e-30) / maxf(float(en[best]), 1e-30)) / log(10.0)))
		_lines.append("гром %.1f км: отрезков %d (в тени %d), первая волна %.2f с, длится %.1f с, пик %.1f дБ, SEL %.1f дБ, L положительной фазы %.2f…%.2f м (у источника %.2f), пик спектра — октава %.0f Гц (у источника по Few 0,63·c·√(P/E_l) = %.0f Гц), октавы 16…4000 Гц к пику: %s дБ; сборка %.2f с" % [
			km, int(res["segs"]), int(res["shadow"]), float(res["t_first"]), float(res["dur"]), float(res["peak_db"]),
			float(res["sel_db"]), float(res["l_min"]), float(res["l_max"]), float(res["l0"]), float(oct[best]), float(res["f_src"]),
			" / ".join(ed), float(res["render_s"])])
		csv.append("%.1f;%.1f;%.1f;%.2f;%d;%.2f;%.0f;%s" % [km, float(res["peak_db"]), float(res["sel_db"]), float(res["dur"]),
			int(res["shadow"]), float(res["l_mean"]), float(oct[best]), ";".join(ed)])
		if float(res["peak_db"]) > prev_pk + 0.5:
			mono = false
		prev_pk = float(res["peak_db"])
		# запись грома (нормирована к пику; пик в дБ — в строке выше)
		var data := PackedByteArray()
		data.resize(pcm.size() * 2)
		var pk := maxf(float(res["peak_pa"]), 1e-9)
		for i in pcm.size():
			data.encode_s16(i * 2, int(clampf(pcm[i] / pk, -1.0, 1.0) * 32767.0))
		var w := AudioStreamWAV.new()
		w.format = AudioStreamWAV.FORMAT_16_BITS
		w.mix_rate = int(rate)
		w.data = data
		w.save_to_wav("%s/sound_thunder_%skm.wav" % [dir, str(km).replace(".", "_")])
	FileAccess.open(dir + "/sound_thunder.csv", FileAccess.WRITE).store_string("\n".join(csv) + "\n")
	if not mono:
		bad.append("пик растёт с расстоянием")
	if tex_worst > 3.0:
		bad.append("энергия раската по октавам не совпала с физикой")
	ok = bad.is_empty()
	summary = "гром: %s — формулы Few сверены (табл. 4.1, 4.2, ур. 4.8), пик падает с расстоянием: %s; раскат против физики по октавам до %.2f дБ (допуск 3)" % [
		"норма" if ok else "ПРОВЕРИТЬ (" + ", ".join(bad) + ")", str(mono), tex_worst]
	_lines.insert(0, summary)


# --- режим hearing (X5): сдвиг порога слуха ---

var _mrec: AudioEffectRecord = null
var _bg_paused: Array = []
var _fs_prev := 100.0


func _mrec_start() -> void:
	if _mrec == null:
		_mrec = AudioEffectRecord.new()
		_mrec.format = AudioStreamWAV.FORMAT_16_BITS
		AudioServer.add_bus_effect(0, _mrec)          # последним — после эквалайзера слуха
	_mrec.set_recording_active(true)


func _pause_bg(on: bool) -> void:
	if on:
		_bg_paused.clear()
		# все звуки сцены, кроме пробы (21.11: при −33 дБ тон на 4–8 кГц уходил в фон стенда)
		for cls in ["AudioStreamPlayer", "AudioStreamPlayer3D", "AudioStreamPlayer2D"]:
			for p in root.find_children("*", cls, true, false):
				if p == _player or p == _ref or (p.name == "Tinnitus" and p.get_parent() == _game.get("sound_hearing")):
					continue                       # 22.11: писк слуха — часть замера
				if not bool(p.get("stream_paused")):
					p.set("stream_paused", true)
					_bg_paused.append(p)
	else:
		for p in _bg_paused:
			if is_instance_valid(p):
				p.set("stream_paused", false)
		_bg_paused.clear()


func _report_hearing() -> void:
	_pause_bg(false)
	var hn: Node = _game.get("sound_hearing")
	var a: Dictionary = _res.get("hear_before", {})
	var b: Dictionary = _res.get("hear_after", {})
	if not a.has("bands") or not b.has("bands"):
		summary = "X5: нет записей тона"
		ok = false
		_lines.insert(0, summary)
		return
	var t2 := float(hn.get("tts2"))
	var want2 := 25.0 + 2.0 * 6.0 * log(5.0) / log(10.0)
	var worst := 0.0
	var line := "X5: 5 импульсов по 116 дБА SEL у уха → TTS2 %.1f дБ (расчёт %.1f); сейчас %.1f дБ; ослабление тона на Master (ожидаемое):" % [t2, want2, float(hn.get("tts"))]
	var share := {250.0: 0.5, 500.0: 0.5, 1000.0: 0.5, 2000.0: 0.75, 4000.0: 1.0, 8000.0: 1.0}
	for k in BANDS.size():
		var fr: float = BANDS[k]
		var got := float(b["bands"][k]) - float(a["bands"][k])
		var want := -t2 * float(share[fr]) if share.has(fr) else NAN
		var fl: Array = b.get("floor", [])
		var snr := float(b["bands"][k]) - float(fl[k]) if k < fl.size() else 99.0
		line += " %s %.1f (%s, над фоном %.0f дБ);" % [_fname(fr), got, ("%.1f" % want) if not is_nan(want) else "-", snr]
		if not is_nan(want) and snr > 10.0:
			worst = maxf(worst, absf(got - want))
	_lines.append(line)
	var rec := PackedStringArray()
	for ts in [60.0, 600.0, 3600.0, 4.0 * 3600.0, 16.0 * 3600.0]:
		rec.append("%s %.1f" % [("%.0f мин" % (ts / 60.0)) if ts < 3600.0 else ("%.0f ч" % (ts / 3600.0)), float(hn.call("tts_at", ts))])
	_lines.append("X5: восстановление (Ward: линейно по lg t, 2 мин → 16 ч), дБ: " + ", ".join(rec))
	# 22.11: писк. Генератор (до Master) — порог + TTS + громкость − full_scale_spl; после Master — минус ослабление
	# слуха на этой частоте (замер тона на 4 кГц). Ожидание громкости: min(15, TTS2) дБ над порогом.
	var tin_ok := true
	var tin_s := "писк: нет"
	var fh := float(hn.get("tinnitus_hz"))
	if b.has("tin") and fh > 0.0:
		var att4 := float(b["bands"][4]) - float(a["bands"][4])
		var gen := float(b["tin_gen"])
		var want_gen := float(hn.call("threshold_spl", fh)) + t2 + minf(float(hn.get("tinnitus_sl_db")), t2) - float(hn.get("full_scale_spl"))
		var want_out := gen + att4
		var got := float(b["tin"])
		var before := float(a.get("tin", -200.0))
		tin_ok = absf(gen - want_gen) < 0.1 and absf(got - want_out) < 3.0 and before < want_out - 20.0
		tin_s = "писк: %.0f Гц, генератор %.1f дБFS (расчёт %.1f: порог %.1f + TTS %.1f + %.1f над порогом − %.0f), на Master %.1f дБFS (ожидаемо %.1f, ослабление слуха на 4 кГц %.1f); до импульсов %.1f" % [
			fh, gen, want_gen, float(hn.call("threshold_spl", fh)), t2, minf(float(hn.get("tinnitus_sl_db")), t2),
			float(hn.get("full_scale_spl")), got, want_out, att4, before]
		var dec := PackedStringArray()
		for ts in [60.0, 300.0, 600.0, 900.0]:
			var v := float(hn.call("tinnitus_sl", ts))
			dec.append("%.0f мин %s" % [ts / 60.0, ("%.1f" % v) if v > -INF else "нет"])
		tin_s += "; спад над порогом, дБ: " + ", ".join(dec)
	else:
		tin_ok = false
	_lines.append("X5: " + tin_s + " (на стенде калибровка 60 дБ SPL при 0 дБFS, в игре %.0f)" % _fs_prev)
	hn.call("reset")
	hn.set("full_scale_spl", _fs_prev)
	ok = absf(t2 - want2) < 0.1 and worst < 3.0 and tin_ok
	summary = "X5 оглушение: %s — TTS2 %.1f дБ, ослабление тона против ожидаемого до %.1f дБ (допуск 3); %s" % ["норма" if ok else "ПРОВЕРИТЬ", t2, worst,
		("писк норма" if tin_ok else "писк ПРОВЕРИТЬ")]
	_lines.insert(0, summary)
