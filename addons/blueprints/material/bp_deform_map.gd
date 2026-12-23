@tool
class_name BpDeformMap
extends RefCounted
## Карта деформации: следы ног, колёс, колеи, вмятины и ямы, вдавленные в землю; считается на CPU (RGBA float) и
## отдаётся просмотру текстурой `uDeform`. Каналы: R - глубина (м), G - выдавленный валик (м), B - время нажатия (с),
## A - уплотнение 0..1. Карта покрывает UV 0..1 земли (METRES_PER_UV × METRES_PER_UV м), строка 0 = V 0. Штрихи
## хранятся данными (инструмент, точки, настройки): проект хранит сотни байт, карта проигрывается при открытии.
## Порт material-editor/src/deform.ts (веб): те же формы следов и числа.

const SIZE := 1024
## Сторона земли просмотра в метрах (UV 0..1).
const METRES_PER_UV := 4.0
const TOOLS := ["boots", "tyres", "rut", "dent", "dig", "smooth"]
## Самая большая глубина ямы (м): блок земли - 1 м.
const DIG_MAX := 0.95
const DEFAULT_SETTINGS := {"depth": 0.035, "rim": 0.45, "size": 1.0}
## Длина шага (м).
const STRIDE := 0.62

var data := PackedFloat32Array()
var strokes: Array = []
## Растёт с каждым изменением карты.
var revision := 0
var image: Image
var texture: ImageTexture
var _dirty := false
var _live: Variant = null


func _init() -> void:
	data.resize(SIZE * SIZE * 4)
	image = Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBAF)
	texture = ImageTexture.create_from_image(image)


func clear() -> void:
	data.fill(0.0)
	strokes.clear()
	_dirty = true
	revision += 1


## Отдать изменения текстуре (вызывать не чаще, чем нужно: 16 МБ за раз).
func upload() -> bool:
	if not _dirty:
		return false
	_dirty = false
	image.set_data(SIZE, SIZE, false, Image.FORMAT_RGBAF, data.to_byte_array())
	texture.update(image)
	return true


static func _smoothstep(a: float, b: float, x: float) -> float:
	var t := clampf((x - a) / (b - a), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


## Гладкий минимум (скруглённое объединение двух полей расстояний).
static func _smin(a: float, b: float, k: float) -> float:
	var h := clampf(0.5 + 0.5 * (b - a) / k, 0.0, 1.0)
	return b + (a - b) * h - k * h * (1.0 - h)


static func _ellipse(x: float, y: float, rx: float, ry: float) -> float:
	return (Vector2(x / rx, y / ry).length() - 1.0) * minf(rx, ry)


## Расстояние со знаком до подошвы (м), x поперёк (вправо +), y вперёд. Длина ≈ 0.29 м.
static func boot_sdf(x: float, y: float) -> float:
	var heel := _ellipse(x, y + 0.092, 0.041, 0.05)
	var fore := _ellipse(x - 0.004, y - 0.05, 0.052, 0.088)
	return _smin(heel, fore, 0.035)


## Клетки вокруг (cx, cy) м в радиусе radius м: [x0, x1, y0, y1) в текселях, обрезанные по карте.
func _bounds(cx: float, cy: float, radius: float) -> Array:
	var s := SIZE / METRES_PER_UV
	var r := [maxi(0, floori((cx - radius) * s)), mini(SIZE, ceili((cx + radius) * s)), maxi(0, floori((cy - radius) * s)), mini(SIZE, ceili((cy + radius) * s))]
	if r[0] < r[1] and r[2] < r[3]:
		_dirty = true
		revision += 1
	return r


## Нажатие: глубина (м, ≥ 0), валик (м), насколько тексель придавлен (0..1).
func _press(i: int, depth: float, rim: float, pressed: float, time: float) -> void:
	data[i] = maxf(data[i], depth)
	# новое нажатие приминает валики, на которые попало, и выдавливает свой вокруг
	data[i + 1] = maxf(data[i + 1] * (1.0 - pressed), rim * (1.0 - pressed))
	if pressed > 0.3:
		data[i + 2] = time
	data[i + 3] = maxf(data[i + 3], pressed)


## Один след ботинка в (u, v) UV, носком по angle (радианы, 0 = +V), левый или правый.
func boot(u: float, v: float, angle: float, left: bool, st: Dictionary, time: float) -> void:
	var cx := u * METRES_PER_UV
	var cy := v * METRES_PER_UV
	var k := maxf(0.2, st["size"])
	var ca := cos(angle)
	var sa := sin(angle)
	var rim_h: float = st["depth"] * st["rim"]
	var s := SIZE / METRES_PER_UV
	var b := _bounds(cx, cy, 0.22 * k)
	for yy in range(b[2], b[3]):
		var my := (yy + 0.5) / s
		for xx in range(b[0], b[1]):
			var mx := (xx + 0.5) / s
			# в систему стопы: y вперёд, x вправо (у левой - зеркально)
			var dx := mx - cx
			var dy := my - cy
			var x := (dx * ca - dy * sa) / k
			var y := (dx * sa + dy * ca) / k
			if left:
				x = -x
			var sd := boot_sdf(x, y) * k
			if sd > 0.05 * k:
				continue
			var inside := 1.0 - _smoothstep(-0.014 * k, 0.002 * k, sd)
			# грунтозацепы подошвы: шевроны поперёк, чуть мельче
			var lug := 1.0 if fposmod(y * 30.0 + absf(x) * 16.0, 1.0) < 0.5 else 0.0
			var heel_toe := 0.85 + 0.25 * _smoothstep(0.02, 0.12, absf(y + 0.02))
			var depth: float = st["depth"] * inside * heel_toe * (1.0 - 0.22 * lug * _smoothstep(-0.006, -0.016, sd))
			var out := exp(-pow((sd - 0.012 * k) / (0.012 * k), 2.0)) if sd > 0.0 else 0.0
			var push := 1.0 + 0.7 * _smoothstep(-0.05, 0.16, y)
			_press((yy * SIZE + xx) * 4, depth, rim_h * out * push, 1.0 - _smoothstep(-0.006 * k, 0.004 * k, sd), time)


## Отрезок колеи от a до b (UV), ширина в метрах; phase (м) продолжает рисунок протектора.
func _track(a: Vector2, b: Vector2, width: float, deep: float, st: Dictionary, time: float, phase: float, tread: bool) -> void:
	var pa := a * METRES_PER_UV
	var pb := b * METRES_PER_UV
	var length := pa.distance_to(pb)
	if length < 1e-5:
		return
	var t := (pb - pa) / length
	var hw := width / 2.0
	var rim_w := maxf(0.025, width * 0.22)
	var rim_h: float = st["depth"] * st["rim"] * deep
	var reach := hw + rim_w * 3.0
	var steps := maxi(1, ceili(length / (reach * 0.5)))
	var s := SIZE / METRES_PER_UV
	for k in steps:
		var t0 := float(k) / steps
		var t1 := float(k + 1) / steps
		var m0 := pa + (pb - pa) * ((t0 + t1) / 2.0)
		var bb := _bounds(m0.x, m0.y, reach + length / steps / 2.0)
		for yy in range(bb[2], bb[3]):
			var my := (yy + 0.5) / s
			for xx in range(bb[0], bb[1]):
				var mx := (xx + 0.5) / s
				var px := mx - pa.x
				var py := my - pa.y
				var proj := px * t.x + py * t.y
				var along_s := clampf(proj, 0.0, length)
				var l := -px * t.y + py * t.x
				var dl := absf(l)
				var along := proj - along_s
				var dist := Vector2(maxf(dl - hw, 0.0), along).length()
				var inside := 1.0 - _smoothstep(-0.01, 0.006, dl - hw + absf(along) * 4.0)
				if inside <= 0.0 and dist > rim_w * 3.0:
					continue
				# шашки протектора, вразбежку на двух половинах шины
				var blocks := 0.0
				if tread and fposmod((along_s + phase) / 0.075 + (0.5 if l > 0.0 else 0.0), 1.0) < 0.55:
					blocks = 1.0
				var depth: float = st["depth"] * deep * inside * (0.88 + 0.12 * blocks) * (1.0 - 0.15 * pow(dl / hw, 2.0))
				var rim := rim_h * exp(-pow((dl - hw - rim_w) / rim_w, 2.0)) if dl > hw else 0.0
				_press((yy * SIZE + xx) * 4, depth, rim, inside, time)


## Круглая вмятина в (u, v) UV.
func dent(u: float, v: float, st: Dictionary, time: float) -> void:
	var cx := u * METRES_PER_UV
	var cy := v * METRES_PER_UV
	var r := 0.12 * maxf(0.2, st["size"])
	var s := SIZE / METRES_PER_UV
	var b := _bounds(cx, cy, r * 1.8)
	for yy in range(b[2], b[3]):
		var my := (yy + 0.5) / s
		for xx in range(b[0], b[1]):
			var mx := (xx + 0.5) / s
			var d := Vector2(mx - cx, my - cy).length() / r
			var inside := 1.0 - d * d if d < 1.0 else 0.0
			var rim: float = st["depth"] * st["rim"] * exp(-pow((d - 1.15) / 0.2, 2.0)) if d > 0.9 else 0.0
			_press((yy * SIZE + xx) * 4, st["depth"] * inside * inside, rim, _smoothstep(1.0, 0.8, d), time)


## Лопата земли в (u, v) UV: каждый мазок глубже (≈ 12 см × размер) под крутыми стенками, до DIG_MAX; земля там
## рыхлая (без уплотнения) - материал показывает слои под верхом.
func dig(u: float, v: float, st: Dictionary, time: float) -> void:
	var cx := u * METRES_PER_UV
	var cy := v * METRES_PER_UV
	var k := maxf(0.2, st["size"])
	var r := 0.22 * k
	var scoop := 0.12 * k
	var s := SIZE / METRES_PER_UV
	var b := _bounds(cx, cy, r)
	for yy in range(b[2], b[3]):
		var my := (yy + 0.5) / s
		for xx in range(b[0], b[1]):
			var mx := (xx + 0.5) / s
			var w := 1.0 - _smoothstep(0.7, 1.0, Vector2(mx - cx, my - cy).length() / r)
			if w <= 0.0:
				continue
			var i := (yy * SIZE + xx) * 4
			data[i] = minf(DIG_MAX, data[i] + scoop * w)
			data[i + 1] = data[i + 1] * (1.0 - w)
			data[i + 2] = time
			data[i + 3] = data[i + 3] * (1.0 - w)


## Разгладить вокруг (u, v): следы возвращаются к нетронутой земле.
func smooth(u: float, v: float, st: Dictionary) -> void:
	var cx := u * METRES_PER_UV
	var cy := v * METRES_PER_UV
	var r := 0.25 * maxf(0.2, st["size"])
	var s := SIZE / METRES_PER_UV
	var b := _bounds(cx, cy, r)
	for yy in range(b[2], b[3]):
		var my := (yy + 0.5) / s
		for xx in range(b[0], b[1]):
			var mx := (xx + 0.5) / s
			var w := 0.35 * _smoothstep(1.0, 0.3, Vector2(mx - cx, my - cy).length() / r)
			var i := (yy * SIZE + xx) * 4
			data[i] *= 1.0 - w
			data[i + 1] *= 1.0 - w
			data[i + 3] *= 1.0 - w


# ------------------------------------------------------------------------------ штрихи

func begin(tool: String, uv: Vector2, settings: Dictionary, time: float) -> void:
	var stroke := {"tool": tool, "points": [[uv.x, uv.y]], "settings": settings.duplicate()}
	strokes.append(stroke)
	_live = {"stroke": stroke, "travelled": 0.0, "next": 0.0, "left": false, "last": uv}
	match tool:
		"dent":
			dent(uv.x, uv.y, settings, time)
		"dig":
			dig(uv.x, uv.y, settings, time)
		"smooth":
			smooth(uv.x, uv.y, settings)


func move(uv: Vector2, time: float) -> void:
	if _live == null:
		return
	var last: Vector2 = _live["last"]
	if uv.distance_to(last) * METRES_PER_UV < 0.01:
		return
	_live["stroke"]["points"].append([uv.x, uv.y])
	_segment(last, uv, time)
	_live["last"] = uv


func end(time: float = 0.0) -> Variant:
	var live: Variant = _live
	_live = null
	if live == null:
		return null
	var stroke: Dictionary = live["stroke"]
	if stroke["points"].size() < 2 and stroke["tool"] in ["boots", "tyres", "rut"]:
		# щелчок без протяжки: один след / короткий кусок колеи
		var p0: Array = stroke["points"][0]
		if stroke["tool"] == "boots":
			boot(p0[0], p0[1], 0.0, false, stroke["settings"], time)
		else:
			var p := Vector2(p0[0], p0[1] + 0.08)
			stroke["points"].append([p.x, p.y])
			_live = live
			_segment(Vector2(p0[0], p0[1]), p, time)
			_live = null
	return stroke


func is_painting() -> bool:
	return _live != null


func _segment(a: Vector2, b: Vector2, time: float) -> void:
	var live: Dictionary = _live
	var st: Dictionary = live["stroke"]["settings"]
	var dm := a.distance_to(b) * METRES_PER_UV
	var angle := atan2(b.x - a.x, b.y - a.y)
	var k := maxf(0.2, st["size"])
	match live["stroke"]["tool"]:
		"boots":
			# след каждые полшага, ноги по очереди, в стороны от линии ходьбы
			while live["next"] <= live["travelled"] + dm:
				var t: float = (live["next"] - live["travelled"]) / dm
				var p := a + (b - a) * t
				var side: float = (-1.0 if live["left"] else 1.0) * 0.09 * k / METRES_PER_UV
				boot(p.x + cos(angle) * side, p.y - sin(angle) * side, angle + (-0.08 if live["left"] else 0.08), live["left"], st, time)
				live["left"] = not live["left"]
				live["next"] += STRIDE / 2.0 * k
		"tyres":
			# машина: две колеи в 1.5 м
			var off := 0.75 * k / METRES_PER_UV
			var n := Vector2(cos(angle) * off, -sin(angle) * off)
			for sgn in [-1.0, 1.0]:
				_track(a + n * sgn, b + n * sgn, 0.2 * k, 1.0, st, time, live["travelled"], true)
		"rut":
			# одна глубокая широкая колея без протектора (сани, стёртое колесо, тропа)
			_track(a, b, 0.32 * k, 1.6, st, time, live["travelled"], false)
		"dent":
			while live["next"] <= live["travelled"] + dm:
				var t: float = (live["next"] - live["travelled"]) / dm
				var p := a + (b - a) * t
				dent(p.x, p.y, st, time)
				live["next"] += 0.18 * k
		"dig":
			while live["next"] <= live["travelled"] + dm:
				var t: float = (live["next"] - live["travelled"]) / dm
				var p := a + (b - a) * t
				dig(p.x, p.y, st, time)
				live["next"] += 0.1 * k
		"smooth":
			smooth(b.x, b.y, st)
	live["travelled"] += dm


## Карта заново из сохранённых штрихов (как старые следы: время 0).
func replay(list: Array) -> void:
	clear()
	for s in list:
		if s["points"].is_empty():
			continue
		var st: Dictionary = DEFAULT_SETTINGS.duplicate()
		st.merge(s["settings"], true)
		var p0: Array = s["points"][0]
		begin(s["tool"], Vector2(p0[0], p0[1]), st, 0.0)
		for p in s["points"].slice(1):
			move(Vector2(p[0], p[1]), 0.0)
		end()


## Убрать последний штрих (остальные - заново).
func undo() -> void:
	replay(strokes.slice(0, -1).duplicate(true))


## Годные штрихи из сохранённых данных (испорченное отбрасывается).
static func revive(raw: Variant) -> Array:
	var out: Array = []
	if not (raw is Array):
		return out
	for r in raw:
		if not (r is Dictionary) or not (r.get("tool") in TOOLS) or not (r.get("points") is Array):
			continue
		var points: Array = r["points"].filter(func(p: Variant) -> bool:
			return p is Array and p.size() == 2 and p.all(func(x: Variant) -> bool: return (x is float or x is int) and is_finite(float(x))))
		points = points.map(func(p: Array) -> Array: return [float(p[0]), float(p[1])])
		var st: Dictionary = r.get("settings") if r.get("settings") is Dictionary else {}
		var num := func(v: Variant, d: float) -> float: return float(v) if (v is float or v is int) and is_finite(float(v)) else d
		if not points.is_empty():
			out.append({"tool": r["tool"], "points": points, "settings": {
				"depth": num.call(st.get("depth"), DEFAULT_SETTINGS["depth"]), "rim": num.call(st.get("rim"), DEFAULT_SETTINGS["rim"]),
				"size": num.call(st.get("size"), DEFAULT_SETTINGS["size"])}})
	return out
