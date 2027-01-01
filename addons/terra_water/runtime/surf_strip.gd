class_name SurfStrip
extends MeshInstance3D
## SB3m (06.11, видео с ПК: волны прибоя угловатые, артефакты на гребне): густая полоса прибоя. Сетка моря - по
## экрану (OceanGrid): у камеры на пляже клетка ~1 м на 60 м, ~3 м на 100 м, ~5 м на 150 м - на фронт ломающейся
## волны (1-3 м) одна вершина, гребень и бор - ломаные. Здесь - отдельная сетка вдоль линии прибоя одной системы
## (той, у которой обрушение выше), на сплошной кусок линии у камеры: поперёк гребня мелко (0.2-0.6 м у камеры,
## шаг растёт с расстоянием), вдоль - от 1.5 м (гребень вдоль меняется медленно). Шейдер - тот же шейдер моря
## (ocean_fft_surf*.gdshader: WATER_SURF_STRIP - место вершин strip_place), все униформы каждый кадр копируются с
## текущего материала сетки моря (свет, пена, FFT, время, прибой - то же самое). Сетка моря внутри полосы опускается
## под неё (surf_strip_inside в шейдере моря, охват - cover()); на краях полосы (тыл волны, концы куска, взбег на
## суше) прибоя нет - там шва нет.
## Узлы: столбец i (0..NC) - место вдоль линии (номер среза u), строка j (0..NR) - поперёк (d м к берегу от линии).
## Шаг s(x) = max(a, c sqrt(x^2 + e^2)) по расстоянию x от камеры (e - до неё поперёк), число узлов до x - N(x)
## аналитически (asinh), узлы - поровну по N между краями (копия формул шейдера - strip_n / strip_ninv ниже).

## Столбцы и строки по качеству (Low..Ultra): Low - нет полосы.
const QUALITY := [[0, 0], [160, 192], [256, 288], [384, 384]]
const COL_A := 0.8          ## м: наименьший шаг вдоль линии
const COL_C := 0.02         ## шаг вдоль на метр расстояния
const ROW_C := 0.005        ## шаг поперёк на метр расстояния
const GAP := 2.5            ## шагов срезов: дальше соседние срезы - разрыв линии (другой кусок)
const MAX_DIST := 500.0     ## м: камера дальше от линии - полосы нет
const MAX_H := 250.0        ## м: камера выше - полосы нет (сетка моря сверху и так мельче волны)

var ocean: TerraOcean
var surface: OceanSurface
var zone: SurfZone
var quality := 2
var nc := 0
var nr := 0

var _mat_f: ShaderMaterial
var _mat_fc: ShaderMaterial
var _names := {}             ## шейдер источника -> имена униформ
var _ver := -1
var _sys := -1
var _blocks := []            ## [s0, s1] сплошные куски линии системы _sys
var _cover := Vector4.ZERO
var _u_cam := 0.0
var _k_near := -1


func _ready() -> void:
	top_level = true
	global_transform = Transform3D.IDENTITY
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	custom_aabb = AABB(Vector3(-1e6, -1e4, -1e6), Vector3(2e6, 2e4, 2e6))
	_mat_f = ShaderMaterial.new()
	_mat_f.shader = load("res://addons/terra_water/shaders/ocean_fft_surf.gdshader")
	_mat_f.render_priority = OceanSurface.PRIORITY
	_mat_fc = ShaderMaterial.new()
	_mat_fc.shader = load("res://addons/terra_water/shaders/ocean_fft_surf_clear.gdshader")
	_mat_fc.render_priority = OceanSurface.PRIORITY
	set_quality(quality)
	visible = false
	process_priority = 50        # после сетки моря (OceanSurface) - её униформы этого кадра


func set_quality(q: int) -> void:
	quality = clampi(q, 0, 3)
	var c: int = QUALITY[quality][0]
	var r: int = QUALITY[quality][1]
	if c == nc and r == nr and (mesh != null or c == 0):
		return
	nc = c
	nr = r
	mesh = build_mesh(nc, nr) if nc > 0 else null


## Сетка (nc+1) x (nr+1) узлов: VERTEX = (i, j, 0).
static func build_mesh(c: int, r: int) -> ArrayMesh:
	var verts := PackedVector3Array()
	verts.resize((c + 1) * (r + 1))
	for i in c + 1:
		for j in r + 1:
			verts[i * (r + 1) + j] = Vector3(i, j, 0.0)
	var idx := PackedInt32Array()
	idx.resize(c * r * 6)
	var k := 0
	for i in c:
		for j in r:
			var a := i * (r + 1) + j
			var b := a + r + 1
			idx[k] = a; idx[k + 1] = b; idx[k + 2] = a + 1
			idx[k + 3] = a + 1; idx[k + 4] = b; idx[k + 5] = b + 1
			k += 6
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	m.custom_aabb = AABB(Vector3(-1e6, -1e4, -1e6), Vector3(2e6, 2e4, 2e6))
	return m


## Охват для шейдера моря (униформа surf_strip): система, есть, s0, s1.
func cover() -> Vector4:
	return _cover


# ---- формулы шага (копия шейдера ocean_fft.gdshaderinc strip_*) ----

static func strip_x0(a: float, c: float, e: float) -> float:
	return sqrt(maxf((a / c) * (a / c) - e * e, 0.0))


## Число узлов от 0 до x (со знаком) при шаге max(a, c sqrt(x^2 + e^2)).
static func strip_n(x: float, a: float, c: float, e: float) -> float:
	var x0 := strip_x0(a, c, e)
	var ax := absf(x)
	var n := ax / a if ax <= x0 else x0 / a + (asinh(ax / e) - asinh(x0 / e)) / c
	return -n if x < 0.0 else n


static func strip_ninv(n: float, a: float, c: float, e: float) -> float:
	var x0 := strip_x0(a, c, e)
	var an := absf(n)
	var x := an * a if an <= x0 / a else e * sinh(c * (an - x0 / a) + asinh(x0 / e))
	return -x if n < 0.0 else x


static func strip_sp(x: float, a: float, c: float, e: float) -> float:
	return maxf(a, c * sqrt(x * x + e * e))


## Сплошные куски линии системы si: [s0, s1] (соседние по номеру срезы ближе GAP шагов друг к другу).
static func blocks_of(sec: PackedFloat32Array, count: int, si: int) -> Array:
	var out := []
	var s0 := -1
	var prev := Vector2.ZERO
	var st := SurfZone.STRIDE
	for s in count:
		var b := s * st
		if int(sec[b + 17]) != si:
			if s0 >= 0:
				out.append([s0, s - 1])
				s0 = -1
			continue
		var p := Vector2(sec[b], sec[b + 1])
		if s0 >= 0 and p.distance_to(prev) > GAP * SurfZone.SECTION:
			out.append([s0, s - 1])
			s0 = -1
		if s0 < 0:
			s0 = s
		prev = p
	if s0 >= 0:
		out.append([s0, count - 1])
	var res := []
	for bl in out:
		if int(bl[1]) - int(bl[0]) >= 3:
			res.append(bl)
	return res


## Выкл: сначала охват (сетка моря перестаёт опускаться - она берёт охват раньше полосы в кадре), на следующий кадр
## - сама полоса (иначе кадр с дырой).
func _off() -> void:
	if _cover != Vector4.ZERO:
		_cover = Vector4.ZERO
	else:
		visible = false


func _process(_delta: float) -> void:
	if ocean == null or surface == null or zone == null or nc == 0 or not zone.active():
		_off()
		return
	var src := surface.material()
	var mats := surface.materials()
	var dst: ShaderMaterial = null
	if src == mats[1]:
		dst = _mat_f
	elif src == mats[2]:
		dst = _mat_fc
	var cam := ocean.camera()
	if dst == null or cam == null:
		_off()
		return
	var sec := zone.sections
	var n := zone.section_count
	if zone.version != _ver:
		_ver = zone.version
		# система с наибольшим обрушением
		var best := -1.0
		_sys = -1
		for i in zone.systems.size():
			var sy: Dictionary = zone.systems[i]
			if int(sy["n"]) > 0 and float(sy["hb"]) > best:
				best = float(sy["hb"])
				_sys = i
		_blocks = blocks_of(sec, n, _sys) if _sys >= 0 else []
		_k_near = -1
	if _blocks.is_empty():
		_off()
		return
	var cpos := cam.global_position
	var hc := cpos.y - ocean.sea_level
	if hc > MAX_H:
		_off()
		return
	var cp := Vector2(cpos.x, cpos.z)
	# ближайший срез (по всем кускам системы)
	var st := SurfZone.STRIDE
	var kb := -1
	var bi := -1
	var dbest := INF
	for q in _blocks.size():
		var bl: Array = _blocks[q]
		for s in range(int(bl[0]), int(bl[1]) + 1):
			var d2 := cp.distance_squared_to(Vector2(sec[s * st], sec[s * st + 1]))
			if d2 < dbest:
				dbest = d2
				kb = s
				bi = q
	if kb < 0 or sqrt(dbest) > MAX_DIST:
		_off()
		return
	var s0: int = _blocks[bi][0]
	var s1: int = _blocks[bi][1]
	# дробный номер среза камеры: проекция на отрезок к соседу
	var pk := Vector2(sec[kb * st], sec[kb * st + 1])
	var u := float(kb)
	for o in [1, -1]:
		var s2: int = kb + o
		if s2 < s0 or s2 > s1:
			continue
		var p2 := Vector2(sec[s2 * st], sec[s2 * st + 1])
		var t := (cp - pk).dot(p2 - pk) / maxf((p2 - pk).length_squared(), 1e-6)
		if t > 0.0:
			u = float(kb) + float(o) * minf(t, 1.0)
			break
	_u_cam = u
	var dl := sqrt(dbest)
	var ec := maxf(sqrt(dl * dl + hc * hc), 5.0)
	var a_lo := (float(s0) - u) * SurfZone.SECTION
	var a_hi := (float(s1) - u) * SurfZone.SECTION
	var n_lo := strip_n(a_lo, COL_A, COL_C, ec)
	var n_hi := strip_n(a_hi, COL_A, COL_C, ec)
	var hb: float = zone.systems[_sys]["hb"]
	var ar := clampf(0.12 * hb, 0.2, 0.6)
	# униформы сетки моря этого кадра (свет, FFT, пена, время, прибой) - те же
	var sh: Shader = src.shader
	if not _names.has(sh):
		var nm := PackedStringArray()
		for d in sh.get_shader_uniform_list():
			nm.append(String(d["name"]))
		_names[sh] = nm
	for nm2 in _names[sh]:
		dst.set_shader_parameter(nm2, src.get_shader_parameter(nm2))
	_cover = Vector4(_sys, 1.0, s0, s1)
	dst.set_shader_parameter("surf_strip", _cover)
	dst.set_shader_parameter("strip_col", Vector4(u, n_lo, n_hi, nc))
	dst.set_shader_parameter("strip_colp", Vector4(COL_A, COL_C, ec, SurfZone.SECTION))
	dst.set_shader_parameter("strip_row", Vector4(ar, ROW_C, nr, maxf(hc, 1.0)))
	dst.set_shader_parameter("strip_cam", Vector4(cp.x, cp.y, s0, s1))
	if material_override != dst:
		material_override = dst
	layers = surface.layers
	visible = true
