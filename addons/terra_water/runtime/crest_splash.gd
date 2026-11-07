@tool
class_name CrestSplash
extends MultiMeshInstance3D
## W14 (2.5D): падение языка и всплеск волны-убийцы - частицы записи 2D MPM (tools/ocean/bake_crest_splash.py ->
## data/ocean/crest_splash.bin), продолжение языка W13: сетка моря тонкий лист языка не держит, поэтому язык W13
## тает к концу своей записи, а дальше летят частицы. Сечение повторено срезами вдоль гребня (шаг lambda/60,
## в каждом - своя выборка частиц записи, разброс вдоль и поперёк), время среза - как у языка W13 (начало на линии
## центра + |поперёк| / скорость обрушения). Правка 30.10: капли мельче и гуще (λ/260, срез λ/60 по 96), вытянуты
## по скорости, мягкие, со светом неба и солнца - были крупные белые шары. Положение считает шейдер (shaders/crest_splash.gdshader) - тот же
## гребень пакета, что у воды; узел только раздаёт параметры и раскладывает срезы при новой волне.
## Не полный 3D MPM плана (W14: ~70 МБ на событие): по фронту вода не течёт - первое приближение для длинного
## фронта волны-убийцы. Физика брызг не видит.
## Terra (WT10, перенос Mariner scripts/ocean/crest_splash.gd): служебный ребёнок TerraOcean; судна нет - зона
## передачи в жидкость MPM (ship_zone, CrestImpact) - крючок WATER_SHIP, частицы рисуются везде.

const PER_SLICE := 96                  ## частиц записи в срезе
const MAX_INSTANCES := 40000
const SHADER := preload("res://addons/terra_water/shaders/crest_splash.gdshader")

static var _rec: Dictionary = {}

var ocean: TerraOcean
var ship: Node3D = null                      ## W15: у судна частицы не рисуются - там вода в жидкости MPM (CrestImpact)
var _mat: ShaderMaterial
var _built_for := -1.0                 ## rogue_t0 волны, под которую разложены срезы
var slices := 0


## Запись: N частиц x F кадров (x / lambda от гребня, (y - уровень) / lambda, видимость). Пусто - нет файла.
static func record() -> Dictionary:
	if not _rec.is_empty():
		return _rec
	var f := FileAccess.open("res://addons/terra_water/data/ocean/crest_splash.bin", FileAccess.READ)
	if f == null or f.get_buffer(4).get_string_from_ascii() != "SPLS":
		_rec = {"ok": false}
		return _rec
	var n := f.get_32()
	var fr := f.get_32()
	var hdr := f.get_buffer(12).to_float32_array()
	var data := f.get_buffer(n * fr * 16)
	_rec = {"ok": data.size() == n * fr * 16, "N": n, "F": fr, "lam": hdr[0], "t0": hdr[1], "frame_dt": hdr[2], "data": data}
	if _rec["ok"] and DisplayServer.get_name() != "headless":
		_rec["tex"] = ImageTexture.create_from_image(Image.create_from_data(n, fr, false, Image.FORMAT_RGBAF, data))
	return _rec


## Частица i записи на время записи t_rec: (x / lambda, y / lambda, видимость) - как выборка шейдера.
static func sample(i: int, t_rec: float) -> Vector3:
	var r := record()
	if not r.get("ok", false):
		return Vector3.ZERO
	var n: int = r["N"]
	var fr: int = r["F"]
	var fpos: float = (t_rec - float(r["t0"])) / float(r["frame_dt"])
	if fpos < 0.0 or fpos > fr - 1:
		return Vector3.ZERO
	var j0 := clampi(floori(fpos), 0, fr - 1)
	var j1 := mini(j0 + 1, fr - 1)
	var k := fpos - j0
	var d: PackedByteArray = r["data"]
	var out := Vector3.ZERO
	for ch in 3:
		out[ch] = lerpf(d.decode_float((j0 * n + i) * 16 + ch * 4), d.decode_float((j1 * n + i) * 16 + ch * 4), k)
	return out


## Срезы вдоль гребня под текущую волну: (частица, поперёк от линии центра, сдвиг вдоль, размер) на экземпляр.
## Поперёк - до 0.9 ширины фронта в обе стороны (дальше язык W13 почти не виден), шаг lambda/40.
static func layout(lam: float, sigma_c: float, n_rec: int, seed := 1) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var step := maxf(lam / 60.0, 0.5)
	var half := 0.9 * sigma_c
	var ns := mini(int(2.0 * half / step) + 1, MAX_INSTANCES / PER_SLICE)
	step = 2.0 * half / maxf(ns - 1, 1)
	var out := PackedFloat32Array()
	out.resize(ns * PER_SLICE * 4)
	var stride := maxi(n_rec / PER_SLICE, 1)
	var w := 0
	for s in ns:
		var sc := -half + s * step
		var off := rng.randi_range(0, stride - 1)
		for j in PER_SLICE:
			out[w] = float((off + j * stride) % n_rec)
			out[w + 1] = sc + rng.randf_range(-0.5, 0.5) * step
			out[w + 2] = rng.randf_range(-1.0, 1.0) * lam / 200.0
			out[w + 3] = rng.randf_range(0.6, 1.4)
			w += 4
	return out


## Место и видимость экземпляра cu (частица, поперёк, вдоль, размер) на время игры t - та же математика, что
## вершинный шейдер (для тестов и отладки). w - видимость (0 - скрыт).
static func world_pos(cu: Vector4, t: float) -> Vector4:
	var ocean := TerraOcean.current()
	if ocean == null:
		return Vector4.ZERO
	var r := record()
	if not r.get("ok", false) or not ocean.rogue_active or not ocean.rogue_curl_on:
		return Vector4(0, 0, 0, 0)
	var rc: Array = ocean.shader_rogue_curl()
	var d: Vector4 = rc[0]
	var e: Vector4 = rc[1]
	var dir := ocean.rogue_dir
	var tg := t - d.x - absf(cu.y) / maxf(d.z, 0.1)
	var t_rec := tg * d.y
	var fpos := (t_rec - float(r["t0"])) / float(r["frame_dt"])
	if d.w <= 0.0 or fpos < 0.0 or fpos > float(r["F"]) - 1.0:
		return Vector4(0, 0, 0, 0)
	var s := sample(int(cu.x), t_rec)
	var lam := e.x
	var s_crest := (PI * 0.5 + TAU * e.w + ocean.rogue_omega * t - ocean.rogue_phase) / ocean.rogue_k
	var perp := Vector2(-dir.y, dir.x)
	var c := ocean.rogue_center(t)
	var xz := dir * (s_crest + s.x * lam + cu.z) + perp * (c.dot(perp) + cu.y)
	var a := s.z * d.w * exp(-0.5 * cu.y * cu.y / (ocean.rogue_sigma_c * ocean.rogue_sigma_c * 0.36))
	a *= 1.0 - smoothstep(float(r["F"]) - 4.0, float(r["F"]) - 1.0, fpos)
	return Vector4(xz.x, ocean.sea_level + s.y * lam * d.w, xz.y, a)


## W15: зона передачи в жидкость у судна (оси судна): полуширина, полудлина, верх, вкл - как CrestImpact.
static func ship_zone() -> Vector4:
	return Vector4.ZERO      # Terra: судна нет (WATER_SHIP)



func _init() -> void:
	if ocean == null:
		ocean = TerraOcean.current()  # WT10: созданный вне моря (тесты, игра) - море сцены

func _ready() -> void:
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var q := QuadMesh.new()
	q.size = Vector2(2.0, 2.0)
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = q
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	material_override = _mat
	custom_aabb = AABB(Vector3(-1e6, -1e4, -1e6), Vector3(2e6, 2e4, 2e6))   # место считает шейдер
	visible = false


func _process(_delta: float) -> void:
	if ocean == null:
		return
	var on := ocean.rogue_active and ocean.rogue_curl_on
	var r := record()
	if not on or not r.get("ok", false):
		visible = false
		return
	var lam := TAU / maxf(ocean.rogue_k, 1e-5)
	if _built_for != ocean.rogue_t0:
		_built_for = ocean.rogue_t0
		_build(lam, r)
	var rg: Array = ocean.shader_rogue()
	var rc: Array = ocean.shader_rogue_curl()
	_mat.set_shader_parameter("rogue_a", rg[0])
	_mat.set_shader_parameter("rogue_b", rg[1])
	_mat.set_shader_parameter("rogue_c", rg[2])
	_mat.set_shader_parameter("rogue_d", rc[0])
	_mat.set_shader_parameter("rogue_e", rc[1])
	_mat.set_shader_parameter("ocean_time", ocean.render_time())
	_mat.set_shader_parameter("sea_level", ocean.sea_level)
	ocean.apply_light(_mat)
	if r.has("tex"):
		_mat.set_shader_parameter("splash_tex", r["tex"])
	_mat.set_shader_parameter("splash_p", Vector4(r["t0"], r["frame_dt"], r["F"], r["N"]))
	_mat.set_shader_parameter("ship_zone", ship_zone() if ship and is_instance_valid(ship) else Vector4.ZERO)
	visible = true


func _build(lam: float, r: Dictionary) -> void:
	var cd := layout(lam, ocean.rogue_sigma_c, r["N"], int(ocean.rogue_t0 * 1000.0) + 1)
	var count := cd.size() / 4
	slices = count / PER_SLICE
	multimesh.instance_count = count
	var buf := PackedFloat32Array()
	buf.resize(count * 16)
	for i in count:
		var b := i * 16
		buf[b] = 1.0
		buf[b + 5] = 1.0
		buf[b + 10] = 1.0
		buf[b + 12] = cd[i * 4]
		buf[b + 13] = cd[i * 4 + 1]
		buf[b + 14] = cd[i * 4 + 2]
		buf[b + 15] = cd[i * 4 + 3]
	multimesh.buffer = buf
