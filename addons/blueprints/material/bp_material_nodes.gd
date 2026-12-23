@tool
class_name BpMaterialNodes
extends RefCounted
## Узлы редактора материалов: тип Surface (PBR-материал), смешивание поверхностей и целых шейдеров, нормали
## в касательном пространстве, карта деформации (следы, колеи) и состояния (мокро, лёд, снег, сухо) с
## движущимися фронтами. Пины Surface несут структуру `Surface` (см. `BpMaterialLib`). Нормали здесь -
## в касательном пространстве (x = +U, y = +V, z - из поверхности); «Вывод материала» делает из последней
## нормаль освещения.
##
## Порт packages/material/src/nodes-material.ts и nodes.ts из blueprintsjs (MIT): те же типы, пины,
## настройки и тот же код GLSL.

## Порядок палитры.
const CATEGORIES := ["input", "surface", "texture", "normal", "color", "converter", "vector", "deform", "state", "effect", "output"]

## Цвета заголовков категорий.
const CATEGORY_COLORS := {
	"input": "#8a3b3b", "texture": "#a35f22", "color": "#8c8a24", "converter": "#2f6f86", "vector": "#5252a3",
	"effect": "#2e7d5b", "output": "#9b2f2f", "surface": "#2f8a5f", "normal": "#4b5fb5", "deform": "#7a5530", "state": "#3a6f9a",
}

## Английские названия категорий (перевод - `cat.<id>`).
const CATEGORY_TITLES := {
	"input": "Input", "surface": "Material", "texture": "Texture", "normal": "Normals", "color": "Color", "converter": "Converter",
	"vector": "Vector", "deform": "Deformation", "state": "States", "effect": "Effects", "output": "Output",
}

## Цвета пинов.
const SOCKET_COLORS := {"number": "#a1a1a1", "vec3": "#7b7bd6", "color": "#d9d233", "surface": "#3fc77f", "any": "#a1a1a1"}

## Пины узла Surface по полям: [поле, id пина, подпись, умолчание, тип GLSL, тип выхода].
const FIELD_PINS := [
	["albedo", "Albedo", "Albedo", "#8c7a64", "vec3", "color"],
	["alpha", "Alpha", "Alpha", 1, "float", "number"],
	["normal", "Normal", "Normal", "0, 0, 1", "vec3", "vec3"],
	["roughness", "Roughness", "Roughness", 0.6, "float", "number"],
	["metallic", "Metallic", "Metallic", 0, "float", "number"],
	["specular", "Specular", "Specular", 0.5, "float", "number"],
	["height", "Height", "Height", 0.5, "float", "number"],
	["ao", "AO", "AO", 1, "float", "number"],
	["emission", "Emission", "Emission", "0, 0, 0", "vec3", "color"],
	["porosity", "Porosity", "Porosity", 0.5, "float", "number"],
	["water", "Water", "Water", 0, "float", "number"],
	["cover", "Cover", "Cover", 0, "float", "number"],
	["depth", "WaterDepth", "Water Depth", 0, "float", "number"],
]

## Имена проектов-материалов (подсказки узла «Шейдер», «Вывод состояния»); редактор держит список в актуальном виде.
static var shader_options: Array = []
## Имена проектов-состояний (подсказки «Применить состояние», «Канал состояния»).
static var state_options: Array = []


static func _inp(id: String, label: String, d: Variant) -> Dictionary:
	return {"id": id, "type": "any", "label": label, "default": d}


static func _pin(type: String, id: String, label: String) -> Dictionary:
	return {"id": id, "type": type, "label": label}


static func _fo(id: String, label: String) -> Dictionary:
	return _pin("number", id, label)


static func _vo(id: String, label: String) -> Dictionary:
	return _pin("vec3", id, label)


static func _so(id: String, label: String) -> Dictionary:
	return _pin("surface", id, label)


## Вход Surface: только провода Surface, без значения.
static func _sin(id: String, label: String) -> Dictionary:
	return {"id": id, "type": "surface", "label": label, "default": ""}


## `String(v ?? '').trim()` из JS.
static func _str(v: Variant) -> String:
	return "" if v == null else BpGlsl._trim(BpGlsl.js_string(v))


## `Math.round(Number(v) || d)` из JS.
static func _round_or(v: Variant, d: float) -> float:
	var x := BpGlsl.num(v)
	if is_nan(x) or x == 0:
		x = d
	return BpGlsl.js_round(x)


## Число как его печатает шаблон JS (`${n}`).
static func _js(n: float) -> String:
	return BpGlsl.js_string(n)


## Несвязанный вход в проекте-состоянии читает количество / тенденцию самого состояния.
static func _state_in(c: BpMaterialContext, pin_id: String, param: String) -> String:
	return param if not c.linked(pin_id) and c.scope == "state" else c.inp(pin_id, "float")


## Функции с производными: в вершинной стадии - ровная нормаль и предупреждение.
static func _fragment_only(c: BpMaterialContext) -> bool:
	if c.stage == "fragment":
		return true
	c.warn("fragment-only")
	return false


## «Вывод материала».
static func output(graph: String) -> Dictionary:
	var inp := BpGlslNodes.value_input
	return {
		"type": "out.material", "category": "output", "title": "Material Output", "graph": graph,
		"keywords": ["result", "surface", "final", "psx", "ps1", "affine", "snap", "pbr", "displacement", "triplanar", "biplanar", "projection"],
		"description": "The result. Surface (a PBR material: Surface, Mix Surfaces, Shader, states…) is lit in the preview; without it Color / Alpha / Normal make an unlit shader as in the shader editor. Displacement moves vertices along the normal by Displacement × Displacement Scale (e.g. Deformation → Height, in metres). Vertex Snap X / Y round vertices to a clip-space grid (PS1: 160 × 120; 0 = off). Affine Mapping 1 interpolates UVs linearly in screen space, like the PS1. Projection maps a Surface onto a mesh without the UV square: Triplanar evaluates it in three planes along the object axes and blends them by the normal, Biplanar in the two most facing ones (cheaper); Projection Size is the metres per UV square of the material (the object origin at its middle), Projection Sharpness how narrow the blends are. Prints stay in the mesh UVs.",
		"props": [
			{"id": "dispScale", "type": "number", "label": "Displacement Scale", "default": 1},
			{"id": "snapX", "type": "number", "label": "Vertex Snap X", "default": 0},
			{"id": "snapY", "type": "number", "label": "Vertex Snap Y", "default": 0},
			{"id": "affine", "type": "number", "label": "Affine Mapping", "default": 0},
			{"id": "projection", "type": "select", "label": "Projection", "default": "uv", "options": [
				{"value": "uv", "label": "Mesh UV"}, {"value": "triplanar", "label": "Triplanar"}, {"value": "biplanar", "label": "Biplanar"},
			]},
			{"id": "projSize", "type": "number", "label": "Projection Size, m", "default": 4},
			{"id": "projSharpness", "type": "number", "label": "Projection Sharpness", "default": 4},
		],
		"ports": {
			"inputs": [
				_sin("Surface", "Surface"), inp.call("Color", "Color", "#cccccc"), inp.call("Alpha", "Alpha", 1), inp.call("Offset", "Vertex Offset", "0,0,0"),
				inp.call("Displacement", "Displacement", 0), inp.call("Normal", "Normal", "normal"),
			],
			"outputs": [],
		},
		"glsl": func(_c: BpGlslContext) -> Dictionary: return {},
	}


## Узлы материалов (после общих узлов и «Вывода материала»).
static func create(graph: String) -> Array:
	var out: Array = []
	for d in _defs():
		d["graph"] = graph
		out.append(d)
	return out


static func _defs() -> Array:
	return [
		# ------------------------------------------------------------------ Surface
		{
			"type": "mat.surface", "category": "surface", "title": "Surface",
			"keywords": ["pbr", "principled", "bsdf", "material", "albedo", "roughness", "make"],
			"description": "Builds a PBR surface. With Base connected only the connected inputs change it (an override); without Base every input is used. Normal is tangent-space (0, 0, 1 = flat), Height is the relief 0..1 used by height blends and states, Porosity says how much it darkens when wet.",
			"ports": {
				"inputs": [_sin("Base", "Base")] + FIELD_PINS.map(func(p: Array) -> Dictionary: return _inp(p[1], p[2], p[3])),
				"outputs": [_so("Surface", "Surface")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				var t := c.tmp("surf")
				var base := c.linked("Base")
				c.line("Surface %s = %s;" % [t, c.inp("Base", "surface") if base else "bp_surf_default()"])
				for p in FIELD_PINS:
					if base and not c.linked(p[1]):
						continue
					var v := c.inp(p[1], p[4])
					c.line("%s.%s = %s;" % [t, p[0], ("normalize(%s + vec3(0.0, 0.0, 0.00001))" % v) if p[0] == "normal" else v])
				return {"Surface": t},
		},
		{
			"type": "mat.break", "category": "surface", "title": "Break Surface",
			"keywords": ["split", "separate", "channels", "fields"],
			"ports": {
				"inputs": [_sin("Surface", "Surface")],
				"outputs": FIELD_PINS.map(func(p: Array) -> Dictionary: return _pin(p[5], p[1], p[2])),
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				var t := c.tmp("surf")
				c.line("Surface %s = %s;" % [t, c.inp("Surface", "surface")])
				var r := {}
				for p in FIELD_PINS:
					r[p[1]] = "%s.%s" % [t, p[0]]
				return r,
		},
		{
			"type": "mat.mix", "category": "surface", "title": "Mix Surfaces",
			"keywords": ["blend", "layer", "lerp", "height blend", "splat"],
			"description": "Mixes two surfaces by Factor. Height mode: around the middle the higher surface wins (stones poke out of sand, moss grows in the low spots of B); Sharpness 0..1 sets how hard the edge is. Mask is the weight of B actually used.",
			"props": [{"id": "mode", "type": "select", "label": "Mode", "default": "height", "options": [{"value": "linear", "label": "Linear"}, {"value": "height", "label": "By height"}]}],
			"ports": {
				"inputs": [_sin("A", "A"), _sin("B", "B"), _inp("Factor", "Factor", 0.5), _inp("Sharpness", "Sharpness", 0.7)],
				"outputs": [_so("Surface", "Surface"), _fo("Mask", "Mask")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				var a := c.tmp("a")
				var b := c.tmp("b")
				var w := c.tmp("w")
				c.line("Surface %s = %s;" % [a, c.inp("A", "surface")])
				c.line("Surface %s = %s;" % [b, c.inp("B", "surface")])
				if BpGlslNodes._key(c.prop("mode")) == "linear":
					c.line("float %s = clamp(%s, 0.0, 1.0);" % [w, c.inp("Factor", "float")])
				else:
					c.use("hblend")
					c.line("float %s = bp_hblend(%s.height, %s.height, %s, %s);" % [w, a, b, c.inp("Factor", "float"), c.inp("Sharpness", "float")])
				c.use("surface")
				return {"Surface": "bp_surf_mix(%s, %s, %s)" % [a, b, w], "Mask": w},
		},
		{
			"type": "mat.shader", "category": "surface", "title": "Shader",
			"keywords": ["material", "reference", "sub", "include", "layer", "project"],
			"description": "The Surface of another material project, by name: build each material once (mud, gravel, grass) and mix them here. Editing that project updates every material that uses it.",
			"props": [{"id": "shader", "type": "string", "label": "Material", "default": "", "options": shader_options}],
			"ports": {"inputs": [], "outputs": [_so("Surface", "Surface")]},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				var fn := c.graph(_str(c.prop("shader")), "material")
				return {"Surface": (fn + "()") if fn != "" else "bp_surf_default()"},
		},
		{
			"type": "mat.soil", "category": "surface", "title": "Soil Profile",
			"keywords": ["soil", "layers", "strata", "dig", "depth", "ground", "cut", "horizon", "destruction"],
			"description": "What a cut through the ground shows, by Depth (m) below the top: a grainy gradient from dark humus (Top) through loam (Middle) to clay-sand (Bottom) over Thickness (m), the boundaries wavy (Wobble, m), faint bands, pebbles more often deeper. Grains (Grain, m) are three-dimensional — Position in metres — so the walls of a pit and the sides of a block show them alike. Vector and Metres per Unit give the normal of the grains.",
			"ports": {
				"inputs": [
					_inp("Position", "Position", "pos"), _inp("Depth", "Depth", 0), _inp("Grain", "Grain", 0.004), _inp("Top", "Top", "#3a2b1f"),
					_inp("Middle", "Middle", "#7a5a3b"), _inp("Bottom", "Bottom", "#a6895f"), _inp("Wobble", "Wobble", 0.08),
					_inp("Thickness", "Thickness", 1), _inp("Vector", "Vector", "uv"), _inp("Scale", "Metres per Unit", 4),
				],
				"outputs": [_so("Surface", "Surface"), _fo("Height", "Height")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use("soil")
				var p := c.tmp("p")
				var h := c.tmp("sh")
				var s := c.tmp("soil")
				c.line("vec3 %s = %s;" % [p, c.inp("Position", "vec3")])
				c.line("float %s = 0.0;" % h)
				var lod := ("length(fwidth(%s))" % p) if c.stage == "fragment" else "0.0"
				c.line("Surface %s = bp_soil(%s, %s, %s, %s, %s, %s, %s, %s, %s, %s);" % [s, p, c.inp("Depth", "float"), c.inp("Grain", "float"),
					c.inp("Top", "vec3"), c.inp("Middle", "vec3"), c.inp("Bottom", "vec3"), c.inp("Wobble", "float"), c.inp("Thickness", "float"), lod, h])
				if c.stage == "fragment":
					c.use("tsbump")
					c.line("%s.normal = bp_ts_bump(%s, 1.0 / max(%s, 1e-4), (%s).xy);" % [s, h, c.inp("Scale", "float"), c.inp("Vector", "vec3")])
				return {"Surface": s, "Height": h},
		},
		{
			"type": "mat.adjust", "category": "surface", "title": "Adjust Surface",
			"keywords": ["tint", "tweak", "variation", "roughness", "height", "contrast"],
			"description": "Tweaks a surface: tint the albedo, scale and shift roughness and height, scale the normal.",
			"ports": {
				"inputs": [
					_sin("Surface", "Surface"), _inp("Tint", "Tint", "#ffffff"), _inp("RoughMul", "Roughness ×", 1), _inp("RoughAdd", "Roughness +", 0),
					_inp("HeightMul", "Height ×", 1), _inp("HeightAdd", "Height +", 0), _inp("NormalStrength", "Normal Strength", 1),
				],
				"outputs": [_so("Surface", "Surface")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				var t := c.tmp("surf")
				c.use("tsnormal")
				c.line("Surface %s = %s;" % [t, c.inp("Surface", "surface")])
				c.line("%s.albedo *= %s;" % [t, c.inp("Tint", "vec3")])
				c.line("%s.roughness = clamp(%s.roughness * %s + %s, 0.0, 1.0);" % [t, t, c.inp("RoughMul", "float"), c.inp("RoughAdd", "float")])
				c.line("%s.height = %s.height * %s + %s;" % [t, t, c.inp("HeightMul", "float"), c.inp("HeightAdd", "float")])
				c.line("%s.normal = bp_ts_strength(%s.normal, %s);" % [t, t, c.inp("NormalStrength", "float")])
				return {"Surface": t},
		},

		# ------------------------------------------------------------------ Normals
		{
			"type": "nrm.map", "category": "normal", "title": "Tangent Normal Map",
			"keywords": ["normal map", "tangent", "opengl", "directx", "relief"],
			"description": "Normal-map colour (read the image as Non-colour) → tangent-space normal. DirectX maps have the green channel flipped.",
			"props": [{"id": "convention", "type": "select", "label": "Convention", "default": "opengl", "options": [{"value": "opengl", "label": "OpenGL (Y+)"}, {"value": "directx", "label": "DirectX (Y−)"}]}],
			"ports": {"inputs": [_inp("Color", "Color", "0.5, 0.5, 1"), _inp("Strength", "Strength", 1)], "outputs": [_vo("Normal", "Normal")]},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use("tsnormal")
				var t := c.tmp("nm")
				c.line("vec3 %s = %s * 2.0 - 1.0;" % [t, c.inp("Color", "vec3")])
				if BpGlslNodes._key(c.prop("convention")) == "directx":
					c.line("%s.y = -%s.y;" % [t, t])
				return {"Normal": "bp_ts_strength(normalize(%s + vec3(0.0, 0.0, 0.00001)), %s)" % [t, c.inp("Strength", "float")]},
		},
		{
			"type": "nrm.bump", "category": "normal", "title": "Height to Normal",
			"keywords": ["bump", "height", "relief", "derivative"],
			"description": "Height → tangent-space normal (screen-space derivatives, fragment stage only). Depth: relief per UV unit; start around 0.01–0.05.",
			"ports": {"inputs": [_inp("Height", "Height", 0), _inp("Depth", "Depth", 0.02), _inp("Vector", "Vector", "uv")], "outputs": [_vo("Normal", "Normal")]},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				if not _fragment_only(c):
					return {"Normal": "vec3(0.0, 0.0, 1.0)"}
				c.use("tsbump")
				return {"Normal": "bp_ts_bump(%s, %s, (%s).xy)" % [c.inp("Height", "float"), c.inp("Depth", "float"), c.inp("Vector", "vec3")]},
		},
		{
			"type": "nrm.blend", "category": "normal", "title": "Blend Normals",
			"keywords": ["combine", "detail", "rnm", "reoriented", "whiteout", "layer"],
			"description": "Puts a detail normal on a base normal. Reoriented (RNM) keeps the detail following the base slope, Whiteout is cheaper, Linear just averages. Factor fades the detail.",
			"props": [{"id": "mode", "type": "select", "label": "Mode", "default": "rnm", "options": [
				{"value": "rnm", "label": "Reoriented (RNM)"}, {"value": "whiteout", "label": "Whiteout"}, {"value": "linear", "label": "Linear"},
			]}],
			"ports": {
				"inputs": [_inp("Base", "Base", "0, 0, 1"), _inp("Detail", "Detail", "0, 0, 1"), _inp("Factor", "Factor", 1)],
				"outputs": [_vo("Normal", "Normal")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use("tsnormal")
				var b := c.tmp("base")
				var d := c.tmp("detail")
				c.line("vec3 %s = normalize(%s + vec3(0.0, 0.0, 0.00001));" % [b, c.inp("Base", "vec3")])
				c.line("vec3 %s = normalize(mix(vec3(0.0, 0.0, 1.0), normalize(%s + vec3(0.0, 0.0, 0.00001)), clamp(%s, 0.0, 1.0)));" % [d, c.inp("Detail", "vec3"), c.inp("Factor", "float")])
				var mode := BpGlslNodes._key(c.prop("mode"))
				var n := "bp_rnm(%s, %s)" % [b, d]
				if mode == "whiteout":
					n = "bp_whiteout(%s, %s)" % [b, d]
				elif mode == "linear":
					n = "normalize(%s + %s)" % [b, d]
				return {"Normal": n},
		},
		{
			"type": "nrm.strength", "category": "normal", "title": "Normal Strength",
			"keywords": ["flatten", "intensity", "scale"],
			"ports": {"inputs": [_inp("Normal", "Normal", "0, 0, 1"), _inp("Strength", "Strength", 1)], "outputs": [_vo("Normal", "Normal")]},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use("tsnormal")
				return {"Normal": "bp_ts_strength(normalize(%s + vec3(0.0, 0.0, 0.00001)), %s)" % [c.inp("Normal", "vec3"), c.inp("Strength", "float")]},
		},
		{
			"type": "nrm.ripples", "category": "normal", "title": "Rain Ripples",
			"keywords": ["rain", "drops", "puddle", "water", "rings"],
			"description": "Rings of raindrops on standing water → tangent-space normal. Rate 0..1 = how many cells have a drop; use it on puddles (Wet node).",
			"ports": {
				"inputs": [_inp("Vector", "Vector", "uv"), _inp("Scale", "Scale", 24), _inp("Rate", "Rate", 0.5), _inp("Strength", "Strength", 0.6), _inp("Time", "Time", "")],
				"outputs": [_vo("Normal", "Normal")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use("ripples")
				var time := c.inp("Time", "float") if c.linked("Time") else "uTime"
				return {"Normal": "bp_ripples((%s).xy, %s, %s, %s, %s)" % [c.inp("Vector", "vec3"), c.inp("Scale", "float"), c.inp("Rate", "float"), c.inp("Strength", "float"), time]},
		},
		{
			"type": "tex.cracks", "category": "texture", "title": "Cracks",
			"keywords": ["crack", "voronoi", "mud", "ice", "dry", "cells", "tiles"],
			"description": "A network of cracks (edges of Voronoi cells): dried mud, cracked ice, crazed paint. Mask is 1 in a crack, Cell a random value per cell.",
			"ports": {
				"inputs": [_inp("Vector", "Vector", "uv"), _inp("Scale", "Scale", 8), _inp("Width", "Width", 0.06), _inp("Jitter", "Jitter", 1)],
				"outputs": [_fo("Mask", "Mask"), _fo("Cell", "Cell"), _fo("Distance", "Distance")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use("cracks")
				var t := c.tmp("crk")
				c.line("vec3 %s = bp_cracks((%s).xy * %s, %s, %s);" % [t, c.inp("Vector", "vec3"), c.inp("Scale", "float"), c.inp("Width", "float"), c.inp("Jitter", "float")])
				return {"Mask": t + ".x", "Cell": t + ".y", "Distance": t + ".z"},
		},
		{
			"type": "tex.cascade", "category": "texture", "title": "Fractal Cascade",
			"keywords": ["fractal", "entropy", "fbm", "clusters", "variation", "no repeat", "multifractal", "genome"],
			"description": "A fractal without repetition: every level has its own clusters (Cluster Size, shrinking with the level), and each cluster mutates the parameters it inherits from its parent cluster by Entropy · Decay^level — amplitude, rotation, stretch, lacunarity and the generator itself (Generator Entropy: smooth ↔ ridged). Levels finer than a pixel fade out and are not computed (Levels up to 12: from metres down to grains of sand when the camera comes close); Fine is the share of the relief lost below the pixel — add it to the roughness. Tone and Genome are the clusters’ genes (0..1) to vary colour, roughness, porosity…",
			"props": [{"id": "levels", "type": "number", "label": "Levels", "default": 5}, {"id": "seed", "type": "number", "label": "Seed", "default": 1}],
			"ports": {
				"inputs": [
					_inp("Vector", "Vector", "uv"), _inp("Scale", "Scale", 8), _inp("ClusterSize", "Cluster Size", 0.3), _inp("Entropy", "Entropy", 0.5),
					_inp("Decay", "Entropy Decay", 0.6), _inp("Gain", "Roughness", 0.5), _inp("Lacunarity", "Lacunarity", 2.1), _inp("Ridged", "Ridged", 0),
					_inp("GenEntropy", "Generator Entropy", 0.5),
				],
				"outputs": [_fo("Height", "Height"), _fo("Tone", "Tone"), _vo("Genome", "Genome"), _fo("Cluster", "Cluster"), _fo("Edge", "Edge"), _fo("Fine", "Fine")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use("cascade")
				var uv := c.tmp("p")
				var g := c.tmp("gen")
				var m := c.tmp("macro")
				var id := c.tmp("cid")
				var e := c.tmp("cedge")
				var h := c.tmp("h")
				var lost := c.tmp("lost")
				var levels := maxf(1, minf(12, _round_or(c.prop("levels"), 5)))
				var seed := _round_or(c.prop("seed"), 0)
				c.line("vec2 %s = (%s).xy;" % [uv, c.inp("Vector", "vec3")])
				c.line("vec4 %s = vec4(0.0);" % g)
				c.line("vec4 %s = vec4(0.0);" % m)
				c.line("float %s = 0.0;" % id)
				c.line("float %s = 0.0;" % e)
				c.line("float %s = 0.0;" % lost)
				var lod := ("length(fwidth(%s))" % uv) if c.stage == "fragment" else "0.0"
				c.line("float %s = bp_cascade(%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s);" % [h, uv, c.inp("Scale", "float"),
					c.inp("ClusterSize", "float"), _js(levels), c.inp("Entropy", "float"), c.inp("Decay", "float"), c.inp("Gain", "float"),
					c.inp("Lacunarity", "float"), c.inp("Ridged", "float"), c.inp("GenEntropy", "float"), _js(seed), lod, g, m, id, e, lost])
				return {"Height": h, "Tone": "(%s.x * 0.5 + 0.5)" % m, "Genome": "(%s.xyz * 0.5 + 0.5)" % g, "Cluster": id, "Edge": e, "Fine": lost},
		},
		{
			"type": "tex.genome", "category": "texture", "title": "Cluster Genome",
			"keywords": ["entropy", "random", "cluster", "cell", "variation", "per patch"],
			"description": "Random genes of soft clusters (cells of Size, in Vector units): four values 0..1 per cluster, blended over Softness at the borders so nothing jumps. Drive anything with them: porosity, tint, where bark peels, which patch dries first.",
			"props": [{"id": "seed", "type": "number", "label": "Seed", "default": 7}],
			"ports": {
				"inputs": [_inp("Vector", "Vector", "uv"), _inp("Size", "Size", 0.1), _inp("Softness", "Softness", 0.3)],
				"outputs": [_fo("A", "A"), _fo("B", "B"), _fo("C", "C"), _fo("D", "D"), _fo("Cluster", "Cluster"), _fo("Edge", "Edge")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use("cluster")
				var g := c.tmp("gene")
				var id := c.tmp("cid")
				var e := c.tmp("cedge")
				c.line("float %s = 0.0;" % id)
				c.line("float %s = 0.0;" % e)
				c.line("vec4 %s = bp_cluster((%s).xy / max(%s, 0.0001), 0, %s, %s, %s, %s) * 0.5 + 0.5;" % [g, c.inp("Vector", "vec3"), c.inp("Size", "float"),
					_js(_round_or(c.prop("seed"), 0)), c.inp("Softness", "float"), id, e])
				return {"A": g + ".x", "B": g + ".y", "C": g + ".z", "D": g + ".w", "Cluster": id, "Edge": e},
		},
		{
			"type": "tex.grain", "category": "texture", "title": "Grains",
			"keywords": ["sand", "silt", "grain", "snow", "frost", "crystal", "glint", "sparkle", "pixel", "speckle"],
			"description": "Round grains in a jittered pixel grid, of two sizes (Size and 0.45·Size, in Vector units; Spread varies them): sand and silt of dry mud, snow and frost crystals. Fac: each grain’s own tone (gaps darker); Height: their domes; Normal: each grain tilted (facets that glint in the sun); grains smaller than a pixel fade to the mean and are counted in Fine (→ roughness), so they never shimmer.",
			"props": [{"id": "seed", "type": "number", "label": "Seed", "default": 1}],
			"ports": {
				"inputs": [_inp("Vector", "Vector", "uv"), _inp("Size", "Size", 0.002), _inp("Spread", "Spread", 0.5)],
				"outputs": [_fo("Fac", "Fac"), _fo("Height", "Height"), _vo("Normal", "Normal"), _fo("Fine", "Fine")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use("grain")
				var p := c.tmp("p")
				var v := c.tmp("grain")
				var h := c.tmp("gh")
				var n := c.tmp("gn")
				var fine := c.tmp("gfine")
				c.line("vec2 %s = (%s).xy;" % [p, c.inp("Vector", "vec3")])
				c.line("float %s = 0.0;" % h)
				c.line("vec3 %s = vec3(0.0, 0.0, 1.0);" % n)
				c.line("float %s = 0.0;" % fine)
				var lod := ("length(fwidth(%s))" % p) if c.stage == "fragment" else "0.0"
				c.line("float %s = bp_grain(%s, %s, %s, %s, %s, %s, %s, %s);" % [v, p, c.inp("Size", "float"), c.inp("Spread", "float"),
					_js(_round_or(c.prop("seed"), 0)), lod, h, n, fine])
				return {"Fac": v, "Height": h, "Normal": n, "Fine": fine},
		},
		{
			"type": "tex.strands", "category": "texture", "title": "Strands",
			"keywords": ["fur", "hair", "grass", "moss", "fibre", "pile", "velvet", "shell", "volume", "strand"],
			"description": "Strands as a volume over the surface (materials only): the view ray goes down through a slab Depth metres thick and meets single strands — Density per Vector unit (Metres per Unit: the Vector’s scale), Thickness (part of the spacing), each with its own length (Length Variation), Lean and Bend in its own direction, Taper: thinning to a needle (1) or a blunt shoot with a rounded top (0); Length (0..1) shortens them and Coverage keeps only that share — connect a thickness map: a thin layer, bare patches; Leafy puts leaves along them (moss stems), Clump gathers them into tufts (Clump Size: strands across) that dome like cushions, Comb lays them towards one direction (Comb Direction). Far away they blend into a velvet. Cover: how much the strands hide the ground; Height 0..1 (ground .. top); Tip: where along the strand (0 base .. 1 tip); Tone: per strand; Tuft: per tuft; AO: darker deeper; Normal: the strands’ own.",
			"props": [{"id": "layers", "type": "number", "label": "Layers", "default": 48}, {"id": "seed", "type": "number", "label": "Seed", "default": 1}],
			"ports": {
				"inputs": [
					_inp("Vector", "Vector", "uv"), _inp("Scale", "Metres per Unit", 1), _inp("Depth", "Depth, m", 0.02), _inp("Density", "Density", 300),
					_inp("Thickness", "Thickness", 0.18), _inp("Taper", "Taper", 1), _inp("Length", "Length", 1), _inp("Coverage", "Coverage", 1),
					_inp("Lean", "Lean", 0.3), _inp("Bend", "Bend", 0.5), _inp("LengthVar", "Length Variation", 0.4), _inp("Clump", "Clump", 0),
					_inp("Leafy", "Leafy", 0), _inp("ClumpSize", "Clump Size", 7), _inp("Comb", "Comb", 0), _inp("CombAngle", "Comb Direction, °", 0),
				],
				"outputs": [_fo("Cover", "Cover"), _fo("Height", "Height"), _fo("Tip", "Tip"), _fo("Tone", "Tone"), _fo("Tuft", "Tuft"), _fo("AO", "AO"), _vo("Normal", "Normal")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				if not _fragment_only(c):
					return {"Cover": "1.0", "Height": "1.0", "Tip": "1.0", "Tone": "0.5", "Tuft": "0.5", "AO": "1.0", "Normal": "vec3(0.0, 0.0, 1.0)"}
				c.use("strands")
				var p := c.tmp("p")
				var r := c.tmp("st")
				var tone := c.tmp("stone")
				var n := c.tmp("sn")
				var tuft := c.tmp("stuft")
				var dir := c.tmp("sdir")
				var dv := c.tmp("sdv")
				var layers := maxf(8, minf(96, _round_or(c.prop("layers"), 48)))
				c.line("vec2 %s = (%s).xy;" % [p, c.inp("Vector", "vec3")])
				c.line("vec2 %s = vec2(0.0);" % dir)
				c.line("float %s = %s / max(%s, 1e-6);" % [dv, c.inp("Depth", "float"), c.inp("Scale", "float")])
				c.line("{")
				c.line("  vec3 dp1 = -dFdx(BP_VIEWDIR); vec3 dp2 = -dFdy(BP_VIEWDIR); vec2 du1 = dFdx(%s); vec2 du2 = dFdy(%s);" % [p, p])
				c.line("  float det = du1.x * du2.y - du1.y * du2.x;")
				c.line("  if (abs(det) > 1e-14) {")
				c.line("    vec3 T = (dp1 * du2.y - dp2 * du1.y) / det; vec3 B = (dp2 * du1.x - dp1 * du2.x) / det;")
				c.line("    vec3 N = normalize(cross(T, B)); if (dot(N, BP_NORMALV) < 0.0) N = -N;")
				c.line("    vec3 V = normalize(BP_VIEWDIR);")
				c.line("    %s = -vec2(dot(V, T) / max(dot(T, T), 1e-12), dot(V, B) / max(dot(B, B), 1e-12)) * %s / max(dot(V, N), 0.08);" % [dir, c.inp("Depth", "float")])
				c.line("  }")
				c.line("}")
				c.line("float %s = 0.5;" % tone)
				c.line("vec3 %s = vec3(0.0, 0.0, 1.0);" % n)
				c.line("float %s = 0.5;" % tuft)
				var args := [p, dir, dv]
				for pin in ["Density", "Thickness", "Lean", "Bend", "LengthVar", "Clump", "Leafy", "Comb"]:
					args.append(c.inp(pin, "float"))
				args.append("radians(%s)" % c.inp("CombAngle", "float"))
				for pin in ["ClumpSize", "Taper", "Length", "Coverage"]:
					args.append(c.inp(pin, "float"))
				args.append_array([_js(layers), _js(_round_or(c.prop("seed"), 0)), "sqrt(length(dFdx(%s)) * length(dFdy(%s)))" % [p, p], tone, n, tuft])
				c.line("vec4 %s = bp_strands(%s);" % [r, ", ".join(args)])
				return {"Cover": r + ".x", "Height": r + ".y", "Tip": r + ".z", "Tone": tone, "Tuft": tuft, "AO": r + ".w", "Normal": n},
		},
		{
			"type": "tex.cushions", "category": "texture", "title": "Cushions",
			"keywords": ["moss", "hummock", "tussock", "dome", "bump", "clump", "cushion", "cells"],
			"description": "Rounded domes on jittered cells (1/Scale in Vector units; Spread varies their size), merged by a smooth maximum (Softness) so they swell into each other with soft creases: moss cushions, tussocks, clods. Height 0..1, Cell: id of the dome on top, Crease: 1 where two domes meet.",
			"ports": {
				"inputs": [_inp("Vector", "Vector", "uv"), _inp("Scale", "Scale", 6), _inp("Jitter", "Jitter", 0.9), _inp("Spread", "Spread", 0.5), _inp("Softness", "Softness", 0.15)],
				"outputs": [_fo("Height", "Height"), _fo("Cell", "Cell"), _fo("Crease", "Crease")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use("cushions")
				var r := c.tmp("cu")
				c.line("vec3 %s = bp_cushions((%s).xy * %s, %s, %s, %s);" % [r, c.inp("Vector", "vec3"), c.inp("Scale", "float"), c.inp("Jitter", "float"), c.inp("Spread", "float"), c.inp("Softness", "float")])
				return {"Height": r + ".x", "Cell": r + ".y", "Crease": r + ".z"},
		},
		{
			"type": "tex.cracknet", "category": "texture", "title": "Natural Cracks",
			"keywords": ["crack", "dry", "mud", "crust", "desiccation", "erosion", "fractal", "drought", "plates"],
			"description": "Crack network like dried mud: plates of 1/Scale (Vector units) whose cracks wander (Warp: fractal domain warp), split into smaller plates over Levels (each 2.3× finer, thinner, shallower; Detail: how many split); Erosion widens the cracks in places and rounds their lips. Mask: the crack (by depth); Height: plates with curled-up edges; Rim: the curl; Cell: plate id. Cracks thinner than a pixel fade out.",
			"props": [{"id": "levels", "type": "number", "label": "Levels", "default": 3}, {"id": "seed", "type": "number", "label": "Seed", "default": 1}],
			"ports": {
				"inputs": [_inp("Vector", "Vector", "uv"), _inp("Scale", "Scale", 4), _inp("Width", "Width", 0.03), _inp("Warp", "Warp", 0.35), _inp("Erosion", "Erosion", 0.5), _inp("Detail", "Detail", 0.6)],
				"outputs": [_fo("Mask", "Mask"), _fo("Height", "Height"), _fo("Rim", "Rim"), _fo("Cell", "Cell")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use("cracknet")
				var p := c.tmp("p")
				var r := c.tmp("cn")
				c.line("vec2 %s = (%s).xy;" % [p, c.inp("Vector", "vec3")])
				var lod := ("length(fwidth(%s))" % p) if c.stage == "fragment" else "0.0"
				var levels := maxf(1, minf(3, _round_or(c.prop("levels"), 3)))
				c.line("vec3 %s = bp_cracknet(%s, %s, %s, %s, %s, %s, %s, %s, %s);" % [r, p, c.inp("Scale", "float"), c.inp("Width", "float"), c.inp("Warp", "float"),
					c.inp("Erosion", "float"), c.inp("Detail", "float"), _js(levels), BpGlsl.f(_round_or(c.prop("seed"), 0)), lod])
				return {"Mask": r + ".x", "Height": "clamp(0.8 - 0.8 * %s.x + 0.2 * %s.z, 0.0, 1.0)" % [r, r], "Rim": r + ".z", "Cell": r + ".y"},
		},

		# ------------------------------------------------------------------ Mesh
		{
			"type": "mat.mesh", "category": "input", "title": "Mesh",
			"keywords": ["uv", "object", "position", "normal", "vertex", "triplanar", "projection", "geometry"],
			"description": "The mesh under the material: its own UVs (also when Material Output → Projection maps the material in planes: decals, a texture painted for this mesh), the object-space position (m) and normal of the geometry as the prints and Displacement left it.",
			"ports": {"inputs": [], "outputs": [_vo("UV", "UV"), _vo("Position", "Position"), _vo("Normal", "Normal")]},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				if c.stage == "fragment":
					return {"UV": "vec3(vUV, 0.0)", "Position": "vPos", "Normal": "normalize(vNormal)"}
				return {"UV": "vec3(aUV, 0.0)", "Position": "aPos", "Normal": "normalize(aNormal)"},
		},

		# ------------------------------------------------------------------ Deformation
		{
			"type": "def.map", "category": "deform", "title": "Deformation",
			"keywords": ["footprint", "track", "rut", "tyre", "dent", "imprint", "trail", "displacement"],
			"description": "Reads the deformation map (footprints, ruts: paint them on the ground in the preview; in a game it is a render target). Depth and Rim are in metres; Height = Rim − Depth feeds Material Output → Displacement. Fresh fades from 1 to 0 over Fresh Time seconds after a spot was pressed.",
			"props": [{"id": "freshTime", "type": "number", "label": "Fresh Time, s", "default": 20}],
			"ports": {
				"inputs": [_inp("Vector", "Vector", "uv"), _inp("Softness", "Softness", 1)],
				"outputs": [_fo("Height", "Height"), _fo("Depth", "Depth"), _fo("Rim", "Rim"), _fo("Compaction", "Compaction"), _fo("Fresh", "Fresh"), _vo("Normal", "Normal")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use_deform()
				var t := c.tmp("dm")
				var uv := c.tmp("uv")
				c.line("vec2 %s = (%s).xy;" % [uv, c.inp("Vector", "vec3")])
				c.line("vec4 %s = bp_deform(%s);" % [t, uv])
				var x := BpGlsl.num(c.prop("freshTime"))
				var tau := maxf(0.001, 20.0 if is_nan(x) or x == 0 else x)
				return {
					"Height": "(%s.g - %s.r)" % [t, t], "Depth": t + ".r", "Rim": t + ".g", "Compaction": t + ".a",
					"Fresh": "(%s.a > 0.001 ? exp(-max(uDeformInfo.w - %s.b, 0.0) / %s) : 0.0)" % [t, t, BpGlsl.f(tau)],
					"Normal": "bp_deform_normal(%s, 1.0, 1.0, %s)" % [uv, c.inp("Softness", "float")],
				},
		},
		{
			"type": "def.surface", "category": "deform", "title": "Deform Surface",
			"keywords": ["footprint", "track", "rut", "mud", "snow", "imprint", "compact"],
			"description": "Presses the deformation map into a surface: lowers the relief (Relief, m = what Height 1 means in metres, so states fill the prints: puddles in ruts, ice in footprints), adds the print normal on top of the surface normal, and compacts the pressed ground (darker, smoother, less porous). Seep slowly fills older prints with water.",
			"ports": {
				"inputs": [
					_sin("Surface", "Surface"), _inp("Vector", "Vector", "uv"), _inp("Relief", "Relief, m", 0.05), _inp("DepthScale", "Depth ×", 1),
					_inp("RimScale", "Rim ×", 1), _inp("Darken", "Compaction Darken", 0.25), _inp("Smooth", "Compaction Smooth", 0.6),
					_inp("Seep", "Seep", 0), _inp("Softness", "Softness", 1),
				],
				"outputs": [_so("Surface", "Surface"), _fo("Compaction", "Compaction"), _fo("Height", "Height")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use_deform()
				c.use("tsnormal")
				c.use("surface")
				var s := c.tmp("surf")
				var uv := c.tmp("uv")
				var d := c.tmp("dm")
				var dh := c.tmp("dh")
				var relief := c.tmp("relief")
				var comp := c.tmp("comp")
				var smooth := c.tmp("smooth")
				var depth := c.inp("DepthScale", "float")
				var rim := c.inp("RimScale", "float")
				c.line("Surface %s = %s;" % [s, c.inp("Surface", "surface")])
				c.line("vec2 %s = (%s).xy;" % [uv, c.inp("Vector", "vec3")])
				c.line("vec4 %s = bp_deform(%s);" % [d, uv])
				c.line("float %s = %s.g * %s - %s.r * %s;" % [dh, d, rim, d, depth])
				c.line("float %s = max(%s, 0.0001);" % [relief, c.inp("Relief", "float")])
				c.line("float %s = clamp(%s.a, 0.0, 1.0);" % [comp, d])
				c.line("float %s = %s * clamp(%s, 0.0, 1.0);" % [smooth, comp, c.inp("Smooth", "float")])
				c.line("%s.height += %s / %s;" % [s, dh, relief])
				c.line("%s.normal = bp_rnm(bp_deform_normal(%s, %s, %s, %s), normalize(mix(%s.normal, vec3(0.0, 0.0, 1.0), %s)));" % [s, uv, depth, rim, c.inp("Softness", "float"), s, smooth])
				c.line("%s.albedo *= 1.0 - clamp(%s, 0.0, 1.0) * %s;" % [s, c.inp("Darken", "float"), comp])
				c.line("%s.roughness = mix(%s.roughness, %s.roughness * 0.65, %s);" % [s, s, s, smooth])
				c.line("%s.porosity *= 1.0 - 0.5 * %s;" % [s, comp])
				c.line("float %s_r = clamp(%s.g * %s / (%s * 0.3), 0.0, 1.0);" % [dh, d, rim, relief])
				c.line("%s.albedo *= 1.0 + 0.12 * %s_r;" % [s, dh])
				c.line("%s.roughness = min(%s.roughness + 0.1 * %s_r, 1.0);" % [s, s, dh])
				c.line("%s.water = max(%s.water, clamp(%s.r * %s / (%s * 0.4), 0.0, 1.0) * (1.0 - exp(-max(uDeformInfo.w - %s.b, 0.0) * max(%s, 0.0) * 0.05)) * step(0.001, %s));" % [
					s, s, d, depth, relief, d, c.inp("Seep", "float"), comp])
				return {"Surface": s, "Compaction": comp, "Height": dh},
		},

		# ------------------------------------------------------------------ States
		{
			"type": "state.input", "category": "state", "title": "State Input",
			"keywords": ["state", "amount", "trend", "weather", "input"],
			"description": "Inside a state project: the surface the state is put on, its Amount 0..1 and Trend (> 0 while the amount rises, < 0 while it falls; Rising is the same as 0..1). Height, Porosity, Water, Cover and Up (how much the surface faces the sky) are read from the incoming surface.",
			"ports": {
				"inputs": [],
				"outputs": [
					_so("Surface", "Surface"), _fo("Amount", "Amount"), _fo("Trend", "Trend"), _fo("Rising", "Rising"), _fo("Height", "Height"),
					_fo("Porosity", "Porosity"), _fo("Water", "Water"), _fo("Cover", "Cover"), _fo("Up", "Up"),
				],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				if c.scope != "state":
					c.warn("state-outside")
					return {"Surface": "bp_surf_default()", "Amount": "0.0", "Trend": "0.0", "Rising": "1.0", "Height": "0.5", "Porosity": "0.5", "Water": "0.0", "Cover": "0.0", "Up": "1.0"}
				var up := "clamp(BP_NORMALW.y, 0.0, 1.0)"
				if c.stage == "fragment":
					c.use("tsframe")
					up = "clamp(normalize(uModelRot * bp_ts_to_obj(normalize(bp_s_in.normal), normalize(BP_NORMAL), BP_POS, BP_UV)).y, 0.0, 1.0)"
				return {
					"Surface": "bp_s_in", "Amount": "clamp(bp_amount, 0.0, 1.0)", "Trend": "bp_trend", "Rising": "smoothstep(-0.35, 0.35, bp_trend)",
					"Height": "bp_s_in.height", "Porosity": "bp_s_in.porosity", "Water": "bp_s_in.water", "Cover": "bp_s_in.cover", "Up": up,
				},
		},
		{
			"type": "state.front", "category": "state", "title": "Transition Front",
			"keywords": ["transition", "front", "spread", "mask", "progress", "grow", "wipe"],
			"description": "A moving edge instead of a uniform fade: as Amount goes 0 → 1, the spots with a low field value change first. While the amount rises Rising Field leads, while it falls Falling Field (e.g. wetting by drops, drying from the high points). Width is the softness of the edge. In a state project Amount and Trend default to the state’s own.",
			"ports": {
				"inputs": [_inp("Amount", "Amount", 0.5), _inp("Rise", "Rising Field", 0.5), _inp("Fall", "Falling Field", 0.5), _inp("Width", "Width", 0.1), _inp("Trend", "Trend", 1)],
				"outputs": [_fo("Mask", "Mask")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use("front")
				return {"Mask": "bp_front(%s, %s, %s, %s, %s)" % [_state_in(c, "Amount", "bp_amount"), c.inp("Rise", "float"), c.inp("Fall", "float"), c.inp("Width", "float"), _state_in(c, "Trend", "bp_trend")]},
		},
		{
			"type": "state.wet", "category": "state", "title": "Wet",
			"keywords": ["rain", "water", "puddle", "damp", "soaked"],
			"description": "Wetness darkens porous surfaces and glosses smooth ones; Puddles lay a mirror-like water film (flat normal, low roughness).",
			"ports": {
				"inputs": [_sin("Surface", "Surface"), _inp("Wetness", "Wetness", 1), _inp("Puddles", "Puddles", 0), _inp("Ripples", "Ripples", "0, 0, 1")],
				"outputs": [_so("Surface", "Surface")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use("stwet")
				var t := c.tmp("wet")
				var p := c.tmp("pud")
				c.line("float %s = clamp(%s, 0.0, 1.0);" % [p, c.inp("Puddles", "float")])
				c.line("Surface %s = bp_st_wet(%s, %s, %s);" % [t, c.inp("Surface", "surface"), c.inp("Wetness", "float"), p])
				if c.linked("Ripples"):
					c.use("tsnormal")
					c.line("%s.normal = normalize(mix(%s.normal, bp_rnm(%s.normal, %s), %s));" % [t, t, t, c.inp("Ripples", "vec3"), p])
				return {"Surface": t},
		},
		{
			"type": "state.puddle", "category": "state", "title": "Standing Water",
			"keywords": ["puddle", "pond", "water", "flood", "reflection", "mirror", "mud", "rain"],
			"description": "Deep standing water: everything below Level (in Height units) is under a flat water surface. Depth = (Level − Height) × Relief, m — use the same Relief as Deform Surface, so prints and ruts fill first. The surface mirrors the sky (Fresnel) with Ripples on it; the bottom shows through, dimmed by the silt (Murk colour) the deeper it is (Clarity, m). The shore around it soaks.",
			"ports": {
				"inputs": [
					_sin("Surface", "Surface"), _inp("Level", "Level", 0.3), _inp("Relief", "Relief, m", 0.06), _inp("Edge", "Shore", 0.03),
					_inp("Ripples", "Ripples", "0, 0, 1"), _inp("Murk", "Murk", "#2a1e14"), _inp("Clarity", "Clarity, m", 0.04),
				],
				"outputs": [_so("Surface", "Surface"), _fo("Mask", "Mask"), _fo("Depth", "Depth")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use("stpuddle")
				var t := c.tmp("pud")
				c.line("Surface %s = bp_st_puddle(%s, %s, %s, %s, %s, %s, %s);" % [t, c.inp("Surface", "surface"), _state_in(c, "Level", "bp_amount"), c.inp("Relief", "float"),
					c.inp("Edge", "float"), c.inp("Ripples", "vec3"), c.inp("Murk", "vec3"), c.inp("Clarity", "float")])
				return {"Surface": t, "Mask": t + ".water", "Depth": t + ".depth"},
		},
		{
			"type": "state.ice", "category": "state", "title": "Ice & Frost",
			"keywords": ["frozen", "freeze", "ice", "frost", "hoarfrost", "winter"],
			"description": "Freeze turns the surface water (puddles, wet prints) into glossy cracked ice and freezes the moisture in the pores; Frost crystallises hoarfrost on the rest: grain by grain first (Grain: a pattern of grains, 0..1 — connect Grains → Fac), a granular whitening that closes into a grey-white crust; Crystal Normal tilts the crystals so their facets glint.",
			"ports": {
				"inputs": [
					_sin("Surface", "Surface"), _inp("Freeze", "Freeze", 1), _inp("Frost", "Frost", 0.3), _inp("CrackNormal", "Crack Normal", "0, 0, 1"),
					_inp("Grain", "Grain", 1), _inp("CrystalNormal", "Crystal Normal", "0, 0, 1"),
				],
				"outputs": [_so("Surface", "Surface")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use("stice")
				return {"Surface": "bp_st_ice(%s, %s, %s, %s, %s, %s)" % [c.inp("Surface", "surface"), c.inp("Freeze", "float"), c.inp("Frost", "float"),
					c.inp("CrackNormal", "vec3"), c.inp("Grain", "float"), c.inp("CrystalNormal", "vec3")]},
		},
		{
			"type": "state.snow", "category": "state", "title": "Snow Cover",
			"keywords": ["snow", "winter", "cover", "accumulate"],
			"description": "Snow over the surface by Coverage, its colour by Thickness (0..1 of Depth; unconnected = Coverage): thin snow settles grain by grain (Grain, 0..1) and lets the ground show through, greyed; it whitens as it thickens, goes a little blue in the hollows; Dirt mixes the ground’s colour in; over wet ground thin snow is dark glossy slush. Depth raises the relief (so later prints and blends see the snow); thin snow drapes the ground, thick snow takes Snow Normal; Glint Normal tilts the crystals so they sparkle.",
			"ports": {
				"inputs": [
					_sin("Surface", "Surface"), _inp("Coverage", "Coverage", 1), _inp("Depth", "Depth", 0.3), _inp("SnowNormal", "Snow Normal", "0, 0, 1"),
					_inp("Thickness", "Thickness", -1), _inp("Grain", "Grain", 1), _inp("GlintNormal", "Glint Normal", "0, 0, 1"), _inp("Dirt", "Dirt", 0),
				],
				"outputs": [_so("Surface", "Surface")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use("stsnow")
				return {"Surface": "bp_st_snow(%s, %s, %s, %s, %s, %s, %s, %s)" % [c.inp("Surface", "surface"), c.inp("Coverage", "float"), c.inp("Depth", "float"),
					c.inp("SnowNormal", "vec3"), c.inp("Thickness", "float"), c.inp("Grain", "float"), c.inp("GlintNormal", "vec3"), c.inp("Dirt", "float")]},
		},
		{
			"type": "state.dry", "category": "state", "title": "Dry & Cracked",
			"keywords": ["dry", "drought", "dust", "crack", "crust", "sun"],
			"description": "Dryness makes the surface lighter, dustier and rougher and removes its water; Cracks (a mask) cut into the dried crust; Grain (0..1, 0.5 = none) speckles the crust with sand and silt.",
			"ports": {
				"inputs": [
					_sin("Surface", "Surface"), _inp("Dryness", "Dryness", 1), _inp("Cracks", "Cracks", 0), _inp("CrackNormal", "Crack Normal", "0, 0, 1"), _inp("Grain", "Grain", 0.5),
				],
				"outputs": [_so("Surface", "Surface")],
			},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				c.use("stdry")
				return {"Surface": "bp_st_dry(%s, %s, %s, %s, %s)" % [c.inp("Surface", "surface"), c.inp("Dryness", "float"), c.inp("Cracks", "float"), c.inp("CrackNormal", "vec3"), c.inp("Grain", "float")]},
		},
		{
			"type": "state.apply", "category": "state", "title": "Apply State",
			"keywords": ["state", "weather", "wet", "frozen", "snow", "dry", "layer"],
			"description": "Puts a state project (wet, frozen, snow, …) on the surface. Its amount comes from the state channel (the States panel in the preview, a uniform in the game) unless Amount is connected. Chain several: each sees what the previous left (ice forms from the water of Wet).",
			"props": [
				{"id": "state", "type": "string", "label": "State", "default": "", "options": state_options},
				{"id": "channel", "type": "string", "label": "Channel", "default": ""},
			],
			"ports": {"inputs": [_sin("Surface", "Surface"), _inp("Amount", "Amount", ""), _inp("Trend", "Trend", "")], "outputs": [_so("Surface", "Surface")]},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				var state_name := _str(c.prop("state"))
				var surf := c.inp("Surface", "surface")
				var fn := c.graph(state_name, "state")
				if fn == "":
					return {"Surface": surf}
				var ch_name := _str(c.prop("channel"))
				var ch := c.state_channel(ch_name if ch_name != "" else state_name)
				var amount: String = c.inp("Amount", "float") if c.linked("Amount") else ch["amount"]
				var trend: String = c.inp("Trend", "float") if c.linked("Trend") else ch["trend"]
				# канал (uniform) у нуля ничего не стоит: ветка одинакова для всех пикселей
				if not c.linked("Amount"):
					var t := c.tmp("st")
					c.line("Surface %s = %s;" % [t, surf])
					c.line("if (%s > 0.0) %s = %s(%s, %s, %s);" % [amount, t, fn, t, amount, trend])
					return {"Surface": t}
				return {"Surface": "%s(%s, %s, %s)" % [fn, surf, amount, trend]},
		},
		{
			"type": "state.channel", "category": "state", "title": "State Channel",
			"keywords": ["weather", "uniform", "parameter", "amount", "rain"],
			"description": "Reads a state channel (its slider in the States panel, a uniform in the game) to drive anything: rain ripples, colour, wind.",
			"props": [{"id": "channel", "type": "string", "label": "Channel", "default": "Rain", "options": state_options}],
			"ports": {"inputs": [], "outputs": [_fo("Amount", "Amount"), _fo("Trend", "Trend")]},
			"glsl": func(c: BpMaterialContext) -> Dictionary:
				var ch_name := _str(c.prop("channel"))
				var ch := c.state_channel(ch_name if ch_name != "" else "Rain")
				return {"Amount": ch["amount"], "Trend": ch["trend"]},
		},
		{
			"type": "out.state", "category": "output", "title": "State Output",
			"keywords": ["state", "result", "final"],
			"description": "The result of a state project: the surface after the state. Preview On names a material project to preview the state on (empty: a stock soil with stones); the state’s slider is in the States panel.",
			"props": [{"id": "preview", "type": "string", "label": "Preview On", "default": "", "options": shader_options}],
			"ports": {"inputs": [_sin("Surface", "Surface")], "outputs": []},
			"glsl": func(_c: BpGlslContext) -> Dictionary: return {},
		},
	]
