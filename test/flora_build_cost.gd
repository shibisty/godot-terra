extends SceneTree
## VP8: цена сборки флоры острова — по видам правил «island» (presets/flora.json): древесные — варианты правил
## (сетки LOD 0–2 генератором TerraPlantLab и воксели TerraPlantVoxels, как TerraFloraTrees), травы — варианты зоны
## флоры (LOD 0–2, как TerraGrass). По виду: время генератора и сборки (мс, один поток), треугольники LOD 0 / 1 / 2,
## память сеток (вершина ~104 байта + индексы) и вокселей (текстуры уровней). Итог — сумма (в игре сборка идёт в
## потоках WorkerThreadPool: стена ≈ сумма / ядер). Без окна:
##   godot --headless --path . -s test/flora_build_cost.gd [-- species=oak,spruce]

func _init() -> void:
	var only := []
	for a in OS.get_cmdline_user_args():
		if a.begins_with("species="):
			only = Array(a.substr(8).split(","))
	var r := TerraFloraRules.load_preset("island")
	var tot := {"gen": 0.0, "fin": 0.0, "vox": 0.0, "mesh": 0, "voxb": 0, "n": 0}
	print("вид                 форма  вар  ген, мс  сборка, мс  воксели, мс   треуг. LOD 0 / 1 / 2       сетки, МБ  воксели, КБ")
	for sp in r.species:
		var sid: String = sp["id"]
		if not only.is_empty() and not sid in only:
			continue
		var spec := TerraPlantLab.spec(sid)
		var vs: Array = sp["variants"]
		if sp["form"] == "herb":
			vs = []
			for vi in r.herb_variants:
				vs.append({"age": lerpf(float(r.herb_age[0]), float(r.herb_age[1]), (vi + 0.5) / r.herb_variants),
					"vitality": float(r.herb_vitality[1]), "seed": 11 + vi * 97})
		var g := 0.0
		var fn := 0.0
		var vx := 0.0
		var mb := 0
		var vb := 0
		var tris := [0, 0, 0]
		for v in vs:
			var raws := []
			for lod in 3:
				var t0 := Time.get_ticks_usec()
				raws.append(TerraPlantLab.generate_raw(spec, v["age"], v["vitality"], v["seed"], lod, {"no_near_needles": true}))
				g += (Time.get_ticks_usec() - t0) / 1000.0
			var m0: Mesh = null
			for lod in 3:
				if (raws[lod] as Dictionary).is_empty():
					continue
				var t1 := Time.get_ticks_usec()
				var m := TerraPlantLab.finish(spec, raws[lod], v["age"], v["vitality"], v["seed"], {})
				fn += (Time.get_ticks_usec() - t1) / 1000.0
				var st: Dictionary = m["stats"]
				tris[lod] += int(st.get("tris", 0))
				mb += int(st.get("verts", 0)) * 104 + int(st.get("tris", 0)) * 12
				if lod == 0:
					m0 = m["mesh"]
			if sp["form"] != "herb" and m0 != null and TerraPlantVoxels.available():
				var t2 := Time.get_ticks_usec()
				var atl := TerraPlantVoxels.atlas_inputs(TerraPlantVoxels.mesh_materials(m0))
				var vox := TerraPlantVoxels.voxelize(TerraPlantVoxels.surfaces_input(raws[0], atl))
				var b := TerraPlantVoxels.build(vox, TerraPlantVoxels.mesh_materials(m0), tris[2] * 4 / maxi(1, vs.size()))
				vx += (Time.get_ticks_usec() - t2) / 1000.0
				vb += int(b.get("bytes", 0))
		var nv := maxi(1, vs.size())
		print("%-18s %6s %4d %8.0f %11.0f %12.0f   %7d / %5d / %5d   %9.1f %11.0f" % [sid, sp["form"], vs.size(), g, fn, vx,
			tris[0] / nv, tris[1] / nv, tris[2] / nv, mb / 1048576.0, vb / 1024.0])
		tot["gen"] += g
		tot["fin"] += fn
		tot["vox"] += vx
		tot["mesh"] += mb
		tot["voxb"] += vb
		tot["n"] += vs.size()
	print("всего: вариантов %d, генератор %.1f с, сборка %.1f с, воксели %.1f с (один поток), сетки %.0f МБ, воксели %.1f МБ; ОЗУ процесса %.0f МБ" % [
		tot["n"], tot["gen"] / 1000.0, tot["fin"] / 1000.0, tot["vox"] / 1000.0, tot["mesh"] / 1048576.0,
		tot["voxb"] / 1048576.0, OS.get_static_memory_usage() / 1048576.0])
	quit()
