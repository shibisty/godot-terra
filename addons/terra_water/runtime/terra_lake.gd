@tool
@icon("res://addons/terra_water/icon_water.svg")
class_name TerraLake
extends TerraWaterBody
## WT3: озеро / пруд - «залить отсюда»: вода от точки узла (его x, z) заполняет связную низину рельефа до уровня
## level (оси рельефа), не дальше radius. Плоская гладь на своём уровне; ветровые волны - FFT моря с амплитудой по
## разгону (протяжённость озера по ветру) и средней глубине (TerraWater.cascade_weights), без зыби. Урез - пересечение
## глади с рельефом (меш по маске заходит под землю на клетку), мягкий - по толщине воды (шейдер).
## Уровень - ползунок панели «Вода» / ручка гизмо (вверх-вниз) / инспектор; «Залить до перелива» - уровень седловины
## котловины (spill_level: вода переливается дальше). Маска и меш в сцену не сохраняются (заново при загрузке).

## Уровень воды, м (оси рельефа: высота сцены, если рельеф в начале координат).
@export var level := 0.0:
	set(v):
		level = v
		request_rebuild()
## Наибольшее удаление воды от точки узла, м (граница окна заливки).
@export_range(5.0, 5000.0, 1.0, "exp", "or_greater") var radius := 150.0:
	set(v):
		radius = maxf(v, 2.0)
		request_rebuild()
## Шаг сетки, м (0 - авто: шаг мира, не мельче радиус / 160).
@export_range(0.0, 20.0, 0.05) var cell := 0.0:
	set(v):
		cell = maxf(v, 0.0)
		request_rebuild()
@export_tool_button("Залить до перелива") var spill_button = fill_to_spill

const MAX_CELLS := 321

var grid: TerraWaterGrid = null
var mask := PackedByteArray()
var extents := PackedFloat32Array()      ## протяжённость воды по 16 направлениям, м (TerraWaterFlood.extents)
var _seed_f := Vector2.ZERO


func kind() -> String:
	return "lake"


## Шаг сетки для мира.
func grid_step() -> float:
	if cell > 0.0:
		return cell
	var w := world()
	var base := w.spacing if w != null else 1.0
	return maxf(base, 2.0 * radius / float(MAX_CELLS - 1))


func _make_job() -> Dictionary:
	var w := world()
	if w == null:
		return {}
	var st := grid_step()
	var fp := frame_position()
	var n := mini(int(ceil(2.0 * radius / st)) + 3, 2048)
	var x0 := snappedf(fp.x - radius - st, st)
	var z0 := snappedf(fp.z - radius - st, st)
	var job := TerraWaterGrid.make_job(w, x0, z0, st, n, n, origin_offset())
	job["seed"] = Vector2(fp.x, fp.z)
	job["water_level"] = level
	job["radius"] = radius
	return job


func _compute(j: Dictionary) -> void:
	var g := TerraWaterGrid.build_job(j)
	var s: Vector2 = j["seed"]
	var sc := g.cell_of(s.x, s.y)
	var lvl: float = j["water_level"]
	var m := TerraWaterFlood.flood(g.h, g.nx, g.nz, sc, lvl, float(j["radius"]) / g.step)
	j["grid"] = g
	j["mask"] = m
	j["arrays"] = TerraWaterFlood.mesh_arrays(g, m, lvl)
	j["extents"] = TerraWaterFlood.extents(m, g.nx, g.nz, g.step)
	# WT1: растр для карты воды (мир): вода - клетки маски ниже уровня
	var o: Vector3 = j["origin"]
	var rl := PackedFloat32Array()
	rl.resize(g.nx * g.nz)
	rl.fill(NAN)
	for k in m.size():
		if m[k] != 0 and g.h[k] < lvl:
			rl[k] = lvl + o.y
	j["raster"] = TerraWaterMap.make_raster(rl, g.nx, g.nz, g.step, g.x0 + o.x, g.z0 + o.z)
	var cnt := 0
	var dsum := 0.0
	var dmax := 0.0
	for k in m.size():
		if m[k] != 0:
			cnt += 1
			var d := lvl - g.h[k]
			dsum += d
			dmax = maxf(dmax, d)
	j["stats"] = {"cells": cnt, "area": cnt * g.step * g.step, "mean_depth": dsum / maxf(cnt, 1),
		"max_depth": dmax, "step": g.step, "n": g.nx, "levels": g.levels_used}


func _apply(job: Dictionary) -> void:
	if job.has("grid"):
		grid = job["grid"]
		mask = job["mask"]
		extents = job["extents"]
		stats = job["stats"]
		_seed_f = job["seed"]
		_set_mesh(job["arrays"], 2.0)
	else:
		grid = null
		mask = PackedByteArray()
		extents = PackedFloat32Array()
		stats = {}
		_set_mesh([])
	super._apply(job)


## Площадь воды, м².
func area() -> float:
	return float(stats.get("area", 0.0))


func mean_depth() -> float:
	return float(stats.get("mean_depth", 0.0))


## Разгон, м: протяжённость воды по направлению ветра (куда дует, xz).
func fetch_m(wind_dir: Vector2) -> float:
	if extents.size() != 16:
		return 0.0
	var a := fposmod(atan2(wind_dir.y, wind_dir.x), PI)       # протяжённость симметрична
	var f := a / TAU * 16.0
	var i := int(floor(f)) % 16
	var t: float = f - floor(f)
	return lerpf(extents[i], extents[(i + 1) % 16], t)


## Уровень перелива котловины под узлом (м, оси рельефа) и открыта ли она (перевал за радиусом): {level, open, ...}.
func spill_info() -> Dictionary:
	var w := world()
	if w == null:
		return {}
	var job := _make_job()
	var g := TerraWaterGrid.build_job(job)
	var s: Vector2 = job["seed"]
	return TerraWaterFlood.spill_level(g.h, g.nx, g.nz, g.cell_of(s.x, s.y), radius / g.step)


## «Залить до перелива»: уровень - седловина котловины (чуть ниже, чтобы вода не уходила за перевал).
func fill_to_spill() -> float:
	var sp := spill_info()
	if sp.is_empty() or is_nan(float(sp["level"])):
		return level
	level = float(sp["level"]) - 0.02
	return level


func cascade_weights() -> Vector4:
	var src := _src if _src != null else TerraWater.wave_source(null)
	var wd := src.wind_dir if src != null else Vector2(0.0, 1.0)
	return TerraWater.cascade_weights(src, fetch_m(wd) / 1000.0, maxf(mean_depth(), 0.3), wind_k)


func _frame_uniforms(m: ShaderMaterial) -> void:
	var src := _src
	var wd := src.wind_dir if src != null else Vector2(0.0, 1.0)
	var hs := TerraWater.inland_hs(TerraWater.wind_speed(src) * wind_k, fetch_m(wd) / 1000.0, maxf(mean_depth(), 0.3))
	m.set_shader_parameter("turbidity", 1.0)
	m.set_shader_parameter("inland_mode", 0)
	m.set_shader_parameter("inland_spacing", grid.step if grid != null else 1.0)
	m.set_shader_parameter("inland_hs", hs)
	m.set_shader_parameter("amp_sum", maxf(hs * 1.6, 0.03))


## Мокрая ли клетка маски в точке осей рельефа.
func is_wet_at(x: float, z: float) -> bool:
	if grid == null or mask.is_empty():
		return false
	var c := grid.cell_of(x, z)
	return grid.inside(c) and mask[grid.idx(c.x, c.y)] != 0


func water_at(pos: Vector3) -> Dictionary:
	if grid == null:
		return {}
	var p := to_frame(pos)
	if not is_wet_at(p.x, p.z):
		return {}
	var hg := grid.height_at(p.x, p.z)
	var d := level - hg if not is_nan(hg) else 0.0
	if d <= 0.0:
		return {}
	return _answer(level, d, Vector3.ZERO, Vector2(p.x, p.z))


func summary() -> String:
	return "%s: озеро, %.1f м, %.0f м², глуб. %.1f м" % [name, level, area(), float(stats.get("max_depth", 0.0))]
