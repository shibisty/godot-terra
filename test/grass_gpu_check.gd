extends SceneTree
## VP4: проверка травы на GPU (TerraGrass, путь GPU) — нужен RenderingDevice (окно):
##   xvfb-run -a -s "-screen 0 960x540x24" godot --resolution 960x540 --path . -s test/grass_gpu_check.gd
## Мир в памяти (холмы), луг ковром (grass_meadow 0.75 + sedge 0.2, шаг 0.45 м), радиус 60 м. Проверки:
## та же камера — те же растения; камера сдвинулась — растения на тех же местах мира; густота у камеры — по шагу и долям
## состава, дальше — по закону густоты; доли видов; отсечение по пирамиде видимости уменьшает число; нет сборки клеток
## на ЦП; дальше радиуса и LOD 0 дальше near — нет; ёмкости хватает. В конце — PASS / FAIL.

const STEP := 0.45
const P_GRASS := 0.75
const P_SEDGE := 0.2

var _t: TerraTerrain
var _cam: Camera3D
var _f: TerraForest
var _g: TerraGrass
var _n := 0
var _phase := 0
var _fails := 0
var _c := Vector3.ZERO
var _wait := 0


func _init() -> void:
	var root := Node3D.new()
	get_root().add_child(root)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, -30, 0)
	root.add_child(sun)
	_t = TerraTerrain.new()
	_t.world = TerraWorld.create_memory({"spacing": 1.0, "levels": 6, "generator": {"type": "noise", "seed": 3,
		"continent_amp": 0.0, "mountain_amp": 0.0, "hills_amp": 8.0, "hills_freq": 0.004, "detail_amp": 0.3}})
	_t.surface_library = _light_library()
	_t.use_zones = false            # без пресета ландшафта (он ставит библиотеку с атласами лаборатории)
	root.add_child(_t)
	_cam = Camera3D.new()
	_cam.far = 5000.0
	root.add_child(_cam)
	_cam.make_current()
	if RenderingServer.get_rendering_device() == null:
		print("SKIP: нет RenderingDevice (нужно окно: xvfb-run …)")
		quit(0)


func _ok(cond: bool, what: String) -> void:
	print(("  ok   " if cond else "  FAIL ") + what)
	if not cond:
		_fails += 1


func _process(_d: float) -> bool:
	_n += 1
	if _n > 4000:
		print("FAIL: timeout (phase %d)" % _phase)
		quit(1)
		return true
	match _phase:
		0:
			var g = _t.raycast_local(Vector3(0, 9000, 0), Vector3.DOWN, 30000.0)
			if g == null:
				return false
			_c = g
			_look(Vector3(0, 1.6, 0), 0.0, -25.0)
			_f = TerraForest.new()
			_t.add_child(_f)
			var z := _f.add_zone({"species": [{"id": "grass_meadow", "p": P_GRASS}, {"id": "sedge", "p": P_SEDGE}],
				"min_dist": STEP, "max_dist": STEP * 2.0, "carpet": true, "age": [0.6, 1.0], "vitality": [0.7, 1.0],
				"variants": 3, "seed": 5})
			z.paint(_c.x, _c.z, 120.0, true)
			_g = _f.grass
			_g.mode = 2
			_g.radius = 60.0
			_g.near = 10.0
			_g.mid = 22.0
			_phase = 1
			_wait = _n
		1:
			# высоты на GPU залиты, перегенерация прошла; ждём, пока число растений устоится
			if _n - _wait < 30 or _g.gpu_runs == 0:
				return false
			_phase = 2
		2:
			_checks()
			print("PASS" if _fails == 0 else "FAIL (%d)" % _fails)
			quit(0 if _fails == 0 else 1)
			return true
	return false


## Камера: точка над землёй (dy — над рельефом в точке), курс и наклон, °.
func _look(off: Vector3, yaw: float, pitch: float) -> void:
	var p := _c + Vector3(off.x, 0.0, off.z)
	var g = _t.raycast_local(Vector3(p.x, 9000, p.z), Vector3.DOWN, 30000.0)
	if g != null:
		p = g
	_cam.global_position = p + Vector3(0, off.y, 0)
	_cam.rotation_degrees = Vector3(pitch, yaw, 0.0)


## Перегенерировать на текущей камере (кадр) и прочесть с GPU.
func _read() -> Dictionary:
	_g.gpu_refresh()
	_g._process(0.0)
	return _g.debug_read(true)


func _key(p: Vector3) -> Vector3i:
	return Vector3i(roundi(p.x * 1000.0), roundi(p.y * 1000.0), roundi(p.z * 1000.0))


func _keys(pts: Array) -> Dictionary:
	var out := {}
	for e in pts:
		out[_key(e[0])] = e
	return out


func _inside(cam_xf: Transform3D, fov: float, aspect: float, p: Vector3, inner_deg: float) -> bool:
	var l := cam_xf.affine_inverse() * p
	if l.z > -0.5:
		return false
	var tv := tan(deg_to_rad(fov * 0.5 - inner_deg))
	var th := tan(atan(tan(deg_to_rad(fov * 0.5)) * aspect) - deg_to_rad(inner_deg))
	return absf(l.x / -l.z) < th and absf(l.y / -l.z) < tv


func _checks() -> void:
	var vs := _cam.get_viewport().get_visible_rect().size
	var aspect := vs.x / vs.y
	print("VP4 grass GPU check: groups %d, runs %d" % [_g._groups.size(), _g.gpu_runs])
	_ok(_g.gpu_active(), "путь GPU включён")
	# 1. та же камера — те же растения
	var t0 := Time.get_ticks_usec()
	var a := _read()
	var b := _read()
	print("  read %.1f ms, plants %d (overflow %d)" % [(Time.get_ticks_usec() - t0) / 2000.0, a["total"], a["overflow"]])
	_ok(int(a["total"]) > 500, "растения есть (%d)" % a["total"])
	var ka := _keys(a["points"])
	var kb := _keys(b["points"])
	var same := ka.size() == kb.size()
	if same:
		for k in ka:
			if not kb.has(k) or int(ka[k][3]) != int(kb[k][3]) or str(ka[k][4]) != str(kb[k][4]):
				same = false
				break
	_ok(same, "та же камера — те же места, виды и LOD (%d / %d)" % [ka.size(), kb.size()])
	_ok(int(a["overflow"]) == 0, "ёмкости групп хватает")
	# 2. камера сдвинулась (без поворота) — растения у камеры на тех же местах мира
	var xa := _cam.global_transform
	var fa := _g.global_transform.affine_inverse()
	_look(Vector3(2.3, 1.6, 1.7), 0.0, -25.0)
	var xb := _cam.global_transform
	var c := _read()
	var kc := _keys(c["points"])
	var na := 0
	var miss := 0
	for k in ka:
		var p: Vector3 = ka[k][0]
		var gp := _g.global_transform * p
		if gp.distance_to(xa.origin) < 5.8 and gp.distance_to(xb.origin) < 5.8 and _inside(xa, _cam.fov, aspect, gp, 3.0) \
				and _inside(xb, _cam.fov, aspect, gp, 3.0):
			na += 1
			if not kc.has(k):
				miss += 1
	var nb := 0
	var extra := 0
	for k in kc:
		var gp := _g.global_transform * (kc[k][0] as Vector3)
		if gp.distance_to(xa.origin) < 5.8 and gp.distance_to(xb.origin) < 5.8 and _inside(xa, _cam.fov, aspect, gp, 3.0) \
				and _inside(xb, _cam.fov, aspect, gp, 3.0):
			nb += 1
			if not ka.has(k):
				extra += 1
	_ok(na > 40 and miss == 0 and extra == 0, "сдвиг камеры 2.9 м — те же растения в общей области (%d / %d, нет %d, лишних %d)" % [na, nb, miss, extra])
	# 3. густота и доли видов (без отсечения): у камеры — полная, дальше — по закону; виды — по долям
	_look(Vector3(0, 1.6, 0), 0.0, -25.0)
	_g.frustum_cull = false
	var d := _read()
	var cp := _g.to_local(_cam.global_position)
	var n_in := 0
	var n_ring := 0
	var n_far := 0
	var lod0_far := 0
	var by := {}
	for e in d["points"]:
		var p: Vector3 = e[0]
		var r := Vector2(p.x - cp.x, p.z - cp.z).length()
		var r3 := p.distance_to(cp)
		if r < 6.0:
			n_in += 1
		if r >= 32.0 and r < 42.0:
			n_ring += 1
		if r3 > _g.radius + 0.01:
			n_far += 1
		if int(e[3]) == 0 and r > _g.near * 1.41:
			lod0_far += 1
		by[e[4]] = int(by.get(e[4], 0)) + 1
	var dens := 1.0 / (STEP * STEP)
	var exp_in := PI * 36.0 * dens * (P_GRASS + P_SEDGE)
	_ok(absf(n_in / exp_in - 1.0) < 0.08, "густота у камеры (r < 6 м): %d, ожидалось %.0f" % [n_in, exp_in])
	var exp_ring := 0.0
	for i in 40:
		var rr := 32.0 + (i + 0.5) * 0.25
		exp_ring += _g._keep(rr) * TAU * rr * 0.25
	exp_ring *= dens * (P_GRASS + P_SEDGE) * _g._dens_k
	_ok(absf(n_ring / exp_ring - 1.0) < 0.1, "густота в кольце 32–42 м по закону: %d, ожидалось %.0f" % [n_ring, exp_ring])
	var ns := float(by.get("sedge", 0))
	var ng := float(by.get("grass_meadow", 0))
	var share := ns / maxf(1.0, ns + ng)
	_ok(absf(share - P_SEDGE / (P_GRASS + P_SEDGE)) < 0.02, "доля осоки %.3f, ожидалось %.3f" % [share, P_SEDGE / (P_GRASS + P_SEDGE)])
	_ok(n_far == 0, "дальше радиуса — нет (%d)" % n_far)
	_ok(lod0_far == 0, "LOD 0 — только ближе near (%d дальше)" % lod0_far)
	# 3а. высота растений — как у клеток ЦП (TerraWorld.height_at, уровень 0)
	var oy := float(_t.local_to_world(Vector3.ZERO)[1])
	var dh_max := 0.0
	var dh_sum := 0.0
	var nh := 0
	for i in range(0, d["points"].size(), maxi(1, d["points"].size() / 400)):
		var p: Vector3 = d["points"][i][0]
		var w := _t.local_to_world(Vector3(p.x, 0.0, p.z))
		var hv := float(_t.world.height_at(w[0], w[2], 0, -1, false))
		if is_nan(hv):
			continue
		var dh := p.y - (hv - oy)
		dh_max = maxf(dh_max, absf(dh))
		dh_sum += dh
		nh += 1
	_ok(nh > 100 and dh_max < 0.05, "высота с GPU = высота ЦП: макс. расхождение %.3f м, среднее %.3f м (%d точек)" % [dh_max,
		dh_sum / maxf(1, nh), nh])
	# 4. отсечение уменьшает число
	_g.frustum_cull = true
	var e := _read()
	_ok(int(e["total"]) < int(d["total"]) * 0.6, "отсечение: %d в пирамиде против %d всего" % [e["total"], d["total"]])
	# 5. на ЦП клетки не строились
	_ok(_g.cells_built == 0 and _g._cells.is_empty(), "клеток на ЦП: %d" % _g.cells_built)
	# 6. оценка без чтения — порядок верный
	_g.readback = false
	_g._estimate(_cam, _g.global_transform.affine_inverse() * _cam.global_transform)
	_ok(_g.instances > int(e["total"]) * 0.5 and _g.instances < int(e["total"]) * 2.0,
		"оценка instances %d при %d на деле" % [_g.instances, e["total"]])
	# 7. тень крон: под кроной реже (shade_k 0.7: у ствола остаётся ~30 %)
	_g.frustum_cull = false
	var tc := cp + Vector3(6.0, 0.0, -6.0)
	_g.crowns_override = [[tc.x, tc.z, 5.0]]
	_g.invalidate(Rect2())
	var s := _read()
	_g.crowns_override = []
	_g.invalidate(Rect2())
	var n_open := 0
	var n_sh := 0
	for q in d["points"]:
		if Vector2((q[0] as Vector3).x - tc.x, (q[0] as Vector3).z - tc.z).length() < 2.0:
			n_open += 1
	for q in s["points"]:
		if Vector2((q[0] as Vector3).x - tc.x, (q[0] as Vector3).z - tc.z).length() < 2.0:
			n_sh += 1
	# у ствола sh = 1 − (d/r)², d < 2 м при r = 5: среднее sh ≈ 0.92 → остаётся 1 − 0.7·0.92 ≈ 0.36
	_ok(n_open > 30 and absf(float(n_sh) / n_open - 0.36) < 0.12, "тень кроны: под кроной %d против %d без неё" % [n_sh, n_open])
	_g.frustum_cull = true
	# 8. время года и ветер — в экземплярах групп
	_f.season = 0.31
	var inst: RID = _g._groups[0]["inst"]
	var ps: Vector4 = RenderingServer.instance_geometry_get_shader_parameter(inst, &"plant_state")
	_ok(absf(ps.y - 0.31) < 1e-4, "время года → группы травы (%.2f)" % ps.y)
	var gs := 0
	for g in _g._groups:
		if int(g["cap"]) > 0:
			gs += 1
	print("  групп с ёмкостью %d (вызовов ≈ групп × поверхностей), ёмкость всего %d" % [gs, _sum_cap()])
	_shadow_checks(e)


## VP4.1: тень травы — группы «только тень»: ближе shadow_dist (3D) во все стороны, подмножество видимых растений
## (то же место), густота по shadow_lod; видимые (и LOD 0) отсекаются пирамидой и с тенями; рамки групп тесные.
func _shadow_checks(culled_no_shadow: Dictionary) -> void:
	_g.cast_shadows = true
	_g._process(0.0)                  # раскладка групп с тенью
	var a := _read()
	var cp := _g.to_local(_cam.global_position)
	_ok(int(a["total"]) == int(culled_no_shadow["total"]),
		"видимые с тенью = без тени (LOD 0 тоже отсекается): %d / %d" % [a["total"], culled_no_shadow["total"]])
	var sd := _g.shadow_dist * 1.4         # граница тени — с разбросом ±40 %, по горизонтали
	var far := 0
	var n_in := 0
	var behind := 0
	var fwd := -_cam.global_transform.basis.z
	for e in a["shadow_points"]:
		var p: Vector3 = e[0]
		if Vector2(p.x - cp.x, p.z - cp.z).length() > sd + 0.01 or absf(p.y - cp.y) > _g.shadow_dist * 2.8:
			far += 1
		if Vector2(p.x - cp.x, p.z - cp.z).length() < 6.0:
			n_in += 1
		if (_g.global_transform * p - _cam.global_position).dot(fwd) < -1.0:
			behind += 1
	var exp_in: float = PI * 36.0 / (STEP * STEP) * (P_GRASS + P_SEDGE) * _g.shadow_density
	_ok(int(a["shadow_total"]) > 100 and far == 0, "тень: %d растений, дальше %.0f м — %d" % [a["shadow_total"], sd, far])
	_ok(absf(n_in / exp_in - 1.0) < 0.1, "тень: густота у камеры (r < 6 м) %d, ожидалось %.0f (доля %.2f)" % [n_in,
		exp_in, _g.shadow_density])
	_ok(behind > int(a["shadow_total"]) / 4, "тень: и сзади камеры (%d из %d)" % [behind, a["shadow_total"]])
	# тень — те же места, что у видимых растений (без отсечения пирамидой)
	_g.frustum_cull = false
	var b := _read()
	var kv := _keys(b["points"])
	var miss := 0
	for e in b["shadow_points"]:
		if not kv.has(_key(e[0])):
			miss += 1
	_ok(miss == 0 and b["shadow_points"].size() > 100, "тень — подмножество видимых растений (нет у видимых: %d из %d)" % [miss,
		b["shadow_points"].size()])
	# рамки групп: все растения группы внутри (оси узла травы)
	# (точки — без номера группы: по виду и LOD; рамки одного LOD у вариантов одинаковые)
	var out := 0
	for g in _g._groups:
		if int(g["cap"]) <= 0 or not g.has("aabb"):
			continue
		var bb: AABB = g["aabb"]
		var sh: bool = g.get("shadow", false)
		for e in (b["shadow_points"] if sh else b["points"]):
			if not sh and int(e[3]) != int(g["lod"]):
				continue
			if str(e[4]) != str(g["sp"]):
				continue
			if not bb.grow(0.01).has_point(e[0]):
				out += 1
	_ok(out == 0, "рамки групп охватывают свои растения (вне рамки: %d)" % out)
	# shadow_dist = near, доля 1 — тень ровно у видимых LOD 0 (как прежняя тень LOD 0, только сетка проще; по высоте —
	# в пределе 2.8 · shadow_dist: редкие растения со сбитой высотой у краёв тайлов 256 м — не в счёт)
	var sd0 := _g.shadow_dist
	_g.shadow_dist = _g.near
	_g._process(0.0)
	var c := _read()
	var k0 := {}
	for e in c["points"]:
		if int(e[3]) == 0 and absf((e[0] as Vector3).y - cp.y) < _g.near * 2.8:
			k0[_key(e[0])] = true
	var same := 0
	for e in c["shadow_points"]:
		same += int(k0.has(_key(e[0])))
	_ok(same == k0.size() and same == c["shadow_points"].size(), "shadow_dist = near — тень ровно у видимых LOD 0 (%d / %d / %d)" % [
		same, k0.size(), c["shadow_points"].size()])
	_g.shadow_dist = sd0
	_g.frustum_cull = true
	_g.cast_shadows = false
	_g._process(0.0)


func _sum_cap() -> int:
	var s := 0
	for g in _g._groups:
		s += int(g["cap"])
	return s


## Лёгкая библиотека поверхностей (сервер 8 ГБ): процедурные текстуры без атласов лаборатории и слоёв деталей.
static func _light_library() -> TerraSurfaceLibrary:
	var lib := TerraSurfaceLibrary.default_library()
	lib.auto_details = false
	lib.micro_size = 256
	lib.wang_size = 2048
	for s in lib.surfaces:
		s.use_preset_material = false
	return lib
