@tool
class_name StarChart
extends Node3D
## Подсказки на небе (панель погоды, Night sky): линии созвездий IAU (743 отрезка 89 созвездий, d3-celestial),
## их названия и имена ярких звёзд. Всё - в экваториальных J2000 на сфере радиуса R вокруг камеры, поворот -
## StormFX.star_basis() (широта, долгота, дата, время), так что подписи стоят на настоящих звёздах неба.
## Ниже горизонта не рисуется (линии - в шейдере, подписи - по высоте).
## WS0: перенос из Mariner Simulator; в Terra fx - узел TerraSky (star_basis(), камера - camera()).

const R := 20000.0                ## м: дальше моря (сетка моря ~20 км), ближе дальней плоскости камер (30 км)

var fx: Node                      ## TerraSky (или StormFX Mariner): star_basis(), camera()
var show_lines := false:
	set(v):
		show_lines = v
		if _lines:
			_lines.visible = v
var show_names := false:
	set(v):
		show_names = v
		for l in _labels:
			(l[0] as Label3D).visible = v

var _lines: MeshInstance3D
var _labels := []                 ## [Label3D, экваториальный вектор]


func _ready() -> void:
	top_level = true
	if not SkyCatalog.load_all():
		return
	var verts := PackedVector3Array()
	for c in SkyCatalog.constellations:
		for line in c["lines"]:
			for i in (line as Array).size() - 1:
				verts.append(SkyCatalog.eq(line[i]) * R)
				verts.append(SkyCatalog.eq(line[i + 1]) * R)
	var am := ArrayMesh.new()
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	am.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arr)
	_lines = MeshInstance3D.new()
	_lines.mesh = am
	_lines.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_lines.extra_cull_margin = 16384.0
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
varying vec3 v_dir;
void vertex() {
	v_dir = normalize((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz - CAMERA_POSITION_WORLD);
}
void fragment() {
	float up = smoothstep(0.0, 0.04, v_dir.y);
	if (up <= 0.0) { discard; }
	ALBEDO = vec3(0.45, 0.62, 1.0);
	ALPHA = 0.4 * up;
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	_lines.material_override = m
	_lines.visible = show_lines
	add_child(_lines)
	# названия созвездий (по-русски) и имена ярких звёзд
	for c in SkyCatalog.constellations:
		_label(str(c["ru"]).to_upper(), SkyCatalog.eq(c["label"]), 30, Color(0.55, 0.7, 1.0, 0.85))
	var f := FileAccess.open(SkyCatalog.NAMES, FileAccess.READ)
	if f:
		var names = JSON.parse_string(f.get_as_text())
		if names is Array:
			for n in names:
				var e := SkyCatalog.eq(n["radec"])
				# чуть ниже звезды - не закрывать её
				_label(str(n["ru"]), e, 24, Color(1.0, 0.92, 0.75, 0.9), Vector2(0, -18))


func _label(text: String, e: Vector3, size: int, col: Color, off := Vector2.ZERO) -> void:
	var l := Label3D.new()
	l.text = text
	l.font_size = size
	l.outline_size = 6
	l.outline_modulate = Color(0, 0, 0, 0.6)
	l.modulate = Color(col.r * 3.0, col.g * 3.0, col.b * 3.0, col.a)   # подписи поверх экспозиции ночи
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.fixed_size = true
	l.pixel_size = 0.0016
	l.offset = off
	l.no_depth_test = false
	l.shaded = false
	l.double_sided = true
	l.extra_cull_margin = 16384.0
	l.visible = show_names
	l.position = e * R
	add_child(l)
	_labels.append([l, e])


func _process(_d: float) -> void:
	if fx == null or not (show_lines or show_names):
		return
	var cam: Camera3D = fx.camera() if fx.has_method("camera") else get_viewport().get_camera_3d()
	if cam == null:
		return
	var b: Basis = fx.star_basis()
	global_transform = Transform3D(b, cam.global_position)
	if show_names:
		for l in _labels:
			# подписи - не ниже горизонта
			var up: float = (b * (l[1] as Vector3)).y
			(l[0] as Label3D).visible = up > 0.01
