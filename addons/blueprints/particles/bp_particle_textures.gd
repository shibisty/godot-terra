@tool
class_name BpParticleTextures
extends RefCounted
## Текстуры частиц: процедурные спрайты (белый RGB, форма в альфе) и листы из файлов.
##
## Процедурные - порт `procedural()` из particles-sytem/src/render/textures.ts (там их рисует canvas 2D): те же
## радиальные градиенты, круг, кольцо, звезда, комки дыма, квадрат. Файловые листы веба сделаны из Unity Particle
## Pack (курс particles-training) и в репозиторий не кладутся: их ищут в папке `FOLDERS` (первая, где файл есть);
## нет файла - мягкая точка, как в вебе до загрузки картинки.

const SIZE := 128

## Где искать файлы листов.
const FOLDERS := ["res://assets/particles/textures/", "user://particle_textures/"]

static var _cache := {}


## Текстура по id (неизвестная - «soft»).
static func get_texture(id: String) -> Texture2D:
	if _cache.has(id):
		return _cache[id]
	var info: Variant = null
	for t in BpParticlesNodes.TEXTURES:
		if t["id"] == id:
			info = t
	if info == null:
		return get_texture("soft")
	var img: Image = null
	if info.has("file"):
		img = _load_file(info["file"])
		if img == null:
			img = procedural("soft")
	else:
		img = procedural(id)
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_cache[id] = tex
	return tex


## Лист из файла, которого нет (рисуется мягкой точкой одним кадром).
static func missing(id: String) -> bool:
	for t in BpParticlesNodes.TEXTURES:
		if t["id"] == id and t.has("file"):
			return _find(t["file"]) == ""
	return false


## Есть ли файл листа (для статистики редактора).
static func has_file(id: String) -> bool:
	for t in BpParticlesNodes.TEXTURES:
		if t["id"] == id and t.has("file"):
			return _find(t["file"]) != ""
	return false


static func _find(file: String) -> String:
	for dir in FOLDERS:
		if FileAccess.file_exists(dir + file):
			return dir + file
	return ""


static func _load_file(file: String) -> Image:
	var path := _find(file)
	if path == "":
		return null
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	if img == null or img.is_empty():
		return null
	img.convert(Image.FORMAT_RGBA8)
	return img


## Альфа радиального градиента canvas с центром в середине и радиусом SIZE/2 по точкам [позиция, альфа].
static func _radial(stops: Array, r: float) -> float:
	var t := clampf(r, 0.0, 1.0)
	if t <= stops[0][0]:
		return stops[0][1]
	for i in range(1, stops.size()):
		if t <= stops[i][0]:
			var a: Array = stops[i - 1]
			var b: Array = stops[i]
			var f: float = (t - a[0]) / maxf(1e-9, b[0] - a[0])
			return lerpf(a[1], b[1], f)
	return stops[stops.size() - 1][1]


## Процедурный спрайт 128×128 (RGBA8, sRGB).
static func procedural(id: String) -> Image:
	var S := SIZE
	var c := S / 2.0
	var rgba := PackedFloat32Array()
	rgba.resize(S * S * 4)
	for i in S * S:
		rgba[i * 4] = 1.0
		rgba[i * 4 + 1] = 1.0
		rgba[i * 4 + 2] = 1.0
	match id:
		"glow", "ring", "smoke", "star", "soft":
			var stops: Array = [[0.0, 1.0], [0.35, 0.6], [0.7, 0.15], [1.0, 0.0]]
			match id:
				"glow": stops = [[0.0, 1.0], [0.15, 0.8], [0.4, 0.25], [1.0, 0.0]]
				"ring": stops = [[0.0, 0.0], [0.62, 0.05], [0.82, 1.0], [0.9, 0.4], [1.0, 0.0]]
				"star": stops = [[0.0, 1.0], [0.08, 0.7], [0.3, 0.08], [1.0, 0.0]]
				"smoke": stops = [[0.0, 0.55], [0.5, 0.3], [1.0, 0.0]]
			for y in S:
				for x in S:
					var d := Vector2(x + 0.5 - c, y + 0.5 - c).length() / c
					rgba[(y * S + x) * 4 + 3] = _radial(stops, d)
		"hard":
			# круг радиуса c − 3 со сглаженным краем
			for y in S:
				for x in S:
					var d := Vector2(x + 0.5 - c, y + 0.5 - c).length()
					rgba[(y * S + x) * 4 + 3] = clampf(c - 3.0 - d + 0.5, 0.0, 1.0)
		"square":
			for y in S:
				for x in S:
					var inside := x >= 4 and x < S - 4 and y >= 4 and y < S - 4
					rgba[(y * S + x) * 4 + 3] = 1.0 if inside else 0.0
		_:
			return procedural("soft")
	if id == "star":
		# два луча (горизонтальный и вертикальный) полосой 4 px: «lighter» - сложение
		for y in S:
			for x in S:
				var o := (y * S + x) * 4
				var add := 0.0
				for k in 2:
					var along := (x + 0.5) if k == 0 else (y + 0.5)
					var across := (y + 0.5 - c) if k == 0 else (x + 0.5 - c)
					if absf(across) <= 2.0:
						add += _radial([[0.0, 0.0], [0.5, 0.9], [1.0, 0.0]], along / S)
				rgba[o + 3] = minf(1.0, rgba[o + 3] + add)
	if id == "smoke":
		# комки: 40 радиальных пятен серого 255/120, «source-atop» - только там, где уже есть альфа
		var seq := _lcg(7, 160)
		for i in 40:
			var bx: float = c + (seq[i * 4] - 0.5) * S * 0.6
			var by: float = c + (seq[i * 4 + 1] - 0.5) * S * 0.6
			var br: float = 8.0 + seq[i * 4 + 2] * 26.0
			var v: float = 1.0 if seq[i * 4 + 3] > 0.5 else 120.0 / 255.0
			for y in range(maxi(0, int(by - br)), mini(S, int(by + br) + 1)):
				for x in range(maxi(0, int(bx - br)), mini(S, int(bx + br) + 1)):
					var d := Vector2(x + 0.5 - bx, y + 0.5 - by).length() / br
					if d >= 1.0:
						continue
					var sa := 0.5 * (1.0 - d)
					var o := (y * S + x) * 4
					# source-atop: цвет = src·αs + dst·(1 − αs), альфа - прежняя
					for ch in 3:
						rgba[o + ch] = v * sa + rgba[o + ch] * (1.0 - sa)
	var bytes := PackedByteArray()
	bytes.resize(S * S * 4)
	for i in S * S * 4:
		bytes[i] = int(clampf(rgba[i], 0.0, 1.0) * 255.0 + 0.5)
	return Image.create_from_data(S, S, false, Image.FORMAT_RGBA8, bytes)


## Ряд Пака-Миллера (seed·16807 mod 2³¹−1) / (2³¹−1), как `rnd` спрайта дыма веба.
static func _lcg(seed: int, n: int) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	var s := seed
	for i in n:
		s = (s * 16807) % 2147483647
		out.append(s / 2147483647.0)
	return out
