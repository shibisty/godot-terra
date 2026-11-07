extends "res://tests/framework/test_case.gd"
## Вкладка «Кора»: пресет и фото породы выбираются вместе, ползунок → фоновый бейк, предпросмотр той же ширины в метрах.

const BarkPanel := preload("res://addons/terra/editor/terra_bark_panel.gd")


func test_preview_follows_sliders() -> void:
	var p = BarkPanel.new()
	add_child(p)
	await frames(1)
	p._res.select(0)   # 192 — быстро
	for i in p._preset.item_count:
		if str(p._preset.get_item_metadata(i)) == "oak_grown":
			p._preset.select(i)
			p._load_preset()
	assert_eq(p._pid, "oak_grown")
	assert_not_null(p._view_photo.texture, "photo of the species picked with the preset")
	assert_true(p._labels["f_g0"].text != "", "value labels filled")
	var wait := func() -> void:
		var t0 := Time.get_ticks_msec()
		while Time.get_ticks_msec() - t0 < 60000:
			await frames(1)
			if p._task < 0 and not p._dirty and p._view_bark.texture != null:
				break
	await wait.call()
	assert_not_null(p._view_bark.texture, "bark preview baked in background")
	var t1 = p._view_bark.texture
	p._fields["cross"].value = 0.9
	assert_near(float(p.params["cross"]), 0.9, 1e-6)
	assert_true(p._dirty or p._task >= 0, "slider schedules a rebake")
	await wait.call()
	assert_true(p._view_bark.texture != t1, "preview rebaked")
	var ph: Texture2D = p._view_photo.texture
	var bk: Texture2D = p._view_bark.texture
	assert_near(float(bk.get_height()) / bk.get_width(), float(ph.get_height()) / ph.get_width(), 0.05, "same aspect as the photo")
	p.queue_free()
	await frames(1)
