class_name TerraStones
extends Node3D
## DG2 (16.11, план detail_geometry_plan): камни материала — отдельными сетками поверх грунта. Слои-объекты рецептов
## (TerraMaterialLab.object_layers: рассыпь камней и гальки) рисуются экземплярами камней TerraRockLab, утопленными в
## грунт; в материале при этом остаётся только земля (TerraMaterialLab.objects_as_mesh).
## Кэш блоков: блок (ячейка мира × ярус размера) собирается один раз в фоновом потоке; очередь — ближние первыми, с
## упреждением по направлению движения; блоки вне дальности выгружаются; правка рельефа и смена материалов — очистка.
## Положения — случайные по ячейке (зерно — ячейка мира), плотность, размеры, утопленность — из слоя рецепта, материал
## точки — по зоне (TerraZones.inspect). Дальнего слоя камней в текстуре пока нет (DG3), поэтому дальность сеток с запасом.

var terrain: TerraTerrain
@export var rock := "scoria"
## Дальность сеток = диаметр камня × range_k (250 — камень ~3 пикселя при 1080p), не дальше max_range.
@export var range_k := 250.0
@export var max_range := 60.0
## Сколько блоков отдавать в сборку за кадр и сколько собирать одновременно.
@export var budget := 2
@export var max_tasks := 4
## Упреждение по движению, с.
@export var lookahead_s := 1.5
## Мелкий ярус (блоки 4 м) — программным растеризатором движка (Mariner V5), если он есть в сборке: камень в
## единицы пикселей аппаратный растеризатор рисует с простоем на каждом треугольнике. Крупный ярус — сетками.
## Выключено (замер 18.11, soil_swr): быстрее сеток не вышло, а часть камней программного пути не рисуется.
@export var software_raster := false
## Не больше стольких MultiMesh программного пути сразу (предел движка — 127 в кадре); остальные — сетками.
const SW_MAX := 110
## Классы объектов: мелкие, средние, крупные. Каждый ставится кучками (кластерами). У класса: "r" — радиус камня, м,
## и "r_var" — его разброс (доля); "cluster_r" — радиус разброса кучки, м, и "cluster_var" — его случайная поправка (доля);
## "kind" — только для камней ("stone") или только для комьев ("clod"), без него — для обоих; "per" — штук в кучке; "tight" — кучность (1 — ровно по кругу, больше — плотнее к центру); "clusters" — кучек на м²
## при полной каменистости; "max_h" — предел высоты над землёй, м. Камень НЕ утапливают до предела: если он выше,
## его уменьшают; в грунте сидит "sink" его высоты.
@export var classes: Array[Dictionary] = [
	# крошка земли: только с материалом земли ("kind": "clod"); плотность поднять, когда в движке будет растеризатор мелкой геометрии
	{"kind": "clod", "r": 0.011, "r_var": 0.35, "cluster_r": 0.35, "cluster_var": 0.5, "per": 10, "tight": 1.2, "clusters": 16.0, "max_h": 0.014, "sink": 0.4},
	{"r": 0.006, "r_var": 0.35, "cluster_r": 0.22, "cluster_var": 0.5, "per": 14, "tight": 1.7, "clusters": 2.4, "max_h": 0.008, "sink": 0.35},
	{"r": 0.016, "r_var": 0.30, "cluster_r": 0.45, "cluster_var": 0.5, "per": 6, "tight": 1.4, "clusters": 1.0, "max_h": 0.022, "sink": 0.35},
	{"r": 0.036, "r_var": 0.25, "cluster_r": 0.90, "cluster_var": 0.4, "per": 3, "tight": 1.0, "clusters": 0.2, "max_h": 0.05, "sink": 0.35},
]

const BASE := 0.1                       ## радиус заготовки камня, м
const LOD_TRIS := [600, 150, 40]
const TIER_BLOCK := [4.0, 8.0]          ## размер блока яруса, м: галька / камни
const TIER_SPLIT := 0.03                ## радиус в мире, с которого камень — ярус 1

var _variants := []                      # [[сетки LOD0..2], низ, верх]
var _sw_mats := {}                       # "вариант|поверхность" → материал программного пути
var _sw_shader: Shader
var _clod_mats := {}                     # номер поверхности → материал комьев (цвет и текстура её земли)
var _mats := {}                          # id материала → [слои: {"r", "spread", "dens", "aspect", "sink", "tier"}]
var _tier_range := [0.0, 0.0]
var _blocks := {}                        # ключ → {"nodes": [MultiMeshInstance3D], "lod": int, "tier": int, "c": Vector2}
var _pending := {}                       # ключ → true
var _results := []
var _mutex := Mutex.new()
var _lib_sig := ""
var _t_scan := 0.0
var _prev_cam := Vector3.INF
var _vel := Vector3.ZERO
var _queue := []
var built_blocks := 0
var _miss_n := 0                         # сколько раз подряд зоны не ответили (поля не готовы)
var _miss_now := false


func _ready() -> void:
	_make_variants()
	if terrain and terrain.world and not terrain.world.tile_changed.is_connected(_on_tile_changed):
		terrain.world.tile_changed.connect(_on_tile_changed)


func _exit_tree() -> void:
	for k in 200:
		if _pending.is_empty():
			break
		OS.delay_msec(5)
		_collect()


## Очередь пуста и все блоки вокруг камеры собраны (снимки стенда ждут этого).
## После смены настроек (classes, software_raster): пересобрать всё с нуля; is_idle() — false до новой расстановки.
func reconfigure() -> void:
	_lib_sig = ""
	_t_scan = 0.0
	clear()


func is_idle() -> bool:
	return _pending.is_empty() and _queue.is_empty() and _lib_sig != ""


func stats() -> Dictionary:
	var inst := 0
	for k in _blocks:
		for n in _blocks[k]["nodes"]:
			inst += (n as MultiMeshInstance3D).multimesh.instance_count
	return {"blocks": _blocks.size(), "instances": inst, "pending": _pending.size() + _queue.size(), "sw": _sw_count()}


func _sw_on() -> bool:
	return software_raster and TerraEngine.has("v5")


func _sw_count() -> int:
	var c := 0
	for k in _blocks:
		c += int(_blocks[k].get("sw", 0))
	return c


func clear() -> void:
	for k in _blocks:
		for n in _blocks[k]["nodes"]:
			(n as Node).queue_free()
	_blocks.clear()
	_queue.clear()


func _make_variants() -> void:
	_variants.clear()
	var core := TerraNative.core()
	if core == null or not TerraRockLab.available():
		return
	for sd in [11, 23, 37, 51]:
		var q := TerraRockLab.params_of(rock, sd, BASE, 2)
		q["res"] = 16.0
		var r: Dictionary = core.call("rock_generate", q)
		var idx: PackedInt32Array = r["idx"]
		if idx.is_empty():
			continue
		var pos: PackedVector3Array = r["pos"]
		var nrm: PackedVector3Array = r["nrm"]
		var col: PackedColorArray = r["col"]
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = pos
		arr[Mesh.ARRAY_NORMAL] = nrm
		arr[Mesh.ARRAY_COLOR] = col
		arr[Mesh.ARRAY_INDEX] = idx
		var full := ArrayMesh.new()
		full.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var mat := TerraRockLab.material(rock, sd)
		var lods := []
		for t in LOD_TRIS:
			var li := idx
			if idx.size() > int(t) * 3:
				var st := SurfaceTool.new()
				st.create_from(full, 0)
				li = st.generate_lod(1.0e6, int(t) * 3)
				if li.size() < 12:
					li = idx
			var remap := {}
			var np := PackedVector3Array()
			var nn := PackedVector3Array()
			var nc := PackedColorArray()
			var ni := PackedInt32Array()
			for a in li:
				if not remap.has(a):
					remap[a] = np.size()
					np.append(pos[a])
					nn.append(nrm[a])
					nc.append(col[a])
				ni.append(remap[a])
			var la := []
			la.resize(Mesh.ARRAY_MAX)
			la[Mesh.ARRAY_VERTEX] = np
			la[Mesh.ARRAY_NORMAL] = nn
			la[Mesh.ARRAY_COLOR] = nc
			la[Mesh.ARRAY_INDEX] = ni
			var lm := ArrayMesh.new()
			lm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, la)
			lm.surface_set_material(0, mat)
			lods.append(lm)
		_variants.append([lods, float((r["bmin"] as Vector3).y), float((r["bmax"] as Vector3).y)])


## Слои-объекты материалов библиотеки в мировых единицах; смена состава — очистка блоков.
func _refresh_library() -> bool:
	var lib: TerraSurfaceLibrary = terrain.renderer.surfaces if terrain and terrain.renderer else null
	if lib == null:
		return false
	var mats := {}
	var tr := [0.0, 0.0]
	var sig := ""
	for i in lib.surfaces.size():
		var s: TerraSurfaceType = lib.surfaces[i]
		if s == null:
			continue
		var id := s.lab_material()
		if id == "":
			continue
		# рецепт даёт только количество: каменистость (доля покрытия камнями) и долю комьев; размеры и кучки — из классов
		var cov := {"stone": 0.0, "clod": 0.0}
		for L in TerraMaterialLab.object_layers(id):
			cov[str(L["kind"])] += float(L["density"]) * PI * float(L["r"]) * float(L["r"])
		var amount := {"stone": clampf(float(cov["stone"]) / 0.1, 0.0, 1.5), "clod": clampf(float(cov["clod"]) / 0.4, 0.0, 1.5) * 0.5}
		# рельеф пишет глубину параллакса (TerraEngine.pom_depth): видимая земля лежит НИЖЕ сетки — в среднем на
		# (1 − средняя высота материала) глубины рельефа; камни опускаются на этот уровень и врезаются в бугры
		var drop := 0.0
		if TerraEngine.pom_depth_on() and lib.wang_layers.has(i):
			var wl: Array = lib.wang_layers[i]
			drop = float(wl[4]) * minf(lib.surfaces[i].normal_strength * float(wl[6]), 1.0) * (1.0 - _mean_height(id)) * drop_k
		var layers := []
		for kind in ["stone", "clod"]:
			if float(amount[kind]) <= 0.0:
				continue
			for ci in classes.size():
				var C: Dictionary = classes[ci]
				if C.has("kind") and str(C["kind"]) != kind:
					continue
				var rw := float(C.get("r", 0.01))
				var tier := 0 if rw < TIER_SPLIT else 1
				layers.append({"r": rw, "r_var": float(C.get("r_var", 0.3)), "cr": float(C.get("cluster_r", 0.3)),
					"cr_var": float(C.get("cluster_var", 0.5)), "per": float(C.get("per", 5)), "tight": float(C.get("tight", 1.0)),
					"cdens": float(C.get("clusters", 0.5)) * float(amount[kind]), "top": float(C.get("max_h", 0.02)),
					"sink": float(C.get("sink", 0.35)), "tier": tier, "clod": kind == "clod", "drop": drop})
				tr[tier] = maxf(tr[tier], minf(max_range, 2.0 * rw * range_k))
		sig += "%s:%.3f:%.3f:%.4f|" % [id, float(amount["stone"]), float(amount["clod"]), drop]
		mats[i] = layers
	sig += "%s|%.0f|%.0f|%s" % [rock, range_k, max_range, str(classes) + ("sw" if _sw_on() else "") + "%.2f|%.2f|%.2f|%.2f|%.2f" % [dust, dust_light, contact, oxide_keep, dust_gray]]
	if sig != _lib_sig:
		_lib_sig = sig
		_mats = mats
		_tier_range = tr
		_clod_mats.clear()
		_sw_mats.clear()
		_ground_mats.clear()
		clear()
	return true


func _process(dt: float) -> void:
	if terrain == null or terrain.world == null or _variants.is_empty():
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	# блоки и экземпляры — в мировых координатах; сам узел стоит в −(начало), поэтому в сцене они на своих местах
	# (начало кратно 1024 м, углы блоков — целые метры: разность точная)
	var org: TerraOrigin = terrain.origin
	var off := Vector3(org.origin_x, org.origin_y, org.origin_z) if org != null else Vector3.ZERO
	if position != -off:
		position = -off
	var cp := cam.global_position + off
	if _prev_cam != Vector3.INF and dt > 0.0:
		var v := (cp - _prev_cam) / dt
		_vel = _vel.lerp(v, 0.2) if v.length() < 80.0 else Vector3.ZERO       # телепорт — не скорость
	_prev_cam = cp
	# камера игрока — материалам камней (сход на нет к краю дальности, заглубление): в локальных координатах сцены
	var vp4 := Vector4(cam.global_position.x, cam.global_position.y, cam.global_position.z, 1.0)
	for m in _ground_mats.values():
		(m as ShaderMaterial).set_shader_parameter("view_pos", vp4)
	_collect()
	_t_scan -= dt
	if _t_scan <= 0.0:
		_t_scan = 0.25
		if not _refresh_library():
			return
		_scan(Vector2(cp.x, cp.z), Vector2(cp.x + _vel.x * lookahead_s, cp.z + _vel.z * lookahead_s))
	var started := 0
	while not _queue.is_empty() and started < budget and _pending.size() < max_tasks:
		var it: Array = _queue.pop_front()
		if _blocks.has(it[0]) or _pending.has(it[0]):
			continue
		_miss_now = false
		if _start_block(it[0], int(it[1]), int(it[2]), int(it[3])):
			started += 1
		elif _miss_now:
			_queue.push_front(it)      # зоны не готовы — подождать кадр
			break


func _scan(c: Vector2, ahead: Vector2) -> void:
	var want := {}
	var list := []
	for tier in 2:
		var rr: float = _tier_range[tier]
		if rr <= 0.0:
			continue
		var bs: float = TIER_BLOCK[tier]
		var keep := rr + bs * 1.5
		for cc in [c, ahead]:
			var x0 := floori((cc.x - rr) / bs)
			var x1 := floori((cc.x + rr) / bs)
			var z0 := floori((cc.y - rr) / bs)
			var z1 := floori((cc.y + rr) / bs)
			for bz in range(z0, z1 + 1):
				for bx in range(x0, x1 + 1):
					var mid := Vector2((bx + 0.5) * bs, (bz + 0.5) * bs)
					if mid.distance_to(cc) > rr + bs * 0.75:
						continue
					var key := "%d|%d|%d" % [tier, bx, bz]
					if want.has(key):
						continue
					want[key] = true
					if not _blocks.has(key) and not _pending.has(key):
						list.append([key, tier, bx, bz, mid.distance_to(c)])
		# уровень детализации и выгрузка
		for key in _blocks.keys():
			var b: Dictionary = _blocks[key]
			if int(b["tier"]) != tier:
				continue
			var d := (b["c"] as Vector2).distance_to(c)
			if d > keep and (b["c"] as Vector2).distance_to(ahead) > keep:
				for n in b["nodes"]:
					(n as Node).queue_free()
				_blocks.erase(key)
				continue
			var lod := 0 if d < rr / 6.0 else (1 if d < rr / 2.5 else 2)
			if lod != int(b["lod"]):
				b["lod"] = lod
				var nodes: Array = b["nodes"]
				for i in nodes.size():
					(nodes[i] as MultiMeshInstance3D).multimesh.mesh = _variants[int(b["vi"][i])][0][lod]
	list.sort_custom(func(a, b) -> bool: return a[4] < b[4])
	_queue = list


## Поверхность первого слоя набора зон (земля) — когда зона её не меняет.
func _default_surface() -> int:
	var zones = terrain.renderer.zones if terrain.renderer else null
	if zones != null and zones.zone_set != null:
		for l in zones.zone_set.layers:
			if l != null:
				return int(l.surface)
	return 0


## Поверхность главной зоны точки: зона задаёт поверхность слоя (layer_surface) или оставляет поверхность слоя.
func _zone_surface(zs: TerraZoneSet, zone_name: String, def: int) -> int:
	var k := zs.names().find(zone_name)
	if k < 0 or k >= zs.zones.size() or zs.zones[k] == null:
		return def
	var z: TerraZone = zs.zones[k]
	if z.layer_surface.size() > 0 and int(z.layer_surface[0]) >= 0:
		return int(z.layer_surface[0])
	return def


## Блок: высоты и материал точки — здесь (главный поток), расстановка — в фоне.
func _start_block(key: String, tier: int, bx: int, bz: int) -> bool:
	var bs: float = TIER_BLOCK[tier]
	var x0 := bx * bs
	var z0 := bz * bs
	var zones = terrain.renderer.zones if terrain.renderer else null
	# материал по зоне: сетка 4×4 точек — углы блока и трети сторон. Точки на краю общие с соседним блоком: переход
	# между поверхностями идёт без шва на границе блоков (19.11: сетка 3×3 внутри блока давала прямоугольные пятна —
	# клетка с другой поверхностью целиком оставалась без комьев или со своими, край пятна — прямая линия)
	var mat9 := PackedInt32Array()
	mat9.resize(16)
	for j in 4:
		for i in 4:
			var px := x0 + bs * float(i) / 3.0
			var pz := z0 + bs * float(j) / 3.0
			var sid := _default_surface()
			if zones != null and zones.zone_set != null:
				var info: Dictionary = zones.inspect(px, pz)
				if info.is_empty():
					# поля ещё не готовы — блок вернётся в очередь при следующем обходе; долго не готовы (нет полей вовсе) —
					# поверхность слоя по умолчанию
					_miss_n += 1
					if _miss_n < 60:
						_miss_now = true
						return false
				else:
					sid = _zone_surface(zones.zone_set, str(info.get("dominant", "")), sid)
					_miss_n = 0
			mat9[j * 4 + i] = sid
	var n := int(bs) + 1
	var hg := PackedFloat32Array()
	hg.resize(n * n)
	var w := terrain.world
	for j in n:
		for i in n:
			hg[j * n + i] = w.height_at(x0 + i * bs / float(n - 1), z0 + j * bs / float(n - 1))
	var layers := {}
	for sid in _mats:
		var ls := []
		for L in _mats[sid]:
			if int(L["tier"]) == tier:
				ls.append(L)
		if not ls.is_empty():
			layers[sid] = ls
	if layers.is_empty():
		_blocks[key] = {"nodes": [], "lod": 2, "tier": tier, "c": Vector2(x0 + bs * 0.5, z0 + bs * 0.5), "vi": []}
		return false
	var bottoms := PackedFloat32Array()        # верх заготовки каждого варианта (при радиусе BASE)
	var lows := PackedFloat32Array()           # низ заготовки
	for v in _variants:
		bottoms.append(float(v[2]))
		lows.append(float(v[1]))
	_pending[key] = true
	var sig := _lib_sig
	# программный путь: один вид заготовки на блок — меньше MultiMesh (предел движка на кадр)
	var one_vi := posmod(bx * 7 + bz * 13, _variants.size()) if tier == 0 and _sw_on() else -1
	var fade_r: float = _tier_range[tier]          # к этой дальности камни яруса сходят на нет (шейдер)
	WorkerThreadPool.add_task(func() -> void:
		var out := _place(tier, bx, bz, bs, hg, n, mat9, layers, bottoms, lows, one_vi, fade_r)
		_mutex.lock()
		_results.append([key, tier, Vector2(x0, z0), bs, out, sig])
		_mutex.unlock(), false, "terra stones")
	return true


## Расстановка блока (фоновый поток): [[буфер экземпляров варианта 0], …] в координатах блока (x0, h0, z0).
static func _place(tier: int, bx: int, bz: int, bs: float, hg: PackedFloat32Array, n: int, mat9: PackedInt32Array,
		layers: Dictionary, bottoms: PackedFloat32Array, lows: PackedFloat32Array, one_vi := -1, fade_r := 0.0) -> Dictionary:
	var h0 := INF
	for h in hg:
		if not is_nan(h):
			h0 = minf(h0, h)
	if h0 == INF:
		return {"h0": 0.0, "bufs": {}}
	var bufs := {}            # "вариант|поверхность комьев или -1 (камень)" → буфер экземпляров
	var cell := bs / float(n - 1)
	var gx0 := int(roundf(float(bx) * bs / cell))        # ячейка рельефа в мире — для чётности диагонали
	var gz0 := int(roundf(float(bz) * bs / cell))
	var sids := layers.keys()
	sids.sort()
	for sid in sids:
		var li := 0
		for L in layers[sid]:
			li += 1
			var rng := RandomNumberGenerator.new()
			rng.seed = hash([tier, bx, bz, int(sid), li, 7411])
			if int(L["tier"]) != tier:
				continue
			var cnt_f := float(L["cdens"]) * bs * bs          # кучек в блоке
			var cnt := int(cnt_f) + (1 if rng.randf() < cnt_f - floorf(cnt_f) else 0)
			var pts := []
			for q in cnt:
				var cu := rng.randf() * bs
				var cw := rng.randf() * bs
				var crad := float(L["cr"]) * (1.0 + float(L["cr_var"]) * rng.randf_range(-1.0, 1.0))
				var per_f := float(L["per"]) * rng.randf_range(0.5, 1.5)
				var per := int(per_f) + (1 if rng.randf() < per_f - floorf(per_f) else 0)
				for j in per:
					var ang := rng.randf() * TAU
					var dist := crad * pow(rng.randf(), 0.5 * float(L["tight"]))
					# за край блока — отражением внутрь: прижатые к краю (clamp) камни складывались в линию по границе блока
					var qu := cu + cos(ang) * dist
					var qw := cw + sin(ang) * dist
					qu = -qu if qu < 0.0 else (2.0 * bs - qu if qu > bs else qu)
					qw = -qw if qw < 0.0 else (2.0 * bs - qw if qw > bs else qw)
					pts.append(Vector2(clampf(qu, 0.0, bs), clampf(qw, 0.0, bs)))
			for pt in pts:
				var u: float = pt.x
				var w: float = pt.y
				var rr := float(L["r"]) * clampf(1.0 + float(L["r_var"]) * rng.randfn(), 0.5, 1.6)
				var yaw := rng.randf() * TAU
				var vi := rng.randi() % bottoms.size()
				if one_vi >= 0:
					vi = one_vi
				var sy := rng.randf_range(0.8, 1.0)
				var sx := rng.randf_range(1.0, 1.35)
				var tilt := rng.randf_range(-0.25, 0.25)
				# материал точки — один из четырёх узлов сетки 4×4 вокруг неё, случайно по билинейным весам: граница
				# поверхностей размыта на треть блока, а не идёт по прямой
				var gu := clampf(u / bs * 3.0, 0.0, 2.999)
				var gw := clampf(w / bs * 3.0, 0.0, 2.999)
				var mu := int(gu) + (1 if rng.randf() < gu - floorf(gu) else 0)
				var mw := int(gw) + (1 if rng.randf() < gw - floorf(gw) else 0)
				if mat9[mw * 4 + mu] != int(sid):
					continue
				var fx := clampf(u / cell, 0.0, float(n - 1) - 0.001)
				var fz := clampf(w / cell, 0.0, float(n - 1) - 0.001)
				var ix := int(fx)
				var iz := int(fz)
				var tx := fx - ix
				var tz := fz - iz
				var a := hg[iz * n + ix]
				var b := hg[iz * n + ix + 1]
				var c := hg[(iz + 1) * n + ix]
				var d := hg[(iz + 1) * n + ix + 1]
				if is_nan(a) or is_nan(b) or is_nan(c) or is_nan(d):
					continue
				# высота и наклон — по ТРЕУГОЛЬНИКУ сетки рельефа (диагональ ячеек чередуется, как в TerraRenderer.grid_mesh),
				# а не билинейно: на перекошенной ячейке разница — сантиметры, для мелких камней это «висит» или «утонул»
				var h := 0.0
				var gx := 0.0
				var gz := 0.0
				if (gx0 + ix + gz0 + iz) % 2 == 0:
					if tx >= tz:
						gx = b - a
						gz = d - b
					else:
						gx = d - c
						gz = c - a
					h = a + gx * tx + gz * tz
				elif tx + tz <= 1.0:
					gx = b - a
					gz = c - a
					h = a + gx * tx + gz * tz
				else:
					gx = d - c
					gz = d - b
					h = d - gx * (1.0 - tx) - gz * (1.0 - tz)
				var nrm := Vector3(-gx / cell, 1.0, -gz / cell).normalized()
				var up := Vector3.UP.lerp(nrm, 0.7).normalized()
				var ax := up.cross(Vector3(cos(yaw), 0.0, sin(yaw))).normalized()
				var az := ax.cross(up).normalized()
				var bas := Basis(ax, up, az) * Basis(Vector3.RIGHT, tilt)
				# над землёй — (1 − sink) высоты камня; выше предела класса — камень уменьшают, а не топят
				var sink := clampf(float(L["sink"]), 0.0, 0.8)
				var sc := rr / BASE
				var full := (bottoms[vi] - lows[vi]) * sc * sy
				var top_max := float(L["top"])
				if full * (1.0 - sink) > top_max:
					sc *= top_max / (full * (1.0 - sink))
					full = (bottoms[vi] - lows[vi]) * sc * sy
				bas = bas * Basis.from_scale(Vector3(sc * sx, sc * sy, sc))
				var lift := full * (1.0 - sink) - bottoms[vi] * sc * sy
				var o := Vector3(u, h - h0, w) + up * lift
				var bk := "%d|%d|%d" % [vi, int(sid), 1 if bool(L["clod"]) else 0]
				var buf: PackedFloat32Array = bufs.get(bk, PackedFloat32Array())
				# + данные экземпляра шейдеру: уровень земли в осях заготовки и высота заготовки (пыль и стык с землёй)
				buf.append_array(PackedFloat32Array([bas.x.x, bas.y.x, bas.z.x, o.x, bas.x.y, bas.y.y, bas.z.y, o.y, bas.x.z, bas.y.z, bas.z.z, o.z,
					-lift / (sc * sy), bottoms[vi] - lows[vi], float(L.get("drop", 0.0)), fade_r]))
				bufs[bk] = buf
	return {"h0": h0, "bufs": bufs}


func _collect() -> void:
	_mutex.lock()
	var res := _results
	_results = []
	_mutex.unlock()
	for r in res:
		var key: String = r[0]
		_pending.erase(key)
		if r[5] != _lib_sig or _blocks.has(key):
			continue
		var tier: int = r[1]
		var org: Vector2 = r[2]
		var bs: float = r[3]
		var out: Dictionary = r[4]
		var nodes := []
		var vis := []
		var sw_n := 0
		var sw_left := (SW_MAX - _sw_count()) if tier == 0 and _sw_on() else 0
		var bufs: Dictionary = out.get("bufs", {})
		for bk in bufs:
			var buf: PackedFloat32Array = bufs[bk]
			if buf.is_empty():
				continue
			var parts: PackedStringArray = str(bk).split("|")
			var vi := int(parts[0])
			var sid := int(parts[1])
			var csid := sid if int(parts[2]) == 1 else -1
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_custom_data = true
			mm.mesh = _variants[vi][0][2]
			mm.instance_count = buf.size() / 16
			mm.buffer = buf
			var mi := MultiMeshInstance3D.new()
			mi.multimesh = mm
			mi.position = Vector3(org.x, float(out["h0"]), org.y)
			if sw_n < sw_left:
				mm.set("software_raster", true)
				mi.material_override = _sw_material(vi, csid)
				sw_n += 1
			else:
				mi.material_override = _ground_material(vi, sid, csid >= 0)
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON       # тень у земли «сажает» камень: без неё он как наклейка
			mi.custom_aabb = AABB(Vector3(-1, -1, -1), Vector3(bs + 2.0, 12.0, bs + 2.0))
			add_child(mi)
			nodes.append(mi)
			vis.append(vi)
		_blocks[key] = {"nodes": nodes, "lod": 2, "tier": tier, "c": org + Vector2(bs, bs) * 0.5, "vi": vis, "sw": sw_n}
		built_blocks += 1
	if not res.is_empty():
		_t_scan = 0.0           # уровни детализации новых блоков — сразу


## Доля среднего заглубления видимой земли под сетку, на которую опускаются камни (когда рельеф пишет глубину).
@export_range(0.0, 1.5) var drop_k := 0.6
var _mean_h := {}


## Средняя высота материала 0..1 (альфа тайла рецепта): где в среднем лежит видимая земля между верхом и дном рельефа.
func _mean_height(mid: String) -> float:
	if _mean_h.has(mid):
		return _mean_h[mid]
	var m := 0.5
	var tx: Array = TerraPlantLab.bark_textures(mid, 256)
	if not tx.is_empty() and tx[0] is Texture2D:
		var im: Image = (tx[0] as Texture2D).get_image()
		if im != null:
			if im.is_compressed():
				im.decompress()
			im.resize(1, 1, Image.INTERPOLATE_LANCZOS)
			m = im.get_pixel(0, 0).a
	_mean_h[mid] = m
	return m


## Пыль земли на камнях: насколько (0..1) и насколько она светлее среднего цвета грунта; затенение у стыка с землёй.
@export_range(0.0, 1.0) var dust := 0.8
@export var dust_light := 1.25
@export_range(0.0, 1.0) var dust_gray := 0.75
## Доля ржавой корки породы, которая остаётся на камнях поверх грунта (под пылью её почти не видно).
@export_range(0.0, 1.0) var oxide_keep := 0.3
@export_range(0.0, 1.0) var contact := 0.35
var _ground_mats := {}


## Материал камня (вариант vi) или комьев на поверхности sid: обычный материал + пыль цвета этой земли и стык.
func _ground_material(vi: int, sid: int, clod: bool) -> ShaderMaterial:
	var k := "%d|%d|%d" % [-1 if clod else vi, sid, 1 if clod else 0]
	if _ground_mats.has(k):
		return _ground_mats[k]
	var src: ShaderMaterial = _clod_material(sid) if clod else ((_variants[vi][0][0] as Mesh).surface_get_material(0) as ShaderMaterial)
	var sm: ShaderMaterial = src.duplicate() as ShaderMaterial if src != null else ShaderMaterial.new()
	var lib: TerraSurfaceLibrary = terrain.renderer.surfaces if terrain and terrain.renderer else null
	var c := Color(0.42, 0.36, 0.30)
	if lib != null and sid >= 0 and sid < lib.mean_colors.size():
		c = lib.mean_colors[sid]
	# пыль на камне серее самой земли: в кадре грунт выглядит серо-синим (свет неба), а его цвет по текстуре — тёплый
	var lum := c.r * 0.3 + c.g * 0.55 + c.b * 0.15
	c = c.lerp(Color(lum, lum, lum * 1.08), dust_gray)
	c = Color(minf(c.r * dust_light, 1.0), minf(c.g * dust_light, 1.0), minf(c.b * dust_light, 1.0))
	sm.set_shader_parameter("ground_k", 1.0)
	sm.set_shader_parameter("dust_color", c)
	sm.set_shader_parameter("dust", dust * (0.5 if clod else 1.0))
	sm.set_shader_parameter("contact", contact)
	sm.set_shader_parameter("pom_distance", float(terrain.renderer.parallax_distance) if terrain and terrain.renderer else 0.0)
	var ox = sm.get_shader_parameter("oxide")
	if ox != null and not clod:
		sm.set_shader_parameter("oxide", float(ox) * oxide_keep)
	_ground_mats[k] = sm
	return sm


## Материал программного пути (terra_stone_sw.gdshader): текстура и цвет — от обычного материала камня варианта vi
## или комьев поверхности csid.
func _sw_material(vi: int, csid: int) -> ShaderMaterial:
	var k := "%d|%d" % [vi if csid < 0 else -1, csid]
	if _sw_mats.has(k):
		return _sw_mats[k]
	if _sw_shader == null:
		_sw_shader = TerraEngine.e16_shader(load("res://addons/terra/shaders/terra_stone_sw.gdshader") as Shader)
	var src: ShaderMaterial = _clod_material(csid) if csid >= 0 else ((_variants[vi][0][0] as Mesh).surface_get_material(0) as ShaderMaterial)
	var sm := ShaderMaterial.new()
	sm.shader = _sw_shader
	if src != null:
		for p in ["alb", "tile_m", "tint", "oxide_color", "oxide", "rough_k"]:
			var v = src.get_shader_parameter(p)
			if v != null:
				sm.set_shader_parameter(p, v)
	_sw_mats[k] = sm
	return sm


## Материал комьев поверхности: тот же шейдер камня, но текстура и цвет — земли этой поверхности (без окислов и пор).
func _clod_material(sid: int) -> ShaderMaterial:
	if _clod_mats.has(sid):
		return _clod_mats[sid]
	var lib: TerraSurfaceLibrary = terrain.renderer.surfaces if terrain and terrain.renderer else null
	var mid := lib.surfaces[sid].lab_material() if lib != null and sid < lib.surfaces.size() and lib.surfaces[sid] != null else ""
	var sm := TerraRockLab.material_from({"material": mid, "shader": {"oxide": 0.0, "salt": 0.0, "pore_dark": 0.15, "hue_var": 0.02}}, sid)
	_clod_mats[sid] = sm
	return sm


func _on_tile_changed(t: TerraTile) -> void:
	if terrain == null or terrain.world == null or t == null:
		return
	var ts := terrain.world.tile_size(t.level)
	var rect := Rect2(t.coord.x * ts, t.coord.y * ts, ts, ts).grow(1.0)
	for key in _blocks.keys():
		var b: Dictionary = _blocks[key]
		var bs: float = TIER_BLOCK[int(b["tier"])]
		if rect.intersects(Rect2((b["c"] as Vector2) - Vector2(bs, bs) * 0.5, Vector2(bs, bs))):
			for n in b["nodes"]:
				(n as Node).queue_free()
			_blocks.erase(key)
