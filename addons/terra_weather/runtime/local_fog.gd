class_name TerraLocalFog
extends FogVolume
## LF (05.11): местный туман в объёмном тумане Godot - FogVolume вокруг камеры (shaders/local_fog.gdshader): туман по
## рельефу (низины гуще), над водой (парение - гуще у самой воды), лесная дымка под пологом (лучи солнца сквозь
## кроны) и отражённый свет земли. Карта поля (высота земли, уровень воды, высота над сглаженным рельефом, цвет
## земли) - FIELD_N x FIELD_N на SIZE м вокруг камеры, собирается по кускам в кадрах (SAMPLES_PER_FRAME) и
## пересобирается, когда камера ушла на REBUILD_MOVE м. Силы задаёт погода (TerraWeather._push_local_fog); без
## погоды - свойства напрямую. Земля - TerraTerrain (мир + начало координат) или height_fn (тесты), вода -
## TerraWater.query (море, озёра, реки).
## Объёмный туман Godot виден до volumetric_fog_length окружения (стенд 400 м) - дальний туман по-прежнему глубинный.

const FIELD_N := 96
const SIZE := 1200.0
const REBUILD_MOVE := 250.0
const SAMPLES_PER_FRAME := 768
const BLUR_R := 10                     ## текселей: сглаженный рельеф (~125 м) - низины и бугры
const LAB_PATH := "res://addons/terra/core/terra_plant_lab.gd"

var valley := 0.0                      ## 1/м у земли: туман по рельефу
var valley_h := 40.0
var steam := 0.0                       ## 1/м у воды: парение
var steam_h := 5.0
var haze := 0.0                        ## 1/м под пологом (x покрытие кронами)
var haze_h := 22.0                     ## без карты полога FL1 - высота слоя (с картой - верх крон)
var cov_floor := 0.0                   ## отладка: покрытие кронами не меньше (forest_bench hazeopen)
var haze_albedo := 1.0                 ## GR2: доля рассеяния света в дымке (0 - солнце в дымке рисует ForestRaysEffect)
var bounce := Vector3.ZERO             ## отражённый свет земли: цвет солнца x сила x доля
var multi := Vector3.ZERO              ## многократное рассеяние в густом тумане: свет неба x доля
var wind := Vector2.ZERO               ## м/с: снос клочьев
var terrain: Node = null               ## TerraTerrain
var height_fn := Callable()            ## (x, z сцены) -> высота земли; приоритетнее terrain
var camera: Camera3D = null            ## null - камера вьюпорта
var field_ready := false
var field_rect := Vector4.ZERO         ## угол x, z, сторона, есть

var _mat: ShaderMaterial
var _field_tex: ImageTexture
var _alb_tex: ImageTexture
var _build_c := Vector2(INF, INF)
var _build_i := -1
var _h := PackedFloat32Array()
var _w := PackedFloat32Array()
var _drift := Vector3.ZERO
var _lab: Script = null
var _fh := PackedFloat32Array()        ## карта последней сборки: земля, вода (для scatter_at)
var _fw := PackedFloat32Array()
var _can_img: Image = null             ## полог на ЦП (раз в 2 с) - для scatter_at
var _can_rect := Vector4.ZERO
var _can_t := -1.0e9
var _can_wait := false                   ## чтение полога с GPU в пути (асинхронно)
var _can_req_rect := Vector4.ZERO
var _can_wh := Vector2i.ZERO
var _dy := 0.0                           ## сдвиг высот карты поля по лучу у камеры (GR1b)
var _yr := Vector2.ZERO                  ## низ / верх земли и воды последней сборки (отчёт)


func _ready() -> void:
	shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
	size = Vector3(SIZE, 200.0, SIZE)
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://addons/terra_weather/shaders/local_fog.gdshader")
	var nz := FastNoiseLite.new()
	nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	nz.frequency = 0.06
	nz.fractal_octaves = 3
	var n3 := NoiseTexture3D.new()
	n3.width = 64
	n3.height = 32
	n3.depth = 64
	n3.seamless = true
	n3.noise = nz
	_mat.set_shader_parameter("noise3", n3)
	material = _mat
	if ResourceLoader.exists(LAB_PATH):
		_lab = load(LAB_PATH)
	_apply()


func _cam() -> Camera3D:
	if camera != null and is_instance_valid(camera):
		return camera
	return get_viewport().get_camera_3d() if is_inside_tree() else null


## Нужна ли сила (есть что рисовать) - иначе карту не собираем и объём прячем.
func active() -> bool:
	return valley > 1e-5 or steam > 1e-5 or haze > 1e-5


func _process(delta: float) -> void:
	_drift += Vector3(wind.x, 0.15, wind.y) * delta
	var cam := _cam()
	if cam == null:
		return
	var c := Vector2(cam.global_position.x, cam.global_position.z)
	if active():
		if _build_i < 0 and (not field_ready or c.distance_to(Vector2(field_rect.x, field_rect.y) + Vector2(SIZE, SIZE) * 0.5) > REBUILD_MOVE):
			_begin_build(c)
		if _build_i >= 0:
			_build_step(SAMPLES_PER_FRAME)
	_apply()


func _ground(x: float, z: float) -> float:
	if height_fn.is_valid():
		return float(height_fn.call(x, z))
	var t := terrain
	if t != null and is_instance_valid(t) and "world" in t and t.world != null:
		var tt := t as Node3D
		var lp := tt.global_transform.affine_inverse() * Vector3(x, 0.0, z)
		var o := Vector3.ZERO
		if "origin" in t and t.origin != null:
			o = Vector3(t.origin.origin_x, t.origin.origin_y, t.origin.origin_z)
		var h: float = t.world.height_at(lp.x + o.x, lp.z + o.z, 3, -1, true)
		if not is_nan(h):
			return (tt.global_transform * Vector3(lp.x, h - o.y, lp.z)).y
	return 0.0


## Высота земли под точкой сцены лучом сверху (точно, как камера стоит) - для сверки карты поля; NAN - нет.
func _ground_ray(x: float, z: float) -> float:
	var t := terrain
	if height_fn.is_valid() or t == null or not is_instance_valid(t) or not t.has_method("raycast_local"):
		return NAN
	var tt := t as Node3D
	var lp := tt.global_transform.affine_inverse() * Vector3(x, 0.0, z)
	var hit = t.raycast_local(Vector3(lp.x, 9000.0, lp.z), Vector3.DOWN, 30000.0)
	if hit == null:
		return NAN
	return (tt.global_transform * (hit as Vector3)).y


func _begin_build(c: Vector2) -> void:
	_build_c = c
	_build_i = 0
	# GR1b (прогон ПК 07.11 11:59: коробка тумана -4008..62 м при земле 183 м - карта поля мимо земли, дымка и туман
	# по рельефу не рисовались): сдвиг высот по лучу у камеры
	_dy = 0.0
	var gr := _ground_ray(c.x, c.y)
	if not is_nan(gr):
		_dy = gr - _ground(c.x, c.y)
	_h.resize(FIELD_N * FIELD_N)
	_w.resize(FIELD_N * FIELD_N)


func _build_step(count: int) -> void:
	var n := FIELD_N * FIELD_N
	var px := SIZE / FIELD_N
	var x0 := _build_c.x - SIZE * 0.5
	var z0 := _build_c.y - SIZE * 0.5
	var stop := mini(_build_i + count, n)
	for k in range(_build_i, stop):
		var x := x0 + (k % FIELD_N + 0.5) * px
		var z := z0 + (k / FIELD_N + 0.5) * px
		var g := _ground(x, z) + _dy
		var wl := -1.0e4
		var q: Dictionary = TerraWater.query(Vector3(x, g, z))
		if str(q.get("kind", "none")) != "none" and float(q.get("level", -INF)) > -1.0e3:
			wl = float(q["level"])
			# дно - только там, где вода выше земли (суша рядом с морем - своя высота)
			if float(q.get("depth", 0.0)) > 0.0 and wl > g - 0.5:
				g = minf(g, wl - minf(float(q["depth"]), 200.0))
		_h[k] = g
		_w[k] = wl
	_build_i = stop
	if _build_i >= n:
		_finish_build()


func _finish_build() -> void:
	var n := FIELD_N
	var bl := _blur(_h, n, BLUR_R)
	var img := Image.create(n, n, false, Image.FORMAT_RGBAF)
	var alb := Image.create(n, n, false, Image.FORMAT_RGB8)
	var ymin := INF
	var ymax := -INF
	for j in n:
		for i in n:
			var k := j * n + i
			var g := _h[k]
			var wl := _w[k]
			img.set_pixel(i, j, Color(g, wl, g - bl[k], 1.0))
			ymin = minf(ymin, minf(g, wl if wl > -1.0e3 else g))
			ymax = maxf(ymax, maxf(g, wl))
			alb.set_pixel(i, j, ground_albedo(g, wl))
	_yr = Vector2(ymin, ymax)
	_fh = _h.duplicate()
	_fw = _w.duplicate()
	_field_tex = ImageTexture.create_from_image(img)
	_alb_tex = ImageTexture.create_from_image(alb)
	field_rect = Vector4(_build_c.x - SIZE * 0.5, _build_c.y - SIZE * 0.5, SIZE, 1.0)
	field_ready = true
	_build_i = -1
	var top := ymax + maxf(maxf(valley_h * 4.0, haze_h * 2.0), 60.0)
	size = Vector3(SIZE, maxf(top - ymin + 10.0, 20.0), SIZE)
	global_position = Vector3(_build_c.x, (ymin - 5.0 + top) * 0.5, _build_c.y)
	_mat.set_shader_parameter("field", _field_tex)
	_mat.set_shader_parameter("albedo_tex", _alb_tex)


## Цвет земли для отражённого света (грубо): вода - тёмная, у воды - песок, иначе луг (лес - в шейдере по пологу).
static func ground_albedo(g: float, wl: float) -> Color:
	if wl > -1.0e3 and wl > g:
		return Color(0.06, 0.09, 0.1)
	if wl > -1.0e3 and g - wl < 2.0:
		return Color(0.45, 0.4, 0.3)
	return Color(0.2, 0.24, 0.12)


## Квадратное сглаживание n x n по r текселей (два прохода).
static func _blur(src: PackedFloat32Array, n: int, r: int) -> PackedFloat32Array:
	var a := PackedFloat32Array()
	a.resize(n * n)
	for j in n:
		for i in n:
			var s := 0.0
			var c := 0
			for d in range(-r, r + 1):
				var ii := clampi(i + d, 0, n - 1)
				s += src[j * n + ii]
				c += 1
			a[j * n + i] = s / c
	var b := PackedFloat32Array()
	b.resize(n * n)
	for j in n:
		for i in n:
			var s := 0.0
			var c := 0
			for d in range(-r, r + 1):
				var jj := clampi(j + d, 0, n - 1)
				s += a[jj * n + i]
				c += 1
			b[j * n + i] = s / c
	return b


## Плотность местного тумана в точке p сцены, 1/м (без шума) - для лучей солнца стенда (LightShaftsEffect.scatter):
## низина, парение у воды, дымка под пологом.
## with_haze = false - без лесной дымки (её солнце рисуют лучи леса ForestRaysEffect - GR3, без двойного счёта).
func scatter_at(p: Vector3, with_haze := true) -> float:
	if not field_ready or not active() or _fh.is_empty():
		return 0.0
	var u := (Vector2(p.x, p.z) - Vector2(field_rect.x, field_rect.y)) / field_rect.z
	if u.x <= 0.0 or u.y <= 0.0 or u.x >= 1.0 or u.y >= 1.0:
		return 0.0
	var i := clampi(int(u.x * FIELD_N), 0, FIELD_N - 1)
	var j := clampi(int(u.y * FIELD_N), 0, FIELD_N - 1)
	var g := _fh[j * FIELD_N + i]
	var wl := _fw[j * FIELD_N + i]
	var hag := maxf(p.y - g, 0.0)
	var d := valley * 0.6 * exp(-hag / maxf(valley_h, 1.0))
	if wl > -1000.0:
		d += steam * exp(-maxf(p.y - wl, 0.0) / maxf(steam_h, 0.5))
	var cov := _cov(p.x, p.z) if with_haze else 0.0
	if hag < haze_h * 1.4:
		d += haze * cov
	return d


## Покрытие кронами (0..1) по карте флоры на ЦП (читается раз в 2 с, асинхронно); 0 - нет карты.
func _cov(x: float, z: float) -> float:
	var now := Time.get_ticks_msec() * 0.001
	if now - _can_t > 2.0 and _lab != null:
		_can_t = now
		var ct = _lab.get("_herb_canopy")
		var r = _lab.get("_herb_canopy_rect")
		# 06.11 (лог ПК): полог - текстура GPU (Texture2DRD карты флоры) без CAN_COPY_FROM; get_image() был синхронным
		# чтением раз в 2 с с ошибкой. Теперь - асинхронно (если текстуру можно читать), картинка CPU - как есть.
		if ct is Texture2DRD:
			_request_canopy(ct as Texture2DRD, r if r is Vector4 else Vector4.ZERO)
		else:
			_can_img = (ct as Texture2D).get_image() if ct is Texture2D else null
			_can_rect = r if r is Vector4 else Vector4.ZERO
	if _can_img != null and _can_rect.w > 0.5:
		var cu := (Vector2(x, z) - Vector2(_can_rect.x, _can_rect.y)) / _can_rect.z
		if cu.x > 0.0 and cu.y > 0.0 and cu.x < 1.0 and cu.y < 1.0:
			return _can_img.get_pixel(clampi(int(cu.x * _can_img.get_width()), 0, _can_img.get_width() - 1),
				clampi(int(cu.y * _can_img.get_height()), 0, _can_img.get_height() - 1)).a
	return 0.0


## Покрытие кронами вокруг точки сцены (среднее по кресту радиуса r, м) - вес «лес» цветокоррекции (TerraGrading).
func cover_at(x: float, z: float, r := 20.0) -> float:
	var s := _cov(x, z)
	for o in [Vector2(r, 0.0), Vector2(-r, 0.0), Vector2(0.0, r), Vector2(0.0, -r)]:
		s += _cov(x + o.x, z + o.y)
	return s / 5.0


## Высота точки сцены над землёй по карте поля (NAN - нет поля / вне).
func height_above_ground(p: Vector3) -> float:
	if not field_ready or _fh.is_empty():
		return NAN
	var u := (Vector2(p.x, p.z) - Vector2(field_rect.x, field_rect.y)) / field_rect.z
	if u.x <= 0.0 or u.y <= 0.0 or u.x >= 1.0 or u.y >= 1.0:
		return NAN
	return p.y - _fh[clampi(int(u.y * FIELD_N), 0, FIELD_N - 1) * FIELD_N + clampi(int(u.x * FIELD_N), 0, FIELD_N - 1)]


## Состояние для отчётов стендов: виден ли объём, карта поля, источник покрытия дымки.
func diag() -> String:
	# покрытие - карта полога FL1 (глобальные униформы; из GDScript их не прочесть вне редактора), иначе карта флоры
	var src := "FL1 / карта флоры %s" % str(_mat.get_shader_parameter("canopy_rect") if _mat else null)
	var cam := _cam()
	var gc := "-"
	if cam != null and not _fh.is_empty():
		var u := (Vector2(cam.global_position.x, cam.global_position.z) - Vector2(field_rect.x, field_rect.y)) / field_rect.z
		var i := clampi(int(u.x * FIELD_N), 0, FIELD_N - 1)
		var j := clampi(int(u.y * FIELD_N), 0, FIELD_N - 1)
		gc = "%.1f (камера %.1f)" % [_fh[j * FIELD_N + i], cam.global_position.y]
	return "объём %s, поле %s, земля %.0f..%.0f м, сдвиг %.1f м, под камерой %s, коробка %.0f..%.0f м, покрытие: %s%s" % [
		"виден" if visible else "скрыт", "есть" if field_ready else "нет", _yr.x, _yr.y, _dy, gc,
		global_position.y - size.y * 0.5, global_position.y + size.y * 0.5, src, ", не меньше %.2f" % cov_floor if cov_floor > 0.0 else ""]


func _request_canopy(t: Texture2DRD, rect: Vector4) -> void:
	if _can_wait:
		return
	var rd := RenderingServer.get_rendering_device()
	var rid := t.texture_rd_rid
	if rd == null or not rid.is_valid() or not rd.texture_is_valid(rid):
		_can_img = null
		return
	var f := rd.texture_get_format(rid)
	if (f.usage_bits & RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT) == 0 or f.format != RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM:
		_can_img = null
		return
	_can_wait = true
	_can_req_rect = rect
	_can_wh = Vector2i(f.width, f.height)
	rd.texture_get_data_async(rid, 0, _on_canopy)


func _on_canopy(data: PackedByteArray) -> void:
	_can_wait = false
	if data.size() < _can_wh.x * _can_wh.y * 4:
		return
	if data.size() > _can_wh.x * _can_wh.y * 4:
		data = data.slice(0, _can_wh.x * _can_wh.y * 4)
	_can_img = Image.create_from_data(_can_wh.x, _can_wh.y, false, Image.FORMAT_RGBA8, data)
	_can_rect = _can_req_rect


func _apply() -> void:
	if _mat == null:
		return
	visible = active() and field_ready
	_mat.set_shader_parameter("rect", field_rect if field_ready else Vector4.ZERO)
	_mat.set_shader_parameter("valley", valley)
	_mat.set_shader_parameter("valley_h", valley_h)
	_mat.set_shader_parameter("steam", steam)
	_mat.set_shader_parameter("steam_h", steam_h)
	_mat.set_shader_parameter("haze", haze)
	_mat.set_shader_parameter("haze_h", haze_h)
	_mat.set_shader_parameter("cov_floor", cov_floor)
	_mat.set_shader_parameter("haze_albedo", haze_albedo)
	_mat.set_shader_parameter("drift", _drift)
	_mat.set_shader_parameter("bounce", bounce)
	_mat.set_shader_parameter("multi", multi)
	var ct: Texture2D = null
	var cr := Vector4.ZERO
	if _lab != null:
		ct = _lab.get("_herb_canopy")
		var r = _lab.get("_herb_canopy_rect")
		if r is Vector4:
			cr = r
	_mat.set_shader_parameter("canopy_tex", ct)
	_mat.set_shader_parameter("canopy_rect", cr if ct != null else Vector4.ZERO)
