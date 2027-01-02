@tool
class_name CrestLip
extends MeshInstance3D
## W13, правка 30.10 (2): язык волны-убийцы - своя сетка. Сетка моря - карта высот: перехлёст в ней давал листы,
## тёмные изнанки и дыры в пене (скриншоты 30.10), поэтому вода берёт из записи только вертикаль (нижнюю
## огибающую: под языком - склон), а язык (кусок поверхности обрушения выше огибающей, концы под водой) рисует
## эта сетка: срезы вдоль гребня x точки языка по дуге, положение считает шейдер (shaders/crest_lip.gdshader) по
## той же записи и тем же правилам времени, что вода (rogue.gdshaderinc). Узел раздаёт параметры и строит сетку
## под ширину фронта новой волны.
## Terra (WT10, перенос Mariner scripts/ocean/crest_lip.gd): служебный ребёнок TerraOcean; запись
## data/ocean/crest_curl.bin; свет - униформы (TerraOcean.apply_light).

const SHADER := preload("res://addons/terra_water/shaders/crest_lip.gdshader")
const MAX_SECTIONS := 1024

var ocean: TerraOcean
var sections := 0
var _mat: ShaderMaterial
var _built_for := -1.0


## Сетка: срезы поперёк (шаг ~ lambda / 96, +-0.9 ширины фронта) x k точек; VERTEX.x - поперёк, VERTEX.y - номер
## точки. Треугольники - квадами между соседними срезами и точками.
static func build_mesh(lam: float, sigma_c: float, k: int) -> ArrayMesh:
	var half := 0.9 * sigma_c
	var step := maxf(lam / 96.0, 0.5)
	var ns := mini(int(2.0 * half / step) + 1, MAX_SECTIONS)
	step = 2.0 * half / maxf(ns - 1, 1)
	var verts := PackedVector3Array()
	verts.resize(ns * k)
	for s in ns:
		for j in k:
			verts[s * k + j] = Vector3(-half + s * step, float(j), 0.0)
	var idx := PackedInt32Array()
	idx.resize((ns - 1) * (k - 1) * 6)
	var w := 0
	for s in ns - 1:
		for j in k - 1:
			var a := s * k + j
			var b := a + k
			idx[w] = a
			idx[w + 1] = b
			idx[w + 2] = a + 1
			idx[w + 3] = a + 1
			idx[w + 4] = b
			idx[w + 5] = b + 1
			w += 6
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	m.custom_aabb = AABB(Vector3(-1e6, -1e4, -1e6), Vector3(2e6, 2e4, 2e6))   # место считает шейдер
	return m



func _init() -> void:
	if ocean == null:
		ocean = TerraOcean.current()  # WT10: созданный вне моря (тесты, игра) - море сцены

func _ready() -> void:
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_mat.render_priority = OceanSurface.PRIORITY + 1      # после моря (край прозрачен), до брызг
	material_override = _mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visible = false


func _process(_delta: float) -> void:
	if ocean == null:
		return
	var c := ocean.crest_curl()
	if not (ocean.rogue_active and ocean.rogue_curl_on and c.get("ok", false)):
		visible = false
		return
	var lam := TAU / maxf(ocean.rogue_k, 1e-5)
	if _built_for != ocean.rogue_t0:
		_built_for = ocean.rogue_t0
		mesh = build_mesh(lam, ocean.rogue_sigma_c, c["K"])
		sections = mesh.surface_get_array_len(0) / int(c["K"])
	var rg: Array = ocean.shader_rogue()
	var rc: Array = ocean.shader_rogue_curl()
	_mat.set_shader_parameter("rogue_a", rg[0])
	_mat.set_shader_parameter("rogue_b", rg[1])
	_mat.set_shader_parameter("rogue_c", rg[2])
	_mat.set_shader_parameter("rogue_d", rc[0])
	_mat.set_shader_parameter("rogue_e", rc[1])
	_mat.set_shader_parameter("lip_k", float(c["K"]))
	_mat.set_shader_parameter("ocean_time", ocean.render_time())
	_mat.set_shader_parameter("sea_level", ocean.sea_level)
	ocean.apply_light(_mat)
	# цвет - той же воды, что и море (пресет): постоянный бирюзовый был зелёной заплатой на синей воде (кадр ПК 02.01)
	var look := ocean.water_look()
	_mat.set_shader_parameter("water_col", look["deep"])
	_mat.set_shader_parameter("sss_col", WaterOptics.to_srgb(WaterOptics.transmit(look, WaterOptics.D_MAX)))     # как склон моря под гребнем
	_mat.set_shader_parameter("foam_col", look["foam"])
	var waves: bool = ocean.fft_active() and ocean.fft.deriv_texture != null
	_mat.set_shader_parameter("wave_tile", Vector4(OceanFFT.TILE[2], OceanFFT.TILE[3], 1.0 if waves else 0.0, 0.0))
	if waves:
		_mat.set_shader_parameter("wave_tex", ocean.fft.deriv_texture)
	var ft := OceanSurface.foam_texture()
	if ft != null:
		_mat.set_shader_parameter("foam_tex", ft)
	_mat.set_shader_parameter("disp_on", waves and ocean.fft.disp_texture != null)
	if waves and ocean.fft.disp_texture != null:
		_mat.set_shader_parameter("disp_tex", ocean.fft.disp_texture)
		_mat.set_shader_parameter("disp_tile", Vector3(OceanFFT.TILE[0], OceanFFT.TILE[1], OceanFFT.TILE[2]))
	if c.has("tex"):
		_mat.set_shader_parameter("curl_tex", c["tex"])
	if c.has("lip_tex"):
		_mat.set_shader_parameter("lip_tex", c["lip_tex"])
	visible = true
