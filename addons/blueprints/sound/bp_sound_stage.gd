@tool
class_name BpSoundStage
extends Control
## Вид над графом: карта ударов вокруг слушателя (сверху, слушатель смотрит вверх) и третьоктавный спектр с
## уровнями, всё в дБ SPL (калибровка - полная шкала «Звукового вывода»). Порт sound-editor/src/app/stage.ts.

const KIND_COLORS := ["#888888", "#5aa9e6", "#e8eef5", "#5fd0d0", "#f0a040", "#7fcf6a", "#ffe066"]
const MAP_R := 50.0
## Центры третьоктав, Гц (25 Гц … 16 кГц).
static var BANDS: Array = range(29).map(func(i: int) -> float: return 1000.0 * pow(2.0, (i - 16) / 3.0))

var player: BpSoundPlayer
var text: BpText
var bands := PackedFloat64Array()
var full_scale := 100.0
var colors := {"text": Color("#cccccc"), "dim": Color("#888888"), "line": Color("#333333"), "accent": Color("#d278c9"), "bg": Color("#111111")}


func _init(p_player: BpSoundPlayer = null, p_text: BpText = null) -> void:
	player = p_player
	text = p_text
	custom_minimum_size = Vector2(320, 180)
	clip_contents = true


func _t(key: String, fallback: String) -> String:
	return text.t(key, fallback) if text != null else fallback


func _process(_delta: float) -> void:
	if player != null and player.playing:
		bands = player.engine.bands()
	queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := size.y
	draw_rect(Rect2(Vector2.ZERO, size), colors["bg"])
	var ms := minf(h, w * 0.45)
	_draw_map(Rect2(0, 0, ms, ms))
	_draw_spectrum(Rect2(ms + 8, 0, w - ms - 8, h))


func _draw_map(r: Rect2) -> void:
	var font := get_theme_default_font()
	var c := r.get_center()
	var R := minf(r.size.x, r.size.y) / 2 - 4
	var rad := func(x: float) -> float: return R * log(1.0 + x) / log(1.0 + MAP_R)
	for ring in [1.0, 5.0, 10.0, 25.0, 50.0]:
		draw_arc(c, rad.call(ring), 0, TAU, 64, colors["line"], 1.0, true)
		if ring == 5.0 or ring == 25.0:
			var rr: float = rad.call(ring)
			draw_string(font, c + Vector2(rr * 0.71 + 2, -rr * 0.71), "%d m" % int(ring), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, colors["dim"])
	if player != null:
		var now := player.time
		for d in player.hits:
			var age: float = now - float(d[4])
			if age > 3:
				continue
			var dist := Vector2(float(d[0]), float(d[1])).length()
			var k: float = rad.call(minf(dist, MAP_R * 4)) / dist if dist > 0 else 0.0
			var p := c + Vector2(float(d[0]), float(d[1])) * k
			var kind := roundi(float(d[3]))
			var col: Color = Color(KIND_COLORS[kind]) if kind >= 0 and kind < KIND_COLORS.size() else colors["text"]
			col.a = maxf(0, 1 - age / 3) * (1.0 if kind == 6 else 0.55)
			var s: float = 7.0 if kind == 6 else maxf(0.6, minf(4, (float(d[2]) - 30) / 10))
			draw_circle(p, s, col)
		player.hits = player.hits.filter(func(d: Array) -> bool: return now - d[4] <= 3)
	# слушатель смотрит вверх (−z)
	draw_colored_polygon(PackedVector2Array([c + Vector2(0, -7), c + Vector2(-5, 5), c + Vector2(5, 5)]), colors["accent"])
	draw_string(font, Vector2(r.position.x + 4, r.end.y - 4), _t("app.mapNear", "Hits around the listener (last seconds)"), HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 8, 10, colors["dim"])


func _draw_spectrum(r: Rect2) -> void:
	var font := get_theme_default_font()
	var top := r.position.y + 62
	var bottom := r.end.y - 18
	var lo := 0.0
	var hi := 110.0
	var y_of := func(db: float) -> float: return bottom - ((clampf(db, lo, hi) - lo) / (hi - lo)) * (bottom - top)
	for db in [20, 40, 60, 80, 100]:
		var y: float = y_of.call(db)
		draw_line(Vector2(r.position.x + 26, y), Vector2(r.end.x, y), colors["line"], 1.0)
		draw_string(font, Vector2(r.position.x, y + 3), str(db), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, colors["dim"])
	var n := BANDS.size()
	var bw := (r.size.x - 28) / n
	if bands.size() == n:
		for b in n:
			var y: float = y_of.call(bands[b] + full_scale)
			draw_rect(Rect2(r.position.x + 28 + b * bw + 1, y, maxf(1, bw - 2), bottom - y), colors["accent"])
	for pair in [[2, "31"], [8, "125"], [14, "500"], [20, "2k"], [26, "8k"]]:
		draw_string(font, Vector2(r.position.x + 28 + pair[0] * bw, bottom + 12), pair[1], HORIZONTAL_ALIGNMENT_LEFT, -1, 10, colors["dim"])
	draw_string(font, Vector2(r.position.x + 28, top - 8), _t("app.spectrum", "Spectrum, dB SPL by third-octaves"), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, colors["dim"])
	var fmt := func(v: float) -> String: return "%.1f" % v if is_finite(v) and v > -50 else "—"
	var laeq := player.laeq if player != null else NAN
	var lzeq := player.lzeq if player != null else NAN
	var pk := player.peak if player != null else NAN
	var pkdb := 20 * log(pk / 2e-5) / log(10.0) if is_finite(pk) and pk > 0 else NAN
	draw_string(font, Vector2(r.position.x, r.position.y + 18), "%s %s  %s %s  %s %s" % [_t("app.lAeq", "LAeq"), fmt.call(laeq), _t("app.lZeq", "LZeq"),
		fmt.call(lzeq), _t("app.peak", "Peak"), fmt.call(pkdb)], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, colors["text"])
	var ld := player.load if player != null else 0.0
	draw_string(font, Vector2(r.position.x, r.position.y + 36), "dB SPL · %s %d %%" % [_t("app.load", "Load"), roundi(ld * 100)], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, colors["dim"])
