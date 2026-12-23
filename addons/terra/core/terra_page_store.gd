@tool
class_name TerraPageStore
extends RefCounted
## TS1: хранение тайлов мира страницами — 16×16 тайлов одного уровня в одном файле, чтобы мир в сотни км
## не превращался в сотни тысяч файлов. Разреженно: нет страницы — нет и тайлов.
##
## Файл <dir>/L<уровень>/p_<px>_<pz>.tpk:
##   заголовок 32 байта: "TPK1" | u32 версия | i32 уровень | i32 px | i32 pz | u32 PAGE | u64 мусор (байт, смещение 24);
##   индекс PAGE² записей по 16 байт: u64 смещение | u32 размер | u32 сумма (первые 4 байта MD5 блоба);
##   далее блобы TerraTile (новая версия тайла дописывается в конец, запись индекса заменяется;
##   старый блоб становится мусором — compact() переписывает страницу без него).
## Потоки: индексы страниц кэшируются под мьютексом; чтение открывает свой FileAccess (можно из рабочих потоков),
## запись — с главного потока (или одного потока сохранения) под тем же мьютексом.

const PAGE := 16
const MAGIC := "TPK1"
const VERSION := 1
const HEAD := 32
const ENTRY := 16
const INDEX_BYTES := PAGE * PAGE * ENTRY

var dir := ""
var _mutex := Mutex.new()
## ключ страницы → PackedInt64Array [смещение, размер, сумма] × PAGE², или null — страницы нет на диске
var _index := {}
var _garbage := {}           ## ключ страницы → байт мусора


func _init(p_dir: String) -> void:
	dir = p_dir


static func page_of(x: int, z: int) -> Vector2i:
	return Vector2i(floori(float(x) / PAGE), floori(float(z) / PAGE))


func page_path(level: int, page: Vector2i) -> String:
	return dir.path_join("L%d" % level).path_join("p_%d_%d.tpk" % [page.x, page.y])


static func _page_key(level: int, page: Vector2i) -> int:
	return TerraWorld.make_key(level, page.x, page.y)


## Индекс страницы (из кэша или с диска); null — страницы нет. Вызывать под _mutex.
func _load_index(level: int, page: Vector2i) -> Variant:
	var pk := _page_key(level, page)
	if _index.has(pk):
		return _index[pk]
	var path := page_path(level, page)
	var idx = null
	if FileAccess.file_exists(path):
		var f := FileAccess.open(path, FileAccess.READ)
		if f != null and f.get_length() >= HEAD + INDEX_BYTES and f.get_buffer(4).get_string_from_ascii() == MAGIC:
			f.seek(24)
			_garbage[pk] = f.get_64()
			f.seek(HEAD)
			var raw := f.get_buffer(INDEX_BYTES)
			idx = PackedInt64Array()
			idx.resize(PAGE * PAGE * 3)
			for e in PAGE * PAGE:
				idx[e * 3] = raw.decode_s64(e * ENTRY)
				idx[e * 3 + 1] = raw.decode_u32(e * ENTRY + 8)
				idx[e * 3 + 2] = raw.decode_u32(e * ENTRY + 12)
		else:
			push_error("TerraPageStore: damaged page " + path)
	_index[pk] = idx
	return idx


func _entry(x: int, z: int) -> int:
	return (posmod(z, PAGE) * PAGE + posmod(x, PAGE))


func has_tile(level: int, x: int, z: int) -> bool:
	_mutex.lock()
	var idx = _load_index(level, page_of(x, z))
	var ok: bool = idx != null and (idx as PackedInt64Array)[_entry(x, z) * 3 + 1] > 0
	_mutex.unlock()
	return ok


## Есть ли на диске хоть одна страница уровня рядом (для быстрых проверок разреженности).
func has_page(level: int, page: Vector2i) -> bool:
	_mutex.lock()
	var ok: bool = _load_index(level, page) != null
	_mutex.unlock()
	return ok


## Блоб тайла или пустой массив (нет / повреждён). Потокобезопасно.
func read_blob(level: int, x: int, z: int) -> PackedByteArray:
	_mutex.lock()
	var idx = _load_index(level, page_of(x, z))
	var off := 0
	var size := 0
	var sum := 0
	if idx != null:
		var e := _entry(x, z) * 3
		off = idx[e]
		size = idx[e + 1]
		sum = idx[e + 2]
	_mutex.unlock()
	if size <= 0:
		return PackedByteArray()
	var f := FileAccess.open(page_path(level, page_of(x, z)), FileAccess.READ)
	if f == null:
		return PackedByteArray()
	f.seek(off)
	var blob := f.get_buffer(size)
	if blob.size() != size or _sum(blob) != sum:
		push_error("TerraPageStore: tile L%d (%d, %d) checksum mismatch" % [level, x, z])
		return PackedByteArray()
	return blob


func write_blob(level: int, x: int, z: int, blob: PackedByteArray) -> Error:
	var page := page_of(x, z)
	var path := page_path(level, page)
	_mutex.lock()
	var idx = _load_index(level, page)
	var f: FileAccess
	if idx == null:
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		f = FileAccess.open(path, FileAccess.WRITE)
		if f == null:
			_mutex.unlock()
			return FileAccess.get_open_error()
		_write_header(f, level, page, 0)
		var zero := PackedByteArray()
		zero.resize(INDEX_BYTES)
		zero.fill(0)
		f.store_buffer(zero)
		idx = PackedInt64Array()
		idx.resize(PAGE * PAGE * 3)
		idx.fill(0)
		_garbage[_page_key(level, page)] = 0
	else:
		f = FileAccess.open(path, FileAccess.READ_WRITE)
		if f == null:
			_mutex.unlock()
			return FileAccess.get_open_error()
	var e := _entry(x, z)
	var pk := _page_key(level, page)
	if idx[e * 3 + 1] > 0:
		_garbage[pk] = int(_garbage.get(pk, 0)) + idx[e * 3 + 1]
	f.seek_end()
	var off := f.get_position()
	f.store_buffer(blob)
	var sum := _sum(blob)
	f.seek(HEAD + e * ENTRY)
	f.store_64(off)
	f.store_32(blob.size())
	f.store_32(sum)
	f.seek(24)
	f.store_64(int(_garbage[pk]))
	f.close()
	idx[e * 3] = off
	idx[e * 3 + 1] = blob.size()
	idx[e * 3 + 2] = sum
	_index[pk] = idx
	_mutex.unlock()
	return OK


func remove_tile(level: int, x: int, z: int) -> void:
	var page := page_of(x, z)
	_mutex.lock()
	var idx = _load_index(level, page)
	if idx != null and idx[_entry(x, z) * 3 + 1] > 0:
		var e := _entry(x, z)
		var pk := _page_key(level, page)
		_garbage[pk] = int(_garbage.get(pk, 0)) + idx[e * 3 + 1]
		var f := FileAccess.open(page_path(level, page), FileAccess.READ_WRITE)
		if f != null:
			f.seek(HEAD + e * ENTRY)
			f.store_64(0)
			f.store_32(0)
			f.store_32(0)
			f.seek(24)
			f.store_64(int(_garbage[pk]))
		idx[e * 3] = 0
		idx[e * 3 + 1] = 0
		idx[e * 3 + 2] = 0
	_mutex.unlock()


func _write_header(f: FileAccess, level: int, page: Vector2i, garbage: int) -> void:
	f.store_buffer(MAGIC.to_ascii_buffer())
	f.store_32(VERSION)
	f.store_32(level)
	f.store_32(page.x)
	f.store_32(page.y)
	f.store_32(PAGE)
	f.store_64(garbage)


static func _sum(b: PackedByteArray) -> int:
	# первые 4 байта MD5 (нативно, быстро) — проверка целостности, не криптография
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	ctx.update(b)
	return ctx.finish().decode_u32(0)


func garbage_bytes(level: int, page: Vector2i) -> int:
	_mutex.lock()
	_load_index(level, page)
	var g := int(_garbage.get(_page_key(level, page), 0))
	_mutex.unlock()
	return g


## Переписать страницу без мусора. Пустая страница удаляется.
func compact(level: int, page: Vector2i) -> Error:
	_mutex.lock()
	var idx = _load_index(level, page)
	if idx == null:
		_mutex.unlock()
		return OK
	var path := page_path(level, page)
	var src := FileAccess.open(path, FileAccess.READ)
	if src == null:
		_mutex.unlock()
		return FileAccess.get_open_error()
	var blobs := {}
	for e in PAGE * PAGE:
		if idx[e * 3 + 1] > 0:
			src.seek(idx[e * 3])
			blobs[e] = src.get_buffer(idx[e * 3 + 1])
	src.close()
	var pk := _page_key(level, page)
	if blobs.is_empty():
		DirAccess.remove_absolute(path)
		_index[pk] = null
		_garbage[pk] = 0
		_mutex.unlock()
		return OK
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		_mutex.unlock()
		return FileAccess.get_open_error()
	_write_header(f, level, page, 0)
	var new_idx := PackedInt64Array()
	new_idx.resize(PAGE * PAGE * 3)
	new_idx.fill(0)
	var off := HEAD + INDEX_BYTES
	for e in blobs:
		new_idx[e * 3] = off
		new_idx[e * 3 + 1] = blobs[e].size()
		new_idx[e * 3 + 2] = idx[e * 3 + 2]
		off += blobs[e].size()
	for e in PAGE * PAGE:
		f.store_64(new_idx[e * 3])
		f.store_32(new_idx[e * 3 + 1])
		f.store_32(new_idx[e * 3 + 2])
	for e in blobs:
		f.store_buffer(blobs[e])
	f.close()
	DirAccess.remove_absolute(path)
	var err := DirAccess.rename_absolute(tmp, path)
	_index[pk] = new_idx
	_garbage[pk] = 0
	_mutex.unlock()
	return err


## Все тайлы уровня на диске: массив Vector2i (обходит страницы в папке уровня).
func list_tiles(level: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var da := DirAccess.open(dir.path_join("L%d" % level))
	if da == null:
		return out
	for fname in da.get_files():
		if not fname.begins_with("p_") or not fname.ends_with(".tpk"):
			continue
		var parts := fname.trim_prefix("p_").trim_suffix(".tpk").split("_")
		if parts.size() != 2:
			continue
		var page := Vector2i(int(parts[0]), int(parts[1]))
		_mutex.lock()
		var idx = _load_index(level, page)
		_mutex.unlock()
		if idx == null:
			continue
		for e in PAGE * PAGE:
			if idx[e * 3 + 1] > 0:
				out.append(Vector2i(page.x * PAGE + e % PAGE, page.y * PAGE + e / PAGE))
	return out


## Сбросить кэш индексов (после внешних изменений файлов).
func clear_cache() -> void:
	_mutex.lock()
	_index.clear()
	_garbage.clear()
	_mutex.unlock()
