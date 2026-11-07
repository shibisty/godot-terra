@tool
extends Control
## Просмотр картинки с увеличением (лаборатория материалов: превью, фото-образец): колесо — увеличить / уменьшить
## у курсора (до 64×, крупно — без сглаживания, видно пиксели), СКМ / ПКМ / тянуть ЛКМ — сдвиг, двойной щелчок —
## вписать. Пипетка (armed): щелчок ЛКМ — сигнал picked(пиксель, цвет на картинке, Shift). Если wheel_zoom = false,
## колесо отдаётся сигналом wheel(шаг) (вид «с камеры» приближает камеру, а не картинку).

signal picked(pixel: Vector2i, color: Color, shift: bool)
signal hovered(pixel: Vector2i, color: Color)
signal wheel(step: int)
## external_nav: увеличение и сдвиг делает владелец (перерисовкой): доли картинки (0..1)
signal nav_zoom(factor: float, at: Vector2)
signal nav_pan(delta: Vector2)
signal nav_end

var image: Image = null
var texture: Texture2D = null
var zoom := 1.0                ## 1 — вписано
var center := Vector2.ZERO     ## точка картинки (пиксели) в центре
var armed := false:
	set(v):
		armed = v
		mouse_default_cursor_shape = Control.CURSOR_CROSS if v else Control.CURSOR_ARROW
		queue_redraw()
var wheel_zoom := true
var external_nav := false
var overlay := Callable()      ## func(view) — дорисовать поверх (сетка тайлов)
var placeholder := ""

var _press: Variant = null
var _drag_from: Variant = null
var _moved := false


func _init() -> void:
	clip_contents = true
	focus_mode = Control.FOCUS_CLICK
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


## Новая картинка; keep — сохранить увеличение и центр (тот же размер картинки).
func set_image(img: Image, keep := true) -> void:
	var same := image != null and img != null and image.get_size() == img.get_size()
	image = img
	texture = ImageTexture.create_from_image(img) if img != null else null
	if not (keep and same):
		fit()
	queue_redraw()


func fit() -> void:
	zoom = 1.0
	center = Vector2(image.get_size()) * 0.5 if image != null else Vector2.ZERO
	queue_redraw()


func base_scale() -> float:
	if image == null:
		return 1.0
	var s := Vector2(image.get_size())
	return minf(size.x / maxf(1.0, s.x), size.y / maxf(1.0, s.y))


func scale_now() -> float:
	return base_scale() * zoom


func image_to_screen(p: Vector2) -> Vector2:
	return size * 0.5 + (p - center) * scale_now()


func screen_to_image(s: Vector2) -> Vector2:
	return center + (s - size * 0.5) / scale_now()


func pixel_at(s: Vector2) -> Variant:
	if image == null:
		return null
	var p := screen_to_image(s)
	var ip := Vector2i(floori(p.x), floori(p.y))
	if ip.x < 0 or ip.y < 0 or ip.x >= image.get_width() or ip.y >= image.get_height():
		return null
	return ip


func zoom_at(s: Vector2, k: float) -> void:
	var p := screen_to_image(s)
	zoom = clampf(zoom * k, 1.0, 64.0)
	center = p - (s - size * 0.5) / scale_now()
	_clamp_center()
	queue_redraw()


func _clamp_center() -> void:
	if image == null:
		return
	var sz := Vector2(image.get_size())
	center = center.clamp(Vector2.ZERO, sz)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.08, 0.08, 0.09))
	if texture == null:
		if placeholder != "":
			draw_string(get_theme_default_font(), Vector2(12, 24), placeholder, HORIZONTAL_ALIGNMENT_LEFT, size.x - 24, 13,
				Color(0.7, 0.7, 0.7))
		return
	var sc := scale_now()
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if sc > 2.5 else CanvasItem.TEXTURE_FILTER_LINEAR
	var o := image_to_screen(Vector2.ZERO)
	draw_texture_rect(texture, Rect2(o, Vector2(image.get_size()) * sc), false)
	if overlay.is_valid():
		overlay.call(self)
	if zoom > 1.01:
		draw_string(get_theme_default_font(), Vector2(8, size.y - 8), "×%.1f" % zoom, HORIZONTAL_ALIGNMENT_LEFT, -1, 12,
			Color(1, 1, 1, 0.8))
	if armed:
		draw_rect(Rect2(Vector2(1, 1), size - Vector2(2, 2)), Color(1.0, 0.8, 0.2), false, 2.0)


func _gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			var up := mb.button_index == MOUSE_BUTTON_WHEEL_UP
			if external_nav and image != null:
				var ip := screen_to_image(mb.position) / Vector2(image.get_size())
				nav_zoom.emit(1.0 / 1.25 if up else 1.25, ip)
			elif wheel_zoom or mb.ctrl_pressed:
				zoom_at(mb.position, 1.25 if up else 1.0 / 1.25)
			else:
				wheel.emit(1 if up else -1)
			accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_MIDDLE or mb.button_index == MOUSE_BUTTON_RIGHT:
			_drag_from = mb.position if mb.pressed else null
			if not mb.pressed and external_nav:
				nav_end.emit()
			accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.double_click:
				fit()
				if external_nav:
					nav_zoom.emit(0.0, Vector2(0.5, 0.5))
				accept_event()
				return
			if mb.pressed:
				_press = mb.position
				_drag_from = mb.position
				_moved = false
			else:
				if not _moved and _press != null and armed:
					var px = pixel_at(mb.position)
					if px != null:
						picked.emit(px, image.get_pixelv(px), mb.shift_pressed)
				if _moved and external_nav:
					nav_end.emit()
				_press = null
				_drag_from = null
			accept_event()
	elif e is InputEventMouseMotion:
		var mm := e as InputEventMouseMotion
		if _drag_from != null:
			var d: Vector2 = mm.position - (_drag_from as Vector2)
			if d.length() > 3.0 or _moved:
				_moved = true
				if external_nav and image != null:
					nav_pan.emit(d / scale_now() / Vector2(image.get_size()))
				else:
					center -= d / scale_now()
					_clamp_center()
				_drag_from = mm.position
				queue_redraw()
		var px = pixel_at(mm.position)
		if px != null:
			hovered.emit(px, image.get_pixelv(px))
