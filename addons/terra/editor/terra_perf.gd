@tool
extends HBoxContainer
## O0 (claude/terra_perf_plan.md): профиль вида 3D в панели Terra — строка (раз в 0.5 с): GPU вида, ЦП рендера,
## кадр, вызовы отрисовки, узлы рельефа и его тени, деревья, воксельные куски, наш ЦП; «простаивает», когда вид не
## перерисовывается (O1). «Замер 10 с» — 4 фазы по 2.5 с (как есть / без тени рельефа / без деталей поверхности /
## без теней солнца), вид всё это время перерисовывается; отчёт — в вывод, в буфер обмена и user://terra_perf_report.txt.

var plugin
var _label: Label
var _btn: Button
var _light: CheckBox
var _paint_light: CheckBox             ## 24.11: «Лёгкий при рисовании»
var _simple: CheckBox                  ## 24.11: «Простой вид» (атласы материалов ≤ 2048 в редакторе)
var _pl_on := false
var _pl_t := 0.0
var scale_hold := false                 ## замер (view_profile) сам меняет масштаб — не трогаем
const PAINT_SCALE := 0.5
## 24.11: «Простой вид» — вид 3D рисуется не больше чем в пикселях Full HD (1920×1080), не ниже половины. Порог —
## наш выбор (не из источника): замер стенда — экран 3840×2160, вид ~1772×2497, GPU 44 мс, в половине — 28 мс.
const SIMPLE_PIXELS := 1920.0 * 1080.0
const SIMPLE_MIN_SCALE := 0.5
const PAINT_HOLD := 0.7                 ## с после мазка — ещё облегчённо (мазки подряд не дёргают разрешение)
var _t := 0.0
var _frames_drawn := 0
var _idle_t := 0.0
var _vp_rid := RID()
var _counts_t := 0.0
var _plants := 0
var _chunks := 0
# замер
var _phase := -1
var _phase_t := 0.0
var _samples: Array = []
var _results: Array = []
var _saved := {}
var _last_frame_us := 0

const PHASES := ["как есть", "без тени рельефа", "без деталей поверхности", "без теней солнца"]
const PHASE_S := 2.5


func _ready() -> void:
	_label = Label.new()
	_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label.add_theme_font_size_override("font_size", 11)
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_label.tooltip_text = "Профиль вида 3D (Terra): GPU — время видеокарты на вид, ЦП — поток рендера, кадр — между кадрами; вызовы отрисовки, узлы рельефа (+ тень), деревья, воксельные куски, наш ЦП за кадр. «простаивает» — вид не перерисовывается (ничего не меняется)."
	add_child(_label)
	_light = CheckBox.new()
	_light.text = "Лёгкий при полёте"
	_light.tooltip_text = "Пока камера движется — облегчённый материал рельефа (без трипланара, POM и слоёв деталей); через 0.3 с после остановки — полный."
	_light.focus_mode = Control.FOCUS_NONE
	_light.toggled.connect(func(on: bool):
		var t := _terrain()
		if t != null and t.renderer != null:
			t.renderer.motion_quality = on)
	add_child(_light)
	_paint_light = CheckBox.new()
	_paint_light.text = "Лёгкий при рисовании"
	_paint_light.button_pressed = true
	_paint_light.tooltip_text = "Пока идёт мазок кистью Terra (и %.1f с после) — вид 3D в половинном разрешении и облегчённый материал рельефа: кадр короче, кольцо кисти не отстаёт от мыши. Видео 24.11: GPU вида ~67 мс, кадр ~100 мс — кисть отставала на несколько кадров." % PAINT_HOLD
	_paint_light.focus_mode = Control.FOCUS_NONE
	_paint_light.toggled.connect(func(_on: bool): _pl_t = 0.0)
	add_child(_paint_light)
	_simple = CheckBox.new()
	_simple.text = "Простой вид"
	_simple.button_pressed = TerraSurfaceLibrary.editor_cap > 0
	_simple.tooltip_text = "Только в редакторе: атласы материалов рельефа не больше 2048 (микро и детали — 1024), вид 3D рисуется не больше чем в пикселях Full HD и не больше «логических» точек (1 / масштаб интерфейса; при 1.5 — 0.67 разрешения); материал рельефа — качество не выше 1 (без анти-тайлинга и бипланара на склонах); ветер растений и рябь дождя в редакторе стоят (вид не перерисовывается сам), рябь идёт в дождь. Замер стенда: 3 атласа 4096×4096×12 — ~770 МБ видеопамяти. На игру и на сохранённые настройки не влияет; переключение — пересборка материалов (из кэша на диске или запекание в фоне)."
	_simple.focus_mode = Control.FOCUS_NONE
	_simple.toggled.connect(_on_simple)
	add_child(_simple)
	_btn = Button.new()
	_btn.text = "Замер 10 с"
	_btn.tooltip_text = "4 фазы по 2.5 с: как есть, без тени рельефа, без деталей поверхности, без теней солнца. Отчёт — в вывод, в буфер обмена и в user://terra_perf_report.txt."
	_btn.focus_mode = Control.FOCUS_NONE
	_btn.pressed.connect(start)
	add_child(_btn)


func _viewport() -> Viewport:
	if not Engine.is_editor_hint() or plugin == null:
		return null
	var ei = Engine.get_singleton(&"EditorInterface")
	return ei.get_editor_viewport_3d(0) if ei != null else null


func _terrain() -> TerraTerrain:
	return plugin.terrain() if plugin != null else null


func _process(delta: float) -> void:
	var vp := _viewport()
	if vp != null and vp.get_viewport_rid() != _vp_rid:
		_vp_rid = vp.get_viewport_rid()
		RenderingServer.viewport_set_measure_render_time(_vp_rid, true)
	var t := _terrain()
	_paint_step(delta, t)
	if _phase >= 0:
		_measure_step(delta, t)
	if not is_visible_in_tree():
		return
	_t += delta
	_counts_t -= delta
	var drawn := Engine.get_frames_drawn()
	if drawn == _frames_drawn:
		_idle_t += delta
	else:
		_idle_t = 0.0
	_frames_drawn = drawn
	if _t < 0.5:
		return
	_t = 0.0
	if t == null or t.renderer == null:
		_label.text = ""
		return
	if _light.button_pressed != t.renderer.motion_quality:
		t.renderer.motion_quality = _light.button_pressed
	if _counts_t <= 0.0:
		_counts_t = 2.0
		_plants = t.find_children("*", "TerraPlant", true, false).size()
		_chunks = t.find_children("*", "TerraVoxelChunk", true, false).size()
	var s := _sample(t)
	var ck := str(_chunks)
	if t.renderer.has_method("voxel_stream_stats"):
		var vs: Dictionary = t.renderer.voxel_stream_stats()
		if int(vs["total"]) > 0:
			ck = "%d (по расстоянию: собрано %d из %d)" % [_chunks, vs["loaded"], vs["total"]]
	if _idle_t > 0.4 and _phase < 0:
		_label.text = "Вид простаивает (не перерисовывается). Узлы %d + тень %d, деревья %d, куски %s" % [s["nodes"],
			s["shadow_nodes"], _plants, ck]
	else:
		_label.text = "GPU %.1f мс · ЦП рендера %.1f · кадр %.1f мс · вызовов %d · узлы %d + тень %d · деревья %d · куски %s · Terra ЦП %.2f мс" % [
			s["gpu"], s["cpu"], s["frame"], s["draws"], s["nodes"], s["shadow_nodes"], _plants, ck, s["terra_cpu"]]


func _on_simple(on: bool) -> void:
	var es := EditorInterface.get_editor_settings()
	es.set_setting("terra/editor/simple_view", on)
	TerraSurfaceLibrary.editor_cap = 2048 if on else 0
	TerraTime.editor_still = on
	TerraRenderer.editor_quality_cap = 1 if on else 2
	_apply_scale()
	var t := _terrain()
	if t == null or t.renderer == null or t.renderer.surfaces == null:
		return
	var lib: TerraSurfaceLibrary = t.renderer.surfaces
	var t0 := Time.get_ticks_msec()
	lib.build()
	t.renderer.surfaces = lib
	print("Terra: простой вид %s — материалы пересобраны за %d мс" % ["вкл." if on else "выкл.", Time.get_ticks_msec() - t0])


## «Лёгкий при рисовании»: мазок идёт — половинное разрешение видов 3D и облегчённый материал; после — как было.
func _paint_step(delta: float, t: TerraTerrain) -> void:
	var painting: bool = plugin != null and plugin.has_method("is_painting") and plugin.is_painting()
	if painting:
		_pl_t = PAINT_HOLD
	else:
		_pl_t -= delta
	var want := _paint_light != null and _paint_light.button_pressed and _pl_t > 0.0 and _phase < 0
	if want != _pl_on:
		_pl_on = want
		if t != null and t.renderer != null:
			t.renderer.force_light = want
	_apply_scale()


## Масштаб 3D видов редактора: проектный → «Простой вид» (≤ Full HD) → «Лёгкий при рисовании» (≤ 0.5).
## Держим каждый кадр (редактор сбрасывает масштаб из настроек проекта); замер ставит scale_hold.
func view_scale(vp: SubViewport) -> float:
	var s := float(ProjectSettings.get_setting("rendering/scaling_3d/scale", 1.0))
	if _simple != null and _simple.button_pressed and vp != null:
		var px := float(vp.size.x) * float(vp.size.y)
		var k := 1.0
		if px > SIMPLE_PIXELS:
			k = sqrt(SIMPLE_PIXELS / px)
		# и не больше «логических» точек: при масштабе интерфейса 1.5 на 4K — как на обычном экране без масштаба
		var es := EditorInterface.get_editor_scale()
		if es > 1.0:
			k = minf(k, 1.0 / es)
		s = minf(s, maxf(SIMPLE_MIN_SCALE, k))
	if _pl_on:
		s = minf(s, PAINT_SCALE)
	return snappedf(s, 0.01)


func _apply_scale() -> void:
	if scale_hold:
		return
	var ei = Engine.get_singleton(&"EditorInterface") if Engine.is_editor_hint() else null
	if ei == null:
		return
	for i in 4:
		var vp: SubViewport = ei.get_editor_viewport_3d(i)
		if vp == null:
			continue
		var want := view_scale(vp)
		if absf(vp.scaling_3d_scale - want) > 0.001:
			vp.scaling_3d_scale = want


func _sample(t: TerraTerrain) -> Dictionary:
	var r := t.renderer
	var gpu := RenderingServer.viewport_get_measured_render_time_gpu(_vp_rid) if _vp_rid.is_valid() else 0.0
	var cpu := RenderingServer.viewport_get_measured_render_time_cpu(_vp_rid) if _vp_rid.is_valid() else 0.0
	return {"gpu": gpu, "cpu": cpu, "frame": 1000.0 / maxf(1.0, Engine.get_frames_per_second()),
		"draws": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		"prims": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		"nodes": r.node_count, "shadow_nodes": r.shadow_node_count,
		"terra_cpu": (r.cpu_us + (t.streamer.frame_us if t.streamer else 0)) / 1000.0}


# ---------------- замер ----------------

func start() -> void:
	var t := _terrain()
	if t == null or t.renderer == null or _phase >= 0:
		return
	_results = []
	_saved = {"cast": t.renderer.cast_shadows, "det": t.renderer.material.get_shader_parameter("det_count"), "suns": {}}
	_begin_phase(0, t)
	_btn.disabled = true


func _suns() -> Array:
	if not Engine.is_editor_hint():
		return []
	var ei = Engine.get_singleton(&"EditorInterface")
	var root: Node = ei.get_edited_scene_root() if ei != null else null
	return root.find_children("*", "DirectionalLight3D", true, false) if root != null else []


func _begin_phase(i: int, t: TerraTerrain) -> void:
	_phase = i
	_phase_t = 0.0
	_samples = []
	_last_frame_us = Time.get_ticks_usec()
	var r := t.renderer
	r.cast_shadows = bool(_saved["cast"]) and i != 1
	r.material.set_shader_parameter("det_count", 0 if i == 2 else _saved["det"])
	for l in _suns():
		var dl := l as DirectionalLight3D
		if not (_saved["suns"] as Dictionary).has(dl):
			_saved["suns"][dl] = dl.shadow_enabled
		dl.shadow_enabled = bool(_saved["suns"][dl]) and i != 3


func _measure_step(delta: float, t: TerraTerrain) -> void:
	if t == null:
		_finish(null)
		return
	# вид должен перерисовываться каждый кадр (иначе — простой, O1)
	t.renderer.material.set_shader_parameter("perf_tick", float(Engine.get_process_frames() % 1000))
	var now := Time.get_ticks_usec()
	var s := _sample(t)
	s["frame_wall"] = (now - _last_frame_us) / 1000.0
	_last_frame_us = now
	_phase_t += delta
	if _phase_t > 0.5:      # первые полсекунды — переход
		_samples.append(s)
	_label.text = "Замер: %s (%d / %d)…" % [PHASES[_phase], _phase + 1, PHASES.size()]
	if _phase_t >= PHASE_S:
		_results.append([PHASES[_phase], _stats(_samples)])
		if _phase + 1 < PHASES.size():
			_begin_phase(_phase + 1, t)
		else:
			_finish(t)


func _stats(a: Array) -> Dictionary:
	var out := {"n": a.size()}
	for k in ["gpu", "cpu", "frame_wall", "draws", "prims", "terra_cpu", "nodes", "shadow_nodes"]:
		var v := []
		for s in a:
			v.append(float(s[k]))
		v.sort()
		out[k] = [v[v.size() / 2], v[mini(v.size() - 1, v.size() * 95 / 100)]] if not v.is_empty() else [0.0, 0.0]
	return out


func _finish(t: TerraTerrain) -> void:
	if t != null:
		t.renderer.cast_shadows = bool(_saved["cast"])
		t.renderer.material.set_shader_parameter("det_count", _saved["det"])
	for dl in _saved.get("suns", {}):
		if is_instance_valid(dl):
			dl.shadow_enabled = _saved["suns"][dl]
	_phase = -1
	_btn.disabled = false
	if t == null:
		return
	var vp := _viewport()
	var lines := ["Terra — замер вида 3D (%s)" % Time.get_datetime_string_from_system(),
		"%s, %s, вид %s" % [RenderingServer.get_video_adapter_name(), RenderingServer.get_video_adapter_api_version(),
			str(vp.get_visible_rect().size) if vp else "?"],
		"рельеф: качество %d, POM %.1f м, тень рельефа %s (%.0f м), деревья %d, куски %d" % [t.material_quality,
			t.parallax_distance, "лёгкой сеткой" if t.renderer.shadow_proxy else "сам рельеф", t.renderer._shadow_range(),
			_plants, _chunks],
		"фаза | GPU мс (медиана / p95) | ЦП рендера | кадр | вызовов | треуг. тыс. | узлы + тень | Terra ЦП"]
	for e in _results:
		var r: Dictionary = e[1]
		lines.append("%s | %.2f / %.2f | %.2f | %.1f | %d | %d | %d + %d | %.2f" % [e[0], r["gpu"][0], r["gpu"][1],
			r["cpu"][0], r["frame_wall"][0], r["draws"][0], r["prims"][0] / 1000.0, r["nodes"][0], r["shadow_nodes"][0],
			r["terra_cpu"][0]])
	var txt := "\n".join(lines)
	print(txt)
	DisplayServer.clipboard_set(txt)
	var f := FileAccess.open("user://terra_perf_report.txt", FileAccess.WRITE)
	if f:
		f.store_string(txt + "\n")
		f.close()
	_label.text = "Замер готов: в выводе, в буфере обмена и в %s" % ProjectSettings.globalize_path("user://terra_perf_report.txt")
	_t = -4.0   # подержать сообщение
