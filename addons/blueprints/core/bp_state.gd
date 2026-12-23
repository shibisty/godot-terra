@tool
class_name BpState
extends RefCounted
## Модель редактирования одного графа: операции над графом, выделение, отмена и буфер обмена.
## Без интерфейса: вид рисует её и вызывает эти методы. Любое изменение `bp` внутри `mutate()` -
## один шаг отмены.
##
## Порт `GraphState` из blueprintsjs (packages/core/src/state.ts, MIT). Отличия от TypeScript:
## снимки для отмены - глубокие копии словаря, а не строки JSON; «удалить ключ» в патчах - значение null.

## kind: "graph" | "move" | "selection" | "meta" | "history"
signal changed(kind: String)

const HISTORY := 100
const GRID := 8

var bp: Dictionary
var registry: BpRegistry
## Выделенные узлы (id -> true, в порядке выделения).
var selection := {}
## Выделенные комментарии (id -> true).
var selected_comments := {}
## Выделенный провод или null.
var selected_link: Variant = null
## Растёт при каждом изменении графа.
var version := 0

var _undo: Array = []
var _redo: Array = []
var _pending: Variant = null
var _diag_version := -1
var _diag_list: Array = []


func _init(blueprint: Dictionary, reg: BpRegistry) -> void:
	registry = reg
	bp = BpSchema.normalize_blueprint(blueprint.duplicate(true), reg)
	if not bp.has("comments"):
		bp["comments"] = []


static func snap(v: float) -> int:
	return int(floorf(v / GRID + 0.5)) * GRID


static func same_ref(a: Array, b: Array) -> bool:
	return a[0] == b[0] and a[1] == b[1]


## Один ли это провод (провод определяется двумя концами).
static func same_link(a: Dictionary, b: Dictionary) -> bool:
	return same_ref(a["from"], b["from"]) and same_ref(a["to"], b["to"])


func _emit(kind: String) -> void:
	if kind != "selection":
		version += 1
	changed.emit(kind)


## Копия графа (то, что сохраняется).
func to_json() -> Dictionary:
	var out := bp.duplicate(true)
	if out.get("comments", []).is_empty():
		out.erase("comments")
	return out


## Узел или null.
func node(id: String) -> Variant:
	for n in bp["nodes"]:
		if n["id"] == id:
			return n
	return null


# ------------------------------------------------------------------ история

## Выполняет изменение как один шаг отмены. Внутри жеста (`begin()` ... `end()`) своего шага не
## создаёт: весь жест - один шаг (в blueprintsjs так объединяются только `moveBy`).
func mutate(fn: Callable, kind: String = "graph") -> void:
	var before := bp.duplicate(true)
	fn.call()
	if bp == before:
		return
	if _pending == null:
		_push(before)
	_emit(kind)


func _push(snapshot: Dictionary) -> void:
	_undo.append(snapshot)
	if _undo.size() > HISTORY:
		_undo.pop_front()
	_redo.clear()


## Начало жеста (перетаскивание): один шаг отмены на все `move_by` до `end()`.
func begin() -> void:
	if _pending == null:
		_pending = bp.duplicate(true)


func end() -> void:
	if _pending == null:
		return
	var before: Dictionary = _pending
	_pending = null
	if bp != before:
		_push(before)
		_emit("graph")


func can_undo() -> bool:
	return not _undo.is_empty()


func can_redo() -> bool:
	return not _redo.is_empty()


func undo() -> bool:
	if _undo.is_empty():
		return false
	_redo.append(bp)
	bp = _undo.pop_back()
	_drop_stale_selection()
	_emit("history")
	return true


func redo() -> bool:
	if _redo.is_empty():
		return false
	_undo.append(bp)
	bp = _redo.pop_back()
	_drop_stale_selection()
	_emit("history")
	return true


func _drop_stale_selection() -> void:
	for id in selection.keys():
		if node(id) == null:
			selection.erase(id)
	for id in selected_comments.keys():
		if comment(id) == null:
			selected_comments.erase(id)
	selected_link = null


# ---------------------------------------------------------------- выделение

func select(ids: Array, additive: bool = false, comments: Array = []) -> void:
	if not additive:
		selection.clear()
		selected_comments.clear()
	for id in ids:
		if node(id) != null:
			selection[id] = true
	for id in comments:
		selected_comments[id] = true
	selected_link = null
	_emit("selection")


func toggle_select(id: String) -> void:
	if selection.has(id):
		selection.erase(id)
	else:
		selection[id] = true
	selected_link = null
	_emit("selection")


func select_link(link: Variant) -> void:
	selection.clear()
	selected_comments.clear()
	selected_link = link
	_emit("selection")


func select_all() -> void:
	select(bp["nodes"].map(func(n: Dictionary) -> String: return n["id"]))


func clear_selection() -> void:
	if selection.is_empty() and selected_comments.is_empty() and selected_link == null:
		return
	select([])


# -------------------------------------------------------------------- узлы

func next_node_id() -> String:
	var used := {}
	for n in bp["nodes"]:
		used[n["id"]] = true
	var i: int = bp["nodes"].size() + 1
	while used.has("n%d" % i):
		i += 1
	return "n%d" % i


## Добавляет узел и выделяет его. Возвращает id ("" - неизвестный тип).
func add_node(type: String, pos: Array, props: Dictionary = {}) -> String:
	var def: Variant = registry.get_def(type)
	if def == null:
		BpLog.fail("unknown node type \"%s\"" % type)
		return ""
	var id := next_node_id()
	mutate(func() -> void:
		var n := {"id": id, "type": type, "pos": [snap(pos[0]), snap(pos[1])]}
		var p := BpRegistry.default_props(def)
		p.merge(props, true)
		if not p.is_empty():
			n["props"] = p
		if def.has("size"):
			n["size"] = [def["size"][0], def["size"][1]]
		bp["nodes"].append(n))
	selection.clear()
	selected_comments.clear()
	selection[id] = true
	_emit("selection")
	return id


## Двигает узлы (сам по себе не шаг отмены: оборачивать в begin/end или mutate).
func move_by(ids: Array, dx: Variant, dy: Variant) -> void:
	for id in ids:
		var n: Variant = node(id)
		if n != null:
			n["pos"] = [n["pos"][0] + dx, n["pos"][1] + dy]
	_emit("move")


## Ставит узел в точку (сам по себе не шаг отмены).
func move_to(id: String, pos: Array) -> void:
	var n: Variant = node(id)
	if n != null:
		n["pos"] = [pos[0], pos[1]]
	_emit("move")


## Привязывает узлы к сетке.
func snap_nodes(ids: Array) -> void:
	for id in ids:
		var n: Variant = node(id)
		if n != null:
			n["pos"] = [snap(n["pos"][0]), snap(n["pos"][1])]


## Размер узла с размером. Без `history` изменение само не шаг отмены (жест: begin/end).
func resize_node(id: String, size: Array, history: bool = true) -> void:
	var apply := func() -> void:
		var n: Variant = node(id)
		if n != null:
			n["size"] = [maxi(GRID, int(size[0])), maxi(GRID, int(size[1]))]
	if history:
		mutate(apply)
	else:
		apply.call()
		_emit("move")


## Размер узла: свой или тот, что скажет `measure` (вид измеряет узлы «по содержимому»).
func size_of(id: String, measure: Callable = Callable()) -> Array:
	var n: Variant = node(id)
	if n != null and n.has("size"):
		return n["size"]
	return measure.call(id) if measure.is_valid() else [0, 0]


## Узлы внутри узла-контейнера (по центру), вложенные контейнеры включены.
func nodes_inside(container_id: String, measure: Callable = Callable()) -> Array:
	var out := {}
	_visit_inside(container_id, container_id, measure, out)
	return out.keys()


func _visit_inside(cid: String, root: String, measure: Callable, out: Dictionary) -> void:
	var c: Variant = node(cid)
	if c == null:
		return
	var cs := size_of(cid, measure)
	for n in bp["nodes"]:
		if n["id"] == cid or n["id"] == root or out.has(n["id"]):
			continue
		var s := size_of(n["id"], measure)
		var cx: float = n["pos"][0] + s[0] / 2.0
		var cy: float = n["pos"][1] + s[1] / 2.0
		if cx > c["pos"][0] and cx < c["pos"][0] + cs[0] and cy > c["pos"][1] and cy < c["pos"][1] + cs[1]:
			out[n["id"]] = true
			var def: Variant = registry.get_def(n["type"])
			if def != null and def.get("container", false):
				_visit_inside(n["id"], root, measure, out)


## Одни и те же props нескольким узлам одним шагом отмены. Значение null удаляет ключ.
func set_props_of(ids: Array, patch: Dictionary) -> void:
	mutate(func() -> void:
		for id in ids:
			var n: Variant = node(id)
			if n != null:
				_patch_props(n, patch)
				_drop_dead_links(n))


func set_props(id: String, patch: Dictionary) -> void:
	set_props_of([id], patch)


static func _patch_props(target: Dictionary, patch: Dictionary) -> void:
	var p: Dictionary = target.get("props", {})
	for k in patch:
		if patch[k] == null:
			p.erase(k)
		else:
			p[k] = BpRegistry.clone(patch[k])
	target["props"] = p


## Превращает узел в другой тип, сохраняя id, место, размер, props и провода, чьи пины есть у нового типа.
func set_node_type(id: String, type: String) -> bool:
	var def: Variant = registry.get_def(type)
	var n: Variant = node(id)
	if def == null or n == null or n["type"] == type:
		return false
	mutate(func() -> void:
		var target: Dictionary = node(id)
		target["type"] = type
		var props := BpRegistry.default_props(def)
		props.merge(target.get("props", {}), true)
		if not props.is_empty():
			target["props"] = props
		if def.has("size") and not target.has("size"):
			target["size"] = [def["size"][0], def["size"][1]]
		if not def.has("size"):
			target.erase("size")
		_drop_dead_links(target))
	return true


## flags: { disabled?: bool, collapsed?: bool }
func set_node_flags(id: String, flags: Dictionary) -> void:
	mutate(func() -> void:
		var n: Variant = node(id)
		if n == null:
			return
		for k in flags:
			if flags[k]:
				n[k] = true
			else:
				n.erase(k))


## Удаляет выделенное (узлы с их проводами, комментарии или выделенный провод).
func delete_selection() -> void:
	var nodes := selection.duplicate()
	var comments := selected_comments.duplicate()
	var link: Variant = selected_link
	if nodes.is_empty() and comments.is_empty() and link == null:
		return
	selection.clear()
	selected_comments.clear()
	selected_link = null
	mutate(func() -> void:
		bp["nodes"] = bp["nodes"].filter(func(n: Dictionary) -> bool: return not nodes.has(n["id"]))
		bp["links"] = bp["links"].filter(func(l: Dictionary) -> bool:
			return not nodes.has(l["from"][0]) and not nodes.has(l["to"][0]) and not (link != null and same_link(l, link)))
		bp["comments"] = bp.get("comments", []).filter(func(c: Dictionary) -> bool: return not comments.has(c["id"])))


## Убирает провода, чьи пины исчезли (динамические пины изменились).
func _drop_dead_links(n: Dictionary) -> void:
	var p := registry.ports(n)
	var ins := {}
	var outs := {}
	for d in p["inputs"]:
		ins[d["id"]] = true
	for d in p["outputs"]:
		outs[d["id"]] = true
	bp["links"] = bp["links"].filter(func(l: Dictionary) -> bool:
		return (l["to"][0] != n["id"] or ins.has(l["to"][1])) and (l["from"][0] != n["id"] or outs.has(l["from"][1])))


# ------------------------------------------------------------------ провода

## Сторона и тип пина `{ side, type }` или null.
func pin_info(ref: Array) -> Variant:
	var n: Variant = node(ref[0])
	if n == null:
		return null
	var inp: Variant = registry.pin(n, "in", ref[1])
	var out: Variant = registry.pin(n, "out", ref[1])
	if inp != null:
		return {"side": "in", "type": inp["type"]}
	if out != null:
		return {"side": "out", "type": out["type"]}
	return null


## Можно ли вести провод от `from` (выход) к `to` (вход).
func can_link(from: Array, to: Array) -> bool:
	if from[0] == to[0]:
		return false
	var a: Variant = node(from[0])
	var b: Variant = node(to[0])
	if a == null or b == null:
		return false
	var pa: Variant = registry.pin(a, "out", from[1])
	var pb: Variant = registry.pin(b, "in", to[1])
	return pa != null and pb != null and registry.can_connect(pa["type"], pb["type"])


## Соединяет выход со входом. Сколько проводов держит пин, решает его тип (`single`): где пин
## одиночный, новый провод заменяет старый. Связь получает тип своего выходного пина (`link`)
## с умолчаниями этого типа связи.
func connect_pins(from: Array, to: Array, props: Dictionary = {}) -> bool:
	if not can_link(from, to):
		return false
	var out_type := registry.pin_type(registry.pin(node(from[0]), "out", from[1])["type"])
	var in_type := registry.pin_type(registry.pin(node(to[0]), "in", to[1])["type"])
	var single_out: bool = out_type.get("single", "") in ["out", "both"]
	var single_in: bool = in_type.get("single", "") in ["in", "both"]
	mutate(func() -> void:
		var old_props := {}
		var kept: Array = []
		for l in bp["links"]:
			if same_ref(l["from"], from) and same_ref(l["to"], to):
				old_props = l.get("props", {})
				continue
			if single_out and same_ref(l["from"], from):
				continue
			if single_in and same_ref(l["to"], to):
				continue
			kept.append(l)
		var link := {"from": [from[0], from[1]], "to": [to[0], to[1]]}
		var def: Variant = registry.link_type(out_type.get("link"))
		var p := {}
		if def != null:
			link["type"] = def["type"]
			p = BpRegistry.default_props(def)
		p.merge(old_props, true)
		p.merge(props, true)
		if not p.is_empty():
			link["props"] = p
		kept.append(link)
		bp["links"] = kept)
	return true


## Хранимая связь, равная `link` (те же концы), или null.
func link(l: Dictionary) -> Variant:
	for x in bp["links"]:
		if same_link(x, l):
			return x
	return null


## Props связи вместе с умолчаниями её типа.
func link_props(l: Dictionary) -> Dictionary:
	var stored: Variant = link(l)
	var src: Dictionary = stored if stored != null else l
	var def: Variant = registry.link_type(src.get("type"))
	var p: Dictionary = BpRegistry.default_props(def) if def != null else {}
	p.merge(src.get("props", {}), true)
	return p


## Значение null удаляет ключ.
func set_link_props(l: Dictionary, patch: Dictionary) -> void:
	mutate(func() -> void:
		var stored: Variant = link(l)
		if stored == null:
			return
		_patch_props(stored, patch)
		if stored["props"].is_empty():
			stored.erase("props"))


## Можно ли развернуть связь: у обоих узлов есть пины другого конца.
func can_reverse(l: Dictionary) -> bool:
	var stored: Variant = link(l)
	if stored == null:
		return false
	var from := [stored["to"][0], stored["from"][1]]
	var to := [stored["from"][0], stored["to"][1]]
	if not can_link(from, to):
		return false
	for x in bp["links"]:
		if same_ref(x["from"], from) and same_ref(x["to"], to):
			return false
	return true


## Меняет концы связи местами (пины сохраняют id, узлы меняются).
func reverse_link(l: Dictionary) -> bool:
	if not can_reverse(l):
		return false
	var was_selected: bool = selected_link != null and same_link(selected_link, l)
	var probe := l.duplicate(true)
	var next := {}
	mutate(func() -> void:
		var stored: Dictionary = link(probe)
		var a: String = stored["from"][0]
		stored["from"] = [stored["to"][0], stored["from"][1]]
		stored["to"] = [a, stored["to"][1]]
		next.merge(stored.duplicate(true)))
	if was_selected and not next.is_empty():
		selected_link = next
	return true


## Убирает все провода пина. side: "in" | "out".
func disconnect_pin(ref: Array, side: String) -> void:
	mutate(func() -> void:
		bp["links"] = bp["links"].filter(func(l: Dictionary) -> bool: return not same_ref(l["to"] if side == "in" else l["from"], ref)))


func remove_link(l: Dictionary) -> void:
	var probe := l.duplicate(true)
	mutate(func() -> void:
		bp["links"] = bp["links"].filter(func(x: Dictionary) -> bool: return not same_link(x, probe)))
	if selected_link != null and same_link(selected_link, probe):
		selected_link = null


func links_of(node_id: String) -> Array:
	return bp["links"].filter(func(l: Dictionary) -> bool: return l["from"][0] == node_id or l["to"][0] == node_id)


func is_linked(ref: Array, side: String) -> bool:
	for l in bp["links"]:
		if same_ref(l["to"] if side == "in" else l["from"], ref):
			return true
	return false


# --------------------------------------------------------------------- мета

## Поля верхнего уровня графа (имя, описание, поля плагинов); null удаляет поле.
func set_meta_fields(patch: Dictionary) -> void:
	mutate(func() -> void:
		for k in patch:
			if patch[k] == null:
				bp.erase(k)
			else:
				bp[k] = BpRegistry.clone(patch[k]), "meta")


# -------------------------------------------------------------- комментарии

func add_comment(pos: Array, size: Array, text: String = "Comment") -> String:
	var id := BpSchema.uid("c")
	mutate(func() -> void:
		bp["comments"] = bp.get("comments", []) + [{"id": id, "text": text, "pos": [snap(pos[0]), snap(pos[1])], "size": [snap(size[0]), snap(size[1])]}])
	select([], false, [id])
	return id


func update_comment(id: String, patch: Dictionary, history: bool = true) -> void:
	var apply := func() -> void:
		var c: Variant = comment(id)
		if c != null:
			c.merge(patch.duplicate(true), true)
	if history:
		mutate(apply)
	else:
		apply.call()
		_emit("move")


## Комментарий или null.
func comment(id: String) -> Variant:
	for c in bp.get("comments", []):
		if c["id"] == id:
			return c
	return null


# ------------------------------------------------------------- буфер обмена

## Выделенное как кусок графа `{ bpClip: 1, nodes, links, comments }` (или null).
func copy() -> Variant:
	var comments: Array = bp.get("comments", []).filter(func(c: Dictionary) -> bool: return selected_comments.has(c["id"]))
	if selection.is_empty() and comments.is_empty():
		return null
	return {
		"bpClip": 1,
		"nodes": bp["nodes"].filter(func(n: Dictionary) -> bool: return selection.has(n["id"])),
		"links": bp["links"].filter(func(l: Dictionary) -> bool: return selection.has(l["from"][0]) and selection.has(l["to"][0])),
		"comments": comments,
	}.duplicate(true)


## Вставляет кусок с новыми id; его левый верхний угол идёт в `at`. Неизвестные типы пропускаются.
func paste(clip: Variant, at: Array) -> Array:
	if not (clip is Dictionary) or int(clip.get("bpClip", 0)) != 1:
		return []
	var nodes: Array = clip.get("nodes", []).filter(func(n: Dictionary) -> bool: return registry.has(n["type"]))
	var clip_comments: Array = clip.get("comments", [])
	var xs: Array = []
	var ys: Array = []
	for item in nodes + clip_comments:
		xs.append(item["pos"][0])
		ys.append(item["pos"][1])
	if xs.is_empty():
		return []
	var dx: float = at[0] - xs.min()
	var dy: float = at[1] - ys.min()
	var new_ids: Array = []
	var comment_ids: Array = []
	mutate(func() -> void:
		var map := {}
		for n in nodes:
			var id := next_node_id()
			map[n["id"]] = id
			new_ids.append(id)
			var copy_n: Dictionary = n.duplicate(true)
			copy_n["id"] = id
			copy_n["pos"] = [snap(n["pos"][0] + dx), snap(n["pos"][1] + dy)]
			bp["nodes"].append(copy_n)
		for l in clip.get("links", []):
			if map.has(l["from"][0]) and map.has(l["to"][0]):
				var copy_l: Dictionary = l.duplicate(true)
				copy_l["from"] = [map[l["from"][0]], l["from"][1]]
				copy_l["to"] = [map[l["to"][0]], l["to"][1]]
				bp["links"].append(copy_l)
		for c in clip_comments:
			var cid := BpSchema.uid("c")
			comment_ids.append(cid)
			var copy_c: Dictionary = c.duplicate(true)
			copy_c["id"] = cid
			copy_c["pos"] = [snap(c["pos"][0] + dx), snap(c["pos"][1] + dy)]
			bp["comments"] = bp.get("comments", []) + [copy_c])
	select(new_ids, false, comment_ids)
	return new_ids


# -------------------------------------------------------------- диагностика

## Проверка графа + более медленные проверки плагинов (`diagnose`), без повторов.
func diagnostics() -> Array:
	if _diag_version == version:
		return _diag_list
	var all := BpValidate.validate(bp, registry)
	for p in registry.plugins():
		var fn: Variant = p.get("diagnose")
		if fn is Callable:
			all.append_array(fn.call(bp, registry))
	var seen := {}
	var out: Array = []
	for d in all:
		var k := "%s|%s|%s|%s" % [d["code"], d.get("nodeId", ""), d.get("pinId", ""), d["message"]]
		if not seen.has(k):
			seen[k] = true
			out.append(d)
	_diag_version = version
	_diag_list = out
	return out


## Прямоугольник узлов `{ x, y, w, h }` или null; `ids` пуст - все узлы. `size` даёт размер узлов без своего.
func bounds(ids: Array = [], size: Callable = Callable()) -> Variant:
	var list: Array = []
	if ids.is_empty():
		list = bp["nodes"]
	else:
		for id in ids:
			var n: Variant = node(id)
			if n != null:
				list.append(n)
	if list.is_empty():
		return null
	var x1 := INF
	var y1 := INF
	var x2 := -INF
	var y2 := -INF
	for n in list:
		var s: Array = n["size"] if n.has("size") else (size.call(n["id"]) if size.is_valid() else [0, 0])
		x1 = minf(x1, n["pos"][0])
		y1 = minf(y1, n["pos"][1])
		x2 = maxf(x2, n["pos"][0] + s[0])
		y2 = maxf(y2, n["pos"][1] + s[1])
	return {"x": x1, "y": y1, "w": x2 - x1, "h": y2 - y1}
