@tool
class_name BpParticleEmitter
extends RefCounted
## Один эмиттер. Поведение - из скомпилированного графа: события регистрируют обработчики
## (`on("spawn"|"update"|"death"|"collision"|"frame", f)`), модули настраивают эмиттер при старте (Main, эмиссия,
## форма, рендер, шлейфы, столкновения) или каждый кадр.
##
## Порт particles-sytem/src/sim/Emitter.ts: тот же порядок шага (кадр -> эмиссия -> обновление частиц -> смерть ->
## физика с подшагами SPH -> столкновения -> шлейфы), те же формы и столкновения, тот же порядок случайных чисел.

const DEG := PI / 180.0

var id: String
var name: String
var S: BpParticleSet
var host: Object
## Помощники (случайные числа - общие с кодом графа, чтобы ряд совпадал с вебом).
var lib: BpParticleLib
## Экземпляр скомпилированного графа (его `_particles_update` - цикл обновления со вставленными обработчиками).
var program: Object = null

var max := 2000
var duration := 5.0
var looping := true
var prewarm := false
var start_delay := 0.0

var rate := 10.0
var rate_distance := 0.0
var bursts: Array = []

var pos := PackedFloat64Array([0, 0, 0])
var rot := PackedFloat64Array([0, 0, 0])
var _prev_pos := PackedFloat64Array([0, 0, 0])
## Матрица поворота (по строкам 3×3) из `rot`.
var _m := PackedFloat64Array([1, 0, 0, 0, 1, 0, 0, 0, 1])

var shape := default_shape()
var renderer := default_renderer()
var trails := default_trails()
var collision := default_collision()
var bounds := default_bounds()
var sph: BpParticleSph = null

var spawn_fns: Array[Callable] = []
var update_fns: Array[Callable] = []
var death_fns: Array[Callable] = []
var collision_fns: Array[Callable] = []
var frame_fns: Array[Callable] = []

var time := 0.0
var dt := 0.0
var _emit_acc := 0.0
var _dist_acc := 0.0
var _cycle := -1
var _requests: Array = []
var error := ""
## Рождено за кадр (статистика) и время шага, мс.
var spawned := 0
var step_ms := 0.0
var _tmp := PackedFloat32Array([0, 0, 0, 0, 0, 0])
var _dir := PackedFloat64Array([0, 0, 0])
## Шаг физики на C++ (GDExtension `BpParticleNative`, если собран); null - на GDScript. Результат тот же.
var _native: Object = ClassDB.instantiate("BpParticleNative") if BpParticleSph.use_native and ClassDB.class_exists("BpParticleNative") else null


static func default_shape() -> Dictionary:
	return {"type": "cone", "radius": 0.2, "angle": 25.0, "sx": 1.0, "sy": 1.0, "sz": 1.0, "from": "volume", "speedMin": 1.0, "speedMax": 2.0, "randomDir": 0.0, "arc": 360.0}


static func default_renderer() -> Dictionary:
	return {"blend": "additive", "mode": "billboard", "texture": "soft", "cols": 1, "rows": 1, "sheet": "life", "cycles": 1.0, "frame": 0.0,
		"lengthScale": 2.0, "speedScale": 0.0, "sort": false, "sizeScale": 1.0, "fluidColor": "#2a7fd4", "intensity": 1.0, "order": 0.0}


static func default_trails() -> Dictionary:
	return {"enabled": false, "points": 12, "minDist": 0.02, "width": 0.05, "tailWidth": 0.0, "tailAlpha": 0.0, "hideParticles": false, "intensity": 1.0}


static func default_collision() -> Dictionary:
	return {"ground": false, "groundY": 0.0, "bounce": 0.4, "friction": 0.1, "lifeLoss": 0.0, "kill": false, "radiusScale": 0.5, "spheres": []}


static func default_bounds() -> Dictionary:
	return {"enabled": false, "min": [-1.0, 0.0, -1.0], "max": [1.0, 2.0, 1.0], "damping": 0.3, "friction": 0.05}


func _init(p_id: String, p_name: String, p_host: Object, p_lib: BpParticleLib) -> void:
	id = p_id
	name = p_name
	host = p_host
	lib = p_lib
	S = BpParticleSet.new(max, 0)


## `x | 0` JS (усечение к нулю, NaN - 0).
static func i32(x: Variant) -> int:
	var f := float(x) if x != null else 0.0
	if is_nan(f) or is_inf(f):
		return 0
	return int(f)


## `x || d` JS для чисел (0 и NaN - d).
static func _or(x: Variant, d: float) -> float:
	var f := float(x) if x != null else 0.0
	return d if f == 0 or is_nan(f) else f


# ------------------------------------------------------------------ API скомпилированных узлов

func on(kind: String, fn: Callable) -> void:
	match kind:
		"spawn": spawn_fns.append(fn)
		"update": update_fns.append(fn)
		"death": death_fns.append(fn)
		"collision": collision_fns.append(fn)
		"frame": frame_fns.append(fn)


func set_main(p_max: float, p_duration: float, p_looping: Variant, p_prewarm: Variant, p_delay: float) -> void:
	var m := floorf(p_max)
	max = maxi(1, mini(200000, int(m) if m != 0 and not is_nan(m) else 1))
	duration = maxf(0.01, _or(p_duration, 5.0))
	looping = bool(p_looping)
	prewarm = bool(p_prewarm)
	start_delay = maxf(0.0, _or(p_delay, 0.0))
	if S.capacity != max:
		S = S.resized(max)


func set_rate(p_rate: float) -> void:
	rate = maxf(0.0, _or(p_rate, 0.0))


func set_rate_distance(per_meter: float) -> void:
	rate_distance = maxf(0.0, _or(per_meter, 0.0))


func add_burst(p_time: float, count: float, cycles: float, interval: float) -> void:
	bursts.append({"time": maxf(0.0, _or(p_time, 0.0)), "count": maxi(0, i32(count)), "cycles": maxi(1, i32(cycles)), "interval": maxf(0.01, _or(interval, 0.01)), "fired": 0})


func set_shape(s: Dictionary) -> void:
	shape.merge(s, true)


func set_position(x: float, y: float, z: float) -> void:
	pos[0] = x
	pos[1] = y
	pos[2] = z


func set_rotation(rx: float, ry: float, rz: float) -> void:
	rot = PackedFloat64Array([rx, ry, rz])
	var cx := cos(rx * DEG)
	var sx := sin(rx * DEG)
	var cy := cos(ry * DEG)
	var sy := sin(ry * DEG)
	var cz := cos(rz * DEG)
	var sz := sin(rz * DEG)
	# R = Ry · Rx · Rz
	_m = PackedFloat64Array([
		cy * cz + sy * sx * sz, -cy * sz + sy * sx * cz, sy * cx,
		cx * sz, cx * cz, -sx,
		-sy * cz + cy * sx * sz, sy * sz + cy * sx * cz, cy * cx,
	])


func set_renderer(r: Dictionary) -> void:
	renderer.merge(r, true)


func set_trails(t: Dictionary) -> void:
	trails.merge(t, true)
	var L := clampi(i32(trails["points"]), 2, 64) if trails["enabled"] else 0
	if L != S.trail_len:
		S = S.resized(S.capacity, L)


func set_collision(c: Dictionary) -> void:
	var spheres: Array = collision["spheres"]
	collision.merge(c, true)
	collision["spheres"] = spheres


func add_sphere_collider(x: float, y: float, z: float, r: float) -> void:
	collision["spheres"].append({"x": x, "y": y, "z": z, "r": maxf(0.001, r)})


func set_bounds(b: Dictionary) -> void:
	bounds.merge(b, true)
	bounds["enabled"] = b.get("enabled", true)


func set_sph(cfg: Dictionary) -> void:
	if sph == null:
		sph = BpParticleSph.new()
	sph.configure(cfg)


## Выпустить `count` частиц из формы сейчас.
func burst(count: float) -> void:
	_spawn(maxi(0, i32(count)), null)


## Поставить в очередь частицы в точке мира (суб-эмиттеры).
func request(x: float, y: float, z: float, p_vx: float, p_vy: float, p_vz: float, count: float, inherit: float) -> void:
	if count > 0:
		_requests.append({"x": x, "y": y, "z": z, "vx": p_vx, "vy": p_vy, "vz": p_vz, "count": i32(count), "inherit": inherit})


## Одна частица в точке со скоростью (заполнения объёмов).
func spawn_at(x: float, y: float, z: float, p_vx: float, p_vy: float, p_vz: float) -> int:
	if S.count >= S.capacity:
		return -1
	var i := S.count
	S.count += 1
	_init_particle(i)
	S.px[i] = x
	S.py[i] = y
	S.pz[i] = z
	S.vx[i] = p_vx
	S.vy[i] = p_vy
	S.vz[i] = p_vz
	for f in spawn_fns:
		f.call(S, i, dt)
	spawned += 1
	return i


## Заполнить ящик частицами по решётке (обрушение плотины, бассейн).
func fill_box(x0: float, y0: float, z0: float, x1: float, y1: float, z1: float, spacing: float, jitter: float) -> void:
	var s := maxf(0.005, spacing)
	var x := x0
	while x <= x1:
		var y := y0
		while y <= y1:
			var z := z0
			while z <= z1:
				var j := jitter * s
				var ox := (lib.random() - 0.5) * j
				var oy := (lib.random() - 0.5) * j
				var oz := (lib.random() - 0.5) * j
				if spawn_at(x + ox, y + oy, z + oz, 0, 0, 0) < 0:
					return
				z += s
			y += s
		x += s


## Заполнить вертикальный цилиндр частицами по решётке (воск свечи, древко факела).
func fill_cylinder(x: float, z: float, radius: float, y0: float, y1: float, spacing: float, shell: float = 0.0) -> void:
	var s := maxf(0.003, spacing)
	var r2 := radius * radius
	var n := floori(radius / s)
	var y := y0
	while y <= y1 + 1e-9:
		for i in range(-n, n + 1):
			for k in range(-n, n + 1):
				var dx := i * s
				var dz := k * s
				var d2 := dx * dx + dz * dz
				if d2 > r2 + 1e-12:
					continue
				# полый: только внешняя оболочка и верх (у реквизита видна лишь поверхность)
				if shell > 0 and y < y1 - 2 * s and d2 < (radius - shell) * (radius - shell):
					continue
				# небольшой разброс прячет решётку (без полос на освещённом реквизите)
				var j := s * 0.15
				var ox := (lib.random() - 0.5) * j
				var oy := (lib.random() - 0.5) * j
				var oz := (lib.random() - 0.5) * j
				if spawn_at(x + dx + ox, y + oy, z + dz + oz, 0, 0, 0) < 0:
					return
		y += s


func clear() -> void:
	S.count = 0


# ------------------------------------------------------------------ симуляция

func _init_particle(i: int) -> void:
	S.age[i] = 0
	S.life[i] = 2
	S.size0[i] = 0.1
	S.size[i] = S.size0[i]
	S.r[i] = 1; S.g[i] = 1; S.b[i] = 1; S.a[i] = 1
	S.cr[i] = 1; S.cg[i] = 1; S.cb[i] = 1; S.ca[i] = 1
	S.rot[i] = 0
	S.rotv[i] = 0
	S.temp[i] = host.ambient()
	S.fuel[i] = 0
	S.dens[i] = 0
	S.press[i] = 0
	S.mass[i] = 1
	S.frame[i] = -1
	S.seed[i] = lib.random()
	S.c1[i] = 0; S.c2[i] = 0
	S.hits[i] = 0
	S.dead[i] = 0
	S.ax[i] = 0; S.ay[i] = 0; S.az[i] = 0
	if S.trail_len:
		S.trail_count[i] = 0
		S.trail_head[i] = 0


func _rand_dir() -> PackedFloat64Array:
	var u := lib.random() * 2 - 1
	var ang := lib.random() * PI * 2
	var s := sqrt(1 - u * u)
	_dir[0] = cos(ang) * s
	_dir[1] = u
	_dir[2] = sin(ang) * s
	return _dir


## Точка и направление формы (локально, потом поворот эмиттера) -> out[0..5].
func _sample(out: PackedFloat32Array) -> void:
	var sh := shape
	var surf: bool = sh["from"] == "surface"
	var arc := maxf(0.0, minf(360.0, float(sh["arc"]))) * DEG
	var radius := float(sh["radius"])
	var x := 0.0
	var y := 0.0
	var z := 0.0
	var dx := 0.0
	var dy := 1.0
	var dz := 0.0
	match str(sh["type"]):
		"point":
			var v := _rand_dir()
			dx = v[0]; dy = v[1]; dz = v[2]
		"sphere", "hemisphere":
			var v := _rand_dir()
			if sh["type"] == "hemisphere":
				v[1] = absf(v[1])
			var r := radius * (1.0 if surf else pow(lib.random(), 1.0 / 3.0))
			x = v[0] * r; y = v[1] * r; z = v[2] * r
			dx = v[0]; dy = v[1]; dz = v[2]
		"cone":
			var ang := lib.random() * arc
			var rr := radius * (1.0 if surf else sqrt(lib.random()))
			x = cos(ang) * rr
			z = sin(ang) * rr
			y = 0
			# направление: наклон пропорционален радиальному положению (конус Unity)
			var t := rr / radius if radius > 0 else lib.random()
			var tilt := minf(89.0, float(sh["angle"])) * DEG * (t if radius > 0 else sqrt(lib.random()))
			dx = cos(ang) * sin(tilt)
			dz = sin(ang) * sin(tilt)
			dy = cos(tilt)
		"circle", "disc":
			var ang := lib.random() * arc
			var rr := radius * (1.0 if sh["type"] == "circle" or surf else sqrt(lib.random()))
			x = cos(ang) * rr
			z = sin(ang) * rr
			if sh["type"] == "circle":
				dx = cos(ang); dz = sin(ang); dy = 0
			else:
				dx = 0; dy = 1; dz = 0
		"edge":
			x = (lib.random() - 0.5) * 2 * radius
			dx = 0; dy = 1; dz = 0
		"box":
			x = (lib.random() - 0.5) * float(sh["sx"])
			y = (lib.random() - 0.5) * float(sh["sy"])
			z = (lib.random() - 0.5) * float(sh["sz"])
			if surf:
				var f := floori(lib.random() * 6)
				match f:
					0: x = float(sh["sx"]) / 2
					1: x = -float(sh["sx"]) / 2
					2: y = float(sh["sy"]) / 2
					3: y = -float(sh["sy"]) / 2
					4: z = float(sh["sz"]) / 2
					_: z = -float(sh["sz"]) / 2
			dx = 0; dy = 1; dz = 0
	var rd := float(sh["randomDir"])
	if rd > 0:
		var v := _rand_dir()
		dx = dx * (1 - rd) + v[0] * rd
		dy = dy * (1 - rd) + v[1] * rd
		dz = dz * (1 - rd) + v[2] * rd
		var l := sqrt(dx * dx + dy * dy + dz * dz)
		if l == 0:
			l = 1
		dx /= l; dy /= l; dz /= l
	var m := _m
	out[0] = m[0] * x + m[1] * y + m[2] * z
	out[1] = m[3] * x + m[4] * y + m[5] * z
	out[2] = m[6] * x + m[7] * y + m[8] * z
	out[3] = m[0] * dx + m[1] * dy + m[2] * dz
	out[4] = m[3] * dx + m[4] * dy + m[5] * dz
	out[5] = m[6] * dx + m[7] * dy + m[8] * dz


## Рождает `n` из формы у эмиттера (или в точке запроса; `from_pos` - вдоль пути от прошлой позиции).
func _spawn(n: int, req: Variant, from_pos: Variant = null, p_dt: float = 0.0) -> void:
	var t := _tmp
	for k in n:
		if S.count >= S.capacity:
			return
		var i := S.count
		S.count += 1
		_init_particle(i)
		_sample(t)
		var speed := float(shape["speedMin"]) + lib.random() * (float(shape["speedMax"]) - float(shape["speedMin"]))
		var bx: float
		var by: float
		var bz: float
		if req != null:
			bx = req["x"]; by = req["y"]; bz = req["z"]
		elif from_pos != null:
			var f := (k + lib.random()) / n
			bx = from_pos[0] + (pos[0] - from_pos[0]) * f
			by = from_pos[1] + (pos[1] - from_pos[1]) * f
			bz = from_pos[2] + (pos[2] - from_pos[2]) * f
		else:
			bx = pos[0]; by = pos[1]; bz = pos[2]
		S.px[i] = bx + t[0]
		S.py[i] = by + t[1]
		S.pz[i] = bz + t[2]
		S.vx[i] = t[3] * speed
		S.vy[i] = t[4] * speed
		S.vz[i] = t[5] * speed
		if req != null and req["inherit"]:
			S.vx[i] += req["vx"] * req["inherit"]
			S.vy[i] += req["vy"] * req["inherit"]
			S.vz[i] += req["vz"] * req["inherit"]
		for f in spawn_fns:
			f.call(S, i, dt)
		# непрерывная эмиссия - вразброс по кадру
		if p_dt > 0:
			var sub := lib.random() * p_dt
			S.px[i] += S.vx[i] * sub
			S.py[i] += S.vy[i] * sub
			S.pz[i] += S.vz[i] * sub
			S.age[i] += sub
		spawned += 1


func _emitting() -> bool:
	return time >= start_delay and (looping or time - start_delay < duration)


func _emit(p_dt: float) -> void:
	var mx := pos[0] - _prev_pos[0]
	var my := pos[1] - _prev_pos[1]
	var mz := pos[2] - _prev_pos[2]
	var moved := sqrt(mx * mx + my * my + mz * mz)
	if _emitting():
		_emit_acc += rate * p_dt
		var n := floorf(_emit_acc)
		_emit_acc -= n
		if n > 0:
			_spawn(int(n), null, null, p_dt)
		if rate_distance > 0:
			_dist_acc += moved * rate_distance
			var m := floorf(_dist_acc)
			_dist_acc -= m
			if m > 0:
				_spawn(int(m), null, _prev_pos.duplicate())
		# залпы (повтор каждый цикл при зацикливании)
		var local := time - start_delay
		var cycle_t := fmod(local, duration) if looping else local
		var cycle := int(floorf(local / duration)) if looping else 0
		if cycle != _cycle:
			_cycle = cycle
			for b in bursts:
				b["fired"] = 0
		for b in bursts:
			while b["fired"] < b["cycles"] and cycle_t >= b["time"] + b["fired"] * b["interval"]:
				_spawn(b["count"], null)
				b["fired"] += 1
	_prev_pos[0] = pos[0]
	_prev_pos[1] = pos[1]
	_prev_pos[2] = pos[2]
	if not _requests.is_empty():
		var reqs := _requests
		_requests = []
		for r in reqs:
			_spawn(r["count"], r)


## После кода старта графа.
func began() -> void:
	_prev_pos = pos.duplicate()


## Перезапуск времени и эмиссии (настройки и обработчики остаются).
func restart() -> void:
	time = 0
	_emit_acc = 0
	_dist_acc = 0
	_requests = []
	_cycle = -1
	for b in bursts:
		b["fired"] = 0
	_prev_pos = pos.duplicate()
	S.count = 0


func step(p_dt: float) -> void:
	var t0 := Time.get_ticks_usec()
	dt = p_dt
	spawned = 0
	time += p_dt
	for f in frame_fns:
		f.call(time, p_dt)
	_emit(p_dt)

	# ---- обновление частиц (граф) ----
	var upd := update_fns
	var death := death_fns
	var age := S.age
	var life := S.life
	var dead := S.dead
	var ax := S.ax
	var ay := S.ay
	var az := S.az
	var i := 0
	if program != null and program.has_method("_particles_update"):
		program._particles_update(S, p_dt)
		i = S.count
	while i < S.count:
		age[i] += p_dt
		ax[i] = 0; ay[i] = 0; az[i] = 0
		if age[i] >= life[i]:
			dead[i] = 1
		else:
			for f in upd:
				f.call(S, i, p_dt)
		if dead[i] > 0 and not death.is_empty():
			for f in death:
				f.call(S, i, p_dt)
		i += 1
	S.compact()

	# ---- физика (с подшагами SPH) ----
	var subs := clampi(i32(sph.cfg["substeps"]), 1, 8) if sph != null else 1
	var h := p_dt / subs
	var any_dead := false
	var px := S.px
	var py := S.py
	var pz := S.pz
	var vx := S.vx
	var vy := S.vy
	var vz := S.vz
	var rt := S.rot
	var rv := S.rotv
	var simple := _simple_collision()
	for s in subs:
		var fx := PackedFloat32Array()
		var fy := PackedFloat32Array()
		var fz := PackedFloat32Array()
		var forces := false
		if sph != null:
			sph.compute(S, h)
			fx = sph.fx
			fy = sph.fy
			fz = sph.fz
			forces = true
			# SPH на C++ подменяет массивы скорости
			vx = S.vx
			vy = S.vy
			vz = S.vz
		if _native != null:
			# интегрирование и столкновения на C++; обработчики ударов - здесь, по порядку частиц
			for k in _native.integrate(S, S.count, h, fx, fy, fz, forces, collision, bounds):
				for f in collision_fns:
					f.call(S, k, dt)
				if S.age[k] >= S.life[k]:
					S.dead[k] = 1
			px = S.px
			py = S.py
			pz = S.pz
			vx = S.vx
			vy = S.vy
			vz = S.vz
			rt = S.rot
			if not simple:
				dead = S.dead
				for k in S.count:
					if dead[k] > 0:
						any_dead = true
						break
			continue
		for k in S.count:
			var aax: float = ax[k]
			var aay: float = ay[k]
			var aaz: float = az[k]
			if forces:
				aax += fx[k]
				aay += fy[k]
				aaz += fz[k]
			vx[k] += aax * h
			vy[k] += aay * h
			vz[k] += aaz * h
			px[k] += vx[k] * h
			py[k] += vy[k] * h
			pz[k] += vz[k] * h
			rt[k] += rv[k] * h
			if simple:
				continue
			if _collide(k):
				any_dead = true
	if any_dead:
		if not death.is_empty():
			for k in S.count:
				if dead[k] > 0:
					for f in death:
						f.call(S, k, p_dt)
		S.compact()
	if S.trail_len:
		_record_trails()
	step_ms = (Time.get_ticks_usec() - t0) / 1000.0


## Нет ни земли, ни сфер, ни ящика - столкновения можно не проверять (результат тот же).
func _simple_collision() -> bool:
	return not collision["ground"] and collision["spheres"].is_empty() and not bounds["enabled"]


## Земля, сферы, ящик. true - частица убита.
func _collide(i: int) -> bool:
	var c := collision
	var hit := false
	var rad: float = S.size[i] * float(c["radiusScale"])
	var gy := float(c["groundY"])
	if c["ground"] and S.py[i] < gy + rad:
		S.py[i] = gy + rad
		if S.vy[i] < 0:
			S.vimp[i] = -S.vy[i]
			S.vy[i] = -S.vy[i] * float(c["bounce"])
			S.vx[i] *= 1 - float(c["friction"])
			S.vz[i] *= 1 - float(c["friction"])
			hit = true
	for sp in c["spheres"]:
		var dx: float = S.px[i] - sp["x"]
		var dy: float = S.py[i] - sp["y"]
		var dz: float = S.pz[i] - sp["z"]
		var d := sqrt(dx * dx + dy * dy + dz * dz)
		var R: float = sp["r"] + rad
		if d < R and d > 1e-6:
			var nx := dx / d
			var ny := dy / d
			var nz := dz / d
			S.px[i] = sp["x"] + nx * R
			S.py[i] = sp["y"] + ny * R
			S.pz[i] = sp["z"] + nz * R
			var vn: float = S.vx[i] * nx + S.vy[i] * ny + S.vz[i] * nz
			if vn < 0:
				var bo := float(c["bounce"])
				var fr := 1 - float(c["friction"])
				S.vimp[i] = -vn
				S.vx[i] -= (1 + bo) * vn * nx
				S.vy[i] -= (1 + bo) * vn * ny
				S.vz[i] -= (1 + bo) * vn * nz
				S.vx[i] *= fr
				S.vy[i] *= fr
				S.vz[i] *= fr
				hit = true
	var b := bounds
	if b["enabled"]:
		# groundModeBoundary Galaxy Engine в 3D: отражение с затуханием, трение вдоль стенки
		var keep := 1 - float(b["friction"])
		var damp := float(b["damping"])
		var lo: Array = b["min"]
		var hi: Array = b["max"]
		if S.px[i] < lo[0]:
			S.px[i] = lo[0]
			if S.vx[i] < 0: S.vx[i] *= -damp
			S.vy[i] *= keep; S.vz[i] *= keep
		if S.px[i] > hi[0]:
			S.px[i] = hi[0]
			if S.vx[i] > 0: S.vx[i] *= -damp
			S.vy[i] *= keep; S.vz[i] *= keep
		if S.py[i] < lo[1]:
			S.py[i] = lo[1]
			if S.vy[i] < 0: S.vy[i] *= -damp
			S.vx[i] *= keep; S.vz[i] *= keep
		if S.py[i] > hi[1]:
			S.py[i] = hi[1]
			if S.vy[i] > 0: S.vy[i] *= -damp
			S.vx[i] *= keep; S.vz[i] *= keep
		if S.pz[i] < lo[2]:
			S.pz[i] = lo[2]
			if S.vz[i] < 0: S.vz[i] *= -damp
			S.vx[i] *= keep; S.vy[i] *= keep
		if S.pz[i] > hi[2]:
			S.pz[i] = hi[2]
			if S.vz[i] > 0: S.vz[i] *= -damp
			S.vx[i] *= keep; S.vy[i] *= keep
	if hit:
		S.hits[i] += 1
		if float(c["lifeLoss"]) > 0:
			S.age[i] += S.life[i] * float(c["lifeLoss"])
		if c["kill"]:
			S.dead[i] = 1
		for f in collision_fns:
			f.call(S, i, dt)
		if S.age[i] >= S.life[i]:
			S.dead[i] = 1
	return S.dead[i] > 0


func _record_trails() -> void:
	var L := S.trail_len
	var md2 := float(trails["minDist"]) * float(trails["minDist"])
	var tr := S.trail
	for i in S.count:
		var base := i * L * 3
		var cnt := S.trail_count[i]
		if cnt > 0:
			var last := (S.trail_head[i] - 1 + L) % L
			var o := base + last * 3
			var dx: float = S.px[i] - tr[o]
			var dy: float = S.py[i] - tr[o + 1]
			var dz: float = S.pz[i] - tr[o + 2]
			if dx * dx + dy * dy + dz * dz < md2:
				continue
		var o2 := base + S.trail_head[i] * 3
		tr[o2] = S.px[i]
		tr[o2 + 1] = S.py[i]
		tr[o2 + 2] = S.pz[i]
		S.trail_head[i] = (S.trail_head[i] + 1) % L
		if cnt < L:
			S.trail_count[i] = cnt + 1
