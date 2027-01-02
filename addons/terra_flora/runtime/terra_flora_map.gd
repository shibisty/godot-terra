@tool
class_name TerraFloraMap
extends RefCounted
## Запечённые карты одного проекта материала (TerraFloraBake) для поверхности дерева или камня. Один на проект, общий для
## всех. Пока не готов, поверхность рисуется по общим формулам и своим цветам породы.

signal changed

var id := ""                           ## путь или имя проекта
var ready := false
var problem := ""
var staged := ""                       ## сложенный проект, из которого карты (TerraFloraProjects.stage)
var a: Texture2D                       ## цвет (sRGB) + высота
var n: Texture2D                       ## нормаль xy, шероховатость, затенение
var det_a: Texture2DArray              ## мелкие уровни: вид поверхности → уровень
var det_n: Texture2DArray
var det_m: Texture2D                   ## маска видов поверхности
var st_a: Texture2DArray               ## состояния подряд
var st_n: Texture2DArray
var slot := PackedInt32Array()         ## роль (TerraFloraRoles.ALL) → номер состояния, −1 — нет
var k := PackedVector4Array()
var th := PackedVector2Array()
var poro := 0.5
var mean := Color(0.4, 0.4, 0.4)       ## средний цвет, линейный
var state_mean := {}                   ## роль → средний цвет материала в этом состоянии, линейный
var _users: Array = []                 ## [WeakRef материала, {роль: цвет породы}]


func _init() -> void:
	changed.connect(_on_changed)


## Держать материал m в согласии с картами; colors — цвета породы: роль → цвет, "" — основной.
func follow(m: ShaderMaterial, colors: Dictionary) -> void:
	_users.append([weakref(m), colors])
	wire(m, colors)


func _on_changed() -> void:
	_users = _users.filter(func(u: Array) -> bool: return (u[0] as WeakRef).get_ref() != null)
	for u: Array in _users:
		wire((u[0] as WeakRef).get_ref(), u[1])


## Записать карты и оттенки. colors — как у follow.
func wire(m: ShaderMaterial, colors: Dictionary) -> void:
	apply(m)
	if a == null:
		return
	var base := Color.WHITE
	if str(colors.get("", "")) != "":
		base = tint_to(TerraFloraLab._c(colors[""]))
	m.set_shader_parameter("prop_tint", Vector3(base.r, base.g, base.b))
	# без своего цвета — собственный цвет состояния, только темнее или светлее вместе с породой
	var lum := base.r * 0.2126 + base.g * 0.7152 + base.b * 0.0722
	for u: Array in [[&"young", "prop_tint_young"], [&"dead", "prop_tint_dead"], [&"old", "prop_tint_age"], [&"autumn", "prop_tint_age"]]:
		if not has(u[0]):
			continue
		var c := Color(lum, lum, lum)
		if str(colors.get(u[0], "")) != "":
			c = tint_to(TerraFloraLab._c(colors[u[0]]), u[0])
		m.set_shader_parameter(u[1], Vector3(c.r, c.g, c.b))


func has(role: StringName) -> bool:
	var i := TerraFloraRoles.ALL.find(role)
	return i < slot.size() and slot[i] >= 0


## Записать карты в материал с flora_surface.gdshaderinc.
func apply(m: ShaderMaterial) -> void:
	m.set_shader_parameter("prop_on", a != null)
	m.set_shader_parameter("prop_a", a)
	m.set_shader_parameter("prop_n", n)
	m.set_shader_parameter("prop_det_kinds", 0 if det_a == null else (2 if det_m != null else 1))
	m.set_shader_parameter("prop_det_a", det_a)
	m.set_shader_parameter("prop_det_n", det_n)
	m.set_shader_parameter("prop_det_m", det_m)
	m.set_shader_parameter("prop_st_a", st_a)
	m.set_shader_parameter("prop_st_n", st_n)
	var sl := slot.duplicate()
	while sl.size() < TerraFloraRoles.ALL.size():
		sl.append(-1)
	m.set_shader_parameter("prop_st_slot", sl)
	var kk := k.duplicate()
	kk.resize(TerraFloraRoles.ALL.size())
	m.set_shader_parameter("prop_st_k", kk)
	var tt := th.duplicate()
	tt.resize(TerraFloraRoles.ALL.size())
	m.set_shader_parameter("prop_st_th", tt)
	m.set_shader_parameter("prop_poro", poro)


## Оттенок, с которым материал (в состоянии role) в среднем даёт цвет target: материал один на много пород, цвет —
## породы. Множитель ограничен, чтобы тёмный материал не выцвел в плоский цвет.
func tint_to(target: Color, role := &"") -> Color:
	var m: Color = state_mean.get(role, mean) if role != &"" else mean
	var t := target.srgb_to_linear()
	return Color(clampf(t.r / maxf(m.r, 0.004), 0.05, 6.0), clampf(t.g / maxf(m.g, 0.004), 0.05, 6.0), clampf(t.b / maxf(m.b, 0.004), 0.05, 6.0))
