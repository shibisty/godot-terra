class_name TerraHUD
extends Label
## TS1: строка состояния мира и стримера (обновление 4 раза в секунду).

var streamer: TerraStreamer
var origin: TerraOrigin
var camera: TerraFlyCamera
var view: TerraDebugView
var renderer: TerraRenderer
var collider: TerraCollider
var _t := 0.0


func _ready() -> void:
	position = Vector2(10, 10)
	add_theme_color_override("font_shadow_color", Color.BLACK)
	add_theme_constant_override("shadow_offset_x", 1)
	add_theme_constant_override("shadow_offset_y", 1)


func _process(delta: float) -> void:
	_t += delta
	if _t < 0.25 or streamer == null or streamer.world == null:
		return
	_t = 0.0
	var w := streamer.world
	var lp := camera.global_position if camera else Vector3.ZERO
	var h := w.height_at(streamer.world_x, streamer.world_z)
	var lines := PackedStringArray()
	lines.append("%s | %s | FPS %d" % [w.name, TerraNative.describe(), Engine.get_frames_per_second()])
	lines.append("world  x %.2f  z %.2f km   alt %.0f m   ground %s m   AGL %s" % [streamer.world_x / 1000.0,
		streamer.world_z / 1000.0, origin.world_y(lp.y) if origin else lp.y, "—" if is_nan(h) else "%.1f" % h,
		"—" if is_nan(h) else "%.0f" % ((origin.world_y(lp.y) if origin else lp.y) - h)])
	lines.append("local  (%.1f, %.1f, %.1f)   origin (%.0f, %.0f) km, shifts %d" % [lp.x, lp.y, lp.z,
		origin.origin_x / 1000.0 if origin else 0.0, origin.origin_z / 1000.0 if origin else 0.0,
		origin.shift_count if origin else 0])
	var per := streamer.loaded_per_level()
	var s := PackedStringArray()
	for i in per.size():
		if per[i] > 0:
			s.append("L%d:%d" % [i, per[i]])
	lines.append("tiles %d (%s)   pending %d   mem %.1f MB   meshes %d" % [streamer.owned_count(), " ".join(s),
		streamer.pending_count(), w.cached_bytes() / 1048576.0, view.entry_count() if view else 0])
	lines.append("streamer %.2f ms (p99 %.2f, max %.2f)   view %.2f ms   finest level here: %d" % [
		streamer.frame_us / 1000.0, streamer.percentile_us(0.99) / 1000.0, streamer.frame_us_max / 1000.0,
		view.frame_us / 1000.0 if view else 0.0, w.finest_level_at(streamer.world_x, streamer.world_z)])
	if renderer:
		lines.append("terrain: nodes %d (grid %d, lod_k %.1f), cpu %.2f ms, gpu tiles uploaded %d   collision bodies %d (%.2f ms)" % [
			renderer.node_count, renderer.grid, renderer.lod_k, renderer.cpu_us / 1000.0, renderer.gpu.blits if renderer.gpu else 0,
			collider.body_count() if collider else 0, collider.cpu_us / 1000.0 if collider else 0.0])
	if renderer and renderer.overlay_field >= 0:
		lines.append("field: %s (level %d), block %.0f ms" % [TerraFields.TITLES[renderer.overlay_field],
			renderer.overlay_level, renderer.fields.last_block_ms if renderer.fields else 0.0])
	if camera:
		lines.append("speed %.1f m/s%s%s   [RMB look, WASD/QE, 1-5 speed, wheel, F autopilot, G follow ground, V view, L lod, T ball, Y box, B brush, K save, O fields, P field level]" % [
			camera.speed, "  AUTOPILOT" if camera.autopilot else "", "  FOLLOW" if camera.follow_ground else ""])
	text = "\n".join(lines)
