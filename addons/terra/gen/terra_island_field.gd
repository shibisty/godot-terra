@tool
class_name TerraIslandField
extends RefCounted
## TS4: перенос IslandField из ship-simulator (scripts/land/island_field.gd); LandModel.local_height — встроена.
## T1: остров как данные - поле высот N x N (точки через CELL м; суша > 0, дно < 0) в мировых координатах от
## origin (угол карты), вес острова w (1 внутри, к краю карты плавно -> 0: дальше - глобальная глубина Ocean.depth),
## маски биомов BN x BN (8 каналов байтами, BIOMES + запас) и метки (центр, бухта, город, маяк). Строит
## TerraIslandGen; рисует и сталкивает Island; море читает глубину через Ocean.depth_at -> depth_at.
## Высота в точке: LandModel.local_height(h_i, w, sea_depth) - та же формула, что в шейдерах (land_depth.gdshaderinc).

const N := 1025                  ## точек на сторону (1024 клетки)
const CELL := 10.0               ## м
const SIZE := (N - 1) * CELL     ## 10.24 км
const BN := 257                  ## сетка биомов (40 м), совпадает с грубой сеткой генератора
const BCELL := SIZE / (BN - 1)
const EDGE_BLEND := 900.0        ## м: полоса у края карты, где остров переходит в глобальную глубину
const BIOMES := ["beach", "desert", "steppe", "forest", "mountain", "snow", "town"]
const BIOME_CH := 8

var seed := 0
var origin := Vector2.ZERO       ## мир x, z точки (0, 0)
var heights := PackedFloat32Array()   ## h_i, N*N, строки по z
var biome := PackedByteArray()        ## BN*BN*8
var sea_depth := 4000.0               ## D для height_at / depth_at по умолчанию (Island держит = Ocean.depth)
## Метки в локальных координатах карты (м от origin): центр, радиус берега, ось бухты (единичный вектор к морю),
## центр бухты, город, маяк; высшая точка, снеговая линия, ветер (куда дует) для влажности.
var center := Vector2(SIZE * 0.5, SIZE * 0.5)
var radius := 2500.0
var bay_dir := Vector2(0, 1)
var bay_center := Vector2.ZERO
var town := Vector2.ZERO
var town_radius := 380.0
var lighthouse := Vector2.ZERO
var peak := 0.0
var snowline := 1100.0
var wind := Vector2(1, 0)
var stats := {}                  ## время стадий генерации (мс), доля суши, ...


# ---------------- координаты ----------------

func local_of(x: float, z: float) -> Vector2:
	return Vector2(x - origin.x, z - origin.y)


func world_of(l: Vector2) -> Vector2:
	return l + origin


func contains(x: float, z: float) -> bool:
	var l := local_of(x, z)
	return l.x >= 0.0 and l.y >= 0.0 and l.x <= SIZE and l.y <= SIZE


## Мировой прямоугольник карты: (x0, z0, размер).
func rect() -> Vector3:
	return Vector3(origin.x, origin.y, SIZE)


## Центр острова в мире.
func center_world() -> Vector2:
	return center + origin


## Вес острова по локальной точке: 1 внутри, к краю карты (последние EDGE_BLEND м) плавно -> 0.
static func edge_weight(l: Vector2) -> float:
	var e := minf(minf(l.x, SIZE - l.x), minf(l.y, SIZE - l.y))
	return smoothstep(0.0, EDGE_BLEND, e)


# ---------------- выборка ----------------

## Сырая высота острова h_i (билинейно), локальные координаты; вне карты - край.
func raw_at_local(l: Vector2) -> float:
	var fx := clampf(l.x / CELL, 0.0, N - 1.0)
	var fz := clampf(l.y / CELL, 0.0, N - 1.0)
	var x0 := mini(int(fx), N - 2)
	var z0 := mini(int(fz), N - 2)
	var tx := fx - x0
	var tz := fz - z0
	var i := z0 * N + x0
	var a := lerpf(heights[i], heights[i + 1], tx)
	var b := lerpf(heights[i + N], heights[i + N + 1], tx)
	return lerpf(a, b, tz)


## Высота дна/суши в мире (м, суша > 0) при глобальной глубине d (< 0 - sea_depth); вне карты - -d.
func height_at(x: float, z: float, d := -1.0) -> float:
	var dd := sea_depth if d < 0.0 else d
	var l := local_of(x, z)
	if l.x < 0.0 or l.y < 0.0 or l.x > SIZE or l.y > SIZE or heights.size() != N * N:
		return -dd
	return lerpf(-dd, maxf(raw_at_local(l), -dd), clampf(edge_weight(l), 0.0, 1.0))   # LandModel.local_height


## Глубина воды (м); на суше < 0 (минус высота над уровнем моря).
func depth_at(x: float, z: float, d := -1.0) -> float:
	return -height_at(x, z, d)


## Доли биомов в точке (BIOMES по порядку), сумма 1. Вне карты - всё «пляж» (песчаное дно).
func biome_weights_at(x: float, z: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(BIOMES.size())
	var l := local_of(x, z)
	if biome.size() != BN * BN * BIOME_CH or l.x < 0.0 or l.y < 0.0 or l.x > SIZE or l.y > SIZE:
		out[0] = 1.0
		return out
	var fx := clampf(l.x / BCELL, 0.0, BN - 1.0)
	var fz := clampf(l.y / BCELL, 0.0, BN - 1.0)
	var x0 := mini(int(fx), BN - 2)
	var z0 := mini(int(fz), BN - 2)
	var tx := fx - x0
	var tz := fz - z0
	var w00 := (1.0 - tx) * (1.0 - tz)
	var w10 := tx * (1.0 - tz)
	var w01 := (1.0 - tx) * tz
	var w11 := tx * tz
	var i00 := (z0 * BN + x0) * BIOME_CH
	var i10 := i00 + BIOME_CH
	var i01 := i00 + BN * BIOME_CH
	var i11 := i01 + BIOME_CH
	var s := 0.0
	for c in BIOMES.size():
		var v := (biome[i00 + c] * w00 + biome[i10 + c] * w10 + biome[i01 + c] * w01 + biome[i11 + c] * w11) / 255.0
		out[c] = v
		s += v
	if s <= 1e-6:
		out[2] = 1.0
		return out
	for c in BIOMES.size():
		out[c] /= s
	return out


## Окончательные высоты для коллизии (HeightMapShape3D) при глубине d: N*N, шаг step точек (1 - все).
func final_heights(d: float, step := 1) -> PackedFloat32Array:
	var n := (N - 1) / step + 1
	var out := PackedFloat32Array()
	out.resize(n * n)
	for zi in n:
		var lz := zi * step * CELL
		var ez := minf(lz, SIZE - lz)
		var row := zi * step * N
		var o := zi * n
		for xi in n:
			var lx := xi * step * CELL
			var e := minf(minf(lx, SIZE - lx), ez)
			var w := smoothstep(0.0, EDGE_BLEND, e)
			var h := heights[row + xi * step]
			out[o + xi] = lerpf(-d, maxf(h, -d), w)
	return out


## Текстура для GPU: RGF (h_i, w) N x N - море (глубина по месту), дно, суша.
func height_image() -> Image:
	var buf := PackedFloat32Array()
	buf.resize(N * N * 2)
	for zi in N:
		var lz := zi * CELL
		var ez := minf(lz, SIZE - lz)
		var row := zi * N
		for xi in N:
			var lx := xi * CELL
			var e := minf(minf(lx, SIZE - lx), ez)
			var j := (row + xi) * 2
			buf[j] = heights[row + xi]
			buf[j + 1] = smoothstep(0.0, EDGE_BLEND, e)
	return Image.create_from_data(N, N, false, Image.FORMAT_RGF, buf.to_byte_array())


## Текстуры биомов: [RGBA8 (пляж, пустыня, степь, лес), RGBA8 (горы, снег, город, запас)] BN x BN.
func biome_images() -> Array:
	var a := PackedByteArray()
	var b := PackedByteArray()
	a.resize(BN * BN * 4)
	b.resize(BN * BN * 4)
	for i in BN * BN:
		for c in 4:
			a[i * 4 + c] = biome[i * BIOME_CH + c]
			b[i * 4 + c] = biome[i * BIOME_CH + 4 + c]
	return [Image.create_from_data(BN, BN, false, Image.FORMAT_RGBA8, a),
		Image.create_from_data(BN, BN, false, Image.FORMAT_RGBA8, b)]


## Доля суши (h_i > 0) и есть ли берег (и суша, и море).
func land_fraction() -> float:
	var n := 0
	for i in range(0, heights.size(), 7):
		if heights[i] > 0.0:
			n += 1
	return float(n) / maxf(float(heights.size()) / 7.0, 1.0)


## Память данных на CPU, байт.
func memory_bytes() -> int:
	return heights.size() * 4 + biome.size()
