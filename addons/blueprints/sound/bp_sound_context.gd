@tool
class_name BpSoundContext
extends RefCounted
## Что получает обработчик узла звукового графа (`gd(c)` в `BpSoundNodes`): порт `JsContext` из
## packages/sound/src/types.ts (blueprintsjs, MIT). В вебе обработчик возвращает выражения JavaScript; здесь он
## пишет команды программы (`BpSoundNative`, src/sound/bp_sound_vm.h): входы - регистры, объекты среды - индексы.
##
## Порядок вызовов в обработчике - тот же, что в вебе: `obj` (порядок создания объектов - порядок случайных чисел
## в их конструкторах), `inp` (порядок вывода зависимостей), `line`-команды (`own`), затем выходы. Выход - номер
## регистра (потока) или Callable без аргументов, который пишет команды и возвращает регистр: такие выходы
## вычисляются, только если их кто-то читает (как `const v_… = …` веба).

# коды команд (bp_sound_vm.h, enum Op)
const OP_MOV := 1
const OP_ADD := 2
const OP_SUB := 3
const OP_MUL := 4
const OP_DIV := 5
const OP_SDIV := 6
const OP_POW := 7
const OP_MIN := 8
const OP_MAX := 9
const OP_LT := 10
const OP_GT := 11
const OP_EQ := 12
const OP_ABS := 13
const OP_SQRT := 14
const OP_EXP := 15
const OP_LOG10 := 16
const OP_SIN := 17
const OP_ROUND := 18
const OP_CLAMP := 19
const OP_OR := 20
const OP_SEL := 21
const OP_TRIG := 22
const OP_EVERY := 23
const OP_FIELD := 24
const OP_POISSON := 25
const OP_LAG := 26
const OP_NOISE := 27
const OP_OSC := 28
const OP_HOLD := 29
const OP_BQ_SET := 30
const OP_BQ_TICK := 31
const OP_DELAY := 32
const OP_PAN := 33
const OP_DIST := 34
const OP_PRECIP_CONFIG := 35
const OP_PRECIP := 36
const OP_DRIPS := 37
const OP_EXT := 38
const OP_FOLIAGE := 39
const OP_MERGE := 40
const OP_SPLIT := 41
const OP_SURFACE_SET := 42
const OP_SURFACE := 43
const OP_BUBBLES := 44
const OP_GUSTS := 45
const OP_AEOLIAN := 46
const OP_EAR := 47
const OP_WHISTLE := 48
const OP_THUNDER := 49
const OP_METER := 50

## Операнды команд: r - регистр, o - объект, i - число, s - поток ударов, e - пропуск, k - счётчик, t - триггер.
const SIG := [
	"", "rr",
	"rrr", "rrr", "rrr", "rrr", "rrr", "rrr", "rrr", "rrr", "rrr", "rrr", "rrr",
	"rr", "rr", "rr", "rr", "rr", "rr",
	"rrrr", "rrr", "rrrr", "rt", "ie", "roi", "ror", "rorr", "roi", "roir", "rori",
	"oirrr", "ror", "rorrr", "or", "orrri", "orrrrrrrr", "o", "orrrrr", "o", "orrrrrrr",
	"ossss", "osrrrr", "oirrrrr", "os", "orrrrrrr", "orrrrr", "orrrrrrrrr", "orrrrr", "rorrrrrrrrr", "orrrrrrrrrri", "kr",
]

## Имена команд для текста программы.
const NAMES := [
	"", "mov", "add", "sub", "mul", "div", "sdiv", "pow", "min", "max", "lt", "gt", "eq", "abs", "sqrt", "exp", "log10",
	"sin", "round", "clamp", "or", "sel", "trigger", "every", "field", "Poisson.tick", "Lag.tick", "Noise", "Osc.tick",
	"Hold.tick", "Biquad.set", "Biquad.tick", "Delay.tick", "panGains", "Distance.tick", "Precip.config", "Precip.tick",
	"Drips.tick", "External.tick", "Foliage.tick", "Merge.tick", "Split.tick", "Surface.set", "Surface.tick",
	"Bubbles.tick", "Gusts.tick", "Aeolian.tick", "EarWind.tick", "Whistle.tick", "Thunder.tick", "meter",
]

# типы объектов (bp_sound_dsp.h, enum ObjType)
const OBJ_POISSON := 1
const OBJ_LAG := 2
const OBJ_NOISE := 3
const OBJ_OSC := 4
const OBJ_HOLD := 5
const OBJ_BIQUAD := 6
const OBJ_DELAY := 7
const OBJ_PAN := 8
const OBJ_DISTANCE := 9
const OBJ_PRECIP := 10
const OBJ_DRIPS := 11
const OBJ_EXTERNAL := 12
const OBJ_FOLIAGE := 13
const OBJ_MERGE := 14
const OBJ_SPLIT := 15
const OBJ_SURFACE := 16
const OBJ_BUBBLES := 17
const OBJ_GUSTS := 18
const OBJ_AEOLIAN := 19
const OBJ_EAR := 20
const OBJ_WHISTLE := 21
const OBJ_THUNDER := 22
const OBJ_NAMES := ["", "Poisson", "Lag", "Noise", "Osc", "Hold", "Biquad", "Delay", "Float64Array(2)", "Distance", "Precip",
	"Drips", "External", "Foliage", "Merge", "Split", "Surface", "Bubbles", "Gusts", "Aeolian", "EarWind", "Whistle", "Thunder"]

# поля объектов (enum Field)
const F_L := 0
const F_R := 1
const F_U := 2
const F_MEAN := 3
const F_I := 4
const F_FLUX := 5
const F_TRUEN := 6
const F_RATE := 7
const F_LAST_RMIN := 8
const F_G0 := 9
const F_G1 := 10
const F_AIR_C := 11
const F_AIR_RHO := 12
const FIELD_NAMES := ["L", "R", "U", "mean", "I", "flux", "trueN", "rate", "last.rMin", "[0]", "[1]", "air.c", "air.rho"]

## Поток без ударов (`H.NONE`).
const NONE := -1

var node: Dictionary
var _k  # компилятор (BpSound._Compiler)
var _def: Dictionary
var _ports: Dictionary
## Куда пишутся команды: `own` узла (строки `c.line` веба), затем - основной список (выходы).
var buf: Array = []


func _init(compiler, p_node: Dictionary, def: Dictionary, ports: Dictionary) -> void:
	_k = compiler
	node = p_node
	_def = def
	_ports = ports


## Настройка узла (или умолчание определения, или умолчание входа с таким id).
func prop(id: String) -> Variant:
	var props: Variant = node.get("props")
	if props is Dictionary and props.has(id) and props[id] != null:
		return props[id]
	for p in _def.get("props", []):
		if p["id"] == id:
			return p.get("default")
	for p in _ports.get("inputs", []):
		if p["id"] == id:
			return p.get("default")
	return null


## Вход: регистр источника (или литерал на узле), для входа ударов - поток.
func inp(pin: String) -> int:
	return _k.input(self, pin)


func linked(pin: String) -> bool:
	return _k.linked(node["id"], pin)


## Читает ли кто-нибудь выход.
func used(pin: String) -> bool:
	return _k.used(node["id"], pin)


## Объект среды, создаётся один раз при запуске программы; возвращает его индекс.
func obj(hint: String, type: int, args: Array = []) -> int:
	return _k.new_object(hint, type, args)


## Переменная, которая живёт между сэмплами.
func state(hint: String, init: float = 0.0) -> int:
	return _k.new_state(hint, init)


## Число как регистр-константа.
func num(x: float) -> int:
	return _k.constant(x)


## Регистр частоты дискретизации (`sr`).
func sr() -> int:
	return _k.sr_reg


## Команда с результатом: новый регистр.
func r(op: int, args: Array) -> int:
	var d: int = _k.new_temp()
	buf.append(op)
	buf.append(d)
	buf.append_array(args)
	return d


## Команда без результата.
func run(op: int, args: Array) -> void:
	buf.append(op)
	buf.append_array(args)


## Поле объекта (`o.L`, `o.flux`…) в новом регистре.
func field(o: int, f: int) -> int:
	return r(OP_FIELD, [o, f])


## Команды `emit` выполняются раз в `n` сэмплов (`if ((i & (n - 1)) === 0) …` веба).
func every(n: int, emit: Callable) -> void:
	buf.append(OP_EVERY)
	buf.append(n - 1)
	var at := buf.size()
	buf.append(0)
	emit.call()
	buf[at] = buf.size() - at - 1


## Параметр (ползунок в панели, игра ставит по имени).
func param(name: String, def: float, min_v: float, max_v: float, unit: String = "") -> int:
	return _k.param(self, name, def, min_v, max_v, unit)


## Значение погоды (`BpSoundWeather.WEATHER`).
func weather(key: String) -> int:
	return _k.weather(key)


## Канал состояния: `{ amount, trend }` - регистры.
func channel(name: String) -> Dictionary:
	return _k.channel(self, name)


## Триггер по имени: номер (читается командой OP_TRIG на первом сэмпле блока).
func trigger(name: String) -> int:
	return _k.trigger(name)


## Значение для панели, раз в блок: `emit` пишет команды и возвращает регистр.
func meter(label: String, emit: Callable, unit: String = "") -> void:
	_k.meter(self, label, emit, unit)


## Удары снаружи по каналу: объект External.
func ext(channel_name: String) -> int:
	return _k.ext(channel_name)


func warn(code: String, params: Dictionary = {}) -> void:
	_k.report("warning", "node-warning", params, node["id"], code)


## Выход-поток объекта (`o.out`, `o.outs[k]`).
static func stream(o: int, sub: int = 0) -> int:
	return o * 4 + sub
