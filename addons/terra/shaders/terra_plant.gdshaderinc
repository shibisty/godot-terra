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

vec3 plant_rot(vec3 v, vec3 k, float a) {
	float c = cos(a);
	float s = sin(a);
	return v * c + cross(k, v) * s + k * dot(k, v) * (1.0 - c);
}

float plant_hash(vec3 p) {
	return fract(sin(dot(p, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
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
		float ang = w * wind_leaf * flutter * (0.25 + 0.45 * w) * sin(t * (5.0 + fl * 5.0) + fl * 6.2831);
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
