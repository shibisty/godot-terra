@tool
class_name BpParticleSph
extends RefCounted
## SPH (гидродинамика сглаженных частиц) на процессоре, два вида:
##  - `fluid`: слабосжимаемая SPH (WCSPH). Давление по Тэйту с γ = 1 (p = k·(ρ/ρ0 − 1), как в Splash), ядра
##    Мюллера 2003 (poly6 - плотность, градиент spiky - давление, лапласиан вязкости), сцепление как в Galaxy
##    Engine, сглаживание скорости XSPH;
##  - `fire`: то же ядро для горячего газа: температура и топливо у частиц, расширение (ρ0·T_amb/T), плавучесть
##    B·(1 − T_amb/T), теплообмен с соседями через лапласиан SPH, остывание (Ньютон + излучение (T−Ta)⁴), горение
##    топлива выше точки воспламенения, остывание на краю облака, удержание вихрей f = ε(N × ω).
## Соседи: равномерная хеш-сетка с сортировкой подсчётом, пересобирается каждый подшаг.
##
## Порт particles-sytem/src/sim/SPH.ts: те же формулы и порядок. GDScript много медленнее JavaScript: тысячи
## частиц SPH здесь считаются в десятки раз дольше, чем в вебе.

const MAXN := 48

const DEFAULTS := {
	"mode": "fluid", "h": 0.12, "spacing": 0.06, "stiffness": 60.0, "viscosity": 0.02, "gravity": 9.81, "cohesion": 0.0,
	"xsph": 0.05, "substeps": 3, "restScale": 1.0, "negativePressure": 0.0, "ambient": 300.0, "buoyancy": 6.0,
	"cooling": 0.6, "radiativeCooling": 0.8, "maxTemp": 2500.0, "diffusion": 0.002, "vorticity": 0.6, "expansion": 1.0,
	"ignition": 600.0, "burnRate": 1.2, "heatRelease": 1500.0, "airDrag": 0.4, "entrainment": 0.0,
}

var cfg := DEFAULTS.duplicate()
var rho0 := 1.0
var _poly6 := 0.0
var _spiky_g := 0.0
var _visc_l := 0.0
var _cap := 0
var fx := PackedFloat32Array()
var fy := PackedFloat32Array()
var fz := PackedFloat32Array()
var _nbr := PackedInt32Array()
var _nbr_n := PackedInt32Array()
var _wx := PackedFloat32Array()
var _wy := PackedFloat32Array()
var _wz := PackedFloat32Array()
var _dt := PackedFloat32Array()
var _keys := PackedInt32Array()
var _sorted := PackedInt32Array()
var _start := PackedInt32Array()
var _mask := 0
## Среднее число соседей (для статистики).
var avg_neighbors := 0.0
## Считать на C++ (GDExtension `BpSphNative`, если собран; см. particles_native.bat). Результат тот же бит в бит.
static var use_native := true
var _native: Object = null


func configure(p_cfg: Dictionary) -> void:
	cfg = DEFAULTS.duplicate()
	cfg.merge(p_cfg, true)
	var h := maxf(1e-3, float(cfg["h"]))
	_poly6 = 315.0 / (64.0 * PI * pow(h, 9))
	_spiky_g = -45.0 / (PI * pow(h, 6))
	_visc_l = 45.0 / (PI * pow(h, 6))
	# плотность покоя: плотность частицы внутри полной кубической решётки с шагом spacing (масса 1)
	var s := maxf(1e-3, float(cfg["spacing"]))
	var n := ceili(h / s)
	var rho := 0.0
	var h2 := h * h
	for i in range(-n, n + 1):
		for j in range(-n, n + 1):
			for k in range(-n, n + 1):
				var r2 := (i * i + j * j + k * k) * s * s
				if r2 < h2:
					var d := h2 - r2
					rho += _poly6 * d * d * d
	rho0 = rho * float(cfg["restScale"])
	_native = null
	if use_native and ClassDB.class_exists("BpSphNative"):
		_native = ClassDB.instantiate("BpSphNative")
		var c := cfg.duplicate()
		c["rho0"] = rho0
		c["poly6"] = _poly6
		c["spiky_g"] = _spiky_g
		c["visc_l"] = _visc_l
		c["h"] = h
		_native.configure(c)


## Считается ли на C++.
func native() -> bool:
	return _native != null


func _ensure(n: int) -> void:
	if n <= _cap:
		return
	var pow2 := 1
	while pow2 < n:
		pow2 <<= 1
	var cap := maxi(256, pow2)
	_cap = cap
	for a in ["fx", "fy", "fz", "_wx", "_wy", "_wz", "_dt"]:
		var arr := PackedFloat32Array()
		arr.resize(cap)
		set(a, arr)
	_nbr.resize(cap * MAXN)
	_nbr_n.resize(cap)
	_keys.resize(cap)
	_sorted.resize(cap)
	_mask = cap * 2 - 1
	_start.resize(_mask + 2)


func _hash(ix: int, iy: int, iz: int) -> int:
	return ((ix * 73856093) ^ (iy * 19349663) ^ (iz * 83492791)) & _mask


## Хеш-сетка и списки соседей (j ≠ i, r < h).
func _neighbors(S: BpParticleSet) -> void:
	var N := S.count
	var h := float(cfg["h"])
	var inv := 1.0 / h
	var h2 := h * h
	var px := S.px
	var py := S.py
	var pz := S.pz
	var start := _start
	var keys := _keys
	var sorted := _sorted
	var nbr := _nbr
	start.fill(0)
	for i in N:
		var k := _hash(floori(px[i] * inv), floori(py[i] * inv), floori(pz[i] * inv))
		keys[i] = k
		start[k + 1] += 1
	for k in range(1, start.size()):
		start[k] += start[k - 1]
	var cursor := start.duplicate()
	for i in N:
		sorted[cursor[keys[i]]] = i
		cursor[keys[i]] += 1
	var total := 0
	for i in N:
		var cx := floori(px[i] * inv)
		var cy := floori(py[i] * inv)
		var cz := floori(pz[i] * inv)
		var c := 0
		var base := i * MAXN
		var xi := px[i]
		var yi := py[i]
		var zi := pz[i]
		var dx := -1
		while dx <= 1 and c < MAXN:
			var dy := -1
			while dy <= 1 and c < MAXN:
				var dz := -1
				while dz <= 1 and c < MAXN:
					var k := _hash(cx + dx, cy + dy, cz + dz)
					var s := start[k]
					var e := start[k + 1]
					while s < e:
						var j := sorted[s]
						s += 1
						if j == i:
							continue
						var ex := px[j] - xi
						var ey := py[j] - yi
						var ez := pz[j] - zi
						if ex * ex + ey * ey + ez * ez < h2:
							nbr[base + c] = j
							c += 1
							if c >= MAXN:
								break
					dz += 1
				dy += 1
			dx += 1
		_nbr_n[i] = c
		total += c
	avg_neighbors = float(total) / N if N else 0.0


## Подшаг: плотность и давление в S.dens / S.press, ускорения SPH в fx/fy/fz; у огня - ещё температура и топливо.
## Интегрирует эмиттер.
func compute(S: BpParticleSet, dt: float) -> void:
	var N := S.count
	if _native != null:
		# C++ возвращает новые массивы (те же длины): подменяем их в наборе частиц
		_native.compute(S.px, S.py, S.pz, S.vx, S.vy, S.vz, S.temp, S.fuel, N, dt)
		S.vx = _native.get_vx()
		S.vy = _native.get_vy()
		S.vz = _native.get_vz()
		S.temp = _native.get_temp()
		S.fuel = _native.get_fuel()
		S.dens = _native.get_dens()
		S.press = _native.get_press()
		fx = _native.get_fx()
		fy = _native.get_fy()
		fz = _native.get_fz()
		avg_neighbors = _native.get_avg_neighbors()
		return
	_ensure(N)
	if not N:
		return
	_neighbors(S)
	var px := S.px
	var py := S.py
	var pz := S.pz
	var vx := S.vx
	var vy := S.vy
	var vz := S.vz
	var dens := S.dens
	var press := S.press
	var temp := S.temp
	var fuel := S.fuel
	var h := float(cfg["h"])
	var h2 := h * h
	var poly6 := _poly6
	var spiky_g := _spiky_g
	var visc_l := _visc_l
	var nbr := _nbr
	var nbr_n := _nbr_n
	var fire: bool = cfg["mode"] == "fire"
	var k := float(cfg["stiffness"])
	var neg_p := float(cfg["negativePressure"])
	var t_amb := maxf(1.0, float(cfg["ambient"]))
	var expansion := float(cfg["expansion"])

	# --- плотность и давление (Тэйт, γ = 1)
	var self_w := poly6 * h2 * h2 * h2
	for i in N:
		var rho := self_w
		var xi := px[i]
		var yi := py[i]
		var zi := pz[i]
		var b := i * MAXN
		for c in nbr_n[i]:
			var j := nbr[b + c]
			var ex := px[j] - xi
			var ey := py[j] - yi
			var ez := pz[j] - zi
			var d := h2 - (ex * ex + ey * ey + ez * ez)
			if d > 0:
				rho += poly6 * d * d * d
		dens[i] = rho
		var r0 := rho0
		if fire and expansion > 0:
			var T := maxf(t_amb, temp[i])
			r0 = rho0 * (1 - expansion + expansion * (t_amb / T))
		var p := k * (rho - r0)
		if p < 0:
			p *= neg_p
		press[i] = p

	# --- силы
	var ffx := fx
	var ffy := fy
	var ffz := fz
	var wxa := _wx
	var wya := _wy
	var wza := _wz
	var dta := _dt
	var visc := float(cfg["viscosity"])
	var coh := float(cfg["cohesion"])
	var need_vort: bool = fire and float(cfg["vorticity"]) > 0
	var diff := float(cfg["diffusion"])
	var gravity := float(cfg["gravity"])
	for i in N:
		var xi := px[i]
		var yi := py[i]
		var zi := pz[i]
		var vxi := vx[i]
		var vyi := vy[i]
		var vzi := vz[i]
		var ri := dens[i]
		var pi_ := press[i] / (ri * ri)
		var ax := 0.0
		var ay := 0.0
		var az := 0.0
		var wx := 0.0
		var wy := 0.0
		var wz := 0.0
		var dT := 0.0
		var b := i * MAXN
		for c in nbr_n[i]:
			var j := nbr[b + c]
			var ex := xi - px[j]
			var ey := yi - py[j]
			var ez := zi - pz[j]
			var r2 := ex * ex + ey * ey + ez * ez
			if r2 >= h2:
				continue
			var r := sqrt(r2)
			if r == 0:
				r = 1e-6
			var rj := dens[j]
			var hr := h - r
			# ∇W = spikyG·(h−r)²·r̂
			var g := (spiky_g * hr * hr) / r
			var gx := g * ex
			var gy := g * ey
			var gz := g * ez
			var pt := pi_ + press[j] / (rj * rj)
			ax -= pt * gx
			ay -= pt * gy
			az -= pt * gz
			# вязкость: ν Σ m (vj − vi)/ρj ∇²W
			var lv := (visc * visc_l * hr) / rj
			var dvx := vx[j] - vxi
			var dvy := vy[j] - vyi
			var dvz := vz[j] - vzi
			ax += lv * dvx
			ay += lv * dvy
			az += lv * dvz
			if coh > 0:
				# ядро сцепления Galaxy Engine: (1−q)(0.5−q)²·30/(πh²) - стягивает соседей
				var q := r / h
				var ck := (coh * (1 - q) * (0.5 - q) * (0.5 - q) * 30) / (PI * h2 * rho0)
				ax -= (ck * ex) / r
				ay -= (ck * ey) / r
				az -= (ck * ez) / r
			if fire:
				# ω = Σ m/ρj (vj − vi) × ∇W
				if need_vort:
					var s := 1.0 / rj
					wx += s * (dvy * gz - dvz * gy)
					wy += s * (dvz * gx - dvx * gz)
					wz += s * (dvx * gy - dvy * gx)
				if diff > 0:
					dT += ((diff * visc_l * hr) / rj) * (temp[j] - temp[i])
		ffx[i] = ax
		ffy[i] = ay - gravity
		ffz[i] = az
		if fire:
			wxa[i] = wx
			wya[i] = wy
			wza[i] = wz
			dta[i] = dT

	if not fire:
		if float(cfg["xsph"]) > 0:
			_xsph(S)
		return

	# --- удержание вихрей: η = Σ m/ρj |ωj| ∇W, N = η/|η|, f = ε (N × ω)
	if need_vort:
		var eps := float(cfg["vorticity"])
		for i in N:
			var ex := 0.0
			var ey := 0.0
			var ez := 0.0
			var xi := px[i]
			var yi := py[i]
			var zi := pz[i]
			var b := i * MAXN
			var wi := sqrt(wxa[i] * wxa[i] + wya[i] * wya[i] + wza[i] * wza[i])
			for c in nbr_n[i]:
				var j := nbr[b + c]
				var dx := xi - px[j]
				var dy := yi - py[j]
				var dz := zi - pz[j]
				var r2 := dx * dx + dy * dy + dz * dz
				if r2 >= h2:
					continue
				var r := sqrt(r2)
				if r == 0:
					r = 1e-6
				var hr := h - r
				var g := (spiky_g * hr * hr) / r
				var wj := sqrt(wxa[j] * wxa[j] + wya[j] * wya[j] + wza[j] * wza[j])
				var s := (wj - wi) / dens[j]
				ex += s * g * dx
				ey += s * g * dy
				ez += s * g * dz
			var length := sqrt(ex * ex + ey * ey + ez * ez)
			if length > 1e-6:
				var nx := ex / length
				var ny := ey / length
				var nz := ez / length
				ffx[i] += eps * (ny * wza[i] - nz * wya[i])
				ffy[i] += eps * (nz * wxa[i] - nx * wza[i])
				ffz[i] += eps * (nx * wya[i] - ny * wxa[i])

	# --- плавучесть, сопротивление, тепло
	var B := float(cfg["buoyancy"])
	var drag := float(cfg["airDrag"])
	var mean_rho := 0.0
	for i in N:
		mean_rho += dens[i]
	mean_rho = mean_rho / N
	if mean_rho == 0 or is_nan(mean_rho):
		mean_rho = 1.0
	var t_max := maxf(t_amb + 1, float(cfg["maxTemp"]))
	var ignition := float(cfg["ignition"])
	var burn_rate := float(cfg["burnRate"])
	var heat := float(cfg["heatRelease"])
	var cooling := float(cfg["cooling"])
	var entrain := float(cfg["entrainment"])
	var radiative := float(cfg["radiativeCooling"])
	for i in N:
		var T := maxf(1.0, temp[i])
		ffy[i] += B * (1 - t_amb / T)
		ffx[i] -= drag * vx[i]
		ffy[i] -= drag * vy[i]
		ffz[i] -= drag * vz[i]
		var t := T + dta[i] * dt
		# горение
		if fuel[i] > 0 and t > ignition:
			var burn := minf(fuel[i], burn_rate * dt)
			fuel[i] -= burn
			t += heat * burn
		# остывание: Ньютон + излучение ((T−Ta)/(Tmax−Ta))⁴ + подмешивание воздуха на краю облака
		var x := (t - t_amb) / (t_max - t_amb)
		var exposed := 1 - minf(1.0, dens[i] / mean_rho)
		t -= ((cooling + entrain * exposed) * (t - t_amb) + radiative * x * x * x * x * (t_max - t_amb)) * dt
		temp[i] = minf(t_max * 1.5, maxf(t_amb * 0.5, t))


## XSPH: скорость тянется к средней по соседству (связность, меньше шума).
func _xsph(S: BpParticleSet) -> void:
	var N := S.count
	var eps := float(cfg["xsph"])
	var px := S.px
	var py := S.py
	var pz := S.pz
	var vx := S.vx
	var vy := S.vy
	var vz := S.vz
	var dens := S.dens
	var h2 := float(cfg["h"]) * float(cfg["h"])
	var poly6 := _poly6
	var dvx := _wx
	var dvy := _wy
	var dvz := _wz
	var nbr := _nbr
	var nbr_n := _nbr_n
	for i in N:
		var sx := 0.0
		var sy := 0.0
		var sz := 0.0
		var b := i * MAXN
		for c in nbr_n[i]:
			var j := nbr[b + c]
			var ex := px[j] - px[i]
			var ey := py[j] - py[i]
			var ez := pz[j] - pz[i]
			var d := h2 - (ex * ex + ey * ey + ez * ez)
			if d <= 0:
				continue
			var w := (poly6 * d * d * d * 2) / (dens[i] + dens[j])
			sx += w * (vx[j] - vx[i])
			sy += w * (vy[j] - vy[i])
			sz += w * (vz[j] - vz[i])
		dvx[i] = sx
		dvy[i] = sy
		dvz[i] = sz
	for i in N:
		vx[i] += eps * dvx[i]
		vy[i] += eps * dvy[i]
		vz[i] += eps * dvz[i]
