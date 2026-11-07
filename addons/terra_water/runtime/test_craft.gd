@tool
class_name TestCraft
extends Node3D
## W21 этап 2, тест (Weather Simulation, клавиша N): малое быстрое судно (как гидроцикл) кругами вокруг своего
## судна - источник волновых частиц (ocean.add_wave_emitter): кильватер Кельвина и полоса пены за ним, качает ящики
## и контейнеры на своём следе. Кинематическое (без физики): идёт по кругу радиуса radius со скоростью speed,
## сидит на воде (высота и наклон - по выборке воды ocean.sample у носа, кормы и бортов).
## Terra (WT10, перенос Mariner scripts/ocean/test_craft.gd): море - TerraOcean.current() (или поле ocean).

@export var radius := 160.0           ## м, радиус круга вокруг центра
@export var speed := 15.0             ## м/с (~29 уз, глиссирование)
@export var length := 3.2             ## м
@export var beam := 1.2               ## м
@export var draft := 0.25             ## м на глиссировании
var ocean: TerraOcean
var center: Node3D                    ## вокруг чего ходит (своё судно); нет - вокруг точки старта
var angle := 0.0                      ## рад, положение на круге
var _c0 := Vector3.ZERO
var _vel := Vector3.ZERO


func _ready() -> void:
	if ocean == null:
		ocean = TerraOcean.current()
	if ocean == null:
		return
	_c0 = global_position
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(beam, 0.7, length)
	mi.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.9, 0.75, 0.1)
	mat.roughness = 0.4
	mi.material_override = mat
	mi.position = Vector3(0, 0.25, 0)
	add_child(mi)
	ocean.add_wave_emitter(self)
	_place(0.0)


func _center() -> Vector3:
	return center.global_position if center and is_instance_valid(center) else _c0


func _physics_process(delta: float) -> void:
	if ocean == null or ocean.paused:
		return
	_place(delta)


func _place(delta: float) -> void:
	angle += speed / maxf(radius, 1.0) * delta
	var c := _center()
	var p := Vector3(c.x + cos(angle) * radius, 0.0, c.z + sin(angle) * radius)
	var fwd := Vector3(-sin(angle), 0.0, cos(angle))          # по кругу против часовой (вид сверху)
	var cv := Vector3.ZERO
	if center is RigidBody3D:
		cv = (center as RigidBody3D).linear_velocity
	_vel = fwd * speed + Vector3(cv.x, 0.0, cv.z)
	var f := _vel.normalized() if _vel.length_squared() > 1e-4 else fwd
	var side := Vector3(f.z, 0.0, -f.x)
	var hb := _h(p + f * length * 0.5)
	var hs := _h(p - f * length * 0.5)
	var hp := _h(p + side * beam * 0.5)
	var hq := _h(p - side * beam * 0.5)
	p.y = (hb + hs + hp + hq) * 0.25 - draft
	# нос по ходу с дифферентом по воде, крен по воде + внутрь поворота
	var dir := (f + Vector3(0.0, (hb - hs) / length, 0.0)).normalized()
	var b := Basis.looking_at(dir, Vector3.UP)
	b = Basis(dir, clampf((hq - hp) / beam, -0.4, 0.4) + 0.15) * b
	global_transform = Transform3D(b, p)


func _h(p: Vector3) -> float:
	ocean.sample(p.x, p.z)
	return ocean.out_height


## Состояние источника волн (ocean.wave_emitters).
func wave_emitter_state() -> Dictionary:
	if not is_inside_tree():
		return {}
	return {"pos": global_position, "vel": _vel, "length": length, "beam": beam, "draft": draft, "foam": 1.0}
