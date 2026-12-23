@tool
class_name BpLog
extends RefCounted
## Ошибки ядра блюпринтов. В blueprintsjs это исключения; здесь - сообщение и «пустой» результат.

## Текст последней ошибки (тесты читают его вместо перехвата исключения).
static var last_error := ""
## Писать ли ошибки в журнал движка.
static var report := true


static func fail(message: String) -> void:
	last_error = "[blueprint] " + message
	if report:
		push_error(last_error)
