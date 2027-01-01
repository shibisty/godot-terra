@tool
class_name SurfZone
extends MeshInstance3D
## Этап 2 обрушения: прибой у острова. Волна в открытом море ломается обливным обрушением (волна-убийца,
## Ocean.rogue_spill); у берега - по параметру прибоя xi = уклон / sqrt(H0/L0) (Alagan Chella et al. 2016:
## < 0.4 - обливное, 0.4-3.3 - ныряющее, больше - накатное, не рисуется).
##   - линия прибоя: изолиния глубины обрушения d_b = H_b / gamma_b вокруг камеры (сетка глубин Ocean.depth_at,
##     марширующие квадраты), отрезки сшиты в линии, нарезаны на срезы по SECTION м (место, к берегу - сглажено,
##     вдоль), до уреза - расстояние по направлению к берегу;
##   - две системы волн - ветровое море и зыбь (у каждой своя высота, период, направление, линия): высота
##     обрушения H_b - Komar & Gaughan (0.39 g^0.2 (T H0^2)^0.4); крутое ветровое море ломается обливным (пенные
##     валы), длинная зыбь - ныряющим (трубы); зыбь под более высоким ветровым морем (шторм) - «хаос»: без трубы,
##     гребень в пене;
##   - правка 31.10 (скриншот: труба - отдельный глянцевый предмет поверх моря, без пены и барашков, со стыком, в
##     шторм): вода прибоя - часть поверхности моря: шейдер моря (surf.gdshaderinc) прибавляет высоту, наклоны и
##     пену прибоя (свет, барашки, рябь, карта пены - моря; стыка нет); ныряющая волна - поле высот записи (склон под
##     струёй; tools/ocean/bake_surf.py: метод граничных интегралов), обливная - растущий крутой гребень с
##     барашком; после обрушения - бор (вал пены) бежит к урезу, след пены тает; этот узел рисует только язык
##     ныряющей волны (сетка - сплошные полосы вдоль линии);
##   - время: гребни идут по направлению волн (при косом подходе обрушение бежит вдоль берега), высоты - группами;
##   - пересчёт линии - в потоке (WorkerThreadPool), когда камера ушла на REBUILD_MOVE или поменялись волны.
## Копия шейдера на GDScript - surf_eval (тесты; физика воды прибоя пока не видит).
## SB1 (05.11, план shorebreak_hybrid_plan 3.2): часы прибоя - по полю фазы с рефракцией (SurfPhase: эйконал по карте
## рельефа вокруг камеры, окно 2 км, мир): фаза среза S(p) вместо плоской волны k0 dot(dir, p) - гребни у берега
## идут вдоль изобат, в бухте заворачивают, обрушение раскрывается вдоль берега по рельефу; рефракция Kr -
## высота у линии H_b Kr^0.8 и линия на глубине d_b Kr^0.8 (бухта - ниже и ближе к урезу, мыс - выше); высоты волн -
## группы и наборы (4 волны раз в 30-60 с). Поле пересчитывается в том же потоке, когда камера ушла на четверть
## окна или сменилась зыбь; фаза - мировая (сдвиг начала её не меняет). Строка 5 среза: S, Kr, место в мире.

const SECTION := 3.0                   ## м вдоль линии прибоя
const RADIUS := 450.0                  ## м вокруг камеры
const CELL := 6.0                      ## м: сетка глубин для изолинии
const MAX_SECTIONS := 2048             ## на все системы
const REBUILD_MOVE := 120.0            ## м: камера ушла - пересчёт линии
const XI_PLUNGE := Vector2(0.4, 3.3)
const STRIDE := 24                     ## чисел на срез (6 строк RGBAF, см. surf.gdshaderinc; SB1: + строка 5)
const PHYS_STRIDE := 20                ## чисел на срез у C++ OceanCore (shipcore SurfModel: 5 строк)
const ROWS := 6
const MAP_N := 400                     ## точек карты «точка -> срез»
const MAP_MARGIN := 120.0              ## м: карта шире круга линии (бор, тыл волны)
const XSH_MAX := 450.0                 ## м: дальше от линии бор не бежит (SB3: было 90 - в шторм боры не доходили до уреза)
const BACK_HB := 16.0                  ## H_b позади линии - волна (поле высот записи от X0 ~ -15)
const SURF_G := 9.81
const TBK := 0.35                      ## доля периода: обливное обрушение у линии
const WAVES := 10                      ## SB3: наибольшее число волн в срезе сразу (по срезу - nw, как шейдер)
const SHADER := preload("res://addons/terra_water/shaders/surf_breaker.gdshader")

static var _rec: Dictionary = {}

## Terra (WT9): море-владелец (TerraOcean) вместо автозагрузки Ocean; глубина - карта рельефа Terra у камеры
## (TerraOceanDepth, снимок для потока) вместо острова T1; сдвиг плавающего начала - срезы и карта переносятся.
var ocean: TerraOcean
var ocean_surface: Node              ## OceanSurface - откуда брать цвета воды (и куда отдавать прибой)
var sections := PackedFloat32Array() ## по STRIDE на срез: p.x, p.z, к берегу x, z | вдоль x, z, связь, запись |
                                     ## волны x, z, k0, период | H_b, глубина линии, вес у концов, уклон |
                                     ## хаос, система, до уреза м, 0 | SB1: фаза S (мир), Kr, x, z мира
var section_count := 0
var map := PackedFloat32Array()      ## MAP_N x MAP_N x 2: ближайший срез + 1 у системы 0, 1 (0 - нет)
var map_rect := Vector4.ZERO         ## начало x, z, размер м, MAP_N
var depth_b := 0.0                   ## м: глубина линии прибоя (последняя рисуемая система)
var height_b := 0.0                  ## м: высота обрушения
var period := 0.0
var systems := []                    ## системы волн с прибоем: {h0, t, l0, dir, hb, db, n, chaos}
var threaded := true                 ## пересчёт в потоке (тесты - сразу)
var _mat: ShaderMaterial
var _tex: ImageTexture
var _map_tex: ImageTexture
var _built_at := Vector2(INF, INF)
var _built_key := Vector3.ZERO
var _task := -1
var _job: Dictionary = {}
var _phys_recs := false              ## записи отданы ядру моря (физика)
var enabled := true                  ## WT9: прибой включён (TerraOcean.surf_zone_on)
var _built_depth_v := -1             ## версия карты рельефа, по которой посчитана линия
var _shift_n := 0                    ## WT9: сдвигов начала (линия, посчитанная до сдвига, не применяется)
var phase_fields := []               ## SB1: поля фазы систем (SurfPhase.solve; мир) - по системе волн, {} - нет
var phase_ms := 0.0                  ## SB1: последний пересчёт поля фазы, мс (поток; 0 - поле взято прежнее)
var line_ms := 0.0                   ## SB1: последний пересчёт линии (вместе с полем), мс
## SB1: отладка - 0 выкл, 1 - изолинии фазы (гребни через период, тонкие - четверть) на море, 2 - рефракция Kr.
var debug_phase := 0
var version := 0                     ## SB3m: номер набора срезов (растёт при каждой новой линии)
var strip = null                     ## SB3m: густая полоса прибоя (SurfStrip) - её охват для сетки моря

var _phase_tex: ImageTexture
var _phase_rect_w := Vector4.ZERO    ## мир: начало x, z, размер м, узлов
var _phase_t := 10.0


## Записи (bake_surf.py, SUR2): заголовки, поле высот воды NX x F и язык K x F на запись.
static func record() -> Dictionary:
	if not _rec.is_empty():
		return _rec
	var f := FileAccess.open("res://addons/terra_water/data/ocean/surf_breakers.bin", FileAccess.READ)
	if f == null or f.get_buffer(4).get_string_from_ascii() != "SUR2":
		_rec = {"ok": false}
		return _rec
	var n := f.get_32()
	var k := f.get_32()
	var nx := f.get_32()
	var nf := f.get_32()
	var recs := []
	var hf := PackedByteArray()
	var lip := PackedByteArray()
	for i in n:
		var h := f.get_buffer(48).to_float32_array()
		# уклон 1:m, H/h, S0, gamma_b, t_pre, шаг кадра (норм.), X0, X1, своих кадров, x струи в конце, гребень в конце
		recs.append({"m": h[0], "H": h[1], "s0": h[2], "gamma": h[3], "t_pre": h[4], "dt": h[5], "x0": h[6], "x1": h[7],
			"frames": h[8], "x_tip": h[9], "y_end": h[10]})
		hf.append_array(f.get_buffer(nx * nf * 16))
		lip.append_array(f.get_buffer(k * nf * 16))
	var ok := hf.size() == n * nx * nf * 16 and lip.size() == n * k * nf * 16
	_rec = {"ok": ok, "N": n, "K": k, "NX": nx, "F": nf, "recs": recs, "hf": hf.to_float32_array(), "lip": lip.to_float32_array()}
	if ok and DisplayServer.get_name() != "headless":
		var ih: Array[Image] = []
		var il: Array[Image] = []
		for i in n:
			ih.append(Image.create_from_data(nx, nf, false, Image.FORMAT_RGBAF, hf.slice(i * nx * nf * 16, (i + 1) * nx * nf * 16)))
			il.append(Image.create_from_data(k, nf, false, Image.FORMAT_RGBAF,
				lip_for_drawing(_rec["lip"].slice(i * k * nf * 4, (i + 1) * k * nf * 4), k).to_byte_array()))
		var th := Texture2DArray.new()
		th.create_from_images(ih)
		var tl := Texture2DArray.new()
		tl.create_from_images(il)
		_rec["tex_hf"] = th
		_rec["tex_lip"] = tl
	return _rec


## Язык записи для сетки струи (F кадров по k точек, RGBA): в кадрах, где точек языка меньше LIP_MIN, его нет -
## короткая полоска рисовалась белым обрубком на склоне волны (кадры с ПК 31.12: и при 5 точках тоже). У пологого дна
## (запись 1:25) точек мало во всех кадрах: там струю показывают вода и брызги.
const LIP_MIN := 9
## Рисовать лист струи сеткой. Выключено: в записях настоящий лист живёт ~1 с и ~2 м вдоль гребня и читался серо-белым
## осколком на склоне (кадры 01.01); струю показывают вода, пена и брызги (CrestSpray).
var lip_sheet := false:
	set(v):
		if v != lip_sheet:
			lip_sheet = v
			_built_at = Vector2(INF, INF)

static func lip_for_drawing(lip: PackedFloat32Array, k: int) -> PackedFloat32Array:
	var out := lip.duplicate()
	for f in out.size() / (k * 4):
		var cnt := 0
		for j in k:
			cnt += 1 if out[(f * k + j) * 4 + 3] > 0.5 else 0
		if cnt < LIP_MIN:
			for j in k:
				out[(f * k + j) * 4 + 3] = 0.0
	return out


## Высота обрушения (м) по высоте и периоду волн в открытом море (Komar & Gaughan 1972).
static func breaker_height(h0: float, t: float) -> float:
	return 0.39 * pow(9.81, 0.2) * pow(maxf(t * h0 * h0, 0.0), 0.4)


## Параметр прибоя xi = уклон / sqrt(H0 / L0).
static func surf_xi(slope: float, h0: float, l0: float) -> float:
	return slope / sqrt(maxf(h0, 1e-3) / maxf(l0, 1e-3))


## Ныряющее обрушение по xi.
static func plunges(xi: float) -> bool:
	return xi >= XI_PLUNGE.x and xi <= XI_PLUNGE.y


## Запись для уклона: ближайшая по log(уклона); -1 - нет записей.
static func record_for_slope(slope: float) -> int:
	var r := record()
	if not r.get("ok", false):
		return -1
	var best := -1
	var bd := INF
	for i in r["N"]:
		var m: float = r["recs"][i]["m"]
		var d := absf(log(maxf(slope, 1e-4)) - log(1.0 / m))
		if d < bd:
			bd = d
			best = i
	return best


## Время с начала текущей волны в срезе (с) и номер волны: гребни приходят по направлению d0 с периодом t,
## вдоль линии прибоя фаза бежит (косой подход).
static func wave_clock(p: Vector2, d0: Vector2, k0: float, t: float, time: float) -> Vector2:
	return phase_clock(k0 * d0.dot(p), t, time)


## SB1: то же по фазе S (рад) места - поле фазы с рефракцией (SurfPhase): psi = time / t - S / 2pi.
static func phase_clock(s_phase: float, t: float, time: float) -> Vector2:
	var psi := (time / t) - s_phase / TAU
	var n := floorf(psi)
	return Vector2((psi - n) * t, n)


## Высота волны номер n у места p мира при периоде t (доля H_b; как surf_wave_scale шейдера). SB1: наборы (идея
## ShoreBreak core/schedule.js - наборы из 4 волн раз в 30-60 с, после набора тихие; код не переносился): блок из
## B = max(45 с / t, 7) волн, в блоке набор 1.05 / 1.25 / 1.45 / 1.15 с местом по хешу блока, после - 2 тихие 0.68,
## остальные 0.85; разброс волны +-8 %, вдоль гребня - медленная модуляция +-10 % (без ступеней между срезами).
static func wave_scale(n: float, p: Vector2, t := 10.0) -> float:
	var b := maxf(floorf(45.0 / maxf(t, 1.0) + 0.5), 7.0)
	var blk := floorf(n / b)
	var j := n - blk * b
	var hb := fposmod(sin(fposmod(blk, 1000.0) * 78.233 + 1.31) * 43758.5453, 1.0)
	var r := j - floorf(hb * (b - 5.0))
	var sc := 0.85
	if r >= 0.0 and r < 4.0:
		sc = 1.0 if r < 1.0 else (1.08 if r < 2.0 else (1.15 if r < 3.0 else 1.04))
	elif r >= 4.0 and r < 6.0:
		sc = 0.7
	var h := fposmod(sin(fposmod(n, 1000.0) * 12.9898) * 43758.5453, 1.0)
	var along := 0.05 * sin(0.0035 * (0.8 * p.x + 0.6 * p.y) + 1.7 * n)
	return sc * (0.95 + 0.1 * h) * (1.0 + along)


## SB1.3: множитель высоты волны (наборы x пик) в пределах Mariner 0.55..1.15 (как surf_amp шейдера).
static func amp(n: float, p: Vector2, t: float, pk: float) -> float:
	return clampf(wave_scale(n, p, t) * (1.0 + PEAK_H * pk), 0.55, 1.15)


const LAND_MAX := 120.0               ## м: дальше от уреза накат не ищем (ДОПУЩЕНИЕ)
const LAND_K := 1.15                  ## запас высоты над взбегом
const SMOOTH := 5                      ## срезов в каждую сторону: сглаживание направления к берегу

## Линия прибоя: изолиния глубины d_b в квадрате 2R вокруг c (сетка CELL, марширующие квадраты), отрезки сшиты в
## ломаные (по общим рёбрам сетки), ломаные нарезаны на срезы ровно по SECTION м; на срез - [p.x, p.z, к берегу x, z,
## вдоль x, z (по ходу номеров), xi, запись, связь со следующим (1 - тот же кусок линии)]. Направление к берегу
## сглажено вдоль линии.
## depth_fn(x, z) -> глубина (м).
## SB1: iso_fn(x, z) - «глубина для линии» (глубина / Kr^0.8: линия там, где h = d_b Kr^0.8); пусто - глубина.
static func breaker_line(depth_fn: Callable, c: Vector2, radius: float, d_b: float, h0: float, l0: float, iso_fn := Callable()) -> PackedFloat32Array:
	var n := int(2.0 * radius / CELL) + 1
	var o := c - Vector2(radius, radius)
	var dd := PackedFloat32Array()
	dd.resize(n * n)
	var fn := iso_fn if iso_fn.is_valid() else depth_fn
	for j in n:
		for i in n:
			dd[j * n + i] = fn.call(o.x + i * CELL, o.y + j * CELL) - d_b
	# отрезки: концы - рёбра сетки (id: 2 (j n + i) - горизонтальное от узла (i, j), +1 - вертикальное)
	var pos := {}              # id ребра -> точка
	var adj := {}              # id ребра -> [отрезки]
	var segs := PackedInt32Array()
	for j in n - 1:
		for i in n - 1:
			var v := [dd[j * n + i], dd[j * n + i + 1], dd[(j + 1) * n + i + 1], dd[(j + 1) * n + i]]
			var corner := [Vector2(i, j), Vector2(i + 1, j), Vector2(i + 1, j + 1), Vector2(i, j + 1)]
			var eid := [2 * (j * n + i), 2 * (j * n + i + 1) + 1, 2 * ((j + 1) * n + i), 2 * (j * n + i) + 1]
			var ids: Array[int] = []
			for e in 4:
				var a: float = v[e]
				var b: float = v[(e + 1) % 4]
				if (a < 0.0) != (b < 0.0):
					var id: int = eid[e]
					if not pos.has(id):
						var tt := a / (a - b)
						pos[id] = o + ((corner[e] as Vector2).lerp(corner[(e + 1) % 4], tt)) * CELL
					ids.append(id)
			for s in range(0, ids.size() - 1, 2):
				var si := segs.size() / 2
				segs.append_array([ids[s], ids[s + 1]])
				for id in [ids[s], ids[s + 1]]:
					if not adj.has(id):
						adj[id] = []
					(adj[id] as Array).append(si)
	# ломаные: от концов (ребро с одним отрезком), потом замкнутые
	var used := PackedByteArray()
	used.resize(segs.size() / 2)
	var lines: Array[PackedVector2Array] = []
	var starts: Array = []
	for id in adj:
		if (adj[id] as Array).size() == 1:
			starts.append(id)
	for id in adj:
		starts.append(id)
	for id0 in starts:
		var id: int = id0
		var line := PackedVector2Array([pos[id]])
		while true:
			var nxt := -1
			for si in adj[id]:
				if used[si] == 0:
					nxt = si
					break
			if nxt < 0:
				break
			used[nxt] = 1
			id = segs[nxt * 2 + 1] if segs[nxt * 2] == id else segs[nxt * 2]
			line.append(pos[id])
		if line.size() >= 2:
			lines.append(line)
	var out := PackedFloat32Array()
	for line in lines:
		# ровно по SECTION по длине ломаной, внутри радиуса - куски
		var pts := PackedVector2Array()
		var acc := 0.0
		var next_at := 0.5 * SECTION
		var runs: Array[PackedVector2Array] = []
		for k in line.size() - 1:
			var pa := line[k]
			var pb := line[k + 1]
			var ln := pa.distance_to(pb)
			while next_at <= acc + ln and ln > 1e-6:
				var p := pa.lerp(pb, (next_at - acc) / ln)
				next_at += SECTION
				if p.distance_to(c) > radius:
					if pts.size() > 0:
						runs.append(pts)
						pts = PackedVector2Array()
					continue
				pts.append(p)
			acc += ln
		if pts.size() > 0:
			runs.append(pts)
		# замкнутая линия (островок целиком в радиусе) - замкнуть и полосу: первый срез ещё раз в конце
		if runs.size() == 1 and line[0].distance_to(line[line.size() - 1]) < 1e-3 and runs[0].size() == int(acc / SECTION + 0.5) and runs[0].size() > 2:
			runs[0].append(runs[0][0])
		for run in runs:
			var m := run.size()
			var sh := PackedVector2Array()
			var sl := PackedFloat32Array()
			for p in run:
				var gx: float = depth_fn.call(p.x + CELL, p.y) - depth_fn.call(p.x - CELL, p.y)
				var gz: float = depth_fn.call(p.x, p.y + CELL) - depth_fn.call(p.x, p.y - CELL)
				var g := Vector2(gx, gz) / (2.0 * CELL)
				sl.append(g.length())
				sh.append(-g / maxf(g.length(), 1e-6))
			for q in m:
				var slope := sl[q]
				if slope < 1e-4:
					continue
				var acc_sh := Vector2.ZERO
				for r in range(maxi(q - SMOOTH, 0), mini(q + SMOOTH + 1, m)):
					acc_sh += sh[r]
				var d := acc_sh.normalized() if acc_sh.length() > 1e-4 else sh[q]
				var along := Vector2(-d.y, d.x)
				# вдоль - по ходу номеров срезов (шейдер переходит к соседу s+1 по смещению вдоль > 0)
				if along.dot(run[mini(q + 1, m - 1)] - run[maxi(q - 1, 0)]) < 0.0:
					along = -along
				var link := 1.0 if q + 1 < m and sl[q + 1] >= 1e-4 else 0.0
				out.append_array([run[q].x, run[q].y, d.x, d.y, along.x, along.y, surf_xi(slope, h0, l0), float(record_for_slope(slope)), link])
				if out.size() >= MAX_SECTIONS * LINE_STRIDE:
					out[out.size() - 1] = 0.0
					return out
	return out


const LINE_STRIDE := 9                 ## чисел на срез у breaker_line
const RUN_MIN := 4                     ## срезов: короче кусок ныряющей линии - не рисуется
const STORM_HB := 2.5                  ## SB1.5: м - выше только обливное обрушение (без трубы)
const XI_SMOOTH := 8                   ## SB1.1: срезов в каждую сторону - сглаживание xi вдоль линии
const TAPER := 6                       ## срезов: к концам куска высота волны сходит на нет


## Куски линии одного типа подряд по связям, не короче RUN_MIN: [начало, конец, запись] в срезах breaker_line;
## запись -1 - обливное (xi < 0.4), иначе ныряющее с записью по уклону (самая частая в куске); накатные - нет.
static func surf_runs(all: PackedFloat32Array) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	var n := all.size() / LINE_STRIDE
	# SB1.1 (видео 05.11: стенки между соседними кусками ныряющей и обливной волны): тип - по xi, сглаженному
	# (медиана) вдоль связной линии на +-XI_SMOOTH срезов, - куски длиннее, стыков меньше
	var xs := PackedFloat32Array()
	xs.resize(n)
	var chain := PackedInt32Array()
	chain.resize(n)
	var cid := 0
	for i in n:
		chain[i] = cid
		if all[i * LINE_STRIDE + 8] < 0.5:
			cid += 1
	for i in n:
		var win: Array[float] = []
		for j in range(maxi(i - XI_SMOOTH, 0), mini(i + XI_SMOOTH + 1, n)):
			if chain[j] == chain[i]:
				win.append(all[j * LINE_STRIDE + 6])
		win.sort()
		xs[i] = win[win.size() / 2]     # медиана: короткие вставки другого типа уходят, края кусков на месте
	var start := -1
	var kind := 0
	for i in n:
		var xi := xs[i]
		var k := 0
		if xi < XI_PLUNGE.x:
			k = 1
		elif xi <= XI_PLUNGE.y and all[i * LINE_STRIDE + 7] >= 0.0:
			k = 2
		if start >= 0 and k != kind:
			_close_run(all, start, i, kind, out)
			start = -1
		if k > 0 and start < 0:
			start = i
			kind = k
		if start >= 0 and (all[i * LINE_STRIDE + 8] < 0.5 or i == n - 1):
			_close_run(all, start, i + 1, kind, out)
			start = -1
	return out


static func _close_run(all: PackedFloat32Array, a: int, b: int, kind: int, out: Array[Vector3i]) -> void:
	if b - a < RUN_MIN:
		return
	var rec := -1
	if kind == 2:
		var cnt := {}
		for i in range(a, b):
			var r := int(all[i * LINE_STRIDE + 7])
			cnt[r] = int(cnt.get(r, 0)) + 1
		var best := 0
		for r in cnt:
			if cnt[r] > best:
				best = cnt[r]
				rec = r
	out.append(Vector3i(a, b, rec))



func _init() -> void:
	if ocean == null:
		ocean = TerraOcean.current()  # WT10: созданный вне моря (тесты, игра) - море сцены

func _ready() -> void:
	if ocean != null:
		ocean.surf_zone = self
		ocean.origin_shifted.connect(shift_origin)
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	material_override = _mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visible = false


## Сетка языка: сплошные полосы - на срез K точек дуги (VERTEX: номер среза, точка, 0), четырёхугольники между
## срезом и следующим, если они связаны (links[s] > 0.5).
static func build_mesh(count: int, k: int, links: PackedFloat32Array) -> ArrayMesh:
	var verts := PackedVector3Array()
	verts.resize(count * k)
	for s in count:
		for j in k:
			verts[s * k + j] = Vector3(s, j, 0.0)
	var idx := PackedInt32Array()
	for s in count - 1:
		if links[s] < 0.5:
			continue
		for j in k - 1:
			var a := s * k + j
			var b := a + k
			idx.append_array([a, b, a + 1, a + 1, b, b + 1])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	if idx.size() > 0:
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	m.custom_aabb = AABB(Vector3(-1e6, -1e4, -1e6), Vector3(2e6, 2e4, 2e6))
	return m


## Системы волн у берега: ветровое море и зыбь - [{h0, t, l0, dir}].
static func wave_systems(o: TerraOcean) -> Array:
	var out := []
	var l0 := maxf(o.sea_peak_wavelength(), 1.0)
	var sea := maxf(o.depth, 1.0)          # SB1: глубина моря - плоская волна границы поля фазы
	out.append({"h0": o.significant_height(), "t": sqrt(TAU * l0 / 9.81), "l0": l0, "dir": o.wind_dir.normalized(), "sea": sea})
	var sp: Array = o.swell_params()
	var sl: float = maxf(float(sp[2]), 1.0)
	out.append({"h0": float(sp[1]), "t": sqrt(TAU * sl / 9.81), "l0": sl, "dir": (sp[0] as Vector2).normalized(), "sea": sea})
	return out


## Глубина линии прибоя по высоте обрушения: индекс записи (уединённая волна: гребень / глубина под ним ~2.3) - у
## периодических волн обрушение глубже (0.8-1.2, Alagan Chella 2016: 1.16) - место по нему, форма - по записи.
static func breaker_depth(hb: float) -> float:
	var r := record()
	var gamma := 1.2
	if r.get("ok", false):
		gamma = 0.0
		for rc in r["recs"]:
			gamma += float(rc["gamma"])
		gamma /= float(r["N"])
	return hb / clampf(gamma, 0.8, 1.2)


## Хаос системы с высотой обрушения hb при наибольшей другой other: 0 - чистые трубы, 1 - гребень в пене (другое
## море выше на 20 % и больше).
static func chaos_of(hb: float, other: float) -> float:
	return clampf((other / maxf(hb, 1e-3) - 0.7) / 0.5, 0.0, 1.0)


## Расстояние (м) от p по направлению sh до уреза (глубина <= 0), не дальше XSH_MAX.
static func shore_dist(depth_fn: Callable, p: Vector2, sh: Vector2) -> float:
	var x := 0.0
	while x < XSH_MAX:
		x += 3.0
		if float(depth_fn.call(p.x + sh.x * x, p.y + sh.y * x)) <= 0.0:
			return x
	return XSH_MAX


## Расстояние (м) от уреза (x0 м от p по направлению sh) до земли на высоте top над морем, не дальше LAND_MAX: докуда
## на самом деле добегает накат. По уклону дна у линии (swash_reach) выходило ближе, чем есть, если пляж положе дна, -
## полоса прибоя и карта кончались раньше воды, и вода обрывалась резкой ломаной линией (кадр ПК 01.01, шторм).
static func land_reach(depth_fn: Callable, p: Vector2, sh: Vector2, x0: float, top: float) -> float:
	var x := 0.0
	while x < LAND_MAX:
		x += 4.0
		if float(depth_fn.call(p.x + sh.x * (x0 + x), p.y + sh.y * (x0 + x))) <= -top:
			return x
	return LAND_MAX


## SB1: поле фазы системы волн w вокруг cp (сцена; мир = сцена + off): прежнее old, если ещё покрывает (центр
## ближе REBUILD_FRAC окна, тот же период и направление), иначе новое - SurfPhase.solve в этом же потоке.
static func phase_field(depth_fn: Callable, cp: Vector2, w: Dictionary, off: Vector2, old: Dictionary) -> Dictionary:
	var size := (SurfPhase.N - 1) * SurfPhase.CELL
	var cw := cp + off
	var t: float = w["t"]
	var d: Vector2 = (w["dir"] as Vector2).normalized()
	var sea := maxf(float(w.get("sea", 200.0)), 1.0)
	if not old.is_empty() and absf(float(old["period"]) - t) < 0.05 and absf((old["dir"] as Vector2).angle_to(d)) < 0.02 \
			and absf(float(old.get("h_ref", 0.0)) - sea) < 0.01:
		var oc := Vector2(float(old["x0"]), float(old["z0"])) + Vector2(size, size) * 0.5
		if absf(oc.x - cw.x) < size * SurfPhase.REBUILD_FRAC and absf(oc.y - cw.y) < size * SurfPhase.REBUILD_FRAC:
			return old
	var x0 := SurfPhase.corner_for(cw.x, SurfPhase.N, SurfPhase.CELL)
	var z0 := SurfPhase.corner_for(cw.y, SurfPhase.N, SurfPhase.CELL)
	var t0 := Time.get_ticks_usec()
	var dep := SurfPhase.depth_grid(depth_fn, SurfPhase.N, SurfPhase.CELL, x0, z0, off)
	var f := SurfPhase.solve(dep, SurfPhase.N, SurfPhase.CELL, x0, z0, t, d, true, sea)
	f["grid_ms"] = (Time.get_ticks_usec() - t0) * 0.001 - float(f["ms"])
	return f


## SB1: множитель рефракции высоты обрушения: H_b ~ (H0 Kr)^0.8 (Komar & Gaughan), Kr ограничен.
static func kr_gain(kr: float) -> float:
	return pow(clampf(kr, 0.3, 1.12), 0.8)       # SB1.3: фокус у мыса не выше +10 % (было до +38 %)


## Линии прибоя всех систем вокруг cp (в потоке): {sections, count, systems, map, map_rect, fields, phase_ms}.
## SB1: off - сдвиг мира (поле фазы - мир), fields - прежние поля фазы систем (берутся, если покрывают).
static func compute(depth_fn: Callable, cp: Vector2, ws: Array, off := Vector2.ZERO, fields := []) -> Dictionary:
	var t_start := Time.get_ticks_usec()
	var sec := PackedFloat32Array()
	var sys := []
	var hbs := []
	var out_fields := []
	var phase_ms := 0.0
	for w in ws:
		hbs.append(breaker_height(w["h0"], w["t"]))
	for si in ws.size():
		var w: Dictionary = ws[si]
		var hb: float = hbs[si]
		if hb < 0.3 or si > 1:
			out_fields.append({})
			continue
		var other := 0.0
		for sj in hbs.size():
			if sj != si:
				other = maxf(other, hbs[sj])
		var chaos := chaos_of(hb, other)
		var db := breaker_depth(hb)
		var old: Dictionary = fields[si] if si < fields.size() and fields[si] is Dictionary else {}
		var fl := phase_field(depth_fn, cp, w, off, old)
		if not is_same(fl, old):
			phase_ms += float(fl["ms"]) + float(fl.get("grid_ms", 0.0))
		out_fields.append(fl)
		var iso := func(x: float, z: float) -> float:
			return float(depth_fn.call(x, z)) / kr_gain(SurfPhase.sample(fl, x + off.x, z + off.y).y)
		var all := breaker_line(depth_fn, cp, RADIUS, db, w["h0"], w["l0"], iso)
		# SB1.5 (видео 05.11, полный ветер: отвесные стены по 5-10 м с полосами на склоне): большие волны (H_b >
		# STORM_HB) и хаос - только обливное обрушение (широкая полоса белой воды), без записей ныряющей трубы:
		# запись (BIM, волна ~1-2 м на уклоне 1:15-1:25), растянутая на H_b 5-10 м, давала стену
		if hb > STORM_HB or chaos > 0.5:
			for i in all.size() / LINE_STRIDE:
				all[i * LINE_STRIDE + 6] = minf(all[i * LINE_STRIDE + 6], XI_PLUNGE.x * 0.75)
		var d0: Vector2 = w["dir"]
		var k0 := TAU / float(w["l0"])
		var cnt := 0
		for run in surf_runs(all):
			var m: int = run.y - run.x
			if sec.size() + m * STRIDE > MAX_SECTIONS * STRIDE:
				break
			var xs := PackedFloat32Array()
			for q in m:
				var i: int = run.x + q
				xs.append(shore_dist(depth_fn, Vector2(all[i * LINE_STRIDE], all[i * LINE_STRIDE + 1]), Vector2(all[i * LINE_STRIDE + 2], all[i * LINE_STRIDE + 3])))
			var land := PackedFloat32Array()          # м от уреза до высоты, куда достаёт самая высокая волна
			for q in m:
				var i: int = run.x + q
				var bl := i * LINE_STRIDE
				var b_l := clampf(1.5 * all[bl + 6] * sqrt(maxf(float(w["h0"]), 1e-3) / maxf(float(w["l0"]), 1e-3)), 0.04, 0.2)
				land.append(land_reach(depth_fn, Vector2(all[bl], all[bl + 1]), Vector2(all[bl + 2], all[bl + 3]), xs[q],
					LAND_K * runup(hb * 1.6, float(w["t"]), b_l)))
			for q in m:
				var i: int = run.x + q
				var e := smoothstep(0.0, 1.0, clampf(minf(q + 0.5, m - q - 0.5) / TAPER, 0.0, 1.0))
				var xsh := 0.0
				var nn := 0
				var far := 0.0
				# SB4.1 (шторм: лучи в море - у соседних срезов разная дорога бора до уреза): окно сглаживания - по её длине
				var sw := clampi(int(xs[q] / 12.0), SMOOTH, 25)
				for r in range(maxi(q - sw, 0), mini(q + sw + 1, m)):
					xsh += xs[r]
					far = maxf(far, xs[r] + land[r])
					nn += 1
				xsh /= nn
				var b := i * LINE_STRIDE
				var slope: float = all[b + 6] * sqrt(maxf(float(w["h0"]), 1e-3) / maxf(float(w["l0"]), 1e-3))
				var pw := Vector2(all[b], all[b + 1]) + off
				var ph := SurfPhase.sample(fl, pw.x, pw.y)
				var g := kr_gain(ph.y)
				sec.append_array([all[b], all[b + 1], all[b + 2], all[b + 3],
					all[b + 4], all[b + 5], 1.0 if q + 1 < m else 0.0, float(run.z),
					d0.x, d0.y, k0, float(w["t"]),
					hb * g, db * g, e, slope,
					chaos, float(si), xsh, maxf(xsh + maxf(5.0, swash_reach(hb * g, float(w["t"]), slope) + 3.0), far + 3.0),
					ph.x, ph.y, pw.x, pw.y])
				cnt += 1
		sys.append({"h0": w["h0"], "t": w["t"], "l0": w["l0"], "dir": d0, "hb": hb, "db": db, "n": cnt, "chaos": chaos})
	var n := sec.size() / STRIDE
	# карта «точка -> срез»: каждый срез метит точки своей полосы (вдоль +-0.75 м, поперёк от тыла волны до уреза и
	# SB1: до взбега наката - иначе кромка наката резалась краем полосы ступенями); точку берёт ближайший вдоль срез
	# (из двух линий - ближняя поперёк)
	var half := RADIUS + MAP_MARGIN
	var rect := Vector4(cp.x - half, cp.y - half, 2.0 * half, MAP_N)
	var mp := PackedFloat32Array()
	mp.resize(MAP_N * MAP_N * 2)
	var best := PackedFloat32Array()
	best.resize(MAP_N * MAP_N * 2)
	best.fill(INF)
	var cellm := rect.z / MAP_N
	# SB5m (бенч с ПК 06.11: гребёнка и обрывы волны между соседними срезами): в карте - не номер ближайшего среза, а
	# непрерывный дробный номер u = s + 1 + t (t - положение между срезом и следующим связанным); шейдер читает его
	# билинейно и смешивает срезы по дроби - без ячеек с жёсткими границами и обхода по связям (на настоящем берегу
	# линия по карте 8 м волнистая, лучи соседних срезов пересекаются в полосе - ячейки налезали друг на друга)
	for s in n:
		var b := s * STRIDE
		var p := Vector2(sec[b], sec[b + 1])
		var sh := Vector2(sec[b + 2], sec[b + 3])
		var al := Vector2(sec[b + 4], sec[b + 5])
		var ch := int(sec[b + 17])
		var back := -(BACK_HB * sec[b + 12] + 5.0)
		# край полосы (до взбега наката) - строка 4 .w; карта - дальше: мокрый песок выше языков воды (TerraShoreLink)
		var front: float = sec[b + 19] + minf(sec[b + 19] - sec[b + 18], 60.0) + 5.0
		var linked := sec[b + 6] > 0.5 and s + 1 < n
		var p1 := Vector2(sec[b + STRIDE], sec[b + STRIDE + 1]) if linked else p
		var seg := p1 - p
		var seg2 := maxf(seg.length_squared(), 1e-6)
		var x := back
		while x <= front:
			# SB1.2 (шторм: ступени-обрывы волны поперёк линии): вдали от линии лучи соседних срезов на изгибе
			# расходятся на метры - метки шире (растут с |x|) и три вместо двух, дыр между полосами нет
			var aw := 0.75 + 0.012 * absf(x)
			for a in [-aw, 0.0, aw]:
				var q: Vector2 = p + sh * x + al * float(a)
				var ix := int((q.x - rect.x) / cellm)
				var iz := int((q.y - rect.y) / cellm)
				if ix < 0 or iz < 0 or ix >= MAP_N or iz >= MAP_N:
					continue
				var t := (iz * MAP_N + ix) * 2 + ch
				# ближе вдоль (свой срез, а не сосед по линии) и поперёк (из двух линий - ближняя)
				var cq := Vector2(rect.x + (ix + 0.5) * cellm, rect.y + (iz + 0.5) * cellm) - p
				var pr := cq.dot(al) * cq.dot(al) + 0.05 * x * x
				if pr < best[t]:
					best[t] = pr
					var tf := clampf((cq - sh * x).dot(seg) / seg2, 0.0, 1.0) if linked else 0.0
					mp[t] = s + 1.0 + tf
			x += 1.5 + 0.006 * absf(x)        # SB3: широкая полоса шторма - вдали от линии метки реже
	_fill_holes(mp)
	_fill_holes(mp)
	return {"sections": sec, "count": n, "systems": sys, "map": mp, "map_rect": rect, "fields": out_fields,
		"phase_ms": phase_ms, "line_ms": (Time.get_ticks_usec() - t_start) * 0.001 - phase_ms}


## SB1: м от уреза, куда взбегает накат самой высокой волны набора (Stockdon, как swash) - докуда метить карту.
static func swash_reach(hb: float, t: float, slope: float) -> float:
	var b := clampf(1.5 * slope, 0.04, 0.2)
	return minf(runup(hb * 1.6, t, b) / b, 60.0)


## SB1: дыры карты «точка -> срез» внутри полосы (полосы срезов расходятся на изгибе линии - точка без среза давала
## ступени кромки наката) - от соседа (шейдер сам дойдёт до своего среза по связям).
static func _fill_holes(mp: PackedFloat32Array) -> void:
	for ch in 2:
		var src := mp.duplicate()
		for iz in range(1, MAP_N - 1):
			for ix in range(1, MAP_N - 1):
				var t := (iz * MAP_N + ix) * 2 + ch
				if src[t] > 0.5:
					continue
				var nb := 0
				var v := 0.0
				for o in [2, -2, MAP_N * 2, -MAP_N * 2]:
					if src[t + o] > 0.5:
						nb += 1
						v = src[t + o]
				if nb >= 2:
					mp[t] = v


func _process(_delta: float) -> void:
	var r := record()
	var cam := ocean.camera() if ocean != null else null
	var dsnap := ocean.depth_snapshot() if ocean != null else {}
	if dsnap.is_empty() or not r.get("ok", false) or cam == null or not enabled:
		visible = false
		if section_count > 0:
			section_count = 0
			_push_physics()
		return
	var cp := Vector2(cam.global_position.x, cam.global_position.z)
	var ws := wave_systems(ocean)
	var key := Vector3.ZERO
	for w in ws:
		key += Vector3(snappedf(w["h0"], 0.25), snappedf(w["l0"], 5.0), snappedf((w["dir"] as Vector2).angle(), 0.1)) * (1.0 + key.length())
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		if int(_job.get("shift_n", -1)) == _shift_n:
			_apply(_job)
		else:
			_built_at = Vector2(INF, INF)        # начало сдвинулось, пока считали - заново
			if _job.has("fields"):
				phase_fields = _job["fields"]     # SB1: поле фазы - мир, сдвиг его не портит
	var dv := int(dsnap["version"])
	if _task < 0 and (cp.distance_to(_built_at) > REBUILD_MOVE or key != _built_key or dv != _built_depth_v):
		_built_at = cp
		_built_key = key
		if dv != _built_depth_v:
			phase_fields = []                  # SB1: рельеф сменился - поле фазы заново
		_built_depth_v = dv
		# поток держит снимок карты рельефа (TerraOceanDepth может смениться, пока линия считается); точки - сцены
		var sea := maxf(ocean.depth, 0.5)
		var fn := func(x: float, z: float) -> float: return TerraOceanDepth.snapshot_depth(dsnap, x, z, sea)
		var off := ocean.world_offset()
		if threaded:
			_job = {"shift_n": _shift_n}
			_task = WorkerThreadPool.add_task(_run.bind(fn, cp, ws, off, phase_fields))
		else:
			_apply(compute(fn, cp, ws, off, phase_fields))
	if section_count == 0:
		visible = false
		return
	_mat.set_shader_parameter("ocean_time", ocean.render_time())
	_mat.set_shader_parameter("sea_level", ocean.sea_level)
	var lp := ocean.light_params()
	var amb: Color = lp[2]
	_mat.set_shader_parameter("fx_amb_col", Vector3(amb.r, amb.g, amb.b))
	if ocean_surface and is_instance_valid(ocean_surface):
		var om: ShaderMaterial = (ocean_surface as GeometryInstance3D).material_override as ShaderMaterial
		if om:
			for nm in ["deep_color", "scatter_color", "foam_color", "sun_dir", "sun_color", "water_roughness", "foam_tex"]:
				var v: Variant = om.get_shader_parameter(nm)
				if v != null:
					_mat.set_shader_parameter(nm, v)
	visible = true


## Поток: линия прибоя (метод - не лямбда: колбэк потока держит узел, а не замыкание).
func _run(fn: Callable, cp: Vector2, ws: Array, off: Vector2, fields: Array) -> void:
	_job.merge(compute(fn, cp, ws, off, fields))


## WT9: плавающее начало сдвинулось на d - срезы и карта «точка -> срез» на тех же местах мира.
func shift_origin(d: Vector2) -> void:
	_shift_n += 1
	for i in section_count:
		sections[i * STRIDE] -= d.x
		sections[i * STRIDE + 1] -= d.y
	map_rect.x -= d.x
	map_rect.y -= d.y
	_built_at -= d
	if section_count > 0:
		var img := Image.create_from_data(section_count, ROWS, false, Image.FORMAT_RGBAF, _pack(sections, section_count))
		if _tex != null and _tex.get_width() == section_count:
			_tex.update(img)
		_push_physics()          # SB1: фаза для C++ закодирована в координатах сцены - заново


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	if ocean != null and ocean.surf_zone == self:
		ocean.surf_zone = null
		if section_count > 0:
			section_count = 0
			_push_physics()


func _apply(job: Dictionary) -> void:
	if not job.has("sections"):
		return
	var r := record()
	sections = job["sections"]
	section_count = job["count"]
	version += 1
	systems = job["systems"]
	map = job["map"]
	map_rect = job["map_rect"]
	phase_fields = job.get("fields", [])
	phase_ms = job.get("phase_ms", 0.0)
	line_ms = job.get("line_ms", 0.0)
	_update_phase_tex()
	for sy in systems:
		if sy["n"] > 0:
			height_b = sy["hb"]
			depth_b = sy["db"]
			period = sy["t"]
	_push_physics()
	if section_count == 0:
		return
	var img := Image.create_from_data(section_count, ROWS, false, Image.FORMAT_RGBAF, _pack(sections, section_count))
	if _tex == null or _tex.get_width() != section_count:
		_tex = ImageTexture.create_from_image(img)
	else:
		_tex.update(img)
	var mimg := Image.create_from_data(MAP_N, MAP_N, false, Image.FORMAT_RGF, map.to_byte_array())
	if _map_tex == null:
		_map_tex = ImageTexture.create_from_image(mimg)
	else:
		_map_tex.update(mimg)
	# язык - только у ныряющих кусков без хаоса
	var links := PackedFloat32Array()
	for i in section_count:
		var b := i * STRIDE
		var ok := sections[b + 7] >= 0.0 and sections[b + 16] < 0.99
		links.append(1.0 if ok and sections[b + 6] > 0.5 else 0.0)
	mesh = build_mesh(section_count, int(r["K"]), links) if lip_sheet else null
	for m in [_mat]:
		_set_common(m)
	if r.has("tex_lip"):
		_mat.set_shader_parameter("surf_lip", r["tex_lip"])


## Физика видит прибой: срезы и карта - в C++ ядро моря (OceanCore.set_surf; записи - один раз). Выборка моря
## (плавучесть, всплески, брызги) прибавляет высоту и скорость воды прибоя, как шейдер моря - высоту.
func _push_physics() -> void:
	if ocean == null or not ocean.use_core or ocean.core == null or not ocean.core.has_method(&"set_surf"):
		return
	if not _phys_recs:
		var r := record()
		if r.get("ok", false):
			var recs := PackedFloat32Array()
			for rc in r["recs"]:
				recs.append_array([rc["dt"], rc["x0"], rc["x1"], rc["frames"], rc["x_tip"], rc["y_end"]])
			var hf: PackedFloat32Array = r["hf"]
			var h1 := PackedFloat32Array()
			h1.resize(hf.size() / 4)
			for i in h1.size():
				h1[i] = hf[i * 4]
			ocean.core.set_surf_records(recs, h1, int(r["NX"]), int(r["F"]))
		_phys_recs = true
	ocean.core.set_surf(physics_sections(sections, section_count), section_count, map, map_rect)


## SB1: срезы для C++ ядра моря (shipcore SurfModel, Mariner: 5 строк, фаза среза - k0 dot(dir, p) по строке 2):
## фаза поля закодирована в вектор q = k0 dir строки 2 так, что q.p = S в срезе и у следующего связанного (смесь
## шейдера между ними - линейная, у ядра - та же), координаты сцены. Почти вырожденная пара (прямая через два
## среза у начала сцены: |q| огромный) - q соседа; на конце куска - q пары с предыдущим (точно в срезе).
## Наборы волн (SB1) ядро не знает - у него прежние группы (физика: высота волн +-30 %).
static func physics_sections(sec: PackedFloat32Array, count: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(count * PHYS_STRIDE)
	var qs := PackedVector2Array()
	qs.resize(count)
	var ok := PackedByteArray()
	ok.resize(count)
	for s in count:
		var b := s * STRIDE
		var p := Vector2(sec[b], sec[b + 1])
		var ph: float = sec[b + 20]
		if sec[b + 6] > 0.5 and s + 1 < count:
			var p1 := Vector2(sec[b + STRIDE], sec[b + STRIDE + 1])
			var ph1: float = sec[b + STRIDE + 20]
			var det := p.x * p1.y - p.y * p1.x
			if absf(det) > 2.0 * maxf(p.distance_to(p1), 1e-3):
				qs[s] = Vector2((ph * p1.y - ph1 * p.y) / det, (p.x * ph1 - p1.x * ph) / det)
				ok[s] = 1
	for s in count:
		if ok[s] == 1:
			continue
		var b := s * STRIDE
		if s > 0 and ok[s - 1] == 1 and sec[b - STRIDE + 6] > 0.5:
			qs[s] = qs[s - 1]                  # пара с предыдущим - точно в этом срезе
		elif s + 1 < count and ok[s + 1] == 1 and sec[b + 6] > 0.5:
			qs[s] = qs[s + 1]
		else:
			var p := Vector2(sec[b], sec[b + 1])
			qs[s] = p * (sec[b + 20] / maxf(p.length_squared(), 1e-6))
	for s in count:
		for c in PHYS_STRIDE:
			out[s * PHYS_STRIDE + c] = sec[s * STRIDE + c]
		var q := qs[s]
		var ql := q.length()
		var o := s * PHYS_STRIDE
		out[o + 8] = q.x / ql if ql > 1e-12 else 1.0
		out[o + 9] = q.y / ql if ql > 1e-12 else 0.0
		out[o + 10] = ql
		out[o + 19] = 0.0          # SB3m: край полосы (строка 4 .w) - ядру не нужен (у Mariner - 0)
	return out


## SB1: глубина обрушения для веса пены моря (наибольшая у систем с линией), м; 0 - прибоя нет.
func surf_db() -> float:
	var d := 0.0
	for sy in systems:
		if int(sy["n"]) > 0:
			d = maxf(d, float(sy["db"]))
	return d


## SB1: картинка поля фазы для отладки (система с линией: зыбь, иначе ветровое море).
func _update_phase_tex() -> void:
	var fl := {}
	for i in range(phase_fields.size() - 1, -1, -1):
		if phase_fields[i] is Dictionary and (phase_fields[i] as Dictionary).has("s"):
			fl = phase_fields[i]
			break
	if fl.is_empty():
		_phase_rect_w = Vector4.ZERO
		return
	_phase_rect_w = Vector4(fl["x0"], fl["z0"], (int(fl["n"]) - 1) * float(fl["cell"]), fl["n"])
	_phase_t = fl["period"]
	if DisplayServer.get_name() == "headless":
		return
	var img := SurfPhase.image(fl)
	if _phase_tex == null or _phase_tex.get_width() != img.get_width():
		_phase_tex = ImageTexture.create_from_image(img)
	else:
		_phase_tex.update(img)


## Униформы прибоя (surf.gdshaderinc) - и языку, и морю.
func _set_common(m: ShaderMaterial) -> void:
	var r := record()
	m.set_shader_parameter("surf_on", section_count > 0)
	m.set_shader_parameter("surf_sec", _tex)
	m.set_shader_parameter("surf_map", _map_tex)
	m.set_shader_parameter("surf_rect", map_rect)
	if r.has("tex_hf"):
		m.set_shader_parameter("surf_hf", r["tex_hf"])
	m.set_shader_parameter("surf_dim", Vector4(r["NX"], r["F"], r["K"], SECTION))
	var ra := []
	var rb := []
	for i in 4:
		var rc: Dictionary = r["recs"][mini(i, int(r["N"]) - 1)]
		ra.append(Vector4(rc["dt"], rc["x0"], rc["x1"], rc["frames"]))
		rb.append(Vector4(rc["x_tip"], rc["y_end"], 0.0, 0.0))
	m.set_shader_parameter("surf_ra", ra)
	m.set_shader_parameter("surf_rb", rb)
	# SB1: вес пены моря в полосе прибоя, отладка поля фазы (координаты сцены - от сдвига мира сейчас)
	m.set_shader_parameter("surf_db", surf_db())
	m.set_shader_parameter("surf_debug", debug_phase)
	m.set_shader_parameter("surf_strip", strip.cover() if strip != null and is_instance_valid(strip) else Vector4.ZERO)
	if _phase_tex != null and _phase_rect_w.w > 1.5:
		var off := ocean.world_offset() if ocean != null else Vector2.ZERO
		m.set_shader_parameter("surf_phase_tex", _phase_tex)
		m.set_shader_parameter("surf_phase_rect", Vector4(_phase_rect_w.x - off.x, _phase_rect_w.y - off.y, _phase_rect_w.z, _phase_rect_w.w))
		m.set_shader_parameter("surf_phase_wave", Vector4(_phase_t, 0.0, 0.0, 0.0))
	else:
		m.set_shader_parameter("surf_phase_rect", Vector4.ZERO)


## SB3: прибой для карты пены (источники пены прибоя и течение - foam_map.glsl, те же функции surf.gdshaderinc):
## {vec4: [surf_rect, surf_dim, surf_ra x4, surf_rb x4], rids: [срезы, карта, поля высот]}; {} - нет.
func foam_params() -> Dictionary:
	var r := record()
	if not active() or _tex == null or _map_tex == null or not r.has("tex_hf"):
		return {}
	var v := [map_rect, Vector4(r["NX"], r["F"], r["K"], SECTION)]
	for i in 4:
		var rc: Dictionary = r["recs"][mini(i, int(r["N"]) - 1)]
		v.append(Vector4(rc["dt"], rc["x0"], rc["x1"], rc["frames"]))
	for i in 4:
		var rc: Dictionary = r["recs"][mini(i, int(r["N"]) - 1)]
		v.append(Vector4(rc["x_tip"], rc["y_end"], 0.0, 0.0))
	var rids := [RenderingServer.texture_get_rd_texture(_tex.get_rid()), RenderingServer.texture_get_rd_texture(_map_tex.get_rid()),
		RenderingServer.texture_get_rd_texture((r["tex_hf"] as Texture2DArray).get_rid())]
	return {"vec4": v, "rids": rids}


## Карта «точка -> дробный номер среза» (земле под накатом - TerraShoreLink) или null.
func map_texture() -> ImageTexture:
	return _map_tex


## Есть ли прибой для моря.
func active() -> bool:
	return section_count > 0 and is_inside_tree()


## Отдать прибой материалу моря (OceanSurface, каждый кадр).
func apply_ocean(m: ShaderMaterial) -> void:
	if active():
		_set_common(m)
	else:
		m.set_shader_parameter("surf_on", false)


## Срезы -> RGBAF ROWS строк (см. surf.gdshaderinc).
static func _pack(s: PackedFloat32Array, n: int) -> PackedByteArray:
	var f := PackedFloat32Array()
	f.resize(n * STRIDE)
	for i in n:
		for row in ROWS:
			for c in 4:
				f[(row * n + i) * 4 + c] = s[i * STRIDE + row * 4 + c]
	return f.to_byte_array()


# ---- копия surf.gdshaderinc на GDScript ----

## Поле высот записи li в точке X (H_b) кадра f (как текстура: линейно, края - по краю).
static func hf_at(x: float, f: float, li: int) -> float:
	var r := record()
	var rc: Dictionary = r["recs"][li]
	var u := (x - float(rc["x0"])) / maxf(float(rc["x1"]) - float(rc["x0"]), 1e-3)
	if u <= 0.0 or u >= 1.0:
		return 0.0
	var nx: int = r["NX"]
	var nf: int = r["F"]
	var fx := u * (nx - 1)
	var fy := clampf(f, 0.0, nf - 1)
	var i0 := int(fx)
	var j0 := int(fy)
	var i1 := mini(i0 + 1, nx - 1)
	var j1 := mini(j0 + 1, nf - 1)
	var tx := fx - i0
	var ty := fy - j0
	var hf: PackedFloat32Array = r["hf"]
	var base := li * nf * nx
	var a := lerpf(hf[(base + j0 * nx + i0) * 4], hf[(base + j0 * nx + i1) * 4], tx)
	var b := lerpf(hf[(base + j1 * nx + i0) * 4], hf[(base + j1 * nx + i1) * 4], tx)
	return lerpf(a, b, ty)


func _row(s: int, row: int) -> Vector4:
	var b := s * STRIDE + row * 4
	return Vector4(sections[b], sections[b + 1], sections[b + 2], sections[b + 3])


func _sec_mix(s: int, o: int, w: float) -> Dictionary:
	var a0 := _row(s, 0)
	var a1 := _row(s, 1)
	var a2 := _row(s, 2)
	var a3 := _row(s, 3)
	var a4 := _row(s, 4)
	var a5 := _row(s, 5)
	if o >= 0 and w > 0.0:
		a0 = a0.lerp(_row(o, 0), w)
		a3 = a3.lerp(_row(o, 3), w)
		a4.z = lerpf(a4.z, _row(o, 4).z, w)
		a5 = a5.lerp(_row(o, 5), w)
	return {"p": Vector2(a0.x, a0.y), "sh": Vector2(a0.z, a0.w).normalized(), "dir": Vector2(a2.x, a2.y), "k0": a2.z,
		"T": a2.w, "hb": a3.x, "db": a3.y, "edge": a3.z, "slope": a3.w, "rec": a1.w, "chaos": a4.x, "xsh": a4.z,
		"ph": a5.x, "kr": a5.y, "pw": Vector2(a5.z, a5.w), "nw": nwaves(a2.w, a3.y, a4.z)}


## SB3: волн в срезе сразу - пока бор бежит до уреза (как S.nw шейдера): 4..WAVES.
static func nwaves(t: float, db: float, xsh: float) -> float:
	var kc0 := sqrt(1.6 * SURF_G * maxf(db, 0.1)) / (2.0 * maxf(xsh, 1.0))
	return clampf(1.0 / (kc0 * t) + 1.6, 4.0, float(WAVES))


func _side(s: int, p: Vector2) -> float:
	var a0 := _row(s, 0)
	var a1 := _row(s, 1)
	return (p - Vector2(a0.x, a0.y)).dot(Vector2(a1.x, a1.y))


## SB5m: срез по дробному номеру карты u (s + 1 + t): смесь среза s и следующего связанного (как surf_sec_u шейдера).
func _sec_u(u: float) -> Dictionary:
	var s := clampi(int(floor(u - 1.0)), 0, section_count - 1)
	var w := clampf(u - 1.0 - s, 0.0, 1.0)
	var linked := _row(s, 1).z > 0.5 and s + 1 < section_count
	return _sec_mix(s, s + 1 if linked else -1, w if linked else 0.0)


## SB5m: дробный номер среза в точке p (как surf_map_u шейдера): билинейно по четырём текселям карты, только по
## помеченным и близким по номеру к ближайшему (не через край куска линии); 0 - нет.
func _map_u(p: Vector2, ch: int) -> float:
	var g := (p - Vector2(map_rect.x, map_rect.y)) / map_rect.z * map_rect.w - Vector2(0.5, 0.5)
	var ix := int(floor(g.x))
	var iz := int(floor(g.y))
	var fx := g.x - ix
	var fz := g.y - iz
	var uc := map[(clampi(iz + (1 if fz > 0.5 else 0), 0, MAP_N - 1) * MAP_N + clampi(ix + (1 if fx > 0.5 else 0), 0, MAP_N - 1)) * 2 + ch]
	if uc < 0.5:
		return 0.0
	var acc := 0.0
	var wsum := 0.0
	for j in 2:
		for i in 2:
			var cx := clampi(ix + i, 0, MAP_N - 1)
			var cz := clampi(iz + j, 0, MAP_N - 1)
			var v := map[(cz * MAP_N + cx) * 2 + ch]
			if v < 0.5 or absf(v - uc) > 2.5:
				continue
			var w := (fx if i == 1 else 1.0 - fx) * (fz if j == 1 else 1.0 - fz)
			acc += v * w
			wsum += w
	return acc / wsum if wsum > 1e-6 else uc


## Срез у точки p (прежний вход; SB5m - по дробному номеру карты).
func _section(s: int, p: Vector2) -> Dictionary:
	var ch := int(_row(s, 4).y)
	var u := _map_u(p, ch)
	return _sec_u(u if u > 0.5 else float(s + 1))


## Бор от xb0 (м от линии к берегу) высотой H0 через tb с: (высота, свежая пена, старая пена).
## SB1: life - жизнь одеяла белой воды за валом (свежая пена), с; < 0 - 0.2 периода.
static func bore(d: float, tb: float, xb0: float, h0: float, xsh: float, db: float, t: float, life := -1.0) -> Vector3:
	if tb < 0.0:
		return Vector3.ZERO
	var x := maxf(xsh, xb0 + 1.0)
	var u0 := sqrt(clampf(1.0 - xb0 / x, 0.0, 1.0))
	var kc := sqrt(1.6 * SURF_G * maxf(db, 0.1)) / (2.0 * x)
	var u := u0 - kc * tb
	var r := Vector3.ZERO
	if d > xb0 and d < x:
		var ud := sqrt(1.0 - d / x)
		var age := tb - (u0 - ud) / kc
		if age > 0.0:
			r.z = 0.85 * exp(-age / (0.6 * t))
			r.y = 0.8 * exp(-age / maxf(life if life > 0.0 else 0.2 * t, 0.1))
	if u <= 0.02:
		return r
	var xb := x * (1.0 - u * u)
	var hh := h0 * u * u / maxf(u0 * u0, 1e-3)
	hh = minf(hh, 0.45 * db * u * u + 0.3)     # SB1.2: насыщение (как surf_bore шейдера)
	var s := d - xb
	var wf := maxf(1.7 * hh, 0.6)
	var lb := maxf(5.0 * hh, 2.0)
	var fade := smoothstep(0.02, 0.15, u)
	r.x = (hh * (1.0 - smoothstep(0.0, wf, s)) if s > 0.0 else hh * exp(s / lb)) * fade
	var bk := smoothstep(-(4.0 * hh + 3.0), 0.0, s)
	r.y = maxf(r.y, bk * bk * (1.0 - smoothstep(0.2 * wf, 1.1 * wf, s)) * lerpf(0.55, 1.0, u / maxf(u0, 1e-3)) * fade)
	return r


const PEAK_PSI := 0.1                  ## SB1.1: периодов - сдвиг обрушения у пика
const PEAK_H := 0.1                    ## SB1.1: доля высоты у пика (SB1.3: было 0.22)


## SB1.1: пики вдоль гребня -1..1 (как surf_peak шейдера): > 0 - волна выше и ломается раньше, к плечам - позже.
## SB5m.3: место вдоль берега - проекция места среза (мир) на перпендикуляр к направлению волн системы (как
## surf_along шейдера; было - к направлению к берегу среза: на Фудзи плечо 25 км x поворот 0.004 рад на срез = шум).
static func along(sc: Dictionary) -> float:
	var dr: Vector2 = sc["dir"]
	var pw: Vector2 = sc["pw"]
	return pw.dot(Vector2(-dr.y, dr.x))


static func peak(sc: Dictionary, t: float) -> float:
	var a := along(sc)
	var tt: float = t / sc["T"]
	return 0.6 * sin(a * 0.035 + tt * 0.031 + 0.7 * sin(a * 0.011)) + 0.4 * sin(a * 0.09 - tt * 0.047 + 1.9)


## SB1.1: фаза среза (периодов) с пиками
static func sec_psi(sc: Dictionary, t: float) -> float:
	return t / sc["T"] - sc["ph"] / TAU + PEAK_PSI * peak(sc, t)


## Волна номер n среза sc через tau с: (высота, свежая, старая пена, SB1: фронт подходящей волны - старая пена скрыта).
static func wave_at(sc: Dictionary, d: float, tau: float, n: float, pk := 0.0) -> Vector4:
	var nw: float = sc.get("nw", 4.0)
	var age_k := 1.0 - smoothstep((nw - 0.9) * sc["T"], (nw - 0.1) * sc["T"], tau)
	age_k *= smoothstep(0.0, 1.0, sc["edge"])      # SB1.1: к концам куска - на нет
	if age_k <= 0.0:
		return Vector4.ZERO
	var pw: Vector2 = sc["pw"]
	var ls: float = sc["hb"] * amp(n, pw, sc["T"], pk) * lerpf(0.15, 1.0, sc["edge"])
	var al := along(sc)
	var dw := d + (0.6 * sin(al * 0.31 + n * 1.7) + 0.4 * sin(al * 0.47 + n * 2.9)) * 0.5 * minf(ls, 1.2)
	var ts := sqrt(ls / SURF_G)
	var r := Vector3.ZERO
	var front := 0.0
	var life: float = sc["T"] * (0.14 + 0.12 * (0.5 + 0.5 * sin(0.045 * (0.8 * pw.x + 0.6 * pw.y) + 2.3 * n)))
	if sc["rec"] >= 0.0:
		var li := int(sc["rec"] + 0.5)
		var rc: Dictionary = record()["recs"][li]
		var fdt: float = rc["dt"] * ts
		var fmax: float = rc["frames"] - 1.0
		var t_rec := fmax * fdt
		var xx := d / ls
		if tau < t_rec:
			var f := tau / fdt
			var hh := hf_at(xx, f, li) * smoothstep(0.0, 0.15 * fmax, f)
			r.x = hh * ls
			r.y = sc["chaos"] * smoothstep(0.5, 0.9, hh)
			front = smoothstep(0.12, 0.45, hh)
		else:
			var tb := tau - t_rec
			var hl := hf_at(xx, fmax, li) * ls * (1.0 - smoothstep(0.0, 0.35, tb))
			var b := bore(dw, tb, float(rc["x_tip"]) * ls, float(rc["y_end"]) * 0.65 * ls, sc["xsh"], sc["db"], sc["T"], life)
			var sx: float = (d - float(rc["x_tip"]) * ls) / (1.5 * ls)
			var splash := exp(-sx * sx) * (1.0 - smoothstep(0.0, 1.2, tb))
			r = Vector3(maxf(hl, b.x), maxf(b.y, splash), b.z)
	else:
		var c0 := sqrt(1.6 * SURF_G * maxf(sc["db"], 0.1))
		var tbk: float = TBK * sc["T"]
		if tau < tbk:
			var xc := c0 * (tau - tbk)
			var q := clampf(1.0 + xc / (c0 * tbk), 0.0, 1.0)
			var hh := ls * lerpf(0.45, 0.9, q) * smoothstep(0.0, 0.35, q)
			var w := maxf(0.07 * c0 * sc["T"], 2.0 * ls)
			var s := d - xc
			var wsd := w * (1.0 - 0.55 * q) if s > 0.0 else w * (1.0 + 0.3 * q)
			var e := clampf(s / wsd, -20.0, 20.0)
			var sch := 2.0 / (exp(e) + exp(-e))
			r.x = hh * sch * sch
			front = smoothstep(0.2, 0.6, sch * sch)
			var cs := (s - 0.1 * wsd) / (0.5 * wsd)
			r.y = smoothstep(0.65, 1.0, q) * exp(-cs * cs)
		else:
			r = bore(dw, tau - tbk, 0.0, 0.8 * ls, sc["xsh"], sc["db"], sc["T"], life)
	return Vector4(r.x, r.y, r.z, front) * age_k


## Прибой в точке p моря в момент t: (высота м, свежая пена, старая пена, SB1: фронт подходящей волны) - как
## surf_eval шейдера.
func surf_eval(p: Vector2, t: float) -> Vector4:
	var o := Vector4.ZERO
	if section_count == 0:
		return o
	var u := (p - Vector2(map_rect.x, map_rect.y)) / map_rect.z
	if u.x <= 0.0 or u.y <= 0.0 or u.x >= 1.0 or u.y >= 1.0:
		return o
	for c in 2:
		var idx := _map_u(p, c)
		if idx < 0.5:
			continue
		var sc := _sec_u(idx)
		var sp: Vector2 = sc["p"]
		var d := (p - sp).dot(sc["sh"])
		var psi := sec_psi(sc, t)
		var n := floorf(psi)
		var tau: float = (psi - n) * sc["T"]
		var pk := peak(sc, t)
		for k in WAVES:
			if k >= float(sc["nw"]):
				break
			var w := wave_at(sc, d, tau + k * sc["T"], n - k, pk)
			o.x += w.x
			o.y = maxf(o.y, w.y)
			o.z = maxf(o.z, w.z)
			o.w = maxf(o.w, w.w)
	o.z *= 1.0 - o.w
	return o


## Физика: (высота м, скорость воды x, вертикальная, z) прибоя в точке p в момент t - как SurfModel::sample (C++):
## горизонтальная - мелкая вода u = eta sqrt(g / h) к берегу (глубина - от глубины линии к урезу), вертикальная -
## по времени (шаг 0.04 с).
func surf_phys(p: Vector2, t: float) -> Vector4:
	var a := _surf_hu(p, t)
	if a.x == 0.0:
		return Vector4(0.0, a.y, 0.0, a.z)
	var h0 := _surf_hu(p, t - 0.04).x
	return Vector4(a.x, a.y, (a.x - h0) / 0.04, a.z)


func _surf_hu(p: Vector2, t: float) -> Vector3:
	var o := Vector3.ZERO
	if section_count == 0:
		return o
	var u := (p - Vector2(map_rect.x, map_rect.y)) / map_rect.z
	if u.x <= 0.0 or u.y <= 0.0 or u.x >= 1.0 or u.y >= 1.0:
		return o
	for c in 2:
		var idx := _map_u(p, c)
		if idx < 0.5:
			continue
		var sc := _sec_u(idx)
		var sp: Vector2 = sc["p"]
		var sh: Vector2 = sc["sh"]
		var d := (p - sp).dot(sh)
		var psi := sec_psi(sc, t)
		var n := floorf(psi)
		var tau: float = (psi - n) * sc["T"]
		var pk := peak(sc, t)
		var hs := 0.0
		for k in WAVES:
			if k >= float(sc["nw"]):
				break
			hs += wave_at(sc, d, tau + k * sc["T"], n - k, pk).x
		var hl: float = sc["db"] * (clampf(1.0 - d / maxf(sc["xsh"], 1.0), 0.05, 1.0) if d > 0.0 else 1.0)
		var cc := sqrt(SURF_G / maxf(hl, 0.3))
		o += Vector3(hs, hs * cc * sh.x, hs * cc * sh.y)
	return o


const SWASH_LIP := 0.5                 ## толщина слоя наката на метр высоты до кромки: край тает, а не обрывается
const SWASH_MIX := 0.04               ## м: на такой разнице слоёв двух систем пена переходит с одной на другую
const SWASH_TD := 0.75                 ## доля периода: накат не дольше


## Высота взбега наката R (м) по Stockdon 2006 на пляже уклона b для волны H (м) периода t (с).
static func runup(h: float, t: float, b: float) -> float:
	var l0 := SURF_G * t * t / TAU
	return minf(1.1 * (0.35 * b * sqrt(h * l0) + 0.5 * sqrt(h * l0 * (0.563 * b * b + 0.004))), RUNUP_MAX)


const RUNUP_MAX := 1.6                 ## SB4.1: м - взбег не выше (шторм: накат полосами по траве; земля - карта 8 м)


## Накат на пляж в точке p в момент t, g - высота земли над морем (м): (слой воды над землёй м, пена) - как
## surf_swash шейдера.
func swash(p: Vector2, t: float, g: float) -> Vector2:
	var o := Vector2.ZERO
	if section_count == 0 or g < -0.5:
		return o
	var u := (p - Vector2(map_rect.x, map_rect.y)) / map_rect.z
	if u.x <= 0.0 or u.y <= 0.0 or u.x >= 1.0 or u.y >= 1.0:
		return o
	var r := record()
	for c in 2:
		var idx := _map_u(p, c)
		if idx < 0.5:
			continue
		var sc := _sec_u(idx)
		var ls0: float = sc["hb"] * lerpf(0.15, 1.0, sc["edge"])
		var tt: float = sc["T"]
		var t_brk := TBK * tt
		var xb0 := 0.0
		if sc["rec"] >= 0.0:
			var rc: Dictionary = r["recs"][mini(int(sc["rec"] + 0.5), 3)]
			t_brk = (float(rc["frames"]) - 1.0) * float(rc["dt"]) * sqrt(ls0 / SURF_G)
			xb0 = float(rc["x_tip"]) * ls0
		var x := maxf(sc["xsh"], xb0 + 1.0)
		var u0 := sqrt(clampf(1.0 - xb0 / x, 0.0, 1.0))
		var kc := sqrt(1.6 * SURF_G * maxf(sc["db"], 0.1)) / (2.0 * x)
		var t_arr := t_brk + u0 / kc
		var psi := sec_psi(sc, t - t_arr)
		var n := floorf(psi)
		var ts := (psi - n) * tt
		var h := ls0 * amp(n, sc["pw"], tt, peak(sc, t))
		var b := clampf(1.5 * sc["slope"], 0.04, 0.2)
		var rr := runup(h, tt, b)
		var td := minf(2.0 * sqrt(2.0 * SURF_G * rr) / (SURF_G * b), SWASH_TD * tt)
		if ts >= td or rr < 0.02:
			continue
		var ph := ts / td
		var zt := rr * (1.0 - (1.0 - 2.0 * ph) * (1.0 - 2.0 * ph))
		var gg := maxf(g, 0.0)
		if gg >= zt:
			continue
		var ew := smoothstep(0.0, 1.0, sc["edge"])
		var hs := minf(0.35 * rr, 0.5) * lerpf(1.0, 0.45, ph) * smoothstep(0.0, 0.08, ph) * (1.0 - smoothstep(0.85, 1.0, ph)) * ew
		var lay := minf(hs * (1.0 - gg / zt), SWASH_LIP * (zt - gg) * ew)
		var edge_f := smoothstep(0.55, 1.0, gg / zt) * (0.9 if ph < 0.5 else 0.6)
		var lace := 0.4 * smoothstep(0.45, 0.6, ph) * (1.0 - smoothstep(0.85, 1.0, ph)) * (1.0 - gg / zt)
		var fm := maxf(edge_f, lace) * ew
		# две системы волн: кромка одной под слоем другой не видна
		if c == 0 or o.x <= 0.0:
			o = Vector2(lay, fm)
		else:
			o = Vector2(maxf(o.x, lay), lerpf(o.y, fm, smoothstep(-SWASH_MIX, SWASH_MIX, lay - o.x)))
	return o
