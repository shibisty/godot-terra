extends RefCounted
## SB1: пробный берег для снимков и тестов прибоя (без мира TerraWorld - стенд/Фудзи под xvfb не влезают в память):
## прямой пляж вдоль x (суша - к +z, море - к -z, уклон дна 1:40 до 30 м, суша 1:25), бухта (урез вдаётся в сушу
## на 260 м у x = -300) и мыс (выступает в море на 230 м у x = +420, круче - 1:12). Изобаты у берега повторяют урез,
## к глубине выпрямляются (сдвиг уреза гаснет к z = -700 м). Карта глубины - TerraOceanDepth без мира (массивы и
## картинка заполнены здесь): TerraOcean берёт её как карту рельефа, пересборки нет (мира нет).

const SEA := 30.0
const BAY_X := -300.0
const BAY_DEPTH := 260.0
const BAY_W := 170.0
const HEAD_X := 420.0
const HEAD_LEN := 230.0
const HEAD_W := 95.0


## Сдвиг уреза к суше (+) / в море (-) у x.
static func shore_shift(x: float) -> float:
	var bay := BAY_DEPTH * exp(-pow((x - BAY_X) / BAY_W, 2.0))
	var head := HEAD_LEN * exp(-pow((x - HEAD_X) / HEAD_W, 2.0))
	return bay - head


## SB4.2: кусок настоящего берега (test/_fuji_profile.gd -> patch.bin: n, cx, cz, dx, dz, высоты n x n по 8 м);
## точка (cx, cz) мира - в (0, 0), оси мира; dir - направление в море.
static var patch := PackedFloat32Array()
static var patch_n := 0
static var patch_dir := Vector2(0.0, -1.0)


static func load_patch(path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	patch_n = f.get_32()
	f.get_float()
	f.get_float()
	patch_dir = Vector2(f.get_float(), f.get_float())
	patch = f.get_buffer(patch_n * patch_n * 4).to_float32_array()
	return patch.size() == patch_n * patch_n


static func patch_height(x: float, z: float) -> float:
	var u := x / 8.0 + patch_n / 2
	var v := z / 8.0 + patch_n / 2
	var i0 := clampi(int(floor(u)), 0, patch_n - 2)
	var j0 := clampi(int(floor(v)), 0, patch_n - 2)
	var tu := clampf(u - i0, 0.0, 1.0)
	var tv := clampf(v - j0, 0.0, 1.0)
	var a := lerpf(patch[j0 * patch_n + i0], patch[j0 * patch_n + i0 + 1], tu)
	var b := lerpf(patch[(j0 + 1) * patch_n + i0], patch[(j0 + 1) * patch_n + i0 + 1], tu)
	var h := lerpf(a, b, tv)
	return h if not is_nan(h) else -SEA


## Высота рельефа над уровнем моря (м) в точке (x, z).
static func height(x: float, z: float) -> float:
	if patch_n > 0:
		return maxf(patch_height(x, z), -SEA * 4.0)
	var sh := shore_shift(x)
	# сдвиг гаснет к глубине: контуры выпрямляются (решаем z' = z - sh w(z') итерациями)
	var zp := z - sh
	for it in 4:
		var w := smoothstep(-700.0, 0.0, zp) if zp < 0.0 else 1.0
		zp = z - sh * w
	var head_k := exp(-pow((x - HEAD_X) / HEAD_W, 2.0))
	var sub := lerpf(1.0 / 40.0, 1.0 / 12.0, head_k * smoothstep(-260.0, 0.0, zp))
	if zp < 0.0:
		return maxf(zp * sub, -SEA)
	return minf(zp / 25.0, 8.0) + head_k * minf(zp / 6.0, 14.0)


## Карта глубины без мира: n x n узлов с шагом texel, угол (x0, z0) - как TerraOceanDepth._build (r - высота, g - вес).
static func depth_map(x0 := -2048.0, z0 := -2048.0, n := 513, texel := 8.0) -> TerraOceanDepth:
	var dm := TerraOceanDepth.new(null, n)
	dm.texel = texel
	dm.x0 = x0
	dm.z0 = z0
	var hs := PackedFloat32Array()
	var ws := PackedFloat32Array()
	hs.resize(n * n)
	ws.resize(n * n)
	var f := PackedFloat32Array()
	f.resize(n * n * 2)
	var e := float(n - 1) * TerraOceanDepth.EDGE
	for j in n:
		for i in n:
			var h := height(x0 + i * texel, z0 + j * texel)
			var d := minf(minf(i, n - 1 - i), minf(j, n - 1 - j))
			var w := smoothstep(0.0, e, d)
			hs[j * n + i] = h
			ws[j * n + i] = w
			f[(j * n + i) * 2] = h
			f[(j * n + i) * 2 + 1] = w
	dm.heights = hs
	dm.weights = ws
	dm.image = Image.create_from_data(n, n, false, Image.FORMAT_RGF, f.to_byte_array())
	dm.version = 1
	return dm


## Подключить карту к морю (до первого кадра).
static func attach(o: TerraOcean, dm: TerraOceanDepth) -> void:
	o.depth = SEA * (4.0 if patch_n > 0 else 1.0)
	o.depth_map = dm
	o.land_tex = ImageTexture.create_from_image(dm.image)
