class_name TerraRainEdge
extends Node3D
## 20.11: кромка стока (refs_backlog R3.4, wet_snow_plan D5) — край крыши, навеса, козырька, откуда вода стекает вниз.
## Кромка — отрезок вдоль локальной оси X длиной length (центр — начало узла), наружу — локальная +Z.
## Вода копится на площади сбора catch_area (м²) и стекает тем сильнее, чем сильнее дождь; после дождя — редкая капель,
## затихает за drain_time. Слабый поток — отдельные капли, сильный — струи (длинные штрихи подряд). Капли летят
## по баллистике, ветер сносит их по пути (ускорение к скорости ветра). Ударившись о землю (укрытие TerraRain),
## дают брызги. Дождь, ветер и брызги раздаёт TerraRain (drive), поэтому без него кромка молчит.

const STREAK := preload("res://addons/terra_weather/shaders/terra_rain_streak.gdshader")

@export var length := 3.0                  ## длина кромки, м
@export var catch_area := 6.0              ## площадь, с которой вода сходит на эту кромку, м²
@export var out_speed := 0.35              ## скорость схода с кромки наружу при полном потоке, м/с
@export var drain_time := 90.0             ## за сколько затихает капель после дождя, с
@export var fill_time := 12.0              ## за сколько поток набирается от начала дождя, с
@export var max_drops := 3000

var flow := 0.0                            ## поток 0..1 (набирается и спадает медленнее дождя)
var _p: GPUParticles3D
var _pm: ParticleProcessMaterial
var _mat: ShaderMaterial
var _splash_set := false


func _ready() -> void:
	add_to_group(&"terra_rain_edge")       # TerraRain.EDGE_GROUP
	_p = GPUParticles3D.new()
	_p.name = "Drips"
	_p.amount = max_drops
	_p.lifetime = 2.0
	_p.local_coords = false
	_p.collision_base_size = 0.02
	_p.visibility_aabb = AABB(Vector3(-length, -30, -10), Vector3(length * 2.0, 34, 20))
	_pm = ParticleProcessMaterial.new()
	_pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	_pm.emission_box_extents = Vector3(length * 0.5, 0.005, 0.01)
	_pm.direction = Vector3(0, -0.2, 1).normalized()
	_pm.spread = 8.0
	_pm.particle_flag_align_y = true
	_pm.scale_min = 0.8
	_pm.scale_max = 1.4
	_pm.collision_mode = ParticleProcessMaterial.COLLISION_HIDE_ON_CONTACT
	_p.process_material = _pm
	var qm := QuadMesh.new()
	qm.size = Vector2(1, 1)
	_mat = ShaderMaterial.new()
	_mat.shader = STREAK
	_mat.set_shader_parameter("width", 0.004)
	_mat.set_shader_parameter("length_m", 0.1)
	_mat.set_shader_parameter("color", Color(0.74, 0.78, 0.84, 0.35))
	qm.material = _mat
	_p.draw_pass_1 = qm
	_p.emitting = false
	add_child(_p)


func on_origin_shift(_d: Vector3) -> void:
	if _p != null:
		_p.restart()


## От TerraRain каждый кадр: дождь 0..1, ветер (куда дует, м/с), брызги удара.
func drive(rain: float, wind: Vector3, splash: GPUParticles3D, dt: float) -> void:
	if _p == null:
		return
	if splash != null and not _splash_set:
		_pm.sub_emitter_mode = ParticleProcessMaterial.SUB_EMITTER_AT_COLLISION
		_pm.sub_emitter_amount_at_collision = 3          # струя бьёт сильнее капли
		_p.sub_emitter = _p.get_path_to(splash)
		_splash_set = true
	# поток: набирается за fill_time, спадает за drain_time
	var tau := fill_time if rain > flow else drain_time
	flow += (rain - flow) * clampf(dt / maxf(tau, 0.01), 0.0, 1.0)
	# капель в секунду: от площади сбора; 1 м² при полном ливне ~ 60 капель/с на кромку (видимые «порции» воды)
	var rate := flow * catch_area * 60.0
	var stream := smoothstep(0.35, 0.8, flow)            # сильный поток — струи
	var v0 := out_speed * (0.4 + 0.6 * flow)
	_pm.initial_velocity_min = v0 * 0.7
	_pm.initial_velocity_max = v0 * 1.2
	# ветер: ускорение к скорости ветра (время установления ~1 с) — дуги сносит по ветру
	_pm.gravity = Vector3(wind.x, -9.8, wind.z)
	_mat.set_shader_parameter("length_m", lerpf(0.08, 0.45, stream))
	_mat.set_shader_parameter("width", lerpf(0.0035, 0.006, stream))
	var want := clampf(rate * _p.lifetime / float(max_drops), 0.0, 1.0)
	_p.amount_ratio = want
	var on := rate > 0.3
	if _p.emitting != on:
		_p.emitting = on
