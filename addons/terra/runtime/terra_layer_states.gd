@tool
class_name TerraLayerStates
extends RefCounted
## Как материал слоя сам выглядит мокрым, сухим, замёрзшим и в снегу. Состояния берутся из его графа: узлы «Применить
## состояние» с каналами, которые понимает погода (BpStateChannels.role). Материал запекается при нескольких значениях
## канала, и из картинок получаются на каждое состояние две карты (сторона — половина карт слоя):
##   a:  RGB — прибавка цвета (sRGB, вокруг 128), A — при каком количестве место меняется, пока состояние растёт;
##   n:  RG — прибавка нормали, B — шероховатости, A — то же количество, пока состояние убывает;
## и четыре числа k: сколько от сухого цвета, нормали, шероховатости остаётся, и ширина перехода.
## Земля рисует: цвет = сухой × k + прибавка (terra_layers.gdshaderinc). Так мелкие детали каскада видны и в мокрой
## грязи, а где материал меняется первым, решает его граф. Сколько воды и снега в этом месте мира, решает погода.
##
## Стоячую воду (узел «Стоячая вода» и лужи узла «Мокро» внутри состояния) на земле ставит местность, поэтому перед
## запеканием она из графов состояний убирается (dry_graph).
## ДОПУЩЕНИЯ: высота материала от состояния не меняется; состояния запекаются по одному, друг друга не видят.

const VERSION := 1
const ROLES := [&"wet", &"dry", &"ice", &"snow"]      ## порядок — как в terra_layers.gdshaderinc
const STEPS := 6                      ## значений канала на подъём и на спад
const SUPER := 2
const MAX := 32                       ## состояний всего (terra_st_k)


## Граф состояния без стоячей воды: узел state.puddle пропускает поверхность насквозь, у state.wet нет луж.
static func dry_graph(bp: Dictionary) -> Dictionary:
	var out := bp.duplicate(true)
	var types := {}
	for n: Dictionary in out["nodes"]:
		types[n["id"]] = n["type"]
		if n["type"] == "state.wet" and n.get("props") is Dictionary:
			(n["props"] as Dictionary).erase("Puddles")
	var links: Array = []
	var source := {}                  # узел «Стоячая вода» → откуда его поверхность
	for l: Dictionary in out["links"]:
		if types.get(l["to"][0]) == "state.puddle" and l["to"][1] == "Surface":
			source[l["to"][0]] = l["from"]
	for l: Dictionary in out["links"]:
		if types.get(l["to"][0]) == "state.puddle" or (types.get(l["to"][0]) == "state.wet" and l["to"][1] in ["Puddles", "Ripples"]):
			continue
		var from: Variant = l["from"]
		var guard := 0
		while from != null and types.get(from[0]) == "state.puddle" and guard < 64:
			from = source.get(from[0]) if from[1] == "Surface" else null
			guard += 1
		if from != null:
			l["from"] = from
			links.append(l)
	out["links"] = links
	out["nodes"] = (out["nodes"] as Array).filter(func(n: Dictionary) -> bool: return n["type"] != "state.puddle")
	return out


## Код запекания материала с состояниями без стоячей воды и его каналы: {res, ids: {роль: id канала}}; пусто — своих
## состояний, понятных погоде, у материала нет.
static func compile(main: Dictionary, by_name: Dictionary, registry: BpRegistry) -> Dictionary:
	var res := BpMaterial.compile(main, registry, {"bake": true,
		"resolve": func(n: String) -> Variant:
			var b: Variant = by_name.get(n)
			if b == null:
				return null
			var kind := BpMaterial.graph_kind(b)
			return {"kind": kind, "blueprint": dry_graph(b) if kind == "state" else b}})
	if res.get("hasErrors", false):
		return {}
	var ids := {}
	for st: Dictionary in res["states"]:
		var r := BpStateChannels.role(str(st["name"]))
		if r in ROLES and not ids.has(r):
			ids[r] = st["id"]
	return {"res": res, "ids": ids} if not ids.is_empty() else {}


## Есть ли состояния слоя (m — слой в TerraLayerBake) в кэше.
static func cached(m: Dictionary) -> bool:
	return FileAccess.file_exists(_path(m))


static func _path(m: Dictionary) -> String:
	return "%s.%d.states" % [m["key"], VERSION]


## Состояния слоя: из кэша или запечь (и положить в кэш): {роль: {a, n, k, th}}.
static func of(b: TerraLayerBake, m: Dictionary) -> Dictionary:
	var path := _path(m)
	var side := (m["a"] as Image).get_width() / 2
	if FileAccess.file_exists(path):
		var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
		var d: Variant = f.get_var() if f != null else null
		if d is Dictionary:
			var got := {}
			for r: String in d:
				got[StringName(r)] = {"k": d[r]["k"], "th": d[r]["th"],
					"a": Image.create_from_data(side, side, true, Image.FORMAT_RGBA8, d[r]["a"]),
					"n": Image.create_from_data(side, side, true, Image.FORMAT_RGBA8, d[r]["n"])}
			return got
	if DisplayServer.get_name() == "headless":
		return {}
	var c := compile(m["main"], m["by_name"], BpMaterial.registry())
	var out := await bake(b, c, m["a"], m["n"]) if not c.is_empty() else {}
	var raw := {}
	for r: StringName in out:
		raw[str(r)] = {"k": out[r]["k"], "th": out[r]["th"], "a": out[r]["a"].get_data(), "n": out[r]["n"].get_data()}
	DirAccess.make_dir_recursive_absolute(TerraLayerBake.CACHE)
	var f := FileAccess.open_compressed(path + ".tmp", FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f != null:
		f.store_var(raw)
		f.close()
		DirAccess.rename_absolute(path + ".tmp", path)
	return out


## Запечь состояния слоя. b — TerraLayerBake (его запекатель и потоки), c — compile(), base_a и base_n — основные
## карты слоя с мип-уровнями. Возвращает {роль: {a, n, k, th}}; состояния, которое ничего не меняет, в ответе нет.
static func bake(b: TerraLayerBake, c: Dictionary, base_a: Image, base_n: Image) -> Dictionary:
	var size := base_a.get_width() / 2
	var bk := b.baker(c["res"], Vector3(0.0, 0.0, 1.0), size * SUPER)
	var ids: Dictionary = c["ids"]
	for st: Dictionary in c["res"]["states"]:
		bk.set_param("uState_" + str(st["id"]), 0.0)
	var dry := {"albedo": await bk.bake_image("albedo", size * SUPER), "orm": await bk.bake_image("orm", size * SUPER)}
	var out := {}
	for r: StringName in ids:
		var id: String = ids[r]
		var up: Array[Dictionary] = [dry]
		var down: Array[Dictionary] = [dry]
		for i in range(1, STEPS + 1):
			bk.set_param("uState_" + id, float(i) / STEPS)
			for rows: Array[Dictionary] in [up, down]:
				if is_same(rows, down) and i == STEPS:       # полное состояние от направления не зависит
					rows.append(up[STEPS])
					break
				bk.set_param("uTrend_" + id, 1.0 if is_same(rows, up) else -1.0)
				var row := {}
				for ch: String in ["albedo", "orm", "normal"] if i == STEPS else ["albedo", "orm"]:
					row[ch] = await bk.bake_image(ch, size * SUPER)
				rows.append(row)
		bk.set_param("uState_" + id, 0.0)
		var got := {}
		await b.parallel([func() -> void: got.merge(measure(up, down, base_a, base_n))])
		if not got.is_empty():
			out[r] = got
	return out


## Картинки одного состояния при количествах 0, 1/STEPS … 1 (up — растёт, down — убывает) → {a, n, k, th}.
static func measure(up: Array[Dictionary], down: Array[Dictionary], base_a: Image, base_n: Image) -> Dictionary:
	var full := up[-1]
	var w := base_a.get_width() / 2
	for rows: Array[Dictionary] in [up, down]:
		for row in rows:
			for ch: String in row:
				if (row[ch] as Image).get_width() > w:
					(row[ch] as Image).convert(Image.FORMAT_RGB8)
					TerraLayerBake.shrink(row[ch], (row[ch] as Image).get_width() / w)
	var tr := thresholds(up)
	if tr.is_empty():
		return {}
	var tf := thresholds(down)
	# сухие карты того же размера — первый мип-уровень основных; края плитки сводятся так же
	var d := TerraLayerBake.mip(base_a, 1).get_data()
	var dn := TerraLayerBake.mip(base_n, 1).get_data()
	var rise := Image.create_from_data(w, w, false, Image.FORMAT_L8, tr["at"])
	var fall := Image.create_from_data(w, w, false, Image.FORMAT_L8, tf["at"])
	var s := TerraLayerBake.seamless(TerraLayerBake.pack(full["albedo"], rise, 0)).get_data()
	var sn := TerraLayerBake.seamless(TerraLayerBake.pack_nrm(full["normal"], full["orm"])).get_data()
	var sf := TerraLayerBake.seamless(TerraLayerBake.pack(full["albedo"], fall, 0)).get_data()
	var k := Vector4(_slope(d, s, [0, 1, 2]), _slope(dn, sn, [0, 1]), _slope(dn, sn, [2]), 0.5 * (tr["width"] + tf["width"]))
	var a := PackedByteArray()
	var n := PackedByteArray()
	a.resize(s.size())
	n.resize(s.size())
	for i in range(0, s.size(), 4):
		a[i] = clampi(roundi((s[i] - k.x * d[i]) * 0.5) + 128, 0, 255)
		a[i + 1] = clampi(roundi((s[i + 1] - k.x * d[i + 1]) * 0.5) + 128, 0, 255)
		a[i + 2] = clampi(roundi((s[i + 2] - k.x * d[i + 2]) * 0.5) + 128, 0, 255)
		a[i + 3] = s[i + 3]
		# нормаль — вокруг нуля (127.5), шероховатость — как цвет
		n[i] = clampi(roundi(((sn[i] - 127.5) - k.y * (dn[i] - 127.5)) * 0.5) + 128, 0, 255)
		n[i + 1] = clampi(roundi(((sn[i + 1] - 127.5) - k.y * (dn[i + 1] - 127.5)) * 0.5) + 128, 0, 255)
		n[i + 2] = clampi(roundi((sn[i + 2] - k.z * dn[i + 2]) * 0.5) + 128, 0, 255)
		n[i + 3] = sf[i + 3]
	var ia := Image.create_from_data(w, w, false, Image.FORMAT_RGBA8, a)
	var inn := Image.create_from_data(w, w, false, Image.FORMAT_RGBA8, n)
	ia.generate_mipmaps()
	inn.generate_mipmaps()
	return {"a": ia, "n": inn, "k": k, "th": Vector2(tr["mean"], tf["mean"])}


## Сколько от разброса сухой карты остаётся в карте состояния: наклон прямой наименьших квадратов, 0…1.5.
static func _slope(d: PackedByteArray, s: PackedByteArray, ch: Array) -> float:
	var sxx := 0.0
	var sxy := 0.0
	var q := 0
	for c: int in ch:
		# каналы — каждый вокруг своего среднего
		var mx := 0.0
		var my := 0.0
		q = 0
		for i in range(c, d.size(), 28):
			mx += d[i]
			my += s[i]
			q += 1
		mx /= q
		my /= q
		for i in range(c, d.size(), 28):
			sxx += (d[i] - mx) * (d[i] - mx)
			sxy += (d[i] - mx) * (s[i] - my)
	return clampf(sxy / sxx, 0.0, 1.5) if sxx > q * 0.25 * ch.size() else 1.0


## Количество, при котором место меняется наполовину: {at — байты 0…255, width — полуширина перехода, mean — среднее}.
## rows — картинки при количествах 0, 1/STEPS … 1. Мера изменения — цвет и шероховатость на отрезке от первой картинки
## до последней (проекция). Место, которое не меняется, берёт среднее. Пусто — состояние поверхность не меняет.
static func thresholds(rows: Array[Dictionary]) -> Dictionary:
	var al: Array[PackedByteArray] = []
	var ro: Array[PackedByteArray] = []
	for row in rows:
		al.append((row["albedo"] as Image).get_data())
		ro.append((row["orm"] as Image).get_data())
	var last := rows.size() - 1
	var np := al[0].size() / 3
	var at := PackedByteArray()
	at.resize(np)
	var still := PackedInt32Array()
	var sum := 0.0
	var wide := 0.0
	var cnt := 0
	var a0 := al[0]
	var a1 := al[last]
	var r0 := ro[0]
	var r1 := ro[last]
	for p in np:
		var i := p * 3
		var x := a1[i] - a0[i]
		var y := a1[i + 1] - a0[i + 1]
		var z := a1[i + 2] - a0[i + 2]
		var q := r1[i + 1] - r0[i + 1]
		var l := float(x * x + y * y + z * z + q * q)
		if l < 36.0:                              # меньше 6/255 — не видно
			still.append(p)
			continue
		var prev := 0.0
		var lo := -1.0
		var mid := -1.0
		var hi := 1.0
		for j in range(1, last + 1):
			var m := 1.0
			if j < last:
				var aj := al[j]
				m = ((aj[i] - a0[i]) * x + (aj[i + 1] - a0[i + 1]) * y + (aj[i + 2] - a0[i + 2]) * z + (ro[j][i + 1] - r0[i + 1]) * q) / l
			var dm := maxf(m - prev, 1e-4)
			if lo < 0.0 and m >= 0.2:
				lo = (j - 1 + clampf((0.2 - prev) / dm, 0.0, 1.0)) / last
			if mid < 0.0 and m >= 0.5:
				mid = (j - 1 + clampf((0.5 - prev) / dm, 0.0, 1.0)) / last
			if m >= 0.8:
				hi = (j - 1 + clampf((0.8 - prev) / dm, 0.0, 1.0)) / last
				break
			prev = m
		at[p] = roundi(mid * 255.0)
		sum += mid
		wide += hi - lo
		cnt += 1
	if cnt < np / 50:
		return {}
	var mean := sum / cnt
	for p in still:
		at[p] = roundi(mean * 255.0)
	# smoothstep(c − w, c + w): от 0.2 до 0.8 — 0.852·w
	return {"at": at, "width": clampf(wide / cnt / 0.852, 0.03, 0.5), "mean": mean}
