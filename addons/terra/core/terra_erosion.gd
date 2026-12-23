@tool
class_name TerraErosionJob
extends RefCounted
## TS4: эрозия участка мира — гидравлическая (трубы, Mei 2007) + термическая (terracore TerraErosion) в фоне.
## 1) start(): область уровня `level` (квадрат size м вокруг (cx, cz), по сетке уровня) собирается из тайлов
##    (главный поток), симуляция — в рабочем потоке порциями (прогресс, cancel());
## 2) poll() (главный поток, каждый кадр) — когда готово, apply(): разница «после − до» с плавным краем
##    (feather м — к краю области изменение гаснет, без ступеньки к соседям) прибавляется:
##    * к тайлам уровня level — высоты и слой наносов (sediment: + осело / − смыто), тайлы — «опорные»
##      (TerraWorld.register_authority: более мелкие уровни генератор строит от них);
##    * к уже существующим (изменённым / сохранённым) тайлам мельче — билинейно; сгенерированные мельче —
##      перестраиваются (generate_tile берёт размытый предок + детали генератора);
##    * пирамида выше — пересчёт. Результат — снимки {before, after} для отмены (TerraBrush.apply_snapshot).

## Модель «горы по стоку» (model = "stream_power", terracore TerraUplift, claude/landforms_plan.md п. 1): закон
## мощности потока по карте поднятия — огибающая (сам рельеф участка: пятно — массив, гряда — хребет) → хребты с
## отрогами и ветвистые долины; params — TerraUplift.defaults() (+ spectral — складки спектра в поднятии).
## Слой наносов не меняется (поднятие — не наносы).

signal finished(snap: Dictionary)

var world: TerraWorld
var level := 1
var cx := 0.0
var cz := 0.0
var size := 1024.0               ## м
var feather := 64.0              ## м
## V1 (20.12): контур области (мировые x, z) — изменение только внутри (плавный край area_feather, м); пусто — квадрат.
var area_poly := PackedVector2Array()
var area_feather := 8.0
var iterations := 400
var chunk := 20
var params := {}                 ## TerraErosion.defaults() (или TerraUplift.defaults()) + свои; cell подставляется
var model := "pipes"             ## pipes — вода и наносы (Mei 2007); stream_power — горы по стоку; micro — микрорельеф зон;
                                 ## dunes — дюны (автомат Вернера, terracore TerraDunes); glacier — ледники (TerraGlacier:
                                 ## троги, кары, морены); snow — снег (snow_cover: сход, наметание, карнизы); fault — разлом
                                 ## (fault_apply; линия через центр участка: params angle, length, bend); volcano — вулкан
                                 ## (volcano_apply в центре участка: конус, кратер, кальдера, побочные конусы, лава); karst —
                                 ## карст (karst_surface: воронки, увалы, полье) и пещера (cave_network / lava_tube) — ходы
                                 ## в caves (мировые м), в воксели их ставит TerraCaves.place
## karst: ходы пещеры {segs, spheres, base, spring, length, inlets} (после run) и воронки (x, z, r, глубина …)
var caves := {}
var dolines := PackedFloat32Array()
## dunes: песок только в зонах с этими пресетами (по весу зоны; пусто — везде)
var sand_zones: PackedStringArray = []
## Зоны участка (TerraZones рельефа): micro — веса зон для микрорельефа; stream_power с use_zone_k — размываемость
## зон (relief.erode_k) как карта K (лес держит грунт, лёсс степи размывается).
var zones = null                 ## TerraZones — вернутся с зонами (T5); пока null: микрорельеф и K по зонам недоступны
var use_zone_k := false
var micro_strength := 1.0
var micro_seed := 1
## stream_power: огибающая, прибавляемая к рельефу участка перед расчётом: {kind: "dome" (массив) | "range"
## (хребет) | "plateau" (плато — столовые горы, каньоны), height (м), angle (°, направление), length, width (доли
## участка)}; пусто — только рельеф.
var envelope := {}

## Пласты пород (п. 2, terracore strata.h): пачка [толщина м, твёрдость (K ÷), откос °], повторяется по высоте;
## dip / dip_dir — наклон пластов, warp — изгиб (складки). В params["strata"] (stream_power).
const STRATA_PRESETS := {
	"none": {"name": "однородная порода"},
	"caprock": {"name": "твёрдая шапка — столовые горы, останцы", "layers": [[60, 6.0, 78], [260, 1.0, 32]],
		"jitter": 0.1},
	"canyon": {"name": "ступени каньона (чередование пород)", "layers": [[70, 5.0, 76], [90, 1.0, 34], [50, 3.0, 66],
		[120, 1.2, 36], [40, 6.0, 80], [80, 0.8, 30]], "jitter": 0.3},
	"traps": {"name": "траппы — лестница (Путорана)", "layers": [[35, 4.5, 74], [18, 1.0, 33]], "jitter": 0.35},
	"cuesta": {"name": "куэсты — наклонные пласты", "layers": [[80, 5.0, 62], [150, 1.0, 28]], "dip": 7.0,
		"dip_dir": 30.0},
	"folded": {"name": "смятые пласты (складки)", "layers": [[60, 4.0, 66], [90, 1.0, 32]], "warp": 250.0,
		"warp_scale": 2500.0},
}
const STRATA_IDS := ["none", "caprock", "canyon", "traps", "cuesta", "folded"]
var threads := 0

var state := "idle"              ## idle | running | done | cancelled | error
var progress := 0.0
var elapsed_ms := 0.0
var snapshot := {}

var _rgx0 := 0
var _rgz0 := 0
var _w := 0
var _h := 0
var _before := PackedFloat32Array()
var _after := PackedFloat32Array()
var _flow := PackedFloat32Array()
var _task := -1
var _cancel := false
var _mutex := Mutex.new()
var _t0 := 0


static func _cls(p_model: String) -> StringName:
	return {"stream_power": &"TerraUplift", "dunes": &"TerraDunes", "glacier": &"TerraGlacier"}.get(p_model, &"TerraErosion")


static func available(p_model := "pipes") -> bool:
	if p_model in ["micro", "snow", "fault", "volcano", "karst"]:
		var c := TerraNative.core()
		return c != null and c.has_method({"micro": "micro_relief", "snow": "snow_cover", "fault": "fault_apply",
			"volcano": "volcano_apply", "karst": "cave_network"}[p_model])
	return ClassDB.class_exists(_cls(p_model))


static func default_params(p_model := "pipes") -> Dictionary:
	if not available(p_model) or p_model in ["micro", "snow", "fault", "volcano", "karst"]:
		return {}
	var e = ClassDB.instantiate(_cls(p_model))
	return e.call("defaults")


func _init(p_world: TerraWorld = null) -> void:
	world = p_world


## Область в отсчётах уровня: [rgx0, rgz0, w, h].
func region() -> Array:
	var sp := world.spacing_at(level)
	var half := size * 0.5
	var x0 := floori((cx - half) / sp)
	var z0 := floori((cz - half) / sp)
	var w := maxi(8, int(ceil(size / sp)) + 1)
	return [x0, z0, w, w]


func start() -> bool:
	if not available(model) or world == null or state == "running":
		return false
	var r := region()
	_rgx0 = r[0]
	_rgz0 = r[1]
	_w = r[2]
	_h = r[3]
	var m := world.n - 1
	var tiles := []
	var coords := PackedInt64Array()
	for tz in range(floori(float(_rgz0) / m), floori(float(_rgz0 + _h - 1) / m) + 1):
		for tx in range(floori(float(_rgx0) / m), floori(float(_rgx0 + _w - 1) / m) + 1):
			var t := world.editable_tile(level, tx, tz)
			tiles.append(t.heights)
			coords.append(tx)
			coords.append(tz)
	_before = TerraNative.core().call("region_gather", tiles, coords, world.n, _rgx0, _rgz0, _w, _h)
	var p := default_params(model)
	p.merge(params, true)
	p["cell"] = world.spacing_at(level)
	var spl := model == "stream_power"
	if model == "snow" or model == "fault" or model == "volcano" or model == "karst":
		p["origin_x"] = _rgx0 * world.spacing_at(level)
		p["origin_z"] = _rgz0 * world.spacing_at(level)
		if model == "karst":
			return _start_karst(p)
		if model == "fault":
			p["line"] = fault_line(cx, cz, float(p.get("angle", 0.0)), float(p.get("length", 3000.0)),
				float(p.get("bend", 0.0)))
		if model == "volcano":
			p["cx"] = cx
			p["cz"] = cz
		return _start_snow(p, {"fault": "fault_apply", "volcano": "volcano_apply"}.get(model, "snow_cover"))
	if model == "dunes" or model == "glacier":
		p["iters"] = iterations
	if model == "dunes":
		if not sand_zones.is_empty() and zones != null and zones.zone_set != null:
			var zg := zone_grid()
			if not zg.is_empty():
				var ks := PackedFloat32Array()
				for z in zones.zone_set.zones:
					ks.append(1.0 if z != null and (z.preset_id in sand_zones or z.id in sand_zones) else 0.0)
				p["_k_map"] = zone_k_map(zg, ks)
	if spl:
		p["origin_x"] = _rgx0 * world.spacing_at(level)
		p["origin_z"] = _rgz0 * world.spacing_at(level)
		p["iters"] = iterations
	_cancel = false
	state = "running"
	progress = 0.0
	_t0 = Time.get_ticks_msec()
	var before := _before
	var w := _w
	var h := _h
	var iters := iterations
	var ch := chunk
	var th := threads
	var env := envelope.duplicate()
	if model == "micro":
		return _start_micro(p)
	if spl and use_zone_k and zones != null and zones.zone_set != null:
		var zg := zone_grid()
		if not zg.is_empty():
			p["_k_map"] = zone_k_map(zg, zones.zone_set.erode_k_list())
	_task = WorkerThreadPool.add_task(func() -> void:
		var e = ClassDB.instantiate(_cls(model))
		var km: PackedFloat32Array = p.get("_k_map", PackedFloat32Array())
		p.erase("_k_map")
		if model == "dunes" or model == "glacier":
			e.call("setup", before, w, h, p, km)
		elif spl:
			e.call("setup", envelope_add(before, w, h, env) if not env.is_empty() else before, w, h, p, km)
		else:
			e.call("setup", before, w, h, p)
		var done := 0
		while done < iters:
			_mutex.lock()
			var stop := _cancel
			_mutex.unlock()
			if stop:
				return
			var k := mini(ch, iters - done)
			e.call("run", k, th)
			done += k
			_mutex.lock()
			progress = float(done) / iters
			_mutex.unlock()
		var res: PackedFloat32Array = e.call("get_heights")
		var fl: PackedFloat32Array = e.call("get_flow")
		_mutex.lock()
		_after = res
		_flow = fl
		_mutex.unlock(), false, "terra erosion")
	return true


## Снег: толщина от terracore snow_cover (сход, ветер, карнизы) — к высотам, одним вызовом в потоке.
## Линия разлома через (x, z): направление angle° (от +x к +z), длина, изгиб (стрела дуги, м) — 9 точек.
static func fault_line(x: float, z: float, angle: float, length: float, bend: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var a := deg_to_rad(angle)
	var t := Vector2(cos(a), sin(a))
	var nrm := Vector2(-t.y, t.x)
	for k in 9:
		var u := k / 8.0 * 2.0 - 1.0
		out.append(Vector2(x, z) + t * (u * length * 0.5) + nrm * (bend * (1.0 - u * u)))
	return out


func _start_snow(p: Dictionary, method := "snow_cover") -> bool:
	_cancel = false
	state = "running"
	progress = 0.0
	_t0 = Time.get_ticks_msec()
	var before := _before
	var w := _w
	var h := _h
	var sp := p.duplicate()
	_task = WorkerThreadPool.add_task(func() -> void:
		var res := before.duplicate()
		var d: PackedFloat32Array
		if method == "fault_apply" or method == "volcano_apply":
			res = TerraNative.core().call(method, before, w, h, sp)
			d = PackedFloat32Array()
			d.resize(res.size())
			for k in res.size():
				d[k] = 0.0 if is_nan(res[k]) else res[k] - before[k]
		else:
			d = TerraNative.core().call("snow_cover", before, w, h, sp)
			# высота снега в рельеф — по выбору (покров слоем — в control, см. apply)
			if bool(sp.get("height", true)):
				for k in res.size():
					if not is_nan(res[k]):
						res[k] += d[k]
		_mutex.lock()
		_after = res
		_flow = d
		progress = 1.0
		_mutex.unlock(), false, "terra " + method)
	return true


## Карст: воронки / полье — к высотам; пещера — по новым высотам (входы — самые крупные воронки), в рабочем потоке.
## params: cave (none | branch | maze | tube), density, doline_r_min, doline_r_max, depth_k, uvala, polje_r,
## polje_depth, polje_dir; пещера — js, joint_dir, joint_angle, bed, dip, dip_dir, roof, depth, r_min, r_max,
## chambers, maze_keep, maze_r, inlets (число), open_inlets; трубка — tube_r, tube_length, skylights, sinuosity, roof.
func _start_karst(p: Dictionary) -> bool:
	_cancel = false
	state = "running"
	progress = 0.0
	_t0 = Time.get_ticks_msec()
	caves = {}
	dolines = PackedFloat32Array()
	var before := _before
	var w := _w
	var h := _h
	var kp := p.duplicate()
	kp["r_min"] = float(p.get("doline_r_min", 5.0))
	kp["r_max"] = float(p.get("doline_r_max", 40.0))
	kp["polje_x"] = cx
	kp["polje_z"] = cz
	var cp := p.duplicate()
	var x0 := cx
	var z0 := cz
	_task = WorkerThreadPool.add_task(func() -> void:
		var core := TerraNative.core()
		var hk := before
		var dl := PackedFloat32Array()
		if float(kp.get("density", 0.0)) > 0.0 or float(kp.get("polje_r", 0.0)) > 0.0:
			var k: Dictionary = core.call("karst_surface", before, w, h, kp)
			hk = k["heights"]
			dl = k["dolines"]
		var kind := str(cp.get("cave", "branch"))
		var cv := {}
		if kind == "tube":
			cv = core.call("lava_tube", hk, w, h, {"cell": cp["cell"], "origin_x": cp["origin_x"],
				"origin_z": cp["origin_z"], "x": x0, "z": z0, "length": float(cp.get("tube_length", 2000.0)),
				"r": float(cp.get("tube_r", 4.0)), "roof": float(cp.get("roof", 4.0)),
				"skylights": float(cp.get("skylights", 3.0)), "sinuosity": float(cp.get("sinuosity", 0.3)),
				"seed": int(cp.get("seed", 1))})
		elif kind == "branch" or kind == "maze":
			cp["type"] = kind
			var n_in := int(cp.get("inlets", 6))
			# входы — самые крупные воронки (вес — площадь)
			var order := []
			for q in range(0, dl.size(), 4):
				order.append(q)
			order.sort_custom(func(a, b): return dl[a + 2] > dl[b + 2])
			var inl := PackedFloat32Array()
			for q in order.slice(0, n_in):
				inl.append_array([dl[q], dl[q + 1], dl[q + 2] * dl[q + 2] / 100.0])
			cp["inlets"] = inl
			cp["auto_inlets"] = n_in
			cv = core.call("cave_network", hk, w, h, cp)
		var d := PackedFloat32Array()
		d.resize(hk.size())
		for k in hk.size():
			d[k] = 0.0 if is_nan(hk[k]) else hk[k] - before[k]
		_mutex.lock()
		_after = hk
		_flow = d
		caves = cv
		dolines = dl
		progress = 1.0
		_mutex.unlock(), false, "terra karst")
	return true


## Снег слоем: в слова control тайла — количество снега (биты 20–23) из участка (cov — количество × плавный край,
## fw — плавный край: вне участка прежнее значение остаётся). Тайл без control — «авто».
func _write_snow_cover(t: TerraTile, core, tgx0: int, tgz0: int, ratio: int, cov: PackedFloat32Array,
		fw: PackedFloat32Array) -> void:
	var nn := world.n * world.n
	var z := PackedFloat32Array()
	z.resize(nn)
	z.fill(0.0)
	var cv: PackedFloat32Array = core.call("region_add", z, world.n, tgx0, tgz0, ratio, cov, _w, _h, _rgx0, _rgz0)
	var wv: PackedFloat32Array = core.call("region_add", z, world.n, tgx0, tgz0, ratio, fw, _w, _h, _rgx0, _rgz0)
	if t.control.size() != nn:
		t.control = PackedInt32Array()
		t.control.resize(nn)
		t.control.fill(TerraControl.DEFAULT)
	var c := t.control
	for i in nn:
		if wv[i] <= 0.001:
			continue
		var old := float((c[i] >> 20) & 15) / 15.0
		var nv := old * (1.0 - wv[i]) + cv[i]
		c[i] = (c[i] & ~(15 << 20)) | (clampi(roundi(nv * 15.0), 0, 15) << 20)
	t.control = c


## Микрорельеф зон: Δ от terracore micro_relief по весам зон участка — в рабочем потоке, одним вызовом.
func _start_micro(p: Dictionary) -> bool:
	var zg := zone_grid() if zones != null and zones.zone_set != null else {}
	if zg.is_empty():
		state = "error"
		return false
	var sp := world.spacing_at(level)
	var mp := {"cell": sp, "origin_x": _rgx0 * sp, "origin_z": _rgz0 * sp, "seed": micro_seed,
		"strength": micro_strength, "zones": zones.zone_set.micro_recipes(), "zone_info": zg["info"], "zw": zg["zw"],
		"zh": zg["zh"], "zratio": zg["zratio"], "zoff_x": zg["zoff_x"], "zoff_z": zg["zoff_z"]}
	var before := _before
	var w := _w
	var h := _h
	_task = WorkerThreadPool.add_task(func() -> void:
		var d: PackedFloat32Array = TerraNative.core().call("micro_relief", before, w, h, mp)
		var res := before.duplicate()
		for k in res.size():
			if not is_nan(res[k]):
				res[k] += d[k]
		_mutex.lock()
		_after = res
		_flow = d
		progress = 1.0
		_mutex.unlock(), false, "terra micro relief")
	return true


## Веса зон участка: info тайлов уровня зон (ближайший к уровню участка из покрытых) → сетка float
## {info, zw, zh, zratio (клеток участка на клетку зон), zoff_x, zoff_z}; пусто — зон нет.
func zone_grid() -> Dictionary:
	if zones == null or zones.zone_set == null:
		return {}
	var zl := clampi(level, zones.min_level(), zones.max_level())
	var zr := pow(2.0, zl - level)
	var zx0 := floori(_rgx0 / zr)
	var zz0 := floori(_rgz0 / zr)
	var zw := ceili((_rgx0 + _w) / zr) - zx0 + 1
	var zh := ceili((_rgz0 + _h) / zr) - zz0 + 1
	var m := world.n - 1
	var info := PackedFloat32Array()
	info.resize(zw * zh)
	info.fill(float(255 | (255 << 8)))
	for tz in range(floori(float(zz0) / m), floori(float(zz0 + zh - 1) / m) + 1):
		for tx in range(floori(float(zx0) / m), floori(float(zx0 + zw - 1) / m) + 1):
			var ti = zones.get_info(zl, tx, tz)
			if ti == null:
				var e = zones.compute_now(zl, tx, tz)
				ti = e[1] if e != null else null
			if ti == null:
				continue
			var tinfo: PackedInt32Array = ti
			for j in range(maxi(0, zz0 - tz * m), mini(world.n, zz0 + zh - tz * m)):
				var gj := tz * m + j - zz0
				for i in range(maxi(0, zx0 - tx * m), mini(world.n, zx0 + zw - tx * m)):
					info[gj * zw + tx * m + i - zx0] = float(tinfo[j * world.n + i])
	return {"info": info, "zw": zw, "zh": zh, "zratio": zr, "zoff_x": _rgx0 / zr - zx0, "zoff_z": _rgz0 / zr - zz0}


## Карта K участка по размываемости зон (вес зоны1 · k1 + вес зоны2 · k2; нет зоны — 1).
func zone_k_map(zg: Dictionary, ks: PackedFloat32Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(_w * _h)
	var info: PackedFloat32Array = zg["info"]
	var zw: int = zg["zw"]
	var zh: int = zg["zh"]
	var zr: float = zg["zratio"]
	for j in _h:
		var zj := clampi(floori(zg["zoff_z"] + (j + 0.5) / zr), 0, zh - 1)
		for i in _w:
			var zi := clampi(floori(zg["zoff_x"] + (i + 0.5) / zr), 0, zw - 1)
			var v := int(info[zj * zw + zi])
			var z1 := v & 255
			var z2 := (v >> 8) & 255
			var w1 := ((v >> 16) & 255) / 255.0
			var k1 := ks[z1] if z1 < ks.size() else 1.0
			var k2 := ks[z2] if z2 < ks.size() else k1
			out[j * _w + i] = k1 if z2 == 255 else k1 * w1 + k2 * (1.0 - w1)
	return out


## Рельеф + огибающая (купол — массив, гряда — хребет) в координатах участка (−1..1), плавно к краю.
static func envelope_add(src: PackedFloat32Array, w: int, h: int, env: Dictionary) -> PackedFloat32Array:
	var out := src.duplicate()
	var kind := str(env.get("kind", ""))
	var H := float(env.get("height", 1500.0))
	var a := deg_to_rad(float(env.get("angle", 30.0)))
	var L := clampf(float(env.get("length", 0.8)), 0.05, 1.0)
	var Wd := clampf(float(env.get("width", 0.3)), 0.02, 1.0)
	var ca := cos(a)
	var sa := sin(a)
	for j in h:
		var v := (j + 0.5) / h * 2.0 - 1.0
		for i in w:
			var u := (i + 0.5) / w * 2.0 - 1.0
			var s := 0.0
			if kind == "plateau":
				# прямоугольник со скруглением (суперэллипс), ровный верх, крутой край
				var x := (u * ca + v * sa) / L
				var y := (-u * sa + v * ca) / maxf(0.05, Wd * 2.0)
				var r := pow(pow(absf(x), 4.0) + pow(absf(y), 4.0), 0.25)
				s = 1.0 - smoothstep(0.82, 1.0, r)
			elif kind == "dome":
				var r := sqrt(u * u + v * v) / maxf(0.05, Wd * 2.0)
				s = exp(-r * r * 3.0)
			elif kind == "range":
				var x := u * ca + v * sa
				var y := -u * sa + v * ca
				s = exp(-pow(y / Wd, 2.0)) * (1.0 - smoothstep(L * 0.7, L, absf(x)))
			# к краю участка — на нет (край — базис эрозии)
			var e := minf(minf(1.0 - absf(u), 1.0 - absf(v)) / 0.12, 1.0)
			var k := j * w + i
			if not is_nan(out[k]):
				out[k] += H * s * maxf(0.0, e)
	return out


func cancel() -> void:
	_mutex.lock()
	_cancel = true
	_mutex.unlock()


## Главный поток: true — закончено (применено / отменено).
func poll() -> bool:
	if state != "running":
		return state != "idle"
	if not WorkerThreadPool.is_task_completed(_task):
		elapsed_ms = Time.get_ticks_msec() - _t0
		return false
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	elapsed_ms = Time.get_ticks_msec() - _t0
	if _cancel or _after.size() != _w * _h:
		state = "cancelled"
		return true
	snapshot = apply()
	state = "done"
	finished.emit(snapshot)
	return true


## Сделать всё сразу (тесты): start + ожидание + apply.
func run_now() -> Dictionary:
	if not start():
		return {}
	while not poll():
		OS.delay_msec(5)
	return snapshot


## Разница с плавным краем (NaN — пустота не трогается).
func delta() -> PackedFloat32Array:
	var d := PackedFloat32Array()
	d.resize(_w * _h)
	var fs := maxf(feather / world.spacing_at(level), 1.0)
	for j in _h:
		var ej := mini(j, _h - 1 - j)
		for i in _w:
			var k := j * _w + i
			var a := _before[k]
			var b := _after[k]
			if is_nan(a) or is_nan(b):
				d[k] = 0.0
				continue
			var e := float(mini(ej, mini(i, _w - 1 - i)))
			d[k] = (b - a) * smoothstep(0.0, fs, e)
	if area_poly.size() >= 3:
		var mk := TerraAreaOps.mask_of(area_poly, area_feather, {"w": _w, "h": _h, "rgx0": _rgx0, "rgz0": _rgz0,
			"sp": world.spacing_at(level)})
		for k in d.size():
			d[k] *= mk[k]
	return d


func flow() -> PackedFloat32Array:
	return _flow


func apply() -> Dictionary:
	var core := TerraNative.core()
	var d := delta()
	# снег слоем: глубина → количество снега (полный покров с snow_full м) в control map (биты 20–23)
	var cover_on := model == "snow" and bool(params.get("cover", true)) and _flow.size() == _w * _h
	var cov_r := PackedFloat32Array()
	var fw_r := PackedFloat32Array()
	if cover_on:
		var full := maxf(0.01, float(params.get("snow_full", 0.4)))
		var fs := maxf(feather / world.spacing_at(level), 1.0)
		cov_r.resize(_w * _h)
		fw_r.resize(_w * _h)
		for j in _h:
			var ej := mini(j, _h - 1 - j)
			for i in _w:
				var kk := j * _w + i
				var fwv := smoothstep(0.0, fs, float(mini(ej, mini(i, _w - 1 - i))))
				fw_r[kk] = fwv
				cov_r[kk] = clampf(_flow[kk] / full, 0.0, 1.0) * fwv
	var m := world.n - 1
	var before := {}
	var after := {}
	var touched := {}            ## уровень → Array[Vector2i]
	# сначала уровень level (опорные тайлы), потом мельче (сгенерированные мельче строятся от уже размытых опорных)
	var order: Array = [level]
	order.append_array(range(0, level))
	for lvv in order:
		var lv: int = lvv
		var ratio := 1 << (level - lv)
		var x0 := floori(float(_rgx0) * ratio / m)
		var x1 := floori(float((_rgx0 + _w - 1) * ratio) / m)
		var z0 := floori(float(_rgz0) * ratio / m)
		var z1 := floori(float((_rgz0 + _h - 1) * ratio) / m)
		if lv < level and (x1 - x0 + 1) * (z1 - z0 + 1) > 4096:
			continue        # слишком мелко для такой области — эти уровни строит генератор от опорных
		var coords := []
		for tz in range(z0, z1 + 1):
			for tx in range(x0, x1 + 1):
				var t := world.cached(lv, tx, tz)
				var stored := world.store != null and world.store.has_tile(lv, tx, tz)
				if lv < level and t == null and not stored:
					continue    # нет — построится от опорного предка при загрузке
				if t == null:
					t = world.get_tile(lv, tx, tz) if lv < level else world.editable_tile(lv, tx, tz)
				if t == null:
					continue
				var k := t.key()
				before[k] = {"h": t.heights.duplicate(), "s": t.sediment.duplicate()}
				if cover_on:
					before[k]["c"] = t.control.duplicate()
				if lv < level and t.generated and not t.dirty:
					# сгенерированный мельче — перестроить от (уже размытого) опорного предка
					var nt := world.generate_tile(lv, tx, tz)
					if nt != null:
						t.heights = nt.heights
						t.sediment = nt.sediment
						t.update_bounds()
						world.insert(t)
						world.tile_changed.emit(t)
						after[k] = {"h": t.heights.duplicate(), "s": t.sediment.duplicate()}
					continue
				t.heights = core.call("region_add", t.heights, world.n, tx * m, tz * m, ratio, d, _w, _h, _rgx0, _rgz0)
				if model == "pipes":
					t.sediment = core.call("region_add", t.sediment, world.n, tx * m, tz * m, ratio, d, _w, _h, _rgx0, _rgz0)
				if cover_on:
					_write_snow_cover(t, core, tx * m, tz * m, ratio, cov_r, fw_r)
				world.mark_dirty(t)
				if lv == level:
					world.register_authority(t)
				after[k] = {"h": t.heights.duplicate(), "s": t.sediment.duplicate()}
				if cover_on:
					after[k]["c"] = t.control.duplicate()
				coords.append(Vector2i(tx, tz))
		touched[lv] = coords
	# пирамида: мелкие уровни — до level − 1 (level уже исправлен напрямую), level — до верха
	# уровни, пропущенные выше (участок слишком велик для мелких тайлов), в touched отсутствуют
	for lv in range(0, level):
		if not (touched.get(lv, []) as Array).is_empty():
			world.build_pyramid(lv, touched[lv], level - 1)
	world.update_parents(level, touched.get(level, []))
	return {"before": before, "after": after}


## 24.11: падение при закрытии редактора (код -1073741819, «A Thread object is being destroyed without its completion»):
## объект освобождается, пока его фоновая задача ещё считает. Дождаться её.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
