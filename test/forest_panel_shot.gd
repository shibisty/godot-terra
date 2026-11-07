extends SceneTree
## Снимок вкладки «Растения» (без редактора): godot --path . -s test/forest_panel_shot.gd -- <out.png>
class FakePlugin:
	var t: TerraTerrain
	var tool := 4
	func set_tool(v: int) -> void:
		tool = v
	func terrain() -> TerraTerrain:
		return t
class FakeDock:
	var plugin
var _p
var _f := 0
var _out := ""
func _init():
	_out = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "/tmp/claude-0/shots/forest_panel.png"
	var t := TerraTerrain.new()
	get_root().add_child(t)
	var fo := TerraForest.new()
	fo.zones = [TerraForest.default_zone(0), TerraForest.default_zone(1)]
	fo.build_plants = false
	t.add_child(fo)
	var pl := FakePlugin.new()
	pl.t = t
	var d := FakeDock.new()
	d.plugin = pl
	_p = load("res://addons/terra/editor/terra_forest_panel.gd").new()
	_p.dock = d
	var sc := ScrollContainer.new()
	sc.set_anchors_preset(Control.PRESET_FULL_RECT)
	_p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(_p)
	get_root().add_child(sc)
func _process(_d):
	_f += 1
	if _f == 3:
		_p._fill_zones()
	if _f == 10:
		get_root().get_texture().get_image().save_png(_out)
		return true
	return false
