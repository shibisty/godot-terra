class_name TerraGpuKernel
extends RefCounted
## V2: общий помощник расчётов на видеокарте (локальный RenderingDevice): шейдер-проходы с push-константами над
## набором буферов хранения (binding = номер буфера, set 0). Используют TerraGpuStreamPower и TerraGpuDunes.

var rd: RenderingDevice
var _shader: RID
var _pipe: RID
var _set: RID
var bufs: Array[RID] = []


static func available() -> bool:
	return RenderingServer.get_rendering_device() != null


## buffers — содержимое буферов (PackedByteArray); binding = индекс.
func _init(shader_path: String, buffers: Array) -> void:
	rd = RenderingServer.create_local_rendering_device()
	if rd == null:
		return
	var sf: RDShaderFile = load(shader_path)
	_shader = rd.shader_create_from_spirv(sf.get_spirv())
	_pipe = rd.compute_pipeline_create(_shader)
	var uniforms: Array[RDUniform] = []
	for i in buffers.size():
		var bytes: PackedByteArray = buffers[i]
		var rid := rd.storage_buffer_create(bytes.size(), bytes)
		bufs.append(rid)
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.binding = i
		u.add_id(rid)
		uniforms.append(u)
	_set = rd.uniform_set_create(uniforms, _shader, 0)


func ok() -> bool:
	return rd != null and _set.is_valid()


## Список проходов: [[push_bytes, gx, gy], …] — одна отправка, барьер между проходами, ожидание конца.
func run(passes: Array) -> void:
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, _pipe)
	rd.compute_list_bind_uniform_set(cl, _set, 0)
	for p in passes:
		var pc: PackedByteArray = p[0]
		rd.compute_list_set_push_constant(cl, pc, pc.size())
		rd.compute_list_dispatch(cl, p[1], p[2], 1)
		rd.compute_list_add_barrier(cl)
	rd.compute_list_end()
	rd.submit()
	rd.sync()


func read(i: int) -> PackedByteArray:
	return rd.buffer_get_data(bufs[i])


func write(i: int, data: PackedByteArray) -> void:
	rd.buffer_update(bufs[i], 0, data.size(), data)


func free_gpu() -> void:
	if rd == null:
		return
	for r in bufs:
		if r.is_valid():
			rd.free_rid(r)
	bufs.clear()
	if _shader.is_valid():
		rd.free_rid(_shader)
	rd.free()
	rd = null
