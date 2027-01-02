@tool
class_name TerraFloraRoles
extends RefCounted
## Какие состояния материала растения и камни понимают и чем каждое управляется. Роль узнаётся по имени канала
## (русский, украинский, английский). Погода — из TerraWeather (BpStateChannels.role): мокро, сухо, лёд, снег.
## Остальное — жизнь самого дерева или камня:
##   old — старая кора (возраст, ниже по стволу);      young — тонкие побеги, весенний лист;
##   dead — мёртвое, увядшее (жизненность);            autumn — осень (день года, у каждого листа свой срок);
##   oxide — окисная корка камня;                      chip — свежий скол;
##   moss — мох (сверху, у земли, с тени);             burnt — гарь.
## Порядок — это порядок наложения и номера в шейдере (flora_surface.gdshaderinc).

const ALL := [&"old", &"young", &"dead", &"autumn", &"oxide", &"chip", &"moss", &"burnt", &"wet", &"dry", &"ice", &"snow"]
const LIFE := [
	[&"dead", "\\b(dead|wither|dying)|мёртв|мертв|увяд|зів.?ял|засох|відмерл"],
	[&"burnt", "\\b(burn|char|scorch)|горел|гарь|обгор|сгор|горіл|згоріл"],
	[&"autumn", "\\b(autumn|fall)\\b|осен|осін"],
	[&"young", "\\b(young|spring|fresh leaf)|молод|весен|весн"],
	[&"old", "\\b(old|aged)\\b|стар"],
	[&"moss", "\\bmoss|мох|мош"],
	[&"chip", "\\bchip|скол"],
	[&"oxide", "\\b(oxid|rust)|окис|ржав|іржа"],
]
static var _re: Array = []


## Роль канала; "" — им ничто не управляет.
static func of(channel: String) -> StringName:
	if _re.is_empty():
		_re = LIFE.map(func(r: Array) -> RegEx: return RegEx.create_from_string(r[1]))
	var n := channel.to_lower()
	for i in LIFE.size():
		if (_re[i] as RegEx).search(n) != null:
			return LIFE[i][0]
	var w := BpStateChannels.role(channel)
	return w if w in ALL else &""
