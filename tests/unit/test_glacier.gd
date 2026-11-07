extends "res://tests/framework/test_case.gd"
## Ледники и снег (claude/landforms_plan.md п. 5, terracore TerraGlacier, snow_cover): долина под ледником
## углубляется и расширяется (U-профиль), морены — ниже, лёд — выше границы питания и языком вниз; снег — по
## высоте, не держится на крутом, наметается за гребнем, карниз на подветренной бровке; участок мира с отменой.

const N := 128
const CELL := 40.0


func before_each() -> void:
	if not ClassDB.class_exists(&"TerraGlacier"):
		skip("terracore 0.40+ not loaded")


## Долина вдоль x: дно падает от 2400 м (x = 0) к 400 м, борта — V (0.6), лёгкая шероховатость.
static func _valley() -> PackedFloat32Array:
	var h := PackedFloat32Array()
	h.resize(N * N)
	for j in N:
		for i in N:
			var axis := 2400.0 - 2000.0 * i / (N - 1)
			h[j * N + i] = axis + absf(j - N * 0.5) * CELL * 0.6 + 15.0 * sin(i * 0.7) * cos(j * 0.9)
	return h


func test_glacier_trough_and_moraines() -> void:
	if _res["skip"] != "":
		return
	var h0 := _valley()
	var g = ClassDB.instantiate(&"TerraGlacier")
	g.call("setup", h0, N, N, {"cell": CELL, "ela_frac": 0.6, "depth": 200.0, "iters": 40, "moraine": 0.3})
	var t0 := Time.get_ticks_msec()
	g.call("run", 1000, 0)
	var ms := Time.get_ticks_msec() - t0
	var h: PackedFloat32Array = g.call("get_heights")
	var ice: PackedFloat32Array = g.call("get_flow")
	assert_gt(float(g.call("ela")), 1000.0, "ELA from relief")
	# верх долины — во льду, на выходе (ниже ELA далеко) — меньше
	var c := N / 2
	assert_gt(ice[c * N + 20], 10.0, "ice in the upper valley (%.0f m)" % ice[c * N + 20])
	# трог: на оси углубилось, в стороне — тоже (расширился), на оси — больше
	var axis := 0.0
	var side := 0.0
	for i in range(15, 60):
		axis += h0[c * N + i] - h[c * N + i]
		side += h0[(c + 4) * N + i] - h[(c + 4) * N + i]
	assert_gt(axis / 45.0, 20.0, "valley floor lowered (%.0f m)" % (axis / 45.0))
	assert_gt(side / 45.0, 2.0, "sides lowered too — wider trough (%.0f m)" % (side / 45.0))
	assert_gt(axis, side, "deeper on the axis (U)")
	var up := 0
	for k in h.size():
		if h[k] > h0[k] + 1.0:
			up += 1
	assert_gt(up, 3, "moraines deposited (%d cells)" % up)
	assert_lt(ms, 5000, "128² × 40 cycles in %d ms" % ms)
	# со льдом — поверхность льда над ложем
	var g2 = ClassDB.instantiate(&"TerraGlacier")
	g2.call("setup", h0, N, N, {"cell": CELL, "ela_frac": 0.6, "depth": 200.0, "iters": 40, "moraine": 0.3, "keep_ice": true})
	g2.call("run", 1000, 0)
	var hk: PackedFloat32Array = g2.call("get_heights")
	var ik: PackedFloat32Array = g2.call("get_flow")
	assert_near(hk[c * N + 20], h[c * N + 20] + ik[c * N + 20], 1.0, "keep ice: bed + ice")


func test_snow_cover() -> void:
	if _res["skip"] != "" or not TerraNative.core().has_method("snow_cover"):
		return
	# склон вверх по x (14°), в середине — гребень поперёк ветра (ветер на +x): наветренный 37°, подветренный обрыв
	var h := PackedFloat32Array()
	h.resize(N * N)
	for j in N:
		for i in N:
			var v := i * 2.0
			if i >= 60 and i < 70:
				v += (i - 59) * 6.0
			elif i >= 70 and i < 72:
				v += 60.0 - (i - 69) * 30.0
			h[j * N + i] = v
	var s: PackedFloat32Array = TerraNative.core().call("snow_cover", h, N, N, {"cell": 8.0, "snowline": 60.0,
		"grad": 1.0, "max_depth": 5.0, "wind_dir": 0.0, "drift": 0.8, "drift_dist": 120.0, "cornice": 2.0,
		"edge_noise": 0.0})
	var c := N / 2
	assert_near(s[c * N + 10], 0.0, 0.05, "no snow below the snowline")
	assert_gt(s[c * N + 50], 0.1, "snow above it (%.2f)" % s[c * N + 50])
	assert_gt(s[c * N + 120], s[c * N + 50], "more snow higher")
	# за гребнем (подветренно, укрыто) — больше, чем на ровном склоне той же высоты до гребня
	var lee := 0.0
	for i in range(74, 80):
		lee = maxf(lee, s[c * N + i])
	assert_gt(lee, s[c * N + 60] + 0.3, "drift in the lee (%.2f vs %.2f)" % [lee, s[c * N + 60]])
	# карниз — валик снега на подветренной бровке (сравнить с тем же без карниза)
	var s0: PackedFloat32Array = TerraNative.core().call("snow_cover", h, N, N, {"cell": 8.0, "snowline": 60.0,
		"grad": 1.0, "max_depth": 5.0, "wind_dir": 0.0, "drift": 0.8, "drift_dist": 120.0, "cornice": 0.0,
		"edge_noise": 0.0})
	var brow := maxf(s[c * N + 69], s[c * N + 70])
	var brow0 := maxf(s0[c * N + 69], s0[c * N + 70])
	assert_gt(brow, brow0 + 0.5, "cornice on the lee brow (%.2f vs %.2f)" % [brow, brow0])


func test_world_jobs_glacier_snow() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 7})
	for tz in range(-1, 1):
		for tx in range(-1, 1):
			var t := TerraTile.create(4, Vector2i(tx, tz), w.n, 0.0)
			var hh := t.heights
			for j in w.n:
				for i in w.n:
					var x := (tx * (w.n - 1) + i) * 16.0
					var z := (tz * (w.n - 1) + j) * 16.0
					hh[j * w.n + i] = maxf(0.0, 2500.0 - absf(z) * 1.2 - absf(x) * 0.25)
			t.heights = hh
			w.mark_dirty(t)
	for model in ["glacier", "snow"]:
		var before := w.height_at(0.0, 300.0, 4)
		var job := TerraErosionJob.new(w)
		job.model = model
		job.level = 4
		job.size = 3000.0
		job.feather = 200.0
		job.iterations = 20
		job.params = {"ela_frac": 0.5, "depth": 150.0} if model == "glacier" else {"snowline": 1000.0, "grad": 1.0}
		var snap := job.run_now()
		assert_eq(job.state, "done", "%s job done" % model)
		var mx := 0.0
		for v in job.flow():
			mx = maxf(mx, v)
		assert_gt(mx, 0.5, "%s: ice / snow (%.1f m)" % [model, mx])
		TerraBrush.apply_snapshot(w, snap["before"])
		assert_near(w.height_at(0.0, 300.0, 4), before, 1e-3, "%s: undo" % model)


## Снег слоем (claude/landforms_plan.md, раздел 19): задача «снег» пишет количество снега в control map (биты 20–23:
## выше снеговой линии — много, ниже — нет), «высота» выключена — рельеф не меняется; отмена возвращает control.
func test_snow_job_cover_layer() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 7})
	for tz in range(-1, 1):
		for tx in range(-1, 1):
			var t := TerraTile.create(4, Vector2i(tx, tz), w.n, 0.0)
			var hh := t.heights
			for j in w.n:
				for i in w.n:
					var z := (tz * (w.n - 1) + j) * 16.0
					hh[j * w.n + i] = 1500.0 - z * 0.25        # выше к северу (−z)
			t.heights = hh
			w.mark_dirty(t)
	var job := TerraErosionJob.new(w)
	job.model = "snow"
	job.level = 4
	job.size = 3000.0
	job.feather = 100.0
	job.params = {"snowline": 1500.0, "grad": 2.0, "height": false, "cover": true, "snow_full": 0.4}
	var h0 := w.height_at(0.0, -1000.0, 4)
	var snap := job.run_now()
	assert_eq(job.state, "done", "snow job done")
	assert_near(w.height_at(0.0, -1000.0, 4), h0, 1e-3, "heights unchanged without «height»")
	var hi := _cover_at(w, 0.0, -1000.0)
	var lo := _cover_at(w, 0.0, 1000.0)
	assert_gt(hi, 0.5, "snow cover above the snowline (%.2f)" % hi)
	assert_lt(lo, 0.1, "no cover below (%.2f)" % lo)
	TerraBrush.apply_snapshot(w, snap["before"])
	assert_lt(_cover_at(w, 0.0, -1000.0), 0.01, "undo restores control")


func _cover_at(w: TerraWorld, x: float, z: float) -> float:
	var sp := w.spacing_at(4)
	var m := w.n - 1
	var gx := roundi(x / sp)
	var gz := roundi(z / sp)
	var t := w.cached(4, floori(float(gx) / m), floori(float(gz) / m))
	if t == null or t.control.size() != w.n * w.n:
		return 0.0
	var i := posmod(gx, m)
	var j := posmod(gz, m)
	return float((t.control[j * w.n + i] >> 20) & 15) / 15.0


## Погода: TerraSnow раздаёт количество снега всем зарегистрированным материалам (рельеф, деревья, дороги).
func test_snow_weather_hub() -> void:
	var m := ShaderMaterial.new()
	m.shader = load("res://addons/terra/shaders/terra_terrain.gdshader")
	TerraSnow.register(m)
	TerraSnow.set_weather(0.7, 30.0)
	assert_near(float(m.get_shader_parameter("snow_amount")), 0.7, 1e-5, "amount pushed")
	assert_near(float(m.get_shader_parameter("snow_wind_dir")), 30.0, 1e-5, "wind pushed")
	var m2 := ShaderMaterial.new()
	m2.shader = load("res://addons/terra/shaders/terra_plant_leaf.gdshader")
	TerraSnow.register(m2)
	assert_near(float(m2.get_shader_parameter("snow_amount")), 0.7, 1e-5, "new material gets current weather")
	TerraSnow.set_weather(0.0, 0.0)
	assert_near(float(m2.get_shader_parameter("snow_amount")), 0.0, 1e-5, "cleared")


## Способ укладки снега: пресет раздаётся всем материалам (части — uniform snow_*), свои значения — поверх; рельеф
## хранит способ и тонкие значения в ландшафте; способ смешивания переходов — в материал рельефа.
func test_snow_styles() -> void:
	var m := ShaderMaterial.new()
	m.shader = load("res://addons/terra/shaders/terra_terrain.gdshader")
	TerraSnow.register(m)
	TerraSnow.set_style("fresh_calm")
	assert_lt(float(m.get_shader_parameter("snow_h_dir")), 0.0, "calm: caps on protrusions")
	assert_eq(int(m.get_shader_parameter("snow_nmode")), 1, "calm: slope-add normals")
	TerraSnow.set_style("wind", {"edge": 0.015, "nope": 3.0})
	assert_near(float(m.get_shader_parameter("snow_edge")), 0.015, 1e-6, "override over preset")
	assert_near(float(m.get_shader_parameter("snow_curv")), float(TerraSnow.STYLES["wind"]["curv"]), 1e-6, "preset rest")
	assert_false(TerraSnow.style.has("nope"), "unknown keys ignored")
	for k in TerraSnow.STYLES:
		assert_eq((TerraSnow.STYLES[k] as Dictionary).size(), TerraSnow.KEYS.size(), "style %s complete" % k)
		for key in TerraSnow.KEYS:
			assert_true(TerraSnow.STYLES[k].has(key), "%s has %s" % [k, key])
	TerraSnow.set_style("bogus")
	assert_eq(TerraSnow.style_name, "settled", "unknown style → settled")
	# рельеф: экспорт → ландшафт → обратно
	var t := TerraTerrain.new()
	t.snow_style = "patchy"
	t.snow_tune = {"noise_m": 4.0}
	assert_near(float(m.get_shader_parameter("snow_noise_m")), 4.0, 1e-6, "terrain tune pushed")
	t.blend_mode = 1
	t.blend_noise = 0.3
	t.free()
	TerraSnow.set_style("settled")
	assert_near(float(m.get_shader_parameter("snow_noise_m")), 1.5, 1e-6, "reset")


## Способ смешивания переходов — в материал рельефа (через рендерер).
func test_blend_modes_push() -> void:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 4})
	var t := TerraTerrain.new()
	t.world = w
	add_child(t)
	await frames(3)
	if t.renderer == null:
		t.queue_free()
		return
	t.blend_mode = 2
	t.blend_contrast = 2.5
	t.blend_ragged = false
	assert_eq(t.renderer.blend_mode, 2, "mode to renderer")
	assert_near(t.renderer.blend_contrast, 2.5, 1e-6, "contrast to renderer")
	assert_false(t.renderer.blend_ragged, "ragged to renderer")
	var e := t.landscape_extra()
	assert_eq(int(e["render"]["blend_mode"]), 2, "saved with landscape")
	assert_eq(str(e["render"]["snow_style"]), "settled", "snow style saved")
	t.queue_free()
	await frames(1)


## Кисть «снег»: подсыпать — количество в центре растёт до сплошного (биты 20–23 control), край кисти — меньше,
## поверхности не меняются; растопить — обратно; отмена — снимком control.
func test_snow_brush() -> void:
	var core = TerraNative.core()
	if core == null or not core.has_method("paint_apply"):
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 4})
	var t := TerraTile.create(0, Vector2i(0, 0), w.n, 10.0)
	w.mark_dirty(t)
	var b := TerraBrush.new()
	b.world = w
	b.op = TerraBrush.Op.SNOW
	b.radius = 20.0
	b.strength = 0.5
	b.hardness = 0.5
	b.begin_stroke(60.0, 60.0)
	for k in 8:
		b.dab(60.0, 60.0, 1.0 / 30.0)
	var snap := b.end_stroke()
	var cw := t.control[60 * w.n + 60]
	assert_eq((cw >> 20) & 15, 15, "full snow in the centre")
	assert_eq(cw & 63, TerraControl.AUTO, "surface untouched («auto»)")
	var edge := (t.control[60 * w.n + 78] >> 20) & 15
	assert_lt(edge, 15, "less at the brush edge (%d)" % edge)
	assert_eq((t.control[60 * w.n + 100] >> 20) & 15, 0, "nothing outside")
	b.snow_target = 0.0
	b.begin_stroke(60.0, 60.0)
	for k in 12:
		b.dab(60.0, 60.0, 1.0 / 30.0)
	b.end_stroke()
	assert_eq(_snow_q(t, 60 * w.n + 60), 0, "melted")
	TerraBrush.apply_snapshot(w, snap["before"])
	assert_eq(_snow_q(w.cached(0, 0, 0), 60 * w.n + 60), 0, "undo: no snow")
	TerraBrush.apply_snapshot(w, snap["after"])
	assert_eq(_snow_q(w.cached(0, 0, 0), 60 * w.n + 60), 15, "redo")


static func _snow_q(t: TerraTile, i: int) -> int:
	return 0 if t == null or t.control.is_empty() else (t.control[i] >> 20) & 15
