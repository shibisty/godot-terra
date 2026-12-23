@tool
class_name TerraTile
extends RefCounted
## TS1: тайл мира — квадрат (n−1)×(n−1) ячеек уровня `level` с координатами `coord` (по x и z).
## Отсчёты n×n, край общий с соседом. Мировая позиция отсчёта (i, j):
##   x = (coord.x·(n−1) + i)·spacing(level),  z = (coord.y·(n−1) + j)·spacing(level).
## Данные:
##   heights — высоты, м (float32, NaN — нет данных);
##   control — control map (32 бита на отсчёт, формат — TS6; пусто — нет);
##   tint    — тон RGBA8 (4 байта на отсчёт; пусто — нет);
##   hints   — TS6b: подсказки правилам от кисти, RGBA8 (R влажность, G каменистость — 128 нейтрально; B зона + 1,
##             A сила; пусто — нет);
##   sediment — TS4: наносы / размыв эрозии, м (+ осело, − смыто; float32, кодек высот; пусто — нет).
## Блоб на диске (TerraPageStore): "TT1" u8 версия | u8 флаги | u16 n | f32 hmin | f32 hmax | f64 quantum |
##   для каждого слоя из флагов: u32 сжато | u32 исходно | zstd(байты). Высоты — кодек TerraCodec/terracore.

const MAGIC := "TT1"
const VERSION := 1
const F_HEIGHTS := 1
const F_CONTROL := 2
const F_TINT := 4
const F_SED := 8
const F_HINT := 16
const HINT_NEUTRAL := 0x00008080
const HEADER := 3 + 1 + 1 + 2 + 4 + 4 + 8

var level := 0
var coord := Vector2i.ZERO
var n := 257
var heights := PackedFloat32Array()
var control := PackedInt32Array()
var tint := PackedByteArray()
var sediment := PackedFloat32Array()
var hints := PackedByteArray()
var hmin := 0.0
var hmax := 0.0
var has_data := false       ## есть хоть один не-NaN отсчёт
var dirty := false          ## изменён в памяти, не сохранён
var generated := false      ## получен генератором, а не с диска (не сохраняется, пока не изменят)


static func create(p_level: int, p_coord: Vector2i, p_n: int, fill := NAN) -> TerraTile:
	var t := TerraTile.new()
	t.level = p_level
	t.coord = p_coord
	t.n = p_n
	t.heights.resize(p_n * p_n)
	t.heights.fill(fill)
	t.update_bounds()
	return t


func update_bounds() -> void:
	var mm := TerraNative.min_max(heights)
	hmin = mm.x
	hmax = mm.y
	has_data = mm.z > 0.5


func key() -> int:
	return TerraWorld.make_key(level, coord.x, coord.y)


## Высота по дробным координатам отсчёта (0..n−1), билинейно; NaN, если рядом пустота.
func sample(u: float, v: float) -> float:
	var m := n - 1
	u = clampf(u, 0.0, m)
	v = clampf(v, 0.0, m)
	var i := mini(int(u), m - 1)
	var j := mini(int(v), m - 1)
	var fu := u - i
	var fv := v - j
	var k := j * n + i
	var h00 := heights[k]
	var h10 := heights[k + 1]
	var h01 := heights[k + n]
	var h11 := heights[k + n + 1]
	return lerpf(lerpf(h00, h10, fu), lerpf(h01, h11, fu), fv)


func memory_bytes() -> int:
	return heights.size() * 4 + control.size() * 4 + tint.size() + sediment.size() * 4 + hints.size()


# ---------------- блоб ----------------

func to_blob(quantum: float) -> PackedByteArray:
	var flags := F_HEIGHTS
	if not control.is_empty():
		flags |= F_CONTROL
	if not tint.is_empty():
		flags |= F_TINT
	if sediment.size() == n * n:
		flags |= F_SED
	if hints.size() == n * n * 4:
		flags |= F_HINT
	var head := StreamPeerBuffer.new()
	head.big_endian = false
	head.put_data(MAGIC.to_ascii_buffer())
	head.put_u8(VERSION)
	head.put_u8(flags)
	head.put_u16(n)
	head.put_float(hmin)
	head.put_float(hmax)
	head.put_double(quantum)
	_put_layer(head, TerraNative.encode_heights(heights, n, quantum))
	if flags & F_CONTROL:
		_put_layer(head, control.to_byte_array())
	if flags & F_TINT:
		_put_layer(head, tint)
	if flags & F_SED:
		_put_layer(head, TerraNative.encode_heights(sediment, n, quantum))
	if flags & F_HINT:
		_put_layer(head, hints)
	return head.data_array


static func _put_layer(sp: StreamPeerBuffer, raw: PackedByteArray) -> void:
	var z := raw.compress(FileAccess.COMPRESSION_ZSTD)
	sp.put_u32(z.size())
	sp.put_u32(raw.size())
	sp.put_data(z)


## null — блоб повреждён.
static func from_blob(blob: PackedByteArray, p_level: int, p_coord: Vector2i) -> TerraTile:
	if blob.size() < HEADER or blob.slice(0, 3).get_string_from_ascii() != MAGIC:
		return null
	var sp := StreamPeerBuffer.new()
	sp.big_endian = false
	sp.data_array = blob
	sp.seek(3)
	var ver := sp.get_u8()
	if ver != VERSION:
		return null
	var flags := sp.get_u8()
	var t := TerraTile.new()
	t.level = p_level
	t.coord = p_coord
	t.n = sp.get_u16()
	t.hmin = sp.get_float()
	t.hmax = sp.get_float()
	var quantum := sp.get_double()
	if t.n < 3 or quantum <= 0.0:
		return null
	var raw := _get_layer(sp)
	if raw.is_empty():
		return null
	t.heights = TerraNative.decode_heights(raw, t.n, quantum)
	if t.heights.size() != t.n * t.n:
		return null
	if flags & F_CONTROL:
		var c := _get_layer(sp)
		if c.size() != t.n * t.n * 4:
			return null
		t.control = c.to_int32_array()
	if flags & F_TINT:
		t.tint = _get_layer(sp)
		if t.tint.size() != t.n * t.n * 4:
			return null
	if flags & F_SED:
		var sr := _get_layer(sp)
		t.sediment = TerraNative.decode_heights(sr, t.n, quantum)
		if t.sediment.size() != t.n * t.n:
			return null
	if flags & F_HINT:
		t.hints = _get_layer(sp)
		if t.hints.size() != t.n * t.n * 4:
			return null
	t.has_data = not (t.hmin == 0.0 and t.hmax == 0.0) or TerraNative.min_max(t.heights).z > 0.5
	return t


static func _get_layer(sp: StreamPeerBuffer) -> PackedByteArray:
	if sp.get_available_bytes() < 8:
		return PackedByteArray()
	var zs := sp.get_u32()
	var rs := sp.get_u32()
	if sp.get_available_bytes() < zs:
		return PackedByteArray()
	var res: Array = sp.get_data(zs)
	if res[0] != OK:
		return PackedByteArray()
	var z: PackedByteArray = res[1]
	var raw := z.decompress(rs, FileAccess.COMPRESSION_ZSTD)
	return raw if raw.size() == rs else PackedByteArray()
