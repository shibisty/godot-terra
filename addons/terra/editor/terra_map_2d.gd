@tool
extends VBoxContainer
## Раздел 22: экран «Terra» → вкладка «Карта» — вся карта сверху. Картинки тайлов (C++ relief_image: гипсометрия + отмывка +
## горизонтали; режимы — зоны, поверхности, наносы) строятся в фоне на уровне пирамиды, при котором тайл занимает
## 256–512 пикселей; пока нет своей — рисуется кусок более грубой. Поверх — области (контуры, правило цветом),
## камера 3D-вида. Инструменты: «Выбор» (клик — выделить область; тянуть — двигать; угловые ручки — масштаб,
## круглая сверху — поворот; квадратики точек — править контур), «Перо» (как в 3D), «Кисть» (текущая кисть панели
## Terra: Ctrl — наоборот, Shift — сгладить). Колесо — масштаб, СКМ / ПКМ / Пробел+ЛКМ — сдвиг, F — показать всё.

enum Tool { SELECT, PEN, BRUSH }
const MODE_NAMES := ["Рельеф", "Отмывка", "Зоны (с T5)", "Поверхности (с T5)", "Наносы"]
const MAX_TEX := 400
const BATCH := 6

var view_center := Vector2.ZERO    ## мировые м
var mpp := 8.0                     ## м на пиксель
var tool := Tool.SELECT
var mode := 0
var contour := 0.0                 ## шаг горизонталей, м (0 — авто)
var hmin := 0.0
var hmax := 800.0
var _range_set := false

var _canvas: Control
var _status: Label
var _mode_btn: OptionButton
var _tool_btns: Array = []
var _contour_spin: SpinBox
var _tex := {}                     ## ключ → ImageTexture
var _tex_order: Array = []
var _want := {}                    ## ключ → true (нужна картинка)
var _task := -1
var _result: Array = []
var _mutex := Mutex.new()
var _epoch := 0                    ## смена режима / диапазона — старые результаты не принимать
var _world: TerraWorld = null
var _terrain: TerraTerrain = null
var last_level := 0
var built_tiles := 0

# ввод
var _pan_from: Variant = null
var _drag := ""                    ## "move" / "scale" / "rotate" / "anchor" / "handle" / "pen" / "brush"
var _drag_area: TerraArea = null
var _drag_t0 := Transform3D()
var _drag_p0 := Vector2.ZERO       ## мировая точка начала
var _drag_idx := -1
var _drag_state: Array = []
var _mouse := Vector2.ZERO
var _space := false


func _ready() -> void:
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var bar := HBoxContainer.new()
	add_child(bar)
	var grp := ButtonGroup.new()
	for i in 3:
		var b := Button.new()
		b.text = ["Выбор", "Перо", "Кисть"][i]
		b.toggle_mode = true
		b.button_group = grp
		b.button_pressed = i == tool
		b.toggled.connect(func(on: bool):
			if on:
				tool = i
				_canvas.queue_redraw())
		bar.add_child(b)
		_tool_btns.append(b)
	bar.add_child(VSeparator.new())
	_mode_btn = OptionButton.new()
	for m in MODE_NAMES:
		_mode_btn.add_item(m)
	_mode_btn.item_selected.connect(func(i: int): set_mode(i))
	bar.add_child(_mode_btn)
	var cl := Label.new()
	cl.text = "Горизонтали, м"
	bar.add_child(cl)
	_contour_spin = SpinBox.new()
	_contour_spin.min_value = 0
	_contour_spin.max_value = 1000
	_contour_spin.step = 1
	_contour_spin.tooltip_text = "0 — авто по масштабу"
	_contour_spin.value_changed.connect(func(v: float):
		contour = v
		invalidate_all())
	bar.add_child(_contour_spin)
	bar.add_child(_mk_button("Показать всё (F)", fit_all))
	bar.add_child(_mk_button("К камере 3D", center_on_camera))
	bar.add_child(_mk_button("Цвета по виду", func():
		fit_range()
		invalidate_all()))
	_canvas = Control.new()
	_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas.clip_contents = true
	_canvas.focus_mode = Control.FOCUS_ALL
	_canvas.mouse_default_cursor_shape = Control.CURSOR_CROSS
	_canvas.draw.connect(_draw_map)
	_canvas.gui_input.connect(_input_map)
	add_child(_canvas)
	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 11)
	add_child(_status)
	set_process(true)


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func _mk_button(t: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.pressed.connect(cb)
	return b


func main_plugin() -> Object:
	return Engine.get_meta(&"terra_plugin") if Engine.has_meta(&"terra_plugin") else null


## Рельеф для карты: выделенный в плагине, иначе первый в сцене.
func find_terrain() -> TerraTerrain:
	var p = main_plugin()
	var t: TerraTerrain = p.terrain() if p != null else null
	if t == null and Engine.is_editor_hint():
		var root := EditorInterface.get_edited_scene_root()
		if root != null:
			t = _first_terrain(root)
	return t


func _first_terrain(n: Node) -> TerraTerrain:
	if n is TerraTerrain:
		return n
	for c in n.get_children():
		var r := _first_terrain(c)
		if r != null:
			return r
	return null


## Вкладку открыли — подхватить рельеф.
func activate() -> void:
	set_terrain(find_terrain())


func set_terrain(t: TerraTerrain) -> void:
	_terrain = t
	set_world(t.world if t != null else null)


func set_world(w: TerraWorld) -> void:
	if w == _world:
		return
	if _world != null:
		if _world.tile_changed.is_connected(_on_tile_changed):
			_world.tile_changed.disconnect(_on_tile_changed)
			_world.tile_layers_changed.disconnect(_on_tile_changed)
	_world = w
	_clear()
	if _world != null:
		_world.tile_changed.connect(_on_tile_changed)
		_world.tile_layers_changed.connect(_on_tile_changed)
		if not _range_set:
			fit_all()


func _clear() -> void:
	_tex.clear()
	_tex_order.clear()
	_want.clear()
	_epoch += 1


func invalidate_all() -> void:
	_clear()
	if _canvas:
		_canvas.queue_redraw()


func set_mode(m: int) -> void:
	mode = m
	if _mode_btn and _mode_btn.selected != m:
		_mode_btn.select(m)
	invalidate_all()


func _on_tile_changed(t: TerraTile) -> void:
	var k := t.key()
	if _tex.has(k):
		_want[k] = true       # прежняя остаётся до готовности новой
	if _canvas:
		_canvas.queue_redraw()


# ---------------- координаты ----------------

func canvas_size() -> Vector2:
	return _canvas.size if _canvas != null and _canvas.size != Vector2.ZERO else Vector2(1024, 768)


func to_world(p: Vector2) -> Vector2:
	return view_center + (p - canvas_size() * 0.5) * mpp


func to_screen(w: Vector2) -> Vector2:
	return (w - view_center) / mpp + canvas_size() * 0.5


## Уровень пирамиды для масштаба: отсчёт ≈ пиксель (тайл 256–512 пикселей).
func level_for(p_mpp: float) -> int:
	if _world == null:
		return 0
	var lv := ceili(log(maxf(p_mpp / _world.spacing, 1e-9)) / log(2.0) - 1e-6)
	return clampi(lv, 0, _world.levels - 1)


func visible_rect() -> Rect2:
	var s := canvas_size()
	return Rect2(to_world(Vector2.ZERO), s * mpp)


## Ключи тайлов уровня, видимых на холсте.
func visible_keys(lv: int) -> Array:
	var r := visible_rect()
	var ts := _world.tile_size(lv)
	var out := []
	for tz in range(floori(r.position.y / ts), floori(r.end.y / ts) + 1):
		for tx in range(floori(r.position.x / ts), floori(r.end.x / ts) + 1):
			out.append(TerraWorld.make_key(lv, tx, tz))
	return out


func zoom_at(screen_p: Vector2, k: float) -> void:
	var w := to_world(screen_p)
	mpp = clampf(mpp * k, 0.05, 20000.0)
	view_center += w - to_world(screen_p)
	_canvas.queue_redraw()


func show_rect(r: Rect2) -> void:
	if r.size.x <= 0.0 or r.size.y <= 0.0:
		return
	view_center = r.get_center()
	var s := canvas_size()
	mpp = maxf(r.size.x / maxf(s.x - 40.0, 64.0), r.size.y / maxf(s.y - 40.0, 64.0))
	if _canvas:
		_canvas.queue_redraw()


## Границы мира: остров — его квадрат; иначе сохранённые тайлы самого грубого уровня с данными; иначе 4 км.
func world_bounds() -> Rect2:
	if _world == null:
		return Rect2(-2000, -2000, 4000, 4000)
	var g = _world.generator
	if g != null and g.is_island():
		var c := Vector2(float(g.params.get("center_x", 0.0)), float(g.params.get("center_z", 0.0)))
		var s := float(TerraIslandField.SIZE)
		return Rect2(c - Vector2(s, s) * 0.5, Vector2(s, s))
	if _world.store != null:
		for lv in range(_world.levels - 1, -1, -1):
			var tl: Array[Vector2i] = _world.store.list_tiles(lv)
			if tl.is_empty():
				continue
			var ts := _world.tile_size(lv)
			var r := Rect2(Vector2(tl[0]) * ts, Vector2(ts, ts))
			for c in tl:
				r = r.merge(Rect2(Vector2(c) * ts, Vector2(ts, ts)))
			return r
	return Rect2(-2000, -2000, 4000, 4000)


func fit_all() -> void:
	show_rect(world_bounds())
	if not _range_set:
		fit_range()


## Диапазон цветов гипсометрии — по высотам тайлов грубого уровня в виде (с диска / генератора).
func fit_range() -> void:
	if _world == null:
		return
	var lv := mini(level_for(mpp) + 1, _world.levels - 1)
	var lo := INF
	var hi := -INF
	var keys := visible_keys(lv)
	for i in mini(keys.size(), 16):
		var k: int = keys[i]
		var t := _world.cached(lv, TerraWorld.key_x(k), TerraWorld.key_z(k))
		if t == null:
			t = _world.load_tile(lv, TerraWorld.key_x(k), TerraWorld.key_z(k))
		if t != null and t.has_data:
			lo = minf(lo, t.hmin)
			hi = maxf(hi, t.hmax)
	if lo < hi:
		var wl := _water()
		hmin = maxf(lo, wl) if wl > -1e8 else lo
		hmax = hi
		_range_set = true


var water_override := NAN          ## уровень воды карты, если у рельефа не задан (остров — 0)


func _water() -> float:
	if _terrain != null and _terrain.water_level > -10000.0:
		return _terrain.water_level
	if not is_nan(water_override):
		return water_override
	if _world != null and _world.generator != null and _world.generator.is_island():
		return 0.0
	return -1.0e9


func center_on_camera() -> void:
	var c = _cam3d()
	if c == null:
		return
	view_center = Vector2(c[0], c[2])
	_canvas.queue_redraw()


## Камера 3D-вида редактора в мировых координатах [x, y, z, угол] или null.
func _cam3d() -> Variant:
	if not Engine.is_editor_hint():
		return null
	var vp := EditorInterface.get_editor_viewport_3d(0)
	var cam := vp.get_camera_3d() if vp != null else null
	if cam == null:
		return null
	var p := cam.global_position
	var w := _terrain.local_to_world(p) if _terrain != null else PackedFloat64Array([p.x, p.y, p.z])
	var f := -cam.global_transform.basis.z
	return [w[0], w[1], w[2], atan2(f.x, -f.z)]


# ---------------- картинки тайлов ----------------

func _process(_d: float) -> void:
	if not is_visible_in_tree():
		return
	if _terrain != null and not is_instance_valid(_terrain):
		set_terrain(null)
	if _terrain == null or _terrain.world != _world:
		var t := find_terrain()
		if t != _terrain or (t != null and t.world != _world):
			set_terrain(t)
	poll()


## Забрать готовые картинки, запустить следующую пачку (фон).
func poll() -> void:
	_mutex.lock()
	var res := _result
	_result = []
	_mutex.unlock()
	if not res.is_empty():
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		if res[0] == _epoch:
			var keys: Array = res[1]
			var imgs: Array = res[2]
			for i in keys.size():
				if imgs[i] == null:
					continue
				var k: int = keys[i]
				if not _tex.has(k):
					_tex_order.append(k)
				_tex[k] = ImageTexture.create_from_image(imgs[i])
				built_tiles += 1
			while _tex_order.size() > MAX_TEX:
				_tex.erase(_tex_order.pop_front())
			_canvas.queue_redraw()
	if _task < 0 and not _want.is_empty() and _world != null:
		_dispatch()


func _dispatch() -> void:
	var core := TerraNative.core()
	if core == null or not core.has_method("relief_image"):
		_want.clear()
		return
	var lv_now := level_for(mpp)
	var jobs := []
	var keys := []
	for k in _want.keys():
		# не видимые / не того уровня (масштаб сменился) — забыть
		var lv := TerraWorld.key_level(k)
		if lv < lv_now or lv > lv_now + 2:
			_want.erase(k)
			continue
		_want.erase(k)
		jobs.append(_job_for(k))
		keys.append(k)
		if jobs.size() >= BATCH:
			break
	if jobs.is_empty():
		return
	var ep := _epoch
	var w := _world
	_task = WorkerThreadPool.add_task(func() -> void:
		var out := []
		for j in jobs:
			out.append(build_image(w, j))
		_mutex.lock()
		_result = [ep, keys, out]
		_mutex.unlock(), false, "terra map")


## Данные для картинки тайла (главный поток: кэш мира, зоны). Тайл не в кэше — загрузит фон.
func _job_for(k: int) -> Dictionary:
	var lv := TerraWorld.key_level(k)
	var x := TerraWorld.key_x(k)
	var z := TerraWorld.key_z(k)
	var j := {"level": lv, "x": x, "z": z, "tile": _world.cached(lv, x, z), "params": _params(lv), "layers": {}}
	# зоны и правила поверхностей (режимы «Зоны», «Поверхности») вернутся с материалами (T5)
	var zones = null
	if mode == 2 and zones != null and zones.covers_level(lv):
		var info = zones.get_info(lv, x, z)
		if info != null:
			j["layers"]["info"] = info
		j["layers"]["zone_colors"] = zones.zone_set.colors()
	elif mode == 3:
		if zones != null and zones.covers_level(lv):
			var rc = zones.get_control(lv, x, z)
			if rc != null:
				j["layers"]["rules"] = rc
		j["layers"]["surface_colors"] = surface_colors()
	return j


func surface_colors() -> PackedColorArray:
	var out := PackedColorArray()
	var lib = null                   ## TerraSurfaceLibrary — с материалами (T5)
	if lib == null:
		return out
	if lib.albedo_array == null:
		lib.build()
	var c: PackedVector4Array = lib.shader_params()["c"]
	for i in lib.count():
		out.append(Color(c[i].x, c[i].y, c[i].z))
	return out


func _params(lv: int) -> Dictionary:
	var sp := _world.spacing_at(lv)
	var ct := contour
	if ct <= 0.0:
		# авто: ~ 6–12 пикселей между горизонталями на склоне 20°
		ct = _nice(mpp * 3.0)
	return {"mode": mode, "spacing": sp, "hmin": hmin, "hmax": hmax, "water": _water(), "contour": ct,
		"exag": 1.0 + clampf(log(sp) / log(2.0) * 0.15, 0.0, 1.0), "sed_range": 1.0}


static func _nice(v: float) -> float:
	var p := pow(10.0, floorf(log(maxf(v, 1e-6)) / log(10.0)))
	for m in [1.0, 2.0, 5.0, 10.0]:
		if v <= m * p:
			return m * p
	return 10.0 * p


## Картинка тайла (фон или тест): Image RGBA8 или null.
static func build_image(w: TerraWorld, j: Dictionary) -> Variant:
	var t: TerraTile = j.get("tile")
	if t == null:
		t = w.load_tile(j["level"], j["x"], j["z"])
	if t == null or t.heights.size() != w.n * w.n:
		return null
	var layers: Dictionary = j.get("layers", {}).duplicate()
	if not t.control.is_empty():
		layers["control"] = t.control
	if not t.sediment.is_empty():
		layers["sediment"] = t.sediment
	var data: PackedByteArray = TerraNative.core().call("relief_image", t.heights, w.n, j["params"], layers)
	if data.is_empty():
		return null
	return Image.create_from_data(w.n, w.n, false, Image.FORMAT_RGBA8, data)


# ---------------- рисование ----------------

func _draw_map() -> void:
	var cv := _canvas
	cv.draw_rect(Rect2(Vector2.ZERO, cv.size), Color(0.11, 0.12, 0.14))
	if _world == null:
		cv.draw_string(get_theme_default_font(), Vector2(20, 30), "Нет рельефа: выделите TerraTerrain в сцене.",
			HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.8, 0.8, 0.8))
		return
	var lv := level_for(mpp)
	last_level = lv
	var ts := _world.tile_size(lv)
	var m := _world.n - 1
	for k in visible_keys(lv):
		var x := TerraWorld.key_x(k)
		var z := TerraWorld.key_z(k)
		# картинка: n отсчётов от угла тайла, пиксель — ячейка с центром в отсчёте
		var sp := _world.spacing_at(lv)
		var r := Rect2(to_screen(Vector2(x * ts - sp * 0.5, z * ts - sp * 0.5)), Vector2(ts + sp, ts + sp) / mpp)
		var tex: ImageTexture = _tex.get(k)
		if tex != null:
			cv.draw_texture_rect(tex, r, false)
			continue
		_want[k] = true
		# пока нет — кусок грубее
		for up in range(1, 5):
			var plv := lv + up
			if plv >= _world.levels:
				break
			var pk := TerraWorld.make_key(plv, x >> up, z >> up)
			var pt: ImageTexture = _tex.get(pk)
			if pt == null:
				continue
			var sub := float(m) / float(1 << up)
			var src := Rect2((x - ((x >> up) << up)) * sub, (z - ((z >> up) << up)) * sub, sub + 1.0, sub + 1.0)
			cv.draw_texture_rect_region(pt, r, src)
			break
		if lv + 2 < _world.levels:
			var gk := TerraWorld.make_key(lv + 2, x >> 2, z >> 2)
			if not _tex.has(gk):
				_want[gk] = true
	_draw_areas(cv)
	_draw_camera(cv)
	_draw_cursor(cv)
	_draw_scale(cv)
	_status.text = "Уровень %d (шаг %.0f м), %.2f м/пикс, центр (%.0f, %.0f) | тайлов картинок %d, в очереди %d | %s" % [
		lv, _world.spacing_at(lv), mpp, view_center.x, view_center.y, _tex.size(), _want.size(), _hint_text()]


func _hint_text() -> String:
	match tool:
		Tool.SELECT:
			return "Выбор: клик — область, тянуть — двигать, углы — масштаб, кружок — поворот, точки — контур"
		Tool.PEN:
			return "Перо: клик — точка, тянуть — кривая, клик в первую / Enter — замкнуть, Backspace, Esc"
		_:
			return "Кисть: ЛКМ — мазок (кисть панели Terra), Ctrl — наоборот, Shift — сгладить"


func _areas() -> Array:
	return _terrain.areas() if _terrain != null else []


func _selected_area() -> TerraArea:
	var p = main_plugin()
	var a = p.area() if p != null else null
	return a if a != null and a.terrain() == _terrain else null


func _area_color(a: TerraArea) -> Color:
	match a.kind:
		TerraArea.Kind.ZONE:
			var zs = _terrain.get(&"zone_set")      ## TerraZoneSet — с материалами (T5)
			var i: int = zs.index_of(a.zone_id) if zs != null else -1
			if i >= 0:
				var cols: PackedColorArray = zs.colors()
				return cols[i] if i < cols.size() else Color.ORANGE
			return Color.ORANGE
		TerraArea.Kind.WET:
			return Color(0.3, 0.6, 1.0)
		TerraArea.Kind.ROCK:
			return Color(0.7, 0.7, 0.7)
	return Color(1.0, 0.85, 0.2)


func _draw_areas(cv: Control) -> void:
	var sel := _selected_area()
	for a in _areas():
		var wp: PackedVector2Array = a.world_polygon(maxf(0.25, mpp))
		if wp.size() < 2:
			continue
		var sp := PackedVector2Array()
		for p in wp:
			sp.append(to_screen(p))
		var col := _area_color(a)
		if a.closed and sp.size() >= 3 and a.kind != TerraArea.Kind.SELECTION:
			var tri := Geometry2D.triangulate_polygon(sp)
			if not tri.is_empty():
				cv.draw_colored_polygon(sp, Color(col, 0.18))
		var line := sp.duplicate()
		if a.closed:
			line.append(sp[0])
		cv.draw_polyline(line, col if a != sel else Color(1, 1, 1), 2.0 if a == sel else 1.4, true)
		if a == sel:
			_draw_selection(cv, a)


## Ручки выделенной: углы рамки (масштаб), кружок над рамкой (поворот), точки и ручки кривых.
func _draw_selection(cv: Control, a: TerraArea) -> void:
	var h := _handles(a)
	for i in 4:
		cv.draw_rect(Rect2(h["corners"][i] - Vector2(5, 5), Vector2(10, 10)), Color(1, 1, 1), false, 1.5)
	cv.draw_line(h["top"], h["rot"], Color(1, 1, 1, 0.6), 1.0)
	cv.draw_circle(h["rot"], 6.0, Color(1, 1, 1), false, 1.5)
	cv.draw_circle(h["pivot"], 3.0, Color(1, 0.5, 0.2))
	var wt := a.world_transform()
	for i in a.point_count():
		var p := _local_to_screen(wt, a.anchors[i])
		for hv in [a.handle_in(i), a.handle_out(i)]:
			if hv != Vector2.ZERO:
				var q := _local_to_screen(wt, a.anchors[i] + hv)
				cv.draw_line(p, q, Color(0.6, 0.85, 1.0, 0.8), 1.0)
				cv.draw_circle(q, 3.5, Color(0.6, 0.85, 1.0))
		cv.draw_rect(Rect2(p - Vector2(3.5, 3.5), Vector2(7, 7)), Color(1, 0.9, 0.3) if i > 0 else Color(1, 0.4, 0.3))


func _local_to_screen(wt: Transform3D, p: Vector2) -> Vector2:
	var w := wt * Vector3(p.x, 0.0, p.y)
	return to_screen(Vector2(w.x, w.z))


func _screen_to_local(a: TerraArea, s: Vector2) -> Vector2:
	var w := to_world(s)
	var wt := a.world_transform()
	var l := wt.affine_inverse() * Vector3(w.x, wt.origin.y, w.y)
	return Vector2(l.x, l.z)


func _handles(a: TerraArea) -> Dictionary:
	var r := a.world_rect()
	var c := [to_screen(r.position), to_screen(Vector2(r.end.x, r.position.y)), to_screen(r.end),
		to_screen(Vector2(r.position.x, r.end.y))]
	var top: Vector2 = (c[0] + c[1]) * 0.5
	var wt := a.world_transform()
	return {"corners": c, "top": top, "rot": top - Vector2(0, 22), "pivot": to_screen(Vector2(wt.origin.x, wt.origin.z))}


func _draw_camera(cv: Control) -> void:
	var c = _cam3d()
	if c == null:
		return
	var p := to_screen(Vector2(c[0], c[2]))
	var ang: float = c[3]
	var d := Vector2(sin(ang), -cos(ang))
	var sd := Vector2(-d.y, d.x)
	cv.draw_colored_polygon(PackedVector2Array([p, p + d * 26 + sd * 12, p + d * 26 - sd * 12]), Color(1, 1, 1, 0.25))
	cv.draw_circle(p, 4.0, Color(1, 1, 1))


func _draw_cursor(cv: Control) -> void:
	if tool != Tool.BRUSH:
		return
	var p = main_plugin()
	if p == null or p.brush == null:
		return
	cv.draw_arc(_mouse, p.brush.radius / mpp, 0, TAU, 48, Color(1, 0.85, 0.2), 1.5, true)


func _draw_scale(cv: Control) -> void:
	var L := _nice(mpp * 120.0)
	var px := L / mpp
	var o := Vector2(16, cv.size.y - 18)
	cv.draw_line(o, o + Vector2(px, 0), Color(1, 1, 1), 2.0)
	cv.draw_string(get_theme_default_font(), o + Vector2(0, -5), ("%.0f м" % L) if L < 1000.0 else ("%.1f км" % (L / 1000.0)),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1))


# ---------------- ввод ----------------

func _unhandled_key_input(_e: InputEvent) -> void:
	pass


func _input_map(e: InputEvent) -> void:
	if e is InputEventMouseMotion:
		_mouse = (e as InputEventMouseMotion).position
	if e is InputEventKey:
		_key(e as InputEventKey)
		return
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		_canvas.grab_focus()
		if mb.pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			var p = main_plugin()
			if tool == Tool.BRUSH and mb.ctrl_pressed and p != null:
				p.brush.radius = clampf(p.brush.radius * (1.15 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.15), 0.5, 20000.0)
				if p._dock:
					p._dock.sync_from_brush()
			else:
				zoom_at(mb.position, 1.0 / 1.2 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.2)
			_canvas.accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_MIDDLE or mb.button_index == MOUSE_BUTTON_RIGHT \
				or (mb.button_index == MOUSE_BUTTON_LEFT and _space):
			_pan_from = mb.position if mb.pressed else null
			_canvas.accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_press(mb)
			else:
				_release()
			_canvas.accept_event()
			_canvas.queue_redraw()
		return
	if e is InputEventMouseMotion:
		var mm := e as InputEventMouseMotion
		if _pan_from != null:
			view_center -= (mm.position - (_pan_from as Vector2)) * mpp
			_pan_from = mm.position
			_canvas.queue_redraw()
			return
		if _drag != "":
			_motion(mm)
		_canvas.queue_redraw()


func _key(k: InputEventKey) -> void:
	if k.keycode == KEY_SPACE:
		_space = k.pressed
		return
	if not k.pressed or k.echo:
		return
	if k.keycode == KEY_F:
		fit_all()
	elif tool == Tool.PEN:
		var a := _selected_area()
		var p = main_plugin()
		if a == null or p == null:
			return
		if k.keycode == KEY_BACKSPACE:
			var b: Array = p._area_state(a)
			a.remove_last_point()
			a.closed = false
			p._area_commit(a, "Terra: перо — убрать точку", b)
		elif k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER:
			if a.point_count() >= 3:
				var b2: Array = p._area_state(a)
				a.closed = true
				p._area_commit(a, "Terra: перо — замкнуть", b2)
		elif k.keycode == KEY_ESCAPE:
			_select_node(_terrain)
	_canvas.queue_redraw()


func _select_node(n: Node) -> void:
	if not Engine.is_editor_hint() or n == null:
		return
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(n)


## Область под точкой экрана (сверху — последняя), с приоритетом выделенной.
func area_at(s: Vector2) -> TerraArea:
	var w := to_world(s)
	var best: TerraArea = null
	for a in _areas():
		var wp: PackedVector2Array = a.world_polygon(maxf(0.25, mpp))
		if wp.size() >= 3 and Geometry2D.is_point_in_polygon(w, wp):
			best = a
			if a == _selected_area():
				return a
	return best


func _press(mb: InputEventMouseButton) -> void:
	var p = main_plugin()
	var w := to_world(mb.position)
	_drag_p0 = w
	match tool:
		Tool.BRUSH:
			if p == null or _terrain == null:
				return
			p.map_stroke(0, _terrain, w.x, w.y, mb.ctrl_pressed, mb.shift_pressed)
			_drag = "brush"
		Tool.PEN:
			_pen_press(mb.position)
		Tool.SELECT:
			_select_press(mb.position)


func _pen_press(s: Vector2) -> void:
	var p = main_plugin()
	if p == null or _terrain == null:
		return
	var a := _selected_area()
	if a == null or (a.closed and a.point_count() >= 3):
		a = p.new_area()
		if a == null:
			return
	_drag_state = p._area_state(a)
	if a.point_count() >= 3 and not a.closed:
		if _local_to_screen(a.world_transform(), a.anchors[0]).distance_to(s) < 10.0:
			a.closed = true
			p._area_commit(a, "Terra: перо — замкнуть", _drag_state)
			return
	a.add_point(_screen_to_local(a, s))
	_drag_area = a
	_drag_idx = a.point_count() - 1
	_drag = "pen"


func _select_press(s: Vector2) -> void:
	var a := _selected_area()
	if a != null:
		var h := _handles(a)
		# точки и ручки контура
		var wt := a.world_transform()
		for i in a.point_count():
			for side in 2:
				var hv := a.handle_out(i) if side == 0 else a.handle_in(i)
				if hv != Vector2.ZERO and _local_to_screen(wt, a.anchors[i] + hv).distance_to(s) < 6.0:
					_begin_drag(a, "handle", i if side == 0 else -1 - i)
					return
			if _local_to_screen(wt, a.anchors[i]).distance_to(s) < 6.0:
				_begin_drag(a, "anchor", i)
				return
		if (h["rot"] as Vector2).distance_to(s) < 8.0:
			_begin_drag(a, "rotate", -1)
			return
		for i in 4:
			if (h["corners"][i] as Vector2).distance_to(s) < 8.0:
				_begin_drag(a, "scale", i)
				return
	var hit := area_at(s)
	if hit != null:
		if hit != a:
			_select_node(hit)
		_begin_drag(hit, "move", -1)
	elif _terrain != null:
		_select_node(_terrain)


func _begin_drag(a: TerraArea, kind: String, idx: int) -> void:
	var p = main_plugin()
	_drag = kind
	_drag_area = a
	_drag_idx = idx
	_drag_t0 = a.transform
	_drag_state = p._area_state(a) if p != null else []


func _motion(mm: InputEventMouseMotion) -> void:
	var w := to_world(mm.position)
	var a := _drag_area
	var p = main_plugin()
	match _drag:
		"brush":
			if p != null:
				p.map_stroke(1, _terrain, w.x, w.y)
		"pen":
			if a != null and _drag_idx < a.point_count():
				var v := _screen_to_local(a, mm.position) - a.anchors[_drag_idx]
				a.set_point_handles(_drag_idx, v if v.length() > 2.0 * mpp else Vector2.ZERO)
		"move":
			# сдвиг в мировых XZ → в координатах родителя (поворот / масштаб родителя учтены)
			var d := w - _drag_p0
			var par := a.get_parent() as Node3D
			var dl := Vector3(d.x, 0.0, d.y)
			if par != null:
				dl = par.global_transform.basis.inverse() * dl
			var t := _drag_t0
			t.origin = _drag_t0.origin + dl
			a.transform = t
		"rotate", "scale":
			var wt0 := _world_t0(a)
			var c := Vector2(wt0.origin.x, wt0.origin.z)
			var t2 := _drag_t0
			if _drag == "rotate":
				var ang := (w - c).angle() - (_drag_p0 - c).angle()
				t2.basis = Basis(Vector3.UP, -ang) * _drag_t0.basis
			else:
				var k := (w - c).length() / maxf((_drag_p0 - c).length(), 1e-3)
				k = maxf(k, 0.01)
				t2.basis = _drag_t0.basis * Basis.from_scale(Vector3(k, 1.0, k))
			a.transform = t2
		"anchor":
			var an := a.anchors.duplicate()
			an[_drag_idx] = _screen_to_local(a, mm.position)
			a.anchors = an
		"handle":
			var i := _drag_idx if _drag_idx >= 0 else -1 - _drag_idx
			var v2 := _screen_to_local(a, mm.position) - a.anchors[i]
			var broken := Input.is_key_pressed(KEY_ALT)
			if _drag_idx >= 0:
				var o := a.handle_in(i)
				a.set_point_handles(i, v2, o if broken else (-v2.normalized() * o.length() if o != Vector2.ZERO else -v2))
			else:
				var o2 := a.handle_out(i)
				a.set_point_handles(i, o2 if broken else (-v2.normalized() * o2.length() if o2 != Vector2.ZERO else -v2), v2)


func _world_t0(a: TerraArea) -> Transform3D:
	var par := a.get_parent() as Node3D
	var g := (par.global_transform * _drag_t0) if par != null and par.is_inside_tree() else _drag_t0
	var t := a.terrain()
	if t != null and t.origin != null:
		g.origin += Vector3(t.origin.origin_x, t.origin.origin_y, t.origin.origin_z)
	return g


func _release() -> void:
	var p = main_plugin()
	var a := _drag_area
	match _drag:
		"brush":
			if p != null:
				p.map_stroke(2, _terrain, 0.0, 0.0)
		"pen", "anchor", "handle":
			if p != null and a != null:
				p._area_commit(a, "Terra: контур области", _drag_state)
		"move", "rotate", "scale":
			if p != null and a != null and a.transform != _drag_t0:
				var ur = p.get_undo_redo()
				ur.create_action("Terra: область — %s" % {"move": "перенос", "rotate": "поворот", "scale": "масштаб"}[_drag])
				ur.add_do_property(a, &"transform", a.transform)
				ur.add_undo_property(a, &"transform", _drag_t0)
				ur.commit_action(false)
	_drag = ""
	_drag_area = null
