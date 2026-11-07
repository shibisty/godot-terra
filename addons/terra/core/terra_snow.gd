@tool
class_name TerraSnow
extends RefCounted
## Снег-погода (claude/landforms_plan.md, раздел 19): одно значение на всю сцену — сколько снега выпало (0..1, слоем
## поверх материалов) и ветер (рябь, сугробы) — раздаётся всем материалам с terra_snow.gdshaderinc: рельефу
## (TerraRenderer), деревьям (кора, листья, хвоя, цветы — TerraPlantLab), дорогам. Материалы регистрируются при
## создании (слабые ссылки), новое значение — сразу во все живые.
##   TerraSnow.set_weather(0.6, 45.0)     # 60 % снега, ветер на 45°
## Способ укладки (как снег ложится на материал) — пресетом или по частям (terra_snow.gdshaderinc, uniform snow_*):
##   TerraSnow.set_style("wind")                       # пресет из STYLES
##   TerraSnow.set_style("settled", {"edge": 0.02})    # пресет + свои значения

## Части способа (ключ → uniform snow_<ключ>):
##   h_dir    — высота материала: +1 засыпка низин (снег осел), −1 шапки на выступах (свежий в штиль), 0 — не важна;
##   dust_w   — пороша на гранях вверх, пятнами (0..1); dust_deg — грань «вверх» до этого угла, °;
##   noise_w  — пятна по маске шума (0..1, доля площади ≈ количеству); noise_m — их размер, м;
##   edge     — ширина края засыпки (0.01 резко … 0.15 мягко); shed_deg — круче не держится, °;
##   drape    — толстый снег сглаживает рельеф материала (0 — повторяет, 1 — гладкий);
##   nmode    — нормаль: 0 смешать, 1 сложить наклоны (рельеф материала проступает сквозь тонкий снег), 2 заменить;
##   curv     — крупная форма: в ложбинах больше, на рёбрах меньше (только рельеф; < 0 — наоборот);
##   sparkle, sss — искры льдинок, рассеяние под поверхностью.
const KEYS := ["h_dir", "dust_w", "dust_deg", "noise_w", "noise_m", "edge", "shed_deg", "drape", "nmode", "curv",
	"sparkle", "sss"]
const STYLES := {
	# осевший (по умолчанию): заполняет низины материала, пороша на полках, сходит с крутого
	"settled": {"h_dir": 1.0, "dust_w": 1.0, "dust_deg": 40.0, "noise_w": 0.0, "noise_m": 1.5, "edge": 0.06,
		"shed_deg": 60.0, "drape": 0.85, "nmode": 0, "curv": 4.0, "sparkle": 1.0, "sss": 0.4},
	# свежий, штиль: шапками на выступах (верх камней, кочек), держится и на крутом, рельеф материала проступает
	"fresh_calm": {"h_dir": -0.7, "dust_w": 1.0, "dust_deg": 50.0, "noise_w": 0.0, "noise_m": 1.5, "edge": 0.1,
		"shed_deg": 70.0, "drape": 0.5, "nmode": 1, "curv": 1.0, "sparkle": 1.2, "sss": 0.45},
	# пятнами: проталины по маске шума (весна, тонкий снег), край резкий
	"patchy": {"h_dir": 0.5, "dust_w": 0.5, "dust_deg": 40.0, "noise_w": 1.0, "noise_m": 2.5, "edge": 0.04,
		"shed_deg": 55.0, "drape": 0.8, "nmode": 0, "curv": 4.0, "sparkle": 0.8, "sss": 0.4},
	# ветер: сдут с рёбер и выпуклого, надувы в ложбинах, гладкий плотный наст
	"wind": {"h_dir": 1.0, "dust_w": 0.35, "dust_deg": 30.0, "noise_w": 0.3, "noise_m": 6.0, "edge": 0.03,
		"shed_deg": 50.0, "drape": 0.95, "nmode": 1, "curv": 9.0, "sparkle": 0.7, "sss": 0.35},
	# мокрый, тает: держится только на ровном, край резкий, своя гладкая нормаль, без искр
	"wet": {"h_dir": 1.0, "dust_w": 0.3, "dust_deg": 25.0, "noise_w": 0.5, "noise_m": 1.0, "edge": 0.02,
		"shed_deg": 45.0, "drape": 0.6, "nmode": 2, "curv": 3.0, "sparkle": 0.2, "sss": 0.25},
}
const STYLE_NAMES := {"settled": "осевший", "fresh_calm": "свежий, штиль", "patchy": "пятнами", "wind": "ветер",
	"wet": "мокрый, тает"}

static var amount := 0.0
static var wind_dir := 0.0
static var style_name := "settled"
static var style: Dictionary = STYLES["settled"].duplicate()
static var _mats: Array = []      ## WeakRef → ShaderMaterial


## Материал узнаёт погоду сейчас и получит её изменения.
static func register(m: ShaderMaterial) -> void:
	if m == null:
		return
	for w in _mats:
		if (w as WeakRef).get_ref() == m:
			_push(m)
			return
	_mats.append(weakref(m))
	_push(m)


static func set_weather(p_amount: float, p_wind_dir := NAN) -> void:
	amount = clampf(p_amount, 0.0, 1.0)
	if not is_nan(p_wind_dir):
		wind_dir = p_wind_dir
	_push_all()


## Способ укладки: пресет (имя из STYLES; неизвестное — «settled») и свои значения поверх (ключи KEYS).
static func set_style(p_name := "settled", overrides := {}) -> void:
	style_name = p_name if STYLES.has(p_name) else "settled"
	style = resolve_style(style_name, overrides)
	_push_all()


## Пресет + свои значения → полный словарь частей (как его получат материалы).
static func resolve_style(p_name: String, overrides := {}) -> Dictionary:
	var st: Dictionary = (STYLES[p_name] if STYLES.has(p_name) else STYLES["settled"]).duplicate()
	for k in overrides:
		if st.has(k):
			st[k] = overrides[k]
	return st


static func _push_all() -> void:
	var alive := []
	for w in _mats:
		var m = (w as WeakRef).get_ref()
		if m != null:
			_push(m)
			alive.append(w)
	_mats = alive


static func _push(m: ShaderMaterial) -> void:
	m.set_shader_parameter("snow_amount", amount)
	m.set_shader_parameter("snow_wind_dir", wind_dir)
	for k in style:
		var v = style[k]
		m.set_shader_parameter("snow_" + k, int(v) if k == "nmode" else float(v))


static func registered() -> int:
	var n := 0
	for w in _mats:
		if (w as WeakRef).get_ref() != null:
			n += 1
	return n
