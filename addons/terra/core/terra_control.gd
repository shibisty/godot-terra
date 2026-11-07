@tool
class_name TerraControl
extends RefCounted
## TS6: control map — 32-битное слово на отсчёт тайла (используются 24 бита: точно в float32 на GPU).
##   base 6 бит | overlay 6 бит << 6 | blend 8 бит << 12 | флаги 4 бита << 20 (зарезервированы, TS6a+).
## base / overlay — id поверхностей библиотеки (TerraSurfaceLibrary, 0..62), 63 — «авто» (поверхность по правилам
## шейдера: трава / скала на склонах / снег выше снеговой линии / песок у воды). blend — доля overlay, 0..255.
## Тайл без control — весь «авто». Краска (TerraBrush PAINT, C++ control_paint) двигает долю к новой поверхности;
## новая вытесняет более слабую из пары.

const AUTO := 63
const DEFAULT := AUTO | (AUTO << 6)


static func encode(base: int, overlay := -1, blend := 0) -> int:
	if overlay < 0:
		overlay = base
	return (base & 63) | ((overlay & 63) << 6) | ((clampi(blend, 0, 255)) << 12)


static func base(c: int) -> int:
	return c & 63


static func overlay(c: int) -> int:
	return (c >> 6) & 63


static func blend(c: int) -> int:
	return (c >> 12) & 255


## Покрасить одно слово поверхностью s с долей k (как в C++; без библиотеки — эта версия).
static func paint(c: int, s: int, k: float) -> int:
	var core = TerraNative.core()
	if core != null and core.has_method("control_paint"):
		return core.call("control_paint", c, s, k)
	var b := c & 63
	var o := (c >> 6) & 63
	var bl := (c >> 12) & 255
	var flags := c & (15 << 20)
	k = clampf(k, 0.0, 1.0)
	if k <= 0.0:
		return c
	s &= 63
	var t := bl / 255.0
	var dir := 0
	if s == b and (bl == 0 or o != s):
		t = t * (1.0 - k)
		dir = -1
	elif s == o:
		t = t + (1.0 - t) * k
		dir = 1
	elif bl <= 127:
		o = s
		t = k
		bl = 0
		dir = 1
	else:
		b = o
		o = s
		t = k
		bl = 0
		dir = 1
	var nb := int(roundf(t * 255.0))
	if nb == bl and dir != 0:
		nb += dir
	nb = clampi(nb, 0, 255)
	if nb >= 255:
		b = o
		nb = 0
	if nb == 0:
		o = b
	return b | (o << 6) | (nb << 12) | flags


## Веса поверхностей слова: {id: доля}.
static func weights(c: int) -> Dictionary:
	var b := base(c)
	var o := overlay(c)
	var t := blend(c) / 255.0
	var w := {}
	w[b] = 1.0 - t
	w[o] = w.get(o, 0.0) + t
	return w


## Control как float32 для текстуры GPU (24 бита — точно).
static func to_float(c: PackedInt32Array) -> PackedFloat32Array:
	var core = TerraNative.core()
	if core != null and core.has_method("control_float"):
		return core.call("control_float", c)
	var out := PackedFloat32Array()
	out.resize(c.size())
	for i in c.size():
		out[i] = float(c[i] & 0xFFFFFF)
	return out
