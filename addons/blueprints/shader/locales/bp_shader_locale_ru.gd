@tool
class_name BpShaderLocaleRu
extends RefCounted
## Тексты семейства «шейдер» (ru): свои узлы, проблемы компилятора. Из blueprintsjs
## packages/shader/src/locales/ru.ts (MIT); файл создан скриптом. Общие узлы - `BpGlslLocaleRu`.

const DICT := {
	"desc.fx.splash": "Капля падает на мокрую поверхность и разбивается в корону с зубцами, разбрасывая капли и оставляя круги; трассировка лучей. На вход — Луч камеры и Направление света; Центр — точка удара (поверхность на его высоте). Повторяется каждые «Цикл» секунд.",
	"desc.out.material": "Результат. Привязка вершин X / Y округляет вершины до сетки в пространстве отсечения (PS1: 160 × 120; 0 — выкл.). Аффинные UV = 1 интерполирует UV линейно по экрану, как PS1 (текстуры «плывут» и гнутся на крупных полигонах).",
	"diag.shader.bad-color": "Не удалось прочитать цвет «%s»",
	"diag.shader.bad-literal": "Не удалось прочитать «%s» на входе «%s»",
	"diag.shader.bad-pin": "Нельзя использовать «%s»: пишите имя:float, имя:vec3 или имя:color (уникальное, не ключевое слово GLSL)",
	"diag.shader.bad-stop": "Не удалось прочитать точку «%s»",
	"diag.shader.bump-vertex": "Рельеф (bump) работает только во фрагментной стадии",
	"diag.shader.compile-error": "%s: %s",
	"diag.shader.cycle": "В графе есть цикл: связь пропущена",
	"diag.shader.many-outputs": "Несколько нод «Вывод материала»: используется первая",
	"diag.shader.no-glsl": "У ноды «%s» нет GLSL",
	"diag.shader.no-output": "Добавьте ноду «Вывод материала»",
	"diag.shader.node-warning": "Предупреждение ноды",
	"diag.shader.normalmap-vertex": "Нормал-мап работает только во фрагментной стадии",
	"diag.shader.ramp-stops": "Шкале нужны минимум две точки, например «0:#000, 1:#fff»",
	"diag.shader.unknown-helper": "Неизвестный GLSL-хелпер «%s»",
	"diag.shader.unknown-node": "Неизвестный тип ноды «%s»",
	"graph.shader": "Шейдер",
	"label.Center": "Центр",
	"label.Crown Height": "Высота короны",
	"label.Cycle (s)": "Цикл (с)",
	"label.Droplets": "Капель",
	"label.Ground Color": "Цвет поверхности",
	"label.Ripples": "Круги на воде",
	"label.Sky Color": "Цвет фона",
	"label.Spikes": "Зубцов",
	"label.Surface Detail": "Рябь поверхности",
	"label.Water Tint": "Оттенок воды",
	"node.fx.splash": "Всплеск воды",
	"ui.shaderBadge": "Шейдер",
	"ui.shaderDisabled": "Отключён (выходы читаются как 0)",
}
