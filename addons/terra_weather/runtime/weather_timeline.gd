@tool
class_name WeatherTimeline
extends Control
## WS4: шкала погоды ±48 ч (панель «Погода» и панель в игре): графики давления, ветра (у земли и порывы), осадков
## (столбики, цвет - дождь / снег / град, молнии - жёлтым) и облаков по ярусам (верхний, средний, нижний,
## вертикального развития - полосы, гуще - больше покрытие); линия «сейчас» и курсор «смотреть на». Щелчок или
## протяжка мышью - offset_picked(часы от сейчас). Данные - TerraWeather.timeline() (кэш), обновление раз в секунду.

signal offset_picked(hours: float)

const ROWS := ["Давление", "Ветер", "Осадки", ""]
## Ярусы облаков: ключ timeline(), подпись.
const TIERS := [["high", "Обл. верх"], ["mid", "Обл. сред"], ["low", "Обл. низ"], ["vertical", "Обл. верт"]]
const LEFT := 64.0
const BOTTOM := 16.0

var weather: Node = null              ## TerraWeather
var from_h := -48.0
var to_h := 48.0
var step := 1.0
var samples: Array = []
var _t := 1.0
var _drag := false


func _init() -> void:
	custom_minimum_size = Vector2(240, 200)
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true


func _process(delta: float) -> void:
	_t += delta
	if _t >= 1.0 and is_visible_in_tree():
		_t = 0.0
		refresh()


## Взять данные у погоды и перерисовать.
func refresh() -> void:
	if weather != null and is_instance_valid(weather) and weather.is_inside_tree():
		samples = weather.call("timeline", from_h, to_h, step)
	else:
		samples = []
	queue_redraw()


## X на графике для часов от сейчас.
func x_of(h: float) -> float:
	var w := maxf(size.x - LEFT - 4.0, 10.0)
	return LEFT + (h - from_h) / maxf(to_h - from_h, 1e-3) * w


## Часы от сейчас по X.
func hours_at(x: float) -> float:
	var w := maxf(size.x - LEFT - 4.0, 10.0)
	return clampf(from_h + (x - LEFT) / w * (to_h - from_h), from_h, to_h)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		_drag = (event as InputEventMouseButton).pressed
		if _drag:
			offset_picked.emit(snappedf(hours_at((event as InputEventMouseButton).position.x), 0.25))
		accept_event()
	elif event is InputEventMouseMotion and _drag:
		offset_picked.emit(snappedf(hours_at((event as InputEventMouseMotion).position.x), 0.25))
		accept_event()


func _row_rect(i: int) -> Rect2:
	var h := size.y - BOTTOM
	var rh := [0.24, 0.22, 0.2, 0.34]
	var y := 0.0
	for k in i:
		y += float(rh[k]) * h
	return Rect2(LEFT, y + 2.0, size.x - LEFT - 4.0, float(rh[i]) * h - 4.0)


func _draw() -> void:
	var font := ThemeDB.fallback_font
	var fs := 11
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.08, 0.09, 0.11, 0.85))
	for i in ROWS.size():
		var r := _row_rect(i)
		draw_rect(r, Color(1, 1, 1, 0.04))
		if ROWS[i] != "":
			draw_string(font, Vector2(4, r.position.y + 12), ROWS[i], HORIZONTAL_ALIGNMENT_LEFT, LEFT - 6, fs, Color(0.8, 0.84, 0.9))
	# сетка: каждые 6 ч, подписи - время суток
	var n0: float = weather.call("now") if weather != null and is_instance_valid(weather) and weather.is_inside_tree() else 0.0
	var h0 := ceilf((n0 + from_h) / 6.0) * 6.0 - n0
	var h := h0
	while h <= to_h:
		var x := x_of(h)
		var tod := fposmod(n0 + h, 24.0)
		var midnight := absf(tod) < 0.01 or absf(tod - 24.0) < 0.01
		draw_line(Vector2(x, 0), Vector2(x, size.y - BOTTOM), Color(1, 1, 1, 0.16 if midnight else 0.07))
		draw_string(font, Vector2(x - 8, size.y - 3), "%02d" % roundi(tod) if not midnight else "0", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.7, 0.74, 0.8))
		h += 6.0
	if samples.size() >= 2:
		_draw_pressure(_row_rect(0), font, fs)
		_draw_wind(_row_rect(1), font, fs)
		_draw_precip(_row_rect(2), font, fs)
		_draw_clouds(_row_rect(3), font, fs)
	# сейчас и «смотреть на»
	var xn := x_of(0.0)
	draw_line(Vector2(xn, 0), Vector2(xn, size.y - BOTTOM), Color(1, 1, 1, 0.55), 1.0)
	var off: float = weather.get("preview_offset") if weather != null and is_instance_valid(weather) else 0.0
	if absf(off) > 1e-3:
		var xo := x_of(off)
		draw_line(Vector2(xo, 0), Vector2(xo, size.y - BOTTOM), Color(1.0, 0.8, 0.3, 0.9), 2.0)


func _poly(r: Rect2, key: String, lo: float, hi: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for s in samples:
		var v := float(s[key])
		pts.append(Vector2(x_of(float(s["dt"])), r.end.y - clampf((v - lo) / maxf(hi - lo, 1e-3), 0.0, 1.0) * r.size.y))
	return pts


func _draw_pressure(r: Rect2, font: Font, fs: int) -> void:
	var lo := INF
	var hi := -INF
	for s in samples:
		lo = minf(lo, float(s["pressure"]))
		hi = maxf(hi, float(s["pressure"]))
	var mid := (lo + hi) * 0.5
	var half := maxf((hi - lo) * 0.5 + 2.0, 8.0)
	lo = mid - half
	hi = mid + half
	draw_polyline(_poly(r, "pressure", lo, hi), Color(0.55, 0.8, 1.0), 1.5, true)
	draw_string(font, Vector2(4, r.end.y - 2), "%d–%d" % [roundi(lo), roundi(hi)], HORIZONTAL_ALIGNMENT_LEFT, LEFT - 6, fs - 1, Color(0.6, 0.65, 0.7))


func _draw_wind(r: Rect2, font: Font, fs: int) -> void:
	var hi := 12.0
	for s in samples:
		hi = maxf(hi, float(s["gust"]))
	hi = ceilf(hi / 5.0) * 5.0
	draw_polyline(_poly(r, "gust", 0.0, hi), Color(0.95, 0.6, 0.4, 0.6), 1.0, true)
	draw_polyline(_poly(r, "wind", 0.0, hi), Color(0.95, 0.75, 0.45), 1.5, true)
	draw_string(font, Vector2(4, r.end.y - 2), "0–%d м/с" % roundi(hi), HORIZONTAL_ALIGNMENT_LEFT, LEFT - 6, fs - 1, Color(0.6, 0.65, 0.7))


func _draw_precip(r: Rect2, font: Font, fs: int) -> void:
	var hi := 4.0
	for s in samples:
		hi = maxf(hi, float(s["precip"]))
	var bw := maxf((x_of(step) - x_of(0.0)) - 1.0, 1.0)
	for s in samples:
		var p := float(s["precip"])
		var x := x_of(float(s["dt"]))
		if float(s["lightning"]) > 0.3:
			draw_rect(Rect2(x - bw * 0.5, r.position.y, bw, 3.0), Color(1.0, 0.9, 0.3, clampf(float(s["lightning"]) / 4.0, 0.3, 1.0)))
		if p <= 0.02:
			continue
		var hgt := sqrt(clampf(p / hi, 0.0, 1.0)) * r.size.y
		var c := {"snow": Color(0.92, 0.95, 1.0), "hail": Color(0.75, 0.6, 1.0)}.get(str(s["kind"]), Color(0.35, 0.65, 1.0))
		draw_rect(Rect2(x - bw * 0.5, r.end.y - hgt, bw, hgt), c)
	draw_string(font, Vector2(4, r.end.y - 2), "до %.0f мм/ч" % hi, HORIZONTAL_ALIGNMENT_LEFT, LEFT - 6, fs - 1, Color(0.6, 0.65, 0.7))


func _draw_clouds(r: Rect2, font: Font, fs: int) -> void:
	var bh := r.size.y / TIERS.size()
	var bw := maxf(x_of(step) - x_of(0.0), 1.0)
	var cols := [Color(0.8, 0.88, 1.0), Color(0.72, 0.78, 0.88), Color(0.6, 0.64, 0.7), Color(1.0, 1.0, 1.0)]
	for k in TIERS.size():
		var y := r.position.y + k * bh
		draw_string(font, Vector2(4, y + bh * 0.5 + 4), str(TIERS[k][1]), HORIZONTAL_ALIGNMENT_LEFT, LEFT - 6, fs - 1, Color(0.8, 0.84, 0.9))
		for s in samples:
			var c := float(s[TIERS[k][0]])
			if c <= 0.02:
				continue
			var col: Color = cols[k]
			col.a = clampf(c, 0.0, 1.0) * 0.9
			draw_rect(Rect2(x_of(float(s["dt"])) - bw * 0.5, y + 1.0, bw, bh - 2.0), col)
