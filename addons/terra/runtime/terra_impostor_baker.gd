@tool
class_name TerraImpostorBaker
extends Node
## IM1: запекание импостеров деревьев (TerraPlantImpostor) на GPU. Своя сцена: N² копий сетки LOD 0 в сетке N × N
## перед ортокамерой — каждая повёрнута так, что камера видит её с направления своего вида (полуоктаэдр). Три прохода
## сразу (три вьюпорта на один мир, копии на слоях 1–3 с копиями материалов imp_bake = 1, 2, 3): альбедо, нормаль и
## затенение, доля листвы. Два вьюпорта упаковки (холст) собирают из них tex0 / tex1 (RGBA8) — их и читаем. Ключ
## времени года — instance-параметр plant_state.y копий. Окружение — чёрное, без света, тональная кривая линейная.
## Очередь: bake(mesh, keys) → сигнал baked(job_id, {"t0", "t1": [Image], "sphere", "keys"}). Один ключ — ~3 кадра.

signal baked(job_id: int, result: Dictionary)

const N := TerraPlantImpostor.N
const SIZE := TerraPlantImpostor.SIZE
const SS := 2                  ## запекание с запасом: проходы SIZE · SS, упаковка — среднее 2 × 2

const PACK0 := """shader_type canvas_item;
render_mode blend_disabled;
uniform sampler2D p1 : filter_nearest;
uniform sampler2D p3 : filter_nearest;
vec3 to_srgb(vec3 c) {
	c = max(c, vec3(0.0));
	return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c));
}
void fragment() {
	// 2 × 2 текселя прохода (запекание с запасом SS): альбедо — среднее с весом покрытия; покрытие — среднее, у листвы —
	// не меньше 0.75 от наибольшего (край кроны под порогом 0.5 не редеет). Кора и веточки — среднее: тонкое (голая крона
	// зимой) — малым покрытием, его рисует случайный порог (terra_plant_impostor.gdshader), а не сплошное пятно.
	vec2 px = 1.0 / vec2(textureSize(p1, 0));
	vec4 s = vec4(0.0);
	float mx = 0.0;
	float lf = 0.0;
	for (int k = 0; k < 4; k++) {
		vec2 o = (vec2(float(k % 2), float(k / 2)) - 0.5) * px;
		vec4 a = texture(p1, UV + o);
		float c = clamp(a.a, 0.0, 1.0);
		s += vec4(a.rgb * c, c);
		mx = max(mx, c);
		lf += texture(p3, UV + o).r * c;
	}
	s *= 0.25;
	lf = s.a > 1e-4 ? 0.25 * lf / s.a : 0.0;
	float cov = mix(s.a, max(s.a, 0.75 * mx), step(0.5, lf));
	vec3 alb = s.a > 1e-4 ? s.rgb / s.a : vec3(0.0);
	COLOR = vec4(to_srgb(alb * cov), cov);
}
"""
const PACK1 := """shader_type canvas_item;
render_mode blend_disabled;
uniform sampler2D p2 : filter_nearest;
uniform sampler2D p3 : filter_nearest;
void fragment() {
	// 2 × 2: нормаль, затенение, листва — среднее занятых текселей
	vec2 px = 1.0 / vec2(textureSize(p2, 0));
	vec4 s = vec4(0.0);
	float n = 0.0;
	for (int k = 0; k < 4; k++) {
		vec2 o = (vec2(float(k % 2), float(k / 2)) - 0.5) * px;
		vec4 b = texture(p2, UV + o);
		if (b.a > 0.5) {
			s += vec4(b.rgb, texture(p3, UV + o).r);
			n += 1.0;
		}
	}
	COLOR = n > 0.0 ? s / n : vec4(0.5, 0.5, 1.0, 0.0);
}
"""

var _vps: Array[SubViewport] = []         ## проходы 1–3
var _pack: Array[SubViewport] = []        ## tex0, tex1
var _copies: Array = [[], [], []]         ## по проходу — N² MeshInstance3D
var _queue: Array = []                    ## [{id, mesh, keys}]
var _job: Dictionary = {}
var _next_id := 1
var _ready_rd := false


func _ready() -> void:
	_setup()


## Поставить сетку в очередь (импостер LOD 2: виды полусферы); вернуть номер задачи (сигнал baked с ним же).
func bake(mesh: Mesh, keys: Array) -> int:
	var id := _next_id
	_next_id += 1
	_queue.append({"id": id, "mesh": mesh, "keys": keys})
	set_process(true)
	return id


## IM2: своя раскладка (карточки ветвей): items — [{"mesh", "xform"}] перед ортокамерой высотой cam (м), атлас size.
func bake_items(items: Array, cam: float, size: int, keys: Array) -> int:
	var id := _next_id
	_next_id += 1
	_queue.append({"id": id, "items": items, "cam": cam, "size": size, "keys": keys})
	set_process(true)
	return id


func busy() -> bool:
	return not _job.is_empty() or not _queue.is_empty()


func _setup() -> void:
	if _ready_rd:
		return
	_ready_rd = true
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0, 0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.BLACK
	env.ambient_light_energy = 0.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var world := World3D.new()
	world.environment = env
	for k in 3:
		var vp := SubViewport.new()
		vp.name = "ImpBake%d" % (k + 1)
		vp.size = Vector2i(SIZE * SS, SIZE * SS)
		vp.transparent_bg = true
		vp.use_hdr_2d = true
		vp.msaa_3d = Viewport.MSAA_DISABLED
		vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
		vp.use_taa = false
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		vp.scaling_3d_scale = 1.0
		vp.positional_shadow_atlas_size = 0
		vp.world_3d = world
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		add_child(vp)
		var cam := Camera3D.new()
		cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		cam.cull_mask = 1 << k
		cam.environment = env
		vp.add_child(cam)
		_vps.append(vp)
	for k in 2:
		var vp := SubViewport.new()
		vp.name = "ImpPack%d" % k
		vp.size = Vector2i(SIZE, SIZE)
		vp.transparent_bg = true
		vp.disable_3d = true
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		add_child(vp)
		var rect := ColorRect.new()
		rect.size = Vector2(SIZE, SIZE)
		var sm := ShaderMaterial.new()
		var sh := Shader.new()
		sh.code = PACK0 if k == 0 else PACK1
		sm.shader = sh
		if k == 0:
			sm.set_shader_parameter("p1", _vps[0].get_texture())
			sm.set_shader_parameter("p3", _vps[2].get_texture())
		else:
			sm.set_shader_parameter("p2", _vps[1].get_texture())
			sm.set_shader_parameter("p3", _vps[2].get_texture())
		rect.material = sm
		vp.add_child(rect)
		_pack.append(vp)
	set_process(not _queue.is_empty())       # bake() мог прийти до _ready (узел добавлен вне дерева)


## Сцена задачи импостера LOD 2: копии сетки, повороты по видам, камера по шару.
func _stage(mesh: Mesh) -> Vector4:
	var sphere := TerraPlantImpostor.sphere_of(mesh)
	var c := Vector3(sphere.x, sphere.y, sphere.z)
	var half := sphere.w * TerraPlantImpostor.MARGIN
	var cw := 2.0 * half
	var items := []
	for j in N:
		for i in N:
			var rot := TerraPlantImpostor.frame_rotation(TerraPlantImpostor.frame_dir(i, j))
			var cc := Vector3((i + 0.5) * cw - 0.5 * N * cw, 0.5 * N * cw - (j + 0.5) * cw, 0.0)
			items.append({"mesh": mesh, "xform": Transform3D(rot, cc - rot * c)})
	_stage_items(items, N * cw, SIZE, 4.0 * half + 10.0)
	return sphere


## Копии по раскладке (на каждый проход — свой слой и копии материалов с imp_bake), ортокамера высотой cam (м),
## вьюпорты проходов — size · SS, упаковки — size.
func _stage_items(items: Array, cam: float, size: int, depth: float) -> void:
	for k in 3:
		var mats := {}
		var list: Array = _copies[k]
		while list.size() < items.size():
			var mi := MeshInstance3D.new()
			mi.layers = 1 << k
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_vps[k].add_child(mi)
			list.append(mi)
		for i in list.size():
			var mi: MeshInstance3D = list[i]
			if i >= items.size():
				mi.visible = false
				mi.mesh = null
				continue
			var mesh: Mesh = items[i]["mesh"]
			mi.mesh = mesh
			for s in mesh.get_surface_count():
				var src := mesh.surface_get_material(s)
				if src is ShaderMaterial:
					if not mats.has(src):
						var m := (src as ShaderMaterial).duplicate() as ShaderMaterial
						m.set_shader_parameter("imp_bake", k + 1)
						m.set_shader_parameter("snow_amount", 0.0)
						mats[src] = m
					mi.set_surface_override_material(s, mats[src])
				else:
					mi.set_surface_override_material(s, null)
			mi.transform = items[i]["xform"]
			mi.set_instance_shader_parameter("plant_wind", Vector4(1.0, 0.0, 0.0, 0.0))
			mi.visible = true
		var cm: Camera3D = _vps[k].get_child(0)
		cm.size = cam
		cm.near = 0.05
		cm.far = 2.0 * depth
		cm.position = Vector3(0, 0, depth)
		_vps[k].size = Vector2i(size * SS, size * SS)
	for k in 2:
		_pack[k].size = Vector2i(size, size)
		(_pack[k].get_child(0) as ColorRect).size = Vector2(size, size)


func _season(s: float) -> void:
	for k in 3:
		for mi in _copies[k]:
			(mi as MeshInstance3D).set_instance_shader_parameter("plant_state", Vector4(1.0, s, 0.0, 0.0))


func _render(on: bool) -> void:
	var mode := SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
	for vp in _vps + _pack:
		vp.render_target_update_mode = mode


func _process(_dt: float) -> void:
	if _job.is_empty():
		if _queue.is_empty():
			_render(false)
			set_process(false)
			return
		_job = _queue.pop_front()
		if _job.has("items"):
			var depth := 0.0
			for it in _job["items"]:
				var ab: AABB = (it["xform"] as Transform3D) * (it["mesh"] as Mesh).get_aabb()
				depth = maxf(depth, maxf(absf(ab.position.z), absf(ab.end.z)))
			_stage_items(_job["items"], float(_job["cam"]), int(_job["size"]), depth + 5.0)
			_job["sphere"] = Vector4()
		else:
			_job["sphere"] = _stage(_job["mesh"])
		_job["k"] = 0
		_job["wait"] = 0
		_job["t0"] = []
		_job["t1"] = []
		_season(float(_job["keys"][0]))
		_render(true)
		return
	_job["wait"] += 1
	# проходы и упаковка — в одном кадре не гарантированы (упаковка читает текстуры проходов): ждём 3 кадра
	if int(_job["wait"]) < 4:
		return
	var a := _pack[0].get_texture().get_image()
	var b := _pack[1].get_texture().get_image()
	(_job["t0"] as Array).append(a)
	(_job["t1"] as Array).append(b)
	_job["k"] += 1
	_job["wait"] = 0
	if int(_job["k"]) < (_job["keys"] as Array).size():
		_season(float(_job["keys"][_job["k"]]))
		return
	var res := {"t0": _job["t0"], "t1": _job["t1"], "sphere": _job["sphere"], "keys": _job["keys"]}
	var id: int = _job["id"]
	for k in 3:
		for mi in _copies[k]:
			(mi as MeshInstance3D).visible = false
			(mi as MeshInstance3D).mesh = null
	_job = {}
	baked.emit(id, res)
