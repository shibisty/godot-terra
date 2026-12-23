extends "res://tests/terra/framework/test_case.gd"
## TS2: коллизия рельефа — шар падает и ложится на землю (высота = рельеф + радиус); мир только с грубым уровнем
## (как DEM) тоже твёрдый; после сдвига начала тела остаются на месте относительно земли; дыры (NaN) — проваливаемся.

var _root: Node3D


func after_each() -> void:
	if _root:
		_root.queue_free()
		_root = null
	await frames(1)


func _setup(w: TerraWorld, target_pos: Vector3) -> Array:
	_root = Node3D.new()
	add_child(_root)
	var o := TerraOrigin.new()
	_root.add_child(o)
	var t := Node3D.new()
	t.add_to_group(TerraOrigin.GROUP)
	_root.add_child(t)
	t.global_position = target_pos
	var col := TerraCollider.new()
	col.world = w
	col.origin = o
	col.target = t
	col.max_builds_per_frame = 9
	_root.add_child(col)
	return [o, t, col]


func _ball(at: Vector3) -> RigidBody3D:
	var b := RigidBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := SphereShape3D.new()
	sh.radius = 1.0
	cs.shape = sh
	b.add_child(cs)
	b.add_to_group(TerraOrigin.GROUP)
	_root.add_child(b)
	b.global_position = at
	return b


func _settle(b: RigidBody3D, secs := 4.0) -> void:
	for i in int(secs * 60):
		await physics_frames(1)
		if i > 30 and b.linear_velocity.length() < 0.05:
			break


func test_ball_rests_on_terrain() -> void:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 4, "generator": {"seed": 3, "mountain_amp": 0.0}})
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			w.get_tile(0, dx, dz)
	var s := _setup(w, Vector3(100, 0, 100))
	await physics_frames(2)
	assert_eq((s[2] as TerraCollider).body_count(), 9)
	var h := w.height_at(100.0, 100.0)
	var b := _ball(Vector3(100, h + 20.0, 100))
	await _settle(b)
	var hb := w.height_at(b.global_position.x, b.global_position.z)
	print("    ball at %.2f, ground %.2f" % [b.global_position.y, hb])
	assert_between(b.global_position.y - hb, 0.8, 1.3, "ball lies on the ground")


func test_coarse_only_world_is_solid() -> void:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 6})
	var t := TerraTile.create(3, Vector2i(0, 0), w.n, 0.0)
	for j in w.n:
		for i in w.n:
			t.heights[j * w.n + i] = 50.0 + i * 0.5       # уклон по x, шаг 8 м
	w.mark_dirty(t)
	var s := _setup(w, Vector3(300, 0, 300))
	await physics_frames(2)
	assert_eq((s[2] as TerraCollider).body_count(), 9, "built from the coarse ancestor")
	var b := _ball(Vector3(300, 80.0, 300))
	await _settle(b, 4.0)
	var want := 50.0 + (b.global_position.x / 8.0) * 0.5
	assert_between(b.global_position.y - want, 0.7, 1.4, "ball on the coarse surface")


func test_origin_shift_keeps_contact() -> void:
	# ровная площадка (шар не катится) 12.5 м
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 4})
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			w.mark_dirty(TerraTile.create(0, Vector2i(dx, dz), w.n, 12.5))
	var s := _setup(w, Vector3(128, 0, 128))
	var o: TerraOrigin = s[0]
	await physics_frames(2)
	var b := _ball(Vector3(128, w.height_at(128.0, 128.0) + 5.0, 128))
	await _settle(b)
	var before := b.global_position
	o.shift_by(Vector3(1024, 0, -1024))
	await physics_frames(30)
	var wx := o.world_x(b.global_position.x)
	var wz := o.world_z(b.global_position.z)
	assert_near(Vector2(wx, wz), Vector2(before.x, before.z), 0.3, "same place in the world")
	assert_between(b.global_position.y - w.height_at(wx, wz), 0.8, 1.3, "still on the ground")


func test_hole_falls_through() -> void:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 2})
	var t := TerraTile.create(0, Vector2i(0, 0), w.n, 10.0)
	for j in range(100, 140):
		for i in range(100, 140):
			t.heights[j * w.n + i] = NAN
	w.mark_dirty(t)
	_setup(w, Vector3(128, 0, 128))
	await physics_frames(2)
	var b := _ball(Vector3(120, 20, 120))
	await physics_frames(150)
	assert_lt(b.global_position.y, 5.0, "fell through the hole (ground is at 10 m)")
