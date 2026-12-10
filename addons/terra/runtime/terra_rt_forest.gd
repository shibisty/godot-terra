class_name TerraRtForest
extends Node3D
## FL5 (forest_light_plan.md): лес в RT-сцене — простые кроны и стволы только для лучей (движок Mariner: E12
## raytracing_mode = Only, не рисуются, без карт теней). Нужен DDGI (лес затеняет небо и даёт отражённый свет) и
## трассированным теням солнца (E20b/E20d: тени деревьев за каскадами карт теней). Настоящие деревья — indirect
## MultiMesh с изгибом в вершинном шейдере: в RT-сцене их нет.
##
## Данные — буфер клеток карты полога (TerraFloraTrees, terra_canopy_map.glsl, проход CELLS): на дерево окна карты —
## центр xz (локальные м узла TerraFloraTrees), радиус кроны в карте, LAI кроны, низ и верх кроны над землёй, высота
## земли (локальная y), вариант. Деревья там же, где их рисует генератор (те же правила и хеши).
## * Крона — эллипсоид: радиус карты, по высоте — от низа до верха кроны. Непрозрачность (GeometryInstance3D.
##   raytracing_opacity — доля лучей на каждую пересечённую поверхность, луч через крону пересекает две) — по LAI:
##   пропускание кроны exp(−k · LAI), k — как гашение неба FL1 (TerraFloraTrees.canopy_sky_k, 0.35: G = 0.5 у
##   случайно ориентированных листьев × скученность листвы ~0.7) → на поверхность 1 − exp(−k / 2 · LAI). Настройка
##   «Свет под пологом» (светлее / темнее) так действует и на лучи.
##   Непрозрачность задаётся на узел, поэтому кроны — по корзинам непрозрачности (BINS), по MultiMesh на корзину.
##   Цвет — цвет кроны вида по времени года (TerraFloraTrees._crown_color: листва, осень, листопад, цветение) без её
##   множителя самозатенения (× 0.55 — для растра вдали; затенение кроны лучи считают сами), цвет экземпляра MultiMesh.
## * Ствол — цилиндр без крышек, непрозрачный: от земли до середины кроны, радиус ствола варианта × размер дерева.
##   Только деревья и жердняк. Кусты (ярус under: 1–3 м, их в окне больше всего) в лучи не идут — теням вдали и DDGI
##   почти ничего не дают, а BLAS удваивают.
## Слой — TerraRtProxy.LAYER (RT-сцена стенда берёт его по Viewport.raytracing_scene_cull_mask).

## Корзины непрозрачности на поверхность (середины): k 0.35 — LAI 1.5 → 0.23, 4 → 0.50, 7 → 0.71
const BINS := [0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9]
## Гашение на единицу LAI (пропускание кроны exp(−k · LAI)), делится поровну между двумя поверхностями эллипсоида
var k_extinction := 0.35
## Ярусы буфера клеток в лучах: canopy, pole (кусты — нет, см. выше)
const LAYERS := [TerraFloraRules.CANOPY, TerraFloraRules.POLE]
const BARK := Color(0.07, 0.06, 0.05)
const FLOATS_PER_CELL := 8

## 13.11: узлы и MultiMesh крон и стволов живут всё время, пересборка — новые данные в тот же MultiMesh (ёмкость —
## степень двойки, лишние экземпляры — нулевой масштаб). Новые MultiMesh на каждую пересборку карты полога (раз в
## несколько секунд при движении) — новые RID: кэши BLAS движка (объединённые MultiMesh, TTL 3600 кадров) копились,
## буферы видеопамяти росли с каждым местом. false — как было (замер rt_leak.gd).
static var reuse := true
## 14.11: радиус ствола-заместителя к настоящему (≤ 1): заместитель внутри ствола. Был равен — у комля (наплыв, корни)
## и по неровной коре настоящая поверхность оказывалась внутри цилиндра: зонд DDGI видел цилиндр ближе точки коры и
## считал её закрытой — стволы почти чёрные (light_dbg 14.11: ствол 8 из 255, без DDGI — 22). 0 — без стволов (проверка).
## 25.11: правки 14.11 (trunk_k 0.7, crown_two_sided, crown_scatter 0.5) — назад: числа light_dbg снимались со снимков
## стенда без перевода в sRGB (8–15 из 255 на снимке — это 49–68 на экране, а не «почти чёрный»; цель 51–53 — это
## 124–126, средний серый). Замер rtf_light 25.11: вид тот же (низ кадра 0.229 против 0.233), DDGI 6.5 мс против 14.
## 26.11: trunk_k снова 0.7. Причина 14.11 — геометрия (кора внутри цилиндра-заместителя), а не числа light_dbg; откат
## 25.11 вернул и её: на стволах появлялись и пропадали тёмные участки (пара кадров при остановленном времени:
## участок ствола 141 → 122 из 255). Рассеяние и двусторонность крон остаются как 25.11.
## 28.11: 0 — стволов-заместителей в сцене лучей нет. Прямой цилиндр торчит из изогнутого ствола (берёза): на изгибе —
## тёмный участок коры, который появляется и пропадает при качании (снимки dk0/cl0/lf0/bh6 — есть; rtf_trunk=0, без леса в
## лучах, без DDGI — нет). На темноту леса стволы-заместители почти не влияют (trunk_dark_bench: 15.4 → 14.0 %).
static var trunk_k := 0.0
## 14.11: альбедо кроны-заместителя к цвету листвы: лист отражает и пропускает (~0.3 в зелёном вместе), а для лучей
## заместитель непрозрачен (стохастически) — пропущенный листом свет пропадал. Без этого DDGI под пологом втрое темнее
## света под пологом FL1 (у того рассеяние листвы canopy_scatter 0.18): ельник 15 против 51 (light_dbg 14.11).
static var crown_albedo_k := 1.0
## 14.11: доля непрозрачности кроны-заместителя для лучей: лист пропускает свет вперёд (~0.1–0.2) и рассеивает, а
## кроны соседей перекрываются без предела (у FL1 сумма LAI ограничена 7, плюс рассеяние 0.18) — с полной
## непрозрачностью DDGI под ельником вчетверо темнее (light_dbg 14.11: ствол 12, без крон в лучах — 53, без DDGI — 50).
## Альбедо крон (×1 / ×3 / ×6) на это не влияло.
static var opacity_k := 1.0
## 14.11: крона-заместитель двусторонняя (CULL_DISABLED). Настоящая причина тёмного леса с DDGI (light_dbg 02:22:
## непрозрачность ×0.4 — ствол лишь 12 → 21 из 53): трассировка зондов DDGI считает попадание в заднюю грань
## односторонней поверхности «зонд внутри геометрии» — сияние 0 и отрицательная дальность (ddgi_trace.glsl). Луч, прошедший
## сквозь ближнюю сторону полупрозрачной кроны (стохастически), упирался изнутри в дальнюю — чёрный, и видимость зонда
## портилась; зонды внутри крон (шаг 2 м, кроны с 8 м) — тоже. Листва — объём: изнутри она та же листва.
static var crown_two_sided := false
## 14.11, крона для DDGI — рассеивающая среда (движок DG-M, raytracing_scattering): доля света остановленного кроной
## луча зонда, которая идёт дальше, рассеянная листвой (лист отражает и пропускает; оболочка-заместитель этот свет
## теряла). 0 — как было (оболочка). Без DG-M — не действует. Значение — подбор по light_dbg.
static var crown_scatter := 0.0
var built := 0                     ## построений (проверки)
var crown_count := 0
var bin_counts := PackedInt32Array()   ## 27.11: крон по корзинам непрозрачности (замер)
var trunk_count := 0
var last_build_ms := 0.0           ## время build() на главном потоке, мс
var _crowns: Array[MultiMeshInstance3D] = []
var _trunks: MultiMeshInstance3D = null
var _was_reuse := false
var _two_sided_built := true
var _crown_mat: StandardMaterial3D = null
var _org := Vector3.ZERO           ## начало мира при построении
var _crown_mesh: Mesh = null
var _trunk_mesh: Mesh = null
var _mat: StandardMaterial3D = null


func _init() -> void:
	name = "RtForest"


## Есть ли в движке заместители только для лучей (E12) — без них не строим: на стоковом Godot кроны рисовались бы.
static func supported() -> bool:
	return ClassDB.class_has_method("GeometryInstance3D", "set_raytracing_mode")


func clear() -> void:
	for mi in _crowns:
		if mi != null:
			mi.queue_free()
	_crowns.clear()
	if _trunks:
		_trunks.queue_free()
		_trunks = null
	crown_count = 0
	trunk_count = 0


func is_built() -> bool:
	return crown_count > 0 or trunk_count > 0


## Начало мира сдвинулось (TerraOrigin): локальные координаты деревьев — мир − начало, узел сдвигается на разницу.
func follow(org: Vector3) -> void:
	position = _org - org


## data — буфер клеток (по FLOATS_PER_CELL на клетку), cells[li] = [gx0, gz0, nx, nz], coff[li] — начало яруса
## (клеток); vinfo[sv] = {r: радиус кроны в карте при размере 1, trunk: радиус ствола при размере 1, color: Color}.
func build(data: PackedFloat32Array, cells: Array, coff: Array, vinfo: Array, org: Vector3) -> void:
	var t0 := Time.get_ticks_usec()
	_ensure_assets()
	var per_bin: Array[PackedFloat32Array] = []
	bin_counts.resize(BINS.size())
	bin_counts.fill(0)
	for b in BINS.size():
		per_bin.append(PackedFloat32Array())
	var trunks := PackedFloat32Array()
	var nc := 0
	var nt := 0
	for li in LAYERS:
		var c: Array = cells[li]
		var n := int(c[2]) * int(c[3])
		var base := int(coff[li])
		for i in n:
			var k := (base + i) * FLOATS_PER_CELL
			if k + FLOATS_PER_CELL > data.size():
				break
			var r := data[k + 2]
			if r <= 0.0:
				continue
			var x := data[k]
			var z := data[k + 1]
			var lai := data[k + 3]
			var lo := data[k + 4]
			var hi := data[k + 5]
			var gy := data[k + 6]
			var sv := int(data[k + 7])
			var vi: Dictionary = vinfo[sv] if sv >= 0 and sv < vinfo.size() else {}
			var col: Color = vi.get("color", Color(0.05, 0.07, 0.03))
			if lai > 0.0:
				var hh := maxf(0.5 * (hi - lo), 0.3)
				var o := (1.0 - exp(-0.5 * k_extinction * lai)) * opacity_k
				var bi := clampi(int(round((o - BINS[0]) / 0.1)), 0, BINS.size() - 1)
				var ca := Color(minf(col.r * crown_albedo_k, 0.6), minf(col.g * crown_albedo_k, 0.6), minf(col.b * crown_albedo_k, 0.6))
				_put(per_bin[bi], Basis.from_scale(Vector3(r, hh, r)), Vector3(x, gy + 0.5 * (lo + hi), z), ca)
				nc += 1
				bin_counts[bi] += 1
			var rk := float(vi.get("r", 0.0))
			var tr := float(vi.get("trunk", 0.0)) * (r / rk if rk > 0.0 else 0.0) * trunk_k
			var th := lo + 0.5 * (hi - lo)
			if tr >= 0.03 and th > 0.5:
				_put(trunks, Basis.from_scale(Vector3(tr, th, tr)), Vector3(x, gy + 0.5 * th, z), BARK)
				nt += 1
	if not reuse or reuse != _was_reuse or crown_two_sided != _two_sided_built:
		clear()
	_was_reuse = reuse
	_two_sided_built = crown_two_sided
	for b in BINS.size():
		if reuse:
			_fill_crowns(b, per_bin[b])
			continue
		if per_bin[b].is_empty():
			continue
		var mi := _make(_crown_mesh, per_bin[b], "Crowns%d" % b)
		mi.set("raytracing_opacity", float(BINS[b]))
		_crowns.append(mi)
	if reuse:
		_trunks = _fill(_trunks, _trunk_mesh, trunks, "Trunks")
	elif not trunks.is_empty():
		_trunks = _make(_trunk_mesh, trunks, "Trunks")
	apply_gi()
	crown_count = nc
	trunk_count = nt
	_org = org
	position = Vector3.ZERO
	built += 1
	last_build_ms = (Time.get_ticks_usec() - t0) / 1000.0


## Рассеяние крон для DDGI (crown_scatter) на узлы крон; при каждой сборке — значение могло смениться.
func apply_gi() -> void:
	for mi in _crowns:
		if mi != null:
			TerraEngine.set_rt_scattering(mi, crown_scatter)


## Корзина b при reuse: узел корзины — всегда в _crowns[b].
func _fill_crowns(b: int, buf: PackedFloat32Array) -> void:
	while _crowns.size() <= b:
		_crowns.append(null)
	var mi := _fill(_crowns[b], _crown_mesh, buf, "Crowns%d" % b)
	if mi != null and _crowns[b] == null:
		mi.set("raytracing_opacity", float(BINS[b]))
	_crowns[b] = mi


## Тот же узел и MultiMesh с новыми данными: ёмкость растёт степенями двойки и не уменьшается (до clear()), хвост —
## нулевой масштаб; пусто — узел скрыт (не в RT-сцене).
func _fill(mi: MultiMeshInstance3D, mesh: Mesh, buf: PackedFloat32Array, nm: String) -> MultiMeshInstance3D:
	var n := buf.size() / 16
	if n == 0:
		if mi != null:
			mi.visible = false
		return mi
	var cap := 64
	while cap < n:
		cap *= 2
	if mi == null:
		var pad := buf.duplicate()
		pad.resize(cap * 16)
		mi = _make(mesh, pad, nm)
	else:
		var mm := mi.multimesh
		if mm.instance_count < cap:
			mm.instance_count = cap
		var pad := buf.duplicate()
		pad.resize(mm.instance_count * 16)          # resize заполняет нулями: матрица 0 — экземпляр без размера
		mm.buffer = pad
	mi.multimesh.visible_instance_count = n
	mi.visible = true
	return mi


func _put(arr: PackedFloat32Array, b: Basis, p: Vector3, c: Color) -> void:
	# MultiMesh TRANSFORM_3D + цвет: 12 чисел матрицы 3×4 по строкам, затем RGBA
	arr.append_array([b.x.x, b.y.x, b.z.x, p.x, b.x.y, b.y.y, b.z.y, p.y, b.x.z, b.y.z, b.z.z, p.z, c.r, c.g, c.b, 1.0])


func _make(mesh: Mesh, buf: PackedFloat32Array, nm: String) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = buf.size() / 16
	mm.buffer = buf
	var mi := MultiMeshInstance3D.new()
	mi.name = nm
	mi.multimesh = mm
	mi.layers = TerraRtProxy.LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.material_override = _crown_mat if mesh == _crown_mesh and crown_two_sided else _mat
	TerraEngine.rt_only(mi)
	add_child(mi)
	return mi


func _ensure_assets() -> void:
	if _crown_mesh == null:
		var s := SphereMesh.new()
		s.radius = 1.0
		s.height = 2.0
		s.radial_segments = 6      # 36 треугольников: шестигранный «бочонок» — для теней и GI кроне хватает
		s.rings = 2
		_crown_mesh = s
	if _trunk_mesh == null:
		var cy := CylinderMesh.new()
		cy.top_radius = 1.0
		cy.bottom_radius = 1.0
		cy.height = 1.0
		cy.radial_segments = 6
		cy.rings = 0
		cy.cap_top = false
		cy.cap_bottom = false
		_trunk_mesh = cy
	if _mat == null:
		# альбедо — цвет экземпляра (лучи умножают цвет материала на цвет экземпляра MultiMesh при vertex color)
		_mat = StandardMaterial3D.new()
		_mat.albedo_color = Color(1, 1, 1)
		_mat.vertex_color_use_as_albedo = true
		_mat.roughness = 1.0
		_mat.metallic_specular = 0.2
	if _crown_mat == null:
		_crown_mat = _mat.duplicate() as StandardMaterial3D
		_crown_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
