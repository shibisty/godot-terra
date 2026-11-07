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

const MAX_N := 513

var grid: TerraWaterGrid = null
var levels := PackedFloat32Array()      ## уровень воды по клеткам (NaN - сухо)
var list: Array = []                    ## лужи: {level, bottom, spill, area, depth, center (оси рельефа)}
var _wet_seen := -1.0


func _init() -> void:
	preset = "biebrza"
	rain = 0.3


func kind() -> String:
	return "puddle"


## Сколько налито: вручную или по влажности рельефа.
func fill_amount() -> float:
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
	job["p"] = [min_depth, max_depth, max_area]
	_wet_seen = job["fill"]
	return job


func _compute(j: Dictionary) -> void:
	var g := TerraWaterGrid.build_job(j)
	var p: Array = j["p"]
	var pl := TerraWaterFlood.puddles(g.h, g.nx, g.nz, g.step, p[0], p[1], p[2], j["fill"])
	var lv := PackedFloat32Array()
	lv.resize(g.nx * g.nz)
	lv.fill(NAN)
	var m := PackedByteArray()
	m.resize(g.nx * g.nz)
	var out := []
	for d in pl:
		var c := Vector2.ZERO
		for k in d["cells"]:
			m[k] = 1
			lv[k] = d["level"]
			c += g.point(k % g.nx, k / g.nx)
		c /= maxf((d["cells"] as PackedInt32Array).size(), 1)
		out.append({"level": d["level"], "bottom": d["bottom"], "spill": d["spill"], "area": d["area"],
			"depth": d["depth"], "center": c})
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
	for k in vl.size():
		if is_nan(vl[k]):
			vl[k] = 0.0
	j["grid"] = g
	j["levels"] = lv
	j["list"] = out
	j["arrays"] = TerraWaterFlood.mesh_arrays(g, m, 0.0, vl)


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
	else:
		grid = null
		levels = PackedFloat32Array()
		list = []
		stats = {}
		_set_mesh([])
	super._apply(job)


func _process(delta: float) -> void:
	super._process(delta)
	if follow_wetness and absf(fill_amount() - _wet_seen) > 0.02 and not busy():
		request_rebuild()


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
