@tool
class_name BpParticleLib
extends RefCounted
## Помощники, которые код графов частиц зовёт как `ctx.P`: цвета, градиенты и кривые (разбираются один раз в
## таблицы), чёрное тело, симплекс-шум и curl-шум, случайные числа.
##
## Порт particles-sytem/src/sim/lib.ts и noise.ts (веб-редактор частиц; шум - 3D simplex Стефана Густавсона,
## public domain). Те же формулы и таблицы. Случайные числа: без семени - `randf()`, с семенем - mulberry32,
## тот же ряд, что даёт веб с `Math.random = mulberry32(seed)` (так прогон сверяется с вебом шаг в шаг).

const LUT := 256
const F3 := 1.0 / 3.0
const G3 := 1.0 / 6.0
const GRAD3 := [1, 1, 0, -1, 1, 0, 1, -1, 0, -1, -1, 0, 1, 0, 1, -1, 0, 1, 1, 0, -1, -1, 0, -1, 0, 1, 1, 0, -1, 1, 0, 1, -1, 0, -1, -1]

static var _perm := PackedInt32Array()
static var _perm12 := PackedInt32Array()
static var _grad3 := PackedFloat32Array()
static var _bb := PackedFloat32Array()
static var _hex: RegEx
static var _rgb: RegEx
static var _stop_split: RegEx

## Общий буфер вектора (`ctx.P.tmp`): curl3 и чёрное тело пишут сюда. Float32, как в вебе.
var tmp := PackedFloat32Array([0, 0, 0, 0])

var _seeded := false
var _state := 0


func _init() -> void:
	_tables()


## Задать семя (mulberry32); null - обычный `randf()`.
func seed(value: Variant) -> void:
	_seeded = value != null
	_state = int(value) & 0xFFFFFFFF if value != null else 0


## Случайное 0..1 (`Math.random()` веба).
func random() -> float:
	if not _seeded:
		return randf()
	# mulberry32 на 32-битных беззнаковых
	_state = (_state + 0x6D2B79F5) & 0xFFFFFFFF
	var t := _imul(_state ^ (_state >> 15), 1 | _state)
	t = ((t + _imul(t ^ (t >> 7), 61 | t)) & 0xFFFFFFFF) ^ t
	return float((t ^ (t >> 14)) & 0xFFFFFFFF) / 4294967296.0


## Младшие 32 бита произведения (Math.imul) для беззнаковых 32-битных.
static func _imul(a: int, b: int) -> int:
	a &= 0xFFFFFFFF
	b &= 0xFFFFFFFF
	return (a * (b & 0xFFFF) + (((a * (b >> 16)) & 0xFFFF) << 16)) & 0xFFFFFFFF


## min + random·(max − min).
func rand(lo: float, hi: float) -> float:
	return lo + random() * (hi - lo)


# ------------------------------------------------------------------------- цвета

## sRGB (0..1) -> линейный.
static func srgb_to_linear(c: float) -> float:
	return c / 12.92 if c <= 0.04045 else pow((c + 0.055) / 1.055, 2.4)


## Цвет CSS (`#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`, `rgb()`, `rgba()`) -> [r, g, b, a] (RGB линейные). Иное - белый.
static func parse_color(input: Variant) -> Array:
	_tables()
	var s := str(input if input != null else "").strip_edges()
	if s == "":
		return [1.0, 1.0, 1.0, 1.0]
	if s.begins_with("#"):
		s = s.substr(1)
	if s.length() in [3, 4] and _hex.search(s) != null:
		var d := ""
		for ch in s:
			d += ch + ch
		s = d
	if (s.length() == 6 or s.length() == 8) and _hex.search(s) != null:
		var r := srgb_to_linear(s.substr(0, 2).hex_to_int() / 255.0)
		var g := srgb_to_linear(s.substr(2, 2).hex_to_int() / 255.0)
		var b := srgb_to_linear(s.substr(4, 2).hex_to_int() / 255.0)
		return [r, g, b, s.substr(6, 2).hex_to_int() / 255.0 if s.length() == 8 else 1.0]
	var m := _rgb.search(s)
	if m != null:
		var p: Array = []
		for x in m.get_string(1).split(","):
			p.append(_js_parse_float(x))
		var at := func(i: int) -> float:
			var v: float = p[i] if i < p.size() else 0.0
			return 0.0 if is_nan(v) else v
		return [srgb_to_linear(at.call(0) / 255.0), srgb_to_linear(at.call(1) / 255.0), srgb_to_linear(at.call(2) / 255.0), p[3] if p.size() > 3 else 1.0]
	return [1.0, 1.0, 1.0, 1.0]


## Градиент "0:#fff8e0, 0.3:#ff9020*4, 1:#20202000" -> таблица 256×4 (линейные RGBA). "*k" после цвета - яркость HDR.
static func gradient(spec: Variant) -> PackedFloat32Array:
	_tables()
	var stops: Array = []
	var text := str(spec if spec != null else "")
	var parts: Array = []
	var last := 0
	for m in _stop_split.search_all(text):
		parts.append(text.substr(last, m.get_start() - last))
		last = m.get_end()
	parts.append(text.substr(last))
	for raw in parts:
		var x := str(raw).strip_edges()
		if x == "":
			continue
		var i := x.find(":")
		var pos := BpScriptRuntime.parse_float(x.substr(0, i)) if i >= 0 else NAN
		if i < 0:
			pos = BpScriptRuntime.parse_float(x)
		var col := x.substr(i + 1).strip_edges() if i >= 0 else x
		var mul := 1.0
		var star := col.find("*")
		if star >= 0:
			mul = BpScriptRuntime.parse_float(col.substr(star + 1))
			if mul == 0 or is_nan(mul):
				mul = 1.0
			col = col.substr(0, star).strip_edges()
		var c := parse_color(col)
		stops.append({"pos": minf(1.0, maxf(0.0, pos if not is_nan(pos) else 0.0)), "r": c[0] * mul, "g": c[1] * mul, "b": c[2] * mul, "a": c[3], "i": stops.size()})
	stops.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["pos"] < b["pos"] if a["pos"] != b["pos"] else a["i"] < b["i"])
	if stops.is_empty():
		stops.append({"pos": 0.0, "r": 1.0, "g": 1.0, "b": 1.0, "a": 1.0})
	var out := PackedFloat32Array()
	out.resize(LUT * 4)
	for i in LUT:
		var t := i / float(LUT - 1)
		var k := 0
		while k < stops.size() - 1 and stops[k + 1]["pos"] < t:
			k += 1
		var A: Dictionary = stops[k]
		var B: Dictionary = stops[mini(k + 1, stops.size() - 1)]
		var f := minf(1.0, maxf(0.0, (t - A["pos"]) / (B["pos"] - A["pos"]))) if B["pos"] > A["pos"] else 0.0
		out[i * 4] = A["r"] + (B["r"] - A["r"]) * f
		out[i * 4 + 1] = A["g"] + (B["g"] - A["g"]) * f
		out[i * 4 + 2] = A["b"] + (B["b"] - A["b"]) * f
		out[i * 4 + 3] = A["a"] + (B["a"] - A["a"]) * f
	return out


## Индекс в таблице градиента для t 0..1.
func gi(t: float) -> int:
	if is_nan(t):
		return 0
	return (0 if t <= 0 else (LUT - 1 if t >= 1 else int(t * (LUT - 1)))) * 4


## Индекс в таблице кривой для t 0..1.
func ci(t: float) -> int:
	if is_nan(t):
		return 0
	return 0 if t <= 0 else (LUT - 1 if t >= 1 else int(t * (LUT - 1)))


## Кривая 0..1 -> 0..1 таблицей 256. "custom": "0:0, 0.2:1, 1:0" (кусочно-линейная со сглаживанием).
static func curve(kind: Variant, custom: Variant = null) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(LUT)
	var k := str(kind)
	var pts: Array = []
	if k == "custom":
		var spec := str(custom) if custom != null and str(custom) != "" else "0:0,1:1"
		var idx := 0
		for p in spec.split(","):
			var xy := p.split(":")
			if xy.size() != 2:
				continue
			var a := _js_parse_float(xy[0])
			var b := _js_parse_float(xy[1])
			if is_nan(a) or is_nan(b) or is_inf(a) or is_inf(b):
				continue
			pts.append([a, b, idx])
			idx += 1
		pts.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] if a[0] != b[0] else a[2] < b[2])
		if pts.is_empty():
			pts = [[0.0, 0.0, 0], [1.0, 1.0, 1]]
	for i in LUT:
		var t := i / float(LUT - 1)
		var y := t
		match k:
			"linear": y = t
			"inverse": y = 1.0 - t
			"easeIn": y = t * t
			"easeOut": y = 1.0 - (1.0 - t) * (1.0 - t)
			"easeInOut": y = 2.0 * t * t if t < 0.5 else 1.0 - pow(-2.0 * t + 2.0, 2) / 2.0
			"smoothstep": y = t * t * (3.0 - 2.0 * t)
			"bell": y = sin(PI * t)
			"fadeInOut": y = minf(1.0, minf(t / 0.15, (1.0 - t) / 0.35))
			"sqrt": y = sqrt(t)
			"grow": y = 1.0 - exp(-6.0 * t)
			"shrink": y = exp(-4.0 * t)
			"custom":
				if t <= pts[0][0]:
					y = pts[0][1]
				elif t >= pts[pts.size() - 1][0]:
					y = pts[pts.size() - 1][1]
				else:
					var j := 0
					while j < pts.size() - 1 and pts[j + 1][0] < t:
						j += 1
					var a: Array = pts[j]
					var b: Array = pts[j + 1]
					var f: float = (t - a[0]) / maxf(1e-6, b[0] - a[0])
					f = f * f * (3.0 - 2.0 * f)
					y = a[1] + (b[1] - a[1]) * f
		out[i] = y
	return out


## parseFloat JS: префикс-число, иначе NaN.
static func _js_parse_float(s: String) -> float:
	var t := s.strip_edges()
	var m := RegEx.create_from_string("^[+-]?(\\d+\\.?\\d*|\\.\\d+)([eE][+-]?\\d+)?").search(t)
	return m.get_string().to_float() if m != null else NAN


## Цвет чёрного тела температуры K (приближение Таннера Хелланда), линейный RGB, в out[o..o+2].
func blackbody(K: float, out: PackedFloat32Array, o: int) -> void:
	var v := ((K - 500.0) / 11500.0) * 511.0
	var i := 0 if is_nan(v) else int(minf(511.0, maxf(0.0, v)))
	out[o] = _bb[i * 3]
	out[o + 1] = _bb[i * 3 + 1]
	out[o + 2] = _bb[i * 3 + 2]


## Яркость свечения 0..1 по температуре (плавно между t0 и t1).
func glow(K: float, t0: float, t1: float) -> float:
	var x := minf(1.0, maxf(0.0, (K - t0) / maxf(1.0, t1 - t0)))
	return x * x * x * x


func parse_color_rt(input: Variant) -> Array:
	return parse_color(input)


# ------------------------------------------------------------------------- шум

static func _tables() -> void:
	if not _perm.is_empty():
		return
	_hex = RegEx.create_from_string("^[0-9a-fA-F]+$")
	_rgb = RegEx.create_from_string("(?i)^rgba?\\(([^)]+)\\)$")
	_stop_split = RegEx.create_from_string("[,;]\\s*(?=[\\d.]+\\s*:)")
	_grad3 = PackedFloat32Array(GRAD3)
	var p := PackedInt32Array()
	p.resize(256)
	for i in 256:
		p[i] = i
	var s := 1337
	for i in range(255, 0, -1):
		s = (s * 16807) % 2147483647
		var j := s % (i + 1)
		var t := p[i]
		p[i] = p[j]
		p[j] = t
	_perm.resize(512)
	_perm12.resize(512)
	for i in 512:
		_perm[i] = p[i & 255]
		_perm12[i] = _perm[i] % 12
	_bb.resize(512 * 3)
	for i in 512:
		var K := 500.0 + (i / 511.0) * 11500.0
		var t := K / 100.0
		var r: float
		var g: float
		var b: float
		if t <= 66:
			r = 255.0
			g = 99.4708025861 * log(t) - 161.1195681661
			b = 0.0 if t <= 19 else 138.5177312231 * log(t - 10.0) - 305.0447927307
		else:
			r = 329.698727446 * pow(t - 60.0, -0.1332047592)
			g = 288.1221695283 * pow(t - 60.0, -0.0755148492)
			b = 255.0
		_bb[i * 3] = srgb_to_linear(minf(255.0, maxf(0.0, r)) / 255.0)
		_bb[i * 3 + 1] = srgb_to_linear(minf(255.0, maxf(0.0, g)) / 255.0)
		_bb[i * 3 + 2] = srgb_to_linear(minf(255.0, maxf(0.0, b)) / 255.0)


## 3D simplex-шум (−1..1).
func simplex3(xin: float, yin: float, zin: float) -> float:
	return noise3(xin, yin, zin)


static func noise3(xin: float, yin: float, zin: float) -> float:
	var perm := _perm
	var pm := _perm12
	var g3 := _grad3
	var n0 := 0.0
	var n1 := 0.0
	var n2 := 0.0
	var n3 := 0.0
	var s := (xin + yin + zin) * F3
	var i := floori(xin + s)
	var j := floori(yin + s)
	var k := floori(zin + s)
	var t := (i + j + k) * G3
	var x0 := xin - (i - t)
	var y0 := yin - (j - t)
	var z0 := zin - (k - t)
	var i1 := 0
	var j1 := 0
	var k1 := 0
	var i2 := 0
	var j2 := 0
	var k2 := 0
	if x0 >= y0:
		if y0 >= z0:
			i1 = 1; i2 = 1; j2 = 1
		elif x0 >= z0:
			i1 = 1; i2 = 1; k2 = 1
		else:
			k1 = 1; i2 = 1; k2 = 1
	else:
		if y0 < z0:
			k1 = 1; j2 = 1; k2 = 1
		elif x0 < z0:
			j1 = 1; j2 = 1; k2 = 1
		else:
			j1 = 1; i2 = 1; j2 = 1
	var x1 := x0 - i1 + G3
	var y1 := y0 - j1 + G3
	var z1 := z0 - k1 + G3
	var x2 := x0 - i2 + 2.0 * G3
	var y2 := y0 - j2 + 2.0 * G3
	var z2 := z0 - k2 + 2.0 * G3
	var x3 := x0 - 1.0 + 3.0 * G3
	var y3 := y0 - 1.0 + 3.0 * G3
	var z3 := z0 - 1.0 + 3.0 * G3
	var ii := i & 255
	var jj := j & 255
	var kk := k & 255
	var t0 := 0.6 - x0 * x0 - y0 * y0 - z0 * z0
	if t0 > 0:
		var gi := pm[ii + perm[jj + perm[kk]]] * 3
		t0 *= t0
		n0 = t0 * t0 * (g3[gi] * x0 + g3[gi + 1] * y0 + g3[gi + 2] * z0)
	var t1 := 0.6 - x1 * x1 - y1 * y1 - z1 * z1
	if t1 > 0:
		var gi := pm[ii + i1 + perm[jj + j1 + perm[kk + k1]]] * 3
		t1 *= t1
		n1 = t1 * t1 * (g3[gi] * x1 + g3[gi + 1] * y1 + g3[gi + 2] * z1)
	var t2 := 0.6 - x2 * x2 - y2 * y2 - z2 * z2
	if t2 > 0:
		var gi := pm[ii + i2 + perm[jj + j2 + perm[kk + k2]]] * 3
		t2 *= t2
		n2 = t2 * t2 * (g3[gi] * x2 + g3[gi + 1] * y2 + g3[gi + 2] * z2)
	var t3 := 0.6 - x3 * x3 - y3 * y3 - z3 * z3
	if t3 > 0:
		var gi := pm[ii + 1 + perm[jj + 1 + perm[kk + 1]]] * 3
		t3 *= t3
		n3 = t3 * t3 * (g3[gi] * x3 + g3[gi + 1] * y3 + g3[gi + 2] * z3)
	return 32.0 * (n0 + n1 + n2 + n3)


## Ротор трёх смещённых потенциалов simplex (без дивергенции) -> out[0..2].
func curl3(x: float, y: float, z: float, out: PackedFloat32Array) -> void:
	var e := 0.01
	var inv := 1.0 / (2.0 * e)
	var dp3dy := (noise3(x - 233.145, y + e - 113.408, z - 185.31) - noise3(x - 233.145, y - e - 113.408, z - 185.31)) * inv
	var dp2dz := (noise3(x + 31.416, y - 47.853, z + e + 12.793) - noise3(x + 31.416, y - 47.853, z - e + 12.793)) * inv
	var dp1dz := (noise3(x, y, z + e) - noise3(x, y, z - e)) * inv
	var dp3dx := (noise3(x + e - 233.145, y - 113.408, z - 185.31) - noise3(x - e - 233.145, y - 113.408, z - 185.31)) * inv
	var dp2dx := (noise3(x + e + 31.416, y - 47.853, z + 12.793) - noise3(x - e + 31.416, y - 47.853, z + 12.793)) * inv
	var dp1dy := (noise3(x, y + e, z) - noise3(x, y - e, z)) * inv
	out[0] = dp3dy - dp2dz
	out[1] = dp1dz - dp3dx
	out[2] = dp2dx - dp1dy
