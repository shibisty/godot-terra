@tool
class_name TerraTime
extends RefCounted
## 24.11: время ветра растений и ряби дождя — глобальная униформа шейдеров `terra_time` вместо TIME.
## Шейдер с TIME заставляет редактор перерисовывать вид каждый кадр, даже когда сцена стоит (замер стенда:
## 60 кадр/с в простое, видеокарта ноутбука грелась). Значение — секунды реального времени со сбросом на 3600,
## как TIME у Godot по умолчанию (rendering/limits/time/time_rollover_secs).
## Ведут его узлы Terra из _process (рендерер рельефа, растения, лес, трава): tick() идемпотентен в пределах кадра.
## В редакторе при editor_still («Простой вид») время стоит — вид не перерисовывается сам; идёт, пока кто-то
## просит (run_now(): дождь на рельефе — рябь на лужах). В игре идёт всегда.

const NAME := &"terra_time"
const ROLLOVER := 3600.0

static var editor_still := false
## 26.11: время стоит (замеры: ветер остановлен, узоры по кадрам не меняются)
static var freeze := false
## 26.11: шаг времени на кадр, с (0 — по часам): съёмка роликов по кадрам (--fixed-fps) — ветер идёт со скоростью ролика
static var fixed_dt := 0.0
## 26.11: гасить трепет листьев при низкой частоте кадров (выкл — замеры «как было»)
static var flutter_auto := true
## 27.11: наибольший шаг времени ветра на кадр, с (0 — без предела). Замер flick2_bench: мерцание света и теней на
## кронах — это ход листвы за кадр при 4–5 кадрах/с (кроны 2.0–2.5 из 255, время стоит — 1.2–1.4; вспышек 500–2600
## против 0–2; лес в лучах, зонды, тени лучами — без разницы). При кадре длиннее предела ветер идёт медленнее
## (за кадр растение сдвигается не больше, чем при 12 кадрах/с): рывков нет. При 12 кадрах/с и выше — как было.
static var max_step := 1.0 / 12.0
const FLUTTER := &"terra_flutter_k"
static var _dt_s := 0.0
static var _fk_sent := -1.0
static var _frame := -1
static var _run_frame := -10
static var _last_us := 0
static var _t := 0.0
static var _sent := -1.0
static var _registered := false


## Глобальная униформа должна быть объявлена (project.godot [shader_globals]); если нет — добавить
## (в редакторе — и в настройки проекта, чтобы попала в игру).
static func ensure_global() -> void:
	if _registered:
		return
	_registered = true
	if not (FLUTTER in RenderingServer.global_shader_parameter_get_list()):
		RenderingServer.global_shader_parameter_add(FLUTTER, RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 1.0)
	if NAME in RenderingServer.global_shader_parameter_get_list():
		return
	RenderingServer.global_shader_parameter_add(NAME, RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 0.0)
	if Engine.is_editor_hint() and not ProjectSettings.has_setting("shader_globals/terra_time"):
		ProjectSettings.set_setting("shader_globals/terra_time", {"type": "float", "value": 0.0})
		ProjectSettings.save()


## Время должно идти в этом кадре (в редакторе со «Простым видом»): дождь, предпросмотр движения.
static func run_now() -> void:
	_run_frame = Engine.get_process_frames()


static func tick() -> void:
	var f := Engine.get_process_frames()
	if f == _frame:
		return
	_frame = f
	ensure_global()
	var now := Time.get_ticks_usec()
	var dt := 0.0 if _last_us == 0 else clampf((now - _last_us) / 1e6, 0.0, 0.25)
	_last_us = now
	if fixed_dt > 0.0:
		dt = fixed_dt
	# 26.11: трепет листьев гаснет при низкой частоте кадров (terra_flutter_k, terra_plant.gdshaderinc): самый быстрый
	# трепет — 10 рад/с (период 0.63 с); полный при ≥ 12 кадрах на период (19 кадр/с), ноль при ≤ 4 (6.4 кадр/с).
	if dt > 0.0:
		_dt_s = dt if _dt_s <= 0.0 else lerpf(_dt_s, dt, 0.1)
		var fk := 1.0 if not flutter_auto else smoothstep(4.0, 12.0, 0.628 / _dt_s)
		if absf(fk - _fk_sent) > 0.02:
			_fk_sent = fk
			if FLUTTER in RenderingServer.global_shader_parameter_get_list():
				RenderingServer.global_shader_parameter_set(FLUTTER, fk)
	var run := (not Engine.is_editor_hint() or not editor_still or f - _run_frame <= 1) and not freeze
	if run:
		_t = fmod(_t + (minf(dt, max_step) if max_step > 0.0 and fixed_dt <= 0.0 else dt), ROLLOVER)
	if _t != _sent:
		_sent = _t
		RenderingServer.global_shader_parameter_set(NAME, _t)
