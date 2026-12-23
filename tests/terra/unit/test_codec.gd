extends "res://tests/terra/framework/test_case.gd"
## TS1: кодек высот (квантование, предсказание, плоскости байтов, пустоты), пирамида (децимация), min/max;
## C++ (terracore) и GDScript дают побитово одно и то же.

const N := 257


static func _field(n: int, seed: int, with_void := false) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var h := PackedFloat32Array()
	h.resize(n * n)
	for j in n:
		for i in n:
			h[j * n + i] = 300.0 + 120.0 * sin(i * 0.031 + seed) * cos(j * 0.022) + rng.randf_range(-0.3, 0.3)
	if with_void:
		for k in 500:
			h[rng.randi_range(0, n * n - 1)] = NAN
		for j in range(10, 40):
			for i in range(100, 160):
				h[j * n + i] = NAN
	return h


func after_each() -> void:
	TerraNative.force_gdscript = false


func _roundtrip(gd: bool) -> void:
	TerraNative.force_gdscript = gd
	var h := _field(N, 3, true)
	var q := 0.001
	var enc := TerraNative.encode_heights(h, N, q)
	var dec := TerraNative.decode_heights(enc, N, q)
	assert_eq(dec.size(), N * N)
	var worst := 0.0
	var voids_ok := true
	for i in h.size():
		if is_nan(h[i]) != is_nan(dec[i]):
			voids_ok = false
		elif not is_nan(h[i]):
			worst = maxf(worst, absf(h[i] - dec[i]))
	assert_true(voids_ok, "voids in the same places")
	assert_lt(worst, q * 0.5 + 1e-4, "error within half a quantum (%s)" % ("gd" if gd else "native"))


func test_roundtrip_gdscript() -> void:
	_roundtrip(true)


func test_roundtrip_native() -> void:
	if not TerraNative.has_native():
		skip("terracore not loaded")
		return
	_roundtrip(false)


func test_clamp_and_damaged() -> void:
	TerraNative.force_gdscript = true
	var h := PackedFloat32Array()
	h.resize(9)
	h.fill(0.0)
	h[0] = 1.0e9
	h[1] = -1.0e9
	var dec := TerraNative.decode_heights(TerraNative.encode_heights(h, 3, 0.001), 3, 0.001)
	assert_near(dec[0], TerraCodec.QMAX * 0.001, 1.0, "clamped to +QMAX")
	assert_near(dec[1], -TerraCodec.QMAX * 0.001, 1.0, "clamped to -QMAX")
	assert_eq(TerraNative.decode_heights(PackedByteArray([0, 1, 2]), 3, 0.001).size(), 0, "damaged - empty")


func test_native_parity() -> void:
	if not TerraNative.has_native():
		skip("terracore not loaded")
		return
	for with_void in [false, true]:
		var h := _field(N, 11, with_void)
		TerraNative.force_gdscript = true
		var a := TerraNative.encode_heights(h, N, 0.001)
		var mm_a := TerraNative.min_max(h)
		TerraNative.force_gdscript = false
		var b := TerraNative.encode_heights(h, N, 0.001)
		var mm_b := TerraNative.min_max(h)
		assert_true(a == b, "encode bit-identical (void %s)" % with_void)
		assert_eq(mm_a, mm_b, "min_max identical")
		TerraNative.force_gdscript = true
		var da := TerraNative.decode_heights(a, N, 0.001)
		TerraNative.force_gdscript = false
		var db := TerraNative.decode_heights(a, N, 0.001)
		assert_true(da.to_byte_array() == db.to_byte_array(), "decode bit-identical")
	# пирамида
	var kids := [_field(N, 1), null, _field(N, 3, true), _field(N, 4)]
	TerraNative.force_gdscript = true
	var pa := TerraNative.downsample_heights(kids, N)
	var ca := TerraNative.downsample_u32([PackedInt32Array(range(N * N)), null, null, PackedInt32Array(range(N * N))], N)
	TerraNative.force_gdscript = false
	var pb := TerraNative.downsample_heights(kids, N)
	var cb := TerraNative.downsample_u32([PackedInt32Array(range(N * N)), null, null, PackedInt32Array(range(N * N))], N)
	assert_true(pa.to_byte_array() == pb.to_byte_array(), "downsample heights identical")
	assert_true(ca == cb, "downsample u32 identical")


func test_compression() -> void:
	var g := TerraGenerator.from_dict({"seed": 5})
	var h := g.heights(0, 0, N, 1.0)
	var raw := h.to_byte_array().compress(FileAccess.COMPRESSION_ZSTD).size()
	var ours := TerraNative.encode_heights(h, N, 0.001).compress(FileAccess.COMPRESSION_ZSTD).size()
	var ratio := float(N * N * 4) / ours
	print("    257² f32 %d B, zstd(f32) %d B, ours %d B - x%.1f" % [N * N * 4, raw, ours, ratio])
	assert_gt(ratio, 2.5, "smooth terrain compresses > 2.5x")
	assert_lt(ours, raw, "better than plain zstd")


func test_downsample_exact() -> void:
	for gd in [true, false]:
		if not gd and not TerraNative.has_native():
			continue
		TerraNative.force_gdscript = gd
		var kids := [_field(N, 1), _field(N, 2), null, _field(N, 4)]
		var p := TerraNative.downsample_heights(kids, N)
		var half := (N - 1) / 2
		# четверть (0,0): отсчёт родителя (i, j) = ребёнок 0 (2i, 2j)
		assert_eq(p[5 * N + 7], kids[0][10 * N + 14])
		# четверть (1,0): (half + i, j) = ребёнок 1 (2i, 2j)
		assert_eq(p[3 * N + half + 9], kids[1][6 * N + 18])
		# четверть (1,1)
		assert_eq(p[(half + 2) * N + half + 3], kids[3][4 * N + 6])
		# нет ребёнка (0,1) - NaN
		assert_true(is_nan(p[(half + 5) * N + 5]), "missing child - NaN")
		# общий край детей 0 и 1: берётся ребёнок 0 (его правый край)
		assert_eq(p[4 * N + half], kids[0][8 * N + N - 1])
