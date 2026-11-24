@tool
extends VBoxContainer
## Панель «Звук» (Terra): звуковой дизайн по событиям мира.
## * Сверху — файл банка правил (TerraSoundBank, .tres) и папка библиотеки звуков.
## * «+» — новое правило: событие из списка (дождь, ветер, снег, град, капель).
## * В правиле — звуки по диапазонам силы события: «от», «до», звук из библиотеки, громкость. «+ звук» делит последний
##   диапазон пополам. «Переход» — ширина плавной смены звуков на стыке (в единицах события).
## * «Слушать»: ползунок силы — правило играет так же, как в игре (с переходами).
## Каждое изменение сразу сохраняется в банк.

const Bank := preload("res://addons/terra_sound/core/terra_sound_bank.gd")
const Scape := preload("res://addons/terra_sound/runtime/terra_soundscape.gd")
const DEFAULT_BANK := "res://terra_sound_bank.tres"

var bank: Resource
var bank_path := DEFAULT_BANK
var _files := PackedStringArray()
var _list: VBoxContainer
var _path_edit: LineEdit
var _lib_edit: LineEdit
var _add: MenuButton
var _status: Label
var _scape: Node                       ## прослушивание
var _listen_rule := -1
var _listen_val := {}                  ## правило → сила ползунка


func _ready() -> void:
	add_theme_constant_override("separation", 6)
	var top := HBoxContainer.new()
	add_child(top)
	var bl := Label.new()
	bl.text = "Банк"
	top.add_child(bl)
	_path_edit = LineEdit.new()
	_path_edit.text = bank_path
	_path_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_path_edit.text_submitted.connect(func(t): _open(t))
	top.add_child(_path_edit)
	var ob := Button.new()
	ob.text = "Открыть"
	ob.pressed.connect(func(): _open(_path_edit.text))
	top.add_child(ob)

	var lib := HBoxContainer.new()
	add_child(lib)
	var ll := Label.new()
	ll.text = "Библиотека"
	lib.add_child(ll)
	_lib_edit = LineEdit.new()
	_lib_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lib_edit.text_submitted.connect(func(t): _set_library(t))
	lib.add_child(_lib_edit)
	var rb := Button.new()
	rb.text = "Обновить"
	rb.tooltip_text = "Перечитать папку библиотеки"
	rb.pressed.connect(func(): _set_library(_lib_edit.text))
	lib.add_child(rb)

	var bar := HBoxContainer.new()
	add_child(bar)
	_add = MenuButton.new()
	_add.text = "+ событие"
	_add.flat = false
	_add.tooltip_text = "Новое правило: событие и звуки по силе"
	var pm := _add.get_popup()
	var ids: Array = Bank.EVENTS.keys()
	for i in ids.size():
		var ev: Dictionary = Bank.EVENTS[ids[i]]
		pm.add_item("%s (%s)" % [ev["name"], ev["unit"]], i)
		pm.set_item_tooltip(i, str(ev["hint"]))
	pm.id_pressed.connect(func(id): _add_rule(str(ids[id])))
	bar.add_child(_add)
	_status = Label.new()
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_status.modulate = Color(1, 1, 1, 0.6)
	bar.add_child(_status)

	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(sc)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 10)
	sc.add_child(_list)

	_scape = Scape.new()
	_scape.preview = true
	add_child(_scape)
	_open(bank_path)


func _exit_tree() -> void:
	if _scape:
		_scape.set("bank", null)


func _open(path: String) -> void:
	bank_path = path
	if ResourceLoader.exists(path):
		bank = load(path)
	if bank == null or not ("rules" in bank):
		bank = Bank.new()
		_save()
	_lib_edit.text = str(bank.get("library"))
	_files = Bank.library_files(str(bank.get("library")))
	_rebuild()


func _set_library(dir: String) -> void:
	bank.set("library", dir)
	_files = Bank.library_files(dir)
	_save()
	_rebuild()


func _save() -> void:
	var err := ResourceSaver.save(bank, bank_path)
	_status.text = ("сохранено: %s" % bank_path.get_file()) if err == OK else ("не сохранено (%d)" % err)


func _rules() -> Array:
	return bank.get("rules")


func _add_rule(event_id: String) -> void:
	var r := _rules()
	r.append(Bank.new_rule(event_id))
	bank.set("rules", r)
	_save()
	_rebuild()


func _rebuild() -> void:
	for c in _list.get_children():
		c.queue_free()
	var rules := _rules()
	if rules.is_empty():
		var hint := Label.new()
		hint.text = "Правил нет. «+ событие» — выбрать событие (например, дождь) и задать звуки по его силе."
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.modulate = Color(1, 1, 1, 0.6)
		_list.add_child(hint)
	if _files.is_empty():
		var nf := Label.new()
		nf.text = "В библиотеке «%s» нет звуков (.ogg, .wav, .mp3)." % str(bank.get("library"))
		nf.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		nf.modulate = Color(1, 0.8, 0.5)
		_list.add_child(nf)
	for ri in rules.size():
		_list.add_child(_rule_panel(ri))


func _rule_panel(ri: int) -> Control:
	var r: Dictionary = _rules()[ri]
	var ev: Dictionary = Bank.event_info(str(r["event"]))
	var box := PanelContainer.new()
	var v := VBoxContainer.new()
	box.add_child(v)

	var head := HBoxContainer.new()
	v.add_child(head)
	var t := Label.new()
	t.text = "%s, %s" % [ev["name"], ev["unit"]]
	t.tooltip_text = str(ev["hint"])
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(t)
	var del := Button.new()
	del.text = "✕"
	del.tooltip_text = "Удалить правило"
	del.pressed.connect(func():
		_stop_listen()
		var rr := _rules()
		rr.remove_at(ri)
		bank.set("rules", rr)
		_save()
		_rebuild())
	head.add_child(del)

	var opt := HBoxContainer.new()
	v.add_child(opt)
	opt.add_child(_lab("Переход"))
	var fd := _spin(0.0, float(ev["max"]) - float(ev["min"]), 0.5, float(r.get("fade", 10.0)))
	fd.tooltip_text = "Ширина плавной смены звуков на стыке диапазонов, %s" % ev["unit"]
	fd.value_changed.connect(func(x): _set_rule(ri, "fade", x))
	opt.add_child(fd)
	opt.add_child(_lab("дБ"))
	var vd := _spin(-60.0, 12.0, 0.5, float(r.get("volume_db", 0.0)))
	vd.tooltip_text = "Громкость правила"
	vd.value_changed.connect(func(x): _set_rule(ri, "volume_db", x))
	opt.add_child(vd)
	var scb := CheckBox.new()
	scb.text = "громче с силой"
	scb.button_pressed = bool(r.get("scale", true))
	scb.toggled.connect(func(on): _set_rule(ri, "scale", on))
	opt.add_child(scb)

	var hdr := HBoxContainer.new()
	v.add_child(hdr)
	for s in [["от", 70], ["до", 70], ["звук", 0], ["дБ", 64]]:
		var l := _lab(s[0])
		l.custom_minimum_size.x = s[1]
		if s[1] == 0:
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.modulate = Color(1, 1, 1, 0.6)
		hdr.add_child(l)
	var layers: Array = r.get("layers", [])
	for li in layers.size():
		v.add_child(_layer_row(ri, li, ev))

	var foot := HBoxContainer.new()
	v.add_child(foot)
	var addl := Button.new()
	addl.text = "+ звук"
	addl.tooltip_text = "Новый диапазон: последний делится пополам"
	addl.pressed.connect(func(): _add_layer(ri, ev))
	foot.add_child(addl)
	var lb := Button.new()
	lb.toggle_mode = true
	lb.text = "Слушать"
	lb.button_pressed = _listen_rule == ri
	foot.add_child(lb)
	var sl := HSlider.new()
	sl.min_value = float(ev["min"])
	sl.max_value = float(ev["max"])
	sl.step = 0.5
	sl.value = float(_listen_val.get(ri, (float(ev["min"]) + float(ev["max"])) * 0.5))
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.custom_minimum_size.x = 80
	foot.add_child(sl)
	var sv := _lab("%.1f %s" % [sl.value, ev["unit"]])
	sv.custom_minimum_size.x = 70
	foot.add_child(sv)
	sl.value_changed.connect(func(x):
		_listen_val[ri] = x
		sv.text = "%.1f %s" % [x, ev["unit"]]
		if _listen_rule == ri:
			_scape.set("values", {str(r["event"]): x}))
	lb.toggled.connect(func(on):
		if on:
			_listen(ri, sl.value)
		else:
			_stop_listen())
	return box


func _layer_row(ri: int, li: int, ev: Dictionary) -> Control:
	var l: Dictionary = (_rules()[ri]["layers"] as Array)[li]
	var h := HBoxContainer.new()
	var fr := _spin(float(ev["min"]), float(ev["max"]), 0.5, float(l.get("from", 0.0)))
	fr.custom_minimum_size.x = 70
	fr.value_changed.connect(func(x): _set_layer(ri, li, "from", x))
	h.add_child(fr)
	var to := _spin(float(ev["min"]), float(ev["max"]), 0.5, float(l.get("to", 100.0)))
	to.custom_minimum_size.x = 70
	to.value_changed.connect(func(x): _set_layer(ri, li, "to", x))
	h.add_child(to)
	var ob := OptionButton.new()
	ob.fit_to_longest_item = false      ## 24.11: длинные имена файлов не раздувают ширину панели
	ob.clip_text = true
	ob.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ob.add_item("— нет —")
	var cur := str(l.get("path", ""))
	var sel := 0
	var lib := str(bank.get("library"))
	for i in _files.size():
		var f: String = _files[i]
		ob.add_item(f.trim_prefix(lib).trim_prefix("/"))
		ob.set_item_tooltip(i + 1, f)
		if f == cur:
			sel = i + 1
	if cur != "" and sel == 0:
		ob.add_item(cur.get_file() + " (нет в библиотеке)")
		sel = ob.item_count - 1
	ob.select(sel)
	ob.item_selected.connect(func(i):
		var p := "" if i == 0 else (_files[i - 1] if i - 1 < _files.size() else cur)
		_set_layer(ri, li, "path", p))
	h.add_child(ob)
	var vd := _spin(-60.0, 12.0, 0.5, float(l.get("volume_db", 0.0)))
	vd.custom_minimum_size.x = 64
	vd.value_changed.connect(func(x): _set_layer(ri, li, "volume_db", x))
	h.add_child(vd)
	var pb := Button.new()
	pb.text = "▶"
	pb.tooltip_text = "Прослушать этот звук отдельно"
	pb.pressed.connect(func(): _play_one(str((_rules()[ri]["layers"] as Array)[li].get("path", ""))))
	h.add_child(pb)
	var dl := Button.new()
	dl.text = "✕"
	dl.tooltip_text = "Удалить диапазон"
	dl.pressed.connect(func():
		var ls: Array = _rules()[ri]["layers"]
		ls.remove_at(li)
		_save()
		_rebuild())
	h.add_child(dl)
	return h


func _add_layer(ri: int, ev: Dictionary) -> void:
	var ls: Array = _rules()[ri]["layers"]
	if ls.is_empty():
		ls.append({"from": float(ev["min"]), "to": float(ev["max"]), "path": "", "volume_db": 0.0})
	else:
		var last: Dictionary = ls[-1]
		var a := float(last["from"])
		var b := float(last["to"])
		var mid := snappedf((a + b) * 0.5, 0.5)
		last["to"] = mid
		ls.append({"from": mid, "to": b, "path": "", "volume_db": 0.0})
	_save()
	_rebuild()


func _set_rule(ri: int, key: String, val) -> void:
	_rules()[ri][key] = val
	_save()


func _set_layer(ri: int, li: int, key: String, val) -> void:
	(_rules()[ri]["layers"] as Array)[li][key] = val
	_save()


## Прослушивание правила: банк из одного правила, сила — ползунком.
func _listen(ri: int, x: float) -> void:
	_listen_rule = ri
	var one := Bank.new()
	one.set("rules", [_rules()[ri]])
	one.set("master_db", float(bank.get("master_db")))
	_scape.set("bank", one)
	_scape.set("values", {str(_rules()[ri]["event"]): x})


func _stop_listen() -> void:
	_listen_rule = -1
	if _scape:
		_scape.set("bank", null)
		for c in _scape.get_children():
			c.queue_free()
		_scape.set("_players", {})


var _one: AudioStreamPlayer


func _play_one(path: String) -> void:
	if _one == null:
		_one = AudioStreamPlayer.new()
		add_child(_one)
	if _one.playing:
		_one.stop()
		return
	var st := Bank.load_stream(path)
	if st != null:
		_one.stream = st
		_one.play()


func _lab(t: String) -> Label:
	var l := Label.new()
	l.text = t
	return l


func _spin(mn: float, mx: float, st: float, v: float) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = mn
	s.max_value = mx
	s.step = st
	s.value = v
	s.allow_greater = false
	return s
