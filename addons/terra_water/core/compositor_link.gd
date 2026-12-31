@tool
class_name TerraCompositorLink
extends RefCounted
## Эффект воды (CompositorEffect) в компоновщике кадра: камеры, если он у неё есть; иначе - окружения
## (WorldEnvironment); иначе - свой у камеры. GR2 (07.11): свой компоновщик камеры ЗАМЕНЯЕТ компоновщик окружения
## целиком, поэтому свой ставится только когда другого нет и уступает место, как только окружение появилось. Свой
## помечен OWN: подводный вид и взвесь делят его. Смена камеры - перенос.

const OWN := &"terra_water_compositor"

var effect: CompositorEffect
var first := false                 ## вставить перед остальными эффектами (взвесь над водой - до подводного вида)
var _cam: Camera3D = null
var _comp: Compositor = null
var _recheck := 0


func _init(e: CompositorEffect, at_front := false) -> void:
	effect = e
	first = at_front


static func env_compositor(cam: Camera3D) -> Compositor:
	if cam == null or not cam.is_inside_tree():
		return null
	for we in cam.get_tree().root.find_children("*", "WorldEnvironment", true, false):
		if (we as WorldEnvironment).compositor != null and (we as Node).is_inside_tree():
			return (we as WorldEnvironment).compositor
	return null


static func _is_own(c: Compositor) -> bool:
	return c != null and c.has_meta(OWN)


func attach(cam: Camera3D) -> void:
	if cam == _cam and _comp != null:
		if cam.compositor == null and not _is_own(_comp):
			return                               # эффект у окружения
		if cam.compositor == _comp:
			_recheck += 1                        # свой у камеры: раз в 2 с проверить, не появилось ли окружение
			if not _is_own(_comp) or _recheck % 120 != 0 or env_compositor(cam) == null:
				return
	detach()
	_cam = cam
	if cam.compositor != null and not _is_own(cam.compositor):
		_comp = cam.compositor
	else:
		var ec := env_compositor(cam)
		if ec != null:
			_comp = ec
		elif cam.compositor != null:
			_comp = cam.compositor
		else:
			_comp = Compositor.new()
			_comp.set_meta(OWN, true)
			cam.compositor = _comp
	var arr := _comp.compositor_effects
	if not arr.has(effect):
		if first:
			arr.insert(0, effect)
		else:
			arr.append(effect)
		_comp.compositor_effects = arr


func detach() -> void:
	if _comp != null:
		var arr := _comp.compositor_effects
		if arr.has(effect):
			arr.erase(effect)
			_comp.compositor_effects = arr
		if _is_own(_comp) and is_instance_valid(_cam) and _cam.compositor == _comp and arr.is_empty():
			_cam.compositor = null
	_comp = null
	_cam = null
