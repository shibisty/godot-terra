@tool
class_name BpParticleRenderer
extends Node3D
## Рисует мир частиц. Каждый эмиттер - MultiMeshInstance3D со своим шейдером (квадраты частиц или шары-импосторы),
## данные экземпляров заливаются одним буфером каждый кадр; шлейфы - ленты ArrayMesh; вода - плоскость с шейдером;
## сетка земли и значки - линии.
##
## Порт particles-sytem/src/render/Renderer.ts. Свечение (bloom) и ACES даёт окружение Godot (`BpParticleView`),
## а не цепочка веба. Режимы `fluid` и `surface` пока рисуются шарами - так веб рисует их без float-целей;
## экранная поверхность жидкости будет отдельно.

const FLOATS := 20
const SHADER_PARTICLE := preload("res://addons/blueprints/particles/shaders/bp_particle.gdshader")
const SHADER_SPHERE := preload("res://addons/blueprints/particles/shaders/bp_particle_sphere.gdshader")
const SHADER_TRAIL := preload("res://addons/blueprints/particles/shaders/bp_particle_trail.gdshader")
const SHADER_LINE := preload("res://addons/blueprints/particles/shaders/bp_particle_line.gdshader")
const SHADER_WATER := preload("res://addons/blueprints/particles/shaders/bp_particle_water.gdshader")
const SHADER_RIPPLE := preload("res://addons/blueprints/particles/shaders/bp_particle_ripple.gdshader")
const RIPPLE_MAP := 1024
const SHADER_GRID := preload("res://addons/blueprints/particles/shaders/bp_particle_grid.gdshader")
const SHEETS := {"life": 1, "random": 2, "fixed": 3, "attr": 4}
const MODES := {"billboard": 0, "stretched": 1, "horizontal": 2, "vertical": 3}

## Показывать значки эмиттеров (оси, ящики, сферы).
var show_gizmos := true
## id выбранного эмиттера (его значки ярче).
var selected := ""
## Режимы `fluid` и `surface` - экранной поверхностью (`BpParticleFluid`); false - шарами, как веб без float-целей.
var fluid_surface := true

var _records: Array = []
var _world: BpParticleWorld
var _quad: QuadMesh
var _lines: MeshInstance3D
var _lines_mesh: ImmediateMesh
var _water: MeshInstance3D
var _water_mat: ShaderMaterial
var _grid: MeshInstance3D
var _rip_vp: SubViewport
var _rip_mm: MultiMesh
var _rip_mat: ShaderMaterial
var _rip_buf := PackedFloat32Array()
var _order := PackedInt32Array()
## Упаковка буфера на C++ (GDExtension `BpParticleNative`), если собран.
var _native: Object = ClassDB.instantiate("BpParticleNative") if ClassDB.class_exists("BpParticleNative") else null


func _init() -> void:
	_quad = QuadMesh.new()
	_quad.size = Vector2(2, 2)
	_lines_mesh = ImmediateMesh.new()
	_lines = MeshInstance3D.new()
	_lines.mesh = _lines_mesh
	_lines.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var lm := ShaderMaterial.new()
	lm.shader = SHADER_LINE
	_lines.material_override = lm
	add_child(_lines)
	_water = MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(120, 120)
	_water.mesh = pm
	_water_mat = ShaderMaterial.new()
	_water_mat.shader = SHADER_WATER
	_water.material_override = _water_mat
	_water.visible = false
	add_child(_water)
	_grid = MeshInstance3D.new()
	var gm := PlaneMesh.new()
	gm.size = Vector2(10.02, 10.02)
	_grid.mesh = gm
	var gmat := ShaderMaterial.new()
	gmat.shader = SHADER_GRID
	gmat.render_priority = -100
	_grid.material_override = gmat
	_grid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_grid)


## Один кадр: мир и камера, которой смотрят.
func sync(world: BpParticleWorld, camera: Camera3D) -> void:
	if world != _world or _records.size() != world.emitters.size() or not _same(world):
		_rebuild(world)
	_world = world
	var eye := camera.global_position
	var forward := -camera.global_transform.basis.z
	_draw_water(world, eye)
	_draw_lines(world)
	# основная камера не видит слоёв жидкостей (2…20)
	camera.cull_mask = 1
	var idx := 0
	var fluids := _records.filter(func(r: Dictionary) -> bool: return r.get("fluid") != null).size()
	for rec in _records:
		_draw_emitter(rec, world, eye, forward, idx)
		var em: BpParticleEmitter = rec["em"]
		var fm: bool = em.renderer["mode"] == "fluid" or em.renderer["mode"] == "surface"
		var use: bool = fluid_surface and fm and em.S.count > 0 and (rec.get("fluid") != null or fluids < 9)
		if use:
			if rec.get("fluid") == null:
				var f := BpParticleFluid.new()
				add_child(f)
				f.setup(rec["mm"], camera.get_world_3d(), 2 + 2 * fluids)
				rec["fluid"] = f
				fluids += 1
			rec["fluid"].visible = true
			rec["fluid"].sync(camera, camera.get_viewport().size, em, world)
			rec["mmi"].visible = false
		elif rec.get("fluid") != null:
			rec["fluid"].visible = false
		idx += 1


func _same(world: BpParticleWorld) -> bool:
	for i in _records.size():
		if _records[i]["em"] != world.emitters[i]:
			return false
	return true


func _rebuild(world: BpParticleWorld) -> void:
	for rec in _records:
		rec["mmi"].queue_free()
		rec["trail"].queue_free()
		if rec.get("fluid") != null:
			rec["fluid"].queue_free()
	_records = []
	for em in world.emitters:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = _quad
		mm.custom_aabb = AABB(Vector3(-1000, -1000, -1000), Vector3(2000, 2000, 2000))
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mmi)
		var pmat := ShaderMaterial.new()
		pmat.shader = SHADER_PARTICLE
		var smat := ShaderMaterial.new()
		smat.shader = SHADER_SPHERE
		var trail := MeshInstance3D.new()
		var tmesh := ArrayMesh.new()
		trail.mesh = tmesh
		trail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var tmat := ShaderMaterial.new()
		tmat.shader = SHADER_TRAIL
		trail.material_override = tmat
		trail.custom_aabb = AABB(Vector3(-1000, -1000, -1000), Vector3(2000, 2000, 2000))
		add_child(trail)
		_records.append({"em": em, "mmi": mmi, "mm": mm, "pmat": pmat, "smat": smat, "trail": trail, "tmesh": tmesh, "tmat": tmat, "buf": PackedFloat32Array(), "cap": 0})


# ------------------------------------------------------------------------ частицы

func _draw_emitter(rec: Dictionary, world: BpParticleWorld, eye: Vector3, forward: Vector3, idx: int) -> void:
	var em: BpParticleEmitter = rec["em"]
	var r := em.renderer
	var m := str(r["mode"])
	var mmi: MultiMeshInstance3D = rec["mmi"]
	var hide: bool = m == "none" or (em.trails["enabled"] and em.trails["hideParticles"])
	var spheres := m == "sphere" or m == "fluid" or m == "surface"
	var prio := clampi(idx, -128, 127)
	if em.S.count == 0 or hide:
		mmi.visible = false
	else:
		mmi.visible = true
		var sort: bool = not spheres and r["sort"] and r["blend"] != "additive"
		var n := _pack(rec, em, sort, eye, forward)
		if spheres:
			var smat: ShaderMaterial = rec["smat"]
			_sphere_uniforms(smat, world)
			mmi.material_override = smat
		else:
			var pmat: ShaderMaterial = rec["pmat"]
			pmat.render_priority = prio
			pmat.set_shader_parameter("tex", BpParticleTextures.get_texture(str(r["texture"])))
			pmat.set_shader_parameter("mode", MODES.get(m, 0))
			var tiles := Vector2(maxi(1, BpParticleEmitter.i32(r["cols"])), maxi(1, BpParticleEmitter.i32(r["rows"])))
			if BpParticleTextures.missing(str(r["texture"])):
				tiles = Vector2.ONE
			pmat.set_shader_parameter("tiles", tiles)
			pmat.set_shader_parameter("length_scale", float(r["lengthScale"]))
			pmat.set_shader_parameter("speed_scale", float(r["speedScale"]))
			pmat.set_shader_parameter("intensity", float(r["intensity"]))
			pmat.set_shader_parameter("additive", 1.0 if r["blend"] == "additive" else 0.0)
			mmi.material_override = pmat
		var mm: MultiMesh = rec["mm"]
		mm.visible_instance_count = n
	var trail: MeshInstance3D = rec["trail"]
	if em.trails["enabled"] and em.S.trail_len > 0 and em.S.count > 0:
		trail.visible = _build_trails(rec, em, eye)
		var tmat: ShaderMaterial = rec["tmat"]
		tmat.render_priority = prio
		tmat.set_shader_parameter("additive", 1.0 if r["blend"] == "additive" else 0.0)
		tmat.set_shader_parameter("intensity", float(em.trails["intensity"]))
	else:
		trail.visible = false


## Данные экземпляров в буфер MultiMesh. Возвращает число частиц.
func _pack(rec: Dictionary, em: BpParticleEmitter, sort: bool, eye: Vector3, forward: Vector3) -> int:
	var S := em.S
	var n := S.count
	var mm: MultiMesh = rec["mm"]
	if rec["cap"] < n:
		var cap := maxi(64, int(ceil(n * 1.5)))
		rec["cap"] = cap
		mm.instance_count = cap
		var nb := PackedFloat32Array()
		nb.resize(cap * FLOATS)
		rec["buf"] = nb
	var d: PackedFloat32Array = rec["buf"]
	var r := em.renderer
	var tiles := maxi(1, BpParticleEmitter.i32(r["cols"]) * BpParticleEmitter.i32(r["rows"]))
	var cycles := float(r["cycles"]) if float(r["cycles"]) != 0 else 1.0
	var scale := float(r["sizeScale"])
	var sheet := str(r["sheet"])
	var fixed_frame := float(r["frame"])
	if _native != null:
		mm.buffer = _native.pack(S, n, rec["cap"], scale, tiles, cycles, SHEETS.get(sheet, 0), fixed_frame, sort, eye, forward)
		return n
	var order := PackedInt32Array()
	if sort and n > 1:
		var keys: Array = []
		keys.resize(n)
		for i in n:
			keys[i] = [(S.px[i] - eye.x) * forward.x + (S.py[i] - eye.y) * forward.y + (S.pz[i] - eye.z) * forward.z, i]
		keys.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
		order.resize(n)
		for k in n:
			order[k] = keys[k][1]
	var px := S.px
	var py := S.py
	var pz := S.pz
	var sz := S.size
	var cr := S.r
	var cg := S.g
	var cb := S.b
	var ca := S.a
	var vx := S.vx
	var vy := S.vy
	var vz := S.vz
	var rt := S.rot
	for k in n:
		var i := order[k] if sort and n > 1 else k
		var o := k * FLOATS
		var f := 0.0
		if tiles > 1:
			match sheet:
				"life": f = fmod(floorf((S.age[i] / S.life[i]) * cycles * tiles), tiles)
				"random": f = floorf(S.seed[i] * tiles)
				"fixed": f = fmod(fixed_frame, tiles)
				"attr": f = fmod(floorf(S.frame[i]), tiles) if S.frame[i] >= 0 else 0.0
		d[o] = sz[i] * scale
		d[o + 3] = px[i]
		d[o + 4] = rt[i]
		d[o + 7] = py[i]
		d[o + 8] = f
		d[o + 11] = pz[i]
		d[o + 12] = cr[i]
		d[o + 13] = cg[i]
		d[o + 14] = cb[i]
		d[o + 15] = ca[i]
		d[o + 16] = vx[i]
		d[o + 17] = vy[i]
		d[o + 18] = vz[i]
	mm.buffer = d
	return n


func _sphere_uniforms(mat: ShaderMaterial, world: BpParticleWorld) -> void:
	var PL: Variant = world.light
	if PL != null:
		var c := BpParticleLib.parse_color(PL["color"])
		var cur := float(PL["current"])
		mat.set_shader_parameter("pl_pos", Vector3(PL["x"], PL["y"], PL["z"]))
		mat.set_shader_parameter("pl_color", Vector3(c[0] * cur, c[1] * cur, c[2] * cur))
		mat.set_shader_parameter("pl_range", float(PL["range"]))
		mat.set_shader_parameter("amb", 0.07)
		mat.set_shader_parameter("dir_k", 0.1)
	else:
		mat.set_shader_parameter("pl_range", 0.0)
		mat.set_shader_parameter("amb", 0.22)
		mat.set_shader_parameter("dir_k", 0.78)


## Ленты шлейфов (к камере): от старой точки к новой и сама частица. false - лент нет.
func _build_trails(rec: Dictionary, em: BpParticleEmitter, eye: Vector3) -> bool:
	var S := em.S
	var L := S.trail_len
	var t := em.trails
	var width := float(t["width"])
	var tail_w := float(t["tailWidth"])
	var tail_a := float(t["tailAlpha"])
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var uvs := PackedVector2Array()
	var pts := PackedVector3Array()
	pts.resize(L + 1)
	var tr := S.trail
	for i in S.count:
		var cnt := S.trail_count[i]
		if cnt < 1:
			continue
		var head := S.trail_head[i]
		var m := 0
		for k in cnt:
			var slot := (head - cnt + k + L) % L
			var b := (i * L + slot) * 3
			pts[m] = Vector3(tr[b], tr[b + 1], tr[b + 2])
			m += 1
		pts[m] = Vector3(S.px[i], S.py[i], S.pz[i])
		m += 1
		if m < 2:
			continue
		var col := Color(S.r[i], S.g[i], S.b[i], S.a[i])
		var prev_l := Vector3.ZERO
		var prev_r := Vector3.ZERO
		var prev_a := 0.0
		for k in m:
			var kk := mini(m - 1, k + 1)
			var kp := maxi(0, k - 1)
			var tan := pts[kk] - pts[kp]
			var p := pts[k]
			var v := eye - p
			var s := tan.cross(v)
			var sl := s.length()
			if sl == 0:
				sl = 1.0
			var f := float(k) / (m - 1)
			var w := (width * (tail_w + (1.0 - tail_w) * f)) / 2.0 / sl
			s *= w
			var lp := p - s
			var rp := p + s
			var A := col.a * (tail_a + (1.0 - tail_a) * f)
			if k > 0:
				var ca := Color(col.r, col.g, col.b, prev_a)
				var cb := Color(col.r, col.g, col.b, A)
				verts.append_array([prev_l, prev_r, lp, prev_r, rp, lp])
				cols.append_array([ca, ca, cb, ca, cb, cb])
				uvs.append_array([Vector2(-1, 0), Vector2(1, 0), Vector2(-1, 0), Vector2(1, 0), Vector2(1, 0), Vector2(-1, 0)])
			prev_l = lp
			prev_r = rp
			prev_a = A
	var mesh: ArrayMesh = rec["tmesh"]
	mesh.clear_surfaces()
	if verts.is_empty():
		return false
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return true


# ------------------------------------------------------------------------ вода, линии

func _draw_water(world: BpParticleWorld, eye: Vector3) -> void:
	var w: Variant = world.water
	_water.visible = w != null
	if w == null:
		return
	_water.position = Vector3(eye.x, float(w["level"]), eye.z)
	var m := _water_mat
	var deep := BpParticleLib.parse_color(w["color"])
	var bg := BpParticleLib.parse_color(world.scene["background"])
	m.set_shader_parameter("deep", Vector3(deep[0], deep[1], deep[2]))
	m.set_shader_parameter("bg", Vector3(bg[0], bg[1], bg[2]))
	m.set_shader_parameter("sky_horizon", Vector3(bg[0] * 3 + 0.04, bg[1] * 3 + 0.05, bg[2] * 3 + 0.06))
	m.set_shader_parameter("sky_top", Vector3(bg[0] * 6 + 0.28, bg[1] * 6 + 0.32, bg[2] * 6 + 0.38))
	var rips: Array = world.ripples.slice(maxi(0, world.ripples.size() - 24))
	var data := PackedVector4Array()
	data.resize(24)
	for i in rips.size():
		var r: Dictionary = rips[i]
		data[i] = Vector4(r["x"], r["z"], world.time - r["t0"], r["amp"])
	m.set_shader_parameter("rip", data)
	m.set_shader_parameter("rip_n", rips.size())
	_draw_ripple_map(world)
	m.set_shader_parameter("use_map", 1)
	m.set_shader_parameter("rip_map", _rip_vp.get_texture())
	m.set_shader_parameter("half_size", maxf(0.5, float(w["area"]) / 2))
	m.set_shader_parameter("speed", float(w["speed"]))
	m.set_shader_parameter("len", maxf(0.005, float(w["wavelength"])))
	m.set_shader_parameter("decay", float(w["decay"]))
	m.set_shader_parameter("chop", float(w["chop"]))
	m.set_shader_parameter("time", world.time)


## Все круги - в карту высот (сверху, складываются), чтобы тысячи стоили дёшево (`drawRippleMap` веба).
func _draw_ripple_map(world: BpParticleWorld) -> void:
	var w: Dictionary = world.water
	if _rip_vp == null:
		_rip_vp = SubViewport.new()
		_rip_vp.size = Vector2i(RIPPLE_MAP, RIPPLE_MAP)
		_rip_vp.use_hdr_2d = true
		_rip_vp.transparent_bg = true
		_rip_vp.disable_3d = true
		_rip_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		add_child(_rip_vp)
		var quad := QuadMesh.new()
		quad.size = Vector2(2, 2)
		_rip_mm = MultiMesh.new()
		_rip_mm.transform_format = MultiMesh.TRANSFORM_2D
		_rip_mm.use_custom_data = true
		_rip_mm.mesh = quad
		var mmi := MultiMeshInstance2D.new()
		mmi.multimesh = _rip_mm
		_rip_mat = ShaderMaterial.new()
		_rip_mat.shader = SHADER_RIPPLE
		mmi.material = _rip_mat
		_rip_vp.add_child(mmi)
	var half := maxf(0.5, float(w["area"]) / 2)
	var spd := float(w["speed"])
	var ln := maxf(0.005, float(w["wavelength"]))
	_rip_mat.set_shader_parameter("speed", spd)
	_rip_mat.set_shader_parameter("len", ln)
	_rip_mat.set_shader_parameter("decay", float(w["decay"]))
	var rips := world.ripples
	var n := rips.size()
	if _rip_mm.instance_count < n:
		_rip_mm.instance_count = maxi(256, int(ceil(n * 1.5)))
		_rip_buf.resize(_rip_mm.instance_count * 12)
	var px := RIPPLE_MAP / (2.0 * half)
	for i in n:
		var r: Dictionary = rips[i]
		var tau: float = world.time - r["t0"]
		var ext: float = spd * tau + 3.0 * ln * (1.0 + tau * 1.5)
		var o := i * 12
		var s := ext * px
		_rip_buf[o] = s
		_rip_buf[o + 1] = 0
		_rip_buf[o + 3] = (float(r["x"]) / half * 0.5 + 0.5) * RIPPLE_MAP
		_rip_buf[o + 4] = 0
		_rip_buf[o + 5] = s
		_rip_buf[o + 7] = (float(r["z"]) / half * 0.5 + 0.5) * RIPPLE_MAP
		_rip_buf[o + 8] = tau
		_rip_buf[o + 9] = r["amp"]
		_rip_buf[o + 10] = ext
		_rip_buf[o + 11] = 0
	if _rip_mm.instance_count > 0:
		_rip_mm.buffer = _rip_buf
	_rip_mm.visible_instance_count = n


func _line(a: Vector3, b: Vector3, c: Color) -> void:
	_lines_mesh.surface_set_color(c)
	_lines_mesh.surface_add_vertex(a)
	_lines_mesh.surface_set_color(c)
	_lines_mesh.surface_add_vertex(b)


func _draw_lines(world: BpParticleWorld) -> void:
	_lines_mesh.clear_surfaces()
	var any := false
	_lines_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	_grid.visible = world.scene.get("ground", true)
	if show_gizmos:
		for em in world.emitters:
			any = true
			var sel: bool = em.id == selected
			var k := 0.25 if sel else 0.12
			var p := Vector3(em.pos[0], em.pos[1], em.pos[2])
			var a := 1.0 if sel else 0.5
			_line(p - Vector3(k, 0, 0), p + Vector3(k, 0, 0), Color(1, 0.3, 0.3, a))
			_line(p - Vector3(0, k, 0), p + Vector3(0, k, 0), Color(0.3, 1, 0.3, a))
			_line(p - Vector3(0, 0, k), p + Vector3(0, 0, k), Color(0.3, 0.5, 1, a))
			var b: Dictionary = em.bounds
			if b["enabled"]:
				var c := Color(0.5, 0.7, 1, 0.6 if sel else 0.3)
				var x := [float(b["min"][0]), float(b["max"][0])]
				var y := [float(b["min"][1]), float(b["max"][1])]
				var z := [float(b["min"][2]), float(b["max"][2])]
				for yy in y:
					for zz in z:
						_line(Vector3(x[0], yy, zz), Vector3(x[1], yy, zz), c)
				for xx in x:
					for zz in z:
						_line(Vector3(xx, y[0], zz), Vector3(xx, y[1], zz), c)
				for xx in x:
					for yy in y:
						_line(Vector3(xx, yy, z[0]), Vector3(xx, yy, z[1]), c)
			for s in em.collision["spheres"]:
				var c := Color(0.8, 0.8, 0.9, 0.35)
				var o := Vector3(s["x"], s["y"], s["z"])
				var R := float(s["r"])
				for i in 32:
					var a0 := i / 32.0 * TAU
					var a1 := (i + 1) / 32.0 * TAU
					_line(o + Vector3(cos(a0), sin(a0), 0) * R, o + Vector3(cos(a1), sin(a1), 0) * R, c)
					_line(o + Vector3(cos(a0), 0, sin(a0)) * R, o + Vector3(cos(a1), 0, sin(a1)) * R, c)
					_line(o + Vector3(0, cos(a0), sin(a0)) * R, o + Vector3(0, cos(a1), sin(a1)) * R, c)
	if not any:
		_lines_mesh.surface_add_vertex(Vector3.ZERO)
		_lines_mesh.surface_add_vertex(Vector3.ZERO)
	_lines_mesh.surface_end()
