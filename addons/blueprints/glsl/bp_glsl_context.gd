@tool
class_name BpGlslContext
extends RefCounted
## Что получает обработчик узла `glsl(c)`: настройки и входы узла, стадия, и службы компилятора (функции
## библиотеки, текстуры, свои функции, строки кода, временные имена, предупреждения).
## Порт `GlslContext` из blueprintsjs (packages/webgl/src/types.ts, MIT). `in` - ключевое слово GDScript,
## поэтому вход читается методом `inp`.
##
## Компилятор семейства создаёт контекст со ссылкой на свою стадию `host`, у которой есть методы:
## `ctx_in(ctx, pin, type)`, `ctx_linked(ctx, pin)`, `ctx_use(ctx, name)`, `ctx_texture(name)`,
## `ctx_fn(name, code)`, `ctx_tmp(hint)`, `ctx_warn(ctx, code, params)`.

## Экземпляр узла.
var node: Dictionary
## Определение узла.
var def: Dictionary
## Пины узла `{ inputs, outputs }`.
var ports: Dictionary
## "fragment" | "vertex".
var stage: String
## Для кого код: "godot" (по умолчанию) или "web" (как в вебе, для сравнения), "unity".
var target: String
## Строки кода узла (перед объявлением выходов).
var body: Array = []

var _host: Object


func _init(p_host: Object, p_node: Dictionary, p_def: Dictionary, p_ports: Dictionary, p_stage: String, p_target: String) -> void:
	_host = p_host
	node = p_node
	def = p_def
	ports = p_ports
	stage = p_stage
	target = p_target


## Литерал float GLSL.
func f(n: Variant) -> String:
	return BpGlsl.f(n)


## Настройка узла (или её умолчание; null - нет такой).
func prop(id: String) -> Variant:
	var own: Variant = node.get("props")
	if own is Dictionary and own.has(id):
		return own[id]
	for p in def.get("props", []):
		if p["id"] == id:
			return p.get("default")
	return null


## Выражение GLSL входа, приведённое к типу "float" | "vec3".
func inp(pin_id: String, type: String = "float") -> String:
	return _host.ctx_in(self, pin_id, type)


## Подключён ли провод ко входу.
func linked(pin_id: String) -> bool:
	return _host.ctx_linked(self, pin_id)


## Подключить функцию библиотеки (вставляется один раз, зависимости раньше).
func use(helper: String) -> void:
	_host.ctx_use(self, helper)


## Имя uniform-сэмплера для картинки библиотеки текстур.
func texture(image: String) -> String:
	return _host.ctx_texture(image)


## Своя функция GLSL (одна на имя) перед функцией стадии.
func fn(fn_name: String, code: String) -> void:
	_host.ctx_fn(fn_name, code)


## Строка кода перед выходами узла.
func line(code: String) -> void:
	body.append(code)


## Новое имя локальной переменной.
func tmp(hint: String = "t") -> String:
	return _host.ctx_tmp(hint)


## Предупреждение на узле.
func warn(code: String, params: Dictionary = {}) -> void:
	_host.ctx_warn(self, code, params)
