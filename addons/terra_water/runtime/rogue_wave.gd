@tool
class_name RogueWave
extends Node
## Волна-убийца: пакет из 2-3 гребней (H 18-30 м, крутизна ~1/8) рождается в 2-3 км по ходу волн и идёт
## к кораблю с групповой скоростью; высота растёт к расчётной точке встречи (фокусировка, как Драупнер),
## после - пакет гаснет. Формула - в Ocean (CPU) и rogue.gdshaderinc (GPU), поэтому корабль, груз и
## картинка видят одну и ту же волну.
## Предупреждения: радар засекает с 6 км, вахтенный докладывает пеленг и время; у точки встречи гребень
## рушится - пена (шейдер) и выбросы брызг вдоль гребня. Авто: в шторм (>= 9 баллов) раз в 8-15 мин.
## Terra (WT10, перенос Mariner scripts/ocean/rogue_wave.gd): служебный ребёнок TerraOcean; точка встречи - цель
## target (судно, игрок; RigidBody3D - с упреждением по скорости) или камера; предупреждения - по-русски (сторона -
## относительно взгляда цели); брызги срыва гребня - TerraSpray (spray.crest_spray). Авто - выкл по умолчанию
## (в Mariner - вкл в шторм): включает игра / панель «Вода».

signal warning(text: String)

var ocean: TerraOcean
## Цель (точка встречи): судно, игрок; пусто - камера.
var target: Node3D = null
var spray = null                 ## TerraSpray - брызги срыва гребня
var auto := false
## Ныряющий гребень (запись W13/W14: язык-труба, частицы, удар W15) - выкл (правка 30.10): в открытом море волна
## ломается обливным обрушением - гребень наклоняется вперёд, пена осыпается по фронту (ocean.rogue_lean/_spill);
## труба - прибойная волна у берега (этап 2). Оставлено для проверки механизма записи.
var plunge := false

## Виды волны-убийцы (по записям и наблюдениям; правка 30.10): один пакет поверх моря, разные огибающая и фаза.
##   WALL    - стена воды: длинный фронт (ширина как задана), 1-2 гребня, крутой наклонённый гребень;
##   HOLE    - «дыра в море»: в точке встречи - глубокая впадина (фаза пакета сдвинута на пол-волны), за ней
##             через пол-периода гребень-стена: судно сначала проваливается, потом получает удар;
##   SISTERS - «три сестры»: длинный пакет (2.2 длины волны) - подряд три гребня почти одной высоты (0.9-1-0.9),
##             судно не успевает выровняться между ними;
##   PYRAMID - пирамида (Драупнер, толчея при пересечении систем волн): короткий по фронту и по ходу одиночный пик,
##             растёт и гаснет быстро (рост/спад у фокуса втрое короче).
enum Kind { WALL, HOLE, SISTERS, PYRAMID }
const KIND_KEYS := ["a wall of water", "a deep trough ahead of the crest", "three crests in a row", "a steep peak (crossing seas)"]
const KIND_WEIGHTS := [0.4, 0.2, 0.25, 0.15]   ## авто: доли видов
const KIND_RU := ["стена воды", "глубокая впадина перед гребнем", "три гребня подряд", "крутой пик (толчея)"]
const SIDE_RU := {"dead ahead": "прямо по курсу", "on the starboard bow": "справа по носу", "on the port bow": "слева по носу",
	"abeam to starboard": "справа по траверзу", "abeam to port": "слева по траверзу",
	"on the starboard quarter": "справа за кормой", "on the port quarter": "слева за кормой", "from astern": "с кормы"}
var kind := Kind.WALL


## Параметры вида: (сигма вдоль хода в длинах волны, ширина фронта: доля заданной или в длинах волны (< 0),
## сдвиг фазы в точке встречи, длина роста/спада у фокуса).
static func kind_shape(k: int) -> Vector4:
	match k:
		Kind.HOLE:
			return Vector4(1.1, 1.0, PI, 1.0)
		Kind.SISTERS:
			return Vector4(2.2, 1.0, 0.0, 1.0)
		Kind.PYRAMID:
			return Vector4(0.7, -0.8, 0.0, 0.35)
	return Vector4(1.1, 1.0, 0.0, 1.0)



func _init() -> void:
	if ocean == null:
		ocean = TerraOcean.current()  # WT10: созданный вне моря (тесты, игра) - море сцены

func _pick_kind() -> int:
	var r := _rng.randf()
	for i in KIND_WEIGHTS.size():
		r -= float(KIND_WEIGHTS[i])
		if r <= 0.0:
			return i
	return Kind.WALL
var active := false
var height := 24.0
var detected := false
var eta := INF
var range_m := INF
var bearing_rel := 0.0           ## пеленг на центр пакета относительно носа, градусы

var _auto_t := 600.0
var _said := {}
var _spray_t := 0.0
var _rng := RandomNumberGenerator.new()


## Точка встречи сейчас (xz сцены): цель или камера.
func _target_pos() -> Vector2:
	var n: Node3D = target if target != null and is_instance_valid(target) and target.is_inside_tree() else ocean.camera()
	return Vector2(n.global_position.x, n.global_position.z) if n != null else Vector2.ZERO


func _target_vel() -> Vector2:
	if target is RigidBody3D and is_instance_valid(target):
		var v := (target as RigidBody3D).linear_velocity
		return Vector2(v.x, v.z)
	return Vector2.ZERO


## Курс цели (взгляд камеры), ° от севера (-Z) по часовой.
func _target_heading() -> float:
	var n: Node3D = target if target != null and is_instance_valid(target) and target.is_inside_tree() else ocean.camera()
	if n == null:
		return 0.0
	var f := -n.global_transform.basis.z
	return rad_to_deg(atan2(f.x, -f.z))


## WT9: плавающее начало - пакет волны переносит TerraOcean (rogue_origin, rogue_focus).
func _ready() -> void:
	_rng.randomize()
	_auto_t = _rng.randf_range(480.0, 900.0)


## Запустить волну высотой h (м), идущую «с пеленга» from_bearing (NAN - по ветру со случайным отклонением).
## length - длина пакета вдоль хода (сигма огибающей, м; 0 - по виду), width - ширина фронта (м; у пирамиды - не
## шире 0.8 длины волны), wave_kind - вид (Kind; -1 - случайный по KIND_WEIGHTS).
func spawn(h := 24.0, from_bearing := NAN, meet_in := 200.0, length := 0.0, width := 650.0, wave_kind := -1) -> void:
	if ocean == null:
		return
	height = h
	kind = wave_kind if wave_kind >= 0 else _pick_kind()
	var shape := kind_shape(kind)
	var dir: Vector2
	if is_nan(from_bearing):
		dir = ocean.wind_dir.rotated(deg_to_rad(_rng.randf_range(-20.0, 20.0))).normalized()
	else:
		var to := deg_to_rad(from_bearing + 180.0)
		dir = Vector2(sin(to), -cos(to))
	var lam := 8.0 * h
	var k := TAU / lam
	var w := sqrt(9.81 * k)
	var cg := w / (2.0 * k)
	var sp := _target_pos()
	var sv := _target_vel()
	var focus := sp + sv * meet_in
	ocean.rogue_dir = dir
	ocean.rogue_k = k
	ocean.rogue_omega = w
	ocean.rogue_cg = cg
	ocean.rogue_amp_max = h * 0.5
	ocean.rogue_focus = focus
	ocean.rogue_t0 = ocean.time
	ocean.rogue_origin = focus - dir * cg * meet_in
	# фаза: гребень 0 в точке встречи в момент фокусировки (у «дыры» - впадина: сдвиг на пол-волны)
	ocean.rogue_phase = PI * 0.5 + shape.z - k * dir.dot(focus) + w * (ocean.time + meet_in)
	ocean.rogue_sigma_l = length if length > 0.0 else lam * shape.x
	ocean.rogue_sigma_c = width * shape.y if shape.y > 0.0 else minf(width, lam * -shape.y)
	ocean.rogue_focus_len = shape.w
	ocean.rogue_q = 0.9
	ocean.rogue_active = true
	# W13-W15: гребень, проходящий точку встречи в момент фокусировки, заворачивается; запись ставится так, чтобы
	# язык упал и всплеск (IMPACT_REC записи, всплеск впереди гребня на IMPACT_AHEAD длины волны) пришёлся на
	# точку встречи - на судно (W15: удар о борт)
	var cs := ocean.rogue_curl_time_scale() if plunge else 0.0
	ocean.rogue_curl_on = cs > 0.0
	if cs > 0.0:
		ocean.rogue_curl_n = 0.0
		ocean.rogue_curl_t0 = curl_start(ocean.time + meet_in, lam, sqrt(9.81 * k) / k, cs)
	active = true
	detected = false
	_said.clear()


const IMPACT_REC := 1.3      ## с записи W13/W14: язык упал, всплеск (bake_crest_splash.py: падение ~1.2-1.6 с)
const IMPACT_AHEAD := 0.2    ## доля длины волны: всплеск впереди гребня (запись W14)


## W13-W15: начало записи заворачивания на линии центра - всплеск в точке встречи: гребень 0 проходит её в
## t_meet, всплеск на IMPACT_AHEAD длины волны впереди гребня - раньше на это / c.
static func curl_start(t_meet: float, lam: float, c: float, cs: float) -> float:
	return t_meet - IMPACT_AHEAD * lam / maxf(c, 0.1) - IMPACT_REC / maxf(cs, 1e-3)


func _physics_process(delta: float) -> void:
	if ocean == null or ocean.paused or ocean.camera() == null:
		return
	if not active:
		eta = INF
		range_m = INF
		if auto and ocean.current_beaufort() >= 9.0:
			_auto_t -= delta
			if _auto_t <= 0.0:
				spawn(_rng.randf_range(20.0, 30.0))
				_auto_t = _rng.randf_range(480.0, 900.0)
		return
	var t := ocean.time
	var c := ocean.rogue_center(t)
	var sp := _target_pos()
	var dir := ocean.rogue_dir
	var along := (sp - c).dot(dir)                 # > 0 - волна ещё не дошла
	var sv := _target_vel()
	var closing := ocean.rogue_cg - sv.dot(dir)
	eta = along / maxf(closing, 0.5) if along > 0.0 else 0.0
	range_m = sp.distance_to(c)
	var to_c := c - sp
	var brg := rad_to_deg(atan2(to_c.x, -to_c.y))
	bearing_rel = wrapf(brg - _target_heading(), -180.0, 180.0)
	if not detected and range_m < 6000.0:
		detected = true
	var side := _side_name(bearing_rel)
	if detected and not _said.has("first") and along > 0.0:
		_said["first"] = true
		for mark in [90, 45, 20]:
			if eta < mark + 5:
				_said[mark] = true
		warning.emit("Волна-убийца %s, высота ~%d м, через %d с - %s." % [side, int(height), int(eta), KIND_RU[kind]])
	for mark in [90, 45, 20]:
		if along > 0.0 and eta < mark and not _said.has(mark):
			_said[mark] = true
			warning.emit("Волна %s: %d с!" % [side, mark])
	# обрушение гребня у точки встречи: выбросы брызг вдоль гребня рядом с кораблём
	var gain := ocean.rogue_gain(t)
	# W14: когда гребень заворачивается (язык W13 и частицы CrestSplash), прежние выбросы «дыма» над гребнем не нужны
	var curl_on: bool = ocean.rogue_curl_on and t >= ocean.rogue_curl_t0 and CrestSplash.record().get("ok", false)
	if spray != null and gain > 0.75 and absf(along) < 600.0 and not curl_on:
		_spray_t -= delta
		if _spray_t <= 0.0:
			_spray_t = 0.12
			var k := ocean.rogue_k
			# гребень: k*s - w*t + phi = pi/2 + 2*pi*n, ближайший к центру пакета
			var s_c := c.dot(dir)
			var s0 := (PI * 0.5 + ocean.rogue_omega * t - ocean.rogue_phase) / k
			var n: float = roundf((s_c - s0) / (TAU / k))
			var s_crest: float = s0 + n * TAU / k
			var perp := Vector2(-dir.y, dir.x)
			var lateral := (sp - c).dot(perp) + _rng.randf_range(-260.0, 260.0)
			var p2: Vector2 = dir * s_crest + perp * (c.dot(perp) + lateral)
			var hy := ocean.get_height(p2.x, p2.y)
			# свои брызги срыва гребня (не StormFX.burst - тот для удара носа: вершина ~50 м и пыль 9 с давали
			# «стену дыма» над горизонтом, баги 24.10)
			spray.crest_spray(Vector3(p2.x, hy - 0.5, p2.y), dir, ocean.rogue_omega / maxf(k, 1e-4), height * gain)
	if along < -3000.0:
		active = false
		ocean.rogue_active = false
		ocean.rogue_curl_on = false


static func _side_name(rel: float) -> String:
	var a := absf(rel)
	var sb := rel > 0.0
	var key := "from astern"
	if a < 20.0:
		key = "dead ahead"
	elif a < 70.0:
		key = "on the starboard bow" if sb else "on the port bow"
	elif a < 110.0:
		key = "abeam to starboard" if sb else "abeam to port"
	elif a < 160.0:
		key = "on the starboard quarter" if sb else "on the port quarter"
	return SIDE_RU.get(key, key)
