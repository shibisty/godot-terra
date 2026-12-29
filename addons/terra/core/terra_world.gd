@tool
class_name TerraWorld
extends RefCounted
## TS1: мир Terrain Studio — разреженная пирамида тайлов высот (и control map / тона) любого размера.
##
## Уровень L: шаг отсчётов spacing·2^L, тайл (n−1) ячеек (по умолчанию 256), т. е. tile_size(L) = 256·spacing·2^L.
## Уровень 0 — самый подробный. Тайл (L, x, z) состоит ровно из 4 тайлов уровня L−1: (2x..2x+1, 2z..2z+1);
## его отсчёты — каждый второй отсчёт детей (точная децимация, build_pyramid).
## Разреженность: тайла может не быть на любом уровне. Высота в точке берётся с самого подробного уровня,
## где есть данные (DEM в 30 м импортируется сразу на уровень 5 при spacing 1 м, подробный участок — на уровень 0).
## Нет тайла на диске — берётся генератор мира (если задан).
##
## Координаты мира — метры, float64 (GDScript float); в сцене — локальные float32 относительно TerraOrigin.
## Ключ тайла — int64 (make_key): уровень 5 бит, x и z по 29 бит со знаком (±2^28 тайлов — с запасом на планету).
##
## Потоки: кэш _tiles — только главный поток. load_tile() (диск или генератор) — потокобезопасна, тайл без
## регистрации; его вставляет главный поток (insert) — так работает TerraStreamer.
##
## Папка мира: world.json (параметры) + L<уровень>/p_<px>_<pz>.tpk (TerraPageStore).

const FORMAT := "terra-world"
const VERSION := 1
const MAX_LEVELS := 24
const _M29 := (1 << 29) - 1

signal tile_changed(tile: TerraTile)
## TS6b: изменились только слои (control map, подсказки), не высоты — поля и коллизию пересчитывать не нужно.
signal tile_layers_changed(tile: TerraTile)
## V3: изменились дыры в рельефе тайла уровня 0 (ключ) — перезалить его высоты на видеокарту, пересобрать коллизию.
signal holes_changed(key: int)

var dir := ""                     ## пусто — мир только в памяти (тесты, генератор)
var name := "world"
var n := 257
var spacing := 1.0                ## шаг отсчётов уровня 0, м
var levels := 12
var quantum := 0.001              ## квант высот на диске, м
var generator: TerraGenerator = null
var meta := {}                    ## прочее (геопривязка DEM и т. п.) — сохраняется как есть
var meta_dirty := false           ## meta изменена (слои материалов T5) и не записана
var store: TerraPageStore = null

var _tiles := {}                  ## ключ → TerraTile (кэш главного потока)
## V3: дыры в рельефе уровня 0 — там рисует и сталкивается кусок объёма (TerraVoxelPiece). Не сохраняются: их задают
## куски при сборке. holes: ключ тайла → PackedByteArray n·n (1 — дыра), объединение по владельцам _hole_src.
var holes := {}
var _hole_src := {}               ## id владельца → {ключ → PackedByteArray}


# ---------------- создание ----------------

## opts: name, n (2^k+1), spacing, levels, quantum, generator (Dictionary, см. TerraGenerator.DEFAULTS), meta.
static func create(p_dir: String, opts := {}) -> TerraWorld:
	var w := TerraWorld.new()
	w._apply_opts(opts)
	w.dir = p_dir
	if p_dir != "":
		DirAccess.make_dir_recursive_absolute(p_dir)
		w.store = TerraPageStore.new(p_dir)
		if w.save_meta() != OK:
			return null
	return w


static func create_memory(opts := {}) -> TerraWorld:
	return create("", opts)


## null — нет мира или неверный формат.
static func open(p_dir: String) -> TerraWorld:
	var path := p_dir.path_join("world.json")
	if not FileAccess.file_exists(path):
		return null
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (d is Dictionary) or d.get("format", "") != FORMAT:
		push_error("TerraWorld: not a world: " + path)
		return null
	if int(d.get("version", 0)) > VERSION:
		push_error("TerraWorld: world version %s is newer than supported %d" % [str(d.get("version")), VERSION])
		return null
	var w := TerraWorld.new()
	w._apply_opts(d)
	w.dir = p_dir
	w.store = TerraPageStore.new(p_dir)
	return w


func _apply_opts(o: Dictionary) -> void:
	name = str(o.get("name", name))
	n = int(o.get("n", n))
	spacing = float(o.get("spacing", spacing))
	levels = clampi(int(o.get("levels", levels)), 1, MAX_LEVELS)
	quantum = float(o.get("quantum", quantum))
	var g = o.get("generator", null)
	generator = TerraGenerator.from_dict(g) if g is Dictionary else null
	meta = o.get("meta", {}) if o.get("meta", {}) is Dictionary else {}
	assert(n >= 3 and ((n - 1) & (n - 2)) == 0, "n must be 2^k + 1")
	assert(spacing > 0.0 and quantum > 0.0)


func to_dict() -> Dictionary:
	return {"format": FORMAT, "version": VERSION, "name": name, "n": n, "spacing": spacing, "levels": levels,
		"quantum": quantum, "generator": generator.to_dict() if generator != null else null, "meta": meta}


func save_meta() -> Error:
	if dir == "":
		meta_dirty = false
		return OK
	var f := FileAccess.open(dir.path_join("world.json"), FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(to_dict(), "\t", false, true))
	meta_dirty = false
	return OK


# ---------------- V3: дыры ----------------

## Дыры владельца (кусок объёма): {ключ тайла уровня 0 → PackedByteArray n·n}; пустой словарь — убрать.
func set_holes(owner_id: int, masks: Dictionary) -> void:
	var keys := {}
	var old: Dictionary = _hole_src.get(owner_id, {})
	for k in old:
		keys[k] = true
	for k in masks:
		keys[k] = true
	if masks.is_empty():
		_hole_src.erase(owner_id)
	else:
		_hole_src[owner_id] = masks
	for k in keys:
		var acc := PackedByteArray()
		for o in _hole_src:
			var m: PackedByteArray = (_hole_src[o] as Dictionary).get(k, PackedByteArray())
			if m.is_empty():
				continue
			if acc.is_empty():
				acc = m.duplicate()
			else:
				for i in acc.size():
					acc[i] = acc[i] | m[i]
		var prev: PackedByteArray = holes.get(k, PackedByteArray())
		if acc.is_empty():
			holes.erase(k)
		else:
			holes[k] = acc
		if prev != acc:
			holes_changed.emit(k)


## Дыра в отсчёте (gx, gz) уровня 0 (глобальные индексы отсчётов).
func is_hole(gx: int, gz: int) -> bool:
	if holes.is_empty():
		return false
	var m := n - 1
	var tx := floori(float(gx) / m)
	var tz := floori(float(gz) / m)
	var hm: PackedByteArray = holes.get(make_key(0, tx, tz), PackedByteArray())
	return not hm.is_empty() and hm[(gz - tz * m) * n + (gx - tx * m)] != 0


# ---------------- геометрия ----------------

static func make_key(level: int, x: int, z: int) -> int:
	return (level << 58) | ((x & _M29) << 29) | (z & _M29)


static func key_level(key: int) -> int:
	return (key >> 58) & 31


static func key_x(key: int) -> int:
	var v := (key >> 29) & _M29
	return v - (1 << 29) if v >= (1 << 28) else v


static func key_z(key: int) -> int:
	var v := key & _M29
	return v - (1 << 29) if v >= (1 << 28) else v


func spacing_at(level: int) -> float:
	return spacing * float(1 << level)


func tile_size(level: int) -> float:
	return float(n - 1) * spacing_at(level)


## Тайл уровня, в котором лежит точка мира (x, z), м.
func tile_coord(level: int, x: float, z: float) -> Vector2i:
	var s := tile_size(level)
	return Vector2i(floori(x / s), floori(z / s))


## Угол тайла (минимальные x, z) в метрах мира — float64.
func tile_origin_x(level: int, tx: int) -> float:
	return float(tx) * tile_size(level)


# ---------------- кэш ----------------

func cached(level: int, x: int, z: int) -> TerraTile:
	return _tiles.get(make_key(level, x, z), null)


func cached_by_key(key: int) -> TerraTile:
	return _tiles.get(key, null)


func cached_count() -> int:
	return _tiles.size()


func cached_keys() -> Array:
	return _tiles.keys()


func cached_bytes() -> int:
	var b := 0
	for t in _tiles.values():
		b += (t as TerraTile).memory_bytes()
	return b


func insert(tile: TerraTile) -> void:
	_tiles[tile.key()] = tile


## Убрать из кэша (изменённый, но не сохранённый — не убирается, false).
func evict(key: int, force := false) -> bool:
	var t: TerraTile = _tiles.get(key, null)
	if t == null:
		return true
	if t.dirty and not force:
		return false
	_tiles.erase(key)
	return true


# ---------------- загрузка ----------------

## Тайл с диска, иначе от генератора, иначе null. Потокобезопасно, в кэш не кладёт.
func load_tile(level: int, x: int, z: int) -> TerraTile:
	if store != null:
		var blob := store.read_blob(level, x, z)
		if not blob.is_empty():
			var t := TerraTile.from_blob(blob, level, Vector2i(x, z))
			if t != null and t.n == n:
				return t
			push_error("TerraWorld: damaged tile L%d (%d, %d)" % [level, x, z])
	return generate_tile(level, x, z)


## Тайл от генератора. Если выше есть сохранённый (или запечённый эрозией, register_authority) предок —
## TS4: рельеф предка билинейно + мелкие детали генератора (генератор(L) − генератор(предка) билинейно), наносы
## предка билинейно: размытый / импортированный грубый уровень виден и вблизи. Потокобезопасно.
func generate_tile(level: int, x: int, z: int) -> TerraTile:
	if generator == null:
		return null
	var t := TerraTile.new()
	t.level = level
	t.coord = Vector2i(x, z)
	t.n = n
	t.heights = generator.heights(x * (n - 1), z * (n - 1), n, spacing_at(level))
	var anc := _authority_ancestor(level, x, z)
	if anc != null:
		var sh: int = anc.level - level
		var ax := x >> sh
		var az := z >> sh
		var cx := x - (ax << sh)
		var cz := z - (az << sh)
		var ag := generator.heights(ax * (n - 1), az * (n - 1), n, spacing_at(anc.level))
		var c := TerraNative.core()
		if c != null and c.has_method("upsample_add"):
			t.heights = c.call("upsample_add", anc.heights, ag, t.heights, n, sh, cx, cz)
			if anc.sediment.size() == n * n:
				t.sediment = c.call("upsample_add", anc.sediment, PackedFloat32Array(), PackedFloat32Array(), n, sh, cx, cz)
	t.generated = true
	t.update_bounds()
	return t


# ---------------- запечённые области (TS4) ----------------

var _authority := {}          ## ключ → TerraTile: запечённые (эрозия), ещё не сохранённые — для generate_tile
var _authority_mutex := Mutex.new()
var _anc_cache := {}          ## ключ предка → TerraTile (с диска), мало
var _anc_order: Array = []


## Тайл стал «опорным» (эрозия / импорт): более мелкие уровни под ним генератор строит от него.
func register_authority(t: TerraTile) -> void:
	_authority_mutex.lock()
	_authority[t.key()] = t
	_anc_cache.erase(t.key())
	_authority_mutex.unlock()


func _authority_ancestor(level: int, x: int, z: int) -> TerraTile:
	for lv in range(level + 1, levels):
		var sh := lv - level
		var ax := x >> sh
		var az := z >> sh
		var k := make_key(lv, ax, az)
		_authority_mutex.lock()
		var t: TerraTile = _authority.get(k)
		if t == null:
			t = _anc_cache.get(k)
		_authority_mutex.unlock()
		if t != null:
			return t
		if store != null and store.has_tile(lv, ax, az):
			var blob := store.read_blob(lv, ax, az)
			var st := TerraTile.from_blob(blob, lv, Vector2i(ax, az)) if not blob.is_empty() else null
			if st != null:
				_authority_mutex.lock()
				_anc_cache[k] = st
				_anc_order.append(k)
				while _anc_order.size() > 32:
					_anc_cache.erase(_anc_order.pop_front())
				_authority_mutex.unlock()
				return st
	return null


## Есть ли данные тайла (кэш, диск или генератор).
func exists(level: int, x: int, z: int) -> bool:
	if _tiles.has(make_key(level, x, z)):
		return true
	if generator != null:
		return true
	return store != null and store.has_tile(level, x, z)


## Тайл из кэша, иначе загрузить и закэшировать; create — пустой (NaN), если нигде нет.
func get_tile(level: int, x: int, z: int, create := false) -> TerraTile:
	var k := make_key(level, x, z)
	var t: TerraTile = _tiles.get(k, null)
	if t != null:
		return t
	t = load_tile(level, x, z)
	if t == null and create:
		t = TerraTile.create(level, Vector2i(x, z), n)
	if t != null:
		_tiles[k] = t
	return t


func mark_dirty(tile: TerraTile, heights := true) -> void:
	tile.dirty = true
	tile.generated = false
	tile.update_bounds()
	_tiles[tile.key()] = tile
	if heights:
		tile_changed.emit(tile)
	else:
		tile_layers_changed.emit(tile)


## Записать изменённые тайлы на диск. compact_ratio — переписать страницу, если мусора больше этой доли.
func save(compact_ratio := 0.5) -> Error:
	_authority_mutex.lock()
	_anc_cache.clear()
	_anc_order.clear()
	_authority_mutex.unlock()
	var err := save_meta()
	if err != OK or store == null:
		return err
	var pages := {}
	for t in _tiles.values():
		var tile: TerraTile = t
		if not tile.dirty:
			continue
		if not tile.has_data:
			store.remove_tile(tile.level, tile.coord.x, tile.coord.y)
		else:
			err = store.write_blob(tile.level, tile.coord.x, tile.coord.y, tile.to_blob(quantum))
			if err != OK:
				return err
		tile.dirty = false
		pages[make_key(tile.level, TerraPageStore.page_of(tile.coord.x, tile.coord.y).x,
			TerraPageStore.page_of(tile.coord.x, tile.coord.y).y)] = true
	for pk in pages:
		var lv := key_level(pk)
		var page := Vector2i(key_x(pk), key_z(pk))
		var size := FileAccess.get_size(store.page_path(lv, page)) if FileAccess.file_exists(store.page_path(lv, page)) else 0
		if size > 0 and store.garbage_bytes(lv, page) > size * compact_ratio:
			store.compact(lv, page)
	return OK


# ---------------- запросы ----------------

## Высота в точке мира, м: самый подробный уровень из [finest, coarsest], где есть тайл в кэше (load — догружать
## синхронно) и отсчёты не пустые. NaN — данных нет.
func height_at(x: float, z: float, finest := 0, coarsest := -1, load := false) -> float:
	if coarsest < 0:
		coarsest = levels - 1
	for lv in range(finest, coarsest + 1):
		var c := tile_coord(lv, x, z)
		var t: TerraTile = get_tile(lv, c.x, c.y) if load else cached(lv, c.x, c.y)
		if t == null or not t.has_data:
			continue
		var sp := spacing_at(lv)
		var u := (x - float(c.x) * tile_size(lv)) / sp
		var v := (z - float(c.y) * tile_size(lv)) / sp
		var h := t.sample(u, v)
		if not is_nan(h):
			return h
	return NAN


## Уровень, с которого height_at взял бы высоту (−1 — нигде).
func finest_level_at(x: float, z: float, finest := 0, coarsest := -1) -> int:
	if coarsest < 0:
		coarsest = levels - 1
	for lv in range(finest, coarsest + 1):
		var c := tile_coord(lv, x, z)
		var t := cached(lv, c.x, c.y)
		if t != null and t.has_data:
			var sp := spacing_at(lv)
			if not is_nan(t.sample((x - float(c.x) * tile_size(lv)) / sp, (z - float(c.y) * tile_size(lv)) / sp)):
				return lv
	return -1


# ---------------- пирамида ----------------

## Пересчитать грубые уровни над тайлами уровня from_level (coords — Array[Vector2i]; пусто — все тайлы уровня
## на диске и изменённые в кэше). Родитель = децимация детей; где детей нет или там NaN — остаётся прежнее
## значение родителя (грубый импорт DEM под подробным участком сохраняется). to_level — включительно (−1 — до верха).
## Возвращает число пересчитанных тайлов. Изменённые родители — dirty (сохранить save()).
func build_pyramid(from_level := 0, coords: Array = [], to_level := -1, heights := true) -> int:
	if to_level < 0:
		to_level = levels - 1
	var cur: Dictionary = {}
	if coords.is_empty():
		if store != null:
			for c in store.list_tiles(from_level):
				cur[c] = true
		for t in _tiles.values():
			if t.level == from_level and (t.dirty or t.has_data):
				cur[t.coord] = true
	else:
		for c in coords:
			cur[c] = true
	var count := 0
	for lv in range(from_level, to_level):
		var parents := {}
		for c in cur:
			parents[Vector2i(floori(c.x / 2.0), floori(c.y / 2.0))] = true
		for p in parents:
			if _rebuild_parent(lv + 1, p, heights):
				count += 1
		cur = parents
	return count


func _child(level: int, x: int, z: int) -> TerraTile:
	var t := cached(level, x, z)
	if t != null:
		return t
	if store != null and store.has_tile(level, x, z):
		return load_tile(level, x, z)
	return null


func _rebuild_parent(level: int, p: Vector2i, heights := true) -> bool:
	var kids: Array = []
	var any := false
	var has_control := false
	var has_tint := false
	for j in 2:
		for i in 2:
			var t := _child(level - 1, p.x * 2 + i, p.y * 2 + j)
			if t != null and t.generated and not t.dirty:
				t = null     # генератор и так даёт грубый уровень сам
			kids.append(t)
			if t != null:
				any = true
				has_control = has_control or not t.control.is_empty()
				has_tint = has_tint or not t.tint.is_empty()
	if not any:
		return false
	var hs := []
	for t in kids:
		hs.append(t.heights if t != null else null)
	var parent := cached(level, p.x, p.y)
	if parent == null and store != null and store.has_tile(level, p.x, p.y):
		parent = load_tile(level, p.x, p.y)
	if parent == null:
		# генератор: родитель — от генератора (там, где детей нет, остаётся его рельеф)
		parent = generate_tile(level, p.x, p.y) if generator != null else null
		if parent == null:
			parent = TerraTile.create(level, p, n)
	if heights:
		parent.heights = TerraNative.downsample_merge(hs, n, parent.heights)
	if has_control or not parent.control.is_empty():
		# ребёнок без control — «авто» (а не 0 = первая поверхность); нет ребёнка — прежний control родителя
		var cs := []
		var auto := _auto_control()
		for idx in 4:
			var t: TerraTile = kids[idx]
			if t != null:
				cs.append(t.control if not t.control.is_empty() else auto)
			else:
				cs.append(null)
		var prev := parent.control if parent.control.size() == n * n else auto
		parent.control = TerraNative.downsample_merge_u32(cs, n, prev)
	var has_sed := not parent.sediment.is_empty()
	for t in kids:
		if t != null and not (t as TerraTile).sediment.is_empty():
			has_sed = true
	if has_sed:
		# наносы: ребёнок без слоя — 0; нет ребёнка — прежнее значение родителя
		var ss := []
		var zero := PackedFloat32Array()
		zero.resize(n * n)
		zero.fill(0.0)
		for t in kids:
			ss.append(null if t == null else (t.sediment if (t as TerraTile).sediment.size() == n * n else zero))
		parent.sediment = TerraNative.downsample_merge(ss, n, parent.sediment if parent.sediment.size() == n * n else zero)
	var has_hint := not parent.hints.is_empty()
	for t in kids:
		if t != null and not (t as TerraTile).hints.is_empty():
			has_hint = true
	if has_hint:
		# подсказки кисти: ребёнок без слоя — нейтрально; нет ребёнка — прежнее значение родителя
		var neutral := PackedInt32Array()
		neutral.resize(n * n)
		neutral.fill(TerraTile.HINT_NEUTRAL)
		var hs4 := []
		for t in kids:
			hs4.append(null if t == null else ((t as TerraTile).hints.to_int32_array() if (t as TerraTile).hints.size() == n * n * 4 else neutral))
		var prev := parent.hints.to_int32_array() if parent.hints.size() == n * n * 4 else neutral
		parent.hints = TerraNative.downsample_merge_u32(hs4, n, prev).to_byte_array()
	if has_tint:
		var ts := []
		for t in kids:
			ts.append(t.tint.to_int32_array() if t != null and not t.tint.is_empty() else null)
		parent.tint = TerraNative.downsample_u32(ts, n).to_byte_array()
	mark_dirty(parent, heights)
	return true


# ---------------- правка (TS3) ----------------

var _auto_ctl := PackedInt32Array()


func _auto_control() -> PackedInt32Array:
	if _auto_ctl.size() != n * n:
		_auto_ctl.resize(n * n)
		_auto_ctl.fill(TerraControl.DEFAULT)
	return _auto_ctl


## TS4: наносы / размыв эрозии в точке мира (м; билинейно, самый подробный уровень от finest, где есть слой);
## нет — 0.
func sediment_at(x: float, z: float, finest := 0) -> float:
	for lv in range(finest, levels):
		var c := tile_coord(lv, x, z)
		var t := cached(lv, c.x, c.y)
		if t == null or t.sediment.size() != n * n:
			continue
		var sp := spacing_at(lv)
		var u := clampf((x - float(c.x) * tile_size(lv)) / sp, 0.0, n - 1.0)
		var v := clampf((z - float(c.y) * tile_size(lv)) / sp, 0.0, n - 1.0)
		var i := mini(int(u), n - 2)
		var j := mini(int(v), n - 2)
		var fu := u - i
		var fv := v - j
		var k := j * n + i
		var s := t.sediment
		return lerpf(lerpf(s[k], s[k + 1], fu), lerpf(s[k + n], s[k + n + 1], fu), fv)
	return 0.0


## TS6b: слово подсказок кисти в точке (ближайший отсчёт самого подробного уровня со слоем); нет — нейтрально.
func hint_at(x: float, z: float, finest := 0) -> int:
	for lv in range(finest, levels):
		var c := tile_coord(lv, x, z)
		var t := cached(lv, c.x, c.y)
		if t == null or t.hints.size() != n * n * 4:
			continue
		var sp := spacing_at(lv)
		var i := clampi(roundi((x - float(c.x) * tile_size(lv)) / sp), 0, n - 1)
		var j := clampi(roundi((z - float(c.y) * tile_size(lv)) / sp), 0, n - 1)
		return t.hints.decode_u32((j * n + i) * 4)
	return TerraTile.HINT_NEUTRAL


## TS6: слово control map в точке мира (ближайший отсчёт самого подробного уровня, где есть control); нет —
## TerraControl.DEFAULT («авто»).
func control_at(x: float, z: float, finest := 0) -> int:
	for lv in range(finest, levels):
		var c := tile_coord(lv, x, z)
		var t := cached(lv, c.x, c.y)
		if t == null or t.control.size() != n * n:
			continue
		var sp := spacing_at(lv)
		var i := clampi(roundi((x - float(c.x) * tile_size(lv)) / sp), 0, n - 1)
		var j := clampi(roundi((z - float(c.y) * tile_size(lv)) / sp), 0, n - 1)
		return t.control[j * n + i]
	return TerraControl.DEFAULT


## Тайл для правки: из кэша / с диска / от генератора; нет — из самого подробного предка с данными (билинейно,
## мир только с DEM тоже можно править на уровне 0), иначе пустой (NaN). Кладётся в кэш.
func editable_tile(level: int, x: int, z: int) -> TerraTile:
	var t := get_tile(level, x, z)
	if t != null:
		return t
	for lv in range(level + 1, levels):
		var sh := lv - level
		var a := get_tile(lv, x >> sh, z >> sh)
		if a == null or not a.has_data:
			continue
		t = TerraTile.create(level, Vector2i(x, z), n)
		var f := float(1 << sh)
		var bx := float((x - ((x >> sh) << sh)) * (n - 1)) / f
		var bz := float((z - ((z >> sh) << sh)) * (n - 1)) / f
		var hs := t.heights
		for j in n:
			for i in n:
				hs[j * n + i] = a.sample(bx + i / f, bz + j / f)
		t.heights = hs
		t.update_bounds()
		_tiles[t.key()] = t
		return t
	t = TerraTile.create(level, Vector2i(x, z), n)
	_tiles[t.key()] = t
	return t


## Пересчитать предков изменённых тайлов уровня `level` (coords — Array[Vector2i]) до верха. Быстро (C++).
func update_parents(level: int, coords: Array, heights := true) -> int:
	if level >= levels - 1 or coords.is_empty():
		return 0
	return build_pyramid(level, coords, -1, heights)


static func _drop(s: float, r: float) -> float:
	if r <= 0.0:
		return 0.0
	var th := minf(s / r, PI)
	return 2.0 * r * sin(th * 0.5) * sin(th * 0.5)


## Луч из точки мира (ox, oy, oz) по направлению dir (единичный) — пересечение с рельефом по кэшу тайлов.
## Возвращает PackedFloat64Array [x, y, z] или пустой. Шаг — по запасу высоты (рельеф не круче ~60°), затем
## деление пополам. curv_radius > 0 — с кривизной планеты, как её рисует шейдер: на горизонтальном
## расстоянии s от начала луча (камеры) поверхность ниже на 2R·sin²(s/2R); точка попадания — в плоских координатах.
func raycast(ox: float, oy: float, oz: float, dir: Vector3, max_dist := 100000.0, curv_radius := 0.0) -> PackedFloat64Array:
	var t := 0.0
	var prev_t := 0.0
	var prev_above := true
	var steps := 0
	var hd := Vector2(dir.x, dir.z).length()
	while t < max_dist and steps < 2000:
		steps += 1
		var x := ox + dir.x * t
		var y := oy + dir.y * t
		var z := oz + dir.z * t
		var h := height_at(x, z)
		if is_nan(h):
			prev_above = true
			prev_t = t
			t += maxf(spacing, t * 0.01)
			continue
		var above := y - h + _drop(hd * t, curv_radius)
		if above < 0.0:
			if not prev_above:
				return PackedFloat64Array()
			# деление пополам между prev_t и t
			var a := prev_t
			var b := t
			for k in 30:
				var mid := (a + b) * 0.5
				var hm := height_at(ox + dir.x * mid, oz + dir.z * mid)
				if is_nan(hm) or oy + dir.y * mid - hm + _drop(hd * mid, curv_radius) > 0.0:
					a = mid
				else:
					b = mid
			var tt := (a + b) * 0.5
			var hx := ox + dir.x * tt
			var hz := oz + dir.z * tt
			return PackedFloat64Array([hx, height_at(hx, hz), hz])
		prev_above = true
		prev_t = t
		t += clampf(above * 0.5, spacing * 0.5, maxf(spacing, t * 0.02) * 20.0)
	return PackedFloat64Array()
