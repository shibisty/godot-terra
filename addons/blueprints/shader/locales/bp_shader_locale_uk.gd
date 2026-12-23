@tool
class_name BpShaderLocaleUk
extends RefCounted
## Тексты семейства «шейдер» (uk): свои узлы, проблемы компилятора. Из blueprintsjs
## packages/shader/src/locales/uk.ts (MIT); файл создан скриптом. Общие узлы - `BpGlslLocaleUk`.

const DICT := {
	"desc.fx.splash": "Крапля падає на мокру поверхню і розбивається на корону із зубцями, розкидаючи краплі та залишаючи кола; трасування променів. На вхід — Промінь камери і Напрямок світла; Центр — точка удару (поверхня на його висоті). Повторюється кожні «Цикл» секунд.",
	"desc.out.material": "Результат. Прив’язка вершин X / Y округлює вершини до сітки в просторі відсікання (PS1: 160 × 120; 0 — вимк.). Афінні UV = 1 інтерполює UV лінійно по екрану, як PS1 (текстури «пливуть» і гнуться на великих полігонах).",
	"diag.shader.bad-color": "Не вдалося прочитати колір «%s»",
	"diag.shader.bad-literal": "Не вдалося прочитати «%s» на вході «%s»",
	"diag.shader.bad-pin": "Не можна використати «%s»: пишіть ім'я:float, ім'я:vec3 або ім'я:color (унікальне, не ключове слово GLSL)",
	"diag.shader.bad-stop": "Не вдалося прочитати точку «%s»",
	"diag.shader.bump-vertex": "Рельєф (bump) працює лише у фрагментній стадії",
	"diag.shader.compile-error": "%s: %s",
	"diag.shader.cycle": "У графі є цикл: зв'язок пропущено",
	"diag.shader.many-outputs": "Кілька нод «Вивід матеріалу»: використовується перша",
	"diag.shader.no-glsl": "Нода «%s» не має GLSL",
	"diag.shader.no-output": "Додайте ноду «Вивід матеріалу»",
	"diag.shader.node-warning": "Попередження ноди",
	"diag.shader.normalmap-vertex": "Нормал-мап працює лише у фрагментній стадії",
	"diag.shader.ramp-stops": "Шкалі потрібні щонайменше дві точки, наприклад «0:#000, 1:#fff»",
	"diag.shader.unknown-helper": "Невідомий GLSL-хелпер «%s»",
	"diag.shader.unknown-node": "Невідомий тип ноди «%s»",
	"graph.shader": "Шейдер",
	"label.Center": "Центр",
	"label.Crown Height": "Висота корони",
	"label.Cycle (s)": "Цикл (с)",
	"label.Droplets": "Крапель",
	"label.Ground Color": "Колір поверхні",
	"label.Ripples": "Кола на воді",
	"label.Sky Color": "Колір тла",
	"label.Spikes": "Зубців",
	"label.Surface Detail": "Брижі поверхні",
	"label.Water Tint": "Відтінок води",
	"node.fx.splash": "Сплеск води",
	"ui.shaderBadge": "Шейдер",
	"ui.shaderDisabled": "Вимкнено (виходи читаються як 0)",
}
