extends Node
## Базовый класс набора тестов (tests/unit/test_*.gd): `extends "res://tests/terra/framework/test_case.gd"`.
## Каждый метод test_* - отдельный тест. Хуки: before_all / after_all (на набор), before_each / after_each.
## Любой хук и тест может быть корутиной (await frames(n) и т. п.).
## Проверки не прерывают тест (как EXPECT в gtest): возвращают bool - `if not assert_true(...): return`.
## Ошибки скрипта (SCRIPT ERROR) и push_error/движковые ERROR во время теста - провал, если не разрешены
## allow_errors(). skip("причина") - тест пропущен (вызывать и сразу return). expect_fail("причина") -
## известный дефект: провал засчитывается как XFAIL, неожиданный успех - XPASS (видно в отчёте).

var _runner = null           # runner.gd
var _res: Dictionary = {}    # результат текущего теста (заполняет runner)


func before_all() -> void:
	pass


func after_all() -> void:
	pass


func before_each() -> void:
	pass


func after_each() -> void:
	pass


# ---------------- проверки ----------------

func _where() -> String:
	# первый кадр стека вне этого файла - место проверки в тесте
	for f in get_stack():
		if not str(f["source"]).ends_with("framework/test_case.gd"):
			return "%s:%d" % [str(f["source"]).get_file(), int(f["line"])]
	return "?"


func _fail_msg(msg: String, detail: String) -> bool:
	var s := "%s: %s" % [_where(), detail]
	if msg != "":
		s += " - " + msg
	(_res["failures"] as Array).append(s)
	return false


func fail(msg: String) -> bool:
	return _fail_msg("", msg)


func assert_true(cond: bool, msg := "") -> bool:
	_res["asserts"] = int(_res["asserts"]) + 1
	return true if cond else _fail_msg(msg, "expected true")


func assert_false(cond: bool, msg := "") -> bool:
	_res["asserts"] = int(_res["asserts"]) + 1
	return true if not cond else _fail_msg(msg, "expected false")


func assert_eq(got: Variant, want: Variant, msg := "") -> bool:
	_res["asserts"] = int(_res["asserts"]) + 1
	if _same(got, want):
		return true
	return _fail_msg(msg, "got %s, want %s" % [_s(got), _s(want)])


func assert_ne(got: Variant, other: Variant, msg := "") -> bool:
	_res["asserts"] = int(_res["asserts"]) + 1
	if not _same(got, other):
		return true
	return _fail_msg(msg, "got %s, want anything else" % _s(got))


## Числа, векторы, цвета, кватернионы - по компонентам с допуском eps.
func assert_near(got: Variant, want: Variant, eps := 1e-4, msg := "") -> bool:
	_res["asserts"] = int(_res["asserts"]) + 1
	if deep_near(got, want, eps):
		return true
	return _fail_msg(msg, "got %s, want %s (eps %s)" % [_s(got), _s(want), str(eps)])


## Глубокое сравнение словарей/массивов: числа int/float - как числа с допуском, packed-массивы = массивы.
func assert_deep_eq(got: Variant, want: Variant, eps := 1e-5, msg := "") -> bool:
	_res["asserts"] = int(_res["asserts"]) + 1
	var path := []
	if _deep_diff(got, want, eps, path):
		return true
	return _fail_msg(msg, "differ at %s" % "/".join(path))


func assert_between(v: float, lo: float, hi: float, msg := "") -> bool:
	_res["asserts"] = int(_res["asserts"]) + 1
	if v >= lo and v <= hi:
		return true
	return _fail_msg(msg, "%s not in [%s, %s]" % [str(v), str(lo), str(hi)])


func assert_gt(a: float, b: float, msg := "") -> bool:
	_res["asserts"] = int(_res["asserts"]) + 1
	return true if a > b else _fail_msg(msg, "%s is not > %s" % [str(a), str(b)])


func assert_lt(a: float, b: float, msg := "") -> bool:
	_res["asserts"] = int(_res["asserts"]) + 1
	return true if a < b else _fail_msg(msg, "%s is not < %s" % [str(a), str(b)])


func assert_has(container: Variant, item: Variant, msg := "") -> bool:
	_res["asserts"] = int(_res["asserts"]) + 1
	var ok := false
	if container is Dictionary:
		ok = (container as Dictionary).has(item)
	elif container is String:
		ok = (container as String).contains(str(item))
	else:
		ok = item in container
	return true if ok else _fail_msg(msg, "%s does not contain %s" % [_s(container, 120), _s(item)])


func assert_not_null(v: Variant, msg := "") -> bool:
	_res["asserts"] = int(_res["asserts"]) + 1
	return true if v != null else _fail_msg(msg, "expected non-null")


func assert_null(v: Variant, msg := "") -> bool:
	_res["asserts"] = int(_res["asserts"]) + 1
	return true if v == null else _fail_msg(msg, "expected null, got %s" % _s(v))


# ---------------- управление ----------------

## Пропустить тест (нет возможности в этой среде): вызвать и сразу return.
func skip(reason: String) -> void:
	_res["skip"] = reason


## Известный дефект: тест помечен как ожидаемо падающий.
func expect_fail(reason: String) -> void:
	_res["xfail"] = reason


## Разрешить ERROR / SCRIPT ERROR в этом тесте (все или содержащие подстроку).
func allow_errors(substring := "") -> void:
	(_res["allow"] as Array).append(substring)


## Подождать n кадров (_process).
func frames(n := 1) -> void:
	for i in n:
		await get_tree().process_frame


## Подождать n тиков физики.
func physics_frames(n := 1) -> void:
	for i in n:
		await get_tree().physics_frame


## Путь для временных файлов теста (user://__tests__/...), папка создаётся.
func tmp_path(name: String) -> String:
	DirAccess.make_dir_recursive_absolute("user://__tests__")
	return "user://__tests__/" + name



# ---------------- сравнение ----------------

static func _is_num(v: Variant) -> bool:
	return v is int or v is float


static func _same(a: Variant, b: Variant) -> bool:
	if _is_num(a) and _is_num(b):
		return a == b
	if (a is String or a is StringName) and (b is String or b is StringName):
		return str(a) == str(b)
	if typeof(a) != typeof(b):
		return false
	return a == b


static func _s(v: Variant, limit := 300) -> String:
	var t := var_to_str(v) if not (v is String) else '"%s"' % v
	return t if t.length() <= limit else t.left(limit) + "..."


static func _comps(v: Variant) -> Array:
	match typeof(v):
		TYPE_INT, TYPE_FLOAT: return [float(v)]
		TYPE_VECTOR2, TYPE_VECTOR2I: return [v.x, v.y]
		TYPE_VECTOR3, TYPE_VECTOR3I: return [v.x, v.y, v.z]
		TYPE_VECTOR4, TYPE_VECTOR4I, TYPE_QUATERNION: return [v.x, v.y, v.z, v.w]
		TYPE_COLOR: return [v.r, v.g, v.b, v.a]
		TYPE_BASIS: return _comps(v.x) + _comps(v.y) + _comps(v.z)
		TYPE_TRANSFORM3D: return _comps(v.basis) + _comps(v.origin)
	return []


static func deep_near(a: Variant, b: Variant, eps: float) -> bool:
	return _deep_diff(a, b, eps, [])


static func _is_list(v: Variant) -> bool:
	return v is Array or (typeof(v) >= TYPE_PACKED_BYTE_ARRAY and typeof(v) <= TYPE_PACKED_VECTOR4_ARRAY)


## true - равны; иначе в path - путь к первому различию.
static func _deep_diff(a: Variant, b: Variant, eps: float, path: Array) -> bool:
	var ca := _comps(a)
	var cb := _comps(b)
	if not ca.is_empty() and ca.size() == cb.size() and (typeof(a) == typeof(b) or (_is_num(a) and _is_num(b))):
		for i in ca.size():
			if not (absf(float(ca[i]) - float(cb[i])) <= eps or (is_nan(float(ca[i])) and is_nan(float(cb[i])))):
				path.append("%s != %s" % [_s(a, 80), _s(b, 80)])
				return false
		return true
	if a is Dictionary and b is Dictionary:
		var da: Dictionary = a
		var db: Dictionary = b
		for k in da:
			if not db.has(k):
				path.append("%s (missing on the right)" % str(k))
				return false
		for k in db:
			if not da.has(k):
				path.append("%s (missing on the left)" % str(k))
				return false
			path.append(str(k))
			if not _deep_diff(da[k], db[k], eps, path):
				return false
			path.pop_back()
		return true
	if _is_list(a) and _is_list(b):
		if a.size() != b.size():
			path.append("size %d != %d" % [a.size(), b.size()])
			return false
		for i in a.size():
			path.append("[%d]" % i)
			if not _deep_diff(a[i], b[i], eps, path):
				return false
			path.pop_back()
		return true
	if _same(a, b):
		return true
	path.append("%s != %s" % [_s(a, 80), _s(b, 80)])
	return false
