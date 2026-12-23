@tool
class_name BpScriptContext
extends RefCounted
## Что получает `compile(c)` узла сценария: настройки и входы узла и службы компилятора. Порт `CompileContext`
## из blueprintsjs (packages/dom/src/types.ts, MIT); код - GDScript. `in` и `set` - слова GDScript, поэтому
## вход читается `inp`, выход пишется `set_out`.

## Экземпляр узла.
var node: Dictionary
## Определение узла.
var def: Dictionary
## Настройки узла вместе с умолчаниями.
var props: Dictionary
## Входы узла (определения пинов).
var inputs: Array
## Exec-вход, через который вошли в узел (у узлов с несколькими exec-входами).
var entry: String
## Ошибка компиляции узла (в вебе - исключение в `compile`): компилятор выдаёт её как `compile-error`.
var error := ""
var stack: Array

var _host: Object


func _init(p_host: Object, p_node: Dictionary, p_def: Dictionary, p_props: Dictionary, p_inputs: Array, p_entry: String, p_stack: Array) -> void:
	_host = p_host
	node = p_node
	def = p_def
	props = p_props
	inputs = p_inputs
	entry = p_entry
	stack = p_stack


## Настройка узла (или умолчание определения).
func prop(id: String) -> Variant:
	return props.get(id)


## Выражение GDScript входа: источник провода или литерал.
func inp(pin_id: String) -> String:
	return _host.ctx_in(self, pin_id)


## Подключён ли вход.
func linked(pin_id: String) -> bool:
	return _host.ctx_linked(self, pin_id)


## Операторы того, что подключено к exec-выходу (пустая строка - ничего).
func next(pin_id: String) -> String:
	return _host.ctx_next(self, pin_id)


## Имя поля, в котором exec-узел держит выход данных.
func out(pin_id: String) -> String:
	return _host.out_var(node["id"], pin_id)


## `<поле выхода> = expr` или пусто, если выход никто не читает.
func set_out(pin_id: String, expr: String) -> String:
	return "%s = %s" % [out(pin_id), expr] if used(pin_id) else ""


## Подключён ли выход.
func used(pin_id: String) -> bool:
	return _host.ctx_used(self, pin_id)


## Литерал GDScript.
func lit(value: Variant) -> String:
	return BpScript.lit(value)


## Литерал числа (float).
func num(value: Variant) -> String:
	return BpScript.num(value)


## Новое локальное имя (уникальное в графе).
func local(hint: String = "l") -> String:
	return _host.ctx_local(hint)


## Имя переменной графа.
func variable(id: String) -> String:
	return _host.ctx_variable(self, id)


## Предупреждение компиляции (`node-warning`).
func warn(message: String) -> void:
	_host.ctx_warn(self, message)


## Поле графа, которое помнит значение между запусками узла; `init` - выражение GDScript (считается в `run`).
func state(hint: String, init: String = "") -> String:
	return _host.ctx_state(self, hint, init)


## Свой метод класса (один на имя), возвращает имя. В вебе на этом месте функция JavaScript в выражении.
func method(name: String, params: String, code: String) -> String:
	return _host.ctx_method(name, params, code)


## Имя метода этого узла с подсказкой.
func method_name(hint: String) -> String:
	return "_%s_%s" % [BpScript.ident(node["id"]), BpScript.ident(hint)]


## Обработчик события: метод `_ev_<id>(params)` с телом `code`; возвращает его имя. `kind` - вид события
## (семейство может собрать из обработчиков свой код, см. `handlers` результата компиляции).
func handler(params: String, code: String, kind: String = "") -> String:
	var name := method("_ev_" + BpScript.ident(node["id"]), params, code)
	_host.ctx_handler(name, kind, code)
	return name
