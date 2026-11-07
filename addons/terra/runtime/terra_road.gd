@tool
@icon("res://addons/terra/icon_terrain.svg")
class_name TerraRoad
extends Path3D
## TS11: дорога по кривой — узел внутри TerraTerrain (точки — инструменты Path3D в редакторе: «Добавить точку»,
## перетаскивание, ручки). Вид — пресет (addons/terra/presets/roads.json: асфальт, проселочная …), состояние —
## ползунок «Старение» 0..1 (новая → старая → разрушенная): трещины, заплаты, выбоины, обломанная кромка, колеи,
## лужи, зарастание растениями той поверхности, по которой идёт дорога (сила — vegetation поверхности: в лесу и на
## лугу дорога зарастает сильнее, на песке и камне — почти нет).
## Высота полотна — по рельефу у краёв дороги, сглаженная вдоль (smooth_m); «Подогнать рельеф» выравнивает землю
## под полотном (уклон к краям, обочина, плавный откос; под колеями — чуть ниже), одно действие отмены. Лента
## перестраивается сама при правке кривой и параметров.

const SHADER := preload("res://addons/terra/shaders/terra_road.gdshader")
const AUTO_VEG := 0.75      ## «авто» в краске (правила зон: обычно трава)

## Вид дороги (roads.json).
@export var preset := "asphalt":
	set(v):
		preset = v
		_queue()
## Старение 0..1: 0 — новая, 0.5 — старая, 1 — разрушенная и заросшая.
@export_range(0.0, 1.0, 0.01) var aging := 0.3:
	set(v):
		aging = v
		_queue()
## Ширина полотна, м (≤ 0 — по пресету).
@export_range(0.0, 30.0, 0.1) var width := 0.0:
	set(v):
		width = v
		_queue()
## Множитель зарастания (1 — по старению и поверхностям, 0 — без растений).
@export_range(0.0, 2.0, 0.01) var vegetation_mul := 1.0:
	set(v):
		vegetation_mul = v
		_queue()
@export var seed := 1:
	set(v):
		seed = v
		_queue()
## Сглаживание высоты полотна вдоль, м.
@export_range(0.0, 60.0, 0.5) var smooth_m := 14.0:
	set(v):
		smooth_m = v
		_queue()
## Шаг ленты вдоль / поперёк, м.
@export_range(0.1, 4.0, 0.05) var step_along := 0.5:
	set(v):
		step_along = v
		_queue()
@export_range(0.05, 1.0, 0.01) var step_across := 0.15:
	set(v):
		step_across = v
		_queue()
@export_tool_button("Подогнать рельеф") var conform_button = conform_terrain
@export_tool_button("Снять с рельефа (отмена подгонки)") var unconform_button = unconform_terrain
@export_tool_button("Перестроить") var rebuild_button = rebuild

var last_stats := {}
var _mi: MeshInstance3D
var _mat: ShaderMaterial
var _queued := false
var _last_snap := {}
var _lib: TerraSurfaceLibrary = null
static var _mat_cache := {}


func _ready() -> void:
	add_to_group(&"terra_road")
	set_notify_transform(true)
	if curve == null:
		curve = Curve3D.new()
	if not curve.changed.is_connected(_queue):
		curve.changed.connect(_queue)
	_queue()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED:
		_queue()


func _queue() -> void:
	if _queued or not is_inside_tree():
		return
	_queued = true
	call_deferred("_do_rebuild")


func _do_rebuild() -> void:
	_queued = false
	rebuild()


func terrain() -> TerraTerrain:
	var n := get_parent()
	while n != null:
		if n is TerraTerrain:
			return n
		n = n.get_parent()
	return null


func params() -> Dictionary:
	var d := TerraPresets.shared().resolved("roads", preset)
	if d.is_empty():
		d = TerraPresets.shared().resolved("roads", "asphalt")
	return d


## Значение по старению: число или пара [при 0, при 1].
static func at_age(v: Variant, age: float) -> float:
	if v is Array and (v as Array).size() == 2:
		return lerpf(float(v[0]), float(v[1]), age)
	return float(v) if v != null else 0.0


func half_width() -> float:
	var w := width if width > 0.0 else float(params().get("width", 4.0))
	return w * 0.5


# ---------------- ось дороги ----------------

## Точки оси (в осях рельефа) через step м: [{p: Vector3 (y — кривой), f: направление xz, s: вправо xz, v: м}].
func stations(step := -1.0) -> Array:
	var out := []
	if curve == null or curve.point_count < 2:
		return out
	if step <= 0.0:
		step = step_along
	var L := curve.get_baked_length()
	if L < 0.01:
		return out
	var t := terrain()
	var xf := global_transform
	if t != null:
		xf = t.global_transform.affine_inverse() * global_transform
	var n := maxi(1, ceili(L / step))
	for i in n + 1:
		var off := L * float(i) / n
		var p := xf * curve.sample_baked(off, true)
		var q := xf * curve.sample_baked(minf(L, off + 0.25), true)
		var r := xf * curve.sample_baked(maxf(0.0, off - 0.25), true)
		var f := Vector3(q.x - r.x, 0.0, q.z - r.z)
		if f.length_squared() < 1e-8:
			f = Vector3(0, 0, -1)
		f = f.normalized()
		var s := f.cross(Vector3.UP).normalized()     # вправо
		out.append({"p": p, "f": f, "s": s, "v": off})
	return out


func _ground(w: TerraWorld, t: TerraTerrain, x: float, z: float) -> float:
	var g := t.local_to_world(Vector3(x, 0.0, z)) if t != null else PackedFloat64Array([x, 0.0, z])
	return w.height_at(g[0], g[2], 0, -1, true)


## Высота полотна вдоль оси: по рельефу у краёв (обочина после подгонки — вровень с полотном, так что повторная
## подгонка не «проседает»), сглаженная окном smooth_m; без рельефа — высота кривой.
func road_heights(st: Array) -> PackedFloat32Array:
	var t := terrain()
	var w: TerraWorld = t.world if t != null else null
	var P := params()
	var hw := half_width()
	var crown := float(P.get("crown", 0.0))
	var raw := PackedFloat32Array()
	raw.resize(st.size())
	for i in st.size():
		var p: Vector3 = st[i]["p"]
		var s: Vector3 = st[i]["s"]
		var hv := p.y
		if w != null:
			var a := _ground(w, t, p.x - s.x * (hw + 0.3), p.z - s.z * (hw + 0.3))
			var b := _ground(w, t, p.x + s.x * (hw + 0.3), p.z + s.z * (hw + 0.3))
			if not is_nan(a) and not is_nan(b):
				hv = 0.5 * (a + b) + crown * (hw + 0.3)
			elif not is_nan(a):
				hv = a + crown * (hw + 0.3)
			elif not is_nan(b):
				hv = b + crown * (hw + 0.3)
		raw[i] = hv
	if smooth_m <= 0.0 or st.size() < 3:
		return raw
	var dv := maxf(1e-3, float(st[1]["v"]) - float(st[0]["v"]))
	var r := maxi(1, roundi(smooth_m * 0.5 / dv))
	var out := PackedFloat32Array()
	out.resize(raw.size())
	var sig := float(r) * 0.5
	for i in raw.size():
		var acc := 0.0
		var ws := 0.0
		for k in range(maxi(0, i - r), mini(raw.size(), i + r + 1)):
			var wk := exp(-0.5 * pow((k - i) / sig, 2.0))
			acc += raw[k] * wk
			ws += wk
		out[i] = acc / ws
	return out


# ---------------- растения рядом ----------------

func _veg_at(w: TerraWorld, t: TerraTerrain, lib: TerraSurfaceLibrary, x: float, z: float, tally: Dictionary) -> float:
	var g := t.local_to_world(Vector3(x, 0.0, z))
	var c := w.control_at(g[0], g[2])
	var b := TerraControl.base(c)
	var o := TerraControl.overlay(c)
	var bl := TerraControl.blend(c) / 255.0
	var kb := _veg_of(lib, b)
	var ko := _veg_of(lib, o)
	tally[b] = float(tally.get(b, 0.0)) + 1.0 - bl
	tally[o] = float(tally.get(o, 0.0)) + bl
	return lerpf(kb, ko, bl)


static func _veg_of(lib: TerraSurfaceLibrary, id: int) -> float:
	if lib == null or id == TerraControl.AUTO or id >= lib.count() or lib.surfaces[id] == null:
		return AUTO_VEG
	return lib.surfaces[id].vegetation_k()


static func _dominant(tally: Dictionary) -> int:
	var best := -1
	var bw := -1.0
	for k in tally:
		if int(k) != TerraControl.AUTO and float(tally[k]) > bw:
			bw = float(tally[k])
			best = int(k)
	return best


# ---------------- материал ----------------

## Атласы материала дороги при этом старении (кэш процесса и диска: шаг старения 0.05).
static func road_material(id: String, age: float, res := 384) -> Dictionary:
	var q := snappedf(clampf(age, 0.0, 1.0), 0.05)
	var rec := TerraMaterialLab.aged(TerraMaterialLab.recipe(id), q)
	if rec.is_empty():
		return {}
	var key := "road_%s_%08x_%d" % [id, absi(JSON.stringify(rec).hash()), res]
	if _mat_cache.has(key):
		return _mat_cache[key]
	var dk := TerraSurfaceLibrary.CACHE_DIR.path_join(key)
	var out := {}
	if FileAccess.file_exists(dk + ".json"):
		var meta = JSON.parse_string(FileAccess.get_file_as_string(dk + ".json"))
		var ia := ResourceLoader.load(dk + "_a.res") as Image
		var inr := ResourceLoader.load(dk + "_n.res") as Image
		if meta is Dictionary and ia != null and inr != null:
			out = {"alb": ImageTexture.create_from_image(ia), "nrm": ImageTexture.create_from_image(inr),
				"seed": int(meta["seed"]), "res": int(meta["res"]), "tile_m": float(meta["tile_m"]),
				"hrange": float(meta["hrange"])}
	if out.is_empty():
		if not TerraMaterialLab.available():
			return {}
		var lab := TerraMaterialLab.new()
		if not lab.bake(rec, res):
			return {}
		var a := lab.atlas("albedo")
		var nr := lab.atlas("normal")
		a.generate_mipmaps()
		nr.generate_mipmaps()
		var rr := lab.relief_range()
		out = {"alb": ImageTexture.create_from_image(a), "nrm": ImageTexture.create_from_image(nr), "seed": lab.seed,
			"res": lab.res, "tile_m": lab.tile_m, "hrange": rr.y - rr.x}
		DirAccess.make_dir_recursive_absolute(TerraSurfaceLibrary.CACHE_DIR)
		ResourceSaver.save(a, dk + "_a.res")
		ResourceSaver.save(nr, dk + "_n.res")
		var f := FileAccess.open(dk + ".json", FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify({"seed": out["seed"], "res": out["res"], "tile_m": out["tile_m"],
				"hrange": out["hrange"]}))
	_mat_cache[key] = out
	return out


# ---------------- лента ----------------

func rebuild() -> int:
	if not is_inside_tree():
		return 0
	var st := stations()
	if _mi == null or not is_instance_valid(_mi):
		_mi = get_node_or_null("RoadMesh") as MeshInstance3D
	if st.size() < 2:
		if _mi != null:
			_mi.mesh = null
		return 0
	var P := params()
	var age := clampf(aging, 0.0, 1.0)
	var hw := half_width()
	var crown := float(P.get("crown", 0.0))
	var lift := float(P.get("lift", 0.03))
	var skirt := 0.6
	var heights := road_heights(st)
	var t := terrain()
	var w: TerraWorld = t.world if t != null else null
	var lib: TerraSurfaceLibrary = null
	if t != null and t.renderer != null:
		lib = t.renderer.surfaces
	# растения слева / справа / под дорогой — по краске рельефа вдоль оси (каждые ~5 м)
	var vl := PackedFloat32Array()
	var vr := PackedFloat32Array()
	var vu := PackedFloat32Array()
	var tl := {}
	var tr := {}
	var tu := {}
	var every := maxi(1, roundi(5.0 / step_along))
	for i in st.size():
		if w == null:
			vl.append(AUTO_VEG)
			vr.append(AUTO_VEG)
			vu.append(AUTO_VEG)
			continue
		if i % every != 0 and i != st.size() - 1:
			vl.append(vl[vl.size() - 1])
			vr.append(vr[vr.size() - 1])
			vu.append(vu[vu.size() - 1])
			continue
		var p: Vector3 = st[i]["p"]
		var s: Vector3 = st[i]["s"]
		var d := hw + 1.5
		vl.append(_veg_at(w, t, lib, p.x - s.x * d, p.z - s.z * d, tl))
		vr.append(_veg_at(w, t, lib, p.x + s.x * d, p.z + s.z * d, tr))
		vu.append(_veg_at(w, t, lib, p.x, p.z, tu))
	# корни деревьев рядом: вздутия полотна, трещины, корни сквозь покрытие
	var rp: Dictionary = P.get("roots", {})
	var heave_amp := at_age(rp.get("heave", 0.0), age)
	var rsegs := _root_segments(t, st, hw + skirt + 0.5) if heave_amp > 0.0 else {}
	# сетка
	var inv := Transform3D.IDENTITY
	if t != null:
		inv = (t.global_transform.affine_inverse() * global_transform).affine_inverse()
	var nu := maxi(2, ceili((hw + skirt) * 2.0 / step_across))
	var stool := SurfaceTool.new()
	stool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var heave_max := 0.0
	var heave_n := 0
	var rut_var := PackedFloat32Array()
	for i in st.size():
		rut_var.append(1.0)
	for i in st.size():
		var p: Vector3 = st[i]["p"]
		var s: Vector3 = st[i]["s"]
		var v := float(st[i]["v"])
		for j in nu + 1:
			var u := -(hw + skirt) + (hw + skirt) * 2.0 * float(j) / nu
			var x := p.x + s.x * u
			var z := p.z + s.z * u
			var y := heights[i] - crown * minf(absf(u), hw) + lift
			if absf(u) > hw and w != null:
				# за краем полотна — по рельефу (обочина / откос), лента ложится на землю
				var gy := _ground(w, t, x, z)
				if not is_nan(gy):
					var k := clampf((absf(u) - hw) / skirt, 0.0, 1.0)
					y = lerpf(y, gy + lift, k)
			var rk := 0.0
			if not rsegs.is_empty() and absf(u) <= hw + skirt * 0.5:
				var hv := _heave_at(rsegs, x, z)
				y += hv.x * heave_amp
				rk = hv.y
				heave_max = maxf(heave_max, hv.x * heave_amp)
				if rk > 0.3:
					heave_n += 1
			stool.set_uv(Vector2(u, v))
			stool.set_uv2(Vector2(vl[i] * vegetation_mul, vr[i] * vegetation_mul))
			stool.set_color(Color(vu[i] * vegetation_mul, rut_var[i], rk, 1.0))
			stool.add_vertex(inv * Vector3(x, y, z))
	for i in st.size() - 1:
		for j in nu:
			var a := i * (nu + 1) + j
			var b := a + 1
			var c := a + nu + 1
			var d2 := c + 1
			# лицом вверх: в Godot лицевая сторона — обход по часовой (сверху: a → c (вперёд) → b (вправо))
			stool.add_index(a)
			stool.add_index(c)
			stool.add_index(b)
			stool.add_index(b)
			stool.add_index(c)
			stool.add_index(d2)
	stool.generate_normals()
	stool.generate_tangents()
	var mesh := stool.commit()
	if _mi == null:
		_mi = MeshInstance3D.new()
		_mi.name = "RoadMesh"
		_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_mi, false, Node.INTERNAL_MODE_BACK)
	_mi.mesh = mesh
	_apply_material(P, age, hw, lib, _dominant(tl), _dominant(tr), _dominant(tu))
	last_stats = {"stations": st.size(), "length": float(st[st.size() - 1]["v"]), "verts": st.size() * (nu + 1),
		"veg": [_mean(vl), _mean(vr), _mean(vu)], "root_heave": heave_max, "root_verts": heave_n}
	return st.size()


## Растение близко (его корни могут доставать до полотна).
func roots_near(plant: Node3D) -> bool:
	if _mi == null or not is_instance_valid(_mi) or _mi.mesh == null:
		return true
	var aabb := _mi.global_transform * _mi.mesh.get_aabb()
	var reach := 3.0
	if plant.has_method("height"):
		reach += float(plant.height()) * 0.6
	return aabb.grow(reach).has_point(plant.global_position)


const ROOT_CELL := 2.0


## Отрезки корней TerraPlant под дорогой (в осях рельефа, как станции): ячейки ROOT_CELL м →
## [[a: Vector2, b: Vector2, ra, rb, неглубокость a, неглубокость b], …]. Глубокие корни полотно не поднимают.
func _root_segments(t: TerraTerrain, st: Array, R: float) -> Dictionary:
	var frame: Node3D = t if t != null else self
	var rect := Rect2(Vector2(st[0]["p"].x, st[0]["p"].z), Vector2.ZERO)
	for s in st:
		rect = rect.expand(Vector2(s["p"].x, s["p"].z))
	rect = rect.grow(R)
	var cells := {}
	for pl in get_tree().get_nodes_in_group(&"terra_plant"):
		if not (pl is Node3D) or not pl.has_method("root_lines_in") or not pl.is_inside_tree():
			continue
		for line in pl.root_lines_in(frame):
			for i in (line as Array).size() - 1:
				var A: Array = line[i]
				var B: Array = line[i + 1]
				var a := Vector2(A[0].x, A[0].z)
				var b := Vector2(B[0].x, B[0].z)
				var ra := float(A[1])
				var rb := float(B[1])
				# неглубокость: верх корня у поверхности → 1, глубже 2 радиусов → 0
				var sa := clampf(1.0 - (float(A[2]) - ra) / (ra * 2.0 + 0.2), 0.0, 1.0)
				var sb := clampf(1.0 - (float(B[2]) - rb) / (rb * 2.0 + 0.2), 0.0, 1.0)
				if sa <= 0.0 and sb <= 0.0:
					continue
				var bb := Rect2(a, Vector2.ZERO).expand(b).grow(maxf(ra, rb) * 2.0 + 0.2)
				if not rect.intersects(bb):
					continue
				var seg := [a, b, ra, rb, sa, sb]
				for cz in range(floori(bb.position.y / ROOT_CELL), floori(bb.end.y / ROOT_CELL) + 1):
					for cx in range(floori(bb.position.x / ROOT_CELL), floori(bb.end.x / ROOT_CELL) + 1):
						var k := Vector2i(cx, cz)
						if not cells.has(k):
							cells[k] = []
						cells[k].append(seg)
	return cells


## Вздутие над корнями в точке: x — подъём, м (до множителя heave), y — близость к оси корня 0..1 (трещины).
static func _heave_at(cells: Dictionary, x: float, z: float) -> Vector2:
	var k := Vector2i(floori(x / ROOT_CELL), floori(z / ROOT_CELL))
	if not cells.has(k):
		return Vector2.ZERO
	var p := Vector2(x, z)
	var h := 0.0
	var c := 0.0
	for seg in cells[k]:
		var a: Vector2 = seg[0]
		var b: Vector2 = seg[1]
		var e := b - a
		var tt := clampf((p - a).dot(e) / maxf(1e-8, e.length_squared()), 0.0, 1.0)
		var d := p.distance_to(a + e * tt)
		var r := lerpf(seg[2], seg[3], tt)
		var sh := lerpf(seg[4], seg[5], tt)
		var w := d / (r * 1.8 + 0.12)
		if w > 2.5:
			continue
		h = maxf(h, minf(r * 0.6, 0.12) * sh * exp(-w * w))
		var wc := d / (r * 1.1 + 0.04)
		c = maxf(c, sh * exp(-wc * wc))
	return Vector2(h, c)


static func _mean(a: PackedFloat32Array) -> float:
	var s := 0.0
	for x in a:
		s += x
	return s / maxf(1.0, a.size())


func _apply_material(P: Dictionary, age: float, hw: float, lib: TerraSurfaceLibrary, sl: int, sr: int, su: int) -> void:
	if _mat == null:
		_mat = ShaderMaterial.new()
		_mat.shader = SHADER
		TerraSnow.register(_mat)
	_mi.material_override = _mat
	var m := road_material(str(P.get("material", "road_asphalt")), age)
	if not m.is_empty():
		var S := float(int(m["res"]) + 2 * TerraMaterialLab.GUTTER)
		_mat.set_shader_parameter("road_alb", m["alb"])
		_mat.set_shader_parameter("road_nrm", m["nrm"])
		_mat.set_shader_parameter("road_d", Vector4(0, m["seed"], float(m["res"]) / S, TerraMaterialLab.GUTTER / S))
		_mat.set_shader_parameter("road_inv_tile", 1.0 / float(m["tile_m"]))
		_mat.set_shader_parameter("road_hrange", float(m["hrange"]))
	var enc: Dictionary = P.get("encroach", {})
	var ruts: Dictionary = P.get("ruts", {})
	_mat.set_shader_parameter("half_w", hw)
	_mat.set_shader_parameter("ragged", at_age(P.get("ragged", 0.05), age))
	_mat.set_shader_parameter("ragged_scale", float(P.get("ragged_scale", 1.0)))
	_mat.set_shader_parameter("break_band", at_age(P.get("break_band", 0.0), age))
	# зарастание нелинейно: к середине шкалы — заметно, но дорога ещё дорога; к 1 — почти целиком
	var ea := pow(age, float(P.get("encroach_curve", 1.6)))
	_mat.set_shader_parameter("enc_edge", at_age(enc.get("edge", 0.0), ea))
	_mat.set_shader_parameter("enc_cracks", at_age(enc.get("cracks", 0.0), ea))
	_mat.set_shader_parameter("enc_patches", at_age(enc.get("patches", 0.0), ea))
	_mat.set_shader_parameter("enc_center", at_age(enc.get("center", 0.0), ea))
	_mat.set_shader_parameter("rut_depth", at_age(ruts.get("depth", 0.0), age))
	_mat.set_shader_parameter("rut_w", float(ruts.get("width", 0.45)))
	_mat.set_shader_parameter("gauge", float(ruts.get("gauge", 1.6)))
	_mat.set_shader_parameter("wander", float(ruts.get("wander", 0.15)))
	_mat.set_shader_parameter("puddles", at_age(P.get("puddles", 0.0), age))
	var rp: Dictionary = P.get("roots", {})
	_mat.set_shader_parameter("root_cracks", at_age(rp.get("cracks", 0.0), age))
	_mat.set_shader_parameter("root_break", at_age(rp.get("breakthrough", 0.0), age))
	_mat.set_shader_parameter("seed_f", float(seed % 997) + 0.5)
	_set_vegetation(lib, sl, sr, su)


## Растения — материал поверхностей рельефа (массивы библиотеки): слева, справа, под дорогой.
func _set_vegetation(lib: TerraSurfaceLibrary, sl: int, sr: int, su: int) -> void:
	if lib != _lib:
		if _lib != null and _lib.materials_ready.is_connected(_queue):
			_lib.materials_ready.disconnect(_queue)
		_lib = lib
		if _lib != null and not _lib.materials_ready.is_connected(_queue):
			_lib.materials_ready.connect(_queue)
	var ok := lib != null and lib.albedo_array != null
	_mat.set_shader_parameter("veg_on", ok)
	if not ok:
		return
	var sp := lib.shader_params()
	var ids := [sl, sr, su]
	for i in 3:
		if ids[i] < 0:
			ids[i] = su if su >= 0 else (sl if sl >= 0 else maxi(0, sr))
	var D := []
	var A := []
	var B := []
	for i in 3:
		var id: int = clampi(ids[i], 0, lib.count() - 1)
		var dd: Vector4 = sp["d"][id]
		var aa: Vector4 = sp["a"][id]
		var bb: Vector4 = sp["b"][id]
		D.append(dd)
		A.append(Vector4(aa.x, aa.y, float(id), 1.0 if dd.x >= 0.0 and lib.wang_albedo != null else 0.0))
		B.append(bb)
	_mat.set_shader_parameter("veg_d", D)
	_mat.set_shader_parameter("veg_a", A)
	_mat.set_shader_parameter("veg_t", B)
	if lib.wang_albedo != null:
		_mat.set_shader_parameter("veg_walb", lib.wang_albedo)
		_mat.set_shader_parameter("veg_wnrm", lib.wang_normal)
	_mat.set_shader_parameter("veg_palb", lib.albedo_array)
	_mat.set_shader_parameter("veg_pnrm", lib.normal_array)
	var t := terrain()
	if t != null and t.renderer != null and t.renderer.material != null:
		var om = t.renderer.material.get_shader_parameter("terra_origin_mod")
		if om is Vector2:
			_mat.set_shader_parameter("origin_mod", om)


# ---------------- подгонка рельефа ----------------

## Профиль земли поперёк: полотно с уклоном к краям, под серединой — ниже на глубину колей (лента не уходит под
## землю), обочина вровень, дальше — плавный откос falloff к прежнему рельефу.
func _target_profile(u: float, hroad: float, P: Dictionary, hw: float, dip: float) -> float:
	var crown := float(P.get("crown", 0.0))
	var y := hroad - crown * minf(absf(u), hw)
	if dip > 0.0:
		y -= dip * smoothstep(hw - 0.25, hw - 0.7, absf(u))
	return y


## Выровнять рельеф под дорогой (уровень 0 мира). Снимок отмены — {"before", "after"} (TerraBrush.apply_snapshot);
## в редакторе — действие Ctrl+Z.
func conform_terrain() -> Dictionary:
	var t := terrain()
	if t == null or t.world == null:
		push_warning("TerraRoad: дорога должна быть внутри TerraTerrain")
		return {"error": "нет рельефа"}
	if not TerraAreaOps.available():
		return {"error": "нужна terracore"}
	var w := t.world
	var P := params()
	var tp: Dictionary = P.get("terrain", {})
	var hw := half_width()
	var shoulder := float(tp.get("shoulder", 0.5))
	var falloff := float(tp.get("falloff", 3.0))
	var ruts: Dictionary = P.get("ruts", {})
	var dip := at_age(ruts.get("depth", 0.0), 1.0) * 1.4 + 0.02 if at_age(ruts.get("depth", 0.0), 1.0) > 0.0 else 0.0
	var st := stations(1.0)
	if st.size() < 2:
		return {"error": "в кривой меньше двух точек"}
	var hr := road_heights(st)
	var R := hw + shoulder + falloff
	var o := t.local_to_world(Vector3.ZERO)
	var ox := float(o[0])
	var oz := float(o[2])
	var rect := Rect2(Vector2(st[0]["p"].x + ox, st[0]["p"].z + oz), Vector2.ZERO)
	for s in st:
		rect = rect.expand(Vector2(s["p"].x + ox, s["p"].z + oz))
	var reg := TerraAreaOps.region_of(w, 0, rect, R + 1.0)
	if reg["w"] > TerraAreaOps.MAX_SIDE or reg["h"] > TerraAreaOps.MAX_SIDE:
		return {"error": "дорога велика для одной подгонки (%d×%d отсчётов)" % [reg["w"], reg["h"]]}
	var ctx := TerraAreaOps.gather(w, reg)
	var hv: PackedFloat32Array = ctx["hv"]
	var W: int = reg["w"]
	var H: int = reg["h"]
	var sp: float = reg["sp"]
	var gx0: int = reg["rgx0"]
	var gz0: int = reg["rgz0"]
	var best_d := PackedFloat32Array()
	best_d.resize(W * H)
	best_d.fill(1e9)
	var best_t := PackedFloat32Array()
	best_t.resize(W * H)
	for i in st.size() - 1:
		var a: Vector3 = st[i]["p"]
		var b: Vector3 = st[i + 1]["p"]
		var ax := a.x + ox
		var az := a.z + oz
		var bx := b.x + ox
		var bz := b.z + oz
		var ex := bx - ax
		var ez := bz - az
		var l2 := maxf(1e-6, ex * ex + ez * ez)
		var x0 := maxi(0, floori((minf(ax, bx) - R) / sp) - gx0)
		var x1 := mini(W - 1, ceili((maxf(ax, bx) + R) / sp) - gx0)
		var z0 := maxi(0, floori((minf(az, bz) - R) / sp) - gz0)
		var z1 := mini(H - 1, ceili((maxf(az, bz) + R) / sp) - gz0)
		for zz in range(z0, z1 + 1):
			var pz := (zz + gz0) * sp
			for xx in range(x0, x1 + 1):
				var px := (xx + gx0) * sp
				var tt := clampf(((px - ax) * ex + (pz - az) * ez) / l2, 0.0, 1.0)
				var dx := px - (ax + ex * tt)
				var dz := pz - (az + ez * tt)
				var dd := sqrt(dx * dx + dz * dz)
				var k := zz * W + xx
				if dd < best_d[k]:
					best_d[k] = dd
					best_t[k] = float(i) + tt
	var dh := PackedFloat32Array()
	dh.resize(W * H)
	var changed := 0
	for k in W * H:
		var dd := best_d[k]
		if dd > R or is_nan(hv[k]):
			continue
		var fi := best_t[k]
		var i0 := mini(int(fi), hr.size() - 1)
		var i1 := mini(i0 + 1, hr.size() - 1)
		var hroad := lerpf(hr[i0], hr[i1], fi - i0)
		var target := _target_profile(dd, hroad, P, hw, dip)
		var wgt := 1.0 if dd <= hw + shoulder else smoothstep(R, hw + shoulder, dd)
		dh[k] = (target - hv[k]) * wgt
		changed += 1
	var snap := TerraAreaOps.commit(w, ctx, dh)
	snap["samples"] = changed
	_last_snap = snap
	_register_undo("Terra: дорога — подогнать рельеф", w, snap)
	rebuild()
	return snap


## Вернуть рельеф как был до последней подгонки (в этом сеансе).
func unconform_terrain() -> void:
	var t := terrain()
	if t == null or t.world == null or _last_snap.is_empty():
		push_warning("TerraRoad: нечего снимать (подгонки в этом сеансе не было — Ctrl+Z или кисти)")
		return
	var back := {"before": _last_snap["after"], "after": _last_snap["before"]}
	TerraBrush.apply_snapshot(t.world, _last_snap["before"])
	_register_undo("Terra: дорога — снять подгонку", t.world, back, false)
	_last_snap = {}
	rebuild()


func _register_undo(title: String, w: TerraWorld, snap: Dictionary, applied := true) -> void:
	if not Engine.is_editor_hint():
		return
	var ei = Engine.get_singleton(&"EditorInterface")
	if ei == null:
		return
	var ur = ei.get_editor_undo_redo()
	if ur == null:
		return
	ur.create_action(title, UndoRedo.MERGE_DISABLE, self)
	ur.add_do_method(TerraBrush.apply_snapshot.bind(w, snap["after"]))
	ur.add_do_method(rebuild)
	ur.add_undo_method(TerraBrush.apply_snapshot.bind(w, snap["before"]))
	ur.add_undo_method(rebuild)
	ur.commit_action(not applied)
