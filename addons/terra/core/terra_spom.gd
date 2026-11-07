class_name TerraSpom
extends RefCounted
## VP11: параллакс с самозатенением (SPOM) на ЦП — тот же счёт, что в шейдерах рельефа (terra_terrain.gdshader,
## блок «VP11: параллакс с самозатенением», tpom_h) и коры (terra_plant_bark.gdshader, bark_spom): для тестов и
## оценок. Высота h(P) — 0..1 (1 — верх рельефа), глубина рельефа depth, м; n — нормаль поверхности, V — к глазу,
## L — к солнцу (единичные).


## Поиск пересечения луча взгляда с картой высот: шаги по углу (сверху 6, под острым углом до steps), сдвиг в
## касательной плоскости не больше 1.5 глубины, деление пополам (bisect раз). → {"p": точка выборки, "t": глубина
## пересечения (доля depth), "depth": глубина с гашением по углу}.
static func trace(h: Callable, p: Vector3, n: Vector3, V: Vector3, depth: float, steps: int, bisect := 5) -> Dictionary:
	var cv := V.dot(n)
	var d := depth * smoothstep(0.05, 0.25, cv)
	if d <= 1e-4:
		return {"p": p, "t": 0.0, "depth": d}
	var tv := -(V - n * cv) / maxf(cv, 0.05)
	if tv.length() > 1.5:
		tv *= 1.5 / tv.length()
	var s3 := tv * d
	var ns := int(lerpf(float(steps), 6.0, clampf(cv, 0.0, 1.0)))
	var stp := 1.0 / float(maxi(ns, 1))
	var lo := 0.0
	var hi := 0.0
	var hit := false
	for i in range(1, ns + 1):
		var ld := float(i) * stp
		if 1.0 - float(h.call(p + s3 * ld)) <= ld:
			lo = ld - stp
			hi = ld
			hit = true
			break
	if not hit:
		return {"p": p, "t": 0.0, "depth": d}
	for k in bisect:
		var mid := (lo + hi) * 0.5
		if 1.0 - float(h.call(p + s3 * mid)) <= mid:
			hi = mid
		else:
			lo = mid
	var th := (lo + hi) * 0.5
	return {"p": p + s3 * th, "t": th, "depth": d}


## Самозатенение точки ph на глубине th (доля depth): луч к солнцу L до выхода наверх (сдвиг на единицу подъёма — не
## больше 4 глубин), мягкий край — проникновение на soft глубины (кора — 0.12, рельеф — 0.06), дальние заслоны слабее.
## → множитель света 0..1.
static func shadow(h: Callable, ph: Vector3, th: float, n: Vector3, L: Vector3, depth: float, steps: int, strength := 1.0,
		soft := 0.12) -> float:
	var cl := L.dot(n)
	if strength <= 0.0 or th <= 0.02 or cl <= 0.02:
		return 1.0
	var tl := (L - n * cl) / cl
	if tl.length() > 4.0:
		tl *= 4.0 / tl.length()
	var occ := 0.0
	var nsh := maxi(steps, 1)
	for i in range(1, nsh + 1):
		var u := th * float(i) / float(nsh)
		var sd := 1.0 - float(h.call(ph + tl * depth * u))
		occ = maxf(occ, clampf((th - u - sd) / soft, 0.0, 1.0) * (1.0 - 0.5 * float(i - 1) / float(nsh)))
	return 1.0 - occ * strength * smoothstep(0.02, 0.15, cl)
