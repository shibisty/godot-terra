// FL: общее для коры, листвы, цветов и плодов — рост, ветер, приминание, слом, давление (в осях растения: корень — 0,
// y — вверх). Атрибуты (генератор terracore plant_generate):
//   COLOR: r — уровень побега / 3, g — фаза главной ветви, b — кора: сухая ветвь (2 — гриб) / лист: здоровье,
//          a — затенение
//   UV2:   x — доля вдоль побега (лист: 0 у черешка, 1 у кончика; корень: длина свободно висящей части, м),
//          y — жёсткость 0..1
//   CUSTOM0: xyz — основание главной ветви (опора качания), w — её длина (ствол и корни — 0; у корней x — землистость)
//   CUSTOM1: xyz — основание своего побега / место крепления листа, цветка, плода; w — время появления 0..1 (рост)
// Ветер — вращениями с сохранением длины (ствол — вокруг корня, главная ветвь — вокруг своей опоры) и непрерывным
// полем покачивания побегов: ничто не растягивается и не отрывается. Листья, цветы и плоды держатся за место
// крепления: двигаются вместе с ним и трепещут поворотом вокруг него.
// Instance-параметры упакованы в vec4 (у шейдера не больше 16 instance uniform): TerraPlant задаёт их по именам
// своих свойств (TerraPlant.set_instance_state).

#include "res://addons/terra/shaders/terra_snow.gdshaderinc"

uniform float plant_height = 10.0;
// x — рост (0 — росток, 1 — как запечено; побеги появляются по своему времени), y — время года 0..1 (0 — 1 января),
// z — сила давления тел (push_k)
instance uniform vec4 plant_state : instance_index(0) = vec4(1.0, 0.55, 0.0, 0.0);
// xy — направление ветра (мир xz), z — сила 0..1 (0.5 — сильный, 1 — буря), w — порывы
instance uniform vec4 plant_wind : instance_index(1) = vec4(1.0, 0.0, 0.25, 0.4);
// xy — куда приминание, z — угол дугой от корня, рад (снег, машина, ветровал у молодых)
instance uniform vec4 plant_bend : instance_index(2) = vec4(1.0, 0.0, 0.0, 0.0);
// xy — куда падает, z — высота слома, м (< 0 — нет), w — угол, рад
instance uniform vec4 plant_break : instance_index(3) = vec4(0.0, 1.0, -1.0, 0.0);
// давление тел рядом: xyz — центр в осях растения, w — радиус, м (0 — нет); ветви и листья выдавливаются на его
// поверхность (тонкое — полностью, толстое — меньше)
instance uniform vec4 push0 : instance_index(4) = vec4(0.0);
instance uniform vec4 push1 : instance_index(5) = vec4(0.0);
instance uniform vec4 push2 : instance_index(6) = vec4(0.0);
instance uniform vec4 push3 : instance_index(7) = vec4(0.0);
#define grow plant_state.x
#define season plant_state.y
#define push_k plant_state.z
#define wind_dir plant_wind.xy
#define wind plant_wind.z
#define gust plant_wind.w
#define bend_dir plant_bend.xy
#define bend plant_bend.z
#define break_dir plant_break.xy
#define break_h plant_break.z
#define break_angle plant_break.w
// податливость породы (пресет wind): ствол, ветви, листья
uniform float wind_trunk = 0.4;
uniform float wind_branch = 0.6;
uniform float wind_leaf = 0.6;
// отклик этого дерева (генератор: парусность листвы против жёсткости ствола — толщины и высоты): голое и толстое
// гнётся меньше, тонкое с густой кроной — больше
uniform float wind_resp = 1.0;
// корни: обнажённые висячие качаются (меньше ветвей)
uniform float wind_root = 0.25;
uniform float time_scale = 1.0;
// листопадные: распускание (начало, полный лист), листопад (с, по) — доли года; от листвы зависит и парусность
uniform bool evergreen = true;
uniform vec2 leaf_out = vec2(0.28, 0.36);
uniform vec2 leaf_fall = vec2(0.8, 0.9);
// VP10: LOD сетки (TerraPlantLab.materials). Дальние LOD (≥ 1) и проход теней — ветер дешевле: кора — без пересчёта
// нормали по ветру, лист, цветок, плод — следуют за местом крепления (качание и трепет) без поворота побега в месте
// крепления (вершинный проход — вдвое меньше вызовов plant_move_free; на LOD ≥ 1 поворот листа не виден). Травы — −1:
// лента качается только поворотом от корня (место крепления — у земли), дешёвый путь оставил бы её неподвижной.
uniform int plant_lod = 0;
global uniform vec4 terra_lod_cam;      // 27.11: камера последнего размещения леса (мир), w — полоса смены LOD
global uniform float terra_lod_dbg;     // 27.11: отладка плавной смены LOD (1 — растения в полосе цветом)

vec3 plant_rot(vec3 v, vec3 k, float a) {
	float c = cos(a);
	float s = sin(a);
	return v * c + cross(k, v) * s + k * dot(k, v) * (1.0 - c);
}

float plant_hash(vec3 p) {
	return fract(sin(dot(p, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
}

// 27.11: плавная смена LOD деревьев леса (terra_flora_gen.glsl). У порога дерево рисуют оба представления, и каждое
// гасит свою часть. Размещение считается не каждый кадр (камера ушла на 2 м или повернулась), поэтому доля считается
// здесь, каждый кадр: ширина экземпляра (оси x, z матрицы длиннее оси y в r раз) несёт u — высоту дерева на экране к
// порогу на момент размещения (1.01–1.49: порог LOD 0 ↔ 1; 1.52–2: LOD 1 ↔ 2; u = 1.6^(2e − 1)); с тех пор камера
// сдвинулась — u × (дальность тогда / дальность сейчас), камера размещения — terra_lod_cam.xyz, полоса — .w.
// t = smoothstep по полосе (1 — подробнее порога). Элемент (лист, ветвь) с хешем hsh выше доли стягивается в опору
// pivot; solid (ствол) — целиком: рисует подробное представление, пока t > 0. Затем ширина возвращается (xz / r).
// Звать после ветра. lodv — уровень сетки (0, 1; < 0 — травы: у них ширина экземпляра своя). Возвращает долю (вне
// полосы 1; порог LOD 1 ↔ 2 — доля + 2: для отладки terra_lod_dbg).
float plant_lod_near(float d) {
	return 1.0 + 2.0 * (1.0 - smoothstep(8.0, 30.0, d));
}

float plant_lod_t(mat4 mm, vec3 cam, float e) {
	float u = pow(1.6, 2.0 * e - 1.0);
	vec3 bp = mm[3].xyz;
	u *= max(distance(bp, terra_lod_cam.xyz), 0.1) / max(distance(bp, cam), 0.1);
	// множитель «вблизи подробнее» (terra_flora_gen.glsl) — по горизонтальной дальности: тогда и сейчас
	u *= plant_lod_near(distance(bp.xz, cam.xz)) / plant_lod_near(distance(bp.xz, terra_lod_cam.xz));
	float b = max(terra_lod_cam.w, 0.01);
	return smoothstep(1.0 / (1.0 + b), 1.0 + b, u);
}

float plant_lod_blend(mat4 mm, vec3 cam, int lodv, vec3 pivot, float hsh, bool solid, inout vec3 v) {
	if (lodv < 0) {
		return 1.0;
	}
	float r = length(mm[0].xyz) / max(length(mm[1].xyz), 1e-6);
	if (r < 1.004 || r > 2.02) {
		return 1.0;
	}
	bool b2 = r > 1.505;
	float t = plant_lod_t(mm, cam, clamp((b2 ? r - 1.52 : r - 1.01) / 0.48, 0.0, 1.0));
	// порог 0 ↔ 1: LOD 0 — доля t, LOD 1 — 1 − t; порог 1 ↔ 2: сетка / карточки LOD 1 — доля t (импостер — 1 − t)
	float keep = (b2 || lodv == 0) ? t : 1.0 - t;
	bool drop = hsh > keep;
	if (solid) {
		drop = b2 ? false : (lodv == 0 ? t <= 0.0 : t > 0.0);
	}
	if (drop) {
		v = pivot;
	}
	v.xz /= r;
	return b2 ? keep + 2.0 : keep;
}

// отладка: цвет по доле в полосе смены LOD (LOD 0 ↔ 1: красный — почти нет, жёлтый — почти весь; LOD 1 ↔ 2: синий —
// почти нет, голубой — почти весь)
vec3 plant_lod_dbg_color(float k) {
	return k >= 2.0 ? mix(vec3(0.0, 0.0, 1.0), vec3(0.0, 1.0, 1.0), k - 2.0) : mix(vec3(1.0, 0.0, 0.0), vec3(1.0, 1.0, 0.0), k);
}

// то же для импостера (LOD 2): r — во сколько раз оси x, z экземпляра длиннее оси y, доля покрытия (1 − t)
float plant_lod_keep2(mat4 mm, vec3 cam, out float r) {
	r = length(mm[0].xyz) / max(length(mm[1].xyz), 1e-6);
	if (r < 1.505 || r > 2.02) {
		r = 1.0;
		return 1.0;
	}
	return 1.0 - plant_lod_t(mm, cam, clamp((r - 1.52) / 0.48, 0.0, 1.0));
}

// окно по времени года: 0 до a, рост a → b, 1 до c, спад c → d, 0 после (j — сдвиг экземпляра / органа)
float plant_window(vec4 w, float j) {
	float s = season - j;
	return smoothstep(w.x, w.y, s) * (1.0 - smoothstep(w.z, max(w.z + 1e-3, w.w), s));
}

// доля листвы сейчас (время года) — 1 у вечнозелёных
float plant_foliage() {
	if (evergreen) {
		return 1.0;
	}
	return smoothstep(leaf_out.x, leaf_out.y, season) * (1.0 - smoothstep(leaf_fall.x, leaf_fall.y, season));
}

float plant_gust(float t) {
	return 1.0 + gust * (0.6 * sin(t * 0.37) * sin(t * 0.13 + 1.3) + 0.4 * sin(t * 1.1 + 0.4));
}

// масштаб всего растения при росте (росток → как запечено)
// 12.11: актор (игрок) — капсула в мире: xyz — ступни, w — радиус (0 — нет); terra_actor_k: x — сила, y — рост.
// Травы и мелкое (до ~1.6 м) примиаются от него вниз и наружу, кусты — раздвигаются вбок; деревья — нет (стволы —
// коллизия). Работает и в MultiMesh травы GPU (instance uniform push* там общие на группу).
// 26.11: трепет листьев при низкой частоте кадров (TerraTime): период трепета 0.6–1.25 с; когда на период приходится
// меньше ~4 кадров, лист между кадрами поворачивается скачком — блики и тень на нём мерцают. Множитель гасит трепет
// (качание ветвей и ствола медленнее — остаётся). 1 — как было.
global uniform float terra_flutter_k;
global uniform vec4 terra_actor;
global uniform vec4 terra_actor_k;
// 13.11: след (примятая трава за игроком, stand_player.gd): кольцевая карта мира 256×256 клеток по terra_trample_p.y м —
// время примятия (с, 0 — нет), направление шага (рад), номер плитки (карта повторяется через 256 клеток — чужая плитка не
// считается); terra_trample_p: x — время сейчас, с; y — клетка, м; z — время выпрямления, с (0 — следа нет).
global uniform sampler2D terra_trample : filter_nearest, repeat_enable;
global uniform vec4 terra_trample_p;

// 14.11: мокрость растений под дождём (погода → TerraTerrain.wetness → x; y — сила блеска, 1 по умолчанию). Плёнка
// воды: пористое темнеет, поверхность глаже и блестит (отражения неба и SSR); сторона к небу мокрее. Материал решает,
// как показать (porous: лист 0.15, хвоя 0.2, кора 0.55).
global uniform vec4 terra_wet;
float plant_wet_amount(vec3 n_world) {
	float w = clamp(terra_wet.x, 0.0, 1.0);
	return w * mix(0.55, 1.0, clamp(n_world.y * 0.5 + 0.5, 0.0, 1.0));
}
void plant_wet(float w, float porous, inout vec3 c, inout float rough, inout float spec) {
	if (w <= 0.001) {
		return;
	}
	c *= mix(1.0, 1.0 - 0.6 * porous - 0.12, w);
	rough = mix(rough, mix(0.08, 0.35, porous), w * terra_wet.y);
	spec = mix(spec, 0.5, w * terra_wet.y);
}

// 13.11: огонь (поджог СКМ, stand_tree_fire.gd): a — очаг (xyz, оси растения, м), w — фронт, м (0 — огня нет). Метров
// за фронтом (> 0 — горит / сгорело): вверх огонь идёт быстрее (вертикаль — вдвое короче).
float plant_burn_d(vec3 p, vec4 a) {
	if (a.w <= 0.0) {
		return -1.0e9;
	}
	return a.w - length((p - a.xyz) * vec3(1.0, 0.55, 1.0));
}

vec3 plant_fire_col(float k) {
	return mix(vec3(1.0, 0.22, 0.02), vec3(1.0, 0.72, 0.28), clamp(k, 0.0, 1.0));
}

float plant_vnoise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(mix(plant_hash(i), plant_hash(i + vec3(1, 0, 0)), f.x), mix(plant_hash(i + vec3(0, 1, 0)), plant_hash(i + vec3(1, 1, 0)), f.x), f.y);
	float b = mix(mix(plant_hash(i + vec3(0, 0, 1)), plant_hash(i + vec3(1, 0, 1)), f.x), mix(plant_hash(i + vec3(0, 1, 1)), plant_hash(i + vec3(1, 1, 1)), f.x), f.y);
	return mix(a, b, f.z);
}

// 13.11: упавший кусок (излом ЛКМ) у земли: плоскость gp (мир: нормаль xyz, смещение w; нормаль 0 — нет), press: x — сжатие
// (пружина: > 0 — прижата к земле, < 0 — отскок), y — полоса над землёй, м. Точка v поворачивается вокруг опоры pivot
// (основание побега, место крепления листа) с сохранением длины: в полосе — ниже по сжатию, под землёй — на землю.
vec3 plant_ground_press(vec3 v, vec3 pivot, mat4 model, vec4 gp, vec4 press) {
	if (gp.y <= 0.0) {
		return v;
	}
	vec3 n = gp.xyz;
	vec3 wp = (model * vec4(v, 1.0)).xyz;
	float h = dot(n, wp) - gp.w;
	float band = max(press.y, 0.05);
	if (h > band) {
		return v;
	}
	float hn = h > 0.0 ? h * (1.0 - press.x * (1.0 - h / band)) : 0.0;
	hn = max(hn, 0.015 + 0.03 * fract(pivot.x * 37.1 + pivot.z * 11.3));
	if (abs(hn - h) < 1e-4) {
		return v;
	}
	vec3 wq = (model * vec4(pivot, 1.0)).xyz;
	vec3 r = wp - wq;
	float L = length(r);
	float rn = hn - (dot(n, wq) - gp.w);
	vec3 rt = r - n * dot(r, n);
	float lt = length(rt);
	if (abs(rn) < L && lt > 1e-4) {
		wp = wq + rt / lt * sqrt(L * L - rn * rn) + n * rn;     // поворот вокруг опоры — длина та же
	} else {
		wp += n * (hn - h);
	}
	return (inverse(model) * vec4(wp, 1.0)).xyz;
}

// точка v (оси растения, уже с ветром) — от актора; model — MODEL_MATRIX (с преобразованием экземпляра)
// 13.11: след — трава, по которой прошли, лежит по шагу и медленно поднимается (низкие растения; кусты — нет)
vec3 plant_trample(vec3 v, mat4 model) {
	if (terra_trample_p.z <= 0.0) {
		return v;
	}
	vec3 root = model[3].xyz;
	float H = max(0.05, plant_height) * length(model[1].xyz);
	if (H > 1.6) {
		return v;
	}
	vec2 g = floor(root.xz / terra_trample_p.y);
	vec2 tile = floor(g / 256.0);
	vec4 s = texelFetch(terra_trample, ivec2(g - tile * 256.0), 0);
	if (s.x <= 0.0 || abs(s.z - (tile.x + tile.y * 4096.0)) > 0.5) {
		return v;
	}
	float age = terra_trample_p.x - s.x;
	float k = 1.0 - smoothstep(terra_trample_p.z * 0.2, terra_trample_p.z, age);
	if (k <= 0.0 || age < 0.0) {
		return v;
	}
	k *= 1.0 - smoothstep(0.9, 1.6, H);
	vec3 wv = (model * vec4(v, 1.0)).xyz;
	float hy = wv.y - root.y;
	float hk = clamp(hy / H, 0.0, 1.0);
	vec2 dir = vec2(cos(s.y), sin(s.y));
	float j = plant_hash(root * 3.1) - 0.5;          // у каждого стебля — свой разброс направления
	dir = mat2(vec2(cos(j), sin(j)), vec2(-sin(j), cos(j))) * dir;
	// стебель ложится по шагу: поворот вокруг корня (длина та же), выше — больше (изгиб), почти до земли
	float a = k * 1.35 * pow(hk, 0.6);
	vec3 ax = normalize(vec3(dir.y, 0.0, -dir.x));
	vec3 r = wv - root;
	r = r * cos(a) + cross(ax, r) * sin(a) + ax * dot(ax, r) * (1.0 - cos(a));
	wv = root + r;
	wv.y = max(wv.y, root.y + 0.02 * hk);
	return (inverse(model) * vec4(wv, 1.0)).xyz;
}

vec3 plant_actor_push(vec3 v, mat4 model) {
	v = plant_trample(v, model);
	if (terra_actor.w <= 0.0) {
		return v;
	}
	vec3 root = model[3].xyz;
	float sc = length(model[1].xyz);
	float H = max(0.05, plant_height) * sc;
	if (H > 3.5) {
		return v;
	}
	vec2 rd = root.xz - terra_actor.xz;
	float R = terra_actor.w;
	if (dot(rd, rd) > (R + H) * (R + H) || root.y > terra_actor.y + terra_actor_k.y || root.y < terra_actor.y - 1.5) {
		return v;
	}
	vec3 wv = (model * vec4(v, 1.0)).xyz;
	vec2 d = wv.xz - terra_actor.xz;
	float L = length(d);
	if (L > R * 1.6) {
		return v;
	}
	vec2 dir = L > 1e-3 ? d / L : normalize(rd + vec2(1e-3, 0.0));
	float hk = clamp((wv.y - root.y) / H, 0.0, 1.0);
	float near = (1.0 - smoothstep(R * 0.55, R * 1.6, L)) * terra_actor_k.x;
	float low = 1.0 - smoothstep(0.6, 1.6, H);       // травы и мелкие — примяты; кусты — раздвинуты
	vec3 o = wv;
	// наружу: из-под капсулы — до её края, кончики сильнее
	o.xz += dir * max(R * 1.05 - L, 0.0) * near * mix(0.6, 1.0, hk) * mix(1.0, 0.7, low);
	// вниз: травы ложатся (высота над корнем ×0.25 под капсулой)
	float hy = o.y - root.y;
	o.y = root.y + hy * mix(1.0, 0.25, near * low * hk);
	return (inverse(model) * vec4(o, 1.0)).xyz;
}

float plant_scale() {
	return grow < 0.999 ? mix(0.08, 1.0, smoothstep(0.0, 0.85, grow)) : 1.0;
}

// выдавить точку из тел рядом: внутри — на поверхность, рядом — мягкий край; flex — податливость 0..1
vec3 plant_contacts(vec3 p, float flex) {
	if (push_k <= 0.0 || flex <= 0.0) {
		return p;
	}
	vec4 P[4] = vec4[4](push0, push1, push2, push3);
	for (int i = 0; i < 4; i++) {
		float R = P[i].w;
		if (R <= 0.0) {
			continue;
		}
		vec3 d = p - P[i].xyz;
		float L = length(d);
		if (L >= R * 1.35) {
			continue;
		}
		vec3 dir = L > 1e-4 ? d / L : vec3(0.0, 1.0, 0.0);
		float amt = max(R - L, 0.0) + 0.12 * R * (1.0 - smoothstep(R * 0.6, R * 1.35, L));
		p += dir * amt * push_k * flex;
	}
	return p;
}

// смещение точки p (покой) ветром, приминанием, сломом, давлением; col / uv2 / c0 — атрибуты побега этой точки;
// gs — масштаб роста (опоры и высоты — в том же масштабе, что и точка)
vec3 plant_move_free(vec3 p, vec4 col, vec2 uv2, vec4 c0, float t) {
	float gs = plant_scale();
	float H = max(0.5, plant_height) * gs;
	vec3 piv = c0.xyz * gs;
	float plen = c0.w * gs;
	bool is_root = c0.w == 0.0 && col.r > 0.01;
	if (wind > 0.0) {
		vec3 wd = normalize(vec3(wind_dir.x, 0.0, wind_dir.y));
		vec3 up = vec3(0.0, 1.0, 0.0);
		vec3 wside = vec3(-wd.z, 0.0, wd.x);
		float w = wind * plant_gust(t);
		float fol = mix(0.35, 1.0, plant_foliage());
		float ph = col.g * 6.2831;
		// корень в воздухе (обрыв): качается, чем длиннее свободная часть — тем сильнее
		if (is_root && uv2.x > 0.0) {
			float fr = min(uv2.x * gs, 4.0);
			p += (wd * (0.6 + 0.4 * sin(t * 1.3 + ph)) + wside * 0.3 * sin(t * 0.9 + ph)) * w * wind_root * wind_trunk * fr * fr * 0.02;
		}
		// главная ветвь: поворот вокруг опоры (длина сохраняется), кончик — сильнее (r²)
		if (c0.w > 0.0) {
			vec3 rel = p - piv;
			float L = length(rel);
			if (L > 1e-5) {
				float r = clamp(L / max(0.2 * gs, plen), 0.0, 1.5);
				float ws = sin(t * (1.4 + col.g * 0.8) + ph);
				float k = w * wind_branch * fol * wind_resp * r * r * 0.11;
				// покачивание побегов: непрерывное поле (фаза — от места), веточки и их листья — вместе
				float sec = w * wind_leaf * fol * r * r * r * 0.035 * sin(t * 3.1 + dot(p / gs, vec3(0.9, 0.4, 0.7)) * 1.7 + ph);
				vec3 dir = up * (ws * 0.6) + wd * (0.55 + 0.45 * ws) + wside * (sec * 4.0);
				vec3 rel2 = rel + dir * (k * L) + up * (sec * L);
				p = piv + normalize(rel2) * L;
			}
		}
		// ствол: наклон по ветру — поворот вокруг корня, угол растёт с высотой
		float h = clamp(p.y / H, 0.0, 1.3);
		float A = w * wind_trunk * fol * wind_resp * 0.17 * (0.75 + 0.25 * sin(t * 0.9 + 0.7));
		float As = w * wind_trunk * fol * wind_resp * 0.015 * sin(t * 1.3 + 1.7);
		float ah = pow(h, 1.5);
		p = plant_rot(p, normalize(cross(up, wd)), A * ah);
		p = plant_rot(p, normalize(cross(up, wside)), As * ah);
	}
	// приминание дугой: угол растёт с высотой
	if (bend > 0.0) {
		vec3 ax = normalize(vec3(-bend_dir.y, 0.0, bend_dir.x));
		p = plant_rot(p, ax, -bend * clamp(p.y / H, 0.0, 1.2));
	}
	// слом ствола: всё выше точки (ветви — по своей опоре) поворачивается вокруг излома
	if (break_h > 0.0 && break_angle > 0.0) {
		float bh = break_h * gs;
		float ref = col.r < 0.01 ? p.y : piv.y;
		if (ref > bh && !is_root) {
			vec3 ax = normalize(vec3(-break_dir.y, 0.0, break_dir.x));
			float k = col.r < 0.01 ? smoothstep(bh, bh + 0.25, p.y) : 1.0;
			vec3 hinge = vec3(0.0, bh, 0.0);
			p = hinge + plant_rot(p - hinge, ax, -break_angle * k);
		}
	}
	return p;
}

// то же + тела рядом: тонкое выдавливается полностью, ствол и корни почти нет
vec3 plant_move(vec3 p, vec4 col, vec2 uv2, vec4 c0, float t) {
	bool is_root = c0.w == 0.0 && col.r > 0.01;
	float flex = (1.0 - 0.92 * clamp(uv2.y, 0.0, 1.0)) * (is_root ? 0.25 : 1.0);
	return plant_contacts(plant_move_free(p, col, uv2, c0, t), flex);
}

// рост: побег вырастает из своего основания по своему времени (генератор: потомок появляется, когда родитель уже
// вырос), всё растение — из ростка
void plant_grow(inout vec3 v, vec4 c1) {
	if (grow < 0.999) {
		float e = smoothstep(c1.w, c1.w + 0.12, grow);
		v = c1.xyz + (v - c1.xyz) * e;
		v *= plant_scale();
	}
}

// кора: каждая вершина — своим смещением (поле непрерывное). Нормаль — по смещению соседней точки вдоль нормали.
void plant_deform_lod(inout vec3 v, inout vec3 n, vec4 col, vec2 uv2, vec4 c0, vec4 c1, float t, bool cheap) {
	plant_grow(v, c1);
	vec3 a = plant_move(v, col, uv2, c0, t);
	if (!cheap) {
		vec3 b = plant_move(v + n * 0.05, col, uv2, c0, t);
		n = normalize(b - a);
	}
	v = a;
}

void plant_deform(inout vec3 v, inout vec3 n, vec4 col, vec2 uv2, vec4 c0, vec4 c1, float t) {
	plant_deform_lod(v, n, col, uv2, c0, c1, t, false);
}

// лист, цветок, плод: целиком следует за местом крепления (c1), трепещет поворотом вокруг него (ось — tan, нулевой —
// своя у места крепления); тело рядом — выдавливает каждую вершину наружу (лист не проваливается)
void plant_deform_rigid_lod(inout vec3 v, inout vec3 n, vec3 tan, float flutter, vec4 col, vec2 uv2, vec4 c0, vec4 c1, float t, bool cheap) {
	plant_grow(v, c1);
	vec3 base = c1.xyz * plant_scale();
	vec3 rel = v - base;
	if (wind > 0.0 && flutter > 0.0) {
		float fl = plant_hash(c1.xyz);
		float w = wind * plant_gust(t);
		float ang = w * wind_leaf * flutter * terra_flutter_k * (0.25 + 0.45 * w) * sin(t * (5.0 + fl * 5.0) + fl * 6.2831);
		// ось трепета — своя у места крепления (у креста хвои и свечи — общая для обеих плоскостей)
		vec3 ax = length(tan) > 1e-3 ? normalize(tan) : normalize(vec3(fl - 0.5, 0.25, fract(fl * 7.13) - 0.5));
		rel = plant_rot(rel, ax, ang);
		n = plant_rot(n, ax, ang);
	}
	vec3 mb = plant_move_free(base, col, uv2, c0, t);
	if (cheap) {
		v = plant_contacts(mb + rel, 1.0);
		return;
	}
	// поворот побега в месте крепления (по соседней точке вдоль листа) — лист наклоняется вместе с ним
	vec3 mt = plant_move_free(base + rel, col, uv2, c0, t);
	vec3 rel2 = length(rel) > 1e-6 ? normalize(mt - mb) * length(rel) : rel;
	if (length(rel) > 1e-5) {
		vec3 ax2 = cross(normalize(rel), normalize(rel2));
		float s = length(ax2);
		if (s > 1e-5) {
			n = plant_rot(n, ax2 / s, asin(clamp(s, -1.0, 1.0)));
		}
	}
	v = plant_contacts(mb + rel2, 1.0);
}

void plant_deform_rigid(inout vec3 v, inout vec3 n, vec3 tan, float flutter, vec4 col, vec2 uv2, vec4 c0, vec4 c1, float t) {
	plant_deform_rigid_lod(v, n, tan, flutter, col, uv2, c0, c1, t, false);
}
