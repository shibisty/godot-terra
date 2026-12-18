class_name TerraEngine
extends RefCounted
## VP11: возможности движка Mariner (патченный Godot 4.7.2) — по наличию свойств и методов, без сравнения версий:
## на стоковом Godot всего этого нет, и ничего не включается (вызовы — через set() / call(), скрипты разбираются везде).
##   E10 — кэш теней солнца (RenderingServer.directional_shadow_cache_*);
##   E11 — контактные тени (DirectionalLight3D.contact_shadow_length); на Godot 4.8 — его экранные контактные тени
##         (настройка проекта rendering/lights_and_shadows/contact_shadow/enabled, Light3D.shadow_contact_shadows_allow);
##   E13 — отсечение закрытого по Hi-Z для всех экземпляров (Viewport.use_hiz_occlusion_culling);
##   E14b — отсечение экземпляров indirect MultiMesh по каскадам теней (multimesh_set_indirect_shadow_culling);
##   E15a — размытие движением, E15b — блики объектива (CameraAttributes.motion_blur_* / lens_*);
##   E16 — самозатенение параллакса (BaseMaterial3D.heightmap_self_shadow; в своих шейдерах — встроенные
##         MAIN_LIGHT_DIRECTION и MAIN_LIGHT_SHADOW в fragment()).
##   E12 — DDGI (Environment.ddgi_*): отражённый свет зондами на аппаратном RT;
##   E18 — GTAO движка с bent normals (Environment.ssao_gtao);
##   E19 — динамическое разрешение (Viewport.dynamic_resolution_*);
##   E20 / E20b / E20d — ReSTIR (Environment.restir_enabled): трассированные тени солнца и луны (Light3D.light_restir),
##         E20d — только за каскадами карт теней (DirectionalLight3D.restir_shadow_mode): вблизи — карты (лес и трава
##         — indirect MultiMesh, их нет в RT-сцене), дальше — лучи (горы — заместитель рельефа TerraRtProxy);
##   E23 — постобработка: тонмаппер GT7, резкость CAS, зерно (CameraAttributes.image_*);
##   E24a / E24b — апскейлер AMD FSR 3.1 и его генерация кадров (Viewport.SCALING_3D_MODE_FSR3, frame_generation);
##   F1 — GTAO с учётом толщины (Environment.ssao_gtao_thickness, патч 0047): без тёмных ореолов у стволов;
##   F3 — цветокоррекция до тонмаппера (Environment.color_grading_*: баланс белого, тени/середина/света, CDL, гамма);
##   M1–M3 — материалы CoD WWII (настройки проекта rendering/shading/overrides/*: многократный диффуз, микротени, AO
##         с переотражениями) — включены по умолчанию, читаются при запуске.
##   G1 — карта сверху (Environment.overhead_map_*): укрытие сверху OVERHEAD_COVER в своих шейдерах (крыши, мосты, кроны);
##   AA1 / AA4 — аналитический край альфы (render_mode alpha_fringe: середина непрозрачна, кайма в 1 пикс. — долей
##         поверх, вдали — среднее мипа маски); в своих шейдерах листвы — участки «#ifdef TERRA_AA1»;
##   G4 / G4b — мокрость и снег движка (Environment.wetness / snow → встроенные WETNESS / SNOW в fragment()).
##         Движок говорит, мокнет ли / заметает ли поверхность сверху, материал показывает это по своим настройкам и
##         добавляет свои источники (берег, почва, пещера, брызги) — max (terra_weather_in.gdshaderinc).
## Возможности на трассировке (E12, E20) — ещё и только Vulkan + GPU с ray query + настройка проекта
## rendering/raytracing/scene_acceleration_structures: rt_problem() — почему нет. Стенд по умолчанию на D3D12
## (rendering_device/driver.windows), из редактора (F5) — на Vulkan (run/main_run_args).
## Своим шейдерам (рельеф, кора) вариант E16 — тот же текст с «#define TERRA_E16» (e16_shader): участки
## «#ifdef TERRA_E16» компилируются только на сборке Mariner; на стоковом Godot — исходный шейдер без них.

const FEATURES := ["e10", "e11", "e12", "e13", "e14b", "e15a", "e15b", "e16", "e16b", "gb4", "e18", "e19", "e20", "e20d", "e23",
	"e24a", "e24b", "f1", "f3", "m1", "g1", "g4", "g4b", "g4c", "aa1", "dgm", "l1", "l2", "v1", "v5"]
const NAMES := {"e10": "кэш теней солнца", "e11": "контактные тени", "e12": "DDGI", "e13": "Hi-Z для всех",
	"e14b": "тени MultiMesh по каскадам", "e15a": "размытие движением", "e15b": "блики объектива",
	"e16": "самозатенение параллакса", "e16b": "глубина параллакса с ранним отсечением", "gb4": "материал один раз (в предпроходе)", "e18": "GTAO движка", "e19": "динамическое разрешение", "e20": "ReSTIR",
	"e20d": "трассированные тени за каскадами", "e23": "постобработка (GT7, CAS, зерно)", "e24a": "AMD FSR 3.1",
	"e24b": "генерация кадров FSR 3", "f1": "GTAO с толщиной", "f3": "цветокоррекция", "m1": "материалы CoD WWII",
	"g1": "карта сверху (укрытие)", "g4": "мокрость движка", "g4b": "снег движка", "g4c": "плёнка воды (WET_FILM)", "aa1": "аналитический край альфы",
	"dgm": "рассеяние крон в DDGI", "l1": "экранные зонды DDGI", "l2": "трассированные отражения",
	"v1": "кластерный LOD сеток", "v5": "программный растеризатор мелкой геометрии"}
## Возможности, которым нужна трассировка лучей на GPU (rt_problem()).
const RT_FEATURES := ["e12", "e20", "e20d", "dgm", "l1", "l2"]
const FSR3_MODE := 7       ## Viewport.SCALING_3D_MODE_FSR3 (E24a)
const SUN_ANGULAR_DIAMETER := 0.53   ## °, диск солнца (луна 0.52) — полутень трассированных теней

static var _cache := {}
## Тесты: подмена наличия возможностей ({"e16": false, …}); пусто — как в движке.
static var override := {}
## Замеры (veg_bench, GPUPROF): метки GPU вокруг наших вычислительных проходов (RenderingDevice.capture_timestamp,
## пары «имя>» / «имя<»; читает замер). В игре выкл — меток нет.
static var gpu_marks := false


## Метка GPU (поток рендера, вне compute list): начало / конец прохода name.
static func gpu_mark(rd: RenderingDevice, name: String, begin: bool) -> void:
	if gpu_marks and rd != null:
		rd.capture_timestamp(name + (">" if begin else "<"))
## Вариант E16 своих шейдеров: путь исходного → Shader (или исходный, если вариант не собрался).
static var _variants := {}


static func _has_prop(cls: String, prop: String) -> bool:
	if not ClassDB.class_exists(cls):
		return false
	for p in ClassDB.class_get_property_list(cls):
		if str(p["name"]) == prop:
			return true
	return false


static func _detect(f: String) -> bool:
	match f:
		"e10":
			return ClassDB.class_has_method("RenderingServer", "directional_shadow_cache_set_enabled")
		"e11":
			return _has_prop("DirectionalLight3D", "contact_shadow_length") or _has_prop("DirectionalLight3D", "shadow_contact_shadows_allow")
		"e13":
			return _has_prop("Viewport", "use_hiz_occlusion_culling")
		"e14b":
			return ClassDB.class_has_method("RenderingServer", "multimesh_set_indirect_shadow_culling")
		"e15a":
			return _has_prop("CameraAttributes", "motion_blur_enabled")
		"e15b":
			return _has_prop("CameraAttributes", "lens_flare_enabled")
		"e16":
			return _has_prop("BaseMaterial3D", "heightmap_self_shadow")
		"e16b":
			# режим шейдера depth_farther (патч E16b) — не свойство класса: пробный шейдер собирается только там, где он есть
			var probe6 := Shader.new()
			probe6.code = "shader_type spatial;\nrender_mode depth_farther;\nuniform float k;\nvoid fragment() { ALBEDO = vec3(k); }\n"
			return shader_compiled(probe6)
		"gb4":
			# режим шейдера material_prepass (патч GB4) — пробный шейдер собирается только там, где он есть
			var probe7 := Shader.new()
			probe7.code = "shader_type spatial;\nrender_mode material_prepass;\nuniform float k;\nvoid fragment() { ALBEDO = vec3(k); }\n"
			return shader_compiled(probe7)
		"e12":
			return _has_prop("Environment", "ddgi_enabled")
		"e18":
			return _has_prop("Environment", "ssao_gtao")
		"e19":
			return _has_prop("Viewport", "dynamic_resolution_enabled")
		"e20":
			return _has_prop("Environment", "restir_enabled") and _has_prop("Light3D", "light_restir")
		"e20d":
			return _has_prop("DirectionalLight3D", "restir_shadow_mode")
		"e23":
			return _has_prop("CameraAttributes", "image_sharpening")
		"e24a":
			return ClassDB.class_has_integer_constant("Viewport", "SCALING_3D_MODE_FSR3")
		"e24b":
			return ClassDB.class_has_integer_constant("Viewport", "SCALING_3D_MODE_FSR3") \
					and ClassDB.class_has_method("RenderingServer", "get_frame_generation_presented_count")
		"f1":
			return _has_prop("Environment", "ssao_gtao_thickness")
		"f3":
			return _has_prop("Environment", "color_grading_temperature")
		"m1":
			return ProjectSettings.has_setting("rendering/shading/overrides/multiscatter_diffuse")
		"g1":
			return _has_prop("Environment", "overhead_map_enabled")
		"g4":
			return _has_prop("Environment", "wetness")
		"g4b":
			return _has_prop("Environment", "snow")
		"g4c":
			# встроенное WET_FILM (патч G4c) — не свойство класса: пробный шейдер собирается только там, где оно есть
			var probe := Shader.new()
			probe.code = "shader_type spatial;\nuniform float k;\nvoid fragment() { WET_FILM = k; }\n"
			return shader_compiled(probe)
		"aa1":
			return ClassDB.class_has_integer_constant("BaseMaterial3D", "ALPHA_ANTIALIASING_FRINGE")
		"dgm":
			return _has_prop("GeometryInstance3D", "raytracing_scattering")
		"l1":
			return _has_prop("Environment", "ddgi_screen_probes_enabled")
		"l2":
			return _has_prop("Environment", "ddgi_reflections_enabled")
		"v1":
			return ClassDB.class_has_method("ArrayMesh", "build_cluster_lod")
		"v5":
			# растеризатор (0093) + цвет по буферу видимости (0094): свойство MultiMesh и режим шейдера
			if not _has_prop("MultiMesh", "software_raster"):
				return false
			var probe5 := Shader.new()
			probe5.code = "shader_type spatial;\nrender_mode visibility_resolve;\nuniform float k;\nvoid fragment() { ALBEDO = vec3(k); }\n"
			return shader_compiled(probe5)
	return false


## Есть ли возможность f (одна из FEATURES) в этой сборке движка.
static func has(f: String) -> bool:
	if override.has(f):
		return bool(override[f])
	if not _cache.has(f):
		_cache[f] = _detect(f)
	return bool(_cache[f])


## Что есть в этой сборке: {"e10": bool, …}.
static func available() -> Dictionary:
	var out := {}
	for f in FEATURES:
		out[f] = has(f)
	return out


## Почему трассировка лучей недоступна на этом ПК ("" — доступна): сборка с RT-сценой (E5a), Forward+, Vulkan,
## GPU с ray query, настройка проекта. Тесты: override {"rt": true / false}.
static func rt_problem() -> String:
	if override.has("rt"):
		return "" if bool(override["rt"]) else "нет трассировки (тест)"
	if not ClassDB.class_has_method("RenderSceneBuffersRD", "get_raytracing_tlas"):
		return "нужна сборка движка Mariner с трассировкой лучей"
	if RenderingServer.get_current_rendering_method() != "forward_plus":
		return "нужен рендерер Forward+"
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		return "нет RenderingDevice"
	var driver := RenderingServer.get_current_rendering_driver_name()
	if driver != "vulkan":
		return "нужен Vulkan (на %s трассировки нет): запуск с --rendering-driver vulkan или Project Settings > Rendering > Rendering Device > Driver = vulkan" % driver
	if not rd.has_feature(RenderingDevice.SUPPORTS_RAY_QUERY):
		return "видеокарта или драйвер без ray query (VK_KHR_ray_query)"
	if not bool(ProjectSettings.get_setting("rendering/raytracing/scene_acceleration_structures", false)):
		return "выключена настройка проекта rendering/raytracing/scene_acceleration_structures (нужен перезапуск)"
	return ""


## Возможность f есть в сборке и (для трассировки) работает на этом ПК: "" — да, иначе причина.
static func problem(f: String) -> String:
	if not has(f):
		return "нет в этой сборке движка (%s)" % f.to_upper()
	if f in RT_FEATURES:
		return rt_problem()
	if f == "e24b" and RenderingServer.get_current_rendering_driver_name() != "vulkan":
		return "генерация кадров FSR 3 — только на Vulkan"
	return ""


static func is_mariner() -> bool:
	for f in FEATURES:
		if has(f):
			return true
	return false


# ---------------- E10: кэш теней солнца ----------------

static func set_shadow_cache(on: bool) -> bool:
	if not has("e10"):
		return false
	RenderingServer.call("directional_shadow_cache_set_enabled", on)
	return true


## {cascades, hits, refreshes, uncached, static_instances, dynamic_instances, memory} или пусто.
static func shadow_cache_stats() -> Dictionary:
	if not has("e10") or not ClassDB.class_has_method("RenderingServer", "directional_shadow_cache_get_stats"):
		return {}
	var d = RenderingServer.call("directional_shadow_cache_get_stats")
	return d if d is Dictionary else {}


# ---------------- E11: контактные тени ----------------

static var _contact_m := 0.0 ## Godot 4.8: длина не задаётся (качество «Medium» проекта) - что просили, для строк состояния


static func set_contact_shadow(light: DirectionalLight3D, length_m: float) -> bool:
	if light == null or not has("e11"):
		return false
	if "contact_shadow_length" in light:
		light.set("contact_shadow_length", maxf(length_m, 0.0))
	elif "shadow_contact_shadows_allow" in light:
		# Godot 4.8 (решение D1 переноса): экранные контактные тени на весь проект, солнцу - разрешить.
		light.set("shadow_contact_shadows_allow", true)
		ProjectSettings.set_setting("rendering/lights_and_shadows/contact_shadow/enabled", length_m > 0.0)
	_contact_m = maxf(length_m, 0.0)
	return true


## Длина контактных теней солнца (м; 0 - выкл): E11 - со свойства, Godot 4.8 - последняя заданная.
static func contact_shadow_length(light: DirectionalLight3D) -> float:
	if light != null and "contact_shadow_length" in light:
		return float(light.get("contact_shadow_length"))
	return _contact_m if has("e11") else 0.0


# ---------------- E13: Hi-Z для всех экземпляров ----------------

static func set_hiz_all(vp: Viewport, on: bool) -> bool:
	if vp == null or not has("e13"):
		return false
	vp.set("use_hiz_occlusion_culling", on)
	return true


# ---------------- E14b: indirect MultiMesh по каскадам теней ----------------

## Экземпляры indirect MultiMesh (их пишет наш compute) движок делит по каскадам: каждый каскад рисует только свои.
static func set_indirect_shadow_culling(mm: RID, on: bool) -> bool:
	if not mm.is_valid() or not has("e14b"):
		return false
	RenderingServer.call("multimesh_set_indirect_shadow_culling", mm, on)
	return true


# ---------------- E15: размытие движением, блики объектива ----------------

## Размытие движением: mode "off" / "low" / "high" (у камеры игрока — слабая доля движения камеры).
const MOTION_BLUR := {
	"low": {"motion_blur_intensity": 0.35, "motion_blur_camera_motion": 0.25, "motion_blur_max_length": 0.025},
	"high": {"motion_blur_intensity": 0.7, "motion_blur_camera_motion": 0.5, "motion_blur_max_length": 0.04},
}


static func set_motion_blur(ca: CameraAttributes, mode: String) -> bool:
	if ca == null or not has("e15a"):
		return false
	var on := MOTION_BLUR.has(mode)
	ca.set("motion_blur_enabled", on)
	if on:
		var p: Dictionary = MOTION_BLUR[mode]
		for k in p:
			ca.set(k, p[k])
	return true


static func set_lens_flare(ca: CameraAttributes, on: bool) -> bool:
	if ca == null or not has("e15b"):
		return false
	ca.set("lens_flare_enabled", on)
	return true


# ---------------- трассировка: RT-сцена вьюпорта, исключения, ReSTIR, DDGI ----------------

## Узел не идёт в RT-сцену (E12 GeometryInstance3D.raytracing_mode = Disabled): сетки, смещённые в вершинном
## шейдере (рельеф CDLOD, море) — в RT-сцене они были бы плоскими. Без E12 — ничего.
static func rt_exclude(gi: GeometryInstance3D) -> bool:
	if gi == null or not ("raytracing_mode" in gi):
		return false
	gi.set("raytracing_mode", 2)
	return true


## Только для лучей (заместитель: не рисуется, без карт теней) — RAYTRACING_MODE_ONLY.
static func rt_only(gi: GeometryInstance3D) -> bool:
	if gi == null or not ("raytracing_mode" in gi):
		return false
	gi.set("raytracing_mode", 1)
	return true


## 14.11, рассеивающая среда для DDGI (движок DG-M, GeometryInstance3D.raytracing_scattering): доля света остановленного
## узлом луча зонда, которая идёт дальше, рассеянная листвой (цвет — оттенок альбедо), до трёх раз на луч; 0 — обычная
## поверхность. Заместитель кроны — не оболочка, а листва. Без DG-M — ничего.
static func set_rt_scattering(gi: GeometryInstance3D, v: float) -> bool:
	if gi == null or not ("raytracing_scattering" in gi):
		return false
	gi.set("raytracing_scattering", clampf(v, 0.0, 1.0))
	return true


## RT-сцена вьюпорта (E5a): строится, пока on.
static func set_rt_scene(vp: Viewport, on: bool) -> bool:
	if vp == null or not ("raytracing_scene_enabled" in vp):
		return false
	vp.set("raytracing_scene_enabled", on)
	return true


## Трассированные тени светила (E20b) за каскадами карт теней (E20d). light_angular_distance — диск светила.
static func set_rt_sun_shadow(env: Environment, light: DirectionalLight3D, on: bool) -> bool:
	if env == null or light == null or not has("e20") or not has("e20d"):
		return false
	env.set("restir_enabled", on)
	light.set("light_restir", on)
	light.set("restir_shadow_mode", 1)
	if on and light.light_angular_distance < 0.1:
		light.light_angular_distance = SUN_ANGULAR_DIAMETER
	return true


## Экранные зонды (L1) и трассированные отражения (L2) включаются вместе с DDGI; выключатели — для замеров.
static var screen_probes := true
## 26.11: клетка экранных зондов, пикс. 3D (8 или 16; у движка по умолчанию 16). С 16 на тонких стволах на фоне дальней
## листвы появлялись и пропадали тёмные пятна (замер sprobe_bench, время остановлено, 59 пар кадров: клеток со
## вспышкой вне краёв 10 → 0, наибольшая 25 → 4 из 255; накопление 0.98 не помогло). Цена: 0.8 → 2.9 мс при 960×540.
static var screen_probe_size := 8
static var reflections := true


## DDGI (E12): зонды у камеры, лучи к горизонту попадают в плоскость моря на sea_level.
static func set_ddgi(env: Environment, on: bool, sea_level := 0.0, sea := true) -> bool:
	if env == null or not has("e12"):
		return false
	env.set("ddgi_enabled", on)
	if on:
		env.set("ddgi_sea_enabled", sea)
		env.set("ddgi_sea_level", sea_level)
	# L1 / L2 (17.11): экранные зонды — контактный отражённый свет между камнями и в ложбинах; отражения по лучам —
	# мокрый грунт и лужи отражают то, что над ними, а не небо. Обоим нужен DDGI.
	if has("l1"):
		env.set("ddgi_screen_probes_enabled", on and screen_probes)
		env.set("ddgi_screen_probes_size", screen_probe_size)
	if has("l2"):
		env.set("ddgi_reflections_enabled", on and screen_probes and reflections)
	return true


# ---------------- E18: GTAO движка ----------------

## GTAO движка с bent normals (вместо SSAO Godot). on = false — SSAO окружения выключается.
## F1: thickness — толщина предметов на экране, м (0.5 по умолчанию движка; 0 — прежний GTAO по горизонтам);
## < 0 — не трогать.
static func set_engine_gtao(env: Environment, on: bool, thickness := -1.0) -> bool:
	if env == null or not has("e18"):
		return false
	env.ssao_enabled = on
	env.set("ssao_gtao", on)
	env.set("ssao_bent_normals", on)
	if thickness >= 0.0 and has("f1"):
		env.set("ssao_gtao_thickness", thickness)
	return true


# ---------------- F3: цветокоррекция ----------------

## Нейтральная цветокоррекция (значения по умолчанию движка): ключи — свойства Environment без «color_grading_».
const GRADING_NEUTRAL := {"temperature": 6500.0, "tint": 0.0, "shadows": Color(1, 1, 1), "midtones": Color(1, 1, 1),
	"highlights": Color(1, 1, 1), "slope": Vector3.ONE, "offset": Vector3.ZERO, "power": Vector3.ONE, "saturation": 1.0}


## Цветокоррекция F3: g — словарь как GRADING_NEUTRAL (недостающее — нейтрально). false — нет в сборке.
static func set_color_grading(env: Environment, g: Dictionary) -> bool:
	if env == null or not has("f3"):
		return false
	if env.get("color_grading_enabled") != null:
		env.set("color_grading_enabled", true)
	for k in GRADING_NEUTRAL:
		env.set("color_grading_" + k, g.get(k, GRADING_NEUTRAL[k]))
	return true


## Смесь профилей цветокоррекции: profiles — [словарь, …], w — веса (сумма любая, > 0).
static func blend_grading(profiles: Array, w: PackedFloat32Array) -> Dictionary:
	var out := {}
	var sw := 0.0
	for i in mini(profiles.size(), w.size()):
		sw += maxf(w[i], 0.0)
	if sw <= 0.0:
		return GRADING_NEUTRAL.duplicate()
	for k in GRADING_NEUTRAL:
		var acc = null
		for i in mini(profiles.size(), w.size()):
			var v = (profiles[i] as Dictionary).get(k, GRADING_NEUTRAL[k])
			var wi := maxf(w[i], 0.0) / sw
			acc = v * wi if acc == null else acc + v * wi
		out[k] = acc
	return out


# ---------------- E19: динамическое разрешение ----------------

## Цель — fps (0 — выкл.): масштаб 3D держит время кадра GPU, не ниже min_scale.
static func set_dynamic_resolution(vp: Viewport, fps: int, min_scale := 0.5) -> bool:
	if vp == null or not has("e19"):
		return false
	vp.set("dynamic_resolution_enabled", fps > 0)
	if fps > 0:
		vp.set("dynamic_resolution_target_ms", 1000.0 / float(fps))
		vp.set("dynamic_resolution_min_scale", min_scale)
	return true


# ---------------- E23: постобработка ----------------

static func set_sharpening(ca: CameraAttributes, amount: float) -> bool:
	if ca == null or not has("e23"):
		return false
	ca.set("image_sharpening", clampf(amount, 0.0, 1.0))
	return true


static func set_film_grain(ca: CameraAttributes, amount: float) -> bool:
	if ca == null or not has("e23"):
		return false
	ca.set("image_film_grain", maxf(amount, 0.0))
	return true


## Тонмаппер GT7 (E23) — есть ли (Environment.TONE_MAPPER_GT7).
static func gt7_tonemapper() -> int:
	if not ClassDB.class_has_integer_constant("Environment", "TONE_MAPPER_GT7"):
		return -1
	return ClassDB.class_get_integer_constant("Environment", "TONE_MAPPER_GT7")


# ---------------- E16: свои шейдеры с самозатенением ----------------

## Определения вариантов своих шейдеров по возможностям сборки: TERRA_E16 (самозатенение), TERRA_G1 (OVERHEAD_COVER),
## TERRA_G4 (WETNESS), TERRA_G4B (SNOW) — участки «#ifdef» компилируются только там, где встроенные есть.
const VARIANT_DEFS := {"e16": "TERRA_E16", "g1": "TERRA_G1", "g4": "TERRA_G4", "g4b": "TERRA_G4B", "g4c": "TERRA_G4C", "aa1": "TERRA_AA1", "v5": "TERRA_V5"}


## Рельеф пишет глубину точки параллакса (TERRA_POMZ в terra_terrain.gdshader): нужен E16 (свой проход глубины у
## шейдера с DEPTH). Ставить ДО создания рельефа. Дороже (нет раннего теста глубины) — только где на грунте стоят сетки.
static var pom_depth := false
## 20.11 (патч GB4): материал рельефа считается один раз — в предпроходе; цветовой проход читает его с экрана (цвет,
## нормаль, шероховатость, затенение щелей, самозатенение параллакса, плёнка воды) и только освещает. Ставить ДО
## создания рельефа. Не для рельефа с дырами в сетке (воксельные куски) и со снегом (его рассеяние не передаётся);
## отладочные виды рельефа (EMISSION) с ним не работают.
static var material_prepass := false


## 25.11, опыт «просвет листвы» (terra_plant_leaf.gdshader, TERRA_LEAF_SSS): направленный просвет и свет сквозь крону
## (пропускание Godot по карте теней; листва идёт через проход экранного рассеяния). Ставить ДО создания леса
## (варианты шейдеров кэшируются); для замера — переменная окружения TERRA_LEAF_SSS=1.
static var leaf_sss := OS.get_environment("TERRA_LEAF_SSS") == "1"


static func pom_depth_on() -> bool:
	return pom_depth and has("e16")


static func variant_defines() -> PackedStringArray:
	var out := PackedStringArray()
	for f in VARIANT_DEFS:
		if has(f):
			out.append(VARIANT_DEFS[f])
	if leaf_sss:
		out.append("TERRA_LEAF_SSS")
	if pom_depth_on():
		out.append("TERRA_POMZ")
		# 19.11 (патч E16b): глубина параллакса — только дальше сетки; движок объявляет это видеокарте, и закрытые
		# пиксели рельефа отбрасываются по глубине сетки ДО шейдера (иначе каждый проходит весь материал)
		if has("e16b"):
			out.append("TERRA_POMZ_FAR")
	if material_prepass and has("gb4") and (not pom_depth_on() or has("e16b")):
		out.append("TERRA_MPREPASS")
	return out


## Вариант шейдера base с определениями возможностей сборки (variant_defines) после shader_type. Нет ни одной — base;
## вариант не собрался (нет униформ после компиляции — ошибка разбора) — исходный (с предупреждением). Имя — с E16
## по истории (сначала был только E16).
static func e16_shader(base: Shader) -> Shader:
	var defs := variant_defines()
	if base == null or defs.is_empty():
		return base
	var key := base.resource_path if base.resource_path != "" else str(base.get_instance_id())
	if _variants.has(key):
		return _variants[key]
	var sh := Shader.new()
	sh.code = variant_code(base.code, defs)
	sh.set_meta(&"terra_base", base.resource_path)
	if not shader_compiled(sh):
		push_warning("TerraEngine: вариант %s шейдера %s не собрался — исходный шейдер" % [",".join(defs), key])
		sh = base
	_variants[key] = sh
	return sh


## 25.11: кайма листвы (TERRA_AA1, render_mode alpha_fringe) — третий проход той же геометрии (замер fps_fill: ~35 мс
## у земли и от числа пикселей почти не зависит). Кайму держат только LOD ниже fringe_lods (1 — только LOD 0; 3 — все,
## как было); у остальных поверхности листвы, цветов и плодов получают материал-двойник без каймы (strip_fringe).
## Ставить ДО создания леса: сетки в кэше правятся на месте.
static var fringe_lods := 1
## 26.11: то же для травы отдельно (0 — трава без каймы): разделить цену каймы травы и деревьев
static var fringe_lods_grass := 1
## 26.11: дальняя трава ковром в шейдере рельефа (terra_terrain.gdshader, herb_carpet): вкл 1/0, начало (м), полный (м),
## высота трав (м). Ставить ДО создания леса; геометрию травы дальше «полного» убирает тот, кто включает (стенд).
## 27.11: высота 0.45 → 0.28 — основа травостоя теперь низкий дёрн (flora.json: grass_turf), высокие злаки — пятнами
static var herb_carpet := Vector4(0.0, 18.0, 36.0, 0.28)
static var herb_carpet_allow := false   ## 28.11: ковёр в шейдере рельефа разрешён (стенд; false — убран)
## 27.11: ковёр и вблизи, подложкой под дёрн: сила (0 — нет), высота вблизи — доля высоты ковра
static var herb_carpet_near := Vector2(1.0, 0.8)
const FRINGE_FILES := ["terra_plant_leaf.gdshader", "terra_plant_flower.gdshader", "terra_plant_fruit.gdshader"]


## Вариант шейдера base без TERRA_AA1 (остальные определения — как у e16_shader). Звать в главном потоке (сборка).
static func plain_shader(base: Shader) -> Shader:
	if base == null:
		return base
	var defs := variant_defines()
	var i := defs.find("TERRA_AA1")
	if i < 0:
		return e16_shader(base)
	defs.remove_at(i)
	if defs.is_empty():
		return base
	var key := (base.resource_path if base.resource_path != "" else str(base.get_instance_id())) + "|plain"
	if _variants.has(key):
		return _variants[key]
	var sh := Shader.new()
	sh.code = variant_code(base.code, defs)
	sh.set_meta(&"terra_base", base.resource_path)
	sh.set_meta(&"terra_plain", true)
	if not shader_compiled(sh):
		push_warning("TerraEngine: вариант без каймы шейдера %s не собрался — с каймой" % key)
		sh = e16_shader(base)
	_variants[key] = sh
	return sh


## Сетка дальнего LOD: поверхности с каймой → материал-двойник без каймы (двойник хранится у исходного материала).
static func strip_fringe(m: Mesh, lod: int, grass := false) -> void:
	if m == null or lod < (fringe_lods_grass if grass else fringe_lods) or not has("aa1"):
		return
	for si in m.get_surface_count():
		var mat := m.surface_get_material(si) as ShaderMaterial
		if mat == null or mat.shader == null or mat.shader.has_meta(&"terra_plain"):
			continue
		if not (shader_file(mat.shader) in FRINGE_FILES):
			continue
		var tw = mat.get_meta(&"terra_plain_twin", null)
		if tw == null:
			var base_path := str(mat.shader.get_meta(&"terra_base", mat.shader.resource_path))
			var base: Shader = null
			if base_path != "":
				base = load(base_path) as Shader
			var key := base_path + "|plain"
			if base == null or not _variants.has(key):
				continue                    # вариант без каймы не собран (plain_shader не звали) — как есть
			tw = mat.duplicate()
			(tw as ShaderMaterial).shader = _variants[key]
			mat.set_meta(&"terra_plain_twin", tw)
		m.surface_set_material(si, tw)


## Уже собранный вариант (e16_shader звали в главном потоке) или base — для потоков сборки растений.
static func e16_cached(base: Shader) -> Shader:
	if base == null or variant_defines().is_empty():
		return base
	var key := base.resource_path if base.resource_path != "" else str(base.get_instance_id())
	return _variants.get(key, base)


static func variant_code(code: String, defs: PackedStringArray) -> String:
	var d := ""
	for x in defs:
		d += "#define %s\n" % x
	var i := code.find("shader_type")
	var eol := code.find("\n", i) if i >= 0 else -1
	if eol < 0:
		return d + code
	return code.substr(0, eol + 1) + d + code.substr(eol + 1)


## Шейдер с «#define TERRA_E16» (без проверки возможностей; тесты — по тексту).
static func e16_variant_of(base: Shader) -> Shader:
	var sh := Shader.new()
	sh.code = e16_code(base.code)
	sh.set_meta(&"terra_base", base.resource_path)
	return sh


static func e16_code(code: String) -> String:
	var i := code.find("shader_type")
	var eol := code.find("\n", i) if i >= 0 else -1
	if eol < 0:
		return "#define TERRA_E16\n" + code
	return code.substr(0, eol + 1) + "#define TERRA_E16\n" + code.substr(eol + 1)


## Шейдер собрался: у него есть униформы (у нашего рельефа и коры они всегда есть; при ошибке разбора списка нет).
## Без устройства рендера (headless) не проверить — false.
static func shader_compiled(sh: Shader) -> bool:
	if sh == null or RenderingServer.get_rendering_device() == null:
		return false
	return sh.get_shader_uniform_list().size() > 0


## Имя файла шейдера (у варианта E16 — исходного): для проверок «какой это материал» по файлу.
static func shader_file(sh: Shader) -> String:
	if sh == null:
		return ""
	if sh.resource_path != "":
		return sh.resource_path.get_file()
	return str(sh.get_meta(&"terra_base", "")).get_file()


## Солнце сцены: первый видимый DirectionalLight3D с тенью (иначе — первый видимый). → null, если нет.
static func find_sun(root: Node) -> DirectionalLight3D:
	if root == null:
		return null
	var best: DirectionalLight3D = null
	for n in root.find_children("*", "DirectionalLight3D", true, false):
		var l := n as DirectionalLight3D
		if l == null or not l.is_visible_in_tree():
			continue
		if l.shadow_enabled:
			return l
		if best == null:
			best = l
	return best


## Направление на солнце (мир) у света l (свет идёт вдоль −Z узла).
static func to_sun(l: DirectionalLight3D) -> Vector3:
	return l.global_transform.basis.z.normalized() if l != null else Vector3.UP
