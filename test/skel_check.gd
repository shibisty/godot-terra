extends SceneTree
## F4: скелет — LOD 0 и 1 совпадают (ствол, ветви 1–2); правка точки двигает ветку и её дочерние.
func _init() -> void:
	var sp := TerraPlantLab.spec(OS.get_environment("SP") if OS.get_environment("SP") != "" else "oak")
	for lod in [0, 1, 2]:
		var d := TerraPlantLab.to_native(sp, 0.8, 1.0, 3, lod, {"skeleton": true})
		var r: Dictionary = TerraNative.core().call("plant_generate", d)
		var sk: Array = r["skeleton"]
		var by := {}
		var cnt := [0, 0, 0, 0]
		for s in sk:
			by[int(s["key"])] = s
			if not s["root"]:
				cnt[int(s["level"])] += 1
		print("lod ", lod, " stems ", cnt, " roots ", sk.filter(func(s): return s["root"]).size())
		set_meta("lod%d" % lod, by)
	var a: Dictionary = get_meta("lod0")
	for lod in [1, 2]:
		var b: Dictionary = get_meta("lod%d" % lod)
		var same := [0, 0, 0, 0]
		var tot := [0, 0, 0, 0]
		var maxd := [0.0, 0.0, 0.0, 0.0]
		var ds := [[], [], [], []]
		for k in a:
			var s: Dictionary = a[k]
			var lv := int(s["level"])
			if s["root"]:
				continue
			tot[lv] += 1
			if b.has(k):
				same[lv] += 1
				var c0: PackedFloat32Array = s["ctrl"]
				var c1: PackedFloat32Array = b[k]["ctrl"]
				var e0 := Vector3(c0[c0.size() - 4], c0[c0.size() - 3], c0[c0.size() - 2])
				var e1 := Vector3(c1[c1.size() - 4], c1[c1.size() - 3], c1[c1.size() - 2])
				maxd[lv] = maxf(maxd[lv], e0.distance_to(e1))
				ds[lv].append(e0.distance_to(e1) / maxf(0.01, Vector3(c0[1], c0[2], c0[3]).distance_to(e0)))
		print("lod0 vs ", lod, ": matched ", same, " of ", tot, " tip max dist ", maxd)
		for lv in 4:
			var q: Array = ds[lv]
			q.sort()
			if not q.is_empty():
				print("  level ", lv, " rel tip err median ", snappedf(q[q.size() / 2], 0.001), " p90 ", snappedf(q[int(q.size() * 0.9)], 0.001))
	# правка: средняя точка ветви 1-го уровня — на 1 м вверх рамки; её дочерние сдвигаются, чужие — нет
	var k1 := 0
	for k in a:
		if int(a[k]["level"]) == 1 and not a[k]["root"]:
			k1 = k
			break
	var c0: PackedFloat32Array = a[k1]["ctrl"]
	var mid := (c0.size() / 5) / 2
	var tmid := c0[mid * 5]
	var d := TerraPlantLab.to_native(sp, 0.8, 1.0, 3, 0, {"skeleton": true, "edits": [{"key": k1, "t": tmid, "kind": 0, "d": Vector3(0, 1, 0)}]})
	var r: Dictionary = TerraNative.core().call("plant_generate", d)
	var by := {}
	for s in r["skeleton"]:
		by[int(s["key"])] = s
	var c1: PackedFloat32Array = by[k1]["ctrl"]
	var p0 := Vector3(c0[mid * 5 + 1], c0[mid * 5 + 2], c0[mid * 5 + 3])
	var p1 := Vector3(c1[mid * 5 + 1], c1[mid * 5 + 2], c1[mid * 5 + 3])
	var fr: Basis = a[k1]["frame"]
	print("edit key ", k1, " t ", tmid, " moved ", p0.distance_to(p1), " expected ", (fr * Vector3(0, 1, 0)).length(), " flag ", c1[mid * 5 + 4])
	var moved_child := 0
	var moved_other := 0
	var nchild := 0
	for k in a:
		if not by.has(k) or a[k]["root"]:
			continue
		var q0: PackedFloat32Array = a[k]["ctrl"]
		var q1: PackedFloat32Array = by[k]["ctrl"]
		var dd := Vector3(q0[1], q0[2], q0[3]).distance_to(Vector3(q1[1], q1[2], q1[3]))
		if int(a[k]["parent"]) == k1:
			nchild += 1
			if dd > 0.05:
				moved_child += 1
		elif k != k1 and int(a[k]["level"]) == 1 and dd > 0.01:
			moved_other += 1
	print("children ", nchild, " moved ", moved_child, "; other level-1 moved ", moved_other)
	# удалить точку и добавить
	d = TerraPlantLab.to_native(sp, 0.8, 1.0, 3, 0, {"skeleton": true, "edits": [{"key": k1, "t": tmid, "kind": 2},
		{"key": k1, "t": tmid * 0.5, "kind": 1, "d": Vector3(0.5, 0, 0)}]})
	r = TerraNative.core().call("plant_generate", d)
	for s in r["skeleton"]:
		if int(s["key"]) == k1:
			print("after del+add: points ", (s["ctrl"] as PackedFloat32Array).size() / 5, " (was ", c0.size() / 5, ")")
	quit()
