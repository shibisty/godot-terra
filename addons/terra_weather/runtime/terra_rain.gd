class_name TerraRain
extends Node3D
## 20.11: дождь у камеры (refs_backlog R3.1–R3.4, wet_snow_plan D2, D3, D5).
## * Капли — GPU-частицы в объёме radius × height над камерой: скорость падения по силе дождя (крупнее капли — быстрее,
##   5–8 м/с) плюс ветер с порывами; рисуются штрихами вдоль скорости (terra_rain_streak.gdshader), освещаются.
## * Укрытие — карта высот сверху вокруг камеры (GPUParticlesCollisionHeightField3D): под крышей, навесом, скалой капли
##   не идут — останавливаются на верхней поверхности.
## * Удар — на столкновении брызги с отскоком (вторичный излучатель, terra_rain_splash.gdshader), гаснут за ~0.4 с —
##   по поверхности: грунт впитывает (брызг нет), лужа и вода — да (круги рисуют их шейдеры), твёрдое (крыша, скала) —
##   шире и быстрее. Поверхность — карта участка от луж (puddles): высота грунта и где лужа.
## * Пелена вдали — два цилиндра вокруг камеры со штрихами (terra_rain_curtain.gdshader): даль, куда частицы не
##   достают. Видимость в дождь хуже — туман погоды (TerraWeather.rain_fx_level).
## * Стоки с кромок — узлы TerraRainEdge (группа EDGE_GROUP): этот узел раздаёт им дождь, ветер и брызги.
## Источники: rain (0..1) — из terrain.rain_rate, если задан terrain; ветер — из погоды (state: wind, gust, wind_dir —
## откуда, °), если задан weather, иначе wind_override.

const EDGE_GROUP := &"terra_rain_edge"
const STREAK := preload("res://addons/terra_weather/shaders/terra_rain_streak.gdshader")
const SPLASH := preload("res://addons/terra_weather/shaders/terra_rain_splash.gdshader")
const CURTAIN := preload("res://addons/terra_weather/shaders/terra_rain_curtain.gdshader")

@export_range(0.0, 1.0, 0.01) var rain := 0.0
@export var terrain: Node                  ## откуда брать rain_rate (TerraTerrain)
@export var weather: Node                  ## откуда брать ветер (TerraWeather); ему же — сила дождя для тумана
@export var puddles: Node                  ## лужи (TerraPuddles): карта поверхности для брызг
@export var wind_override := Vector4(-1, 0, 0, 0)   ## x ≥ 0: ветер вручную — x м/с, y — откуда, °, z — порывы до, м/с
@export var radius := 14.0                 ## полуширина объёма капель вокруг камеры, м
@export var height := 16.0                 ## высота объёма капель, м
@export var max_drops := 70000
@export var splashes := true
@export var exposure := 0.045              ## «выдержка» глаза: длина штриха = скорость × выдержка, с

var wind := Vector3.ZERO                   ## текущий ветер у земли (куда дует, м/с, с порывом)
var _streaks: GPUParticles3D
var _splash: GPUParticles3D
var _shelter: GPUParticlesCollisionHeightField3D
var _pm: ParticleProcessMaterial
var _streak_mat: ShaderMaterial
var _t := 0.0
var _splash_mat: ShaderMaterial
var _curtains: Array = []                  ## [MeshInstance3D, ShaderMaterial]
var _surf_grid: Object = null              ## сетка луж, по которой собрана карта
var _surf_tex: ImageTexture
var _gust_noise := FastNoiseLite.new()


func _ready() -> void:
	_gust_noise.frequency = 0.35
	_gust_noise.seed = 7
	_build()


func _build() -> void:
	# укрытие: высоты сверху вокруг камеры
	_shelter = GPUParticlesCollisionHeightField3D.new()
	_shelter.name = "Shelter"
	_shelter.size = Vector3(radius * 2.0 + 24.0, 120.0, radius * 2.0 + 24.0)
	_shelter.resolution = GPUParticlesCollisionHeightField3D.RESOLUTION_512
	_shelter.follow_camera_enabled = true
	_shelter.update_mode = GPUParticlesCollisionHeightField3D.UPDATE_MODE_ALWAYS     # навес, поставленный при стоящей камере, тоже (20.11: под ним шёл дождь)
	add_child(_shelter)

	# брызги удара
	_splash = GPUParticles3D.new()
	_splash.name = "Splash"
	_splash.amount = 12000
	_splash.lifetime = 0.45
	_splash.local_coords = false
	_splash.top_level = true
	_splash.visibility_aabb = AABB(Vector3(-60, -40, -60), Vector3(120, 80, 120))
	_splash_mat = ShaderMaterial.new()
	_splash_mat.shader = SPLASH
	_splash.process_material = _splash_mat
	_splash.draw_pass_1 = _quad(0.003, 0.03, Color(0.78, 0.81, 0.85, 0.5))
	add_child(_splash)

	# капли
	_streaks = GPUParticles3D.new()
	_streaks.name = "Drops"
	_streaks.amount = max_drops
	_streaks.lifetime = 3.0
	_streaks.local_coords = false
	_streaks.top_level = true
	_streaks.collision_base_size = 0.02
	_streaks.visibility_aabb = AABB(Vector3(-80, -60, -80), Vector3(160, 120, 160))
	_pm = ParticleProcessMaterial.new()
	_pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	_pm.emission_box_extents = Vector3(radius, height * 0.5, radius)
	_pm.direction = Vector3(0, -1, 0)
	_pm.spread = 2.0
	_pm.gravity = Vector3.ZERO
	_pm.scale_min = 0.45
	_pm.scale_max = 1.5
	# капли разные: прозрачность у каждой своя (COLOR.a в шейдере штриха) — от еле видной до заметной
	var gr := Gradient.new()
	gr.set_color(0, Color(1, 1, 1, 0.25))
	gr.set_color(1, Color(1, 1, 1, 1.0))
	var gt := GradientTexture1D.new()
	gt.gradient = gr
	_pm.color_initial_ramp = gt
	_pm.particle_flag_align_y = true
	_pm.collision_mode = ParticleProcessMaterial.COLLISION_HIDE_ON_CONTACT
	_streaks.process_material = _pm
	var q := _quad(0.0018, 0.35, Color(0.60, 0.64, 0.70, 0.26))
	q.material.set_shader_parameter("near_fade", 1.4)
	_streak_mat = q.material
	_streaks.draw_pass_1 = q
	add_child(_streaks)
	if splashes:
		_pm.sub_emitter_mode = ParticleProcessMaterial.SUB_EMITTER_AT_COLLISION
		_pm.sub_emitter_amount_at_collision = 3
		_streaks.sub_emitter = _streaks.get_path_to(_splash)
	_streaks.emitting = false

	# пелена вдали: ближе — гуще и крупнее, дальше — мельче
	for c in [[22.0, 0.20, 0.014, 0.45], [48.0, 0.16, 0.020, 0.35]]:
		var mi := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = c[0]
		cm.bottom_radius = c[0]
		cm.height = 60.0
		cm.cap_top = false
		cm.cap_bottom = false
		cm.radial_segments = 96
		cm.rings = 1
		mi.mesh = cm
		var mm := ShaderMaterial.new()
		mm.shader = CURTAIN
		mm.set_shader_parameter("radius", c[0])
		mm.set_shader_parameter("height", 60.0)
		mm.set_shader_parameter("spacing", c[1])
		mm.set_shader_parameter("streak_w", c[2])
		mm.set_shader_parameter("alpha_k", c[3])
		mi.material_override = mm
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.top_level = true
		mi.visible = false
		mi.extra_cull_margin = 16384.0
		add_child(mi)
		_curtains.append([mi, mm])


func _quad(w: float, l: float, c: Color) -> QuadMesh:
	var qm := QuadMesh.new()
	qm.size = Vector2(1, 1)
	var sm := ShaderMaterial.new()
	sm.shader = STREAK
	sm.set_shader_parameter("width", w)
	sm.set_shader_parameter("length_m", l)
	sm.set_shader_parameter("color", c)
	qm.material = sm
	return qm


## Брызги — для узлов стока.
func splash_node() -> GPUParticles3D:
	return _splash


## Сдвиг начала координат (TerraOrigin.shifted): капли в полёте — в мировых координатах, их проще перезапустить.
func on_origin_shift(_d: Vector3) -> void:
	for p in [_streaks, _splash]:
		if p != null:
			p.restart()
	for e in get_tree().get_nodes_in_group(EDGE_GROUP):
		if e.has_method("on_origin_shift"):
			e.on_origin_shift(_d)


func _process(dt: float) -> void:
	_t += dt
	if terrain != null and is_instance_valid(terrain) and "rain_rate" in terrain:
		rain = float(terrain.rain_rate)
	wind = _wind_now()
	var cam := get_viewport().get_camera_3d()
	if cam == null or _streaks == null:
		return
	var vt := lerpf(5.0, 8.0, rain)                    # скорость падения: в ливень капли крупнее
	var v := Vector3(wind.x, -vt, wind.z)
	var cp := cam.global_position
	# над камерой; капли сносит ветром — объём сдвинут навстречу ветру на снос за полпути
	var t_half := height * 0.5 / vt
	_streaks.global_position = cp + Vector3(0, height * 0.35, 0) - Vector3(wind.x, 0, wind.z) * t_half
	_streaks.global_basis = Basis.IDENTITY
	var lt := (height + 4.0) / vt
	if absf(lt - _streaks.lifetime) > 0.15 * _streaks.lifetime:       # смена времени жизни перезапускает частицы — редко
		_streaks.lifetime = lt
	_pm.direction = v.normalized()
	_pm.initial_velocity_min = v.length() * 0.92
	_pm.initial_velocity_max = v.length() * 1.08
	_streak_mat.set_shader_parameter("length_m", v.length() * exposure)
	_streaks.amount_ratio = clampf(rain, 0.0, 1.0)
	var on := rain > 0.005
	if _streaks.emitting != on:
		_streaks.emitting = on
	for cu in _curtains:
		var mi: MeshInstance3D = cu[0]
		var mm: ShaderMaterial = cu[1]
		mi.visible = on
		if on:
			mi.global_position = cp
			mm.set_shader_parameter("center", cp)
			mm.set_shader_parameter("wind", wind)
			mm.set_shader_parameter("fall", vt)
			mm.set_shader_parameter("amount", rain)
	if weather != null and is_instance_valid(weather) and "rain_fx_level" in weather:
		weather.rain_fx_level = rain
	_update_surface()
	for e in get_tree().get_nodes_in_group(EDGE_GROUP):
		if e.has_method("drive"):
			e.drive(rain, wind, _splash if splashes else null, dt)


func _wind_now() -> Vector3:
	var spd := 0.0
	var from := 0.0
	var gust := 0.0
	if wind_override.x >= 0.0:
		spd = wind_override.x
		from = wind_override.y
		gust = maxf(wind_override.z, spd)
	elif weather != null and is_instance_valid(weather) and "state" in weather:
		var s: Dictionary = weather.state
		spd = float(s.get("wind", 0.0))
		from = float(s.get("wind_dir", 0.0))
		gust = maxf(float(s.get("gust", spd)), spd)
	# порывы: от ветра до порыва по шуму времени
	var g := clampf(_gust_noise.get_noise_1d(_t) * 0.9 + 0.35, 0.0, 1.0)
	var sp := spd + (gust - spd) * g
	var to := deg_to_rad(from + 180.0)
	return Vector3(sin(to), 0.0, -cos(to)) * sp


## Карта поверхности для брызг: из сетки луж (оси рельефа) — R: высота грунта, G: 1 — лужа. Пересобирается, когда
## лужи пересчитали участок; сдвиг рельефа (плавающее начало) — каждый кадр.
func _update_surface() -> void:
	if _splash_mat == null:
		return
	var tn := terrain if terrain != null and is_instance_valid(terrain) else null
	var off := (tn as Node3D).global_position if tn is Node3D else Vector3.ZERO
	_splash_mat.set_shader_parameter("terra_off", off)
	if tn != null and "water_level" in tn:
		_splash_mat.set_shader_parameter("water_y", float(tn.water_level) + off.y)
	if tn != null and "wetness" in tn:
		_splash_mat.set_shader_parameter("ground_wet", float(tn.wetness))
	var pd := puddles if puddles != null and is_instance_valid(puddles) else null
	var g: Object = pd.grid if pd != null and "grid" in pd else null
	if g == null:
		_splash_mat.set_shader_parameter("have_map", false)
		_surf_grid = null
		return
	if g == _surf_grid:
		return
	_surf_grid = g
	var nx: int = g.nx
	var nz: int = g.nz
	var h: PackedFloat32Array = g.h
	var lv: PackedFloat32Array = pd.levels
	var data := PackedFloat32Array()
	data.resize(nx * nz * 2)
	for k in nx * nz:
		var gh: float = h[k]
		data[k * 2] = -100000.0 if is_nan(gh) else gh
		var wet := 0.0
		if lv.size() == nx * nz and not is_nan(lv[k]) and not is_nan(gh) and lv[k] > gh + 0.003:
			wet = 1.0
		data[k * 2 + 1] = wet
	var img := Image.create_from_data(nx, nz, false, Image.FORMAT_RGF, data.to_byte_array())
	if _surf_tex == null or _surf_tex.get_width() != nx or _surf_tex.get_height() != nz:
		_surf_tex = ImageTexture.create_from_image(img)
	else:
		_surf_tex.update(img)
	_splash_mat.set_shader_parameter("surf_map", _surf_tex)
	_splash_mat.set_shader_parameter("surf_rect", Vector4(g.x0, g.z0, (nx - 1) * g.step, (nz - 1) * g.step))
	_splash_mat.set_shader_parameter("have_map", true)
