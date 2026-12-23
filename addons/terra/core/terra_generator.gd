@tool
class_name TerraGenerator
extends RefCounted
## TS1: процедурный источник высот мира («синтетический мир» для любых масштабов). Тайлы, которых нет на диске,
## TerraWorld берёт отсюда; сохраняются, только если их изменили. Формула — native/terracore/src/terrain_gen.h
## (C++, двойная точность координат); здесь запасной путь на FastNoiseLite Godot (координаты float32: вдали от
## нуля совпадает с C++ только с допуском, см. test_generator).

## type: "noise" — синтетика (континенты, горы, холмы, детали); "island_t1" — остров T1 ship-simulator по зерну
## (TS4: TerraIslandGen, карта 10.24 км, центр острова — center_x/center_z, вне карты — глубина sea_depth),
## плюс мелкие детали detail_amp на суше (0 — точно как в ship-simulator).
const ISLAND_DEFAULTS := {"center_x": 0.0, "center_z": 0.0, "sea_depth": 60.0, "detail_amp": 1.0,
	"detail_freq": 1.0 / 60.0}

## "spectral" — хребты как волны (FFT, native/terracore/src/spectral.h): крупное — спектр (шаг хребтов
## spec_wavelength, направление spec_dir, разброс, острота гребней), мельче границы spec_split — шум: холмы на частоте
## 1/spec_split (высота — spec_mid × продолжение спектра), детали — как у синтетики; континенты — как у синтетики,
## хребты в них — по spec_mask (0 — везде, 1 — только в горах континента).
const SPECTRAL_DEFAULTS := {"continent_amp": 400.0, "mountain_amp": 0.0, "detail_amp": 3.0, "detail_freq": 1.0 / 90.0,
	"spec_amp": 1400.0, "spec_wavelength": 2000.0, "spec_split": 400.0, "spec_dir": 30.0, "spec_spread": 8.0,
	"spec_cross": 0.1, "spec_peak": 3.3, "spec_tail": 4.0, "spec_fbm": 0.25, "spec_chop": 0.6, "spec_time": 0.0,
	"spec_invert": false, "spec_mask": 0.3, "spec_period": 32000.0, "spec_n": 0, "spec_mid": 1.0}
## Ключи спектра (кисть «Хребты спектром» берёт их же).
const SPECTRAL_KEYS := ["spec_wavelength", "spec_split", "spec_dir", "spec_spread", "spec_cross", "spec_peak",
	"spec_tail", "spec_fbm", "spec_chop", "spec_time", "spec_invert", "spec_period", "spec_n"]

## Остров (любой тип): island_r > 0 — суша в круге радиуса island_r вокруг (island_cx, island_cz) с изрезанным
## берегом (island_coast — размах извилин, м), дальше — море: шельф island_shelf м у берега, к island_depth м за
## ~6 км; island_shore — ширина берега (суша плавно уходит под воду). Поверх любого генератора, на всех уровнях.
const ISLAND_MASK_DEFAULTS := {"island_r": 0.0, "island_cx": 0.0, "island_cz": 0.0, "island_shore": 2500.0,
	"island_coast": 3500.0, "island_shelf": 25.0, "island_depth": 400.0}

const DEFAULTS := {
	"type": "noise",
	"seed": 1,
	"base": 0.0,
	"continent_amp": 700.0, "continent_freq": 1.0 / 80000.0,
	"mountain_amp": 1800.0, "mountain_freq": 1.0 / 16000.0,
	"hills_amp": 80.0, "hills_freq": 1.0 / 2500.0,
	"detail_amp": 1.5, "detail_freq": 1.0 / 120.0,
}

var params := {}


static var _islands := {}          ## зерно → TerraIslandField (генерация ~1 с, один раз на процесс)
static var _islands_mutex := Mutex.new()


static func from_dict(d: Dictionary) -> TerraGenerator:
	var g := TerraGenerator.new()
	g.params = DEFAULTS.duplicate()
	if str(d.get("type", "noise")) == "island_t1":
		g.params.merge(ISLAND_DEFAULTS, true)
	elif str(d.get("type", "noise")) == "spectral":
		g.params.merge(SPECTRAL_DEFAULTS, true)
	for k in d:
		g.params[k] = d[k]
	g.params["seed"] = int(g.params["seed"])
	if g.is_spectral():
		# шум средних деталей — сразу мельче границы спектра, высота продолжает спектр
		g.params["hills_freq"] = 1.0 / maxf(1.0, float(g.params["spec_split"]))
		g.params["hills_amp"] = float(g.params["spec_mid"]) * mid_amp(g.params)
	return g


## Высота шума средних деталей, продолжающая спектр за границей spec_split: у хвоста k⁻⁴ амплитуда полосы ∝ масштабу,
## у пика — ~0.18 высоты хребтов (СКО нормированного поля).
static func mid_amp(p: Dictionary) -> float:
	var r := float(p.get("spec_split", 400.0)) / maxf(1.0, float(p.get("spec_wavelength", 2000.0)))
	return 0.18 * float(p.get("spec_amp", 1400.0)) * clampf(r, 0.0, 1.0)


func is_spectral() -> bool:
	return str(params.get("type", "noise")) == "spectral"


func to_dict() -> Dictionary:
	return params.duplicate()


func is_island() -> bool:
	return str(params.get("type", "noise")) == "island_t1"


## Остров T1 (зерно params.seed), карта поставлена центром острова в (center_x, center_z). Потокобезопасно.
func island() -> TerraIslandField:
	var s: int = params["seed"]
	_islands_mutex.lock()
	var f: TerraIslandField = _islands.get(s)
	if f == null:
		f = TerraIslandGen.generate(s)
		_islands[s] = f
	_islands_mutex.unlock()
	var o := Vector2(float(params["center_x"]), float(params["center_z"])) - f.center
	if f.origin != o:
		_islands_mutex.lock()
		f.origin = o
		_islands_mutex.unlock()
	return f


## n×n высот от глобального отсчёта (gx0, gz0) с шагом spacing. Потокобезопасно.
func heights(gx0: int, gz0: int, n: int, spacing: float) -> PackedFloat32Array:
	var h: PackedFloat32Array
	if is_island():
		h = _island_heights(gx0, gz0, n, spacing)
	else:
		var c := TerraNative.core()
		h = c.call("generate_heights", params, gx0, gz0, n, spacing) if c != null else _heights_gd(gx0, gz0, n, spacing)
	if float(params.get("island_r", 0.0)) > 0.0:
		_island_mask(h, gx0, gz0, n, spacing)
	return h


func height(x: float, z: float) -> float:
	var h: float
	if is_island():
		var f := island()
		h = f.height_at(x, z, float(params["sea_depth"]))
		h += _island_detail(x, z, h)
	else:
		var c := TerraNative.core()
		h = c.call("generate_height", params, x, z) if c != null else _h(_noises(), x, z)
	if float(params.get("island_r", 0.0)) > 0.0:
		h = island_mask_at(x, z, h)
	return h


# ---------------- маска острова (суша в круге, вокруг — море) ----------------

func _coast_noises() -> Array:
	var s: int = int(params.get("seed", 1)) + 77
	return [_mk(s, 1.0 / 9000.0, FastNoiseLite.FRACTAL_FBM, 3), _mk(s + 1, 1.0 / 2200.0, FastNoiseLite.FRACTAL_FBM, 3)]


## Радиус берега в точке (с извилинами).
func _coast_r(nz: Array, x: float, z: float) -> float:
	var a: float = nz[0].get_noise_2d(x, z) + 0.35 * nz[1].get_noise_2d(x, z)
	return float(params.get("island_r", 0.0)) + float(params.get("island_coast", 3500.0)) * a


## Высота суши h → с морем: d — расстояние за берегом (м, > 0 — в море).
func _island_blend(h: float, d: float) -> float:
	var shore: float = maxf(1.0, float(params.get("island_shore", 2500.0)))
	var shelf: float = float(params.get("island_shelf", 25.0))
	var deep: float = float(params.get("island_depth", 400.0))
	var floor_h := -(shelf + (deep - shelf) * smoothstep(0.0, 6000.0, d))
	# у берега суша опускается к воде (пляжи), в море — дно
	var w := 1.0 - smoothstep(-shore, shore * 0.25, d)
	var land := lerpf(h, minf(h, 4.0 + 0.04 * maxf(0.0, -d)), smoothstep(-shore * 1.6, 0.0, d))
	return lerpf(floor_h, land, w)


func island_mask_at(x: float, z: float, h: float) -> float:
	var cx: float = params.get("island_cx", 0.0)
	var cz: float = params.get("island_cz", 0.0)
	var r := Vector2(x - cx, z - cz).length()
	return _island_blend(h, r - _coast_r(_coast_noises(), x, z))


## Маска острова по тайлу: извилины берега — по сетке 17×17 (билинейно), внутри суши тайл не трогается.
func _island_mask(h: PackedFloat32Array, gx0: int, gz0: int, n: int, spacing: float) -> void:
	var cx: float = params.get("island_cx", 0.0)
	var cz: float = params.get("island_cz", 0.0)
	var R: float = params.get("island_r", 0.0)
	var coast: float = absf(float(params.get("island_coast", 3500.0))) * 1.35
	var shore: float = float(params.get("island_shore", 2500.0))
	var x0 := float(gx0) * spacing
	var z0 := float(gz0) * spacing
	var ext := float(n - 1) * spacing
	# ближняя и дальняя точки тайла от центра
	var nx := clampf(cx, x0, x0 + ext)
	var nzp := clampf(cz, z0, z0 + ext)
	var rmin := Vector2(nx - cx, nzp - cz).length()
	var fx := x0 if absf(x0 - cx) > absf(x0 + ext - cx) else x0 + ext
	var fz := z0 if absf(z0 - cz) > absf(z0 + ext - cz) else z0 + ext
	var rmax := Vector2(fx - cx, fz - cz).length()
	if rmax < R - coast - shore * 1.7:
		return
	if rmin > R + coast + shore + 6000.0:
		h.fill(-float(params.get("island_depth", 400.0)))     # открытое море — ровное дно
		return
	var nzs := _coast_noises()
	const G := 16
	var cr := PackedFloat32Array()
	cr.resize((G + 1) * (G + 1))
	for j in G + 1:
		for i in G + 1:
			cr[j * (G + 1) + i] = _coast_r(nzs, x0 + ext * i / G, z0 + ext * j / G)
	var k := float(G) / float(maxi(1, n - 1))
	for j in n:
		var z := z0 + float(j) * spacing
		var gj := float(j) * k
		var j0 := mini(int(gj), G - 1)
		var tj := gj - j0
		for i in n:
			var x := x0 + float(i) * spacing
			var gi := float(i) * k
			var i0 := mini(int(gi), G - 1)
			var ti := gi - i0
			var a := lerpf(cr[j0 * (G + 1) + i0], cr[j0 * (G + 1) + i0 + 1], ti)
			var b := lerpf(cr[(j0 + 1) * (G + 1) + i0], cr[(j0 + 1) * (G + 1) + i0 + 1], ti)
			var d := Vector2(x - cx, z - cz).length() - lerpf(a, b, tj)
			var idx := j * n + i
			h[idx] = _island_blend(h[idx], d)


func _noises() -> Array:
	var s: int = params["seed"]
	return [
		_mk(s, params["continent_freq"], FastNoiseLite.FRACTAL_FBM, 5),
		_mk(s + 1, params["mountain_freq"], FastNoiseLite.FRACTAL_RIDGED, 7),
		_mk(s + 2, params["hills_freq"], FastNoiseLite.FRACTAL_FBM, 5),
		_mk(s + 3, params["detail_freq"], FastNoiseLite.FRACTAL_FBM, 3),
	]


static func _mk(seed: int, freq: float, ft: int, octaves: int) -> FastNoiseLite:
	var nz := FastNoiseLite.new()
	nz.noise_type = FastNoiseLite.TYPE_SIMPLEX
	nz.seed = seed
	nz.frequency = freq
	nz.fractal_type = ft
	nz.fractal_octaves = octaves
	nz.fractal_lacunarity = 2.0
	nz.fractal_gain = 0.5
	nz.fractal_weighted_strength = 0.0
	return nz


func _h(nz: Array, x: float, z: float) -> float:
	var c: float = nz[0].get_noise_2d(x, z)
	var mask := smoothstep(0.05, 0.45, c)
	var r: float = (nz[1].get_noise_2d(x, z) + 1.0) * 0.5
	var hl: float = nz[2].get_noise_2d(x, z)
	var d: float = nz[3].get_noise_2d(x, z)
	return params["base"] + c * params["continent_amp"] + mask * r * r * params["mountain_amp"] \
			+ hl * params["hills_amp"] * (0.35 + 0.65 * (1.0 - mask)) + d * params["detail_amp"]


func _heights_gd(gx0: int, gz0: int, n: int, spacing: float) -> PackedFloat32Array:
	var nz := _noises()
	var out := PackedFloat32Array()
	out.resize(n * n)
	for j in n:
		var z := float(gz0 + j) * spacing
		for i in n:
			out[j * n + i] = _h(nz, float(gx0 + i) * spacing, z)
	return out


# ---------------- остров T1 ----------------

func _detail_params() -> Dictionary:
	return {"type": "noise", "seed": int(params["seed"]) + 31, "base": 0.0, "continent_amp": 0.0, "mountain_amp": 0.0,
		"hills_amp": 0.0, "detail_amp": float(params["detail_amp"]), "detail_freq": float(params["detail_freq"]),
		"continent_freq": 1.0 / 80000.0, "mountain_freq": 1.0 / 16000.0, "hills_freq": 1.0 / 2500.0}


func _island_detail(x: float, z: float, h: float) -> float:
	var amp := float(params["detail_amp"])
	if amp <= 0.0 or h <= 0.0:
		return 0.0
	var dg := TerraGenerator.from_dict(_detail_params())
	return dg.height(x, z) * smoothstep(0.0, 6.0, h)


func _island_heights(gx0: int, gz0: int, n: int, spacing: float) -> PackedFloat32Array:
	var f := island()
	var D := float(params["sea_depth"])
	var c := TerraNative.core()
	var out: PackedFloat32Array
	if c != null and c.has_method("sample_grid"):
		out = c.call("sample_grid", f.heights, TerraIslandField.N, TerraIslandField.CELL, f.origin.x, f.origin.y,
			TerraIslandField.EDGE_BLEND, D, gx0, gz0, n, spacing)
	else:
		out = PackedFloat32Array()
		out.resize(n * n)
		for j in n:
			for i in n:
				out[j * n + i] = f.height_at(float(gx0 + i) * spacing, float(gz0 + j) * spacing, D)
	var amp := float(params["detail_amp"])
	if amp > 0.0 and spacing < TerraIslandField.CELL:
		# детали мельче шага карты острова (10 м) — только на суше, к урезу гаснут
		var det := TerraGenerator.from_dict(_detail_params()).heights(gx0, gz0, n, spacing)
		for k in out.size():
			var h := out[k]
			if h > 0.0:
				out[k] = h + det[k] * smoothstep(0.0, 6.0, h)
	return out
