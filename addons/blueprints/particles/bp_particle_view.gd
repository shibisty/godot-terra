@tool
class_name BpParticleView
extends SubViewportContainer
## Окно просмотра частиц: свой мир 3D, орбитальная камера, окружение (фон, свечение, ACES, экспозиция), мир частиц
## и его рендер. Шаг симуляции - 1/60 с (× скорость, не больше 1/60), до 4 шагов за кадр, как в веб-редакторе
## (particles-sytem/src/main.ts).
##
## Камера: левая кнопка - вращение, правая / средняя или Shift - сдвиг цели, колесо - расстояние
## (как `OrbitCamera.attach` веба).

signal stepped

var world: BpParticleWorld
var renderer: BpParticleRenderer
var camera: Camera3D
var viewport: SubViewport
var environment: Environment
var project: Dictionary = {}
var playing := true
var speed := 1.0
## Семя случайных чисел мира (null - случайно).
var seed: Variant = null

var yaw := 0.6
var pitch := 0.35
var dist := 6.0
var target := Vector3(0, 1, 0)

var _acc := 0.0
var _final: ShaderMaterial
var _drag := ""
var _last := Vector2.ZERO


func _init(registry: BpRegistry = null) -> void:
	stretch = true
	world = BpParticleWorld.new(registry)
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.size = Vector2i(640, 400)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.msaa_3d = Viewport.MSAA_DISABLED if OS.has_environment("BP_NO_MSAA") else Viewport.MSAA_2X
	# HDR: сцена остаётся линейной, ACES и гамму делает свой проход (как в вебе)
	viewport.use_hdr_2d = true
	add_child(viewport)
	_final = ShaderMaterial.new()
	_final.shader = preload("res://addons/blueprints/particles/shaders/bp_particle_final.gdshader")
	material = _final
	camera = Camera3D.new()
	camera.fov = 50
	camera.near = 0.03
	camera.far = 400
	viewport.add_child(camera)
	environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	environment.glow_enabled = true
	environment.glow_hdr_threshold = 1.0
	environment.glow_hdr_luminance_cap = 60.0
	environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	environment.glow_normalized = true
	for i in 7:
		environment.set_glow_level(i, 1.0 if i < 6 else 0.0)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color.BLACK
	var we := WorldEnvironment.new()
	we.environment = environment
	viewport.add_child(we)
	renderer = BpParticleRenderer.new()
	viewport.add_child(renderer)
	mouse_filter = Control.MOUSE_FILTER_STOP


## Открыть проект. `keep_camera` - оставить камеру и скорость.
func load_project(p: Dictionary, keep_camera: bool = false) -> void:
	project = p
	var scene: Dictionary = p.get("scene", {})
	if not keep_camera:
		var c: Variant = scene.get("camera")
		if c is Dictionary:
			yaw = float(c.get("yaw", 0.6))
			pitch = float(c.get("pitch", 0.3))
			dist = float(c.get("dist", 6))
			var t: Array = c.get("target", [0, 1.2, 0])
			target = Vector3(t[0], t[1], t[2])
		else:
			yaw = 0.6
			pitch = 0.3
			dist = 6.0
			target = Vector3(0, 1.2, 0)
		speed = float(scene.get("timeScale", 1)) if float(scene.get("timeScale", 1)) != 0 else 1.0
		renderer.show_gizmos = scene.get("gizmos", true) != false
	restart()


## Перезапуск: мир собирается заново из проекта.
func restart() -> void:
	world.load(project, seed)
	_acc = 0.0
	_apply_scene()


func _apply_scene() -> void:
	var s := world.scene
	environment.background_color = Color.html(str(s.get("background", "#0d0f14")))
	_final.set_shader_parameter("exposure", float(s.get("exposure", 1)))
	# свечение: веб складывает 6 уровней размытия и берёт bloom × 0.25 (приближение - нормированные уровни Godot × 1.5)
	var bloom := float(s.get("bloom", 0.8))
	environment.glow_enabled = bloom > 0
	environment.glow_intensity = bloom * 1.5
	environment.glow_strength = 1.0


## Один шаг 1/60 с (кнопка «шаг»).
func step_once() -> void:
	world.step(1.0 / 60.0)
	stepped.emit()


func _process(delta: float) -> void:
	var el := minf(0.1, delta)
	if playing:
		var h := (1.0 / 60.0) * minf(1.0, speed)
		_acc += el * speed
		var n := 0
		while _acc >= h and n < 4:
			world.step(h)
			_acc -= h
			n += 1
		if n == 4:
			_acc = 0.0
		if n > 0:
			stepped.emit()
	_update_camera()
	renderer.sync(world, camera)
	world.listener["x"] = camera.global_position.x
	world.listener["y"] = camera.global_position.y
	world.listener["z"] = camera.global_position.z
	world.listener["yaw"] = yaw


func _update_camera() -> void:
	pitch = clampf(pitch, -1.5, 1.5)
	dist = clampf(dist, 0.2, 200)
	var cp := cos(pitch)
	var eye := target + Vector3(dist * cp * sin(yaw), dist * sin(pitch), dist * cp * cos(yaw))
	camera.look_at_from_position(eye, target, Vector3.UP)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			dist *= exp(-0.1)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			dist *= exp(0.1)
			accept_event()
		elif mb.pressed:
			_drag = "rotate" if mb.button_index == MOUSE_BUTTON_LEFT and not mb.shift_pressed else "pan"
			_last = mb.position
			accept_event()
		else:
			_drag = ""
	elif event is InputEventMouseMotion and _drag != "":
		var mm := event as InputEventMouseMotion
		var d := mm.position - _last
		_last = mm.position
		if _drag == "rotate":
			yaw -= d.x * 0.006
			pitch += d.y * 0.006
		else:
			var k := dist * 0.0018
			var b := camera.global_transform.basis
			target += (-b.x * d.x + b.y * d.y) * k
		accept_event()
