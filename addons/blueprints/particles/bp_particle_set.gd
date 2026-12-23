@tool
class_name BpParticleSet
extends RefCounted
## Частицы структурой массивов (PackedFloat32Array на атрибут, float32 - как Float32Array веба). Код графов читает и
## пишет их прямо: `__S.px[__i]`, `__S.vy[__i] += …`. Порт particles-sytem/src/sim/ParticleSet.ts.

## Атрибуты по порядку (позиция, скорость, ускорение шага, возраст и жизнь, размер, цвет и цвет рождения, поворот,
## температура и топливо, плотность и давление SPH, масса, кадр листа, семя, свои c1 c2, удары, скорость удара, смерть).
const ATTRS := [
	"px", "py", "pz", "vx", "vy", "vz", "ax", "ay", "az", "age", "life", "size", "size0",
	"r", "g", "b", "a", "cr", "cg", "cb", "ca", "rot", "rotv", "temp", "fuel", "dens", "press",
	"mass", "frame", "seed", "c1", "c2", "hits", "vimp", "dead",
]

var px := PackedFloat32Array()
var py := PackedFloat32Array()
var pz := PackedFloat32Array()
var vx := PackedFloat32Array()
var vy := PackedFloat32Array()
var vz := PackedFloat32Array()
var ax := PackedFloat32Array()
var ay := PackedFloat32Array()
var az := PackedFloat32Array()
var age := PackedFloat32Array()
var life := PackedFloat32Array()
var size := PackedFloat32Array()
var size0 := PackedFloat32Array()
var r := PackedFloat32Array()
var g := PackedFloat32Array()
var b := PackedFloat32Array()
var a := PackedFloat32Array()
var cr := PackedFloat32Array()
var cg := PackedFloat32Array()
var cb := PackedFloat32Array()
var ca := PackedFloat32Array()
var rot := PackedFloat32Array()
var rotv := PackedFloat32Array()
var temp := PackedFloat32Array()
var fuel := PackedFloat32Array()
var dens := PackedFloat32Array()
var press := PackedFloat32Array()
var mass := PackedFloat32Array()
var frame := PackedFloat32Array()
var seed := PackedFloat32Array()
var c1 := PackedFloat32Array()
var c2 := PackedFloat32Array()
var hits := PackedFloat32Array()
var vimp := PackedFloat32Array()
var dead := PackedFloat32Array()

var count := 0
var capacity := 0
## История шлейфов: capacity × trail_len × 3, кольцевой буфер на частицу.
var trail := PackedFloat32Array()
var trail_head := PackedInt32Array()
var trail_count := PackedInt32Array()
var trail_len := 0


func _init(p_capacity: int = 0, p_trail_len: int = 0) -> void:
	capacity = p_capacity
	trail_len = p_trail_len
	for k in ATTRS:
		var arr := PackedFloat32Array()
		arr.resize(capacity)
		set(k, arr)
	trail.resize(maxi(1, capacity * trail_len * 3))
	trail_head.resize(capacity)
	trail_count.resize(capacity)


## Новый набор той же формы с живыми частицами (обрезаются по новой ёмкости).
func resized(p_capacity: int, p_trail_len: int = -1) -> BpParticleSet:
	var n := BpParticleSet.new(p_capacity, trail_len if p_trail_len < 0 else p_trail_len)
	var c := mini(count, p_capacity)
	for k in ATTRS:
		var dst: PackedFloat32Array = n.get(k)
		var src: PackedFloat32Array = get(k)
		for i in c:
			dst[i] = src[i]
	n.count = c
	return n


## Частица `from` в слот `to` (при удалении мёртвых).
func move(from: int, to: int) -> void:
	for k in ATTRS:
		var arr: PackedFloat32Array = get(k)
		arr[to] = arr[from]
	var L := trail_len
	if L > 0:
		for q in L * 3:
			trail[to * L * 3 + q] = trail[from * L * 3 + q]
		trail_head[to] = trail_head[from]
		trail_count[to] = trail_count[from]


## Убирает отмеченные `dead`: на место мёртвой - последняя.
func compact() -> void:
	var i := 0
	var d := dead
	while i < count:
		if d[i] > 0:
			var last := count - 1
			if i != last:
				move(last, i)
			count -= 1
		else:
			i += 1
