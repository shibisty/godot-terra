@tool
class_name BpSoundWeather
extends RefCounted
## Погода, которую читает звуковой граф (узел «Погода») и задаёт панель. Порт packages/sound/src/weather.ts
## (blueprintsjs, MIT). Ключи - те же, что у TerraWeather.state (addons/terra_weather): игра передаёт `state[key]`
## как есть, кроме `rh` (у TerraWeather 0…1, здесь %) и `precip_kind` (у TerraWeather "rain" / "snow" / "hail",
## здесь 0 / 1 / 2).

const WEATHER := [
	{"key": "precip", "default": 8.0, "min": 0.0, "max": 120.0, "step": 0.5, "unit": "mm/h"},
	{"key": "precip_kind", "default": 0.0, "min": 0.0, "max": 2.0, "step": 1.0, "unit": ""},
	{"key": "wind", "default": 4.0, "min": 0.0, "max": 40.0, "step": 0.1, "unit": "m/s"},
	{"key": "gust", "default": 7.0, "min": 0.0, "max": 60.0, "step": 0.1, "unit": "m/s"},
	{"key": "wind_dir", "default": 240.0, "min": 0.0, "max": 360.0, "step": 1.0, "unit": "°"},
	{"key": "temp", "default": 12.0, "min": -30.0, "max": 40.0, "step": 0.5, "unit": "°C"},
	{"key": "rh", "default": 85.0, "min": 5.0, "max": 100.0, "step": 1.0, "unit": "%"},
	{"key": "pressure", "default": 1008.0, "min": 900.0, "max": 1060.0, "step": 1.0, "unit": "hPa"},
	{"key": "lightning", "default": 0.0, "min": 0.0, "max": 30.0, "step": 0.5, "unit": "/min"},
]

## Сценарии панели (вид событий TerraWeather: значения у земли).
const PRESETS := {
	"calm": {"precip": 0.0, "precip_kind": 0.0, "wind": 1.0, "gust": 2.0, "temp": 18.0, "rh": 55.0, "pressure": 1022.0, "lightning": 0.0},
	"drizzle": {"precip": 0.8, "precip_kind": 0.0, "wind": 2.0, "gust": 3.5, "temp": 11.0, "rh": 96.0, "pressure": 1012.0, "lightning": 0.0},
	"rain": {"precip": 8.0, "precip_kind": 0.0, "wind": 4.0, "gust": 7.0, "temp": 12.0, "rh": 92.0, "pressure": 1006.0, "lightning": 0.0},
	"downpour": {"precip": 40.0, "precip_kind": 0.0, "wind": 6.0, "gust": 12.0, "temp": 16.0, "rh": 98.0, "pressure": 1000.0, "lightning": 0.0},
	"storm": {"precip": 25.0, "precip_kind": 0.0, "wind": 9.0, "gust": 20.0, "temp": 19.0, "rh": 95.0, "pressure": 996.0, "lightning": 6.0},
	"hail": {"precip": 12.0, "precip_kind": 2.0, "wind": 10.0, "gust": 22.0, "temp": 14.0, "rh": 90.0, "pressure": 998.0, "lightning": 3.0},
	"snow": {"precip": 2.0, "precip_kind": 1.0, "wind": 3.0, "gust": 6.0, "temp": -4.0, "rh": 90.0, "pressure": 1010.0, "lightning": 0.0},
	"gale": {"precip": 1.0, "precip_kind": 0.0, "wind": 18.0, "gust": 30.0, "temp": 6.0, "rh": 80.0, "pressure": 975.0, "lightning": 0.0},
	"frost": {"precip": 0.0, "precip_kind": 0.0, "wind": 6.0, "gust": 11.0, "temp": -12.0, "rh": 70.0, "pressure": 1032.0, "lightning": 0.0},
}

static var _res := {}


static func default_weather() -> Dictionary:
	var out := {}
	for w in WEATHER:
		out[w["key"]] = w["default"]
	return out


static func _re(pattern: String) -> RegEx:
	if not _res.has(pattern):
		_res[pattern] = RegEx.create_from_string(pattern)
	return _res[pattern]


## Куда погода ведёт канал состояния сама («от погоды» в панели): цель по имени канала или null. Простые правила,
## не модель грунта (в игре это мокрость / лужи / снег TerraTerrain): wet - пока идёт дождь; puddles - по силе
## дождя (полностью при 15 мм/ч); frozen / ice - ниже 0 °C; snow - пока идёт снег ниже +1 °C, тает выше +2 °C;
## dry - наоборот к wet. Узнаются и русские / украинские слова.
static func weather_target(name: String, w: Dictionary, current: float) -> Variant:
	var n := name.to_lower()
	var p: float = w.get("precip", 0.0)
	var kind := roundi(w.get("precip_kind", 0.0))
	var raining := p > 0.05 and kind != 1
	if _re("puddle|water|лужи|калюж").search(n) != null:
		return minf(1.0, p / 15.0) if raining else 0.0
	if _re("wet|мокр|волог").search(n) != null:
		return 1.0 if raining else 0.0
	if _re("dry|сух").search(n) != null:
		return 0.0 if raining else 1.0
	if _re("frozen|ice|лёд|лед|мороз|крига").search(n) != null:
		return 1.0 if w.get("temp", 10.0) < 0 else 0.0
	if _re("snow|снег|сніг").search(n) != null:
		if kind == 1 and p > 0.05 and w.get("temp", 0.0) < 1:
			return 1.0
		if w.get("temp", 0.0) > 2:
			return 0.0
		return current
	return null
