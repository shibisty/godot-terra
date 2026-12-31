@tool
class_name TerraShoreLink
extends RefCounted
## Берег: что море передаёт земле, чтобы та сама рисовала накат, плёнку воды и мокрый песок
## (addons/terra/shaders/terra_shore.gdshaderinc, TerraTerrain.set_shore). Срезы линии прибоя - из SurfZone, упакованы
## под накат: на срез 3 строки RGBAF. Набеги земли идут по тем же часам, что вода моря (SurfZone.swash).

const ROWS := 3
const TONGUE := 0.35            ## terra_shore.gdshaderinc: TERRA_SHORE_TONGUE
const CAP := 0.1                ## ...TERRA_SHORE_CAP
const RAGGED := 0.625           ## наименьший множитель высоты у неровной границы мокрого
const THIN := 0.15              ## м: толщина, на которой море у уреза проявляется полностью, если накат рисует земля

var _tex: ImageTexture
var _version := -1
var _reach := 0.0
var _params := {}


## Срезы SurfZone -> строки земли: [(T, фаза, H, уклон), (место вдоль берега, фаза высоты, задержка, связан), (хаос,
## край, 0, 0)] - функция чистая, для потока и тестов.
static func pack(sections: PackedFloat32Array, n: int, recs: Array) -> PackedFloat32Array:
	var f := PackedFloat32Array()
	f.resize(n * ROWS * 4)
	var st := SurfZone.STRIDE
	for i in n:
		var b := i * st
		var t := sections[b + 11]
		var hb := sections[b + 12]
		var db := sections[b + 13]
		var edge := sections[b + 14]
		var slope := sections[b + 15]
		var rec := sections[b + 7]
		var h := hb * lerpf(0.15, 1.0, edge)
		var t_brk := SurfZone.TBK * t
		var xb0 := 0.0
		if rec >= 0.0 and not recs.is_empty():
			var rc: Dictionary = recs[mini(int(rec + 0.5), recs.size() - 1)]
			t_brk = (float(rc["frames"]) - 1.0) * float(rc["dt"]) * sqrt(h / 9.81)
			xb0 = float(rc["x_tip"]) * h
		var x := maxf(sections[b + 18], xb0 + 1.0)
		var kc := sqrt(1.6 * 9.81 * maxf(db, 0.1)) / (2.0 * x)
		var arr := t_brk + sqrt(clampf(1.0 - xb0 / x, 0.0, 1.0)) / kc
		var pw := Vector2(sections[b + 22], sections[b + 23])
		var d := Vector2(sections[b + 8], sections[b + 9])
		var rows := [t, sections[b + 20] / TAU, h, clampf(1.5 * slope, 0.04, 0.2),
			pw.dot(Vector2(-d.y, d.x)), 0.0035 * (0.8 * pw.x + 0.6 * pw.y), arr, 1.0 if sections[b + 6] > 0.5 and i + 1 < n else 0.0,
			sections[b + 16], edge, 0.0, 0.0]
		for r in ROWS:
			for c in 4:
				f[(r * n + i) * 4 + c] = rows[r * 4 + c]
	return f


## Высота ровной кромки наката у среза i, м (без языков), и взбег этой волны: как считает земля - для тестов.
static func front(f: PackedFloat32Array, n: int, i: int, time: float) -> Vector2:
	var a0 := Vector4(f[i * 4], f[i * 4 + 1], f[i * 4 + 2], f[i * 4 + 3])
	var a1 := Vector4(f[(n + i) * 4], f[(n + i) * 4 + 1], f[(n + i) * 4 + 2], f[(n + i) * 4 + 3])
	var pk := func(t: float) -> float:
		return 0.6 * sin(a1.x * 0.035 + t * 0.031 + 0.7 * sin(a1.x * 0.011)) + 0.4 * sin(a1.x * 0.09 - t * 0.047 + 1.9)
	var ta := (time - a1.z) / a0.x
	var psi: float = ta - a0.y + SurfZone.PEAK_PSI * float(pk.call(ta))
	var nn := floorf(psi)
	var amp := clampf(_scale(nn, a1.y, a0.x) * (1.0 + SurfZone.PEAK_H * float(pk.call(time / a0.x))), 0.55, 1.15)
	var run := SurfZone.runup(a0.z * amp, a0.x, a0.w)
	var td := minf(2.0 * sqrt(2.0 * 9.81 * run) / (9.81 * a0.w), SurfZone.SWASH_TD * a0.x)
	var ph := (psi - nn) * a0.x / td
	return Vector2(run * (1.0 - (1.0 - 2.0 * ph) * (1.0 - 2.0 * ph)) if ph < 1.0 else 0.0, run)


static func _scale(n: float, al: float, t: float) -> float:
	var bn := maxf(floorf(45.0 / maxf(t, 1.0) + 0.5), 7.0)
	var blk := floorf(n / bn)
	var x := sin(fposmod(blk, 1000.0) * 78.233 + 1.31) * 43758.5453
	var r := n - blk * bn - floorf((x - floorf(x)) * (bn - 5.0))
	var sc := 0.85
	if r >= 0.0 and r < 4.0:
		sc = [1.0, 1.08, 1.15, 1.04][int(r)]
	elif r >= 4.0 and r < 6.0:
		sc = 0.7
	var y := sin(fposmod(n, 1000.0) * 12.9898) * 43758.5453
	return sc * (0.95 + 0.1 * (y - floorf(y))) * (1.0 + 0.05 * sin(al + 1.7 * n))


## Выше этого над морем, м, волны и сырость не достают (по упакованным срезам и тихому плеску).
static func reach(f: PackedFloat32Array, n: int, calm: Vector4) -> float:
	var r: float = SurfZone.runup(calm.x * 1.15, calm.y, 0.3)
	for i in n:
		r = maxf(r, SurfZone.runup(f[i * 4 + 2] * 1.15, f[i * 4], f[i * 4 + 3]))
	return (1.25 * (1.0 + TONGUE) * r + CAP) / RAGGED


## Плеск там, где прибоя нет: (высота волны м, период с, 0, 0). ДОПУЩЕНИЕ: до тихого берега доходит четверть высоты
## моря, не больше 0.25 м, с периодом 3-6 с.
static func calm_of(hs: float, t: float) -> Vector4:
	return Vector4(minf(0.25 * hs, 0.25), clampf(t, 3.0, 6.0), 0.0, 0.0)


## Параметры земли сейчас (каждый кадр).
func params(o: TerraOcean) -> Dictionary:
	var calm := calm_of(o.significant_height(), sqrt(TAU * maxf(o.sea_peak_wavelength(), 1.0) / 9.81))
	var sz: SurfZone = o.surf_zone if o.surf_zone != null and is_instance_valid(o.surf_zone) else null
	var on := sz != null and sz.active() and sz.map_texture() != null
	if on and sz.version != _version:
		_version = sz.version
		var n := sz.section_count
		var rec := SurfZone.record()
		var f := pack(sz.sections, n, rec["recs"] if rec.get("ok", false) else [])
		_reach = reach(f, n, Vector4(0.0, 4.0, 0.0, 0.0))
		var img := Image.create_from_data(n, ROWS, false, Image.FORMAT_RGBAF, f.to_byte_array())
		if _tex == null or _tex.get_width() != n:
			_tex = ImageTexture.create_from_image(img)
		else:
			_tex.update(img)
	var p := _params
	p[&"terra_shore_time"] = o.render_time()
	p[&"terra_shore_calm"] = calm
	p[&"terra_shore_reach"] = maxf(reach(PackedFloat32Array(), 0, calm), _reach if on else 0.0)
	p[&"terra_shore_surf"] = on
	if on:
		p[&"terra_shore_sec"] = _tex
		p[&"terra_shore_map"] = sz.map_texture()
		p[&"terra_shore_rect"] = sz.map_rect
	var waves: bool = o.fft_active() and o.fft.deriv_texture != null
	p[&"terra_shore_tile"] = Vector4(OceanFFT.TILE[2], OceanFFT.TILE[3], 1.0 if waves else 0.0, 0.0)
	if waves:
		p[&"terra_shore_wave"] = o.fft.deriv_texture
	var foam := OceanSurface.foam_texture()
	if foam != null:
		p[&"terra_shore_foam_tex"] = foam
	return p
