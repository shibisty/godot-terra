class_name TerraGrading
extends Node
## CG1 (07.11, после патча движка 0047 F3): цветокоррекция по окружению — профили «открыто», «лес», «под водой»
## смешиваются по весам у камеры и каждый кадр уходят в Environment.color_grading_* (TerraEngine.set_color_grading).
## Веса: лес — покрытие кронами вокруг камеры (TerraLocalFog.cover_at, карта флоры) × камера у земли (до ~40 м над
## ней); под водой — TerraUnderwater (глубина камеры); открыто — остальное. Сглаживание — tau с (без скачков у опушки).
## Цветокоррекция задаёт настроение, свет должен быть верным и без неё (amount = 0 — нейтрально).
## На сборке без F3 — ничего не делает.

@export var amount := 1.0                ## сила всех профилей (0 — нейтрально, 1 — как задано, 2 — с перебором)
@export var tau := 1.5                   ## с, сглаживание весов
var env: Environment
var camera: Camera3D
var local_fog: Node                       ## TerraLocalFog (cover_at, height_above_ground)
var underwater: Node                      ## TerraUnderwater (depth, effect.active)

## Профили (ключи — как TerraEngine.GRADING_NEUTRAL); первые подборы — мягкие, правка по кадрам ПК (CG2).
var profiles := {
	"open": {},
	# под пологом (CG1b, кадры 17:38: power 1.04 темнил на 12% - убран): тени чуть холоднее, света теплее (солнце в
	# окнах), середина чуть светлее; с GTAO движка листва насыщеннее - насыщенность 0.95, оттенок к пурпуру +0.03
	"forest": {"shadows": Color(0.97, 1.0, 1.02), "midtones": Color(1.03, 1.03, 1.02), "highlights": Color(1.05, 1.0, 0.93),
		"saturation": 0.95, "tint": 0.03},
	# под водой: цвет делает эффект «под водой»; здесь — чуть меньше насыщенности и мягче света
	"underwater": {"saturation": 0.92, "highlights": Color(0.97, 1.0, 1.02)},
}
var weights := {"open": 1.0, "forest": 0.0, "underwater": 0.0}   ## сглаженные веса (отчёт, F3)
var _last := {}
var _on := false


func _process(delta: float) -> void:
	if env == null or not TerraEngine.has("f3"):
		return
	var cam := camera if camera != null and is_instance_valid(camera) else get_viewport().get_camera_3d()
	if cam == null:
		return
	var w := target_weights(cam)
	var k := 1.0 - exp(-delta / maxf(tau, 0.01))
	for n in weights:
		weights[n] = lerpf(float(weights[n]), float(w.get(n, 0.0)), k)
	apply()


## Веса окружения у камеры сейчас (без сглаживания).
func target_weights(cam: Camera3D) -> Dictionary:
	var p := cam.global_position
	var under := 0.0
	if underwater != null and is_instance_valid(underwater):
		var d := float(underwater.get("depth"))
		var fx = underwater.get("effect")
		if fx != null and bool(fx.get("active")):
			under = clampf(d / 1.5 + 0.3, 0.0, 1.0)
	var forest := 0.0
	if local_fog != null and is_instance_valid(local_fog) and local_fog.has_method("cover_at"):
		var c := float(local_fog.cover_at(p.x, p.z, 20.0))
		var hag := float(local_fog.height_above_ground(p))
		var low := 1.0 if is_nan(hag) else 1.0 - smoothstep(25.0, 60.0, hag)
		forest = smoothstep(0.2, 0.6, c) * low * (1.0 - under)
	return {"open": maxf(1.0 - forest - under, 0.0), "forest": forest, "underwater": under}


## Смешать профили по текущим весам × amount и отдать окружению (только если изменилось).
func apply() -> void:
	var names := ["open", "forest", "underwater"]
	var pr := []
	var ww := PackedFloat32Array()
	for n in names:
		pr.append(profiles.get(n, {}))
		ww.append(float(weights.get(n, 0.0)))
	var g := TerraEngine.blend_grading(pr, ww)
	if amount != 1.0:
		var nz := TerraEngine.GRADING_NEUTRAL
		for key in g:
			g[key] = nz[key] + (g[key] - nz[key]) * amount
	if _on and _same(g, _last):
		return
	_last = g
	_on = TerraEngine.set_color_grading(env, g)


static func _same(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for k in a:
		var x = a[k]
		var y = b.get(k)
		if y == null:
			return false
		if x is float:
			if absf(x - y) > (0.5 if k == "temperature" else 1e-4):
				return false
		elif x is Color:
			if (x as Color).is_equal_approx(y) == false and absf(x.r - y.r) + absf(x.g - y.g) + absf(x.b - y.b) > 3e-4:
				return false
		elif x is Vector3:
			if ((x as Vector3) - (y as Vector3)).length() > 1e-4:
				return false
	return true


## Строка отчёта: веса и сила.
func describe() -> String:
	if not TerraEngine.has("f3"):
		return "цветокоррекция: нет в сборке"
	return "цветокоррекция x%.1f: открыто %.2f, лес %.2f, под водой %.2f" % [amount, weights["open"], weights["forest"],
		weights["underwater"]]
