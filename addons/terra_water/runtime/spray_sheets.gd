@tool
class_name SpraySheets
extends MeshInstance3D
## W25.1: пелена удара. У скулы и борта при сильном ударе, у носа при ударе о волну, у всплеска от падения/взрыва
## вода сначала выбрасывается тонким листом (а не облаком): лист растёт из линии контакта (вода выбрасывается
## DUR с, поздняя - медленнее), каждая точка летит по баллистике (тяжесть, немного ветра), лист истончается и рвётся
## дырами (рисунок рвётся тем раньше, чем лист тоньше), кромка - белая (аэрированная), за ~0.6 с после конца выброса
## от листа остаются капли (их выпускают частицы WaterParticles). Вид - вода: отражение неба по Френелю, блик,
## преломление кадра сквозь лист, бирюза на просвет.
## Одна сетка на MAX листов: VERTEX = (u вдоль линии/кольца, v - очередь выброса, номер листа); положение считает
## шейдер (shaders/spray_sheet.gdshader) по униформам листа - и копия здесь (sheet_point) для тестов.
## Terra (WT10, перенос Mariner scripts/fx/spray_sheets.gd): служебный ребёнок TerraOcean (через TerraSpray); свет -
## униформы; сдвиг плавающего начала - листы переносятся (shift_origin).

const MAX := 24
const NU := 20                       ## точек вдоль линии
const NV := 12                       ## точек по очереди выброса
const TEAR := 0.6                    ## с после конца выброса - лист порван
const G := 9.81
const SHADER := preload("res://addons/terra_water/shaders/spray_sheet.gdshader")

var ocean: TerraOcean
var sheets: Array = []               ## {c, x, n, len, v_up, v_out, dur, ring, vol, t0, wind}
var time := 0.0
var _mat: ShaderMaterial



func _init() -> void:
	if ocean == null:
		ocean = TerraOcean.current()  # WT10: созданный вне моря (тесты, игра) - море сцены

func _ready() -> void:
	mesh = build_mesh()
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	material_override = _mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	top_level = true
	visible = false


static func build_mesh() -> ArrayMesh:
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	for s in MAX:
		var base := verts.size()
		for j in NV:
			for i in NU:
				verts.append(Vector3(float(i) / (NU - 1), float(j) / (NV - 1), s))
		for j in NV - 1:
			for i in NU - 1:
				var a := base + j * NU + i
				idx.append_array([a, a + 1, a + NU, a + 1, a + NU + 1, a + NU])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	m.custom_aabb = AABB(Vector3(-1e5, -1e3, -1e5), Vector3(2e5, 2e3, 2e5))
	return m


## Лист вдоль линии: центр c, ось линии x (полудлина half), нормаль наружу n (горизонтальная - от борта),
## скорость выброса вверх v_up и наружу v_out (м/с), длительность выброса dur (с), объём vol (м³).
## wall - «стена» удара носом (BowSlam): белеет кверху, рвётся вертикальными перьями, вершина уходит в пыль.
func spawn_line(c: Vector3, x: Vector3, half: float, n: Vector3, v_up: float, v_out: float, dur: float, vol: float, wind := Vector3.ZERO, wall := 0.0) -> void:
	_add({"c": c, "x": x.normalized(), "n": n.normalized(), "len": half, "v_up": v_up, "v_out": v_out, "dur": dur, "ring": false, "vol": vol, "wind": wind, "wall": wall})


## Лист-корона кольцом радиуса r вокруг c (падение предмета, взрыв).
func spawn_ring(c: Vector3, r: float, v_up: float, v_out: float, dur: float, vol: float, wind := Vector3.ZERO) -> void:
	_add({"c": c, "x": Vector3.RIGHT, "n": Vector3.FORWARD, "len": r, "v_up": v_up, "v_out": v_out, "dur": dur, "ring": true, "vol": vol, "wind": wind})


func _add(d: Dictionary) -> void:
	d["t0"] = time
	if sheets.size() >= MAX:
		# занято - вытесняется самый старый
		var old := 0
		for i in sheets.size():
			if float(sheets[i]["t0"]) < float(sheets[old]["t0"]):
				old = i
		sheets.remove_at(old)
	sheets.append(d)


## Сколько живёт лист (с).
static func life(d: Dictionary) -> float:
	return float(d["dur"]) + TEAR


## Точка листа d (u 0..1 вдоль, v 0..1: 0 - первая выброшенная вода = кромка, 1 - последняя) в момент t (с от
## выпуска): (место, есть ли уже точка 0/1).
static func sheet_point(d: Dictionary, u: float, v: float, t: float) -> Vector4:
	var dur: float = d["dur"]
	var tau := t - v * dur                         # возраст этой воды
	var up := Vector3.UP
	var base: Vector3
	var out: Vector3
	var shape := 1.0
	if d["ring"]:
		var a := TAU * u
		var rd := Vector3(cos(a), 0.0, sin(a))
		base = (d["c"] as Vector3) + rd * float(d["len"])
		out = rd
	else:
		base = (d["c"] as Vector3) + (d["x"] as Vector3) * float(d["len"]) * (2.0 * u - 1.0)
		out = d["n"]
		shape = sqrt(maxf(sin(PI * u), 0.0))      # к концам линии выброс слабее
		var wall := absf(float(d.get("wall", 0.0)))
		if wall > 1.5:
			shape = 1.0 - 0.3 * absf(2.0 * u - 1.0)             # фронт стены у форштевня: почти ровный
		elif wall > 0.5:
			shape = sqrt(maxf(sin(PI * (0.5 + 0.45 * u)), 0.0))  # крыло стены: от форштевня (u = 0) к корме слабее
	if tau <= 0.0:
		return Vector4(base.x, base.y, base.z, 0.0)
	var v0 := up * float(d["v_up"]) * (1.0 - 0.35 * v) * lerpf(0.35, 1.0, shape) + out * float(d["v_out"]) * lerpf(0.5, 1.0, shape)
	var p := base + v0 * tau + Vector3(0.0, -0.5 * G * tau * tau, 0.0) + (d["wind"] as Vector3) * 0.08 * tau * tau
	return Vector4(p.x, p.y, p.z, 1.0)


## Насколько лист порван (0 - цел, 1 - только капли) в момент t: дыры появляются, когда выброс закончился.
static func torn(d: Dictionary, t: float) -> float:
	return clampf((t - float(d["dur"]) * 0.6) / (TEAR + float(d["dur"]) * 0.4), 0.0, 1.0)


## WT9: плавающее начало сдвинулось на d - листы на тех же местах мира.
func shift_origin(d: Vector2) -> void:
	for sh in sheets:
		sh["c"] = (sh["c"] as Vector3) - Vector3(d.x, 0.0, d.y)


func _process(delta: float) -> void:
	if ocean == null:
		return
	time += 0.0 if ocean.paused else delta
	var keep: Array = []
	for d in sheets:
		if time - float(d["t0"]) < life(d):
			keep.append(d)
	sheets = keep
	visible = not sheets.is_empty()
	if not visible:
		return
	var a := []
	var b := []
	var c := []
	var e := []
	for i in MAX:
		if i < sheets.size():
			var d: Dictionary = sheets[i]
			var cc: Vector3 = d["c"]
			var xx: Vector3 = d["x"]
			var nn: Vector3 = d["n"]
			var w: Vector3 = d["wind"]
			a.append(Vector4(cc.x, cc.y, cc.z, time - float(d["t0"])))
			b.append(Vector4(xx.x, xx.y, xx.z, d["len"]))
			c.append(Vector4(nn.x, nn.y, nn.z, d["vol"]))
			e.append(Vector4(d["v_up"], d["v_out"], d["dur"], 1.0 if d["ring"] else 0.0))
			e.append(Vector4(w.x, w.y, w.z, float(d.get("wall", 0.0))))
		else:
			a.append(Vector4(0.0, 0.0, 0.0, -1.0))
			b.append(Vector4.ZERO)
			c.append(Vector4.ZERO)
			e.append(Vector4.ZERO)
			e.append(Vector4.ZERO)
	_mat.set_shader_parameter("sh_a", a)
	_mat.set_shader_parameter("sh_b", b)
	_mat.set_shader_parameter("sh_c", c)
	_mat.set_shader_parameter("sh_d", e)
	_mat.set_shader_parameter("sea_level", ocean.sea_level)
	ocean.apply_light(_mat)
	if not ocean.water.is_empty():
		var lk: Dictionary = ocean.water_look()
		var f: Color = lk["foam"]
		_mat.set_shader_parameter("foam_color", Vector3(f.r, f.g, f.b))
