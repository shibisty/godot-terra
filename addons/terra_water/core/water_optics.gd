@tool
class_name WaterOptics
## W28: цвет воды на просвет и с поверхности по составу (CPU-зеркало шейдера моря, ocean_fft.gdshaderinc,
## функции w28_*). Коэффициенты - из вида воды (Ocean.water_look): a - поглощение (вода + растворённое + взвесь),
## b_r - приведённое рассеяние (молекулярное + (1 - g)·взвесь), 1/м по каналам R G B (~650/550/450 нм).
##
## * Свет на просвет через путь d (гребень, кромка, кильватер): физическая часть
##   T(d) = GAIN · [ω_r · exp(-a·(d + ℓ)) + KDIR · exp(-(a + b_r)·d)]
##   - рассеянный свет толщи (альбедо ω_r = b_r/(a + b_r), путь в волне d + ℓ, ℓ = L0 / (1 + ā·L0) - чем сильнее
##     поглощение, тем короче пути, которые доживают до глаза) + прямой свет сквозь тонкую воду (стакан чая на просвет:
##     доля KDIR, гаснет по a + b_r). Танины: синий гаснет первым - на 0.3 м янтарь, к 3 м тёмно-красный, к 10 м
##     чёрный; ил - светлая охра (много рассеяния, ω близко к 1); планктон - зелень; чистая вода - бирюза.
## * Художественная опора - цвет пресета glow (свечение гребня чистой воды региона на пути DREF): тот же путь меняет
##   его по поглощению чистой воды (тоньше DREF) или всей толщи (толще DREF). Доля физики phys_w = (1 - exp(-PHYS_K·S))
##   × (1 - art): S - сила состава (взвесь и танины, как W12), art - ручной цвет (пресеты с пигментами, которых нет в
##   модели: розовые/красные соляные озёра; правка цвета в панели). Открытый океан - почти пресет, реки - физика.
## * Толща с поверхности (бесконечный путь): R∞ = BODY · Hapke(ω_r), Hapke(ω) = (1 - √(1-ω)) / (1 + √(1-ω)) -
##   диффузное отражение полубесконечной среды (изотропное приближение по приведённому рассеянию).
## * Пузырьковая вода (кильватер, бурун): та же формула с добавочным рассеянием пузырей AER_B (без поглощения) -
##   светлее, окрашена тем, что вода поглощает (в танинах - янтарно-жёлтая, в океане - бело-бирюзовая).
## Калибровка: GAIN и BODY - по Атлантике (яркость свечения на DREF и толщи - как до W28).

const DREF := 1.0          ## м: путь, на котором цвет пресета glow - свечение гребня
const L0 := 2.0            ## м: масштаб пути света в волне до гребня (чистая вода)
const KDIR := 0.1          ## доля прямого света сквозь тонкую воду
const GAIN := 0.2227       ## яркость свечения (калибровка: Атлантика на DREF - как цвет пресета)
const BODY := 0.1947       ## яркость толщи (калибровка: Атлантика - как цвет пресета deep)
const PHYS_K := 3.0        ## доля физики по силе состава: 1 - exp(-PHYS_K·S)
const AER_B := 8.0         ## 1/м: рассеяние пузырей в пузырьковой воде (кильватер)
const AER_K := 0.6         ## наибольшая доля цвета пузырьковой воды в толще
## Толщина гребня на просвет (шейдер, w28_thickness): у кромки TIP + доля высоты волны, ниже - до LOW_K высоты
## волны (не больше D_MAX); скользящий взгляд - путь длиннее (до ×1.5).
const D_TIP := 0.12
const D_TIP_K := 0.1
const D_LOW_K := 1.2
const D_LOW_MIN := 0.4
const D_MAX := 4.0


## Hapke: диффузное отражение полубесконечной среды с альбедо однократного рассеяния ω (по каналам).
static func hapke(om: Vector3) -> Vector3:
	var r := Vector3.ZERO
	for i in 3:
		var g := sqrt(clampf(1.0 - om[i], 0.0, 1.0))
		r[i] = (1.0 - g) / (1.0 + g)
	return r


## Доля физической модели по силе состава S (W12: взвесь·рассеяние + 0.9·танины) и ручному цвету art (0..1).
static func phys_weight(strength: float, art: float) -> float:
	return (1.0 - exp(-PHYS_K * maxf(strength, 0.0))) * (1.0 - clampf(art, 0.0, 1.0))


static func _vexp(v: Vector3) -> Vector3:
	return Vector3(exp(v.x), exp(v.y), exp(v.z))


static func _vmax(v: Vector3, m: float) -> Vector3:
	return Vector3(maxf(v.x, m), maxf(v.y, m), maxf(v.z, m))


## Физическая часть света на просвет через путь d, м (линейный цвет на единицу света).
static func transmit_phys(a: Vector3, br: Vector3, d: float) -> Vector3:
	var sig := a + br
	var om := br / _vmax(sig, 1e-4)
	var ell := L0 / (1.0 + (a.x + a.y + a.z) / 3.0 * L0)
	return GAIN * (om * _vexp(-a * (d + ell)) + KDIR * _vexp(-sig * d))


## Художественная опора: цвет пресета glow (линейный) на пути d - по поглощению чистой воды (тоньше DREF) или
## всей толщи (толще DREF).
static func transmit_art(anchor: Vector3, sig: Vector3, sig_w: Vector3, d: float) -> Vector3:
	var k := sig if d > DREF else sig_w
	return anchor * _vexp(-k * (d - DREF))


## Свет на просвет через путь d, м, для вида воды look (Ocean.water_look): линейный цвет, как в шейдере моря.
static func transmit(look: Dictionary, d: float) -> Vector3:
	var gl := (look.get("glow", Color(0.06, 0.25, 0.29)) as Color).srgb_to_linear()
	var anchor := Vector3(gl.r, gl.g, gl.b)
	if not look.has("phys_w"):
		return anchor
	var a := coef_a(look)
	var br := coef_br(look)
	var art := transmit_art(anchor, a + br, look["wext"] as Vector3, d)
	return art.lerp(transmit_phys(a, br, d), float(look["phys_w"]))


## Поглощение a (вода + растворённое + взвесь), 1/м.
static func coef_a(look: Dictionary) -> Vector3:
	return (look.get("absorb", Vector3.ZERO) as Vector3) + (look.get("pabs", Vector3.ZERO) as Vector3)


## Приведённое рассеяние b_r (молекулярное + (1 - g)·взвесь), 1/м.
static func coef_br(look: Dictionary) -> Vector3:
	return (look.get("scatter", Vector3.ZERO) as Vector3) + (look.get("pscat_r", Vector3.ZERO) as Vector3)


## Толща с поверхности (физика): линейный цвет на единицу света; bub - добавочное рассеяние пузырей, 1/м.
static func body_phys(a: Vector3, br: Vector3, bub := 0.0) -> Vector3:
	var b := br + Vector3.ONE * bub
	return BODY * hapke(b / _vmax(a + b, 1e-4))


## Цвет пузырьковой воды (кильватер, бурун) для вида воды look: линейный.
static func aerated(look: Dictionary) -> Vector3:
	return body_phys(coef_a(look), coef_br(look), AER_B)


## Толщина гребня на просвет, м (как w28_thickness в шейдере): c2 - маска гребня (W4), amp - Ocean.amp_sum(),
## ndv - косинус взгляда к нормали.
static func crest_thickness(c2: float, amp: float, ndv: float) -> float:
	var h := maxf(amp * 0.45, 0.1)
	var tip := D_TIP + D_TIP_K * h
	var low := clampf(D_LOW_K * h, D_LOW_MIN, D_MAX)
	return lerpf(low, tip, clampf(c2, 0.0, 1.0)) * lerpf(1.5, 1.0, clampf(absf(ndv), 0.0, 1.0))


static func to_srgb(v: Vector3) -> Color:
	return Color(maxf(v.x, 0.0), maxf(v.y, 0.0), maxf(v.z, 0.0)).linear_to_srgb()


static func from_srgb(c: Color) -> Vector3:
	var l := c.srgb_to_linear()
	return Vector3(l.r, l.g, l.b)
