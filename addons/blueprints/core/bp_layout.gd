@tool
class_name BpLayout
extends RefCounted
## Авторасстановка графов без координат (сгенерированных, только для просмотра): слоями слева
## направо вдоль связей. Слой - длина самого длинного пути от истока (циклы рвутся обходом в
## глубину), порядок в слое - по барицентру соседнего слоя, несколько проходов в обе стороны.
## Порт packages/core/src/layout.ts из blueprintsjs (MIT).


## Ставит `pos` каждому узлу на месте и возвращает граф.
## options: gapX (120), gapY (28), width: Callable(id) (220), height: Callable(id) (80), origin ([0, 0]).
static func auto_layout(bp: Dictionary, options: Dictionary = {}) -> Dictionary:
	var gap_x: float = options.get("gapX", 120)
	var gap_y: float = options.get("gapY", 28)
	var width: Callable = options.get("width", func(_id: String) -> float: return 220.0)
	var height: Callable = options.get("height", func(_id: String) -> float: return 80.0)
	var origin: Array = options.get("origin", [0, 0])

	var ids: Array = bp["nodes"].map(func(n: Dictionary) -> String: return n["id"])
	var index := {}
	var out := {}
	var inc := {}
	for i in ids.size():
		index[ids[i]] = i
		out[ids[i]] = []
		inc[ids[i]] = []
	for l in bp["links"]:
		var a: String = l["from"][0]
		var b: String = l["to"][0]
		if a == b or not index.has(a) or not index.has(b):
			continue
		out[a].append(b)
		inc[b].append(a)

	# обратные рёбра (циклы) убираются обходом в глубину
	var state := {}
	var back := {}
	for id in ids:
		if inc[id].is_empty() and not state.has(id):
			_dfs(id, out, state, back)
	for id in ids:
		if not state.has(id):
			_dfs(id, out, state, back)
	var fwd := {}
	var preds := {}
	for id in ids:
		fwd[id] = out[id].filter(func(w: String) -> bool: return not back.has(id + ">" + w))
		preds[id] = inc[id].filter(func(u: String) -> bool: return not back.has(u + ">" + id))

	# слой = длина самого длинного пути от истока
	var layer := {}
	for id in ids:
		_layer_of(id, preds, layer)
	var layers: Array = []
	for id in ids:
		while layers.size() <= layer[id]:
			layers.append([])
		layers[layer[id]].append(id)

	# порядок внутри слоя: барицентр соседей, несколько проходов
	var pos := {}
	_set_pos(layers, pos)
	for it in 4:
		for i in range(1, layers.size()):
			_sort_layer(layers[i], preds, pos, index)
			_set_pos(layers, pos)
		for i in range(layers.size() - 2, -1, -1):
			_sort_layer(layers[i], fwd, pos, index)
			_set_pos(layers, pos)

	# координаты: слои - колонки, внутри - столбиком по центру самой высокой колонки
	var col_h: Array = []
	var max_h := 0.0
	for layer_ids in layers:
		var h := -gap_y
		for id in layer_ids:
			h += float(height.call(id)) + gap_y
		col_h.append(h)
		max_h = maxf(max_h, h)
	var by_id := {}
	for n in bp["nodes"]:
		by_id[n["id"]] = n
	var x: float = origin[0]
	for i in layers.size():
		var y: float = origin[1] + (max_h - col_h[i]) / 2.0
		var w := 0.0
		for id in layers[i]:
			by_id[id]["pos"] = [int(floorf(x + 0.5)), int(floorf(y + 0.5))]
			y += float(height.call(id)) + gap_y
			w = maxf(w, float(width.call(id)))
		x += w + gap_x
	return bp


static func _dfs(v: String, out: Dictionary, state: Dictionary, back: Dictionary) -> void:
	state[v] = 1
	for w in out[v]:
		if state.get(w, 0) == 1:
			back[v + ">" + w] = true
		elif not state.has(w):
			_dfs(w, out, state, back)
	state[v] = 2


static func _layer_of(v: String, preds: Dictionary, layer: Dictionary) -> int:
	if layer.has(v):
		return layer[v]
	layer[v] = 0
	var l := 0
	for u in preds[v]:
		l = maxi(l, _layer_of(u, preds, layer) + 1)
	layer[v] = l
	return l


static func _set_pos(layers: Array, pos: Dictionary) -> void:
	for layer_ids in layers:
		for i in layer_ids.size():
			pos[layer_ids[i]] = i


static func _bary(v: String, neighbours: Array, pos: Dictionary) -> float:
	if neighbours.is_empty():
		return pos[v]
	var sum := 0.0
	for u in neighbours:
		sum += pos[u]
	return sum / neighbours.size()


static func _sort_layer(layer_ids: Array, neighbours: Dictionary, pos: Dictionary, index: Dictionary) -> void:
	var key := {}
	for id in layer_ids:
		key[id] = _bary(id, neighbours[id], pos)
	layer_ids.sort_custom(func(a: String, b: String) -> bool:
		if key[a] != key[b]:
			return key[a] < key[b]
		return index[a] < index[b])
