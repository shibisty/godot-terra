@tool
class_name TerraOrigin
extends Node
## TS1: плавающее начало координат. Сцена живёт в локальных float32-координатах вокруг начала `origin_*`
## (float64, метры мира). Когда `follow` (камера/игрок) уходит от нуля дальше threshold, начало сдвигается на
## величину, кратную snap (целые метры — сдвиг точный), и все узлы группы GROUP (корни мира: рельеф, объекты,
## камера) переносятся на −сдвиг. Без этого на 100 км шаг float32 ~8 мм — дрожит камера и физика.
##
## Подписчики: сигнал shifted(delta) (delta — на сколько сдвинулось начало; узлы уже перенесены) — для своих
## кэшей в локальных координатах (частицы, отложенные позиции, шейдерные uniform-ы).
## Мировые координаты: world_x(local_x), world_z(local_z), local_x(world_x)...; позиция узла в мире —
## node_world_pos(node) (PackedFloat64Array [x, y, z]).

const GROUP := &"terra_origin_shift"

signal shifted(delta: Vector3)

static var current: TerraOrigin = null

@export var follow: Node3D = null
@export var threshold := 4096.0     ## м от нуля, после которых сдвиг
@export var snap := 1024.0          ## сдвиг кратен этому (степень двойки — точно в float32)
@export var enabled := true

var origin_x := 0.0                 ## мировые м (float64)
var origin_y := 0.0
var origin_z := 0.0
var shift_count := 0


func _enter_tree() -> void:
	current = self
	process_priority = -1000          # раньше всех: остальные в этом кадре уже видят новое начало


func _exit_tree() -> void:
	if current == self:
		current = null


func _process(_delta: float) -> void:
	if enabled and follow != null and is_instance_valid(follow) and follow.is_inside_tree():
		check(follow.global_position)


## Сдвинуть, если позиция (локальная) дальше порога. true — сдвиг был.
func check(local_pos: Vector3) -> bool:
	if absf(local_pos.x) <= threshold and absf(local_pos.z) <= threshold:
		return false
	var d := Vector3(snappedf(local_pos.x, snap), 0.0, snappedf(local_pos.z, snap))
	if d == Vector3.ZERO:
		return false
	shift_by(d)
	return true


## Сдвинуть начало на d (локальные м): узлы группы переносятся на −d.
func shift_by(d: Vector3) -> void:
	origin_x += d.x
	origin_y += d.y
	origin_z += d.z
	for nd in get_tree().get_nodes_in_group(GROUP):
		var n3 := nd as Node3D
		if n3 != null and n3.is_inside_tree() and not _has_shifted_ancestor(n3):
			n3.global_position -= d
	shift_count += 1
	shifted.emit(d)


## Предок тоже в группе — его сдвиг уже перенёс и этот узел.
static func _has_shifted_ancestor(nd: Node) -> bool:
	var p := nd.get_parent()
	while p != null:
		if p.is_in_group(GROUP):
			return true
		p = p.get_parent()
	return false


## Поставить начало так, чтобы точка мира (x, y, z) оказалась в локальном нуле (телепорт; узлы не двигаются).
func set_origin(x: float, y: float, z: float) -> void:
	var d := Vector3(x - origin_x, y - origin_y, z - origin_z)
	shift_by(d)


func world_x(local_x: float) -> float:
	return origin_x + local_x


func world_y(local_y: float) -> float:
	return origin_y + local_y


func world_z(local_z: float) -> float:
	return origin_z + local_z


func local_x(world_x_m: float) -> float:
	return world_x_m - origin_x


func local_y(world_y_m: float) -> float:
	return world_y_m - origin_y


func local_z(world_z_m: float) -> float:
	return world_z_m - origin_z


func to_local_pos(wx: float, wy: float, wz: float) -> Vector3:
	return Vector3(wx - origin_x, wy - origin_y, wz - origin_z)


func node_world_pos(nd: Node3D) -> PackedFloat64Array:
	var p := nd.global_position
	return PackedFloat64Array([origin_x + p.x, origin_y + p.y, origin_z + p.z])
