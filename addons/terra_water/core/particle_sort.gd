@tool
class_name ParticleSort
extends RefCounted
## W25.5: шаги битонической сортировки частиц (shaders/particles/sort.glsl) и её копия на CPU (тест): пары
## (ключ, номер) по убыванию ключа (дальность от камеры; мёртвые - ключ 0, в конец), при равных - по номеру.

const GROUP := 1024        ## пар в общей памяти группы (512 потоков)


## Шаги для n пар (степень 2, >= GROUP): [mode, k, j, групп по 512 потоков].
static func passes(n: int) -> Array:
	var out := []
	out.append([0, 0, 0, n / 512])
	out.append([1, 0, 0, n / GROUP])
	var k := GROUP * 2
	while k <= n:
		var j := k / 2
		while j >= GROUP:
			out.append([3, k, j, n / 2 / 512])
			j /= 2
		out.append([2, k, 0, n / GROUP])
		k *= 2
	out.append([4, 0, 0, n / 512])
	return out


static func _before(a: Vector2i, b: Vector2i) -> bool:
	return a.x > b.x or (a.x == b.x and a.y < b.y)


static func _cmp(kv: Array, i: int, l: int, k: int) -> void:
	var desc := (i & k) == 0
	var a: Vector2i = kv[i]
	var b: Vector2i = kv[l]
	if _before(b, a) if desc else _before(a, b):
		kv[i] = b
		kv[l] = a


## Копия сортировки: keys[i] - ключ частицы i (целое >= 0); возврат - номера в порядке отрисовки. Тот же порядок
## сравнений, что у шейдера (блоки GROUP, затем глобальные шаги).
static func sort(keys: PackedInt64Array) -> PackedInt32Array:
	var n := keys.size()
	var kv := []
	for i in n:
		kv.append(Vector2i(keys[i], i))
	for ps in passes(n):
		var mode: int = ps[0]
		if mode == 1 or mode == 2:
			for base in range(0, n, GROUP):
				var ks := [ps[1]] if mode == 2 else []
				if mode == 1:
					var kk := 2
					while kk <= GROUP:
						ks.append(kk)
						kk *= 2
				for k in ks:
					var j: int = (k / 2) if mode == 1 else GROUP / 2
					while j > 0:
						for t in GROUP / 2:
							var i := base + 2 * t - (t & (j - 1))
							_cmp(kv, i, i + j, k)
						j /= 2
		elif mode == 3:
			var k: int = ps[1]
			var j: int = ps[2]
			for t in n / 2:
				var i := 2 * t - (t & (j - 1))
				_cmp(kv, i, i + j, k)
	var out := PackedInt32Array()
	for e in kv:
		out.append((e as Vector2i).y)
	return out
