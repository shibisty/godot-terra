extends RefCounted
## Самопроверка Blueprints в редакторе (BP_EDITOR_SELFTEST=1 godot -e): главный экран, четыре вкладки — верстаки
## создаются и показываются, без ошибок скриптов; при уходе на экран 3D верстаки остановлены. Строки BP_EDITOR_*.
## BP_EDITOR_SHOTS=папка — кадр окна редактора на каждой вкладке.

var _fail := 0


func _check(ok: bool, what: String) -> void:
	print("BP_EDITOR_CHECK %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		_fail += 1


func run(plugin: EditorPlugin) -> void:
	var tree := plugin.get_tree()
	for i in 30:
		await tree.process_frame
	EditorInterface.set_main_screen_editor("Blueprints")
	for i in 5:
		await tree.process_frame
	_check(plugin._main != null and plugin._main.is_visible_in_tree(), "main screen Blueprints is shown")
	var shots := OS.get_environment("BP_EDITOR_SHOTS")
	for i in plugin.TABS.size():
		plugin._bar.current_tab = i
		for f in 40:
			await tree.process_frame
		var wb: Control = plugin._benches.get(i)
		_check(wb != null and wb.is_visible_in_tree() and wb.size.x > 200.0 and wb.size.y > 150.0,
			"tab %s: workbench shown (%s)" % [plugin.TABS[i][0], wb.size if wb != null else Vector2.ZERO])
		if wb != null:
			_check(wb.get_child_count() > 0 and wb.get_script() != null and wb.get_script().is_tool(), "tab %s: workbench built its interface" % plugin.TABS[i][0])
			_check(wb.process_mode != Node.PROCESS_MODE_DISABLED, "tab %s: workbench runs while shown" % plugin.TABS[i][0])
		if shots != "" and DisplayServer.get_name() != "headless":
			await RenderingServer.frame_post_draw
			tree.root.get_texture().get_image().save_png(shots.path_join("bp_editor_%d.png" % i))
	EditorInterface.set_main_screen_editor("3D")
	for i in 5:
		await tree.process_frame
	var stopped := true
	for i: int in plugin._benches:
		var wb: Control = plugin._benches[i]
		stopped = stopped and not wb.is_visible_in_tree() and wb.process_mode == Node.PROCESS_MODE_DISABLED
	_check(stopped and plugin._benches.size() == plugin.TABS.size(), "all workbenches stopped when another screen is open")
	print("BP_EDITOR_RESULT %s (%d failed)" % ["PASS" if _fail == 0 else "FAIL", _fail])
	tree.quit(0 if _fail == 0 else 1)
