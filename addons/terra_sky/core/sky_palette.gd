class_name SkyPalette
extends RefCounted
## Свой цвет неба по состояниям (UI1, docs/mariner_ui_plan.md). Небо считается физически; палитра задаёт для
## каждого состояния оттенок зенита, горизонта, отражения в море и солнечного света, насыщенность и яркость неба.
## Режим: 0 - физика (оттенок не применяется), 1 - смешать (доля amt), 2 - заменить. Состояния по высоте солнца
## (день, золотой час, сумерки, ночь) и погоде (облачно, шторм) плавно смешиваются - как и физическое небо.
## Оттенок сохраняет яркость неба (меняется только цвет), яркость - отдельный множитель val.
## Хранение: user://sky_palette.json - текущая палитра и сохранённые игроком.
## WS0: перенос из Mariner Simulator (scripts/fx/sky_palette.gd); в Terra палитру берёт TerraSky (небо и свет).

const STATES := ["day", "golden", "civil", "nautical", "night", "overcast", "storm"]
const STATE_NAMES := {"day": "Clear day", "golden": "Golden hour", "civil": "Civil twilight",
	"nautical": "Nautical twilight", "night": "Night", "overcast": "Overcast", "storm": "Storm"}
const PATH := "user://sky_palette.json"
## оттенки по умолчанию [тон°, насыщенность] - близко к физическому небу, чтобы «смешать» начиналось с правдоподобного
const DEFAULTS := {
	"day": {"zen": [215, 0.6], "hor": [205, 0.25], "sea": [200, 0.45], "sun": [45, 0.1]},
	"golden": {"zen": [220, 0.45], "hor": [30, 0.7], "sea": [25, 0.5], "sun": [32, 0.6]},
	"civil": {"zen": [230, 0.5], "hor": [15, 0.55], "sea": [230, 0.4], "sun": [20, 0.6]},
	"nautical": {"zen": [235, 0.6], "hor": [240, 0.4], "sea": [235, 0.45], "sun": [230, 0.4]},
	"night": {"zen": [225, 0.5], "hor": [220, 0.35], "sea": [220, 0.4], "sun": [215, 0.3]},
	"overcast": {"zen": [210, 0.08], "hor": [210, 0.06], "sea": [200, 0.15], "sun": [210, 0.05]},
	"storm": {"zen": [205, 0.15], "hor": [190, 0.12], "sea": [185, 0.25], "sun": [200, 0.1]},
}
const BUILTIN := ["physics", "grey_day", "green_sunset", "pastel", "noir"]
const BUILTIN_NAMES := {"physics": "Physics", "grey_day": "Grey clear day", "green_sunset": "Green sunset",
	"pastel": "Pastel", "noir": "Black and white"}

var states := {}          ## id состояния -> настройки
var user_palettes := {}   ## имя -> {id состояния -> настройки}
var current := "physics"  ## выбранная палитра (встроенная id или имя игрока)
var edit := "day"         ## состояние, которое правят в панели
var preview := false      ## показывать редактируемое состояние сейчас (вместо времени суток и погоды)
var dirty := false


func _init() -> void:
	states = builtin("physics")
	load_file()


static func default_state(id: String) -> Dictionary:
	var d: Dictionary = DEFAULTS[id]
	return {"mode": 0, "amt": 0.5, "zen": (d["zen"] as Array).duplicate(), "hor": (d["hor"] as Array).duplicate(),
		"sea": (d["sea"] as Array).duplicate(), "sun": (d["sun"] as Array).duplicate(), "sat": 1.0, "val": 1.0}


static func builtin(id: String) -> Dictionary:
	var s := {}
	for st in STATES:
		s[st] = default_state(st)
	match id:
		"grey_day":
			s["day"].merge({"mode": 2, "zen": [210, 0.03], "hor": [210, 0.02], "sea": [200, 0.06], "sun": [40, 0.04], "sat": 0.7}, true)
			s["golden"].merge({"mode": 1, "amt": 0.5, "zen": [210, 0.05], "hor": [30, 0.2], "sat": 0.8}, true)
		"green_sunset":
			s["golden"].merge({"mode": 2, "zen": [175, 0.45], "hor": [95, 0.75], "sea": [110, 0.55], "sun": [80, 0.5]}, true)
			s["civil"].merge({"mode": 1, "amt": 0.75, "zen": [190, 0.5], "hor": [120, 0.6], "sea": [140, 0.5], "sun": [100, 0.4]}, true)
		"pastel":
			for st in STATES:
				s[st].merge({"mode": 1, "amt": 0.3, "sat": 0.7, "val": 1.1}, true)
		"noir":
			for st in STATES:
				s[st]["sat"] = 0.0
	return s


## Имена палитр для списка: [[id, имя]] (встроенные переводятся, свои - как сохранены).
func palette_list() -> Array:
	var out := []
	for id in BUILTIN:
		out.append([id, TranslationServer.translate(BUILTIN_NAMES[id])])
	var names := user_palettes.keys()
	names.sort()
	for n in names:
		out.append([n, n])
	return out


func apply_palette(id: String) -> void:
	if id in BUILTIN:
		states = builtin(id)
	elif user_palettes.has(id):
		states = _copy(user_palettes[id])
	else:
		return
	current = id
	dirty = true


func save_as(pname: String) -> String:
	pname = pname.strip_edges()
	if pname == "" or pname in BUILTIN:
		return ""
	user_palettes[pname] = _copy(states)
	current = pname
	dirty = true
	return pname


func delete(pname: String) -> void:
	if user_palettes.erase(pname):
		if current == pname:
			current = "physics"
		dirty = true


func reset_state(id: String) -> void:
	states[id] = default_state(id)
	dirty = true


## Значение настройки редактируемого состояния: mode, amt, sat, val, zen_h, zen_s, hor_h ... sun_s.
func set_param(key: String, v: float) -> void:
	var s: Dictionary = states[edit]
	if key in ["zen_h", "zen_s", "hor_h", "hor_s", "sea_h", "sea_s", "sun_h", "sun_s"]:
		var c: Array = s[key.left(3)]
		c[0 if key.ends_with("_h") else 1] = v
	else:
		s[key] = v
	dirty = true


static func rgb(c: Array) -> Vector3:
	var k := Color.from_hsv(fposmod(float(c[0]), 360.0) / 360.0, clampf(float(c[1]), 0.0, 1.0), 1.0)
	return Vector3(k.r, k.g, k.b)


## Доли состояний по высоте солнца (°), облачности и шторму - в сумме 1.
func weights(sun_alt: float, cov: float, st: float) -> Dictionary:
	if preview:
		return {edit: 1.0}
	var e := sun_alt
	var s_day := smoothstep(6.0, 12.0, e)
	var s_gold := smoothstep(-2.0, 1.0, e)
	var s_civ := smoothstep(-8.0, -5.0, e)
	var s_nau := smoothstep(-14.0, -11.0, e)
	var w_storm := clampf(st, 0.0, 1.0)
	var w_over := clampf((cov - 0.6) / 0.3, 0.0, 1.0) * (1.0 - w_storm)
	var k := 1.0 - w_storm - w_over
	return {"day": s_day * k, "golden": s_gold * (1.0 - s_day) * k, "civil": s_civ * (1.0 - s_gold) * k,
		"nautical": s_nau * (1.0 - s_civ) * k, "night": (1.0 - s_nau) * k, "overcast": w_over, "storm": w_storm}


## Итог для неба и света: mix (доля оттенка), zen/hor/sea/sun (цвета), sat, val.
func evaluate(sun_alt: float, cov: float, st: float) -> Dictionary:
	var w := weights(sun_alt, cov, st)
	var mix := 0.0
	var sat := 0.0
	var val := 0.0
	var wsum := 0.0
	var acc := {"zen": Vector3.ZERO, "hor": Vector3.ZERO, "sea": Vector3.ZERO, "sun": Vector3.ZERO}
	for id in w:
		var wi: float = w[id]
		if wi <= 0.0:
			continue
		var s: Dictionary = states[id]
		var mode := int(s["mode"])
		var m := 0.0 if mode == 0 else (1.0 if mode == 2 else clampf(float(s["amt"]), 0.0, 1.0))
		sat += wi * float(s["sat"])
		val += wi * float(s["val"])
		mix += wi * m
		if m > 0.0:
			wsum += wi * m
			for c in acc:
				acc[c] += rgb(s[c]) * wi * m
	var out := {"mix": mix, "sat": sat, "val": val}
	for c in acc:
		out[c] = (acc[c] / wsum) if wsum > 0.0 else Vector3.ONE
	return out


## Цвет с оттенком палитры: яркость (luma) - своя, цвет - от tint, доля k.
static func tint(c: Color, t: Vector3, k: float) -> Color:
	if k <= 0.0:
		return c
	var l := 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
	var lt := maxf(0.2126 * t.x + 0.7152 * t.y + 0.0722 * t.z, 0.05)
	var n := t / lt * l
	return c.lerp(Color(n.x, n.y, n.z, c.a), clampf(k, 0.0, 1.0))


# ---------------- файл ----------------

func load_file() -> void:
	var f := FileAccess.open(PATH, FileAccess.READ)
	if f == null:
		return
	var j = JSON.parse_string(f.get_as_text())
	if not (j is Dictionary):
		return
	current = str(j.get("current", "physics"))
	if j.get("states") is Dictionary:
		states = _merge(j["states"])
	if j.get("palettes") is Dictionary:
		for n in j["palettes"]:
			if j["palettes"][n] is Dictionary:
				user_palettes[n] = _merge(j["palettes"][n])


func save_file() -> void:
	dirty = false
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"version": 1, "current": current, "states": states, "palettes": user_palettes}, " "))


## Из файла: недостающие состояния и поля - по умолчанию (старые файлы, ручные правки).
func _merge(src: Dictionary) -> Dictionary:
	var out := {}
	for st in STATES:
		var d := default_state(st)
		if src.get(st) is Dictionary:
			for k in d:
				if src[st].has(k):
					d[k] = src[st][k]
		out[st] = d
	return out


static func _copy(s: Dictionary) -> Dictionary:
	return s.duplicate(true)
