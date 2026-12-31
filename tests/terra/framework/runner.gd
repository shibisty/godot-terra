extends Node
## Запуск наборов tests/unit/test_*.gd (сцена tests/run_tests.tscn):
##   godot --headless --path . res://tests/terra/run.tscn -- [--junit out.xml] [--filter подстрока] [--list]
## --filter - по "набор.тест" (например "sky_palette" или "ocean.test_density"). Код выхода: 0 - всё зелёное
## (XFAIL допустим), 1 - есть провалы, 2 - тест завис (сторож), 3 - нет тестов под фильтр.
## (Каркас взят из ship-simulator.) Временные файлы тестов - user://__tests__ (удаляется в конце).

const TestCase := preload("res://tests/terra/framework/test_case.gd")
const UNIT_DIR := "res://tests/terra/unit/"
const PROTECTED: Array[String] = ["user://sky_palette.json"]   ## палитра неба (SkyPalette, аддон «Облака»)
const TEST_TIMEOUT_S := 120.0
## Ошибки движка, которые в headless ожидаемы всегда (подстрока) - не провал.
const GLOBAL_ALLOW: Array[String] = []


class CaptureLogger extends Logger:
	var mutex := Mutex.new()
	var entries: Array = []     # [type, text]

	func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool,
			error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_WARNING:
			return
		var text := code if rationale == "" else "%s (%s)" % [rationale, code]
		mutex.lock()
		entries.append([error_type, "%s [%s:%d %s]" % [text, file.get_file(), line, function]])
		mutex.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass

	func count() -> int:
		mutex.lock()
		var n := entries.size()
		mutex.unlock()
		return n

	func since(n: int) -> Array:
		mutex.lock()
		var out := entries.slice(n)
		mutex.unlock()
		return out


var _logger := CaptureLogger.new()
var _results: Array = []
var _junit := ""
var _filter := ""
var _list_only := false
var _cur_start := 0
var _cur_name := ""
var _backup := {}
var _isolated := false
var _had_saves_dir := false
var _t_start := 0


func _ready() -> void:
	BpPaths.override("user://")       # тесты в проект (res://blueprints) не пишут
	process_mode = Node.PROCESS_MODE_ALWAYS
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		match args[i]:
			"--junit":
				i += 1
				_junit = args[i] if i < args.size() else ""
			"--filter":
				i += 1
				_filter = args[i] if i < args.size() else ""
			"--list":
				_list_only = true
		i += 1
	_run.call_deferred()


var _done := false


func _process(_d: float) -> void:
	if not _done and _cur_name != "" and (Time.get_ticks_msec() - _cur_start) / 1000.0 > TEST_TIMEOUT_S:
		printerr("TIMEOUT: %s ran longer than %d s - aborting" % [_cur_name, int(TEST_TIMEOUT_S)])
		_results.append({"suite": _cur_name.get_slice(".", 0), "name": _cur_name.get_slice(".", 1), "status": "FAIL",
			"failures": ["timeout after %d s" % int(TEST_TIMEOUT_S)], "ms": int(TEST_TIMEOUT_S * 1000.0), "errors": []})
		_cur_name = ""
		_finish(2)


# ---------------- данные игрока ----------------

func _protect_user_data() -> void:
	var ud := OS.get_user_data_dir()
	_isolated = ud.contains("terra_test_userdata")
	print("user data: %s (%s)" % [ud, "isolated" if _isolated else "real - protected files backed up in memory"])
	for p in PROTECTED:
		_backup[p] = FileAccess.get_file_as_bytes(p) if FileAccess.file_exists(p) else null
	_had_saves_dir = DirAccess.dir_exists_absolute("user://saves")


func _restore_user_data() -> void:
	_restore_files()
	_rm_tree("user://__tests__")


## settings.cfg, sky_palette.json - как до прогона (после каждого набора и в конце).
func _restore_files() -> void:
	for p in _backup:
		var data = _backup[p]
		if data == null:
			if FileAccess.file_exists(p):
				DirAccess.remove_absolute(p)
		else:
			var f := FileAccess.open(p, FileAccess.WRITE)
			if f:
				f.store_buffer(data)
				f.close()


func _rm_tree(path: String) -> void:
	var da := DirAccess.open(path)
	if da == null:
		return
	for f in da.get_files():
		da.remove(f)
	for d in da.get_directories():
		_rm_tree(path.path_join(d))
	DirAccess.remove_absolute(path)


# ---------------- глобальное состояние (автозагрузки, статика) ----------------

func _snapshot() -> Dictionary:
	return {"time_scale": Engine.time_scale, "force_gd": TerraNative.force_gdscript}


func _restore(s: Dictionary) -> void:
	Engine.time_scale = s["time_scale"]
	TerraNative.force_gdscript = s["force_gd"]
	get_tree().paused = false


# ---------------- прогон ----------------

func _discover() -> PackedStringArray:
	var out := PackedStringArray()
	var da := DirAccess.open(UNIT_DIR)
	if da == null:
		return out
	for f in da.get_files():
		f = f.trim_suffix(".remap")
		if f.begins_with("test_") and f.ends_with(".gd") and not f in out:
			out.append(f)
	out.sort()
	# полёт на 200 км дольше всех: на загруженном ПК он упирается в предел времени, и прогон на этом кончается -
	# поэтому последним, остальные наборы к тому времени уже прошли
	var i := out.find("test_streamer.gd")
	if i >= 0:
		out.remove_at(i)
		out.append("test_streamer.gd")
	return out


func _run() -> void:
	_t_start = Time.get_ticks_msec()
	OS.add_logger(_logger)
	print("GDScript tests - Godot %s, renderer %s, driver '%s'" % [Engine.get_version_info()["string"],
		RenderingServer.get_current_rendering_method(), RenderingServer.get_current_rendering_driver_name()])
	_protect_user_data()
	print("terra core: " + TerraNative.describe())
	var files := _discover()
	var total_selected := 0
	for f in files:
		var suite := f.trim_prefix("test_").trim_suffix(".gd")
		var path := UNIT_DIR + f
		var script: GDScript = load(path)
		if script == null or not script.can_instantiate():
			_results.append({"suite": suite, "name": "<load>", "status": "FAIL", "ms": 0, "errors": [],
				"failures": ["script failed to load/compile: " + path]})
			print("FAIL %s: does not compile" % path)
			continue
		var tests := []
		for m in script.get_script_method_list():
			var n: String = m["name"]
			if n.begins_with("test_") and not n in tests:
				if _filter == "" or ("%s.%s" % [suite, n]).contains(_filter):
					tests.append(n)
		if tests.is_empty():
			continue
		total_selected += tests.size()
		if _list_only:
			for n in tests:
				print("%s.%s" % [suite, n])
			continue
		await _run_suite(suite, script, tests)
	if total_selected == 0 and _results.is_empty():
		print("no tests matched")
		_finish(3)
		return
	if _list_only:
		_finish(0)
		return
	_finish(-1)


func _new_result(suite: String, name: String) -> Dictionary:
	return {"suite": suite, "name": name, "status": "", "failures": [], "asserts": 0, "allow": [], "skip": "",
		"xfail": "", "errors": [], "ms": 0}


func _run_suite(suite: String, script: GDScript, tests: Array) -> void:
	print("\n[%s]" % suite)
	var snap := _snapshot()
	var inst = script.new()
	inst.name = "suite_" + suite
	inst._runner = self
	add_child(inst)
	# before_all - ошибки в нём засчитываются псевдотесту <before_all>
	var hook := _new_result(suite, "<before_all>")
	if not await _call_hooked(inst, "before_all", hook):
		_record(hook)
		inst.queue_free()
		_restore(snap)
		return
	for n in tests:
		var r := _new_result(suite, n)
		_cur_name = "%s.%s" % [suite, n]
		_cur_start = Time.get_ticks_msec()
		var log0 := _logger.count()
		inst._res = r
		await inst.before_each()
		if r["skip"] == "":
			await inst.call(n)
		await inst.after_each()
		r["ms"] = Time.get_ticks_msec() - _cur_start
		_cur_name = ""
		r["errors"] = _filter_errors(_logger.since(log0), r["allow"])
		_record(r)
	var tail := _new_result(suite, "<after_all>")
	if not await _call_hooked(inst, "after_all", tail):
		_record(tail)
	inst.queue_free()
	await get_tree().process_frame
	_restore(snap)
	_restore_files()


## Хук набора; false - он упал (ошибки или проверки).
func _call_hooked(inst: Node, method: String, r: Dictionary) -> bool:
	var log0 := _logger.count()
	_cur_name = "%s.%s" % [r["suite"], method]
	_cur_start = Time.get_ticks_msec()
	inst._res = r
	await inst.call(method)
	_cur_name = ""
	r["ms"] = Time.get_ticks_msec() - _cur_start
	r["errors"] = _filter_errors(_logger.since(log0), r["allow"])
	return (r["failures"] as Array).is_empty() and (r["errors"] as Array).is_empty() and r["skip"] == ""


func _filter_errors(entries: Array, allow: Array) -> Array:
	var out := []
	for e in entries:
		var text: String = e[1]
		var ok := false
		for a in allow + GLOBAL_ALLOW:
			if a == "" or text.contains(a):
				ok = true
				break
		if not ok:
			out.append(("SCRIPT ERROR: " if e[0] == Logger.ERROR_TYPE_SCRIPT else "ERROR: ") + text)
	return out


func _record(r: Dictionary) -> void:
	var failed := not (r["failures"] as Array).is_empty() or not (r["errors"] as Array).is_empty()
	if r["skip"] != "":
		r["status"] = "SKIP"
	elif r["xfail"] != "":
		r["status"] = "XFAIL" if failed else "XPASS"
	else:
		r["status"] = "FAIL" if failed else "PASS"
	_results.append(r)
	var line := "  %-5s %s (%d ms)" % [r["status"].to_lower() if r["status"] == "PASS" else r["status"], r["name"], r["ms"]]
	match r["status"]:
		"SKIP": line += " - " + r["skip"]
		"XFAIL", "XPASS": line += " - known issue: " + r["xfail"]
	print(line)
	if r["status"] in ["FAIL", "XFAIL"]:
		for m in r["failures"]:
			print("        " + m)
		for m in r["errors"]:
			print("        " + m)


func _finish(force_code: int) -> void:
	if _done:
		return
	_done = true
	set_process(false)
	var c := {"PASS": 0, "FAIL": 0, "SKIP": 0, "XFAIL": 0, "XPASS": 0}
	for r in _results:
		c[r["status"]] = int(c.get(r["status"], 0)) + 1
	var secs := (Time.get_ticks_msec() - _t_start) / 1000.0
	if not _list_only:
		print("\n==== GDScript: %d passed, %d failed, %d skipped, %d xfail, %d xpass - %.1f s ====" % [c["PASS"], c["FAIL"],
			c["SKIP"], c["XFAIL"], c["XPASS"], secs])
		for r in _results:
			if r["status"] == "FAIL":
				print("  FAILED: %s.%s" % [r["suite"], r["name"]])
		if _junit != "":
			_write_junit(secs)
	_restore_user_data()
	OS.remove_logger(_logger)
	var code := force_code if force_code >= 0 else (1 if c["FAIL"] > 0 else 0)
	get_tree().quit(code)


func _x(s: String) -> String:
	return s.xml_escape(true)


func _write_junit(secs: float) -> void:
	var by_suite := {}
	for r in _results:
		if not by_suite.has(r["suite"]):
			by_suite[r["suite"]] = []
		by_suite[r["suite"]].append(r)
	var out := PackedStringArray(['<?xml version="1.0" encoding="UTF-8"?>'])
	out.append('<testsuites name="gdscript" time="%.3f">' % secs)
	for s in by_suite:
		var rs: Array = by_suite[s]
		var nf := rs.filter(func(r): return r["status"] == "FAIL").size()
		var ns := rs.filter(func(r): return r["status"] in ["SKIP", "XFAIL"]).size()
		var t := 0.0
		for r in rs:
			t += r["ms"] / 1000.0
		out.append('  <testsuite name="gdscript.%s" tests="%d" failures="%d" errors="0" skipped="%d" time="%.3f">' % [_x(s), rs.size(), nf, ns, t])
		for r in rs:
			out.append('    <testcase classname="gdscript.%s" name="%s" time="%.3f">' % [_x(s), _x(r["name"]), r["ms"] / 1000.0])
			var msgs: Array = r["failures"] + r["errors"]
			match r["status"]:
				"FAIL":
					out.append('      <failure message="%s">%s</failure>' % [_x(msgs[0] if msgs.size() > 0 else "failed"), _x("\n".join(msgs))])
				"SKIP":
					out.append('      <skipped message="%s"/>' % _x(r["skip"]))
				"XFAIL":
					out.append('      <skipped message="%s"/>' % _x("expected failure: " + r["xfail"]))
			out.append('    </testcase>')
		out.append('  </testsuite>')
	out.append('</testsuites>')
	var path := _junit
	if not path.is_absolute_path() and not path.begins_with("res://") and not path.begins_with("user://"):
		path = OS.get_environment("PWD").path_join(path) if OS.has_environment("PWD") else path
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string("\n".join(out) + "\n")
		print("JUnit: " + path)
	else:
		printerr("cannot write JUnit " + path)
