@tool
class_name TerraWaterFeatures
extends RefCounted
## Возможности своей сборки Godot (Mariner, engine_plan.md) - статический помощник вместо автозагрузки EngineFeatures.
## Сборку узнаём по тегу OS.has_feature("mariner") (старые - по Engine.get_version_info().build == "mariner"). На ней
## шейдеры воды включают возможности патчей через #define MARINER_ENGINE (shaders/engine_features.gdshaderinc):
## E1 - PREVIOUS_FRAME в вершинном шейдере и motion_vectors_transparent; E4 - opaque_late (#define MARINER_OPAQUE_LATE,
## только Forward+); E6 - асинхронный compute (async_compute_begin/_end, флаги *_ASYNC_COMPUTE_BIT).
## На стоковом Godot всё выключено, файл include пустой - шейдеры как есть. ensure() зовёт TerraOcean до загрузки
## шейдеров воды (один раз за запуск).

const INCLUDE := "res://addons/terra_water/shaders/engine_features.gdshaderinc"

static var mariner := false
## E4: вода одним вариантом в позднем непрозрачном проходе
static var opaque_late := false
## E6: в движке есть API асинхронного compute
static var async_compute := false
## E6: флаги ресурсов асинхронной очереди (0 на стоковом Godot)
static var tex_async_bit := 0
static var buf_async_bit := 0
static var _done := false
## include держится в памяти: иначе он освобождается и шейдеры при загрузке читают его с диска без #define
static var _inc: ShaderInclude


static func ensure() -> void:
	if _done:
		return
	_done = true
	mariner = OS.has_feature("mariner") or str(Engine.get_version_info().get("build", "")) == "mariner"
	async_compute = ClassDB.class_has_method("RenderingDevice", "async_compute_begin")
	if async_compute:
		tex_async_bit = ClassDB.class_get_integer_constant("RenderingDevice", "TEXTURE_USAGE_ASYNC_COMPUTE_BIT")
		buf_async_bit = ClassDB.class_get_integer_constant("RenderingDevice", "BUFFER_CREATION_ASYNC_COMPUTE_BIT")
	if mariner:
		opaque_late = ClassDB.class_has_method("RenderSceneBuffersRD", "has_opaque_late_textures") \
				and RenderingServer.get_current_rendering_method() == "forward_plus"
		_inc = load(INCLUDE) as ShaderInclude
		if _inc:
			_inc.code = "#define MARINER_ENGINE\n" + ("#define MARINER_OPAQUE_LATE\n" if opaque_late else "")


## E6: работа в async_compute_begin()/_end() уходит на вторую очередь GPU (своя сборка, GPU с compute-очередью).
static func async_compute_active() -> bool:
	ensure()
	if not async_compute:
		return false
	var rd := RenderingServer.get_rendering_device()
	return rd != null and bool(rd.call("async_compute_is_active"))
