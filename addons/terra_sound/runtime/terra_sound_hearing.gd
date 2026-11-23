@tool
extends Node
## 21.11 (X5 — то, что в xrSound было оглушением net211–221): временный сдвиг порога слуха (TTS) слушателя от громких
## импульсов. В xrSound доза и глушение подбирались на слух; здесь — по данным о TTS от импульсного шума:
##  * опора — NATO RTO-TR-017 (RSG-029): для выстрелов (ухо без защиты) критический уровень 116 дБА SEL на импульс,
##    при нём TTS2 (сдвиг через 2 мин) не больше 25 дБ у 95 % людей; правило — до 50 импульсов, раз в 5–10 с;
##  * число импульсов: правило обмена 10·lg N или 6·lg N лучше всего описывает данные при N 10…100 (Jaycor 1998,
##    ADA393522); здесь — 6·lg N (impulse_trade_db; допущение: меньшее из двух);
##  * рост TTS с уровнем: ниже критического уровня 1…3 дБ потери на дБ (Henderson & Hamernik 1986 по NAP); здесь —
##    growth_db_per_db = 2 (середина, допущение); TTS2 = 25 + 2·(L − 116), L = наибольший SEL у уха + 6·lg N;
##  * по частотам — как критерий CHABA (TTS2 10 дБ на 1 кГц и ниже, 15 на 2 кГц, 20 на 3 кГц и выше): доли
##    0,5 / 0,75 / 1 от сдвига на высоких;
##  * восстановление (Ward 1968, по Maslen): умеренный TTS проходит за 16 ч, линейно по логарифму времени:
##    TTS(t) = TTS2·(1 − lg(t/2 мин) / lg(16 ч / 2 мин)) после 2 мин, до 2 мин — TTS2 (TTS0 больше, данных нет).
##    time_scale ускоряет восстановление для игры (1 — как в жизни).
## Импульс — звук из группы «terra_sound_loud» с метаданными «terra_snd_sel1m» (дБА SEL на 1 м), запуск по переднему
## фронту playing. SEL у уха = SEL₁ₘ − 20·lg r − потери пути (TerraSoundPaths, среднее 1…4 кГц, если источник в его
## группе) − protection_db; в помещении (TerraSoundEnv) прибавляется диффузное поле: ×(1 + 16π·r²/R).
## Слышимость: сдвиг порога передаётся как ослабление по частотам на шине Master (первыми эффектами): общее −TTS/2 и
## полка ВЧ на 2 кГц (резонанс 0,7) ещё −TTS/2 — по расчёту фильтра Godot это 1 кГц −0,4 дБ сверх, 2 кГц −8,3, 4 кГц
## −16,3 при TTS 33 (доли CHABA 0,5 / 0,75 / 1). Эквалайзер Godot (AudioEffectEQ) — сумма полосовых, глубоко срезать
## соседние полосы по-разному им нельзя (стенд 21.11: 4 кГц −26 дБ при −33). Это
## упрощение: настоящий сдвиг порога сильнее глушит тихие звуки, чем громкие (рекрутмент), — его нет.
## Сигнал hearing_changed(tts_db) — скрипту (геймплей, НПС).
## Писк (22.11; в xrSound — 3,7 кГц, подбор): временный шум в ушах после шума — при любом сдвиге порога, не только от
## урона. Данные:
##  * высота — на одну критическую полосу выше частоты наибольшего сдвига (Atherley, Hempstock, Noble 1968, JASA 44:
##    1503); наибольший сдвиг от импульсов — 4 кГц (допущение: «выемка 4 кГц»); +1 барк по Траунмюллеру → ≈ 4,8 кГц;
##  * громкость — 15 дБ над порогом (среднее у слышащих после шума: Ueberfuhr и др. 2016, Front. Neurol. 7:239 — там
##    низкочастотный шум; допущение: то же для импульсов), но не громче самого сдвига (допущение);
##  * длится до 15 мин (Atherley 1968: после нескольких минут шума); до 2 мин — полная громкость, дальше спад линейно по
##    lg t до нуля к 15 мин (допущение: форма как у восстановления Уорда);
##  * порог тишины на частоте писка — ISO 226:2003 (4 кГц −5,4, 5 кГц −1,5 дБ SPL, между — по lg f); писк звучит на
##    Master (под ослаблением слуха): до эффектов уровень = порог + TTS + громкость писка, после — порог + громкость.
##    Перевод в дБFS — full_scale_spl (дБ SPL при 0 дБFS): это калибровка воспроизведения, она неизвестна (настройка).

signal hearing_changed(tts_db: float)

const GROUP := &"terra_sound_loud"
const CRIT_SEL := 116.0                    ## дБА SEL на импульс (RSG-029)
const CRIT_TTS := 25.0                     ## дБ TTS2 при нём (95 %)
const RECOVER_S := 16.0 * 3600.0           ## с — умеренный TTS проходит (Ward 1968)
const TTS2_AT := 120.0                     ## с — TTS2 меряется через 2 мин

@export var growth_db_per_db := 2.0
@export var impulse_trade_db := 6.0        ## дБ на десятикратное число импульсов
@export var protection_db := 0.0           ## защита слуха (наушники, шлем), дБ
@export var time_scale := 1.0              ## ускорение восстановления (1 — как в жизни)
@export var paths: Node                    ## TerraSoundPaths (потери пути)
@export var env: Node                      ## TerraSoundEnv (R помещения)
@export var enabled := true
@export var tinnitus := true               ## писк после сдвига порога
@export var tinnitus_sl_db := 15.0         ## дБ над порогом (Ueberfuhr 2016)
@export var tinnitus_s := 900.0            ## с — длится (Atherley 1968)
@export var full_scale_spl := 100.0        ## дБ SPL при 0 дБFS — калибровка воспроизведения (неизвестна; настройка)
var tinnitus_hz := 0.0                     ## частота писка (из 4 кГц + 1 барк)
var tinnitus_db := -INF                    ## уровень генератора, дБFS (для отчётов)
var _tin: AudioStreamPlayer = null
var _tin_pb: AudioStreamGeneratorPlayback = null
var _tin_ph := 0.0

var tts2 := 0.0                            ## TTS2 последней серии, дБ (на высоких)
var tts := 0.0                             ## сейчас, дБ (на высоких)
var max_sel := -INF                        ## наибольший SEL у уха в серии
var count := 0                             ## импульсов в серии
var _t_last := -1e9                        ## с — время последнего импульса (своё время, с time_scale)
var _clock := 0.0
var _was := {}
var _amp: AudioEffectAmplify = null
var _shelf: AudioEffectHighShelfFilter = null


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	_amp = AudioEffectAmplify.new()
	_shelf = AudioEffectHighShelfFilter.new()
	_shelf.cutoff_hz = 2000.0
	_shelf.resonance = 0.7
	_shelf.db = AudioEffectFilter.FILTER_6DB
	AudioServer.add_bus_effect(0, _shelf, 0)
	AudioServer.add_bus_effect(0, _amp, 0)
	tinnitus_hz = bark_hz(hz_bark(4000.0) + 1.0)
	_tin = AudioStreamPlayer.new()
	_tin.name = "Tinnitus"
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = AudioServer.get_mix_rate()
	gen.buffer_length = 0.1
	_tin.stream = gen
	_tin.bus = &"Master"
	_tin.volume_db = -80.0
	add_child(_tin)


func _exit_tree() -> void:
	for fx in [_amp, _shelf]:
		if fx == null:
			continue
		for i in AudioServer.get_bus_effect_count(0):
			if AudioServer.get_bus_effect(0, i) == fx:
				AudioServer.remove_bus_effect(0, i)
				break


func _process(dt: float) -> void:
	if Engine.is_editor_hint() or not enabled:
		return
	_clock += dt * time_scale
	for s in get_tree().get_nodes_in_group(GROUP):
		if not (s is AudioStreamPlayer3D) or not s.is_inside_tree():
			continue
		var id := s.get_instance_id()
		var now: bool = s.playing
		if now and not bool(_was.get(id, false)) and s.has_meta("terra_snd_sel1m"):
			add_impulse(ear_sel(s))
		_was[id] = now
	_update()
	_tin_fill()


## SEL у уха слушателя от источника s, дБА.
func ear_sel(s: AudioStreamPlayer3D) -> float:
	var lst := _listener()
	var r := maxf(s.global_position.distance_to(lst), 0.1)
	var sel := float(s.get_meta("terra_snd_sel1m")) - 20.0 * log(r) / log(10.0) - protection_db
	if s.has_meta("terra_path"):
		var b: Array = (s.get_meta("terra_path") as Dictionary).get("bands", [])
		if b.size() >= 7:
			sel -= (float(b[4]) + float(b[5]) + float(b[6])) / 3.0
	if env != null and is_instance_valid(env):
		var last: Dictionary = env.get("last")
		if float(last.get("t_lo", 0.0)) > 0.05 and float(last.get("r", 0.0)) > 0.0:
			sel += 10.0 * log(1.0 + 16.0 * PI * r * r / float(last["r"])) / log(10.0)
	return sel


## Импульс с SEL у уха sel (дБА). Серия — импульсы, пока прошлый TTS не ушёл (иначе — новая серия).
func add_impulse(sel: float) -> void:
	if tts < 0.5:
		max_sel = -INF
		count = 0
	max_sel = maxf(max_sel, sel)
	count += 1
	var l := max_sel + impulse_trade_db * log(float(count)) / log(10.0)
	var new2 := maxf(CRIT_TTS + growth_db_per_db * (l - CRIT_SEL), 0.0)
	tts2 = maxf(new2, tts)
	_t_last = _clock
	_update()


## Сбросить (стенд).
func reset() -> void:
	tts2 = 0.0
	tts = 0.0
	max_sel = -INF
	count = 0
	_update()


## Барк по Траунмюллеру (1990): z = 26,81·f / (1960 + f) − 0,53 и обратно.
static func hz_bark(f: float) -> float:
	return 26.81 * f / (1960.0 + f) - 0.53


static func bark_hz(z: float) -> float:
	return 1960.0 * (z + 0.53) / (26.28 - z)


## Порог тишины, дБ SPL (ISO 226:2003, 4 и 5 кГц; между — по lg f; вне — края).
static func threshold_spl(f: float) -> float:
	var t := clampf(log(f / 4000.0) / log(5000.0 / 4000.0), 0.0, 1.0)
	return lerpf(-5.4, -1.5, t)


## Громкость писка над порогом сейчас, дБ (−INF — нет).
func tinnitus_sl(age_s: float) -> float:
	if not tinnitus or tts2 <= 0.0:
		return -INF
	var sl0 := minf(tinnitus_sl_db, tts2)
	if age_s <= TTS2_AT:
		return sl0
	if age_s >= tinnitus_s:
		return -INF
	var k := 1.0 - log(age_s / TTS2_AT) / log(tinnitus_s / TTS2_AT)
	return sl0 * k if k > 0.0 else -INF


func _tin_fill() -> void:
	if _tin == null:
		return
	var sl := tinnitus_sl(_clock - _t_last)
	if sl <= 0.0:
		tinnitus_db = -INF
		if _tin.playing:
			_tin.stop()
		return
	tinnitus_db = threshold_spl(tinnitus_hz) + tts + sl - full_scale_spl
	if not _tin.playing:
		_tin.play()
		_tin_pb = _tin.get_stream_playback() as AudioStreamGeneratorPlayback
	_tin.volume_db = tinnitus_db + 3.0103          # синус с амплитудой 1 — −3 дБFS RMS; уровень — RMS
	if _tin_pb == null:
		return
	var inc := TAU * tinnitus_hz / AudioServer.get_mix_rate()
	var n := _tin_pb.get_frames_available()
	for i in n:
		var v := sin(_tin_ph)
		_tin_ph = fmod(_tin_ph + inc, TAU)
		_tin_pb.push_frame(Vector2(v, v))


func tts_at(age_s: float) -> float:
	if age_s <= TTS2_AT:
		return tts2
	var k := 1.0 - log(age_s / TTS2_AT) / log(RECOVER_S / TTS2_AT)
	return maxf(tts2 * k, 0.0)


func _update() -> void:
	var old := tts
	tts = tts_at(_clock - _t_last) if tts2 > 0.0 else 0.0
	if _amp != null:
		_amp.volume_db = -0.5 * tts
		# полка Godot (audio_filter_sw, RBJ): усиление ВЧ = gain² — для −TTS/2 gain = √(10^(−TTS/40))
		_shelf.gain = sqrt(db_to_linear(-0.5 * tts))
	if absf(tts - old) > 0.05:
		hearing_changed.emit(tts)


func _listener() -> Vector3:
	var vp := get_viewport()
	if vp == null:
		return Vector3.ZERO
	var l3 := vp.get_audio_listener_3d()
	if l3 != null:
		return l3.global_position
	var cam := vp.get_camera_3d()
	return cam.global_position if cam != null else Vector3.ZERO
