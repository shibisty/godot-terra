@tool
class_name BpMaterialContext
extends BpGlslContext
## Контекст обработчика узла в графах-материалах: всё из `BpGlslContext` плюс где узел компилируется (scope),
## другие проекты по имени, каналы состояний и карта деформации.
## Порт `GlslContext` из blueprintsjs (packages/material/src/types.ts, MIT).

## "main" - открытый граф, "material" - проект, на который ссылается «Шейдер», "state" - проект-состояние.
var scope: String


func _init(p_host: Object, p_node: Dictionary, p_def: Dictionary, p_ports: Dictionary, p_stage: String, p_target: String, p_scope: String) -> void:
	super(p_host, p_node, p_def, p_ports, p_stage, p_target)
	scope = p_scope


## Скомпилировать другой проект (kind: "material" | "state") в функцию GLSL; имя функции или "" (нет проекта,
## не тот вид, петля - предупреждение на узле).
func graph(graph_name: String, kind: String) -> String:
	return _host.ctx_graph(self, graph_name, kind)


## Uniform-ы канала состояния: `{ amount: "uState_…", trend: "uTrend_…" }`.
func state_channel(channel_name: String) -> Dictionary:
	return _host.ctx_state_channel(channel_name)


## Узел читает карту деформации (`uDeform`, `uDeformInfo`).
func use_deform() -> void:
	_host.ctx_use_deform()
