@tool
@icon("res://addons/terra_water/icon_water.svg")
class_name TerraPuddles
extends TerraWaterBody
## WT5: лужи на участке size (м, вокруг узла) - сами в мелких впадинах подробного рельефа после дождя: впадины
## (Priority-Flood по сетке cell м) глубиной min_depth..max_depth и площадью до max_area налиты на долю fill от дна
## до перелива; fill - вручную или по влажности рельефа (TerraTerrain.wetness, follow_wetness). Гладь плоская, без
## FFT-волн; дождь - рябь от капель (rain). Все лужи участка - один меш (у каждой свой уровень).

## Участок, м (x, z) вокруг узла.
@export var size := Vector2(40.0, 40.0):
	set(v):
		size = Vector2(maxf(v.x, 1.0), maxf(v.y, 1.0))
		request_rebuild()
## Шаг сетки, м.
@export_range(0.1, 4.0, 0.05) var cell := 0.5:
	set(v):
		cell = maxf(v, 0.05)
		request_rebuild()
## Лужа - впадина глубже этого, м.
@export_range(0.0, 1.0, 0.005) var min_depth := 0.02:
	set(v):
		min_depth = v
		request_rebuild()
## ...и мельче этого, м (глубже - уже пруд: TerraLake).
@export_range(0.01, 5.0, 0.01) var max_depth := 0.6:
	set(v):
		max_depth = v
		request_rebuild()
## Наибольшая площадь впадины, м².
@export_range(0.1, 2000.0, 0.1, "exp") var max_area := 120.0:
	set(v):
		max_area = v
		request_rebuild()
## Налито: доля от дна до перелива 0..1 (сколько было дождя).
@export_range(0.0, 1.0, 0.01) var fill := 0.7:
	set(v):
		fill = clampf(v, 0.0, 1.0)
		request_rebuild()
## Налито - по влажности рельефа (TerraTerrain.wetness: 0 - сухо, луж нет).
@export var follow_wetness := false:
	set(v):
		follow_wetness = v
		request_rebuild()

## 15.11: налито — по состоянию луж рельефа (TerraTerrain.puddle: погода копит их от ливней, уходят медленнее плёнки);
## рябь дождя — по TerraTerrain.rain_rate. Важнее follow_wetness.
@export var follow_puddle := false:
	set(v):
		follow_puddle = v
		request_rebuild()
## 15.11: участок едет за камерой (сдвиг на шаг recenter_step м, когда камера отошла на 15 % участка).
@export var follow_camera := false
@export_range(4.0, 128.0, 1.0) var recenter_step := 16.0

## 15.11: водосбор: слой дождя (мм) при puddle = 1 и доля стока. Заполнение каждой впадины — по объёму: слой * сток * водосбор
## (D8-накопление по склону) / ёмкость до перелива; больше водосбор при малой ёмкости — полная раньше.
@export_range(1.0, 200.0, 1.0) var rain_full_mm := 25.0
@export_range(0.05, 1.0, 0.05) var runoff := 0.3
## 15.11: карта влаги окрестности в шейдер рельефа (сток, вода, край, ложбины), чтобы шейдерные лужи копились там же.
@export var feed_terrain := true

const MAX_N := 513

var grid: TerraWaterGrid = null
var levels := PackedFloat32Array()      ## уровень воды по клеткам (NaN - сухо)
var list: Array = []                    ## лужи: {level, bottom, spill, area, depth, center (оси рельефа)}
var _wet_seen := -1.0
var _sig_seen := 0.0
var _cache := {}                        ## сетка высот и сток участка (не пересчитываются, пока участок на месте)


func _init() -> void:
	preset = "biebrza"
	rain = 0.3


func kind() -> String:
	return "puddle"


## Сколько налито: вручную или по влажности рельефа.
func fill_amount() -> float:
	if follow_puddle:
		var tp := terrain()
		return clampf(tp.puddle, 0.0, 1.0) if tp != null else 0.0
	if follow_wetness:
		var t := terrain()
		return clampf(t.wetness, 0.0, 1.0) if t != null else 0.0
	return fill


func _make_job() -> Dictionary:
	var w := world()
	if w == null:
		return {}
	var fp := frame_position()
	var nx := clampi(int(ceil(size.x / cell)) + 1, 3, MAX_N)
	var nz := clampi(int(ceil(size.y / cell)) + 1, 3, MAX_N)
	var x0 := snappedf(fp.x - size.x * 0.5, cell)
	var z0 := snappedf(fp.z - size.y * 0.5, cell)
	var job := TerraWaterGrid.make_job(w, x0, z0, cell, nx, nz, origin_offset())
	job["fill"] = fill_amount()
	job["rain_m"] = rain_full_mm * 0.001 if follow_puddle else -1.0
	var tp := terrain()
	job["pk"] = tp.puddle_k.duplicate() if follow_puddle and tp != null and tp.puddle_k.size() == 3 else []
	job["perm_at"] = tp.porosity_at if tp != null else Callable()
	_sig_seen = _pk_sig()
	job["p"] = [min_depth, max_depth, max_area]
	_wet_seen = job["fill"]
	return job


func _compute(j: Dictionary) -> void:
	var key := [j["x0"], j["z0"], j["nx"], j["nz"], j["step"], j["origin"]]
	if _cache.is_empty() or _cache["key"] != key:
		var gg := TerraWaterGrid.build_job(j)
		var fl := TerraWaterFlood.flow_accum(gg.h, gg.nx, gg.nz, gg.step)
		_cache = {"key": key, "g": gg, "flow": fl, "rills": _rill_acc(gg, j["origin"])}
	var g: TerraWaterGrid = _cache["g"]
	var flow: Dictionary = _cache["flow"]
	var p: Array = j["p"]
	var pl: Array
	if float(j["rain_m"]) >= 0.0:
		var pk: Array = j["pk"]
		if pk.is_empty():
			# без классов грунта: слой по общему fill, возраст и цветение — нет
			pl = TerraWaterFlood.puddles_rain(g.h, g.nx, g.nz, g.step, p[0], p[1], p[2], float(j["rain_m"]) * float(j["fill"]), runoff, flow)
		else:
			pl = TerraWaterFlood.puddles_rain(g.h, g.nx, g.nz, g.step, p[0], p[1], p[2], j["rain_m"], runoff, flow, pk,
					j["perm_at"], g.x0, g.z0)
	else:
		pl = TerraWaterFlood.puddles(g.h, g.nx, g.nz, g.step, p[0], p[1], p[2], j["fill"])
	var lv := PackedFloat32Array()
	lv.resize(g.nx * g.nz)
	lv.fill(NAN)
	var m := PackedByteArray()
	m.resize(g.nx * g.nz)
	var qa := PackedVector2Array()          # цветение и «осевшесть» (возраст/72 ч) по клеткам луж
	qa.resize(g.nx * g.nz)
	var out := []
	for d in pl:
		var c := Vector2.ZERO
		var qd := Vector2(float(d.get("bloom", 0.0)), clampf(float(d.get("age", 0.0)) / 72.0, 0.0, 1.0))
		for k in d["cells"]:
			m[k] = 1
			lv[k] = d["level"]
			qa[k] = qd
			c += g.point(k % g.nx, k / g.nx)
		c /= maxf((d["cells"] as PackedInt32Array).size(), 1)
		out.append({"level": d["level"], "bottom": d["bottom"], "spill": d["spill"], "area": d["area"],
			"depth": d["depth"], "center": c, "catch": d.get("catch", 0.0), "vf": d.get("vf", 0.0), "perm": d.get("perm", 0.5),
			"age": d.get("age", 0.0), "bloom": d.get("bloom", 0.0)})
	# WT1: растр для карты воды (мир)
	var o: Vector3 = j["origin"]
	var rl := lv.duplicate()
	for k in rl.size():
		if not is_nan(rl[k]):
			if g.h[k] >= rl[k]:
				rl[k] = NAN
			else:
				rl[k] += o.y
	j["raster"] = TerraWaterMap.make_raster(rl, g.nx, g.nz, g.step, g.x0 + o.x, g.z0 + o.z)
	# уровни вершин: у сухих соседей луж - уровень лужи (меш заходит под землю на клетку)
	var vl := lv.duplicate()
	for k in g.nx * g.nz:
		if m[k] == 0:
			continue
		var i := k % g.nx
		var jj := k / g.nx
		for dj in range(-1, 2):
			for di in range(-1, 2):
				var ii := i + di
				var kj := jj + dj
				if ii < 0 or kj < 0 or ii >= g.nx or kj >= g.nz:
					continue
				var kk := kj * g.nx + ii
				if m[kk] == 0 and (is_nan(vl[kk]) or vl[kk] < lv[k]):
					vl[kk] = lv[k]
					qa[kk] = qa[k]
	for k in vl.size():
		if is_nan(vl[k]):
			vl[k] = 0.0
	if feed_terrain:
		j["wet_map"] = _wet_map(g, flow, m, _cache["rills"])
	j["grid"] = g
	j["levels"] = lv
	j["list"] = out
	j["arrays"] = TerraWaterFlood.mesh_arrays(g, m, 0.0, vl, qa)


func _apply(job: Dictionary) -> void:
	if job.has("grid"):
		grid = job["grid"]
		levels = job["levels"]
		list = job["list"]
		var a := 0.0
		for d in list:
			a += float(d["area"])
		stats = {"count": list.size(), "area": a, "fill": job["fill"]}
		_set_mesh(job["arrays"], 0.5)
		_feed(job, grid)
	else:
		grid = null
		levels = PackedFloat32Array()
		list = []
		stats = {}
		_set_mesh([])
	super._apply(job)


func _process(delta: float) -> void:
	if follow_puddle:
		var tp := terrain()
		if tp != null:
			rain = clampf(tp.rain_rate, 0.0, 1.0)
	if follow_camera and is_inside_tree() and not Engine.is_editor_hint():
		var cam := get_viewport().get_camera_3d()
		if cam != null:
			var c := cam.global_position
			var d := Vector2(c.x - global_position.x, c.z - global_position.z)
			if d.length() > minf(size.x, size.y) * 0.15:
				global_position = Vector3(snappedf(c.x, recenter_step), global_position.y, snappedf(c.z, recenter_step))
	super._process(delta)
	if (follow_wetness or follow_puddle) and not busy() and (absf(fill_amount() - _wet_seen) > 0.02 or (follow_puddle and absf(_pk_sig() - _sig_seen) > 0.25)):
		request_rebuild()


## Подпись состояния воды по классам грунта (слой, возраст, цветение): сдвиг — пересобрать лужи (цвет воды, уровень).
func _pk_sig() -> float:
	var tp := terrain()
	var sig := 0.0
	if tp != null:
		for v in tp.puddle_k:
			sig += v.x * 10.0 + v.y * 0.05 + v.z * 4.0
	return sig


## RGBA8 по клеткам участка: R — сток (log водосбора клетки, 0..1), G — вода (маска луж), B — мокрый край (размыв маски),
## A — ложбина (выше среднего вокруг на 1,8 м: до 8 см). Для шейдера рельефа.
## Русла струек: сток по рельефу с мелкими неровностями (шум в мировых координатах, ±12 см на ~3 м и вдвое мельче). Карта высот гладкая:
## на ровном склоне D8 идёт параллельными линиями и вода не сходится; с неровностями земли сток собирается в ветвящиеся
## нити — как на настоящем склоне. Возвращает водосбор клетки, м² (для карты влаги, канал A).
func _rill_acc(g: TerraWaterGrid, origin: Vector3) -> PackedFloat32Array:
	var nz := FastNoiseLite.new()
	nz.noise_type = FastNoiseLite.TYPE_SIMPLEX
	nz.fractal_type = FastNoiseLite.FRACTAL_FBM
	nz.fractal_octaves = 2
	nz.frequency = 0.3
	nz.seed = 7411
	var h := g.h.duplicate()
	for j in g.nz:
		var wz := g.z0 + origin.z + j * g.step
		for i in g.nx:
			var k := j * g.nx + i
			if not is_nan(h[k]):
				h[k] += 0.12 * nz.get_noise_2d(g.x0 + origin.x + i * g.step, wz)
	# 03:10: сток — инструментом эрозии (terracore, поля рельефа: заполнение ям + MFD): вода делится между нижними
	# соседями по уклону — нити плавные, без углов D8 (8 направлений). Показатель 20: сток сходится в узкие русла
	# (1.1 у полей рельефа — широкие размытые полосы). Нет terracore или сетка не квадратная — D8
	var core := TerraNative.core()
	if core != null and g.nx == g.nz and g.nx >= 3:
		var res: Array = core.call("compute_fields", [h], PackedInt64Array([0, 0]), g.nx, PackedInt64Array([0, 0]),
				PackedFloat64Array([g.step, 50.0, -1.0e6, 0.3, 12.0, 0.0065, 4.0, 20.0, 1.0e-4]), [], PackedInt64Array(), 1)
		if res.size() == 1 and (res[0] as Array).size() > 5:
			var a: PackedFloat32Array = res[0][5]       # F_FLOW: удельный водосбор, м²/м
			if a.size() == h.size():
				var acc := PackedFloat32Array()
				acc.resize(a.size())
				var da := g.step * g.step
				for k in a.size():
					acc[k] = da if is_nan(a[k]) else maxf(a[k] * g.step, da)
				return acc
	return TerraWaterFlood.flow_accum(h, g.nx, g.nz, g.step)["acc"]


func _wet_map(g: TerraWaterGrid, flow: Dictionary, m: PackedByteArray, rills := PackedFloat32Array()) -> PackedByteArray:
	var n := g.nx * g.nz
	var acc: PackedFloat32Array = flow["acc"]
	var da := g.step * g.step
	var mf := PackedFloat32Array()
	mf.resize(n)
	for k in n:
		mf[k] = float(m[k])
	var halo := TerraWaterFlood.box_blur(mf, g.nx, g.nz, maxi(int(round(1.2 / g.step)), 1))
	var hb := TerraWaterFlood.box_blur(g.h, g.nx, g.nz, maxi(int(round(1.8 / g.step)), 2))
	var out := PackedByteArray()
	out.resize(n * 4)
	var inv := 1.0 / log(4000.0)
	# 00:48: D8-накопление даёт жёсткие прямые полосы (по осям сетки): на склоне ручейки рвались в прямоугольники.
	# Сглаживаем логарифм стока (дважды коробкой ~2 м): остаётся «куда сходится вода», без ступенек
	var rl := PackedFloat32Array()
	rl.resize(n)
	for k in n:
		rl[k] = clampf(log(maxf(acc[k] / da, 1.0)) * inv, 0.0, 1.0)
	var rad := maxi(int(round(2.0 / g.step)), 1)
	rl = TerraWaterFlood.box_blur(rl, g.nx, g.nz, rad)
	rl = TerraWaterFlood.box_blur(rl, g.nx, g.nz, rad)
	for k in n:
		var r: float = rl[k]
		var cv := 0.0
		if not is_nan(g.h[k]):
			cv = clampf((hb[k] - g.h[k]) / 0.08, 0.0, 1.0)
		out[k * 4] = int(r * 255.0)
		out[k * 4 + 1] = 255 if m[k] != 0 else 0
		out[k * 4 + 2] = int(clampf(halo[k] * 2.0, 0.0, 1.0) * 255.0)
		# A: русла струек — log водосбора с неровностями (1 клетка … ~90 м²), без сглаживания: тонкие нити
		# (ложбина cv шейдером не использовалась)
		out[k * 4 + 3] = int(clampf(log(maxf(rills[k] / da, 1.0)) / log(1000.0), 0.0, 1.0) * 255.0) if rills.size() == n else int(cv * 255.0)
	return out


## Отдать карту влаги рельефу (текстура + прямоугольник участка в осях рельефа: x0, z0, ширина, глубина).
func _feed(job: Dictionary, g: TerraWaterGrid) -> void:
	var t := terrain()
	if t == null or not feed_terrain or not job.has("wet_map"):
		return
	var img := Image.create_from_data(g.nx, g.nz, false, Image.FORMAT_RGBA8, job["wet_map"])
	t.set_wet_map(ImageTexture.create_from_image(img), Vector4(g.x0, g.z0, (g.nx - 1) * g.step, (g.nz - 1) * g.step))


func _exit_tree() -> void:
	var t := terrain()
	if t != null and is_instance_valid(t) and feed_terrain:
		t.set_wet_map(null, Vector4.ZERO)
	super._exit_tree()


func cascade_weights() -> Vector4:
	return Vector4.ZERO          # лужи - без ветровых волн (рябь дождя - отдельно)


func _frame_uniforms(m: ShaderMaterial) -> void:
	m.set_shader_parameter("turbidity", 25.0)  # лужа - мутная (ил, взвесь): толща в сантиметры уже окрашена
	m.set_shader_parameter("inland_mode", 2)
	m.set_shader_parameter("inland_spacing", cell)
	m.set_shader_parameter("inland_hs", 0.0)
	m.set_shader_parameter("amp_sum", 0.02)
	m.set_shader_parameter("inland_edge", 0.015)


func water_at(pos: Vector3) -> Dictionary:
	if grid == null:
		return {}
	var p := to_frame(pos)
	var c := grid.cell_of(p.x, p.z)
	if not grid.inside(c):
		return {}
	var lv := levels[grid.idx(c.x, c.y)]
	if is_nan(lv):
		return {}
	var hg := grid.height_at(p.x, p.z)
	var d := lv - hg if not is_nan(hg) else 0.0
	if d <= 0.0:
		return {}
	return _answer(lv, d, Vector3.ZERO, Vector2(p.x, p.z))


func summary() -> String:
	return "%s: лужи %d, %.1f м²" % [name, list.size(), float(stats.get("area", 0.0))]
