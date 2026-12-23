extends "res://tests/terra/framework/test_case.gd"
## TS1: плавающее начало — сдвиг за порогом, узлы группы переносятся (вложенные — один раз), мировые координаты
## сохраняются точно на сотнях км, локальные остаются малыми.

var _root: Node3D
var _o: TerraOrigin


func before_each() -> void:
	_root = Node3D.new()
	add_child(_root)
	_o = TerraOrigin.new()
	_o.threshold = 4096.0
	_o.snap = 1024.0
	_root.add_child(_o)


func after_each() -> void:
	_root.queue_free()
	await frames(1)


func test_shift_moves_group_once() -> void:
	var a := Node3D.new()
	a.add_to_group(TerraOrigin.GROUP)
	_root.add_child(a)
	var child := Node3D.new()
	child.add_to_group(TerraOrigin.GROUP)       # вложенный — не должен сдвинуться дважды
	child.position = Vector3(10, 0, 0)
	a.add_child(child)
	var other := Node3D.new()                    # не в группе — не двигается
	_root.add_child(other)
	a.global_position = Vector3(5000.0, 12.0, -100.0)
	var got := []
	_o.shifted.connect(func(d): got.append(d))
	assert_false(_o.check(Vector3(4000, 0, 0)), "inside the threshold")
	assert_true(_o.check(a.global_position))
	assert_eq(got.size(), 1)
	assert_eq(got[0], Vector3(5120.0, 0.0, 0.0), "snapped to 1024")
	assert_near(a.global_position, Vector3(-120.0, 12.0, -100.0), 1e-4)
	assert_near(child.global_position, Vector3(-110.0, 12.0, -100.0), 1e-4, "nested moved once")
	assert_eq(other.global_position, Vector3.ZERO)
	assert_near(_o.world_x(a.global_position.x), 5000.0, 1e-9)


func test_long_flight_precision() -> void:
	var cam := Node3D.new()
	cam.add_to_group(TerraOrigin.GROUP)
	_root.add_child(cam)
	_o.follow = cam
	# 300 км вдоль x и −250 км по z шагами по 37.3 м (как полёт), мир в float64 — точный счёт
	var step := Vector3(37.3, 0.0, -31.1)
	var steps := 8000
	var max_local := 0.0
	for i in steps:
		cam.global_position += step
		_o.check(cam.global_position)
		max_local = maxf(max_local, maxf(absf(cam.global_position.x), absf(cam.global_position.z)))
	var wx := _o.world_x(cam.global_position.x)
	var wz := _o.world_z(cam.global_position.z)
	print("    after %d steps: world (%.3f, %.3f) km, shifts %d, max |local| %.0f m" % [steps, wx / 1000.0,
		wz / 1000.0, _o.shift_count, max_local])
	assert_lt(max_local, 4096.0 + 40.0, "local coordinates stay small")
	assert_gt(_o.shift_count, 50)
	# ошибка — только накопление float32 шагов внутри локальной системы (не растёт с расстоянием до нуля)
	assert_near(wx, 37.3 * steps, 2.0, "world x")
	assert_near(wz, -31.1 * steps, 2.0, "world z")


func test_set_origin_and_conversions() -> void:
	var n := Node3D.new()
	n.add_to_group(TerraOrigin.GROUP)
	_root.add_child(n)
	_o.set_origin(123456.5, 0.0, -654321.25)
	assert_near(_o.local_x(123460.5), 4.0, 1e-9)
	assert_near(_o.local_z(-654321.25), 0.0, 1e-9)
	var p := _o.node_world_pos(n)
	assert_near(p[0], 0.0, 1e-9, "node did not stay at local 0 after teleporting the origin")
	assert_near(_o.to_local_pos(123456.5, 10.0, -654311.25), Vector3(0, 10, 10), 1e-6)
