extends Node3D
## FL: проверка контакта растений с телами. Яблоня и дуб с коллизией (капсулы ствола, ветвей, корней) и
## интерактивным контактом: шар на качелях проходит сквозь крону, «игрок» (капсула), мячи. Всё управление — панель
## слева вверху (кнопки, без горячих клавиш): бросить мяч по дуге в крону ближайшего дерева, убрать мячи, ветер,
## качели, к яблоне / к дубу, ходить (кнопки-стрелки — пока нажаты). WASD / стрелки тоже работают, если окно игры
## в фокусе, но не обязательны.

@onready var player: CharacterBody3D = $Player
@onready var swing: AnimatableBody3D = $Swing
@onready var cam: Camera3D = $Camera
var _t := 0.0
var _balls: Array[RigidBody3D] = []
var _target := Vector3(0, 2.5, 0)
var _hud: Label
var _move := Vector3.ZERO      # от кнопок-стрелок панели (пока нажаты)
var _swing_on := true


func _ready() -> void:
	for p in [$Apple, $Oak]:
		(p as TerraPlant).interactive = true
		(p as TerraPlant).collision = true
	_build_panel()


func _btn(parent: Control, text: String, cb: Callable, tip := "") -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


# кнопка «пока нажата»: движение игрока
func _hold(parent: Control, text: String, dir: Vector3) -> void:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(40, 32)
	b.button_down.connect(func(): _move += dir)
	b.button_up.connect(func(): _move -= dir)
	parent.add_child(b)


func _build_panel() -> void:
	var cl := CanvasLayer.new()
	add_child(cl)
	var pc := PanelContainer.new()
	pc.position = Vector2(10, 10)
	cl.add_child(pc)
	var v := VBoxContainer.new()
	pc.add_child(v)
	var title := Label.new()
	title.text = "Проверка контакта растений"
	v.add_child(title)
	var r1 := HBoxContainer.new()
	v.add_child(r1)
	_btn(r1, "Бросить мяч", func(): throw_ball(), "По дуге в крону ближайшего дерева")
	_btn(r1, "Бросить 5", func():
		for i in 5:
			throw_ball())
	_btn(r1, "Убрать мячи", clear_balls)
	var r2 := HBoxContainer.new()
	v.add_child(r2)
	var lw := Label.new()
	lw.text = "Ветер"
	r2.add_child(lw)
	var ws := HSlider.new()
	ws.min_value = 0.0
	ws.max_value = 1.0
	ws.step = 0.01
	ws.value = ($Apple as TerraPlant).wind
	ws.custom_minimum_size = Vector2(160, 0)
	ws.focus_mode = Control.FOCUS_NONE
	ws.value_changed.connect(func(x: float):
		for p in [$Apple, $Oak]:
			(p as TerraPlant).wind = x)
	r2.add_child(ws)
	var sw := CheckBox.new()
	sw.text = "Качели"
	sw.button_pressed = true
	sw.focus_mode = Control.FOCUS_NONE
	sw.toggled.connect(func(on: bool): _swing_on = on)
	r2.add_child(sw)
	var r3 := HBoxContainer.new()
	v.add_child(r3)
	_btn(r3, "К яблоне", func(): player.global_position = $Apple.global_position + Vector3(0, 1.0, 4.0))
	_btn(r3, "К дубу", func(): player.global_position = $Oak.global_position + Vector3(0, 1.0, 6.0))
	_btn(r3, "В крону", func():
		var tp := nearest_plant()
		player.global_position = tp.global_position + Vector3(0.0, tp.height() * 0.55, float(tp.stats.get("crown_radius", 2.0)) * 0.5)
		, "Игрок — внутрь кроны: ветви и листья расходятся вокруг")
	var r4 := HBoxContainer.new()
	v.add_child(r4)
	var lm := Label.new()
	lm.text = "Идти"
	r4.add_child(lm)
	_hold(r4, "◀", Vector3(-1, 0, 0))
	_hold(r4, "▲", Vector3(0, 0, -1))
	_hold(r4, "▼", Vector3(0, 0, 1))
	_hold(r4, "▶", Vector3(1, 0, 0))
	_hold(r4, "выше", Vector3(0, 1, 0))
	_hold(r4, "ниже", Vector3(0, -1, 0))
	_hud = Label.new()
	v.add_child(_hud)


func clear_balls() -> void:
	for b in _balls:
		if is_instance_valid(b):
			b.queue_free()
	_balls.clear()


func _process(_dt: float) -> void:
	if _hud == null:
		return
	_hud.text = "Мячей: %d   контактов: яблоня %d, дуб %d" % [_balls.size(), ($Apple as TerraPlant).contacts.size(),
		($Oak as TerraPlant).contacts.size()]


func _physics_process(dt: float) -> void:
	_t += dt
	# шар на качелях: туда-обратно сквозь крону яблони
	if _swing_on:
		swing.global_position = $Apple.global_position + Vector3(sin(_t * 0.6) * 4.5, 3.2 + 0.6 * sin(_t * 1.2), 0.4)
	var v := _move
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
		v.z -= 1.0
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
		v.z += 1.0
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
		v.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
		v.x += 1.0
	if Input.is_physical_key_pressed(KEY_Q):
		v.y += 1.0
	if Input.is_physical_key_pressed(KEY_E):
		v.y -= 1.0
	player.velocity = v.normalized() * 3.0 if v != Vector3.ZERO else Vector3.ZERO
	player.move_and_slide()
	_target = _target.lerp(player.global_position + Vector3(0, 0.5, 0), 0.1)
	cam.global_position = _target + Vector3(0, 2.5, 7.5)
	cam.look_at(_target)


## Ближайшее к игроку дерево.
func nearest_plant() -> TerraPlant:
	var best: TerraPlant = null
	var bd := 1e9
	for p in [$Apple, $Oak]:
		var d := (p as Node3D).global_position.distance_to(player.global_position)
		if d < bd:
			bd = d
			best = p
	return best


## Мяч по дуге от игрока в крону ближайшего дерева (летит, бьётся о ветви, ложится на них, отжимает листья).
## target — своя точка (иначе — случайная в верхней части кроны).
func throw_ball(target = null) -> RigidBody3D:
	var b := RigidBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := SphereShape3D.new()
	sh.radius = 0.35
	cs.shape = sh
	b.add_child(cs)
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.35
	sm.height = 0.7
	mi.mesh = sm
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.85, 0.25, 0.15)
	mi.material_override = m
	b.add_child(mi)
	b.mass = 2.0
	b.continuous_cd = true
	add_child(b)
	var start := player.global_position + Vector3(0, 1.2, 0)
	var tgt: Vector3
	if target is Vector3:
		tgt = target
	else:
		var tp := nearest_plant()
		var R := float(tp.stats.get("crown_radius", 3.0))
		var H := tp.height()
		var a := randf() * TAU
		tgt = tp.global_position + Vector3(cos(a), 0, sin(a)) * R * randf_range(0.0, 0.55) + Vector3(0, H * randf_range(0.55, 0.8), 0)
	b.global_position = start
	# дуга: вершина на 2 м выше цели, время полёта — из высоты
	var g := float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	var apex := maxf(tgt.y, start.y) + 2.0
	var t_up := sqrt(2.0 * (apex - start.y) / g)
	var t_dn := sqrt(2.0 * (apex - tgt.y) / g)
	var vy := g * t_up
	var hz := Vector3(tgt.x - start.x, 0, tgt.z - start.z) / (t_up + t_dn)
	b.linear_velocity = hz + Vector3(0, vy, 0)
	_balls.append(b)
	return b
