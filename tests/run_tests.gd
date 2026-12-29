extends SceneTree
## Запуск тестов без окна:
##   godot --headless --path . -s tests/run_tests.gd            все наборы tests/unit/test_*.gd
##   godot --headless --path . -s tests/run_tests.gd -- bp_core только наборы с «bp_core» в имени
## Код возврата 1, если есть провалы. Итог - строка «TESTS: ...».


func _initialize() -> void:
	BpPaths.override("user://")       # тесты в проект (res://blueprints) не пишут
	_run.call_deferred()


func _run() -> void:
	# окно становится видимым с первого кадра: без этого элементы интерфейса не раскладываются
	await process_frame
	var only: Array = Array(OS.get_cmdline_user_args())
	var dir := "res://tests/unit"
	var files: Array = []
	for f in DirAccess.get_files_at(dir):
		if f.begins_with("test_") and f.ends_with(".gd"):
			if only.is_empty() or only.any(func(o: String) -> bool: return f.contains(o)):
				files.append(f)
	files.sort()
	var total := 0
	var failed := 0
	var checks := 0
	for f in files:
		var script: GDScript = load(dir + "/" + f)
		if script == null:
			print("FAIL  %s: the script does not load" % f)
			failed += 1
			continue
		var suite: BpTest = script.new()
		for m in script.get_script_method_list():
			var method: String = m["name"]
			if not method.begins_with("test_"):
				continue
			total += 1
			var before := suite.failures.size()
			var checks_before := suite.checks
			suite.begin(method)
			await suite.call(method)
			if suite.checks == checks_before:
				suite.failures.append("%s: no checks were made (the test stopped on an error?)" % method)
			if suite.failures.size() > before:
				failed += 1
				for i in range(before, suite.failures.size()):
					print("FAIL  %s  %s" % [f, suite.failures[i]])
			else:
				print("ok    %s  %s" % [f, method])
		checks += suite.checks
	if total == 0:
		failed += 1
		print("FAIL  no tests found")
	print("TESTS: %d, failed %d, checks %d" % [total, failed, checks])
	quit(1 if failed > 0 else 0)
