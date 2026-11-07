class_name CloudLight
## CL (переработка облаков): свет облаков - один набор униформ (cl_lit, LIT_VEC4 x vec4) для марша CloudRenderer
## (clouds_march.glsl) и марша в шейдере неба (куб отражений, запасной путь). Считается на CPU раз в кадр по
## положению светил, облачности и настройкам; марш красит облака сам (выход - готовый свет rgb + пропускание a).
## Здесь же - CPU-копия формул шейдера (атмосфера с функцией Чепмена, пропускание солнца до высоты точки, свет одной
## точки облака) для тестов и для света сцены.
##
## Модель (cloud_layers.gdshaderinc, cl_march):
## - солнце на высоте точки облака: пропускание атмосферы от этой точки к солнцу (Рэлей + Ми + озон, оптическая
##   толща - приближение функции Чепмена Шюлера, GPU Pro 3) - облака на высоте ещё освещены и красные, когда у земли
##   солнце село; земная тень - сама (луч к солнцу под горизонтом);
## - рассеяние: три октавы многократного рассеяния (Wrenninge, «Oz: The Great and Volumetric», 2013) с фазой из трёх
##   лобов Хеньи-Гринстейна (узкий вперёд - серебряный край, широкий вперёд - тёплый свет растекается по полотну у
##   солнца, назад) + диффузия сквозь толщу (степенной спад 1 / (1 + k tau)^2, CL2); точки выборки к солнцу -
##   случайные внутри своих отрезков (толща без ступеней);
## - «потолок темноты» (CL2): мягкий максимум на весь свет точки (солнце + небо) с порогом floor - доля изотропно
##   освещённого облака и неба: самое толстое облако не темнее порога, а тени светлее порога сохраняют рельеф;
## - окружающий затеняется глубиной под огибающей ячейки (впадины между клубами темнее вершин, CL2);
## - «порошок» (Schneider, «The real-time volumetric cloudscapes of Horizon Zero Dawn», 2015) - зависит от взгляда:
##   края к солнцу светлые, впадины клубов со стороны солнца - темнее;
## - окружающий: сверху - среднее неба по полусфере (тонкие края - под цвет неба), снизу - земля и горизонт;
## - воздушная перспектива - по расстоянию до облака: дальние облака уходят в цвет воздуха у горизонта (свет воздуха к
##   солнцу и от солнца; при сплошной облачности - серее и темнее, без светлой полосы).

const LIT_VEC4 := 8

const R_E := 6371000.0
const R_A := 6471000.0
const BETA_R := Vector3(5.8e-6, 13.5e-6, 33.1e-6)
const BETA_M := 21e-6
const BETA_O := Vector3(0.65e-6, 1.881e-6, 0.085e-6)     ## озон: поглощение (Chappuis), слой ~17 км толщей на 25 км
const H_R := 8000.0
const H_M := 1200.0
const SUN_K := 0.32                                       ## доля sun_intensity в свете облаков (как в Mariner)
const DIFF := 0.12                                        ## диффузия сквозь толщу: доля (CL_DIFF в cloud_layers)
const DIFF_K := 0.14                                      ## и спад 1 / (1 + k od)^2 (CL_DIFF_K)

## Настройки облаков по умолчанию (TerraSky: панель F2, «Графика»).
const DEFAULTS := {"floor": 0.15, "powder": 0.6, "ms": 1.0, "ambient": 1.0, "forward": 1.0, "relief": 1.0, "warm": 1.0}


# ---------------- атмосфера (как terra_sky.gdshader) ----------------

## Функция Чепмена (приближение Шюлера): оптическая толща от высоты h (в шкалах высот) с косинусом зенитного угла
## mu до края атмосферы, в единицах шкалы высоты x плотность у земли. X - радиус Земли в шкалах высот.
static func chapman(x_r: float, h: float, mu: float) -> float:
	var c := sqrt(1.5707963 * (x_r + h))
	if mu >= 0.0:
		return c / (c * mu + 1.0) * exp(-h)
	var x0 := sqrt(1.0 - mu * mu) * (x_r + h)
	var c0 := sqrt(1.5707963 * x0)
	return 2.0 * c0 * exp(minf(x_r - x0, 60.0)) - c / (1.0 - c * mu) * exp(-h)


## Оптическая толща (rgb) от точки на высоте h (м) к светилу с косинусом mu (к местной вертикали).
static func light_tau(h: float, mu: float) -> Vector3:
	h = maxf(h, 0.0)
	var tr := BETA_R * (H_R * chapman(R_E / H_R, h / H_R, mu))
	var tm := BETA_M * 1.1 * H_M * chapman(R_E / H_M, h / H_M, mu)
	# озон: слой на 25 км - масса воздуха по косинусу на его высоте
	var s := (1.0 - mu * mu) * pow((R_E + h) / (R_E + 25000.0), 2.0)
	var mu25 := sqrt(maxf(1.0 - s, 0.0))
	var am := 1.0 / (mu25 + 0.03) if mu > -0.2 else 40.0
	return tr + Vector3(tm, tm, tm) + BETA_O * 17000.0 * am


## Пропускание атмосферы от высоты h к светилу (rgb 0..1).
static func transmittance(h: float, mu: float) -> Vector3:
	var t := light_tau(h, mu)
	return Vector3(exp(-t.x), exp(-t.y), exp(-t.z))


static func hg(c: float, g: float) -> float:
	var g2 := g * g
	return (1.0 - g2) / (4.0 * PI * pow(1.0 + g2 - 2.0 * g * c, 1.5))


static func _ray_sphere(ro: Vector3, rd: Vector3, r: float) -> Vector2:
	var b := ro.dot(rd)
	var c := ro.dot(ro) - r * r
	var d := b * b - c
	if d < 0.0:
		return Vector2(-1.0, -1.0)
	d = sqrt(d)
	return Vector2(-b - d, -b + d)


## Свет неба по направлению rd (мир, rd.y >= 0) от светила l силой intensity - как atmosphere() шейдера неба
## (однократное рассеяние Рэлея и Ми, 12 шагов, толща к светилу - Чепмен; у горизонта днём небо белеет).
static func sky_radiance(rd: Vector3, l: Vector3, intensity: float, sky_gain: float, cam_h := 2.0, steps := 12) -> Vector3:
	rd = Vector3(rd.x, maxf(rd.y, 0.0005), rd.z).normalized()
	var ro := Vector3(0.0, R_E + cam_h, 0.0)
	var t_end := _ray_sphere(ro, rd, R_A).y
	var dt := t_end / float(steps)
	var sum_r := Vector3.ZERO
	var sum_m := Vector3.ZERO
	var od_r := 0.0
	var od_m := 0.0
	for i in steps:
		var p := ro + rd * (dt * (float(i) + 0.5))
		var r := p.length()
		var h := maxf(r - R_E, 0.0)
		var hr := exp(-h / H_R) * dt
		var hm := exp(-h / H_M) * dt
		od_r += hr
		od_m += hm
		var tau := BETA_R * od_r + Vector3.ONE * (BETA_M * 1.1 * od_m) + light_tau(h, p.dot(l) / r)
		var att := Vector3(exp(-tau.x), exp(-tau.y), exp(-tau.z))
		sum_r += att * hr
		sum_m += att * hm
	var mu := rd.dot(l)
	var pr := 3.0 / (16.0 * PI) * (1.0 + mu * mu)
	var pm := hg(mu, 0.76)
	var c := (sum_r * BETA_R * pr + sum_m * BETA_M * pm) * (sky_gain * intensity)
	var lum := c.dot(Vector3(0.2126, 0.7152, 0.0722))
	var hz := exp(-maxf(rd.y, 0.0) * 9.0)
	return c.lerp(Vector3(0.92, 0.96, 1.05) * lum, hz * 0.55 * smoothstep(0.03, 0.3, l.y))


# ---------------- униформы ----------------

## Свет облаков на кадр: PackedVector4Array(LIT_VEC4). Раскладка (cloud_layers.gdshaderinc, LIT(i)):
##   0 - свет светила вне атмосферы (rgb, единицы неба x усиление), w - 1: пропускание атмосферы к точке (солнце)
##   1 - окружающий сверху (среднее неба по полусфере), w - потолок темноты (floor)
##   2 - окружающий снизу (земля, горизонт), w - сила «порошка»
##   3 - свет воздуха у горизонта к светилу, w - многократное рассеяние (множитель октав)
##   4 - свет воздуха у горизонта от светила, w - окружающий (множитель)
##   5 - свет воздуха выше (30°), w - ширина рассеяния вперёд (0 - только узкий лоб)
##   6 - к светилу по горизонту (x, z), рельеф (сила клубов и эрозии), тёплый свет у края облаков
##   7 - 0 (запас)
## s: sun_dir, moon_dir, light_dir (то, что маршится), sun_intensity, sky_gain, moon_light, cloud_sun_gain,
## cloud_amb_gain, cover, storm, sun_k (сколько прямого солнца у земли), opts (DEFAULTS).
static func pack(s: Dictionary) -> PackedVector4Array:
	var out := PackedVector4Array()
	out.resize(LIT_VEC4)
	var sd: Vector3 = s.get("sun_dir", Vector3(0, 1, 0))
	var md: Vector3 = s.get("moon_dir", Vector3(0, -1, 0))
	var ld: Vector3 = s.get("light_dir", sd)
	var si := float(s.get("sun_intensity", 18.0))
	var sg := float(s.get("sky_gain", 9.0))
	var ml := float(s.get("moon_light", 0.02))
	var csg := float(s.get("cloud_sun_gain", 9.0))
	var cag := float(s.get("cloud_amb_gain", 9.0))
	var cover := clampf(float(s.get("cover", 0.0)), 0.0, 1.0)
	var storm := clampf(float(s.get("storm", 0.0)), 0.0, 1.0)
	var sun_k := clampf(float(s.get("sun_k", 1.0)), 0.0, 1.0)
	var o: Dictionary = DEFAULTS.duplicate()
	o.merge(s.get("opts", {}), true)
	var is_sun := ld.dot(sd) > 0.999
	var moon_up := smoothstep(-0.05, 0.05, md.y)
	var light := Vector3.ZERO
	if is_sun:
		light = Vector3.ONE * (si * SUN_K * csg)
	else:
		light = Vector3(0.4, 0.45, 0.6) * (ml * moon_up * csg)
	# небо по полусфере (солнце + луна); средние по направлениям с весами телесного угла
	var hs := Vector2(ld.x, ld.z)
	hs = hs.normalized() if hs.length() > 1e-4 else Vector2(0, -1)
	var top := _sky2(Vector3.UP, sd, md, si, sg, ml) * 0.3
	var hor_sun := Vector3.ZERO
	var hor_away := Vector3.ZERO
	var mid := Vector3.ZERO
	for k in 6:
		var a := TAU * float(k) / 6.0
		var hv := Vector2(cos(a), sin(a))
		var d35 := Vector3(hv.x * 0.819, 0.574, hv.y * 0.819)
		var d6 := Vector3(hv.x * 0.995, 0.105, hv.y * 0.995)
		var c35 := _sky2(d35, sd, md, si, sg, ml)
		var c6 := _sky2(d6, sd, md, si, sg, ml)
		top += c35 * (0.5 / 6.0) + c6 * (0.2 / 6.0)
		mid += c35 / 6.0
	# свет воздуха у горизонта (3°): к светилу и от него
	var d_sun := Vector3(hs.x * 0.9986, 0.052, hs.y * 0.9986)
	var d_away := Vector3(-hs.x * 0.9986, 0.052, -hs.y * 0.9986)
	hor_sun = _sky2(d_sun, sd, md, si, sg, ml)
	hor_away = _sky2(d_away, sd, md, si, sg, ml)
	var floor_v := Vector3.ONE * 0.002
	top += floor_v
	# под облаками воздух освещён тем, что прошло сквозь них: серее и темнее (сплошная - без светлой полосы)
	var dim := lerpf(1.0, lerpf(0.55, 0.38, storm), cover * cover)
	var grey := clampf(cover * 1.1, 0.0, 1.0) * 0.85
	hor_sun = _desat(hor_sun, grey) * dim
	hor_away = _desat(hor_away, grey) * dim
	mid = _desat(mid, grey) * dim
	# окружающий снизу: земля (альбедо ~0.18) под солнцем (сколько его доходит) и небом + горизонт
	var tr0 := transmittance(0.0, sd.y)
	var e_sun := tr0 * (si * SUN_K * csg * maxf(sd.y, 0.0) * maxf(sun_k, 0.12)) if is_sun else Vector3.ZERO
	var e_sky := top * PI * lerpf(1.0, 0.6, cover)
	# CL2: + небо сбоку (воздух под облаком светится голубым) - тени низа серо-голубые, а не нейтрально-серые; под
	# сплошной облачностью голубого неба нет
	var bot := (e_sun + e_sky) * (0.08 / PI) + (hor_sun * 0.06 + hor_away * 0.03) * float(o["warm"]) + mid * (0.2 * (1.0 - cover * cover)) + floor_v
	bot = _desat(bot, grey)
	var ak := cag / 9.0 * 0.8
	var fl := float(o["floor"]) * lerpf(1.0, 0.7, storm)
	var g := Vector2(hs.x, hs.y)
	# тёплый закат: окружающий у низкого солнца насыщеннее (как свет солнца в марше)
	var satk := 1.0 + float(o["warm"]) * 0.5 * (1.0 - smoothstep(0.04, 0.4, ld.y)) if is_sun else 1.0
	top = _sat(top, satk)
	bot = _sat(bot, satk)
	out[0] = Vector4(light.x, light.y, light.z, 1.0 if is_sun else 0.0)
	out[1] = Vector4(top.x * ak, top.y * ak, top.z * ak, fl)
	out[2] = Vector4(bot.x * ak, bot.y * ak, bot.z * ak, float(o["powder"]))
	out[3] = Vector4(hor_sun.x, hor_sun.y, hor_sun.z, float(o["ms"]))
	out[4] = Vector4(hor_away.x, hor_away.y, hor_away.z, float(o["ambient"]))
	out[5] = Vector4(mid.x, mid.y, mid.z, float(o["forward"]))
	out[6] = Vector4(g.x, g.y, float(o["relief"]), float(o["warm"]))
	out[7] = Vector4.ZERO
	return out


## Небо от солнца и луны по направлению d (для окружающего света облаков).
static func _sky2(d: Vector3, sd: Vector3, md: Vector3, si: float, sg: float, ml: float) -> Vector3:
	return sky_radiance(d, sd, si, sg, 2.0, 8) + sky_radiance(d, md, si * ml * 0.02, sg, 2.0, 6)


static func _sat(c: Vector3, k: float) -> Vector3:
	var l := c.dot(Vector3(0.2126, 0.7152, 0.0722))
	var r := Vector3(l, l, l).lerp(c, k)
	return Vector3(maxf(r.x, 0.0), maxf(r.y, 0.0), maxf(r.z, 0.0))


static func _desat(c: Vector3, k: float) -> Vector3:
	var l := c.dot(Vector3(0.2126, 0.7152, 0.0722))
	return c.lerp(Vector3(l, l, l), clampf(k, 0.0, 1.0))


# ---------------- свет точки облака (CPU-копия cl_shade) ----------------

## Фаза облака (три лоба, как cl_phase): fw - ширина рассеяния вперёд (LIT 5.w), октава n (эксцентриситет x 0.5^n).
static func phase(cos_t: float, fw: float, n := 0) -> float:
	var k := pow(0.5, float(n))
	var narrow := hg(cos_t, 0.85 * k)
	var wide := hg(cos_t, 0.35 * k)
	var back := hg(cos_t, -0.25 * k)
	return lerpf(0.62, 0.45, clampf(fw, 0.0, 1.5)) * narrow + 0.35 * fw * wide + 0.2 * back


## Множитель света светила в точке облака (без цвета; как в cl_march): od - оптическая толща к светилу, cos_t - угол
## взгляд-светило, st - ослабление в точке (1/м), lit - униформы pack(). Октавы + диффузия, «порошок». Предел темноты
## (CL2) - не здесь, а на весь свет точки: apply_floor.
static func sun_factor(od: float, cos_t: float, st: float, lit: PackedVector4Array) -> float:
	var fw := lit[5].w
	var ms := lit[3].w
	var e4 := exp(-od * 0.25)
	var dfw := 0.7 + 1.3 * fw * pow(0.5 + 0.5 * cos_t, 6.0)
	var dk := 1.0 + DIFF_K * od
	var s := phase(cos_t, fw, 0) * exp(-od) + ms * (0.5 * phase(cos_t, fw, 1) * exp(-od * 0.5)
		+ 0.25 * phase(cos_t, fw, 2) * e4 + DIFF * dfw / (dk * dk))
	var pw := 1.0 - exp(-st * 600.0)
	var pk := lit[2].w * (0.5 - 0.5 * cos_t)
	return s * lerpf(1.0, pw, pk)


## Порог темноты (цвет, CL2): доля LIT(1).w изотропно освещённого облака (солнце sunc на высоте точки) и неба сверху.
static func floor_color(lit: PackedVector4Array, sunc: Vector3) -> Vector3:
	return (sunc * 0.05 + Vector3(lit[1].x, lit[1].y, lit[1].z) * 0.7) * lit[1].w


## Предел темноты на весь свет точки (солнце + небо, как в cl_march): мягкий максимум с порогом floor_color -
## светлее порога почти без изменений (рельеф теней сохраняется), темнее - подтягивается к порогу; не темнее порога
## при любой толщине.
static func apply_floor(ls: Vector3, fc: Vector3) -> Vector3:
	var fy := maxf(fc.dot(Vector3(0.2126, 0.7152, 0.0722)), 1e-6)
	var r := ls.dot(Vector3(0.2126, 0.7152, 0.0722)) / fy
	return ls + fc * (pow(r * r * r + 1.0, 1.0 / 3.0) - r)
