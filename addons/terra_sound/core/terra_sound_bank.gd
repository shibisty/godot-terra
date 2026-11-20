@tool
class_name TerraSoundBank
extends Resource
## Банк звукового дизайна Terra (20.11). Правило — событие мира и звуки по диапазонам его силы:
##   {"event": "rain", "fade": 10.0, "scale": true, "volume_db": 0.0,
##    "layers": [{"from": 0, "to": 50, "path": "res://sounds/rain_light.ogg", "volume_db": -6.0}, ...]}
## Сила события — в единицах события (EVENTS: дождь 0–100 %, ветер 0–40 м/с…). Звук слоя звучит внутри [from, to];
## на краях — переход шириной fade (половина внутрь, половина наружу), по закону равной мощности: на стыке двух слоёв
## сумма громкостей по мощности постоянна, перехода не слышно. У края всей шкалы события (min / max) перехода наружу
## нет: слой «0–50» молчит при силе 0 и нарастает на [0, fade]. scale — громкость правила растёт с силой события.

## События: id → {name, unit, min, max, hint}. Значение даёт TerraSoundscape (источник — в hint).
const EVENTS := {
	"rain": {"name": "Дождь", "unit": "%", "min": 0.0, "max": 100.0, "hint": "сила дождя (TerraRain / рельеф: rain_rate)"},
	"wind": {"name": "Ветер", "unit": "м/с", "min": 0.0, "max": 40.0, "hint": "ветер у земли с порывами (погода)"},
	"snow": {"name": "Снег", "unit": "%", "min": 0.0, "max": 100.0, "hint": "сила снегопада (погода: осадки, мм/ч × 50)"},
	"hail": {"name": "Град", "unit": "%", "min": 0.0, "max": 100.0, "hint": "сила града (погода)"},
	"drip": {"name": "Капель после дождя", "unit": "%", "min": 0.0, "max": 100.0, "hint": "мокрость рельефа, пока дождя нет"},
}

@export var rules: Array = []
@export_dir var library := "res://sounds"           ## папка библиотеки звуков (.ogg, .wav, .mp3)
@export_range(-60.0, 12.0, 0.5) var master_db := 0.0


static func event_info(id: String) -> Dictionary:
	return EVENTS.get(id, {"name": id, "unit": "", "min": 0.0, "max": 100.0, "hint": ""})


## Громкость слоя (0..1, мощность — квадрат) при силе x события ev.
static func layer_gain(x: float, layer: Dictionary, ev: Dictionary, fade: float) -> float:
	var lo := float(layer.get("from", 0.0))
	var hi := float(layer.get("to", 100.0))
	var mn := float(ev.get("min", 0.0))
	var mx := float(ev.get("max", 100.0))
	var f := maxf(fade, 0.001)
	var t := 1.0
	# нижний край: у начала шкалы — нарастание от нуля на [min, min + fade], иначе — переход вокруг from
	var a0 := lo if lo <= mn + 1e-4 else lo - f * 0.5
	if lo <= mn + 1e-4 and x <= mn + 1e-4:
		return 0.0
	t = minf(t, clampf((x - a0) / f, 0.0, 1.0))
	if hi < mx - 1e-4:
		t = minf(t, clampf((hi + f * 0.5 - x) / f, 0.0, 1.0))
	return sin(t * PI * 0.5)       # равная мощность: sin² + cos² = 1 на стыке


## Звук библиотеки по пути: импортированный ресурс, а без импорта (запуск без редактора) — из файла.
static func load_stream(path: String) -> AudioStream:
	if path == "":
		return null
	var st: AudioStream = null
	if ResourceLoader.exists(path):
		st = load(path) as AudioStream
	if st == null and FileAccess.file_exists(path):
		var ext := path.get_extension().to_lower()
		if ext == "ogg":
			st = AudioStreamOggVorbis.load_from_file(path)
		elif ext == "mp3":
			var mp := AudioStreamMP3.new()
			mp.data = FileAccess.get_file_as_bytes(path)
			st = mp
		elif ext == "wav":
			st = AudioStreamWAV.load_from_file(path)
	return st


## Сделать поток бесшовной петлёй (фоновые звуки событий).
static func loop_stream(st: AudioStream) -> AudioStream:
	if st is AudioStreamOggVorbis:
		(st as AudioStreamOggVorbis).loop = true
	elif st is AudioStreamMP3:
		(st as AudioStreamMP3).loop = true
	elif st is AudioStreamWAV:
		var w := st as AudioStreamWAV
		if w.loop_mode == AudioStreamWAV.LOOP_DISABLED:
			w.loop_mode = AudioStreamWAV.LOOP_FORWARD
			w.loop_begin = 0
			w.loop_end = int(w.get_length() * w.mix_rate)
	return st


## Файлы библиотеки (пути), по алфавиту; вложенные папки — тоже.
static func library_files(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	_scan(dir, out)
	out.sort()
	return out


static func _scan(dir: String, out: PackedStringArray) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	for f in d.get_files():
		var ext := f.get_extension().to_lower()
		if ext in ["ogg", "wav", "mp3"]:
			out.append(dir.path_join(f))
	for sub in d.get_directories():
		if not sub.begins_with("."):
			_scan(dir.path_join(sub), out)


## Новое правило события: один слой на всю шкалу.
static func new_rule(event_id: String) -> Dictionary:
	var ev := event_info(event_id)
	return {"event": event_id, "fade": (float(ev["max"]) - float(ev["min"])) * 0.1, "scale": true, "volume_db": 0.0,
		"layers": [{"from": float(ev["min"]), "to": float(ev["max"]), "path": "", "volume_db": 0.0}]}
