@tool
class_name BpSoundFeed
extends RefCounted
## Пробный поток для узлов «Удары частиц»: маленькая «симуляция» - тела отпускаются на высоте над случайными
## точками вокруг слушателя, падают под действием тяжести (капли - не быстрее предельной скорости) и бьются о
## землю; каждое столкновение упаковано так, как его передали бы система частиц или игра:
## [x, y, z, скорость, масса, размер, жидкость, e], y - высота удара над ухом (земля на 1,7 м ниже).
## Порт sound-editor/src/app/feed.ts.

const DEFAULT := {"on": false, "rate": 60.0, "height": 6.0, "radius": 5.0, "mass": 0.05, "liquid": true}
const G := 9.81
const EAR := 1.7


static func revive(raw: Variant) -> Dictionary:
	var r: Dictionary = raw if raw is Dictionary else {}
	var n := func(k: String, lo: float, hi: float) -> float:
		var v: Variant = r.get(k)
		return clampf(float(v), lo, hi) if (v is float or v is int) and is_finite(float(v)) else float(DEFAULT[k])
	return {
		"on": r.get("on") == true,
		"rate": n.call("rate", 0, 5000),
		"height": n.call("height", 0.05, 50),
		"radius": n.call("radius", 0.3, 50),
		"mass": n.call("mass", 0.001, 2000),
		"liquid": r["liquid"] if r.get("liquid") is bool else DEFAULT["liquid"],
	}


## Столкновения одного кадра (dt секунд). rnd - источник [0, 1).
static func frame(s: Dictionary, dt: float, rnd: Callable = func() -> float: return randf()) -> PackedFloat32Array:
	var mean: float = s["rate"] * dt
	# число по Пуассону (Кнут; средние здесь небольшие)
	var k := 0
	if mean > 30:
		k = maxi(0, roundi(mean + sqrt(mean) * _gauss(rnd)))
	else:
		var lim := exp(-mean)
		var p := 1.0
		while true:
			p *= float(rnd.call())
			if p <= lim:
				break
			k += 1
	var out := PackedFloat32Array()
	out.resize(k * 8)
	var m: float = s["mass"] / 1000.0
	var rho := 1000.0 if s["liquid"] else 2500.0
	var D := pow((6.0 * m) / (PI * rho), 1.0 / 3.0)
	var v := sqrt(2.0 * G * float(s["height"]))
	if s["liquid"]:
		v = minf(v, maxf(0.1, 9.65 - 10.3 * exp(-0.6 * D * 1000.0)))
	for i in k:
		var r: float = s["radius"] * sqrt(float(rnd.call()))
		var a := float(rnd.call()) * PI * 2.0
		var vi := v * (0.9 + 0.2 * float(rnd.call()))
		var vals := [r * sin(a), -EAR, -r * cos(a), vi, m, D, 1.0 if s["liquid"] else 0.0, 0.0 if s["liquid"] else 0.4]
		for j in 8:
			out[i * 8 + j] = vals[j]
	return out


static func _gauss(rnd: Callable) -> float:
	return sqrt(-2.0 * log(maxf(float(rnd.call()), 1e-12))) * cos(2.0 * PI * float(rnd.call()))
