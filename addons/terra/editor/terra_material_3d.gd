@tool
extends VBoxContainer
## TS6c: 3D-просмотр материала — плоскость участка (1 или 2×2 тайла) с картами запекания: POM с самозатенением
## или настоящее смещение сетки, рельеф нормалей. Покрутить и оценить высоту деталей: ЛКМ — вращать, ПКМ / СКМ —
## сдвиг, колесо — ближе / дальше, Shift + ЛКМ — свет, двойной щелчок — вид по умолчанию.
## «Глубина ×» (от настоящей высоты запекания) и «Рельеф ×» — настройки материала (рецепт "relief": так же в рельефе мира), «Утрировать» — только
## просмотр.

signal relief_changed(scale: float, bump: float)

const SHADER := preload("res://addons/terra/shaders/terra_material_preview.gdshader")
const VIEW_MODES := ["Освещено", "Цвет", "Высота", "Нормаль", "AO", "Шероховатость"]
const RELIEF_MODES := ["POM", "Смещение сетки", "Плоско (только нормали)"]

var yaw := 35.0
var pitch := 32.0
var dist := 2.6
var target := Vector3.ZERO
var light_az := 315.0
var light_el := 32.0
var size_m := 2.0
var cells := 1
var mat: ShaderMaterial
var lab: TerraMaterialLab = null
var h_range := Vector2(-0.02, 0.03)

var _vpc: SubViewportContainer
var _vp: SubViewport
var _cam: Camera3D
var _light: DirectionalLight3D
var _mesh: MeshInstance3D
var _plane: PlaneMesh
var _mode: OptionButton
var _relief: OptionButton
var _shadow: CheckBox
var _cells: OptionButton
var _depth: SpinBox
var _depth_cm: Label
var _bump: SpinBox
var _exag: HSlider
var _exag_label: Label
var _info: Label
var _det: OptionButton
var _det_d: HSlider
var _det_g: CheckBox
var det_lab: TerraMaterialLab = null
var _det_task := -1
var _det_result: TerraMaterialLab = null
var _det_mutex := Mutex.new()
var _drag := -1
var _syncing := false
var _pending: Variant = null


func _ready() -> void:
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var bar := HBoxContainer.new()
	add_child(bar)
	_mode = OptionButton.new()
	for m in VIEW_MODES:
		_mode.add_item(m)
	_mode.item_selected.connect(func(i: int): mat.set_shader_parameter("view_mode", i))
	bar.add_child(_mode)
	_relief = OptionButton.new()
	for m in RELIEF_MODES:
		_relief.add_item(m)
	_relief.tooltip_text = "POM — параллакс по высоте (как в рельефе вплотную); смещение — настоящая геометрия (силуэт, тени)"
	_relief.item_selected.connect(func(_i: int): _apply_relief_mode())
	bar.add_child(_relief)
	_shadow = CheckBox.new()
	_shadow.text = "Тени деталей"
	_shadow.button_pressed = true
	_shadow.toggled.connect(func(on: bool):
		mat.set_shader_parameter("pom_shadow", on)
		_light.shadow_enabled = on)
	bar.add_child(_shadow)
	_cells = OptionButton.new()
	_cells.add_item("1 тайл")
	_cells.add_item("2×2 тайла")
	_cells.item_selected.connect(func(i: int):
		cells = 1 if i == 0 else 2
		refresh())
	bar.add_child(_cells)
	var bar3 := HBoxContainer.new()
	add_child(bar3)
	var dl := Label.new()
	dl.text = "Детали поверх"
	bar3.add_child(dl)
	_det = OptionButton.new()
	_det.add_item("— нет —")
	_det.set_item_metadata(0, "")
	for it in TerraPresets.shared().material_list():
		if TerraMaterialLab.recipe(it[0]).get("detail", false) == true:
			_det.add_item(it[1])
			_det.set_item_metadata(_det.item_count - 1, it[0])
	_det.tooltip_text = "Слой деталей поверх материала — как в рельефе (листья у опушки, камни): объекты целиком по плотности"
	_det.item_selected.connect(func(i: int): set_detail(str(_det.get_item_metadata(i))))
	bar3.add_child(_det)
	var ddl := Label.new()
	ddl.text = "плотность"
	bar3.add_child(ddl)
	_det_d = HSlider.new()
	_det_d.min_value = 0.0
	_det_d.max_value = 1.0
	_det_d.step = 0.01
	_det_d.value = 0.5
	_det_d.custom_minimum_size = Vector2(100, 0)
	_det_d.value_changed.connect(func(v: float): mat.set_shader_parameter("det_density", v))
	bar3.add_child(_det_d)
	_det_g = CheckBox.new()
	_det_g.text = "как у опушки (гуще к краю)"
	_det_g.toggled.connect(func(on: bool): mat.set_shader_parameter("det_gradient", 1.0 if on else 0.0))
	bar3.add_child(_det_g)
	var bar2 := HBoxContainer.new()
	add_child(bar2)
	_depth = _spin(bar2, "Глубина ×", 0.0, 4.0, 0.05, 1.0,
		"Высота рельефа материала от запечённой (1 — как есть): POM в рельефе мира и здесь")
	_depth_cm = Label.new()
	bar2.add_child(_depth_cm)
	_bump = _spin(bar2, "Рельеф ×", 0.0, 4.0, 0.05, 1.0, "Сила нормалей (рельеф мира тоже)")
	_depth.value_changed.connect(func(_v: float): _on_relief())
	_bump.value_changed.connect(func(_v: float): _on_relief())
	var exl := Label.new()
	exl.text = "Утрировать"
	bar2.add_child(exl)
	_exag = HSlider.new()
	_exag.min_value = 1.0
	_exag.max_value = 6.0
	_exag.step = 0.1
	_exag.value = 1.0
	_exag.custom_minimum_size = Vector2(90, 0)
	_exag.tooltip_text = "Только просмотр: увеличить высоту, чтобы рассмотреть рельеф"
	_exag.value_changed.connect(func(v: float):
		_exag_label.text = "×%.1f" % v
		mat.set_shader_parameter("exaggerate", v))
	bar2.add_child(_exag)
	_exag_label = Label.new()
	_exag_label.text = "×1.0"
	_exag_label.custom_minimum_size = Vector2(40, 0)
	_exag_label.clip_text = true
	bar2.add_child(_exag_label)
	var ll := Label.new()
	ll.text = "Свет"
	bar2.add_child(ll)
	var az := HSlider.new()
	az.min_value = 0
	az.max_value = 360
	az.value = light_az
	az.custom_minimum_size = Vector2(80, 0)
	az.value_changed.connect(func(v: float):
		light_az = v
		_update_light())
	bar2.add_child(az)
	var el := HSlider.new()
	el.min_value = 3
	el.max_value = 90
	el.value = light_el
	el.custom_minimum_size = Vector2(70, 0)
	el.tooltip_text = "Высота солнца"
	el.value_changed.connect(func(v: float):
		light_el = v
		_update_light())
	bar2.add_child(el)
	_vpc = SubViewportContainer.new()
	_vpc.stretch = true
	_vpc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_vpc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_vpc.custom_minimum_size = Vector2(200, 200)
	_vpc.gui_input.connect(_on_input)
	_vpc.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_vpc)
	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.msaa_3d = Viewport.MSAA_4X
	_vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_vpc.add_child(_vp)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.36, 0.5, 0.72)
	sm.sky_horizon_color = Color(0.68, 0.72, 0.78)
	sm.ground_horizon_color = Color(0.5, 0.48, 0.45)
	sm.ground_bottom_color = Color(0.2, 0.19, 0.18)
	sky.sky_material = sm
	e.background_mode = Environment.BG_SKY
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.ambient_light_energy = 0.4
	e.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	_vp.add_child(env)
	_light = DirectionalLight3D.new()
	_light.light_energy = 2.0
	_light.shadow_enabled = true
	_light.directional_shadow_max_distance = 12.0
	_vp.add_child(_light)
	_cam = Camera3D.new()
	_cam.near = 0.005
	_cam.far = 200.0
	_cam.fov = 45.0
	_vp.add_child(_cam)
	_plane = PlaneMesh.new()
	_plane.size = Vector2(size_m, size_m)
	_mesh = MeshInstance3D.new()
	_mesh.mesh = _plane
	mat = ShaderMaterial.new()
	mat.shader = SHADER
	_mesh.material_override = mat
	_vp.add_child(_mesh)
	_info = Label.new()
	_info.add_theme_font_size_override("font_size", 11)
	_info.text = "ЛКМ — вращать, ПКМ / СКМ — сдвиг, колесо — ближе, Shift + ЛКМ — свет, двойной щелчок — сначала"
	add_child(_info)
	_update_camera()
	_update_light()
	if _pending != null:
		set_lab(lab, _pending)
		_pending = null


## Слой деталей поверх (id рецепта деталей; "" — нет). Запекается в фоне.
func set_detail(id: String) -> void:
	if id == "":
		det_lab = null
		mat.set_shader_parameter("det_on", false)
		return
	if _det_task >= 0:
		return
	var res := lab.res if lab != null else 256
	_det_task = WorkerThreadPool.add_task(func() -> void:
		var rec := TerraMaterialLab.recipe(id)
		rec["detail"] = true
		var L := TerraMaterialLab.new()
		L.bake(rec, res)
		_det_mutex.lock()
		_det_result = L
		_det_mutex.unlock(), false, "terra detail bake")
	set_process(true)


func _process(_d: float) -> void:
	if _det_task < 0:
		return
	_det_mutex.lock()
	var r := _det_result
	_det_result = null
	_det_mutex.unlock()
	if r == null:
		return
	WorkerThreadPool.wait_for_task_completion(_det_task)
	_det_task = -1
	det_lab = r
	_apply_detail()


func _exit_tree() -> void:
	if _det_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_det_task)
		_det_task = -1


## Карты деталей на тот же участок (тайлы деталей своего размера — повтор по размеру участка).
func _apply_detail() -> void:
	if det_lab == null or det_lab.tiles.size() != 16:
		return
	var k := maxi(1, roundi(size_m / det_lab.tile_m))
	var m := det_lab.raw_maps(k)
	if m.is_empty():
		return
	var al: Image = m["albedo"]
	var nr: Image = m["normal"]
	al.generate_mipmaps()
	nr.generate_mipmaps()
	var ex := Image.create_from_data(al.get_width(), al.get_height(), false, Image.FORMAT_RGBA8,
		_raw_extra(det_lab, k))
	mat.set_shader_parameter("det_alb", ImageTexture.create_from_image(al))
	mat.set_shader_parameter("det_nrm", ImageTexture.create_from_image(nr))
	mat.set_shader_parameter("det_ext", ImageTexture.create_from_image(ex))
	mat.set_shader_parameter("det_on", true)
	mat.set_shader_parameter("det_density", _det_d.value)


static func _raw_extra(L: TerraMaterialLab, cells: int) -> PackedByteArray:
	var r: Dictionary = TerraNative.core().call("material_compose", L.tiles, L.res, TerraMaterialLab.GUTTER, 0, 0,
		cells, cells, 1, L.seed, 11, 0.0, 45.0)
	return r.get("data", PackedByteArray())


func _spin(bar: HBoxContainer, label: String, lo: float, hi: float, step: float, v: float, tip: String) -> SpinBox:
	var l := Label.new()
	l.text = label
	bar.add_child(l)
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = v
	s.allow_greater = true
	s.tooltip_text = tip
	s.custom_minimum_size = Vector2(80, 0)
	bar.add_child(s)
	return s


## Материал: запечённая лаборатория и рецепт (диапазон высот, "relief").
func set_lab(l: TerraMaterialLab, rec: Dictionary) -> void:
	lab = l
	if _depth == null:
		_pending = rec
		return
	h_range = l.relief_range()
	var rl := TerraMaterialLab.relief_of(rec)
	_syncing = true
	_depth.value = float(rl["scale"])
	_bump.value = float(rl["bump"])
	_syncing = false
	refresh()


## Перестроить карты участка из lab.
func refresh() -> void:
	if lab == null or lab.tiles.size() != 16 or mat == null:
		return
	var maps := lab.raw_maps(cells)
	if maps.is_empty():
		return
	var al: Image = maps["albedo"]
	var nr: Image = maps["normal"]
	al.generate_mipmaps()
	nr.generate_mipmaps()
	mat.set_shader_parameter("alb_tex", ImageTexture.create_from_image(al))
	mat.set_shader_parameter("nrm_tex", ImageTexture.create_from_image(nr))
	mat.set_shader_parameter("hgt_tex", ImageTexture.create_from_image(maps["height"]))
	size_m = lab.tile_m * cells
	_plane.size = Vector2(size_m, size_m)
	mat.set_shader_parameter("size_m", Vector2(size_m, size_m))
	mat.set_shader_parameter("h_lo", h_range.x)
	mat.set_shader_parameter("h_hi", h_range.y)
	_on_relief(false)
	_apply_relief_mode()
	if det_lab != null:
		_apply_detail()


func _apply_relief_mode() -> void:
	var m := _relief.selected
	mat.set_shader_parameter("use_pom", m == 0)
	mat.set_shader_parameter("displace", m == 1)
	var sub := 0
	if m == 1:
		var px := lab.res * cells if lab != null else 512
		sub = clampi(px, 64, 1023)
	_plane.subdivide_width = sub
	_plane.subdivide_depth = sub
	if m == 2:
		mat.set_shader_parameter("pom_shadow", false)
	else:
		mat.set_shader_parameter("pom_shadow", _shadow.button_pressed)


func _on_relief(emit := true) -> void:
	if mat == null:
		return
	var d := (h_range.y - h_range.x) * _depth.value
	if _depth_cm != null:
		_depth_cm.text = "= %.1f см" % (d * 100.0)
	mat.set_shader_parameter("pom_depth", d)
	mat.set_shader_parameter("bump", _bump.value)
	if emit and not _syncing:
		relief_changed.emit(_depth.value, _bump.value)


func _update_camera() -> void:
	if _cam == null:
		return
	var p := deg_to_rad(pitch)
	var y := deg_to_rad(yaw)
	var off := Vector3(cos(p) * sin(y), sin(p), cos(p) * cos(y)) * dist
	_cam.position = target + off
	_cam.look_at(target, Vector3.UP)


func _update_light() -> void:
	if _light == null:
		return
	var a := deg_to_rad(light_az)
	var e := deg_to_rad(light_el)
	var L := Vector3(sin(a) * cos(e), sin(e), -cos(a) * cos(e))
	_light.look_at_from_position(L * 10.0, Vector3.ZERO, Vector3.UP if absf(L.y) < 0.99 else Vector3.FORWARD)
	if mat != null:
		mat.set_shader_parameter("light_obj", L)


func _on_input(ev: InputEvent) -> void:
	if ev is InputEventMouseButton:
		var mb := ev as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			dist = maxf(0.03, dist / 1.15)
			_update_camera()
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			dist = minf(40.0, dist * 1.15)
			_update_camera()
		elif mb.double_click and mb.button_index == MOUSE_BUTTON_LEFT:
			yaw = 35.0
			pitch = 32.0
			dist = 2.6 * cells
			target = Vector3.ZERO
			_update_camera()
		elif mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
			_drag = mb.button_index if mb.pressed else -1
		_vpc.accept_event()
	elif ev is InputEventMouseMotion and _drag >= 0:
		var mm := ev as InputEventMouseMotion
		if _drag == MOUSE_BUTTON_LEFT and mm.shift_pressed:
			light_az = fposmod(light_az + mm.relative.x * 0.5, 360.0)
			light_el = clampf(light_el - mm.relative.y * 0.3, 3.0, 90.0)
			_update_light()
		elif _drag == MOUSE_BUTTON_LEFT:
			yaw -= mm.relative.x * 0.4
			pitch = clampf(pitch + mm.relative.y * 0.3, 2.0, 89.0)
			_update_camera()
		else:
			var right := _cam.global_transform.basis.x
			var fwd := Vector3(-sin(deg_to_rad(yaw)), 0.0, -cos(deg_to_rad(yaw)))
			target += (-right * mm.relative.x + fwd * mm.relative.y) * dist * 0.0015
			target.x = clampf(target.x, -size_m, size_m)
			target.z = clampf(target.z, -size_m, size_m)
			_update_camera()
		_vpc.accept_event()
