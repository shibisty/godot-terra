@tool
class_name WaveParticleModel
extends RefCounted
## W21 этап 2: математика волновых частиц (Yuksel, Brown, Keyser 2007, «Wave Particles», SIGGRAPH) на CPU - один
## в один с compute (shaders/waves/wp_common.glsl.inc: wp_update / wp_splat / wp_resolve). WaveParticles берёт
## отсюда выпуск (кильватер Кельвина, носовая волна, кольца) и окна уровней, тесты проверяют выпуск, движение,
## деление и гибель, раскладку по уровням и «сплат» (как GPU, на CPU).
##
## Частица - кусок фронта волны: 8 чисел (STRIDE) [начало x, z; время рождения t0; угол хода θ; амплитуда A (со
## знаком); радиус ядра r; угол расхождения δ (доля дуги фронта); волновое число k]. Всё положение - аналитически
## от начала: центр = начало + dir(θ)·c_g(k)·(t - t0) (пакет идёт с групповой скоростью), фаза несущей -
## k·(x - начало)·dir - ω(t - t0) (идёт с фазовой: дисперсия, пакет «перекатывается» как настоящий). Высота ядра:
## A·exp(-(t - t0)/DAMP_TAU)·½(1 + cos(π d / r))·cos(фаза), d = |x - центр| < r.
## Деление (как у Yuksel): когда дуга фронта частицы ρ·δ (ρ = c_g τ) длиннее SPLIT_FRAC·r, частица делится на 3 с
## δ/3 и A/3 (углы θ - δ/3, θ, θ + δ/3) - у детей то же начало и t0, поэтому всё семейство по-прежнему аналитично.
## Сумма ядер на фронте ~ A·r / (ρ δ): амплитуда пакета падает ~1/ρ (как у точечного дисперсного источника, ~1/t).
## Дети слабее A_MIN не рождаются (и когда пул почти полон): тогда частица не делится, а её амплитуда сама падает
## как SPLIT_FRAC·r / (ρ δ) - разреженный фронт тает плавно, без «точек» и без внезапного исчезновения. Гибель -
## амплитуда (с затуханием и разрежением) ниже A_MIN или возраст больше MAX_AGE.
## Кильватер: несущая волны с фазовой скоростью c = V cos θ стоит на месте относительно судна (условие Кельвина) -
## соседние частицы потока в фазе, гребни складываются в «ёлку»; длина расходящейся волны - 2π (V cos 55°)² / g, в
## пределах [0.5 B, 3 L] (у малого глиссирующего судна - волна порядка его длины), угол хода θ = acos(c(λ)/V);
## поперечная волна (c = V) - только у тихоходов (Fr < ~0.6). Амплитуда у корпуса - по NearWater.source_head
## (осадка, скорость, число Фруда: малое быстрое судно - относительно крупная волна).

const G := 9.81
const STRIDE := 8
const SPLIT_FRAC := 0.5        ## делится, когда дуга фронта длиннее этой доли радиуса ядра
const A_MIN := 0.004           ## м: слабее - частица гибнет (и дети не рождаются)
const MAX_AGE := 150.0         ## с
const DAMP_TAU := 75.0         ## с: затухание (вязкость, турбулентность, обрушение мелких гребней)
const R_PER_LAMBDA := 1.0      ## радиус ядра в длинах волны (два гребня в пакете)
const SPLIT_FILL := 0.85       ## пул заполнен больше этой доли - частицы не делятся (только старение)
const DIV_ANGLE := 55.0        ## °: угол хода расходящихся волн, по которому выбирается их длина
const DIV_DELTA := 0.25        ## рад: расхождение частицы расходящейся волны
const TR_DELTA := 0.7          ## рад: поперечной (дуга между «усами» ±19.5°)
const RING_N := 12             ## частиц в кольце от падения/удара вне ближней сетки
const RING_LAMBDA := 3.6       ## длина волны кольца в радиусах пятна (пик спектра горба √3 / R)
# уровни (окна вокруг камеры): частица - в самом мелком уровне, где ядро не больше R_MAX_TEX текселей, длина
# волны не меньше LAMBDA_MIN_TEX текселей и ядро целиком в окне; иначе её на этом месте не видно
const LEVELS := 3
const LEVEL_SCALE := 4.0
const R_MAX_TEX := 16.0
const LAMBDA_MIN_TEX := 3.0
const SPLAT_SCALE := 1048576.0 ## м -> целые атомарной суммы (2^20: 1 мкм, предел ±2 км)


static func omega(k: float, h: float) -> float:
	return sqrt(G * k * tanh(minf(k * h, 20.0)))


static func group_speed(k: float, h: float) -> float:
	return WaveEvents.group_speed(k, h)


## Волновое число по фазовой скорости c (обратная дисперсия на глубине h, Ньютон); -1 - быстрее мелководного
## предела sqrt(g h) таких волн нет.
static func k_for_phase_speed(c: float, h: float) -> float:
	if c <= 0.0:
		return -1.0
	if h < WaveEvents.DEPTH_DEEP and c >= sqrt(G * h) * 0.999:
		return -1.0
	var k := G / (c * c)
	for it in 12:
		var f := omega(k, h) / k - c
		var e := 1e-4 * k
		var d := (omega(k + e, h) / (k + e) - omega(k - e, h) / (k - e)) / (2.0 * e)
		if absf(d) < 1e-12:
			break
		k = clampf(k - f / d, k * 0.3, k * 3.0)
	return k


static func make(ox: float, oz: float, t0: float, theta: float, amp: float, r: float, delta: float, k: float) -> PackedFloat32Array:
	return PackedFloat32Array([ox, oz, t0, theta, amp, r, delta, k])


static func center(p: PackedFloat32Array, i: int, t: float, h: float) -> Vector2:
	var s := group_speed(p[i + 7], h) * (t - p[i + 2])
	return Vector2(p[i] + cos(p[i + 3]) * s, p[i + 1] + sin(p[i + 3]) * s)


## Амплитуда частицы сейчас: затухание и разрежение фронта, если он шире порога деления (не делилась).
static func amplitude(p: PackedFloat32Array, i: int, t: float, h: float) -> float:
	var age := t - p[i + 2]
	var arc := group_speed(p[i + 7], h) * age * p[i + 6]
	return p[i + 4] * exp(-age / DAMP_TAU) * minf(1.0, SPLIT_FRAC * p[i + 5] / maxf(arc, 1e-6))


static func alive(p: PackedFloat32Array, i: int, t: float, h: float) -> bool:
	var age := t - p[i + 2]
	return age >= 0.0 and age < MAX_AGE and absf(amplitude(p, i, t, h)) >= A_MIN


## Пора делиться: дуга фронта ρ·δ длиннее SPLIT_FRAC·r и дети не слабее A_MIN.
static func wants_split(p: PackedFloat32Array, i: int, t: float, h: float) -> bool:
	var rho := group_speed(p[i + 7], h) * (t - p[i + 2])
	return rho * p[i + 6] > SPLIT_FRAC * p[i + 5]


## Шаг пула (как wp_update.glsl): живые переносятся, делятся (один раз за шаг - не больше 3 детей), мёртвые
## отбрасываются; новые (emit) добавляются в конец; capacity - предел пула (лишнее отбрасывается, как на GPU).
static func step(parts: PackedFloat32Array, emit: PackedFloat32Array, t: float, h: float, capacity: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var n_in := mini(parts.size() / STRIDE, capacity)
	var can_split := n_in < int(capacity * SPLIT_FILL)
	var all := parts.slice(0, n_in * STRIDE)
	all.append_array(emit)
	var count := 0
	for j in all.size() / STRIDE:
		var i := j * STRIDE
		if not alive(all, i, t, h):
			continue
		if can_split and wants_split(all, i, t, h) and absf(all[i + 4]) * exp(-(t - all[i + 2]) / DAMP_TAU) / 3.0 >= A_MIN:
			var d3 := all[i + 6] / 3.0
			for c in 3:
				if count >= capacity:
					break
				var ch := all.slice(i, i + STRIDE)
				ch[3] = all[i + 3] + d3 * float(c - 1)
				ch[4] = all[i + 4] / 3.0
				ch[6] = d3
				out.append_array(ch)
				count += 1
		elif count < capacity:
			out.append_array(all.slice(i, i + STRIDE))
			count += 1
	return out


## (высота, вертикальная скорость) ядра частицы в точке x.
static func kernel(p: PackedFloat32Array, i: int, x: Vector2, t: float, h: float) -> Vector2:
	var c := center(p, i, t, h)
	var r := p[i + 5]
	var d := x.distance_to(c)
	if d >= r:
		return Vector2.ZERO
	var env := 0.5 * (1.0 + cos(PI * d / r))
	var dir := Vector2(cos(p[i + 3]), sin(p[i + 3]))
	var w := omega(p[i + 7], h)
	var ph := p[i + 7] * (x - Vector2(p[i], p[i + 1])).dot(dir) - w * (t - p[i + 2])
	var a := amplitude(p, i, t, h) * env
	return Vector2(a * cos(ph), a * w * sin(ph))


## Сумма частиц в точке (прямо, без уровней) - для тестов.
static func height_at(parts: PackedFloat32Array, x: Vector2, t: float, h: float) -> Vector2:
	var s := Vector2.ZERO
	for j in parts.size() / STRIDE:
		s += kernel(parts, j * STRIDE, x, t, h)
	return s


## Окна уровней вокруг точки (камеры): (начало x, z, размер, тексель) - снап к текселю уровня.
static func level_windows(cx: float, cz: float, n: int, base_texel: float) -> PackedVector4Array:
	var out := PackedVector4Array()
	for l in LEVELS:
		var tx := base_texel * pow(LEVEL_SCALE, l)
		out.append(Vector4((floorf(cx / tx) - n / 2) * tx, (floorf(cz / tx) - n / 2) * tx, n * tx, tx))
	return out


## Уровень частицы (-1 - нигде не видна): самый мелкий, где ядро ≤ R_MAX_TEX текселей, λ ≥ LAMBDA_MIN_TEX
## текселей и ядро целиком в окне. Как wp_level в wp_common.glsl.inc.
static func level_for(c: Vector2, r: float, k: float, lv: PackedVector4Array) -> int:
	var lam := TAU / maxf(k, 1e-6)
	for l in lv.size():
		var w := lv[l]
		if r > R_MAX_TEX * w.w:
			continue
		if lam < LAMBDA_MIN_TEX * w.w:
			return -1                     # уровни дальше только грубее
		if c.x - r >= w.x and c.y - r >= w.y and c.x + r <= w.x + w.z and c.y + r <= w.y + w.z:
			return l
	return -1


## «Сплат» на CPU (как wp_splat + wp_resolve): по уровню - PackedFloat32Array n*n*2 (h, vy), значение в центре
## текселя, сумма с округлением к SPLAT_SCALE (как атомарная сумма целых на GPU).
static func splat(parts: PackedFloat32Array, t: float, h: float, lv: PackedVector4Array, n: int) -> Array:
	var acc: Array = []
	for l in lv.size():
		var z := PackedInt64Array()
		z.resize(n * n * 2)
		acc.append(z)
	for j in parts.size() / STRIDE:
		var i := j * STRIDE
		var c := center(parts, i, t, h)
		var r := parts[i + 5]
		var l := level_for(c, r, parts[i + 7], lv)
		if l < 0:
			continue
		var w := lv[l]
		var x0 := maxi(int(floor((c.x - r - w.x) / w.w - 0.5)), 0)
		var x1 := mini(int(ceil((c.x + r - w.x) / w.w - 0.5)), n - 1)
		var z0 := maxi(int(floor((c.y - r - w.y) / w.w - 0.5)), 0)
		var z1 := mini(int(ceil((c.y + r - w.y) / w.w - 0.5)), n - 1)
		var a: PackedInt64Array = acc[l]
		for tz in range(z0, z1 + 1):
			for tx in range(x0, x1 + 1):
				var x := Vector2(w.x + (tx + 0.5) * w.w, w.y + (tz + 0.5) * w.w)
				var hv := kernel(parts, i, x, t, h)
				if hv == Vector2.ZERO:
					continue
				var o := (tz * n + tx) * 2
				a[o] += roundi(hv.x * SPLAT_SCALE)
				a[o + 1] += roundi(hv.y * SPLAT_SCALE)
		acc[l] = a
	var out: Array = []
	for l in lv.size():
		var a: PackedInt64Array = acc[l]
		var f := PackedFloat32Array()
		f.resize(n * n * 2)
		for q in n * n * 2:
			f[q] = float(a[q]) / SPLAT_SCALE
		out.append(f)
	return out


## Уровень сплата -> байты как чтение текстуры RG16F (h, vy в half float) - для физики (Ocean / OceanCore).
static func to_half_bytes(f: PackedFloat32Array) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(f.size() * 2)
	for q in f.size():
		b.encode_half(q * 2, f[q])
	return b


# ---------------- выпуск ----------------

## Параметры кильватера источника длины L, ширины B, осадки T, скорости V на глубине h (scale - «Ship wake»):
## пустой словарь - волн нет (стоит, или волна быстрее мелководного предела).
## Ключи: fr, a (амплитуда у корпуса, м), div_k / div_theta / div_r (расходящаяся волна), tr_k / tr_a / tr_r
## (поперечная; tr_a = 0 - нет).
static func wake_spec(L: float, B: float, draft: float, V: float, h: float, scale := 1.0) -> Dictionary:
	if V < 0.5 or scale <= 0.0 or draft <= 0.0:
		return {}
	var LL := maxf(L, 1.0)
	var fr := V / sqrt(G * LL)
	var a := 0.5 * NearWater.source_head(LL * 0.5, maxf(B, 0.2) * 0.5, draft, V, 0.0, scale)
	if a < A_MIN:
		return {}
	var c0 := V * cos(deg_to_rad(DIV_ANGLE))
	var lam := clampf(TAU * c0 * c0 / G, maxf(0.8, 0.5 * B), 3.0 * LL)
	var kd := TAU / lam
	var cd := omega(kd, h) / kd
	if cd >= 0.98 * V:
		return {}
	var spec := {"fr": fr, "a": a, "div_k": kd, "div_theta": acos(cd / V), "div_r": lam * R_PER_LAMBDA,
		"tr_k": 0.0, "tr_a": 0.0, "tr_r": 0.0}
	var kt := k_for_phase_speed(V, h)
	var ta := a * 0.7 * exp(-pow(fr / 0.55, 4.0))
	if kt > 0.0 and ta >= A_MIN:
		spec["tr_k"] = kt
		spec["tr_a"] = ta
		spec["tr_r"] = minf(TAU / kt * R_PER_LAMBDA, 4.0 * LL)
	return spec


## Расстояние между соседними частицами одного потока (м), если выпускать каждые dt: частица уходит от точки
## выпуска со скоростью V·вперёд - c_g·dir (в осях судна).
static func stream_spacing(V: float, cg: float, rel_angle: float, dt: float) -> float:
	return dt * sqrt(maxf(V * V - 2.0 * V * cg * cos(rel_angle) + cg * cg, 0.0))


## Шаг выпуска (с) для расходящейся волны: соседние частицы через SPLIT_FRAC·r (фронт сплошной).
static func emit_interval(spec: Dictionary, V: float, h: float) -> float:
	var cg := group_speed(spec["div_k"], h)
	var v_rel := stream_spacing(V, cg, spec["div_theta"], 1.0)
	return clampf(SPLIT_FRAC * float(spec["div_r"]) / maxf(v_rel, 0.1), 0.04, 3.0)


## Частицы одного выпуска кильватера: источник в pos (центр), вперёд fwd (единичный), длина L, ширина B;
## dt - шаг выпуска (с): амплитуда частицы = a · min(1, шаг потока / r) (сумма соседей по фронту ~ a).
static func emit_wake(spec: Dictionary, pos: Vector2, fwd: Vector2, L: float, B: float, V: float, t: float, h: float, dt: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if spec.is_empty():
		return out
	var f := fwd.normalized()
	var side := Vector2(-f.y, f.x)
	var head := atan2(f.y, f.x)
	var a: float = spec["a"]
	var kd: float = spec["div_k"]
	var rd: float = spec["div_r"]
	var th: float = spec["div_theta"]
	var sp := stream_spacing(V, group_speed(kd, h), th, dt)
	var ad := a * minf(1.0, sp / rd)
	var bow := pos + f * (0.45 * L)
	for s in [-1.0, 1.0]:
		var o: Vector2 = bow + side * (s * 0.5 * B)
		out.append_array(make(o.x, o.y, t, head + s * th, ad, rd, DIV_DELTA, kd))
	if float(spec["tr_a"]) > 0.0:
		var kt: float = spec["tr_k"]
		var rt: float = spec["tr_r"]
		var spt := stream_spacing(V, group_speed(kt, h), 0.0, dt)
		var o2 := pos - f * (0.3 * L)
		out.append_array(make(o2.x, o2.y, t, head, float(spec["tr_a"]) * minf(1.0, spt / rt), rt, TR_DELTA, kt))
	return out


## Кольцо от падения/удара вне ближней сетки: RING_N частиц из одной точки, λ = RING_LAMBDA·R (не короче 1 м),
## амплитуда кольца у центра a (как воронка ocean.splash), - сумма совпадающих частиц в начале = a.
static func emit_ring(x: float, z: float, t: float, radius: float, a: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var lam := maxf(RING_LAMBDA * radius, 1.0)
	var k := TAU / lam
	var d := TAU / RING_N
	for i in RING_N:
		out.append_array(make(x, z, t, d * i, -a / RING_N, lam * 0.75, d, k))
	return out
