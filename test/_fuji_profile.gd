extends SceneTree
## Профиль дна и берега Фудзи у точки (x, z) вдоль направления в море (headless): в файл - сетка высот 2 км x 2 км, 8 м.
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var cx := float(a[0]); var cz := float(a[1]); var out := a[2]
	var w := TerraWorld.open(ProjectSettings.globalize_path("res://worlds/fuji"))
	print("world ", w != null)
	var d := Vector2(cx, cz).normalized()      # от центра острова - в море
	var line := []
	for i in range(-200, 1000, 10):
		var p := Vector2(cx, cz) + d * float(i)
		line.append("%d:%.1f" % [i, w.height_at(p.x, p.y, 0, -1, true)])
	print("profile ", " ".join(line))
	var n := 257
	var f := FileAccess.open(out, FileAccess.WRITE)
	f.store_32(n)
	f.store_float(cx); f.store_float(cz); f.store_float(d.x); f.store_float(d.y)
	for j in n:
		for i in n:
			var x := cx + (i - n / 2) * 8.0
			var z := cz + (j - n / 2) * 8.0
			f.store_float(w.height_at(x, z, 0, -1, true))
	f.close()
	print("saved ", out)
	quit()
