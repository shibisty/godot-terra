@tool
@icon("res://addons/terra_water/icon_water.svg")
class_name TerraRiver
extends TerraWaterBody
## WT4: река / ручей по осевой линии - дочерний Path3D (точки правятся инструментами Path3D: выделить «Path»), без
## него - points (локальные точки узла). Ширина, расход Q -> уровень по Маннингу от уклона русла (TerraWaterChannel):
## дно - самая низкая точка поперёк русла, за порогами вода стоит до гребня, вниз по течению уровень не растёт.
## Течение - по оси (вниз по рельефу: направление выбирается само), у стрежня быстрее; рябь и пена переносятся
## течением (две фазы, как карта пены), пена - на перекатах (число Фруда) и крутых участках.
## Лента воды - вдоль оси, на уровне реки, шириной до берега выше уровня (плёс за порогом шире русла) и с запасом
## под берег (bank); где низина открыта дальше предела - мягкий край. Рельеф не меняется (русло не прорезается - следующий шаг).

## Ширина русла, м.
@export_range(0.3, 500.0, 0.1, "exp") var width := 8.0:
	set(v):
		width = maxf(v, 0.1)
		request_rebuild()
## Расход, м³/с.
@export_range(0.001, 50000.0, 0.001, "exp") var discharge := 10.0:
	set(v):
		discharge = maxf(v, 0.0)
		request_rebuild()
## Шероховатость Маннинга n (0.025 - ровное русло, 0.035 - естественное, 0.05+ - камни, заросли).
@export_range(0.01, 0.15, 0.001) var manning := 0.035:
	set(v):
		manning = v
		request_rebuild()
## Сглаживание уклона вдоль, м.
@export_range(0.0, 500.0, 1.0) var smooth_m := 20.0:
	set(v):
		smooth_m = v
		request_rebuild()
## Шаг ленты вдоль, м (0 - авто по ширине).
@export_range(0.0, 20.0, 0.1) var step_along := 0.0:
	set(v):
		step_along = v
		request_rebuild()
## Запас ленты за краем русла, доля полуширины (лента уходит под берег).
@export_range(0.0, 2.0, 0.01) var bank := 0.4:
	set(v):
		bank = v
		request_rebuild()
## Точки оси (локальные узла), если нет дочернего Path3D.
@export var points := PackedVector3Array():
	set(v):
		points = v
		request_rebuild()
## Пена, множитель.
@export_range(0.0, 3.0, 0.01) var foam_scale := 1.0

## Станции вдоль оси (оси рельефа, по течению): xz, касательная, уровень, дно, скорость, пена.
var st_p := PackedVector2Array()
var st_t := PackedVector2Array()
var st_level := PackedFloat32Array()
var st_bed := PackedFloat32Array()
var st_speed := PackedFloat32Array()
var st_foam := PackedFloat32Array()
var st_wl := PackedFloat32Array()        ## ширина воды влево / вправо от оси, м (плёс шире русла)
var st_wr := PackedFloat32Array()
var length_m := 0.0
var _path: Path3D = null


func _init() -> void:
	preset = "desna"


func kind() -> String:
	return "river"


func _ready() -> void:
	super._ready()
	var p := path()
	if p != null and p.curve != null and not p.curve.changed.is_connected(request_rebuild):
		p.curve.changed.connect(request_rebuild)


## Осевая линия: первый дочерний Path3D.
func path() -> Path3D:
	if _path != null and is_instance_valid(_path) and _path.get_parent() == self:
		return _path
	_path = null
	for ch in get_children():
		if ch is Path3D:
			_path = ch
			break
	return _path


## Создать дочерний Path3D с точками (локальные узла) - для правки в редакторе (owner - сцены).
func ensure_path(pts: PackedVector3Array = PackedVector3Array()) -> Path3D:
	var p := path()
	if p == null:
		p = Path3D.new()
		p.name = "Path"
		add_child(p)
		if owner != null:
			p.owner = owner
		elif get_parent() != null and get_parent().owner != null:
			p.owner = get_parent().owner
		_path = p
	if p.curve == null:
		p.curve = Curve3D.new()
	if not pts.is_empty():
		p.curve.clear_points()
		for q in pts:
			p.curve.add_point(q)
	if not p.curve.changed.is_connected(request_rebuild):
		p.curve.changed.connect(request_rebuild)
	request_rebuild()
	return p


func half_width() -> float:
	return width * 0.5


## Ось в осях рельефа: точки через step м (от первой точки кривой к последней).
func axis_points(step: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var inv := frame().affine_inverse()
	var p := path()
	if p != null and p.curve != null and p.curve.point_count >= 2:
		var L := p.curve.get_baked_length()
		if L < 0.01:
			return out
		var xf := inv * (p.global_transform if p.is_inside_tree() else p.transform)
		var n := maxi(1, ceili(L / step))
		for i in n + 1:
			out.append(xf * p.curve.sample_baked(L * float(i) / n, true))
		return out
	if points.size() >= 2:
		var xf := inv * (global_transform if is_inside_tree() else transform)
		for i in points.size() - 1:
			var a := xf * points[i]
			var b := xf * points[i + 1]
			var n := maxi(1, ceili(a.distance_to(b) / step))
			for k in n:
				out.append(a.lerp(b, float(k) / n))
		out.append(xf * points[points.size() - 1])
	return out


func _step() -> float:
	return step_along if step_along > 0.0 else clampf(width * 0.5, 0.5, 4.0)


func _make_job() -> Dictionary:
	var w := world()
	var st := _step()
	var ax := axis_points(st)
	if w == null or ax.size() < 2:
		return {}
	var hw := half_width()
	var r := Rect2(Vector2(ax[0].x, ax[0].z), Vector2.ZERO)
	for q in ax:
		r = r.expand(Vector2(q.x, q.z))
	r = r.grow(maxf(hw * (1.0 + bank), minf(hw * 4.0, hw + 30.0)) + 2.0)
	var job := TerraWaterGrid.make_job(w, r.position.x, r.position.y, w.spacing, 2, 2, origin_offset())
	# снимок - на весь прямоугольник оси (make_job снимает только угол сетки 2×2)
	var o := origin_offset()
	TerraWaterGrid.ensure_tiles(w, r.position.x + o.x, r.position.y + o.z, r.end.x + o.x, r.end.y + o.z, job["level"])
	job["snap"] = TerraWaterGrid.snapshot(w, r.position.x + o.x, r.position.y + o.z, r.end.x + o.x, r.end.y + o.z,
		job["level"])
	job["axis"] = ax
	job["hw"] = hw
	job["bank"] = bank
	job["q"] = discharge
	job["n"] = manning
	job["smooth"] = smooth_m
	job["ds"] = st
	job["basis"] = frame().basis
	job["foam_scale"] = foam_scale
	return job


func _compute(j: Dictionary) -> void:
	var smp := TerraWaterGrid.Sampler.new(j)
	var o: Vector3 = j["origin"]
	var ax: PackedVector3Array = j["axis"]
	var hw: float = j["hw"]
	var ds: float = j["ds"]
	var gnd := func(x: float, z: float) -> float:
		var hv := smp.height(x + o.x, z + o.z)
		return hv - o.y if not is_nan(hv) else NAN
	# касательные и дно (самое низкое поперёк русла)
	var n := ax.size()
	var tang := PackedVector2Array()
	var bed := PackedFloat32Array()
	tang.resize(n)
	bed.resize(n)
	for i in n:
		var a := ax[maxi(i - 1, 0)]
		var b := ax[mini(i + 1, n - 1)]
		var t := Vector2(b.x - a.x, b.z - a.z)
		t = t.normalized() if t.length_squared() > 1e-10 else Vector2(0, 1)
		tang[i] = t
		var s := Vector2(-t.y, t.x)
		var lo := INF
		for f in [0.0, -0.3, 0.3, -0.6, 0.6, -0.9, 0.9]:
			var hv: float = gnd.call(ax[i].x + s.x * hw * f, ax[i].z + s.y * hw * f)
			if not is_nan(hv):
				lo = minf(lo, hv)
		bed[i] = lo if lo < INF else ax[i].y
	# течение - вниз по рельефу
	var rev := bed[0] < bed[n - 1]
	if rev:
		ax.reverse()
		tang.reverse()
		bed.reverse()
		for i in n:
			tang[i] = -tang[i]
	var pr := TerraWaterChannel.profile(bed, ds, float(j["q"]), hw * 2.0, float(j["n"]), float(j["smooth"]))
	var lv: PackedFloat32Array = pr["level"]
	var spd: PackedFloat32Array = pr["speed"]
	var fm: PackedFloat32Array = pr["foam"]
	var fs: float = j["foam_scale"]
	# ширина воды у станции: от оси в обе стороны до берега выше уровня (плёс шире русла) + запас под берег;
	# дальше предела cap - мягкий край (вода растекается по низине)
	var bank_k := 1.0 + float(j["bank"])
	var cap := maxf(hw * bank_k, minf(hw * 4.0, hw + 30.0))
	var stx := maxf(hw * 0.2, 0.25)
	var e_l := PackedFloat32Array()
	var e_r := PackedFloat32Array()
	var w_l := PackedFloat32Array()
	var w_r := PackedFloat32Array()
	var open := PackedFloat32Array()
	for i in n:
		var c := ax[i]
		var s := Vector2(-tang[i].y, tang[i].x)
		var op := 0.0
		for side in 2:
			var sg := -1.0 if side == 0 else 1.0
			var wet := cap
			var hit := false
			var d := stx
			while d <= cap:
				var g: float = gnd.call(c.x + s.x * d * sg, c.z + s.y * d * sg)
				if is_nan(g) or g >= lv[i]:
					wet = d
					hit = true
					break
				d += stx
			if not hit:
				op = 1.0
			var e := clampf(wet + stx, hw * bank_k, cap)
			if side == 0:
				e_l.append(e)
				w_l.append(maxf(wet, hw * 0.5))
			else:
				e_r.append(e)
				w_r.append(maxf(wet, hw * 0.5))
		open.append(op)
	e_l = _smooth3(e_l)
	e_r = _smooth3(e_r)
	var emax := 0.0
	for i in n:
		emax = maxf(emax, e_l[i] + e_r[i])
	var nu := clampi(ceili(emax / maxf(minf(hw * 0.3, 2.0), 0.2)), 8, 48)
	if nu % 2 == 1:
		nu += 1
	var basis: Basis = j["basis"]
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var norms := PackedVector3Array()
	var uv2 := PackedVector2Array()
	var idx := PackedInt32Array()
	for i in n:
		var c := ax[i]
		var t := tang[i]
		var s := Vector2(-t.y, t.x)
		for k in nu + 1:
			var u := lerpf(-e_l[i], e_r[i], float(k) / nu)
			var x := c.x + s.x * u
			var z := c.z + s.y * u
			var y := lv[i]
			var g: float = gnd.call(x, z)
			var dep := y - g if not is_nan(g) else 1.0
			var ws := w_l[i] if u < 0.0 else w_r[i]
			var xr := u / ws
			var v := TerraWaterChannel.across_speed(xr, spd[i]) if absf(xr) <= 1.0 else 0.0
			var fl := basis * Vector3(t.x * v, 0.0, t.y * v)
			var ee := e_l[i] if u < 0.0 else e_r[i]
			# край ленты: под берегом - как есть (рельеф закрывает), в открытой низине - мягко
			var edge := 1.0 - open[i] * smoothstep(0.7, 1.0, absf(u) / ee)
			var foam := clampf(fm[i] * fs * (0.55 + 0.45 * (1.0 - minf(absf(xr), 1.0))), 0.0, 1.0) * (1.0 if absf(xr) <= 1.2 else 0.3)
			verts.append(Vector3(x, y, z))
			cols.append(Color(maxf(dep, 0.0), foam, v, edge))
			norms.append(Vector3.UP)
			uv2.append(Vector2(fl.x, fl.z))
	for i in n - 1:
		for k in nu:
			var a := i * (nu + 1) + k
			var b := a + 1
			var c2 := a + nu + 1
			var d := c2 + 1
			idx.append_array([a, c2, b, b, c2, d])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_TEX_UV2] = uv2
	arr[Mesh.ARRAY_INDEX] = idx
	j["arrays"] = arr
	var p2 := PackedVector2Array()
	for q in ax:
		p2.append(Vector2(q.x, q.z))
	j["st_p"] = p2
	j["st_t"] = tang
	j["wet_l"] = w_l
	j["wet_r"] = w_r
	j["profile"] = pr
	# WT1: растр для карты воды (мир): клетки у оси в пределах ширины воды, уровень и течение - по оси
	var ow: Vector3 = j["origin"]
	var pw := PackedVector2Array()
	for q in ax:
		pw.append(Vector2(q.x + ow.x, q.z + ow.z))
	var lw := PackedFloat32Array()
	for v in (pr["level"] as PackedFloat32Array):
		lw.append(v + ow.y)
	j["raster"] = TerraWaterMap.river_raster(pw, tang, lw, w_l, w_r, pr["speed"], clampf(hw * 0.5, 0.5, 4.0))
	j["bed"] = bed
	j["reversed"] = rev


func _apply(job: Dictionary) -> void:
	if job.has("arrays"):
		var pr: Dictionary = job["profile"]
		st_p = job["st_p"]
		st_t = job["st_t"]
		st_level = pr["level"]
		st_bed = job["bed"]
		st_speed = pr["speed"]
		st_foam = pr["foam"]
		st_wl = job["wet_l"]
		st_wr = job["wet_r"]
		length_m = float(job["ds"]) * (st_p.size() - 1)
		var fr: PackedFloat32Array = pr["froude"]
		var fmax := 0.0
		for v in fr:
			fmax = maxf(fmax, v)
		stats = {"stations": st_p.size(), "length": length_m, "drop": st_level[0] - st_level[st_level.size() - 1],
			"mean_depth": _mean(pr["depth"]), "mean_speed": _mean(st_speed), "max_froude": fmax,
			"reversed": job["reversed"]}
		_set_mesh(job["arrays"], 2.0)
	else:
		st_p = PackedVector2Array()
		stats = {}
		_set_mesh([])
	super._apply(job)


## Сглаживание тройкой соседей (края ленты без зубцов).
static func _smooth3(a: PackedFloat32Array) -> PackedFloat32Array:
	var o := a.duplicate()
	for i in range(1, a.size() - 1):
		o[i] = (a[i - 1] + a[i] * 2.0 + a[i + 1]) * 0.25
	return o


static func _mean(a: PackedFloat32Array) -> float:
	var s := 0.0
	for v in a:
		s += v
	return s / maxf(a.size(), 1)


func cascade_weights() -> Vector4:
	var src := _src if _src != null else TerraWater.wave_source(null)
	# разгон поперёк реки - ширина (вдоль течения ветровые волны сносит течением); рябь - по ветру
	return TerraWater.cascade_weights(src, width / 1000.0, maxf(float(stats.get("mean_depth", 1.0)), 0.2), wind_k)


func _frame_uniforms(m: ShaderMaterial) -> void:
	m.set_shader_parameter("turbidity", 1.6)  # река - взвесь течения
	m.set_shader_parameter("inland_mode", 1)
	m.set_shader_parameter("inland_spacing", maxf(_step(), 0.5))
	m.set_shader_parameter("inland_hs", 0.05)
	m.set_shader_parameter("inland_turb", 0.6)
	m.set_shader_parameter("amp_sum", 0.08)


## Ближайшая станция к точке (оси рельефа): [индекс отрезка, доля, смещение поперёк (м, + вправо)]; пусто - нет оси.
func nearest(x: float, z: float) -> Array:
	if st_p.size() < 2:
		return []
	var p := Vector2(x, z)
	var best := INF
	var bi := 0
	var bt := 0.0
	for i in st_p.size() - 1:
		var a := st_p[i]
		var b := st_p[i + 1]
		var ab := b - a
		var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-9), 0.0, 1.0)
		var d := p.distance_squared_to(a + ab * t)
		if d < best:
			best = d
			bi = i
			bt = t
	var a2 := st_p[bi]
	var tg := st_t[bi].lerp(st_t[bi + 1], bt).normalized()
	var q := a2 + (st_p[bi + 1] - a2) * bt
	var side := (p - q).dot(Vector2(-tg.y, tg.x))
	return [bi, bt, side, sqrt(best)]


## Уровень воды на оси у точки (оси рельефа; NaN - нет).
func level_near(x: float, z: float) -> float:
	var nr := nearest(x, z)
	if nr.is_empty():
		return NAN
	return lerpf(st_level[nr[0]], st_level[nr[0] + 1], nr[1])


func water_at(pos: Vector3) -> Dictionary:
	var p := to_frame(pos)
	var nr := nearest(p.x, p.z)
	if nr.is_empty():
		return {}
	var i: int = nr[0]
	var t: float = nr[1]
	var side := float(nr[2])
	var wl := lerpf(st_wl[i], st_wl[i + 1], t) if st_wl.size() == st_p.size() else half_width()
	var wr := lerpf(st_wr[i], st_wr[i + 1], t) if st_wr.size() == st_p.size() else half_width()
	if side < -wl or side > wr or float(nr[3]) > maxf(wl, wr):
		return {}
	var lv := lerpf(st_level[i], st_level[i + 1], t)
	var g := ground_at(p.x, p.z, false)
	if is_nan(g):
		g = lerpf(st_bed[i], st_bed[i + 1], t)
	var d := lv - g
	if d <= 0.0:
		return {}
	var tg := st_t[i].lerp(st_t[i + 1], t).normalized()
	var v := TerraWaterChannel.across_speed(side / (wl if side < 0.0 else wr), lerpf(st_speed[i], st_speed[i + 1], t))
	return _answer(lv, d, Vector3(tg.x * v, 0.0, tg.y * v), Vector2(p.x, p.z))


func summary() -> String:
	return "%s: река %.0f м, %.1f м³/с, перепад %.1f м" % [name, length_m, discharge, float(stats.get("drop", 0.0))]
