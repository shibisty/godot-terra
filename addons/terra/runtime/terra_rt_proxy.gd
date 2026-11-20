class_name TerraRtProxy
extends Node
## Заместитель рельефа только для лучей (движок Mariner: E12 raytracing_mode = Only, E20b/E20d, DDGI): рельеф
## CDLOD смещается в вершинном шейдере, и в RT-сцене он был бы плоской сеткой. Этот узел строит из высот мира грубые
## сетки вокруг цели: кольца уровней пирамиды (ближнее — тайлы уровня 3 через отсчёт, 16 м; дальше — 64 м; до
## горизонта — 256 м), каждое без середины, которую покрывает кольцо подробнее. Сетки не рисуются и не пишут карты
## теней — их видят только лучи: тени гор на любом расстоянии (за каскадами карт теней, E20d), свет и затенение
## рельефа в зондах DDGI.
## Кривизна планеты — как у рельефа (TerraRenderer.curvature_drop от точки постройки; при уходе цели дальше
## rebuild_distance тайл пересобирается). Сетка опущена на sink_k × шаг: рельеф на экране точнее заместителя, и
## без запаса луч из точки рельефа упирался бы в заместитель над ней (самозатенение).
## Слой LAYER (20): в RT-сцену вьюпорта берётся по Viewport.raytracing_scene_cull_mask.
## Сетки — MeshInstance3D в группе сдвига начала (каждая сдвигается сама; этот узел — Node, без своего transform).
## Тайлы — из кэша мира (их кладёт TerraStreamer); нет тайла уровня — самый подробный предок с данными (как
## TerraCollider). Сетка тайла считается в WorkerThreadPool, по одному тайлу за раз; ближние кольца — первыми.

const LAYER := 1 << 19
## Кольца: [уровень пирамиды, радиус в тайлах, шаг в отсчётах].
const RINGS := [[3, 1, 2], [5, 1, 2], [7, 1, 2]]

@export var target: Node3D = null
@export var sink_k := 0.25                 ## опускание сетки, доля шага её отсчётов (при lowpass запас 0.04)
## 15.11: высота узла — минимум по окну ±шаг (а не отсчёт в точке): линейная между узлами сетка нигде не выше рельефа
## (защита от самозатенения лучей в ложбинах). Проверено на стенде «Фудзи 2»: тёмные угловатые пятна на дальней равнине
## от него не изменились (это настоящие тени гор от трассированных теней), поэтому по умолчанию выкл. — вершины гор
## в заместителе опускаются до уклон × шаг, тень гор занижается.
@export var lowpass := false
@export var rebuild_distance := 256.0      ## м: цель ушла дальше от точки постройки тайла — пересобрать (кривизна)

var world: TerraWorld = null:
	set = set_world
var origin: TerraOrigin = null
var planet_radius := 0.0                   ## м, 0 — плоско (TerraTerrain.planet_radius())
var material: StandardMaterial3D

## 13.11: узлы ушедших тайлов — в запас (скрыты), сетка тайла — та же ArrayMesh с новой поверхностью: без новых RID
## сеток на каждую пересборку (кэши BLAS движка). false — как было (замер rt_leak.gd).
static var reuse := true
var _pool: Array[MeshInstance3D] = []
var _tiles := {}       ## ключ (уровень, x, z) → {"mi", "src", "rev", "center": Vector2 (мир)}
var _task := -1
var _job := {}         ## что считается: {"key", "level", "x", "z", "src", "rev", "center", "inner", ...}
var _result := {}
var built := 0         ## тайлов построено за всё время
var last_build_us := 0


func _init() -> void:
	material = StandardMaterial3D.new()
	material.albedo_color = Color(0.32, 0.33, 0.27)    # средний цвет суши (свет DDGI от рельефа)
	material.roughness = 1.0
	material.cull_mode = BaseMaterial3D.CULL_DISABLED


func set_world(w: TerraWorld) -> void:
	if world != null and world.tile_changed.is_connected(_on_changed):
		world.tile_changed.disconnect(_on_changed)
	clear()
	world = w
	if w != null:
		w.tile_changed.connect(_on_changed)


func clear() -> void:
	for k in _tiles:
		(_tiles[k]["mi"] as Node).queue_free()
	_tiles.clear()
	for mi in _pool:
		mi.queue_free()
	_pool.clear()


func _drop(mi: MeshInstance3D) -> void:
	if not reuse:
		mi.queue_free()
		return
	mi.visible = false
	_pool.append(mi)


func tile_count() -> int:
	return _tiles.size()


func vertex_count() -> int:
	var v := 0
	for k in _tiles:
		v += int(_tiles[k].get("verts", 0))
	return v


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func _process(_d: float) -> void:
	if world == null or target == null or not is_instance_valid(target):
		return
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_apply_result()
	update_now()


## Цель в мировых координатах (x, z).
func _target_world() -> Vector2:
	var p := target.global_position
	return Vector2((origin.origin_x if origin else 0.0) + p.x, (origin.origin_z if origin else 0.0) + p.z)


## Какие тайлы нужны сейчас: [{key, level, x, z, stride, inner: Rect2 (мир; область кольца подробнее)}] — ближние
## кольца первыми.
func wanted() -> Array:
	var c := _target_world()
	var out := []
	var inner := Rect2()
	for ring in RINGS:
		var lv: int = mini(int(ring[0]), world.levels - 1)
		var r: int = ring[1]
		var tc := world.tile_coord(lv, c.x, c.y)
		var ts := world.tile_size(lv)
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				out.append({"key": TerraWorld.make_key(lv, tc.x + dx, tc.y + dz), "level": lv, "x": tc.x + dx,
					"z": tc.y + dz, "stride": int(ring[2]), "inner": inner})
		inner = Rect2(float(tc.x - r) * ts, float(tc.y - r) * ts, float(2 * r + 1) * ts, float(2 * r + 1) * ts)
	return out


func update_now() -> void:
	if _task >= 0:
		return
	var c := _target_world()
	var want := wanted()
	var keys := {}
	for w in want:
		keys[w["key"]] = true
	for k in _tiles.keys():
		if not keys.has(k):
			_drop(_tiles[k]["mi"])
			_tiles.erase(k)
	for w in want:
		var src := _source(int(w["level"]), int(w["x"]), int(w["z"]))
		if src == null:
			continue
		var rev := src.get_instance_id() + src.heights.size()
		var have = _tiles.get(w["key"])
		if have != null and have["src"] == src.key() and have["rev"] == rev and have["inner"] == w["inner"] \
				and (planet_radius <= 0.0 or (have["center"] as Vector2).distance_to(c) < rebuild_distance):
			continue
		_start(w, src, rev, c)
		return


## Тайл-источник для (уровень, x, z): сам тайл или самый подробный предок с данными (из кэша).
func _source(level: int, x: int, z: int) -> TerraTile:
	for lv in range(level, world.levels):
		var sh := lv - level
		var t := world.cached(lv, x >> sh, z >> sh)
		if t != null and t.has_data:
			return t
	return null


func _start(w: Dictionary, src: TerraTile, rev: int, center: Vector2) -> void:
	_job = w.duplicate()
	_job["src"] = src
	_job["rev"] = rev
	_job["center"] = center
	_job["n"] = world.n
	_job["sp"] = world.spacing_at(int(w["level"]))
	_job["x0"] = world.tile_origin_x(int(w["level"]), int(w["x"]))
	_job["z0"] = world.tile_origin_x(int(w["level"]), int(w["z"]))
	_job["oy"] = origin.origin_y if origin else 0.0
	_job["radius"] = planet_radius
	_job["lowpass"] = lowpass
	_job["sink"] = (0.04 if lowpass else sink_k) * float(w["stride"]) * float(_job["sp"])
	_result = {}
	_task = WorkerThreadPool.add_task(_build_job, false, "TerraRtProxy")


func _build_job() -> void:
	var t0 := Time.get_ticks_usec()
	_result = build_arrays(_job)
	_result["us"] = Time.get_ticks_usec() - t0


## Сетка тайла (поток): вершины в координатах угла тайла (y — высота над началом координат с кривизной и опусканием),
## нормали, индексы; квады, целиком лежащие в inner (кольцо подробнее), пропускаются; NaN — дыра.
static func build_arrays(j: Dictionary) -> Dictionary:
	var src: TerraTile = j["src"]
	var n: int = j["n"]
	var stride: int = j["stride"]
	var sp: float = j["sp"]
	var lv: int = j["level"]
	var m := (n - 1) / stride + 1
	var x0: float = j["x0"]
	var z0: float = j["z0"]
	var center: Vector2 = j["center"]
	var radius: float = j["radius"]
	var oy: float = j["oy"]
	var sink: float = j["sink"]
	var inner: Rect2 = j["inner"]
	# высоты в узлах сетки (из тайла или билинейно из предка)
	var hs := PackedFloat32Array()
	hs.resize(m * m)
	var sh := src.level - lv
	var f := float(1 << sh)
	var bx := 0.0
	var bz := 0.0
	if sh > 0:
		var tx: int = j["x"]
		var tz: int = j["z"]
		bx = float((tx - ((tx >> sh) << sh)) * (n - 1)) / f
		bz = float((tz - ((tz >> sh) << sh)) * (n - 1)) / f
	var lowpass: bool = j.get("lowpass", false)
	for jj in m:
		for ii in m:
			var h: float
			if sh == 0:
				h = src.heights[(jj * stride) * n + ii * stride]
				if lowpass:
					# минимум по окну ±stride отсчётов (в пределах тайла); NaN (дыра) остаётся дырой
					if not is_nan(h):
						for dj in range(maxi(jj * stride - stride, 0), mini(jj * stride + stride, n - 1) + 1):
							for di in range(maxi(ii * stride - stride, 0), mini(ii * stride + stride, n - 1) + 1):
								var hh := src.heights[dj * n + di]
								if not is_nan(hh) and hh < h:
									h = hh
			else:
				h = src.sample(bx + float(ii * stride) / f, bz + float(jj * stride) / f)
				if lowpass and not is_nan(h):
					var cx := bx + float(ii * stride) / f
					var cz := bz + float(jj * stride) / f
					var r := float(stride) / f
					for dj in range(-2, 3):
						for di in range(-2, 3):
							var hh := src.sample(cx + r * float(di) * 0.5, cz + r * float(dj) * 0.5)
							if not is_nan(hh) and hh < h:
								h = hh
			hs[jj * m + ii] = h
	var step := float(stride) * sp
	var verts := PackedVector3Array()
	verts.resize(m * m)
	var normals := PackedVector3Array()
	normals.resize(m * m)
	for jj in m:
		for ii in m:
			var k := jj * m + ii
			var h := hs[k]
			var lx := float(ii) * step
			var lz := float(jj) * step
			var drop := 0.0
			if radius > 0.0:
				drop = TerraRenderer.curvature_drop(Vector2(x0 + lx, z0 + lz).distance_to(center), radius)
			verts[k] = Vector3(lx, (h if not is_nan(h) else 0.0) - oy - drop - sink, lz)
			var hl := hs[jj * m + maxi(ii - 1, 0)]
			var hr := hs[jj * m + mini(ii + 1, m - 1)]
			var hd := hs[maxi(jj - 1, 0) * m + ii]
			var hu := hs[mini(jj + 1, m - 1) * m + ii]
			var nx := (hl - hr) if not (is_nan(hl) or is_nan(hr)) else 0.0
			var nz := (hd - hu) if not (is_nan(hd) or is_nan(hu)) else 0.0
			normals[k] = Vector3(nx, 2.0 * step, nz).normalized()
	var idx := PackedInt32Array()
	idx.resize((m - 1) * (m - 1) * 6)
	var c := 0
	var has_inner := inner.size.x > 0.0
	for jj in m - 1:
		for ii in m - 1:
			var k := jj * m + ii
			if is_nan(hs[k]) or is_nan(hs[k + 1]) or is_nan(hs[k + m]) or is_nan(hs[k + m + 1]):
				continue
			if has_inner:
				var qx0 := x0 + float(ii) * step
				var qz0 := z0 + float(jj) * step
				if qx0 >= inner.position.x and qz0 >= inner.position.y and qx0 + step <= inner.end.x \
						and qz0 + step <= inner.end.y:
					continue
			idx[c] = k
			idx[c + 1] = k + 1
			idx[c + 2] = k + m
			idx[c + 3] = k + 1
			idx[c + 4] = k + m + 1
			idx[c + 5] = k + m
			c += 6
	idx.resize(c)
	return {"verts": verts, "normals": normals, "indices": idx}


func _apply_result() -> void:
	var j := _job
	var r := _result
	_job = {}
	_result = {}
	if j.is_empty() or r.is_empty() or world == null:
		return
	last_build_us = int(r.get("us", 0))
	var key: int = j["key"]
	var have = _tiles.get(key)
	var idx: PackedInt32Array = r["indices"]
	var mi: MeshInstance3D
	if have != null:
		mi = have["mi"]
	if idx.is_empty():
		if mi:
			_drop(mi)
		_tiles.erase(key)
		return
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = r["verts"]
	arr[Mesh.ARRAY_NORMAL] = r["normals"]
	arr[Mesh.ARRAY_INDEX] = idx
	if mi == null and reuse and not _pool.is_empty():
		mi = _pool.pop_back()
		mi.visible = true
		mi.name = "RtProxy_%d_%d_%d" % [int(j["level"]), int(j["x"]), int(j["z"])]
	var mesh: ArrayMesh = mi.mesh as ArrayMesh if mi != null and reuse else null
	if mesh == null:
		mesh = ArrayMesh.new()
	else:
		mesh.clear_surfaces()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mesh.surface_set_material(0, material)
	if mi == null:
		mi = MeshInstance3D.new()
		mi.name = "RtProxy_%d_%d_%d" % [int(j["level"]), int(j["x"]), int(j["z"])]
		mi.layers = LAYER
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		TerraEngine.rt_only(mi)
		mi.add_to_group(TerraOrigin.GROUP)
		add_child(mi)
	mi.mesh = mesh
	var ox := origin.origin_x if origin else 0.0
	var oz := origin.origin_z if origin else 0.0
	mi.global_transform = Transform3D(Basis(), Vector3(float(j["x0"]) - ox, float(j["oy"]) - (origin.origin_y if origin else 0.0), float(j["z0"]) - oz))
	_tiles[key] = {"mi": mi, "src": (j["src"] as TerraTile).key(), "rev": j["rev"], "center": j["center"],
		"inner": j["inner"], "verts": (r["verts"] as PackedVector3Array).size()}
	built += 1


func _on_changed(t: TerraTile) -> void:
	for k in _tiles:
		if _tiles[k]["src"] == t.key():
			_tiles[k]["rev"] = -1
