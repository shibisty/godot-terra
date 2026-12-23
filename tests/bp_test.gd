class_name BpTest
extends RefCounted
## Основа набора тестов: методы `test_*` и проверки. Запуск - `tests/run_tests.gd`.

var failures: Array = []
var checks := 0
var _current := ""


func begin(test_name: String) -> void:
	_current = test_name


func ok(condition: bool, what: String = "") -> void:
	checks += 1
	if not condition:
		failures.append("%s: %s" % [_current, what if what != "" else "condition is false"])


func eq(actual: Variant, expected: Variant, what: String = "") -> void:
	checks += 1
	if typeof(actual) != typeof(expected) and not (_is_num(actual) and _is_num(expected)) or actual != expected:
		failures.append("%s: %s\n      got      %s\n      expected %s" % [_current, what, JSON.stringify(actual), JSON.stringify(expected)])


## Каждый ключ `part` есть в `actual` с тем же значением (вложенные словари - так же).
func has_fields(actual: Variant, part: Dictionary, what: String = "") -> void:
	checks += 1
	if not _matches(actual, part):
		failures.append("%s: %s\n      got      %s\n      expected to contain %s" % [_current, what, JSON.stringify(actual), JSON.stringify(part)])


static func _matches(actual: Variant, part: Variant) -> bool:
	if part is Dictionary:
		if not (actual is Dictionary):
			return false
		for k in part:
			if not actual.has(k) or not _matches(actual[k], part[k]):
				return false
		return true
	return actual == part


static func _is_num(v: Variant) -> bool:
	return v is int or v is float
