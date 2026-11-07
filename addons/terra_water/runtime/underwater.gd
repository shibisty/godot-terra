@tool
class_name Underwater
extends Node
## Подводный вид (E2): включает UnderwaterEffect, когда камера у поверхности или под водой. Уровень воды у
## камеры - плоскость (высота + уклон) по выборке воды (те же волны, что физика). Под водой: воздушный туман
## выключен (у воды свой). Мутность - от шторма.
## Terra (WT9, перенос Mariner scripts/fx/underwater.gd): служебный ребёнок TerraOcean (море или служебный источник
## волн водоёмов). Над / под водой - по TerraWater.query у камеры (верхняя вода в точке: море, озеро, река, лужа),
## а не по общему уровню моря: у моря - волны TerraOcean.sample, у водоёма - его уровень (water_at) и рябь FFT с
## весами каскадов водоёма. Вид воды - пресет той воды, где камера (у моря - water_look моря, у водоёма - пресет
## водоёма), глубина места - из запроса. Эффект - в компоновщике камеры (если у неё свой) или окружения; в редакторе -
## выкл.
## Нет у Terra (крючки Mariner): тень корпуса судна, фонарик, пузыри, утонувший груз (ship_box = 0, spot_on = false).

signal deep_changed(deep: bool)

const DEEP := 6.0           ## м: глубже - «глубоко» (deep_changed; Mariner прячет верх судна)
const LENS_HALF := 0.3      ## м: полувысота «объектива» - на этой высоте кадр делится линией воды

var ocean: TerraOcean       ## источник волн, времени и света
var effect: UnderwaterEffect
var enabled := true
var under_frac := 0.0       ## доля кадра под водой (0..1)
var deep := false
var depth := 0.0            ## глубина камеры под поверхностью, м (< 0 - над водой)
var water := {}             ## TerraWater.query у камеры (последний кадр)
var under := false          ## весь кадр под водой
var _air_fog := true
var _air_vfog := false
var _was_under := false
var _env: Environment = null
var _cam: Camera3D = null
var _comp: Compositor = null
var _own_comp := false
var _recheck := 0



func _init() -> void:
	if ocean == null:
		ocean = TerraOcean.current()  # WT10: созданный вне моря (тесты, игра) - море сцены

func _ready() -> void:
	effect = UnderwaterEffect.new()


func _exit_tree() -> void:
	_restore_fog()
	_detach()


## Компоновщик окружения сцены (WorldEnvironment.compositor), null - нет.
func _env_compositor(cam: Camera3D) -> Compositor:
	if cam == null or not cam.is_inside_tree():
		return null
	for we in cam.get_tree().root.find_children("*", "WorldEnvironment", true, false):
		if (we as WorldEnvironment).compositor != null and (we as Node).is_inside_tree():
			return (we as WorldEnvironment).compositor
	return null


## Эффект - в компоновщик камеры, если он у неё есть; иначе - в компоновщик окружения (WorldEnvironment), иначе - свой
## у камеры. GR2 (07.11): свой компоновщик камеры ЗАМЕНЯЕТ компоновщик окружения целиком - в стенде с морем не шли
## GTAO, экранные лучи, размытие, экспозиция, пирамида Hi-Z (отбор деревьев) и лучи леса. Смена камеры - перенос.
func _attach(cam: Camera3D) -> void:
	if cam == _cam and _comp != null:
		if not _own_comp and cam.compositor == null:
			return
		if cam.compositor == _comp:
			# свой компоновщик камеры - пока нет окружения; раз в 2 с проверить, не появилось ли
			_recheck += 1
			if not _own_comp or _recheck % 120 != 0 or _env_compositor(cam) == null:
				return
	_detach()
	_cam = cam
	if cam.compositor != null:
		_comp = cam.compositor
		_own_comp = false
	else:
		var ec := _env_compositor(cam)
		if ec != null:
			_comp = ec
			_own_comp = false
		else:
			cam.compositor = Compositor.new()
			_comp = cam.compositor
			_own_comp = true
	var arr := _comp.compositor_effects
	if not arr.has(effect):
		arr.append(effect)
		_comp.compositor_effects = arr


func _detach() -> void:
	if _comp != null:
		var arr := _comp.compositor_effects
		if arr.has(effect):
			arr.erase(effect)
			_comp.compositor_effects = arr
		if _own_comp and _cam != null and is_instance_valid(_cam) and _cam.compositor == _comp and arr.is_empty():
			_cam.compositor = null
	_comp = null
	_cam = null
	_own_comp = false


## Высота воды (м) в точке (x, z) сцены для найденной у камеры воды q: море - волны, водоём - его уровень.
func _water_h(q: Dictionary, x: float, z: float) -> float:
	var b = q["body"]
	if b is TerraOcean:
		return (b as TerraOcean).get_height(x, z)
	if b != null and is_instance_valid(b) and b.has_method("water_at"):
		var r: Dictionary = b.water_at(Vector3(x, 0.0, z))
		if not r.is_empty():
			return float(r["level"])
	return float(q["level"])


func _process(_d: float) -> void:
	if ocean == null or effect == null:
		return
	var cam := ocean.camera()
	if Engine.is_editor_hint() or cam == null or not enabled:
		effect.active = false
		under_frac = 0.0
		_set_under(false)
		return
	_attach(cam)
	var p := cam.global_position
	water = TerraWater.query(p)
	if str(water["kind"]) == "none":
		effect.active = false
		under_frac = 0.0
		depth = -INF
		_set_under(false)
		return
	var h := _water_h(water, p.x, p.z)
	depth = h - p.y
	effect.active = depth > -1.2
	if not effect.active:
		under_frac = 0.0
	if effect.active:
		var hx := _water_h(water, p.x + 0.5, p.z)
		var hz := _water_h(water, p.x, p.z + 0.5)
		effect.plane = Vector4(h, (hx - h) / 0.5, (hz - h) / 0.5, ocean.render_time())
		_lens(cam, p, h, (hx - h) / 0.5, (hz - h) / 0.5)
		var sea: bool = water["body"] is TerraOcean
		# рябь FFT в линии воды: у моря - огибающая шторма, у водоёма - доля средних каскадов
		if sea:
			effect.env = ocean.envelope(p.x, p.z)
		else:
			var b = water["body"]
			var cw: Vector4 = b.cascade_weights() if b != null and b.has_method("cascade_weights") else Vector4.ZERO
			effect.env = clampf((cw.y + cw.z) * 0.5, 0.0, 1.0)
		effect.frame += 1
		effect.taa = cam.get_viewport().use_taa if cam.get_viewport() else false
		var fft: OceanFFT = ocean.fft if ocean.fft_active() else null
		if fft and fft.disp_texture and fft.deriv_texture:
			effect.disp_rid = fft.disp_texture.texture_rd_rid
			effect.deriv_rid = fft.deriv_texture.texture_rd_rid
			effect.tiles = Vector3(OceanFFT.TILE[0], OceanFFT.TILE[1], OceanFFT.TILE[2])
		else:
			effect.disp_rid = RID()
			effect.deriv_rid = RID()
		effect.spot_on = false
		effect.ship_box = Vector4.ZERO
		effect.turbidity = lerpf(0.8, 1.6, ocean.storm()) if sea else 1.0
		var wl := ocean.water_look() if sea else TerraWater.look_full(str(water["preset"]))
		if not wl.is_empty():
			var u: Color = wl["under"]
			effect.tint = Vector3(u.r, u.g, u.b)
			effect.absorption = wl["absorb"]
			effect.scattering = wl["scatter"]
			# взвесь: неоднородная (облака, слои по глубине) и видимые частицы
			effect.p_absorb = wl["pabs"]
			effect.p_scatter = wl["pscat"]
			effect.p_weights = wl["wts"]
			effect.patch = float(wl["patch"])
			var sc: Color = wl["speck"]
			effect.speck_col = Vector3(sc.r, sc.g, sc.b)
			effect.speck_n = float(wl["speck_n"])
			effect.speck_size = float(wl["speck_size"])
			# течение (у моря - дрейф по ветру ~1.5 % ветра у поверхности; у реки - её течение) и оседание
			var cur := ocean.wind_dir * ocean.wind_speed() * 0.015
			var fl: Vector3 = water["flow"]
			if not sea:
				cur = Vector2(fl.x, fl.z) + cur * 0.3      # водоём: его течение, ветровой дрейф слабее (укрытость)
			effect.drift = Vector3(cur.x, -float(wl["sink"]), cur.y)
			effect.sway = ocean.significant_height() * 0.25 * (1.0 if sea else effect.env)
			effect.sea_depth = maxf(float(water["depth"]), 0.5)
		var lp := ocean.light_params()
		var sc2: Color = lp[1]
		var am: Color = lp[2]
		effect.sun_col = Vector3(sc2.r, sc2.g, sc2.b)
		effect.amb_col = Vector3(am.r, am.g, am.b)
		effect.sun_dir = (lp[0] as Vector3).normalized()
	var dp := depth > (DEEP if not deep else DEEP - 1.0)     # с запасом, без дёрганья у границы
	if dp != deep:
		deep = dp
		deep_changed.emit(deep)
	# кадр делится линией воды: общие переключатели - только когда под водой весь кадр
	_set_under(under_frac > 0.97)


## Весь кадр под водой: воздушный туман не нужен (свой - в эффекте); вернуть при всплытии.
func _set_under(u: bool) -> void:
	under = u
	if u == _was_under:
		return
	_was_under = u
	if u:
		_env = ocean._environment()
		if _env != null:
			_air_fog = _env.fog_enabled
			_air_vfog = _env.volumetric_fog_enabled
			_env.fog_enabled = false
			_env.volumetric_fog_enabled = false
	else:
		_restore_fog()


func _restore_fog() -> void:
	if _env != null and is_instance_valid(_env):
		_env.fog_enabled = _air_fog
		_env.volumetric_fog_enabled = _air_vfog
	_env = null
	_was_under = false


## «Объектив»: ближняя плоскость, растянутая до LENS_HALF по высоте. Доля кадра под водой - по сетке 5x5 точек
## (плоскость воды у камеры), для общих переключателей (воздушный туман).
func _lens(cam: Camera3D, p: Vector3, h: float, gx: float, gz: float) -> void:
	var hh := cam.near * tan(deg_to_rad(cam.fov) * 0.5)
	effect.lens_scale = LENS_HALF / maxf(hh, 1e-4)
	var vs := cam.get_viewport().get_visible_rect().size if cam.get_viewport() else Vector2(16, 9)
	var asp := vs.x / maxf(vs.y, 1.0)
	var b := cam.global_transform.basis
	var c := p - b.z * cam.near
	var n := 0
	for iy in 5:
		for ix in 5:
			var u := (float(ix) / 4.0 * 2.0 - 1.0) * asp
			var v := float(iy) / 4.0 * 2.0 - 1.0
			var w := c + (b.x * u + b.y * v) * LENS_HALF
			if h + gx * (w.x - p.x) + gz * (w.z - p.z) > w.y:
				n += 1
	under_frac = float(n) / 25.0
