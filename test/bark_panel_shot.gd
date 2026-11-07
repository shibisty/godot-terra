extends SceneTree
## Снимок панели «Кора» (фото | кора): xvfb-run … -s test/bark_panel_shot.gd -- out.png [preset]
func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var out := args[0] if args.size() > 0 else "/tmp/bark_panel.png"
	var P = load("res://addons/terra/editor/terra_bark_panel.gd")
	var sc := ScrollContainer.new()
	sc.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(sc)
	var p = P.new()
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(p)
	await process_frame
	if args.size() > 1:
		for i in p._preset.item_count:
			if str(p._preset.get_item_metadata(i)) == args[1]:
				p._preset.select(i)
				p._load_preset()
	if args.size() > 2 and args[2] == "fit":
		p._fit_colors()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:
		await process_frame
		if Engine.get_process_frames() % 60 == 0: print(Time.get_ticks_msec() - t0, " task=", p._task, " dirty=", p._dirty, " ", p._status.text)
		if p._task < 0 and not p._dirty and p._view_bark.texture != null:
			break
	for i in 4:
		await process_frame
	print("status: ", p._status.text, " photo=", p._view_photo.texture != null)
	root.get_texture().get_image().save_png(out)
	quit()
