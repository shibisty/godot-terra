extends BpTest
## Редактор графов на GraphEdit: вид, панели, поиск - через их же обработчики, без окна.

var _editors: Array = []


func _editor(options: Dictionary = {}) -> BpEditor:
	var registry := BpDemoFamily.registry()
	var editor := BpEditor.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(editor)
	editor.size = Vector2(1600, 900)
	var o := {"text": BpText.new([BpDemoFamily.RU] + BpText.editor_dictionaries("ru")), "extensions": [BpDemoFamily.extension()]}
	o.merge(options, true)
	editor.setup(BpDemoFamily.sample(registry), registry, o)
	_editors.append(editor)
	return editor


func _done() -> void:
	for e in _editors:
		e.queue_free()
	_editors.clear()


func _name(editor: BpEditor, id: String) -> StringName:
	return editor.view.node_control(id).name


func _literal(editor: BpEditor, id: String, pin: String) -> LineEdit:
	return _find_literal(editor.view.node_control(id), pin)


func _find_literal(root: Node, pin: String) -> LineEdit:
	for c in root.get_children():
		if c is LineEdit and c.get_meta("bp_literal", "") == pin:
			return c
		var deep := _find_literal(c, pin)
		if deep != null:
			return deep
	return null


func test_demo_family_evaluates() -> void:
	var r := BpDemoFamily.registry()
	var bp := BpDemoFamily.sample(r)
	eq(BpValidate.validate(bp, r), [])
	var result := BpDemoFamily.evaluate(bp, r)
	ok(result["ok"])
	eq(result["value"], 114.5, "(3 + 4) * 2 = 14 > 10 -> 100; 100 + 14 + 0.5")
	eq(result["label"], "Итог")


func test_view_draws_the_state() -> void:
	var e := _editor()
	var v := e.view
	eq(v.get_connection_list().size(), e.state.bp["links"].size(), "every link is a connection")
	for n in e.state.bp["nodes"]:
		ok(v.node_control(n["id"]) != null, "node " + n["id"])
	eq(v.node_control("add").title, "Действие", "titles are translated")
	eq(v.node_control("add").position_offset, Vector2(240, 40))
	ok(v.frame_control(e.state.bp["comments"][0]["id"]) != null, "a comment is a frame")
	eq(v.frame_control(e.state.bp["comments"][0]["id"]).title, "Арифметика")
	ok(_literal(e, "add", "b") != null, "an unconnected input has its value on the node")
	ok(_literal(e, "add", "a") == null, "a connected input has no field")
	eq(_literal(e, "add", "b").text, "4")
	eq(v.node_control("sum").get_input_port_count(), 3, "dynamic pins")
	e.state.set_props("sum", {"count": 5})
	v.sync_now()
	eq(v.node_control("sum").get_input_port_count(), 5)
	_done()


func test_wiring_through_the_view() -> void:
	var e := _editor()
	var v := e.view
	var before: int = e.state.bp["links"].size()
	# выход «three» -> вход B узла «mul» (порт 1): провод появляется, значение на узле исчезает
	v._on_connection_request(_name(e, "three"), 0, _name(e, "mul"), 1)
	eq(e.state.bp["links"].size(), before + 1)
	ok(e.state.is_linked(["mul", "b"], "in"))
	v.sync_now()
	ok(_literal(e, "mul", "b") == null)
	eq(v.get_connection_list().size(), before + 1)
	# несовместимые типы: bool -> number
	v._on_connection_request(_name(e, "big"), 0, _name(e, "add"), 1)
	eq(e.state.bp["links"].size(), before + 1, "bool does not go into number")
	v._on_disconnection_request(_name(e, "three"), 0, _name(e, "mul"), 1)
	eq(e.state.bp["links"].size(), before)
	e.state.undo()
	e.state.undo()
	eq(e.state.bp["links"].size(), before)
	_done()


func test_literal_on_the_node() -> void:
	var e := _editor()
	var edit := _literal(e, "add", "b")
	edit.text = "7"
	edit.focus_exited.emit()
	eq(e.state.node("add")["props"]["b"], 7)
	eq(typeof(e.state.node("add")["props"]["b"]), TYPE_INT, "a whole number stays whole")
	eq(BpDemoFamily.evaluate(e.state.bp, e.registry)["value"], 120.5)
	e.view.sync_now()
	edit = _literal(e, "add", "b")
	edit.text = "2,5"
	edit.focus_exited.emit()
	eq(e.state.node("add")["props"]["b"], 2.5, "a decimal comma is accepted")
	edit.focus_exited.emit()
	e.state.undo()
	eq(e.state.node("add")["props"]["b"], 7, "an unchanged field is not an undo step")
	_done()


func test_selection_and_details() -> void:
	var e := _editor()
	e.view.node_control("mul").selected = true
	e.view.push_selection()
	eq(e.state.selection.keys(), ["mul"])
	e.details.render()
	var op := e.details.find_field("p:mul:op") as OptionButton
	ok(op != null, "the select setting")
	eq(op.get_item_text(op.selected), "Умножить")
	op.item_selected.emit(0)
	eq(e.state.node("mul")["props"]["op"], "add")
	var b := e.details.find_field("p:mul:b") as LineEdit
	ok(b != null, "the literal of an unconnected input is in the panel too")
	b.text = "10"
	b.text_submitted.emit("10")
	eq(e.state.node("mul")["props"]["b"], 10)
	ok(e.details.find_field("p:mul:a") == null, "a connected input is not offered")
	# несколько узлов: общая настройка правится вместе
	e.state.select(["add", "mul"])
	e.details.render()
	(e.details.find_field("m:op") as OptionButton).item_selected.emit(2)
	eq([e.state.node("add")["props"]["op"], e.state.node("mul")["props"]["op"]], ["mul", "mul"])
	e.state.undo()
	eq(e.state.node("add")["props"]["op"], "add")
	# граф
	e.state.clear_selection()
	e.details.render()
	var name_field := e.details.find_field("bp:name") as LineEdit
	name_field.text = "Счёт"
	name_field.text_submitted.emit("Счёт")
	eq(e.state.bp["name"], "Счёт")
	_done()


func test_moving_snaps_and_is_one_step() -> void:
	var e := _editor()
	e.view.node_control("three").position_offset = Vector2(101, 203)
	e.view.node_control("out").position_offset = Vector2(1400, 90)
	e.view._on_end_node_move()
	eq(e.state.node("three")["pos"], [104, 200])
	eq(e.state.node("out")["pos"], [1400, 88])
	e.state.undo()
	eq(e.state.node("three")["pos"], [40, 56])
	eq(e.state.node("out")["pos"], [1352, 168])
	e.view.sync_now()
	eq(e.view.node_control("three").position_offset, Vector2(40, 56))
	_done()


func test_clipboard_delete_comment() -> void:
	var e := _editor()
	var v := e.view
	var nodes: int = e.state.bp["nodes"].size()
	var links: int = e.state.bp["links"].size()
	e.state.select(["add", "mul"])
	v.sync_now()
	v.copy_selection()
	var ids := v.paste(Vector2(0, 400))
	eq(ids.size(), 2)
	eq(e.state.bp["nodes"].size(), nodes + 2)
	eq(e.state.bp["links"].size(), links + 1, "the wire between the copied nodes comes along")
	eq(e.state.node(ids[0])["pos"], [0, 400])
	v.sync_now()
	v.delete_selection()
	eq(e.state.bp["nodes"].size(), nodes)
	e.state.select(["big", "pick"])
	v.sync_now()
	var cid := v.comment_selection()
	ok(e.state.comment(cid) != null)
	v.sync_now()
	ok(v.frame_control(cid) != null)
	e.state.select_link(e.state.bp["links"][0])
	v.delete_selection()
	eq(e.state.bp["links"].size(), links - 1, "a selected wire is deleted")
	_done()


func test_search_and_palette() -> void:
	var e := _editor()
	e.palette.set_query("сум")
	eq(e.palette.shown_types(), ["calc.sum"])
	e.palette.set_query("divide")
	eq(e.palette.shown_types(), ["calc.math"], "keywords are searched")
	e.palette.set_query("")
	eq(e.palette.shown_types().size(), 7)
	# поиск от провода: только блоки с подходящим входом, новый блок сразу соединён
	var s := e.search
	s._at = Vector2(1000, 360)
	s._from = {"ref": ["big", "out"], "side": "out", "type": "bool"}
	s._fill()
	eq(s.shown_types(), ["calc.select"])
	var nodes: int = e.state.bp["nodes"].size()
	var links: int = e.state.bp["links"].size()
	var id := s.choose_type("calc.select")
	eq(e.state.node(id)["pos"], [1000, 360])
	ok(e.state.is_linked([id, "cond"], "in"))
	eq(e.state.bp["links"].size(), links + 1)
	e.state.undo()
	eq([e.state.bp["nodes"].size(), e.state.bp["links"].size()], [nodes, links], "block + wire is one undo step")
	var centre := e.add_node_at_center("calc.text")
	eq(e.state.node(centre)["props"]["value"], "Подпись", "a block named after its kind starts in the UI language")
	_done()


func test_problems_tabs_and_saving() -> void:
	var e := _editor()
	var seen: Array = []
	e.changed.connect(func(bp: Dictionary) -> void: seen.append(bp))
	e.state.select(["out"])
	e.state.delete_selection()
	e.state.add_node("calc.text", [0, 0], {"value": ""})
	e.state.clear_selection()
	e.render()
	eq(seen.size(), 2, "selection is not reported")
	var codes: Array = e.state.diagnostics().map(func(d: Dictionary) -> String: return d["code"])
	codes.sort()
	eq(codes, ["calc-no-output", "required-prop"])
	eq(e.text.diagnostic(e.state.diagnostics()[0]), "«Текст» — обязательная настройка", "arguments are translated")
	eq(e._problems.text, "⚠ 1")
	e.set_tab("json")
	var tab: Dictionary = e._active_tab()
	ok((tab["control"] as TextEdit).text.contains("\"calc.math\""))
	ok(not e.view.visible)
	e.set_tab("graph")
	ok(e.view.visible)
	var saved := e.blueprint()
	ok(saved["editor"].has("pan") and saved["editor"].has("zoom"), "the viewport is saved with the graph")
	eq(BpSchema.parse(BpSchema.stringify(saved), e.registry)["nodes"].size(), e.state.bp["nodes"].size())
	_done()


func test_readonly() -> void:
	var e := _editor({"readonly": true})
	var links: int = e.state.bp["links"].size()
	e.view._on_connection_request(_name(e, "three"), 0, _name(e, "mul"), 1)
	e.state.select(["add"])
	e.view.delete_selection()
	eq(e.state.bp["links"].size(), links)
	eq(e.state.bp["nodes"].size(), 8)
	ok(_literal(e, "add", "b") == null, "no fields on nodes")
	ok(not e.palette.visible)
	e.details.render()
	ok(e.details.find_field("p:add:op") == null)
	_done()
