@tool
class_name TerraGpuHeights
extends RefCounted
## TS2: высоты мира на видеокарте — по одному слою массива текстур (RF, W×W текселей) на уровень пирамиды.
## Слой — тороидальное окно WIN×WIN тайлов (по умолчанию 3×3: тайл с камерой ± 1) уровня: тайл (tx, tz) лежит
## в слоте (tx mod WIN, tz mod WIN), 256×256 текселей (последние строка/столбец тайла — первые у соседа).
## Окно сдвинулось — новые тайлы ложатся поверх старых слотов, остальное не трогается (сдвиг без копирования).
## Шейдер (shaders/terra_height.gdshaderinc) по униформам каждого уровня находит тексель, проверяет, что слоты
## под выборкой заполнены нужными тайлами, иначе берёт уровень грубее. «Нет данных» — SENTINEL.
## Два способа заливки:
## * RenderingDevice (Forward+ / Mobile, TS3): своя текстура-массив RD; тайл → малая текстура 256² (пул) →
##   texture_copy в слот слоя — на GPU уходит только 256 КБ на тайл (правка кистью — десятки тайлов в кадр);
## * Image (Compatibility, тесты без GPU): CPU-копии слоёв, слой выгружается целиком (2.4 МБ).

const SENTINEL := -1.0e30
const WIN := 3
const SLOT := 256                 ## текселей на тайл в окне (n − 1)

var world: TerraWorld
var levels := 0
var size := SLOT * WIN            ## сторона слоя, тексели
var texture_rid := RID()
var max_blits_per_frame := 6      ## тайлов в кадр (распаковка в слой — нативно, ~0.1 мс)
var max_layers_per_frame := 2     ## слоёв, выгружаемых на GPU за кадр (слой 768² RF = 2.4 МБ)

var _images: Array[Image] = []    ## CPU-копии слоёв
var _slot_key: Array = []         ## [уровень] → PackedInt64Array(WIN²): ключ тайла в слоте, −1 — пусто
var _win: Array = []              ## [уровень] → Vector2i: левый верхний тайл окна
var _dirty: Array = []            ## [уровень] → bool: слой изменён, нужна выгрузка на GPU
var _tex: Texture2DArray = null
var uploads := 0                  ## статистика: слоёв выгружено
var blits := 0

## Источник данных тайла: Callable(TerraTile) -> PackedFloat32Array n×n (пусто — пока нет, слот не заполнять).
## По умолчанию — высоты. Так же заливаются поля признаков для отладочной раскраски (TS5).
var source := Callable()
var use_rd := false
var _rd: RenderingDevice = null
var _rd_tex := RID()
var _rd_wrap: Texture2DArrayRD = null
var _staging: Array[RID] = []
var _stg_next := 0
const STAGING := 32


## force_images — всегда Image (тесты сверяют CPU-копию с выборкой шейдера).
static func create(p_world: TerraWorld, force_images := false) -> TerraGpuHeights:
	var g := TerraGpuHeights.new(p_world, force_images)
	return g


## p_levels > 0 — только столько уровней (V3: маска дыр — один слой уровня 0).
func _init(p_world: TerraWorld, force_images := false, p_levels := 0) -> void:
	world = p_world
	levels = world.levels if p_levels <= 0 else mini(p_levels, world.levels)
	assert(world.n - 1 == SLOT, "TerraGpuHeights: n must be 257")
	_rd = RenderingServer.get_rendering_device() if not force_images else null
	use_rd = _rd != null
	var imgs: Array[Image] = []
	for lv in levels:
		if not use_rd:
			var img := Image.create_empty(size, size, false, Image.FORMAT_RF)
			img.fill(Color(SENTINEL, 0, 0, 0))
			_images.append(img)
			imgs.append(img)
		var keys := PackedInt64Array()
		keys.resize(WIN * WIN)
		keys.fill(-1)
		_slot_key.append(keys)
		_win.append(Vector2i(1 << 30, 1 << 30))
		_dirty.append(false)
	if use_rd:
		_create_rd()
	else:
		_tex = Texture2DArray.new()
		_tex.create_from_images(imgs)
		texture_rid = _tex.get_rid()


func _create_rd() -> void:
	var fmt := RDTextureFormat.new()
	fmt.format = RenderingDevice.DATA_FORMAT_R32_SFLOAT
	fmt.width = size
	fmt.height = size
	fmt.array_layers = levels
	fmt.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT \
			| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	var fill := PackedFloat32Array()
	fill.resize(size * size)
	fill.fill(SENTINEL)
	var bytes := fill.to_byte_array()
	var data := []
	for lv in levels:
		data.append(bytes)
	_rd_tex = _rd.texture_create(fmt, RDTextureView.new(), data)
	_rd_wrap = Texture2DArrayRD.new()
	_rd_wrap.texture_rd_rid = _rd_tex
	var sf := RDTextureFormat.new()
	sf.format = RenderingDevice.DATA_FORMAT_R32_SFLOAT
	sf.width = SLOT
	sf.height = SLOT
	sf.usage_bits = RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT \
			| RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	for i in STAGING:
		_staging.append(_rd.texture_create(sf, RDTextureView.new()))
	max_blits_per_frame = STAGING
	max_layers_per_frame = 1000


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd != null:
		if _rd_wrap != null:
			_rd_wrap.texture_rd_rid = RID()
		for r in _staging:
			if r.is_valid():
				_rd.free_rid(r)
		if _rd_tex.is_valid():
			_rd.free_rid(_rd_tex)


## Текстура для шейдера (Texture2DArray или Texture2DArrayRD).
func get_texture() -> TextureLayered:
	return _rd_wrap if use_rd else _tex


## Окна уровней вокруг точки мира (x, z) — float64; заливка новых тайлов из кэша мира (не больше
## max_blits_per_frame), выгрузка изменённых слоёв. Возвращает число залитых тайлов.
func update(x: float, z: float) -> int:
	var done := 0
	for lv in levels:
		var c := world.tile_coord(lv, x, z)
		_win[lv] = c - Vector2i(WIN / 2, WIN / 2)
	# сначала грубые уровни (сразу видно до горизонта), потом подробные; не больше max_layers_per_frame слоёв
	var layers := 0
	for lv in range(levels - 1, -1, -1):
		if layers >= max_layers_per_frame:
			break
		var w0: Vector2i = _win[lv]
		var keys: PackedInt64Array = _slot_key[lv]
		for j in WIN:
			for i in WIN:
				var tx := w0.x + i
				var tz := w0.y + j
				var k := TerraWorld.make_key(lv, tx, tz)
				var s := posmod(tz, WIN) * WIN + posmod(tx, WIN)
				if keys[s] == k:
					continue
				if done >= max_blits_per_frame:
					continue
				var t := world.cached_by_key(k)
				if t == null or not t.has_data:
					continue
				var data: PackedFloat32Array = source.call(t) if source.is_valid() else t.heights
				if data.size() != t.n * t.n:
					continue
				_blit(lv, s, data, t.n)
				keys[s] = k
				done += 1
		if _dirty[lv]:
			layers += 1
	if not use_rd:
		for lv in levels:
			if _dirty[lv]:
				_tex.update_layer(_images[lv], lv)
				_dirty[lv] = false
				uploads += 1
	_stg_next = 0
	blits += done
	return done


func _blit(lv: int, slot: int, data: PackedFloat32Array, n: int) -> void:
	var pos := Vector2i((slot % WIN) * SLOT, (slot / WIN) * SLOT)
	if use_rd:
		var stg: RID = _staging[_stg_next % STAGING]
		_stg_next += 1
		_rd.texture_update(stg, 0, TerraNative.gpu_tile(data, n, SENTINEL))
		_rd.texture_copy(stg, _rd_tex, Vector3.ZERO, Vector3(pos.x, pos.y, 0), Vector3(SLOT, SLOT, 1), 0, 0, 0, lv)
		uploads += 1
		return
	var src := Image.create_from_data(n, n, false, Image.FORMAT_RF, TerraNative.gpu_heights(data, SENTINEL))
	_images[lv].blit_rect(src, Rect2i(0, 0, SLOT, SLOT), pos)
	_dirty[lv] = true


## Тайл изменён (редактор) — залить заново при следующем update.
func invalidate(key: int) -> void:
	var lv := TerraWorld.key_level(key)
	if lv >= levels:
		return
	var keys: PackedInt64Array = _slot_key[lv]
	for s in keys.size():
		if keys[s] == key:
			keys[s] = -1


## Маска заполненных слотов окна уровня (бит s = j·WIN + i — слот окна, а не тороидальный).
func valid_mask(lv: int) -> int:
	var w0: Vector2i = _win[lv]
	var keys: PackedInt64Array = _slot_key[lv]
	var m := 0
	for j in WIN:
		for i in WIN:
			var tx := w0.x + i
			var tz := w0.y + j
			if keys[posmod(tz, WIN) * WIN + posmod(tx, WIN)] == TerraWorld.make_key(lv, tx, tz):
				m |= 1 << (j * WIN + i)
	return m


## Униформы шейдера: lv_a[уровень] = (угол окна x, z в локальных м, шаг, size); lv_b = (сдвиг тора x, z в
## текселях, маска слотов, 0). origin_x/z — начало TerraOrigin (float64), локальные = мир − начало.
func uniforms(origin_x: float, origin_z: float) -> Dictionary:
	var a := PackedVector4Array()
	var b := PackedVector4Array()
	for lv in levels:
		var w0: Vector2i = _win[lv]
		var ts := world.tile_size(lv)
		a.append(Vector4(float(w0.x) * ts - origin_x, float(w0.y) * ts - origin_z, world.spacing_at(lv), float(size)))
		b.append(Vector4(float(posmod(w0.x * SLOT, size)), float(posmod(w0.y * SLOT, size)), float(valid_mask(lv)), 0.0))
	return {"a": a, "b": b}


## CPU-копия выборки шейдера (тесты и отладка; только способ Image): высота в локальной точке (lx, lz) с уровня lv
## и грубее.
func sample_like_shader(u: Dictionary, lx: float, lz: float, lv0: int) -> float:
	if use_rd:
		return NAN
	for lv in range(lv0, levels):
		var a: Vector4 = u["a"][lv]
		var b: Vector4 = u["b"][lv]
		var uu := Vector2((lx - a.x) / a.z, (lz - a.y) / a.z)
		if uu.x < 0.0 or uu.y < 0.0 or uu.x >= size - 1 or uu.y >= size - 1:
			continue
		var x0 := floori(uu.x)
		var z0 := floori(uu.y)
		var mask := int(b.z)
		var ok := true
		for c in [Vector2i(x0, z0), Vector2i(x0 + 1, z0), Vector2i(x0, z0 + 1), Vector2i(x0 + 1, z0 + 1)]:
			var cc: Vector2i = c
			var bit: int = (cc.y / SLOT) * WIN + (cc.x / SLOT)
			if (mask >> bit) & 1 == 0:
				ok = false
		if not ok:
			continue
		var img: Image = _images[lv]
		var fx := uu.x - x0
		var fz := uu.y - z0
		var tx0 := posmod(x0 + int(b.x), size)
		var tz0 := posmod(z0 + int(b.y), size)
		var tx1 := (tx0 + 1) % size
		var tz1 := (tz0 + 1) % size
		var h := lerpf(lerpf(img.get_pixel(tx0, tz0).r, img.get_pixel(tx1, tz0).r, fx),
			lerpf(img.get_pixel(tx0, tz1).r, img.get_pixel(tx1, tz1).r, fx), fz)
		if h > -1.0e29:
			return h
	return NAN
