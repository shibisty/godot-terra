@tool
extends Node3D
## 22.11 (A6, ближняя зона): гром — сумма N-волн от отрезков извилистого канала молнии (Ribner & Roy 1982, «Acoustics
## of thunder: a quasilinear model for tortuous lightning», JASA 72(6)), длина и форма волн — по Few (1986, «Acoustic
## radiations from lightning», гл. 4 в «The Earth's Electrical Environment», National Academies; файл
## sounds/ref/thunder/898.pdf, с. 46–58). Записей не нужно: всё из теории и замеров.
##
## Канал: от высоты channel_top до земли — случайный зигзаг отрезков seg_len (Ribner & Roy: разрешение ~3 м), угол
## между соседними отрезками — в среднем tort_deg по модулю (Hill 1968: ~16°; форма распределения — нормальное,
## допущение), с уклоном вниз.
## Отрезок (середина m, ось u, длина l) для слушателя на расстоянии r:
##  * радиус релаксации R_c = √(E_l / (π·P₀(h))) (Few, ур. 4.2; P₀(h) = P_земли·e^(−h/H_g), H_g = 8 км, как у Few);
##  * длина положительной фазы у источника L₀ = 0,53·R_c, после удлинения (Few, ур. 4.4, по Otterman 1959; сверено с
##    табл. 4.2 до 0,01 м): L = R_c·{0,386 + 0,147·[ln(r / (10,46·R_c)) − H₀ / 16 000]}^(2/3), H₀ — высота отрезка
##    над слушателем (H₀ / cos θ = r); ближе 10,46·R_c — без удлинения;
##  * волна — N: скачок до +p, линейно до −p за 2·L/c, скачок к нулю (положительная и отрицательная фазы равны —
##    допущение; у Few рис. 4.5 отрицательная фаза длиннее и слабее);
##  * энергия отрезка W = η·E_l·l, η = 0,18 % (Holmes и др. 1971 — доля энергии канала в звук; спорна, Rakov & Uman
##    2003); направленность — 80 % энергии в ±30° от плоскости, перпендикулярной отрезку (Few 1974a): гаусс по углу ψ от
##    плоскости, σ = 26,11°, пик 1,942 (среднее по сфере 1; форма — допущение);
##  * поток энергии у слушателя F = W·D(ψ) / (4π·r²) · (L₀ / L) — слабая ударная волна: p·L ∝ 1/r (импульс), энергия
##    теряется на фронте пропорционально удлинению; давление пика N-волны p = √(3·ρ·c·F / (2·T)), T = L / c;
##  * воздух — поглощение ISO 9613-1 (AU1, get_air_absorption_db): однополюсный ФНЧ со срезом, где потеря на пути r —
##    3 дБ (приближение формы);
##  * рефракция (Few, ур. 4.8, Fleagle 1949): без ветра и при постоянном падении температуры Γ лучи — параболы
##    l² = 4·T₀·h / Γ; отрезок на высоте h слышен напрямую, если по горизонтали ближе l; дальше — тень: затухание
##    первой моды, как у зоны тени A4 (8,686·0,882·(k / (2·R²))^(1/3) дБ/м, R = 2·T₀ / Γ — радиус кривизны луча;
##    предел 25 дБ), на частоте пика волны 1 / (2T). Γ = 9,8 K/км (адиабата: «почти адиабатическая» атмосфера грозы,
##    Few); T₀ — температура у земли из погоды.
## 23.11: повторные удары (return strokes) и вспышка — см. stroke_times и _flash_*.
## Не учтено: ветвления (у Few: слабы, высокочастотны, далеко не слышны), земля у
## слушателя (отражение), ветер, рассеяние в облаке и турбулентность, внутриоблачные разряды.

signal flash(pos: Vector3)                  ## каждый удар молнии (для света), мир сцены
signal thunder_ready(info: Dictionary)      ## гром собран (стенд)

const SIGMA_DIR := 0.4557632               ## рад (26,11°): 80 % энергии в ±30° от плоскости (Few 1974a)
const DIR_PEAK := 1.9420966                ## пик гаусса при среднем по сфере 1
const RHO := 1.2
const P_REF := 2.0e-5

@export var weather: Node                  ## TerraWeather: state.lightning (разрядов в минуту в ~30 км), temp, precip_cells
@export var hearing: Node                  ## TerraSoundHearing: full_scale_spl (дБ SPL при 0 дБFS)
@export var enabled := true
@export var radius := 30000.0              ## м — где искать удары
@export var rate_override := -1.0          ## разрядов в минуту (−1 — из погоды)
## Дж/м — энергия канала на метр. 22.11: 10⁶ (край табл. 4.1 Few): при 10⁵ пик спектра грома в 1 км — 125–250 Гц,
## а у настоящего, по Few (с. 56), «около 50 Гц и ниже»; теория при заданной E_l завышает частоту (Few, с. 49) —
## E_l подобрана по наблюдаемому пику (в 1–3 км — октава 63 Гц), а не по замерам энергии канала
@export var e_l := 1.0e6
@export var e_l_spread := 3.0              ## разброс E_l по удару, раз (логравномерно; допущение)
@export var eta := 0.0018                  ## доля энергии в звук (Holmes и др. 1971)
@export var channel_top := 3000.0          ## м над землёй — откуда канал (допущение; у Few источники 1–8 км)
@export var seg_len := 3.0                 ## м (Ribner & Roy)
@export var tort_deg := 16.0               ## ° — средний модуль угла между отрезками (Hill 1968)
@export var lapse := 0.0098                ## K/м — падение температуры с высотой (адиабата)
@export var clap_db := 11.0                ## дБ — удар (первые 0,3 с) над раскатом (1–3 с): по образцу 23.11 (+10,5), допущение
@export var sky: Node                      ## TerraSky: sky_mat, uniform lightning (подсветка облаков)
@export var flash_tau := 0.05              ## с — спад вспышки каждого удара от первого кадра с ним (на глаз; допущение)
@export var bolt_px := 2.5                 ## толщина канала на экране, пикс (допущение)
@export var bolt_energy := 200.0           ## яркость канала (HDR; 13:47 при 20 днём — бледная нить; допущение)
@export var sky_gain := 0.05               ## сила подсветки облаков (w) на удар: 13:54 при 1 — всё небо белое (×40 в шейдере); на глаз
@export var light_energy := 2.0            ## энергия направленного света вспышки в 1 км (допущение; ∝ 1/r, линия)
@export var bus := &"Master"
@export var head_db := -3.0                ## дБFS — пик грома не выше (выше Master режет)

var last_info := {}
var _t_next := -1.0
var _task := -1
var _job := {}
var _pending := []                         ## [{"res", "pos"}]
var _flashes := []                         ## [{"t", "ts", "fired", "top", "mid", "bolt", "mat", "r"}]
var _light: DirectionalLight3D
var _sky_on := false


func _ready() -> void:
	if not Engine.is_editor_hint():
		WorkerThreadPool.add_task(func():
			_noise_init(float(RUMBLE_RATE))
			clap(clap_env(1000.0, []), RandomNumberGenerator.new()))


func _process(dt: float) -> void:
	if Engine.is_editor_hint() or not enabled:
		return
	_flash_step(dt)
	_poll()
	var rate := rate_override if rate_override >= 0.0 else _rate()
	if rate <= 0.0:
		_t_next = -1.0
		return
	if _t_next < 0.0:
		_t_next = -log(maxf(randf(), 1e-6)) * 60.0 / rate        # Пуассон
	_t_next -= dt
	if _t_next <= 0.0:
		_t_next = -1.0
		var p := _strike_point()
		if p != Vector3.INF:
			strike(p, randi())


func _rate() -> float:
	if weather == null or not is_instance_valid(weather) or not ("state" in weather):
		return 0.0
	var s: Dictionary = weather.get("state")
	return float(s.get("lightning", 0.0))


func _temp_c() -> float:
	if weather != null and is_instance_valid(weather) and "state" in weather:
		var s: Dictionary = weather.get("state")
		if s.has("temp"):
			return float(s["temp"])
	return 20.0


func _listener() -> Vector3:
	var vp := get_viewport()
	var cam := vp.get_camera_3d() if vp != null else null
	return cam.global_position if cam != null else Vector3.INF


## Точка удара: грозовая ячейка (precip_cells, Cb) в radius; ячеек нет — случайно в radius (допущение).
func _strike_point() -> Vector3:
	var lst := _listener()
	if lst == Vector3.INF:
		return Vector3.INF
	var q := Vector2(lst.x, lst.z) + Vector2(randf_range(-1, 1), randf_range(-1, 1)) * radius
	if weather != null and weather.has_method("precip_cells"):
		var cells: Array = weather.call("precip_cells", Vector2(lst.x, lst.z), radius)
		var cb := cells.filter(func(c): return str(c["genus"]) == "Cb")
		if not cb.is_empty():
			q = (cb[randi() % cb.size()]["pos"] as Vector2) + Vector2(randf_range(-1, 1), randf_range(-1, 1)) * 2000.0
	return Vector3(q.x, _ground(q.x, q.y), q.y)


func _ground(x: float, z: float) -> float:
	var p := get_parent()
	var tn = p.get("terrain") if p != null and "terrain" in p else null
	if tn != null and tn.has_method("height_local"):
		var g := float(tn.call("height_local", x, z))
		if not is_nan(g):
			return g
	return 0.0


## Удар в точке p (земля): канал, сборка в фоне, потом звук из точки удара.
func strike(p: Vector3, seed_v: int, e_l_v := -1.0) -> void:
	var lst := _listener()
	if lst == Vector3.INF:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var el := e_l_v if e_l_v > 0.0 else e_l * pow(e_l_spread, rng.randf_range(-1.0, 1.0))
	var ch := channel(p, channel_top, seg_len, tort_deg, rng)
	var srng := RandomNumberGenerator.new()
	srng.seed = seed_v + 1
	var ts := stroke_times(srng)
	_flash_start(ch, ts, lst)
	var prm := {"seed": seed_v, "strokes": ts, "clap_db": clap_db, "e_l": el, "eta": eta, "c": _speed(), "rate": OUT_RATE, "t0": _temp_c() + 273.15, "lapse": lapse,
		"p_ground": 101325.0, "air": _air_table()}
	_pending.append({"ch": ch, "lst": lst, "prm": prm, "pos": p})
	if _task < 0:
		_start()


func _start() -> void:
	if _pending.is_empty():
		return
	_job = _pending.pop_front()
	_task = WorkerThreadPool.add_task(func(): _job["res"] = compose(_job["ch"], _job["lst"], _job["prm"]))


func _poll() -> void:
	if _task < 0 or not WorkerThreadPool.is_task_completed(_task):
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	var res: Dictionary = _job.get("res", {})
	if not res.is_empty():
		_play(res, _job["pos"])
	_start()


func _play(res: Dictionary, pos: Vector3) -> void:
	var pcm: PackedFloat32Array = res["pcm"]
	if pcm.is_empty():
		return
	var fs := float(hearing.get("full_scale_spl")) if hearing != null and is_instance_valid(hearing) else 100.0
	var p_fs := P_REF * pow(10.0, fs / 20.0)        # Па при 0 дБFS (по RMS, как писк X5)
	var pk := float(res["peak_pa"])
	var data := PackedByteArray()
	data.resize(pcm.size() * 2)
	for i in pcm.size():
		data.encode_s16(i * 2, int(clampf(pcm[i] / maxf(pk, 1e-9), -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = int(res["rate"])
	w.data = data
	var pl := AudioStreamPlayer3D.new()
	pl.stream = w
	pl.bus = bus
	pl.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
	pl.max_db = 24.0
	# 22.11: при калибровке 100 дБ SPL на 0 дБFS гром в 1 км — +18 дБFS: Master резал 4 тыс. отсчётов («хрип»). Пик
	# не выше head_db: громче вывод не воспроизводит — сжато, на сколько — в last_info["cut_db"]
	var want := 20.0 * log(pk / p_fs) / log(10.0)
	pl.volume_db = clampf(minf(want, head_db), -80.0, 24.0)
	res["cut_db"] = maxf(want - head_db, 0.0)
	pl.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	add_child(pl)
	pl.global_position = pos + Vector3(0, minf(channel_top * 0.3, 1000.0), 0)    # направление — на нижнюю треть канала
	# сигнал собран от вспышки: первые t_first секунд — тишина распространения; играем с задержки
	var wait := float(res["t_first"]) - float(res.get("render_s", 0.0))
	if wait > 0.0:
		await get_tree().create_timer(wait).timeout
	pl.play()
	pl.finished.connect(pl.queue_free)
	res["volume_db"] = pl.volume_db
	last_info = res.duplicate()
	last_info.erase("pcm")
	thunder_ready.emit(last_info)


## 23.11: вспышка. Каждый удар (stroke_times) — канал (лента к камере), подсветка облаков (uniform lightning неба:
## xyz — верх канала от камеры, w — сила) и направленный свет от канала к слушателю (∝ 1/r — линейный источник;
## допущение). Сила каждого удара спадает с τ = flash_tau (на глаз); свет приходит сразу, звук — через t_first.
## Ветвления канала и свечение между ударами (continuing current) не сделаны.
func _flash_start(ch: PackedVector3Array, ts: PackedFloat32Array, lst: Vector3) -> void:
	if ch.size() < 2:
		return
	var vp := get_viewport()
	var cam := vp.get_camera_3d() if vp != null else null
	var bolt := MeshInstance3D.new()
	var mat := ShaderMaterial.new()
	mat.shader = _bolt_shader()
	mat.set_shader_parameter("strength", 0.0)
	mat.set_shader_parameter("energy", bolt_energy)
	bolt.material_override = mat
	bolt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var px := 2.0 * tan(deg_to_rad(cam.fov if cam != null else 70.0) * 0.5) / maxf(float(vp.get_visible_rect().size.y) if vp != null else 1080.0, 1.0)
	# канал виден только под облаками: небо рисуется за всей геометрией, выше основания облаков лента легла бы поверх них
	var smat: ShaderMaterial = sky.get("sky_mat") if sky != null and is_instance_valid(sky) else null
	var cb = smat.get_shader_parameter("cloud_base") if smat != null else null
	var base := float(cb) if cb != null else INF
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	var any := false
	for i in ch.size() - 1:
		var a := ch[i]
		var b := ch[i + 1]
		if a.y > base and b.y > base:
			continue
		if a.y > base:
			a = b + (a - b) * ((base - b.y) / (a.y - b.y))
		any = true
		var wa := _bolt_side(a, b, lst) * maxf(a.distance_to(lst) * px * bolt_px * 0.5, 0.05)
		var wb := _bolt_side(a, b, lst) * maxf(b.distance_to(lst) * px * bolt_px * 0.5, 0.05)
		for q in [[a - wa, 0.0], [a + wa, 1.0], [b + wb, 1.0], [a - wa, 0.0], [b + wb, 1.0], [b - wb, 0.0]]:
			im.surface_set_uv(Vector2(float(q[1]), 0.0))
			im.surface_add_vertex(q[0])
	if not any:
		im.surface_add_vertex(Vector3.ZERO)
		im.surface_add_vertex(Vector3.ZERO)
		im.surface_add_vertex(Vector3.ZERO)
	im.surface_end()
	bolt.mesh = im
	add_child(bolt)
	bolt.global_transform = Transform3D.IDENTITY
	var mid := ch[ch.size() / 2]
	_flashes.append({"t": 0.0, "ts": ts, "fired": 0, "at": PackedFloat32Array(), "top": ch[0], "mid": mid, "low": ch[ch.size() - 1], "bolt": bolt, "mat": mat,
		"r": maxf(mid.distance_to(lst), 1.0)})


static func _bolt_side(a: Vector3, b: Vector3, lst: Vector3) -> Vector3:
	var s := (b - a).cross((a + b) * 0.5 - lst)
	return s.normalized() if s.length() > 1e-6 else Vector3.RIGHT


static var _bolt_sh: Shader
static func _bolt_shader() -> Shader:
	if _bolt_sh == null:
		_bolt_sh = Shader.new()
		_bolt_sh.code = """shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
uniform float strength = 0.0;
uniform float energy = 20.0;
void fragment() {
	float x = 1.0 - abs(UV.x * 2.0 - 1.0);
	ALBEDO = vec3(0.8, 0.85, 1.0) * strength * energy * x;
}
"""
	return _bolt_sh


func _flash_step(dt: float) -> void:
	var vp := get_viewport()
	var cam := vp.get_camera_3d() if vp != null else null
	var w_sky := 0.0
	var top := Vector3.ZERO
	var e_light := 0.0
	var from := Vector3.ZERO
	var keep := []
	for f in _flashes:
		f["t"] = float(f["t"]) + dt
		var t := float(f["t"])
		var ts: PackedFloat32Array = f["ts"]
		var at: PackedFloat32Array = f["at"]
		while int(f["fired"]) < ts.size() and t >= ts[int(f["fired"])]:
			flash.emit(f["low"])
			f["fired"] = int(f["fired"]) + 1
			at.append(t)                   # спад — от кадра, где удар впервые виден (при 20 кадр/с 50 мс — кадр)
		f["at"] = at
		var st := 0.0
		for k in at.size():
			st += (1.0 if k == 0 else sqrt(0.5)) * exp(-(t - at[k]) / flash_tau)
		(f["mat"] as ShaderMaterial).set_shader_parameter("strength", st)
		if st > w_sky:
			w_sky = st
			top = f["top"]
			from = f["mid"]
		e_light += st * light_energy * minf(1000.0 / float(f["r"]), 1.0)
		if int(f["fired"]) >= ts.size() and t > at[at.size() - 1] + 8.0 * flash_tau:
			(f["bolt"] as Node).queue_free()
		else:
			keep.append(f)
	_flashes = keep
	var mat: ShaderMaterial = sky.get("sky_mat") if sky != null and is_instance_valid(sky) else null
	if mat != null and (w_sky > 0.0 or _sky_on):
		# шейдер неба: ro = (0, высота камеры, 0) — x, z от камеры, y — высота; точка — на основании облаков над каналом
		var cp := cam.global_position if cam != null else Vector3.ZERO
		var cb = mat.get_shader_parameter("cloud_base")
		var y := minf(top.y, float(cb)) if cb != null else top.y
		mat.set_shader_parameter("lightning", Vector4(top.x - cp.x, y, top.z - cp.z, w_sky * sky_gain))
		_sky_on = w_sky > 0.0
	if e_light > 1e-3 and cam != null:
		if _light == null:
			_light = DirectionalLight3D.new()
			_light.name = "LightningLight"
			_light.shadow_enabled = false
			_light.light_color = Color(0.8, 0.85, 1.0)
			add_child(_light)
		_light.visible = true
		_light.light_energy = e_light
		if from.distance_to(cam.global_position) > 1.0:
			_light.look_at_from_position(from, cam.global_position, Vector3.UP if absf((cam.global_position - from).normalized().y) < 0.99 else Vector3.RIGHT)
	elif _light != null:
		_light.visible = false


func _exit_tree() -> void:
	var mat: ShaderMaterial = sky.get("sky_mat") if sky != null and is_instance_valid(sky) else null
	if mat != null and _sky_on:
		mat.set_shader_parameter("lightning", Vector4(0.0, 1500.0, -6000.0, 0.0))


## 23.11: повторные удары одной вспышки по одному каналу (Rakov & Uman 2003; CIGRE TB 549, 2013: 3–5 ударов в среднем,
## геометрическое среднее интервала ~60 мс; Poelman и др. 2021, NHESS: треть вспышек — одиночные, в среднем 3,67).
## Допущения: многократных — 1 + геометрическое с средним 2,67 (среднее 3,67 у многократных, не у всех), не больше 8;
## интервал — логнормальный, медиана 60 мс, σ ln 0,5; повторные на 3 дБ слабее первого (по звуку и свету).
static func stroke_times(rng: RandomNumberGenerator) -> PackedFloat32Array:
	var t := PackedFloat32Array([0.0])
	if rng.randf() < 1.0 / 3.0:
		return t
	var n := 2
	while n < 8 and rng.randf() > 1.0 / 2.67:
		n += 1
	for k in n - 1:
		t.append(t[t.size() - 1] + exp(log(0.06) + rng.randfn(0.0, 0.5)))
	return t


func _speed() -> float:
	return float(AudioServer.call("get_speed_of_sound")) if AudioServer.has_method("get_speed_of_sound") else 343.2


## Поглощение воздуха, дБ/м по частотам 16 Гц … 12,8 кГц (1/3 окт; AU1). Без AU1 — ISO 9613-1 при 20 °C / 50 % нет:
## пусто (без воздуха).
func _air_table() -> Array:
	var out := []
	if not AudioServer.has_method("get_air_absorption_db"):
		return out
	var f := 16.0
	while f <= 12800.0:
		out.append([f, float(AudioServer.call("get_air_absorption_db", f, 1.0))])
		f *= pow(2.0, 1.0 / 3.0)
	return out


## Канал: от p + channel_top вниз до земли, отрезки seg, угол между соседними — нормальный с σ = tort·√(π/2) (тогда
## средний модуль = tort); направление держится вниз (проекция на −Y не меньше 0,3 — допущение).
static func channel(p: Vector3, top: float, seg: float, tort_deg: float, rng: RandomNumberGenerator) -> PackedVector3Array:
	var pts := PackedVector3Array()
	var q := p + Vector3(0, top, 0)
	pts.append(q)
	var d := Vector3(0, -1, 0)
	var sig := deg_to_rad(tort_deg) * sqrt(PI / 2.0)
	var n := 0
	while q.y > p.y and n < 20000:
		n += 1
		var ax := d.cross(Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1))).normalized()
		if ax.length() < 0.5:
			ax = d.cross(Vector3.RIGHT).normalized()
		d = d.rotated(ax, rng.randfn(0.0, sig)).normalized()
		if d.y > -0.3:
			d = (d + Vector3(0, -0.3 - d.y, 0)).normalized()
		q += d * seg
		pts.append(q)
	return pts


## Длина положительной фазы, м (Few, ур. 4.4; r — путь, h0 — высота отрезка над слушателем).
static func pulse_len(rc: float, r: float, h0: float) -> float:
	var x := r / (10.46 * rc)
	if x <= 1.0:
		return 0.53 * rc
	var b := 0.386 + 0.147 * (log(x) - maxf(h0, 0.0) / 16000.0)
	return maxf(rc * pow(maxf(b, 1e-6), 2.0 / 3.0), 0.53 * rc)


## Сборка: давление у слушателя, Па, с частотой prm.rate от момента прихода первой волны.
static func render(ch: PackedVector3Array, lst: Vector3, prm: Dictionary) -> Dictionary:
	var t_start := Time.get_ticks_usec()
	var c := float(prm["c"])
	var rate := float(prm["rate"])
	var el := float(prm["e_l"])
	var eta_v := float(prm["eta"])
	var t0 := float(prm["t0"])
	var gam := float(prm["lapse"])
	var air: Array = prm["air"]
	var r_curv := 2.0 * t0 / maxf(gam, 1e-6)
	var segs := []
	var r_min := INF
	var r_max := 0.0
	for i in ch.size() - 1:
		var a := ch[i]
		var b := ch[i + 1]
		var m := (a + b) * 0.5
		var r := m.distance_to(lst)
		r_min = minf(r_min, r)
		r_max = maxf(r_max, r)
		segs.append([m, (b - a), r])
	if segs.is_empty():
		return {}
	var n := int((r_max - r_min) / c * rate) + int(0.2 * rate)
	var pcm := PackedFloat32Array()
	pcm.resize(n)
	var e_tot := 0.0
	var shadow_n := 0
	var lmin := INF
	var lmax := 0.0
	var l0_mean := 0.0
	var lg_sum := 0.0
	var lw_sum := 0.0
	for s in segs:
		var m: Vector3 = s[0]
		var ax: Vector3 = s[1]
		var l := ax.length()
		var r := float(s[2])
		if r < 1.0 or l < 1e-3:
			continue
		var v := (m - lst) / r
		var psi := asin(clampf(absf(v.dot(ax / l)), 0.0, 1.0))
		var dir := DIR_PEAK * exp(-psi * psi / (2.0 * SIGMA_DIR * SIGMA_DIR))
		var h := m.y - lst.y
		var p0 := float(prm["p_ground"]) * exp(-maxf(m.y - lst.y, 0.0) / 8000.0)
		var rc := sqrt(el / (PI * p0))
		var lpos := pulse_len(rc, r, h)
		var l0 := 0.53 * rc
		lmin = minf(lmin, lpos)
		lmax = maxf(lmax, lpos)
		l0_mean += l0
		var tt := lpos / c
		var w := eta_v * el * l
		var f_en := w * dir / (4.0 * PI * r * r) * (l0 / lpos)
		# рефракция: парабола касательного луча l² = 4·T₀·h / Γ (Few 4.8)
		var xh := Vector2(m.x - lst.x, m.z - lst.z).length()
		var lsh := sqrt(4.0 * t0 * maxf(h, 0.0) / maxf(gam, 1e-6))
		if xh > lsh:
			shadow_n += 1
			var fp := 1.0 / (2.0 * tt)
			var k := TAU * fp / c
			var db := minf(25.0, 8.686 * 0.882 * pow(k / (2.0 * r_curv * r_curv), 1.0 / 3.0) * (xh - lsh))
			f_en *= pow(10.0, -db / 10.0)
		e_tot += f_en
		lg_sum += lpos * f_en
		lw_sum += f_en
		# воздух: срез, где потеря на пути r — 3 дБ
		var fc := 20000.0
		for e in air:
			if float(e[1]) * r >= 3.0:
				fc = float(e[0])
				break
		var kf := 1.0 - exp(-TAU * fc / rate)
		var i0 := int((r - r_min) / c * rate)
		var nw := maxi(int(2.0 * tt * rate), 2)
		# 22.11: отрезок — линия длины l: волны его точек приходят вразброс за τ = l·sin ψ / c (вдоль луча) — N-волна,
		# свёрнутая с прямоугольником τ (форма волны отрезка у Ribner & Roy / Wright–Medendorp; поперёк — чистая N).
		# Энергию задаёт направленность Few (она и есть итог этой свёртки у короткой искры) — форма нормируется к F.
		var mb := maxi(int(l * sin(psi) / c * rate), 1)
		var shp := PackedFloat32Array()
		shp.resize(nw + mb)
		var acc := 0.0
		var cum := PackedFloat32Array()
		cum.resize(nw + mb + 1)
		for j in nw + mb:
			var x := (1.0 - 2.0 * float(j) / float(nw - 1)) if j < nw else 0.0
			acc += x
			cum[j + 1] = acc
		var se := 0.0
		for j in nw + mb:
			var v2 := (cum[j + 1] - cum[maxi(j + 1 - mb, 0)]) / float(mb)
			shp[j] = v2
			se += v2 * v2
		var amp := sqrt(RHO * c * f_en * rate / maxf(se, 1e-12))      # ∫p²dt / (ρc) = F
		var tail := int(5.0 * rate / (TAU * fc)) + 2
		var y := 0.0
		for j in nw + mb + tail:
			var x := amp * shp[j] if j < nw + mb else 0.0
			y += kf * (x - y)
			var idx := i0 + j
			if idx >= n:
				break
			pcm[idx] += y
	var pk_abs := 0.0
	var e2 := 0.0
	for x in pcm:
		pk_abs = maxf(pk_abs, absf(x))
		e2 += x * x
	var sel := 10.0 * log(maxf(e2 / rate, 1e-30) / (P_REF * P_REF)) / log(10.0)
	return {"pcm": pcm, "rate": int(rate), "t_first": r_min / c, "dur": (r_max - r_min) / c, "r_min": r_min,
		"r_max": r_max, "segs": segs.size(), "shadow": shadow_n, "peak_pa": pk_abs,
		"peak_db": 20.0 * log(maxf(pk_abs, 1e-12) / P_REF) / log(10.0), "sel_db": sel,
		"l_min": lmin, "l_max": lmax, "l0": l0_mean / float(segs.size()), "l_mean": lg_sum / maxf(lw_sum, 1e-30),
		"f_src": 0.63 * c * sqrt(float(prm["p_ground"]) / el), "e_l": el,
		"render_s": float(Time.get_ticks_usec() - t_start) / 1e6}


## 23.11 (вариант 1, решение пользователя; пробы на слух 23.11): гром = раскат + треск.
## У физической сборки слышимая часть (250 Гц – 2 кГц, 1–2 % энергии) — редкие щелчки фронтов отдельных N-волн
## («репение»): тонкой структуры модель не даёт (Ribner & Roy при разрешении 3 м — частоты до ~200 Гц; турбулентность не
## учтена), а слушатели оценили физический гром (Saksela) ниже сигнального (Fineberg, Walters, Reiss 2022, AES 152:
## 5,0 / 6,15 из 10, запись — 8,17).
##  * Раскат: физическая сборка (8 кГц) делится кроссоверами Линквица — Райли 4-го порядка на октавы 16 Гц … 2 кГц;
##    огибающая каждой — квадрат, сглаженный в обе стороны (τ = 0,3 с — на слух: при 20 мс оставалось «репение»);
##    звучит белый шум той же полосы с этой огибающей; поправка полос — энергия полосы выхода (тот же фильтр) = энергии
##    полосы физики. Сохраняются задержка, длительность, спектр и его сдвиг с расстоянием, громкость.
##  * Удар (23.11, по образцу пользователя — Pixabay «thunder clap 521194», расстояние неизвестно; вместо прежнего
##    «треска» — одной N-волны): широкополосный всплеск шума на каждый удар вспышки — октавы 16 Гц … 4 кГц равной
##    силы (у образца в первые 0,3 с — ровно 31–4000 Гц, ±6 дБ), нарастание 40 мс, спад от 8 дБ/с (31 Гц) до 34 дБ/с
##    (4 кГц; линейно по октавам), длина 2 с; уровень — clap_db над раскатом в 1–3 с после первой волны (у образца
##    +10,5 дБ); воздух — ISO 9613-1 по октаве на ближайшем расстоянии до канала. Повторные удары вспышки
##    (stroke_times) — копии физики раската и всплески со сдвигом. Форма и уровень — по одной записи (допущение).
const TEX_XO := [22.4, 44.7, 89.4, 178.9, 357.8, 715.5, 1431.0, 2862.0]
const TEX_TAU := 0.3
const RUMBLE_RATE := 8000
const OUT_RATE := 16000
static var _nz_bands := []                 ## белый шум по октавам (20 с, 8 кГц) — один раз (в _ready, в фоне)
static var _nz_pow := []


static func compose(ch: PackedVector3Array, lst: Vector3, prm: Dictionary) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var pr := prm.duplicate()
	pr["rate"] = RUMBLE_RATE
	var ph := render(ch, lst, pr)
	if ph.is_empty():
		return {}
	var ts: PackedFloat32Array
	if prm.has("strokes"):
		ts = prm["strokes"]
	else:
		var srng := RandomNumberGenerator.new()
		srng.seed = int(prm.get("seed", 1)) + 1
		ts = stroke_times(srng)
	# повторные удары: копии физики со сдвигом (повторные на 3 дБ слабее)
	var x1: PackedFloat32Array = ph["pcm"]
	var xs := PackedFloat32Array()
	xs.resize(x1.size() + int(ts[ts.size() - 1] * RUMBLE_RATE) + 1)
	for k in ts.size():
		var a := 1.0 if k == 0 else sqrt(0.5)
		var o := int(ts[k] * RUMBLE_RATE)
		for j in x1.size():
			xs[o + j] += a * x1[j]
	var tx := texture(xs, float(RUMBLE_RATE), int(prm.get("seed", 1)))
	var rum: PackedFloat32Array = tx["pcm"]
	var up := OUT_RATE / RUMBLE_RATE
	var clap_n := int(CLAP_LEN * OUT_RATE)
	var n := maxi(rum.size() * up, int(ts[ts.size() - 1] * OUT_RATE) + clap_n)
	var out := PackedFloat32Array()
	out.resize(n)
	for i in rum.size() * up:
		var t := float(i) / float(up)
		var i0 := mini(int(t), rum.size() - 1)
		var i1 := mini(i0 + 1, rum.size() - 1)
		out[i] = lerpf(rum[i0], rum[i1], t - float(i0))
	# уровень раската в 1–3 с после первой волны (короче — весь)
	var a0 := OUT_RATE
	var a1 := mini(3 * OUT_RATE, rum.size() * up)
	if a1 - a0 < OUT_RATE / 2:
		a0 = 0
		a1 = rum.size() * up
	var lr := 0.0
	for i in range(a0, a1):
		lr += out[i] * out[i]
	lr = sqrt(lr / maxf(a1 - a0, 1))
	var rng := RandomNumberGenerator.new()
	rng.seed = int(prm.get("seed", 1)) + 2
	var env := clap_env(float(ph["r_min"]), prm["air"])
	var cl_pk := 0.0
	for k in ts.size():
		var cp := clap(env, rng)
		var e3 := 0.0
		for j in mini(int(0.3 * OUT_RATE), cp.size()):
			e3 += cp[j] * cp[j]
		var g := lr * pow(10.0, float(prm.get("clap_db", 11.0)) / 20.0) / maxf(sqrt(e3 / (0.3 * OUT_RATE)), 1e-12)
		g *= 1.0 if k == 0 else sqrt(0.5)
		var o := int(ts[k] * OUT_RATE)
		for j in cp.size():
			if o + j < n:
				out[o + j] += g * cp[j]
				cl_pk = maxf(cl_pk, absf(g * cp[j]))
	var pk := 0.0
	var e2 := 0.0
	for v in out:
		pk = maxf(pk, absf(v))
		e2 += v * v
	var res := ph.duplicate()
	res["pcm"] = out
	res["rate"] = OUT_RATE
	res["dur"] = float(n) / OUT_RATE
	res["peak_pa"] = pk
	res["peak_db"] = 20.0 * log(maxf(pk, 1e-12) / P_REF) / log(10.0)
	res["sel_db"] = 10.0 * log(maxf(e2 / OUT_RATE, 1e-30) / (P_REF * P_REF)) / log(10.0)
	res["phys_peak_db"] = float(ph["peak_db"])
	res["texture"] = {"band_err_db": tx["band_err_db"], "kurt_phys": tx["kurt_phys"], "kurt_out": tx["kurt_out"],
		"kurt_band": tx["kurt_band"]}
	res["clap"] = {"strokes": ts.size(), "times": ts, "rumble_db": 20.0 * log(maxf(lr, 1e-12) / P_REF) / log(10.0),
		"peak_db": 20.0 * log(maxf(cl_pk, 1e-12) / P_REF) / log(10.0), "r": float(ph["r_min"])}
	res["render_s"] = float(Time.get_ticks_usec() - t0) / 1e6
	return res


## Раскат: шум по октавам с огибающей физики (см. выше).
static func texture(x: PackedFloat32Array, rate: float, seed_v: int) -> Dictionary:
	_noise_init(rate)
	var n := x.size()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var pb := _split(x, rate)
	var nb := pb.size()
	var k := 1.0 - exp(-1.0 / (TEX_TAU * rate))
	var bands := []
	for b in nb:
		var p: PackedFloat32Array = pb[b]
		var e := PackedFloat32Array()
		e.resize(n)
		var acc := 0.0
		for i in n:
			acc += k * (p[i] * p[i] - acc)
			e[i] = acc
		acc = 0.0
		for i in range(n - 1, -1, -1):
			acc += k * (e[i] - acc)
			e[i] = acc
		var src: PackedFloat32Array = _nz_bands[b]
		var off := rng.randi_range(0, maxi(src.size() - n - 1, 0))
		var y := PackedFloat32Array()
		y.resize(n)
		var pw := float(_nz_pow[b])
		for i in n:
			y[i] = src[(off + i) % src.size()] * sqrt(maxf(e[i], 0.0) / pw)
		bands.append(y)
	# поправка полос: энергия полосы выхода (тот же фильтр) = энергии полосы физики, 3 прохода (полосы перекрываются)
	var out := PackedFloat32Array()
	var ob := []
	for it in 3:
		out = _sum(bands, n)
		ob = _split(out, rate)
		for b in nb:
			var g := sqrt(_energy(pb[b]) / maxf(_energy(ob[b]), 1e-30))
			var y: PackedFloat32Array = bands[b]
			for i in n:
				y[i] *= g
			bands[b] = y
	out = _sum(bands, n)
	ob = _split(out, rate)
	# сверка — по полосам не тише 20 дБ от самой громкой: в слабых полосах выход — просачивание соседних полос
	# (Линквиц — Райли 24 дБ/окт), их энергия к звуку не прибавляет
	var e_max := 0.0
	for b in nb:
		e_max = maxf(e_max, _energy(pb[b]))
	var err := []
	var kb := -1
	for b in nb:
		var ep := _energy(pb[b])
		if ep >= e_max * 0.01:
			err.append(10.0 * log(maxf(_energy(ob[b]), 1e-30) / maxf(ep, 1e-30)) / log(10.0))
			if float(TEX_XO[mini(b, TEX_XO.size() - 1)]) >= 357.8:          # полоса 250 Гц и выше
				kb = b
		else:
			err.append(NAN)
	return {"pcm": out, "band_err_db": err, "kurt_band": kb, "kurt_phys": _kurt(pb[kb]) if kb >= 0 else NAN,
		"kurt_out": _kurt(ob[kb]) if kb >= 0 else NAN}


static func _noise_init(rate: float) -> void:
	if not _nz_bands.is_empty():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 1857
	var w := PackedFloat32Array()
	w.resize(int(20.0 * rate))
	for i in w.size():
		w[i] = rng.randfn(0.0, 1.0)
	var bs := _split(w, rate)
	# 23.11: шум каждой полосы — ещё раз через её же фильтр (ФВЧ и ФНЧ Линквица — Райли краёв): меньше просачивания в
	# соседние полосы (поправка энергии полосы 125 Гц у громкой 63 Гц — 3,3 → ~1–2 дБ по пересчёту на Python)
	for b in bs.size():
		var y: PackedFloat32Array = bs[b]
		if b > 0:
			y = _bq(_bq(y, float(TEX_XO[b - 1]), rate, true), float(TEX_XO[b - 1]), rate, true)
		if b < TEX_XO.size():
			y = _bq(_bq(y, float(TEX_XO[b]), rate, false), float(TEX_XO[b]), rate, false)
		bs[b] = y
	var pw := []
	for b in bs:
		pw.append(_energy(b) / float(w.size()))
	_nz_pow = pw
	_nz_bands = bs


## Октавы кроссоверами Линквица — Райли 4-го порядка (два баттерворта 2-го порядка подряд), каскадом снизу.
static func _split(x: PackedFloat32Array, rate: float) -> Array:
	var out := []
	var rest := x
	for fc in TEX_XO:
		out.append(_bq(_bq(rest, float(fc), rate, false), float(fc), rate, false))
		rest = _bq(_bq(rest, float(fc), rate, true), float(fc), rate, true)
	out.append(rest)
	return out


## Баттерворт 2-го порядка (RBJ, Q 1/√2): ФНЧ или ФВЧ.
static func _bq(x: PackedFloat32Array, f: float, rate: float, hp: bool) -> PackedFloat32Array:
	var w0 := TAU * f / rate
	var al := sin(w0) / (2.0 * 0.70710678)
	var cw := cos(w0)
	var a0 := 1.0 + al
	var b0 := ((1.0 + cw) * 0.5 if hp else (1.0 - cw) * 0.5) / a0
	var b1 := (-(1.0 + cw) if hp else (1.0 - cw)) / a0
	var b2 := b0
	var a1 := -2.0 * cw / a0
	var a2 := (1.0 - al) / a0
	var y := PackedFloat32Array()
	y.resize(x.size())
	var x1 := 0.0
	var x2 := 0.0
	var y1 := 0.0
	var y2 := 0.0
	for i in x.size():
		var v := b0 * x[i] + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
		x2 = x1
		x1 = x[i]
		y2 = y1
		y1 = v
		y[i] = v
	return y


static func _sum(bands: Array, n: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n)
	for y in bands:
		for i in n:
			out[i] += (y as PackedFloat32Array)[i]
	return out


static func _energy(y: PackedFloat32Array) -> float:
	var e := 0.0
	for v in y:
		e += v * v
	return e


## Эксцесс (у шума 3; у редких щелчков — десятки).
static func _kurt(y: PackedFloat32Array) -> float:
	var m2 := 0.0
	var m4 := 0.0
	for v in y:
		var q := v * v
		m2 += q
		m4 += q * q
	m2 /= maxf(y.size(), 1)
	m4 /= maxf(y.size(), 1)
	return m4 / maxf(m2 * m2, 1e-30)


## Удар: огибающая каждой октавы (16 Гц … 4 кГц, полосы _split при OUT_RATE) с воздухом на r — см. compose.
const CLAP_LEN := 2.0
const CLAP_FC := [16.0, 31.5, 63.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0]
static var _cl_bands := []                 ## белый шум по октавам (6 с, OUT_RATE), каждая полоса — RMS 1
static func clap_env(r: float, air: Array) -> Array:
	var n := int(CLAP_LEN * OUT_RATE)
	var out := []
	for b in CLAP_FC.size():
		var f := float(CLAP_FC[b])
		var dec := 8.0 + 26.0 * minf(1.0, log(maxf(f, 31.5) / 31.5) / log(2.0) / 7.0)
		var att := pow(10.0, -_air_at(air, f) * r / 20.0)
		var e := PackedFloat32Array()
		e.resize(n)
		for i in n:
			var t := float(i) / OUT_RATE
			var fade := clampf((CLAP_LEN - t) / 0.3, 0.0, 1.0)
			e[i] = att * minf(t / 0.04, 1.0) * pow(10.0, -maxf(t - 0.04, 0.0) * dec / 20.0) * fade
		out.append(e)
	return out


static func clap(env: Array, rng: RandomNumberGenerator) -> PackedFloat32Array:
	if _cl_bands.is_empty():
		var nr := RandomNumberGenerator.new()
		nr.seed = 2311
		var w := PackedFloat32Array()
		w.resize(6 * OUT_RATE)
		for i in w.size():
			w[i] = nr.randfn(0.0, 1.0)
		var bs := _split(w, float(OUT_RATE))
		for b in bs.size():
			var y: PackedFloat32Array = bs[b]
			var g := 1.0 / sqrt(maxf(_energy(y) / float(y.size()), 1e-30))
			for i in y.size():
				y[i] *= g
			bs[b] = y
		_cl_bands = bs
	var n := (env[0] as PackedFloat32Array).size()
	var y := PackedFloat32Array()
	y.resize(n)
	for b in env.size():
		var src: PackedFloat32Array = _cl_bands[b]
		var e: PackedFloat32Array = env[b]
		var off := rng.randi_range(0, src.size() - n - 1)
		for i in n:
			y[i] += src[off + i] * e[i]
	return y


static func _air_at(air: Array, f: float) -> float:
	var best := 0.0
	var bd := INF
	for e in air:
		var d := absf(log(float(e[0]) / f))
		if d < bd:
			bd = d
			best = float(e[1])
	return best
