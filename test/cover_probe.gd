extends SceneTree
## 25.11: покрытие кронами сверху — теряется ли густота леса при смене представления дерева (сетка → импостер →
## воксели → прореженные воксели). Стенд «Фудзи», настройки графики — как в игре.
## По каждому месту (точка вида 3 замера veg_bench и ядра поясов broadleaf / mixed / conifer):
##   1) по правилам (без кадров): деревьев полога и жердняка на га, доля клеток 1 м под кругами крон. Радиус круга —
##      crown_r варианта × CROWN_R_K × размер дерева (как в карте полога TerraFloraTrees; допущение: крона — круг).
##   2) кадр строго сверху (квадрат 160 × 160 м, камера 250 м над землёй), ярусы — полог и жердняк, без травы и
##      без теней деревьев; представление деревьев задано порогами. Покрытие = доля пикселей, отличающихся от кадра
##      «без деревьев» больше порога (по наибольшему каналу, из 255): три порога — чувствительность меры.
##      «шум» — второй кадр без деревьев в конце против первого (облака, время суток, сглаживание).
##   3) вид с высоты 60 м вдоль леса: как в настройках и без прореживания дальних — снимки.
## Выход: user://cover_probe/cover_probe.txt и снимки *.png там же.

const HALF := 80.0
const CAM_H := 250.0
const S := 720
const THR := [8, 16, 32]
const ALL_SLOTS := (1 << TerraFloraTrees.SLOTS) - 1
const SH_SLOTS := (1 << TerraFloraTrees.SH_MESH) | (1 << TerraFloraTrees.SH_VOX)
const DIR := "user://cover_probe"

var _g: StandGame
var _lines: Array[String] = []
var _done := false
var _n := 0
var _q := 0
var _o := {}


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	_start.call_deferred()


func _start() -> void:
	StandSettings.load_and_apply()
	_g = load("res://stand/game.tscn").instantiate()
	get_root().add_child(_g)
	_run()


func _process(_d: float) -> bool:
	if _done:
		_q += 1
		return _q > 30
	return false


func _head(s: String) -> void:
	print(s)
	_lines.append(s)
	var f := FileAccess.open(DIR.path_join("cover_probe.txt"), FileAccess.WRITE)
	if f:
		f.store_string("\n".join(_lines) + "\n")
		f.close()


func _left(tr: TerraFloraTrees) -> String:
	var bp: Dictionary = tr.build_pending()
	if int(bp["meshes"]) > 0 or int(bp["voxels"]) > 0 or int(bp.get("impostors", 0)) > 0 or int(bp["tasks"]) > 0:
		return str(bp)
	return ""


func _settle(max_ms := 60000) -> bool:
	var tr := _g.forest.trees
	var t0 := Time.get_ticks_msec()
	var sig := -1
	var st := t0
	var frames := 0
	while true:
		await process_frame
		frames += 1
		var s := int(tr.stats.get("instances", 0)) * 7 + tr.gpu_runs
		var busy := not tr.is_idle() or _left(tr) != ""
		var now := Time.get_ticks_msec()
		if s != sig or busy:
			sig = s
			st = now
		if now - t0 > 2500 and now - st > 1500 and frames > 40:
			return true
		if now - t0 > max_ms:
			return false
	return false


func _grab(sq: bool) -> Image:
	await process_frame
	await process_frame
	var img := get_root().get_texture().get_image()
	if sq:
		var h := img.get_height()
		var w := img.get_width()
		img = img.get_region(Rect2i((w - h) / 2, 0, h, h))
		img.resize(S, S, Image.INTERPOLATE_BILINEAR)
	img.convert(Image.FORMAT_RGB8)
	return img


## Доли пикселей, отличающихся от кадра без деревьев больше порогов THR; маска (порог THR[1]) — в файл.
func _cover(img: Image, ref: Image, mask_path: String) -> Array:
	var a := img.get_data()
	var r := ref.get_data()
	var c := [0, 0, 0]
	var m := PackedByteArray()
	m.resize(S * S)
	for i in S * S:
		var j := i * 3
		var d := maxi(absi(a[j] - r[j]), maxi(absi(a[j + 1] - r[j + 1]), absi(a[j + 2] - r[j + 2])))
		if d > THR[0]:
			c[0] += 1
			if d > THR[1]:
				c[1] += 1
				m[i] = 255
				if d > THR[2]:
					c[2] += 1
	if mask_path != "":
		Image.create_from_data(S, S, false, Image.FORMAT_L8, m).save_png(mask_path)
	var n := float(S * S)
	return [c[0] / n, c[1] / n, c[2] / n]


## По правилам: деревья в квадрате и доля клеток 1 м под кругами крон.
func _rules_cover(tr: TerraFloraTrees, c: Vector2) -> void:
	var rect := Rect2(c - Vector2(HALF, HALF), Vector2(HALF, HALF) * 2.0)
	var N := int(HALF * 2.0)
	var ha := rect.get_area() / 10000.0
	for layers in [[TerraFloraRules.CANOPY], [TerraFloraRules.CANOPY, TerraFloraRules.POLE]]:
		var grid := PackedByteArray()
		grid.resize(N * N)
		var trees: Array = tr.cpu_trees(rect.grow(15.0), (layers as Array).duplicate())
		var inside := 0
		var sr := 0.0
		var sh := 0.0
		var by_id := {}
		for t in trees:
			var e: Dictionary = tr.variant(int(t["sv"]))
			var p: Vector2 = t["p"]
			var r := float(e.get("crown_r", 0.0)) * TerraFloraTrees.CROWN_R_K * float(t["s"])
			if rect.has_point(p):
				inside += 1
				sr += r
				sh += float(e["H"]) * float(t["s"])
				by_id[e["id"]] = int(by_id.get(e["id"], 0)) + 1
			var q := p - rect.position
			for z in range(maxi(0, int(q.y - r)), mini(N, int(q.y + r) + 1)):
				for x in range(maxi(0, int(q.x - r)), mini(N, int(q.x + r) + 1)):
					if Vector2(x + 0.5, z + 0.5).distance_squared_to(q) <= r * r:
						grid[z * N + x] = 1
		var cov := 0
		for v in grid:
			cov += v
		_head("  правила, %s: %d шт. (%.0f на га), круги крон закрывают %.1f %%; средний радиус круга %.2f м, высота %.1f м" % [
			"полог" if layers.size() == 1 else "полог + жердняк", inside, inside / ha, 100.0 * cov / float(N * N),
			sr / maxf(1.0, inside), sh / maxf(1.0, inside)])
		if layers.size() == 1:
			_head("    виды: %s" % str(by_id))


func _find_core(rules: TerraFloraRules, smp: Callable, c: Vector2, biome: String) -> Variant:
	var bi := -1
	for i in rules.biomes.size():
		if str(rules.biomes[i]["id"]) == biome:
			bi = i
	if bi < 0:
		return null
	for k in 40000:
		var a := k * 2.39996
		var p := c + Vector2(cos(a), sin(a)) * 25.0 * sqrt(float(k))
		var ok := true
		for q in [Vector2.ZERO, Vector2(70, 0), Vector2(-70, 0), Vector2(0, 70), Vector2(0, -70)]:
			var hg: Vector3 = smp.call(p.x + q.x, p.y + q.y)
			if is_nan(hg.x) or hg.x < 3.0 or rules.biome_probs(rules.inputs_at(p.x + q.x, p.y + q.y, hg))[bi] < 0.9:
				ok = false
				break
		if ok:
			return p
	return null


func _biome_at(rules: TerraFloraRules, smp: Callable, p: Vector2) -> String:
	var hg: Vector3 = smp.call(p.x, p.y)
	if is_nan(hg.x):
		return "?"
	var pr := rules.biome_probs(rules.inputs_at(p.x, p.y, hg))
	var parts := []
	for i in rules.biomes.size():
		if pr[i] > 0.05:
			parts.append("%s %.2f" % [str(rules.biomes[i]["id"]), pr[i]])
	return ", ".join(parts)


func _restore(tr: TerraFloraTrees) -> void:
	tr.lod_pixels = _o["lod"]
	tr.voxel_px = _o["vpx"]
	tr.far_thin = _o["thin"]
	tr.far_coarse = _o["coarse"]
	if tr.impostors != _o["imp"]:
		tr.impostors = _o["imp"]
	tr.slot_mask = ALL_SLOTS
	tr.layer_mask = _o["layers"]


func _run() -> void:
	var t_start := Time.get_ticks_msec()
	while _g == null or not _g.built:
		await process_frame
	var tr: TerraFloraTrees = _g.forest.trees if _g.forest else null
	if tr == null:
		_head("FAIL: нет деревьев флоры")
		_done = true
		return
	var tl := 0
	while _left(tr) != "" and Time.get_ticks_msec() - t_start < 900000:
		await process_frame
		if Time.get_ticks_msec() - tl > 10000:
			tl = Time.get_ticks_msec()
			print("  … лес строится: %s" % _left(tr))
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	if get_root().get("dynamic_resolution_enabled") == true:
		get_root().set("dynamic_resolution_enabled", false)
	var eye := _g.player.global_position + Vector3(0, 1.65, 0)
	var fwd3 := Vector3(StandGame.SUMMIT.x - eye.x, 0, StandGame.SUMMIT.z - eye.z).normalized()
	var fwd := Vector2(fwd3.x, fwd3.z)
	_g.toggle_free_cam()
	var cam := _g.free_cam
	cam.set_process_unhandled_input(false)
	cam.set_process(false)
	_g.set_process_unhandled_input(false)
	var gr: TerraGrass = _g.forest.grass
	_o = {"lod": tr.lod_pixels, "vpx": tr.voxel_px, "thin": tr.far_thin, "coarse": tr.far_coarse, "imp": tr.impostors,
		"layers": tr.layer_mask, "fov": cam.fov}
	var ws := DisplayServer.window_get_size()
	_head("Покрытие кронами сверху, стенд «Фудзи» · окно %dx%d · качество %d" % [ws.x, ws.y, StandSettings.quality])
	_head("деревья: пороги %s пикс., воксель %.2f пикс., прореживание дальних %s, грубее вдали ×%.2f, импостеры %s, вариантов %d" % [
		str(tr.lod_pixels), tr.voxel_px, str(tr.far_thin), tr.far_coarse, str(tr.impostors), tr._sv.size()])
	var rules := tr.rules
	var ly: Dictionary = rules.data.get("layers", {})
	_head("правила «%s»: ярусы %s" % [rules.id, str(ly.get("canopy", "?"))])
	var smp := TerraFloraRules.world_sampler(_g.terrain.world, rules.bio_level)
	var c0 := Vector2(eye.x, eye.z)
	var spots := [["view3", c0 + fwd * 150.0]]
	for b in ["broadleaf", "mixed", "conifer"]:
		var p = _find_core(rules, smp, c0, b)
		if p == null:
			_head("ядро пояса %s не найдено в 5 км от точки появления" % b)
		else:
			spots.append([b, p])
	if OS.get_environment("SPOTS") != "":
		var want := OS.get_environment("SPOTS").split(",")
		spots = spots.filter(func(s): return s[0] in want)
	var vp0: float = _o["vpx"]
	var thin0: Vector3 = _o["thin"]
	var BIG := 1.0e6
	# [имя, пороги LOD, воксель, прореживание, грубее вдали, импостеры, показывать]
	var phases := [
		["none0", _o["lod"], vp0, thin0, _o["coarse"], _o["imp"], false],
		["mesh0", Vector4(0.5, 0.4, 0.3, 0.2), vp0, Vector3(0, thin0.y, 1), 1.0, _o["imp"], true],
		["mesh2", Vector4(BIG, BIG * 0.5, 0.3, 0.2), vp0, Vector3(0, thin0.y, 1), 1.0, false, true],
		["impostor", Vector4(BIG, BIG * 0.5, 0.3, 0.2), vp0, Vector3(0, thin0.y, 1), 1.0, true, true],
		["vox_x1", Vector4(BIG, BIG * 0.5, BIG * 0.25, 0.2), vp0, Vector3(0, thin0.y, 1), 1.0, _o["imp"], true],
		["vox_x4", Vector4(BIG, BIG * 0.5, BIG * 0.25, 0.2), vp0 * 4.0, Vector3(0, thin0.y, 1), 1.0, _o["imp"], true],
		["vox_x16", Vector4(BIG, BIG * 0.5, BIG * 0.25, 0.2), vp0 * 16.0, Vector3(0, thin0.y, 1), 1.0, _o["imp"], true],
		["vox_x1_thin", Vector4(BIG, BIG * 0.5, BIG * 0.25, 0.2), vp0, Vector3(BIG, thin0.y, 1), 1.0, _o["imp"], true],
		["vox_x16_thin", Vector4(BIG, BIG * 0.5, BIG * 0.25, 0.2), vp0 * 16.0, Vector3(BIG, thin0.y, 1), 1.0, _o["imp"], true],
		["asis", _o["lod"], vp0, thin0, _o["coarse"], _o["imp"], true],
		["none1", _o["lod"], vp0, thin0, _o["coarse"], _o["imp"], false],
	]
	for sp in spots:
		var c: Vector2 = sp[1]
		var hg: Vector3 = smp.call(c.x, c.y)
		var gy := hg.x
		_head("")
		_head("МЕСТО %s: (%.0f, %.0f), земля %.0f м, до точки появления %.0f м; пояса: %s" % [sp[0], c.x, c.y, gy,
			c.distance_to(c0), _biome_at(rules, smp, c)])
		# сверху
		cam.fov = rad_to_deg(2.0 * atan(HALF / CAM_H))
		cam.global_position = Vector3(c.x, gy + CAM_H, c.y)
		cam.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
		if gr:
			gr.visible = false
		tr.layer_mask = (1 << TerraFloraRules.CANOPY) | (1 << TerraFloraRules.POLE)
		tr.slot_mask = 0
		for i in 240:
			await process_frame            # рельеф под камерой
		await _settle()
		_rules_cover(tr, c)
		_head("  сверху (полог + жердняк; доля пикселей, изменённых деревьями; пороги %s из 255):" % str(THR))
		var ref: Image = null
		for ph in phases:
			tr.lod_pixels = ph[1]
			tr.voxel_px = ph[2]
			tr.far_thin = ph[3]
			tr.far_coarse = ph[4]
			if tr.impostors != ph[5]:
				tr.impostors = ph[5]
			tr.slot_mask = (ALL_SLOTS & ~SH_SLOTS) if ph[6] else 0
			var ok: bool = await _settle()
			tr._update_stats_now()
			var img: Image = await _grab(true)
			img.save_png(DIR.path_join("%s_top_%s.png" % [sp[0], ph[0]]))
			if ref == null:
				ref = img
				continue
			var cv := _cover(img, ref, DIR.path_join("%s_mask_%s.png" % [sp[0], ph[0]]) if ph[6] else "")
			var bs = tr.stats.get("by_slot", [])
			_head("    %-13s %5.1f / %5.1f / %5.1f %%   в кадре по представлениям %s%s" % [ph[0], cv[0] * 100.0, cv[1] * 100.0,
				cv[2] * 100.0, str(bs), "" if ok else "  (не устоялось)"])
		_restore(tr)
		# вдоль леса с 60 м
		cam.fov = _o["fov"]
		if gr:
			gr.visible = true
		var cp := c - fwd * 250.0
		var hc: Vector3 = smp.call(cp.x, cp.y)
		var tg := c + fwd * 150.0
		cam.global_position = Vector3(cp.x, (gy if is_nan(hc.x) else maxf(hc.x, gy)) + 60.0, cp.y)
		cam.look_at(Vector3(tg.x, gy, tg.y))
		for i in 120:
			await process_frame
		await _settle()
		tr._update_stats_now()
		(await _grab(false)).save_png(DIR.path_join("%s_far_asis.png" % sp[0]))
		_head("  с высоты 60 м, как в настройках: по представлениям %s" % str(tr.stats.get("by_slot", [])))
		tr.far_thin = Vector3(0, thin0.y, 1)
		tr.far_coarse = 1.0
		await _settle()
		tr._update_stats_now()
		(await _grab(false)).save_png(DIR.path_join("%s_far_nothin.png" % sp[0]))
		_head("  с высоты 60 м, без прореживания дальних: по представлениям %s" % str(tr.stats.get("by_slot", [])))
		_restore(tr)
	_head("")
	_head("готово за %.0f с" % ((Time.get_ticks_msec() - t_start) / 1000.0))
	_g.queue_free()
	_done = true
