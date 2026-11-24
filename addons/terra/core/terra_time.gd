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
	var run := not Engine.is_editor_hint() or not editor_still or f - _run_frame <= 1
	if run:
		_t = fmod(_t + dt, ROLLOVER)
	if _t != _sent:
		_sent = _t
		RenderingServer.global_shader_parameter_set(NAME, _t)
