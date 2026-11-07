class_name TerraFlyCamera
extends Camera3D
## TS1: свободная камера для проверки мира с земли, воды и воздуха.
## ПКМ — взгляд мышью; WASD — вперёд/вбок, Q/E (или C/Space) — вниз/вверх; колесо — скорость ×/÷1.5;
## 1..5 — скорость: пешком 1.5, машина 20, вертолёт 80, самолёт 300, реактивный 3000 м/с;
## F — автопилот (прямо по курсу с текущей скоростью, для полёта на сотни км); G — держать высоту над землёй.

@export var speed := 20.0
@export var mouse_sens := 0.0025
var autopilot := false
var follow_ground := false
var ground_clearance := 50.0
var height_provider: Callable          ## (local_x, local_z) -> float (NaN — нет данных)

var _yaw := 0.0
var _pitch := 0.0


func _ready() -> void:
	_yaw = rotation.y
	_pitch = rotation.x


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if mb.pressed else Input.MOUSE_MODE_VISIBLE
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			speed *= 1.5
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			speed /= 1.5
	elif e is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mm := e as InputEventMouseMotion
		_yaw -= mm.relative.x * mouse_sens
		_pitch = clampf(_pitch - mm.relative.y * mouse_sens, -1.5, 1.5)
	elif e is InputEventKey and e.pressed and not e.echo:
		match (e as InputEventKey).keycode:
			KEY_1: speed = 1.5
			KEY_2: speed = 20.0
			KEY_3: speed = 80.0
			KEY_4: speed = 300.0
			KEY_5: speed = 3000.0
			KEY_F: autopilot = not autopilot
			KEY_G:
				follow_ground = not follow_ground
				if follow_ground and height_provider.is_valid():
					var h: float = height_provider.call(global_position.x, global_position.z)
					if not is_nan(h):
						ground_clearance = maxf(2.0, global_position.y - h)


func _process(delta: float) -> void:
	rotation = Vector3(_pitch, _yaw, 0.0)
	var dir := Vector3.ZERO
	var b := global_transform.basis
	if Input.is_key_pressed(KEY_W): dir -= b.z
	if Input.is_key_pressed(KEY_S): dir += b.z
	if Input.is_key_pressed(KEY_A): dir -= b.x
	if Input.is_key_pressed(KEY_D): dir += b.x
	if Input.is_key_pressed(KEY_E) or Input.is_key_pressed(KEY_SPACE): dir += Vector3.UP
	if Input.is_key_pressed(KEY_Q) or Input.is_key_pressed(KEY_C): dir -= Vector3.UP
	if autopilot:
		dir = -b.z
		dir.y = 0.0
	var k := 4.0 if Input.is_key_pressed(KEY_SHIFT) else 1.0
	if dir != Vector3.ZERO:
		global_position += dir.normalized() * speed * k * delta
	if height_provider.is_valid():
		var h: float = height_provider.call(global_position.x, global_position.z)
		if not is_nan(h):
			if follow_ground:
				global_position.y = lerpf(global_position.y, h + ground_clearance, minf(1.0, delta * 4.0))
			# ближняя плоскость по высоте над землёй: точность глубины и с земли, и с 60 км
			near = clampf((global_position.y - h) * 0.002, 0.05, 50.0)
