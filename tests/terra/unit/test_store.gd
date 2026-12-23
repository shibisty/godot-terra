extends "res://tests/terra/framework/test_case.gd"
## TS1: страницы тайлов (TerraPageStore) и блоб тайла (TerraTile): запись/чтение, отрицательные координаты,
## перезапись → мусор → compact, удаление, повреждение, новый экземпляр хранилища видит то же.

const N := 257


func _tile(level: int, c: Vector2i, seed: int) -> TerraTile:
	var t := TerraTile.create(level, c, N, 0.0)
	var g := TerraGenerator.from_dict({"seed": seed})
	t.heights = g.heights(c.x * (N - 1), c.y * (N - 1), N, 1.0)
	t.update_bounds()
	return t


func test_blob_roundtrip() -> void:
	var t := _tile(0, Vector2i(3, -2), 1)
	t.control = PackedInt32Array()
	t.control.resize(N * N)
	for i in N * N:
		t.control[i] = i * 7919
	t.tint = PackedByteArray()
	t.tint.resize(N * N * 4)
	t.tint.fill(77)
	var b := t.to_blob(0.001)
	var u := TerraTile.from_blob(b, 0, Vector2i(3, -2))
	if not assert_not_null(u):
		return
	assert_eq(u.n, N)
	assert_near(u.hmin, t.hmin, 1e-3)
	assert_true(u.control == t.control, "control map")
	assert_true(u.tint == t.tint, "tint")
	assert_near(u.sample(10.5, 20.25), t.sample(10.5, 20.25), 1e-3)
	assert_null(TerraTile.from_blob(b.slice(0, 40), 0, Vector2i.ZERO), "truncated blob - null")


func test_pages() -> void:
	var dir := tmp_path("store_pages")
	var s := TerraPageStore.new(dir)
	var coords := [Vector2i(0, 0), Vector2i(15, 15), Vector2i(16, 0), Vector2i(-1, -1), Vector2i(-17, 5)]
	for c in coords:
		assert_eq(s.write_blob(2, c.x, c.y, _tile(2, c, c.x * 31 + c.y).to_blob(0.001)), OK)
	for c in coords:
		assert_true(s.has_tile(2, c.x, c.y), "has %s" % c)
	assert_false(s.has_tile(2, 1, 0))
	assert_false(s.has_tile(3, 0, 0))
	assert_eq(TerraPageStore.page_of(-1, -1), Vector2i(-1, -1))
	assert_eq(TerraPageStore.page_of(-17, 5), Vector2i(-2, 0))
	# новый экземпляр — то же с диска
	var s2 := TerraPageStore.new(dir)
	var listed := s2.list_tiles(2)
	assert_eq(listed.size(), coords.size())
	for c in coords:
		assert_has(listed, c)
		var t := TerraTile.from_blob(s2.read_blob(2, c.x, c.y), 2, c)
		assert_not_null(t)
		assert_near(t.heights[1000], _tile(2, c, c.x * 31 + c.y).heights[1000], 1e-3)


func test_overwrite_compact_remove() -> void:
	var dir := tmp_path("store_compact")
	var s := TerraPageStore.new(dir)
	var c := Vector2i(4, 5)
	var b1 := _tile(0, c, 1).to_blob(0.001)
	var b2 := _tile(0, c, 2).to_blob(0.001)
	s.write_blob(0, c.x, c.y, b1)
	s.write_blob(0, 1, 1, b1)
	s.write_blob(0, c.x, c.y, b2)
	var page := TerraPageStore.page_of(c.x, c.y)
	assert_eq(s.garbage_bytes(0, page), b1.size(), "old version is garbage")
	var size0 := FileAccess.get_size(s.page_path(0, page))
	assert_eq(s.compact(0, page), OK)
	assert_eq(s.garbage_bytes(0, page), 0)
	assert_lt(FileAccess.get_size(s.page_path(0, page)), size0, "file shrank")
	assert_true(s.read_blob(0, c.x, c.y) == b2, "latest version survives compact")
	s.remove_tile(0, c.x, c.y)
	assert_false(s.has_tile(0, c.x, c.y))
	assert_true(TerraPageStore.new(dir).read_blob(0, 1, 1) == b1)
	s.remove_tile(0, 1, 1)
	s.compact(0, page)
	assert_false(FileAccess.file_exists(s.page_path(0, page)), "empty page deleted")


func test_damaged_blob() -> void:
	var dir := tmp_path("store_damaged")
	var s := TerraPageStore.new(dir)
	var b := _tile(0, Vector2i.ZERO, 1).to_blob(0.001)
	s.write_blob(0, 0, 0, b)
	# испортить байт в середине блоба
	var f := FileAccess.open(s.page_path(0, Vector2i.ZERO), FileAccess.READ_WRITE)
	var pos := TerraPageStore.HEAD + TerraPageStore.INDEX_BYTES + b.size() / 2
	f.seek(pos)
	var v := f.get_8()
	f.seek(pos)
	f.store_8(v ^ 0xFF)
	f.close()
	allow_errors("checksum mismatch")
	var s2 := TerraPageStore.new(dir)
	assert_eq(s2.read_blob(0, 0, 0).size(), 0, "damaged blob rejected")
