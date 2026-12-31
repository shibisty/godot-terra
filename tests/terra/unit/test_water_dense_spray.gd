extends "res://tests/terra/framework/test_case.gd"
## Объёмная взвесь (DenseSpray, перенос из ship-simulator) и её источники у закрученных волн (CrestSpray): носители
## капель, окно на целые клетки, плавающее начало, струя прибоя по записи, перенос компоновщика, сухие объёмы.

var _o: TerraOcean


func after_each() -> void:
	if is_instance_valid(_o):
		_o.free()


func test_carriers_ballistic() -> void:
	var d := DenseSpray.new()
	d.wind = Vector3(10, 0, 0)
	d.launch(Vector3.ZERO, Vector3(0, 15, 0), 0.5, 3.0, 2.0, 1.0, 0.7)
	assert_eq(d.carriers.size(), 1)
	d.gpu_ready = true                 # без GPU: шаг носителей на CPU
	for i in 30:
		d._process(1.0 / 60.0)
	var c: Array = d.carriers[0]
	var v: Vector3 = c[1]
	assert_lt(v.y, 15.0 - 9.81 * 0.5 + 0.5, "gravity slows the jet")
	assert_gt(v.x, 1.0, "drag pulls toward the wind")
	assert_near(float(c[2]), 0.5 + 1.0 * 0.5, 0.02, "carrier grows")
	var p: Vector3 = c[0]
	d.paused = true
	d._process(1.0 / 60.0)
	assert_eq(d.carriers[0][0], p, "paused sea - frozen spray")
	d.paused = false
	for i in 120:
		d._process(1.0 / 60.0)
	assert_eq(d.carriers.size(), 0, "carrier dies after its life")
	d.free()


func test_window_follows_by_cells_and_origin_shift() -> void:
	var d := DenseSpray.new()
	d.cell = 0.5
	var t := Node3D.new()
	add_child(t)
	d.follow = t
	d._org = d._origin_for(Vector3.ZERO)
	t.position = Vector3(3.3, 0, -1.1)
	d.gpu_ready = true
	d.active = true
	d.launch(Vector3.ZERO, Vector3.ZERO)
	d._process(0.016)
	var o := d.origin()
	assert_near(fposmod(o.x, 0.5), 0.0, 1e-4, "origin on the cell grid")
	assert_near(o.x + d.size_m().x * 0.5, 3.3, 0.5)
	var rel: Vector3 = d.carriers[0][0] - o
	d.shift_origin(Vector2(1000.0, -500.0))
	assert_near((d.carriers[0][0] as Vector3).x, -1000.0, 0.5, "carrier moved with the world")
	assert_near(((d.carriers[0][0] as Vector3) - d.origin()).distance_to(rel), 0.0, 1e-2, "same place in the window")
	d.free()
	t.free()


func test_window_scales_with_the_wave() -> void:
	assert_near(CrestSpray.cell_for(0.6), 0.2, 1e-6)
	assert_near(CrestSpray.cell_for(24.0), 1.4, 1e-6)
	assert_gt(CrestSpray.cell_for(5.0), CrestSpray.cell_for(2.0))
	var w := DenseSpray.new()
	w.cell = 0.5
	CrestSpray._scale(w)
	assert_near(w.turbulence, 3.0, 1e-6, "the reference stand: cell 0.5 m")
	w.cell = 0.125
	CrestSpray._scale(w)
	assert_near(w.turbulence, 1.5, 1e-6, "Froude: speeds go as the square root of size")
	assert_near(w.turb_scale, 1.0, 1e-6)
	w.free()


## Струя ныряющей волны прибоя: нет - летит вперёд и вниз - упала (выброс слабеет) - нет.
func test_surf_jet_phases() -> void:
	var sc := {"rec": 0.0, "edge": 1.0, "chaos": 0.0, "hb": 1.5, "T": 9.0, "ph": 0.0, "pw": Vector2(10, 20), "p": Vector2(10, 20),
		"dir": Vector2(0, 1), "sh": Vector2(0, 1), "k0": 0.1}
	var seq: Array[String] = []
	var lip_d: Array[float] = []
	var hit_k: Array[float] = []
	var t0 := 20.0
	# начало волны: дробная часть фазы переходит через ноль
	while fposmod(SurfZone.sec_psi(sc, t0), 1.0) > 0.05:
		t0 += 0.05
	for i in 170:
		var j := CrestSpray.surf_jet(sc, t0 + i * 0.05)
		var ph: String = j.get("phase", "-")
		if ph != "-" and (seq.is_empty() or seq[-1] != ph):      # в записи есть кадры без точек языка - пропуски
			seq.append(ph)
		if ph == "lip":
			lip_d.append(j["d"])
		elif ph == "hit":
			hit_k.append(j["k"])
	assert_eq(seq, ["lip", "hit"] as Array[String], "one jet per wave")
	assert_gt(lip_d[-1], lip_d[0] + 1.0, "the jet flies shoreward")
	assert_gt(hit_k[0], hit_k[-1], "the splash fades")
	sc["rec"] = -1.0
	assert_true(CrestSpray.surf_jet(sc, t0 + 4.0).is_empty(), "a spilling wave has no jet")
	sc["rec"] = 0.0
	sc["chaos"] = 1.0
	assert_true(CrestSpray.surf_jet(sc, t0 + 4.0).is_empty(), "a storm sea has no clean jet")


func test_ocean_wiring() -> void:
	_o = TerraOcean.new()
	_o.dense_spray_amount = 0.5
	add_child(_o)
	if _o.crest_spray == null:
		_o._make_spray()              # без видеокарты море брызг не заводит
	assert_not_null(_o.crest_spray, "the ocean owns the spray volume")
	assert_near(_o.crest_spray.amount, 0.5, 1e-6)
	_o.dense_spray = false
	assert_false(_o.crest_spray.on())
	assert_false(_o.crest_spray.covers(Vector3.ZERO), "no window - the sprite mist stays")


## Гребень с записью языка не наклоняется обливным обрушением: язык записи остаётся на гребне.
func test_curling_rogue_does_not_lean() -> void:
	_o = TerraOcean.new()
	add_child(_o)
	if _o.rogue == null:
		_o._make_spray()
	_o.rogue.spawn(24.0, 0.0, 100.0, 0.0, 650.0, RogueWave.Kind.WALL)
	assert_gt(_o.rogue_lean(_o.time + 100.0), 1.0, "a spilling rogue wave leans")
	_o.rogue.plunge = true
	_o.rogue.spawn(24.0, 0.0, 100.0, 0.0, 650.0, RogueWave.Kind.WALL)
	assert_true(_o.rogue_curl_on)
	assert_near(_o.rogue_lean(_o.time + 100.0), 0.0, 1e-6)


## Эффекты воды делят один компоновщик камеры; взвесь стоит перед подводным видом; последний ушёл - камера чистая.
func test_compositor_link_shares_camera() -> void:
	var cam := Camera3D.new()
	add_child(cam)
	var a := CompositorEffect.new()
	var b := CompositorEffect.new()
	var la := TerraCompositorLink.new(a)
	var lb := TerraCompositorLink.new(b, true)
	la.attach(cam)
	lb.attach(cam)
	assert_eq(cam.compositor.compositor_effects.size(), 2)
	assert_eq(cam.compositor.compositor_effects[0], b, "above-water spray goes first")
	la.detach()
	assert_eq(cam.compositor.compositor_effects.size(), 1)
	lb.detach()
	assert_true(cam.compositor == null, "no leftovers on the camera")
	cam.free()


## Сухие объёмы (группа water_dry): внутри судна камера ниже волны - не под водой.
func test_dry_volume() -> void:
	_o = TerraOcean.new()
	add_child(_o)
	var s := GDScript.new()
	s.source_code = "extends Node3D\nfunc dry_at(p: Vector3) -> bool:\n\treturn p.length() < 5.0\n"
	assert_eq(s.reload(), OK)
	var n := Node3D.new()
	n.set_script(s)
	add_child(n)
	assert_false(_o.dry_at(Vector3(0, -2, 0)))
	n.add_to_group(&"water_dry")
	assert_true(_o.dry_at(Vector3(0, -2, 0)))
	assert_false(_o.dry_at(Vector3(0, -20, 0)))
	n.free()


## Обрубки языка (меньше LIP_MIN точек в кадре) не рисуются, целый язык - как записан.
func test_short_lip_is_not_drawn() -> void:
	var k := 16
	var lip := PackedFloat32Array()
	lip.resize(2 * k * 4)
	for j in 3:
		lip[(4 + j) * 4 + 3] = 1.0
	for j in 10:
		lip[(k + 4 + j) * 4 + 3] = 1.0
	var out := SurfZone.lip_for_drawing(lip, k)
	assert_eq(out[5 * 4 + 3], 0.0, "a stub is hidden")
	assert_eq(out[(k + 6) * 4 + 3], 1.0, "a real jet stays")
	assert_eq(lip[5 * 4 + 3], 1.0, "the record itself is untouched (spray sources use it)")
