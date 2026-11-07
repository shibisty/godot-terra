extends SceneTree
## Снимок «Лаборатории растений» без редактора: godot --path . -s test/plant_panel_shot.gd -- <out.png> [вид] [возраст] [жизн.] [ветер] [смерть 0..2] [земля 0..3]
const PlantPanel := preload("res://addons/terra/editor/terra_plant_panel.gd")
var _p
var _f := 0
var _out := ""
var _args := []
func _init() -> void:
	_args = OS.get_cmdline_user_args()
	_out = _args[0] if _args.size() > 0 else "/tmp/plant_panel.png"
	_p = PlantPanel.new()
	_p.set_anchors_preset(Control.PRESET_FULL_RECT)
	get_root().add_child(_p)
func _process(_d: float) -> bool:
	_f += 1
	if _f == 3 and _args.size() > 1:
		_p.load_species(_args[1])
		if _args.size() > 2:
			_p._age.value = float(_args[2])
		if _args.size() > 3:
			_p._vit.value = float(_args[3])
		if _args.size() > 4:
			_p._anim["wind"].value = float(_args[4])
		if _args.size() > 5:
			_p._death.select(int(_args[5]))
		if _args.size() > 6:
			_p._ground_pick.select(int(_args[6]))
		_p._regen()
		if _args.has("balls"):
			_p.throw_five()
	if _f == (300 if _args.has("balls") else 14):
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out, " — ", _p._status.text)
		return true
	return false
