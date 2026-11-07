@tool
class_name TerraCodec
extends RefCounted
## TS1: кодек тайлов высот и пирамида на GDScript — запасной путь, если нет библиотеки terracore
## (native/terracore/src/tile_codec.*). Формат и результаты побитово те же (tests/unit/test_codec.gd).
##
## Тайл — n×n отсчётов (n = 2^k + 1), соседние тайлы делят край; пустота — NaN.
## Высоты: квантование round(h / quantum) (±QMAX), предсказание left + up − upleft, остатки int32 по
## байтовым плоскостям: [u8 флаги: бит0 — маска пустот][маска n*n бит][4·n·n байт]. zstd — снаружи.

const QMAX := 1 << 28


static func encode_heights(h: PackedFloat32Array, n: int, quantum: float) -> PackedByteArray:
	var count := n * n
	var q := PackedInt32Array()
	q.resize(count)
	var has_void := false
	for i in count:
		var v: float = h[i]
		if is_nan(v):
			has_void = true
			q[i] = 0
		else:
			q[i] = clampi(int(round(v / quantum)), -QMAX, QMAX)
	var mask_bytes := (count + 7) / 8 if has_void else 0
	var out := PackedByteArray()
	out.resize(1 + mask_bytes + count * 4)
	out.fill(0)
	out[0] = 1 if has_void else 0
	if has_void:
		for i in count:
			if is_nan(h[i]):
				out[1 + (i >> 3)] |= 1 << (i & 7)
	var p0 := 1 + mask_bytes
	for y in n:
		var row := y * n
		for x in n:
			var i := row + x
			var pred := 0
			if x > 0:
				pred += q[i - 1]
			if y > 0:
				pred += q[i - n]
				if x > 0:
					pred -= q[i - n - 1]
			var r := (q[i] - pred) & 0xFFFFFFFF
			out[p0 + i] = r & 0xFF
			out[p0 + count + i] = (r >> 8) & 0xFF
			out[p0 + 2 * count + i] = (r >> 16) & 0xFF
			out[p0 + 3 * count + i] = (r >> 24) & 0xFF
	return out


## Пустой массив — данные повреждены (размер не сходится).
static func decode_heights(data: PackedByteArray, n: int, quantum: float) -> PackedFloat32Array:
	var count := n * n
	var out := PackedFloat32Array()
	if data.size() < 1:
		return out
	var has_void := (data[0] & 1) != 0
	var mask_bytes := (count + 7) / 8 if has_void else 0
	if data.size() != 1 + mask_bytes + count * 4:
		return out
	var p0 := 1 + mask_bytes
	var q := PackedInt32Array()
	q.resize(count)
	for y in n:
		var row := y * n
		for x in n:
			var i := row + x
			var r: int = data[p0 + i] | (data[p0 + count + i] << 8) | (data[p0 + 2 * count + i] << 16) \
					| (data[p0 + 3 * count + i] << 24)
			if r >= 0x80000000:
				r -= 0x100000000
			var pred := 0
			if x > 0:
				pred += q[i - 1]
			if y > 0:
				pred += q[i - n]
				if x > 0:
					pred -= q[i - n - 1]
			q[i] = r + pred
	out.resize(count)
	for i in count:
		if has_void and (data[1 + (i >> 3)] & (1 << (i & 7))) != 0:
			out[i] = NAN
		else:
			out[i] = float(q[i]) * quantum
	return out


## Родитель из 4 детей: children[j*2 + i] (i по x, j по z), пустой массив — нет ребёнка (там NaN).
## Децимация через отсчёт: отсчёты родителя совпадают с отсчётами детей — уровни стыкуются без трещин.
static func downsample_heights(children: Array, n: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n * n)
	out.fill(NAN)
	_downsample(children, n, out)
	return out


static func downsample_u32(children: Array, n: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(n * n)
	out.fill(0)
	_downsample(children, n, out)
	return out


static func _downsample(children: Array, n: int, out) -> void:
	var half := (n - 1) / 2
	var count := n * n
	# обход в обратном порядке детей: тот, кто раньше в порядке (0,0),(1,0),(0,1),(1,1), пишет последним — как
	# «первый найденный» в C++
	for k in [3, 2, 1, 0]:
		var c = children[k]
		if c == null or c.size() != count:
			continue
		var ci: int = k % 2
		var cj: int = k / 2
		for ly in half + 1:
			var py := cj * half + ly
			var src_row := (ly * 2) * n
			var dst_row := py * n
			for lx in half + 1:
				out[dst_row + ci * half + lx] = c[src_row + lx * 2]


## Vector3(min, max, 1 — есть данные / 0 — тайл пустой).
static func min_max(h: PackedFloat32Array) -> Vector3:
	var mn := INF
	var mx := -INF
	var any := false
	for v in h:
		if is_nan(v):
			continue
		any = true
		mn = minf(mn, v)
		mx = maxf(mx, v)
	if not any:
		return Vector3.ZERO
	return Vector3(mn, mx, 1.0)
