// Рост, ветер и время года дерева — общее для коры, листвы, цветов и плодов (перенесено из старой Terra,
// terra_plant.gdshaderinc). Всё — в осях растения: корень — 0, y — вверх. Атрибуты (генератор TerraFlora.plant_generate):
//   COLOR: r — уровень побега / 3, g — фаза главной ветви, b — кора: сухая ветвь (2 — гриб) / лист: здоровье,
//          a — затенение
//   UV2:   x — доля вдоль побега (лист: 0 у черешка, 1 у кончика), y — жёсткость 0…1
//   CUSTOM0: xyz — основание главной ветви (опора качания), w — её длина (ствол и корни — 0; у корней x — землистость)
//   CUSTOM1: xyz — основание своего побега / место крепления листа, цветка, плода; w — время появления 0…1 (рост)
// Ветер — вращениями с сохранением длины (ствол — вокруг корня, главная ветвь — вокруг своей опоры): ничто не
// растягивается и не отрывается. Листья, цветы и плоды следуют за местом крепления и трепещут вокруг него.

uniform float flora_time = 0.0;                        // с; TIME нельзя: редактор перерисовывал бы вид всегда
uniform vec4 flora_wind = vec4(1.0, 0.0, 0.05, 0.4);   // куда дует (мир xz), сила 0…1 (1 — буря), порывы
uniform float season = 0.55;                           // время года 0…1 (0 — 1 января)
uniform float grow = 1.0;                              // 0 — росток, 1 — как построено
uniform float plant_height = 10.0;
uniform float wind_trunk = 0.4;                        // податливость породы: ствол, ветви, листья
uniform float wind_branch = 0.6;
uniform float wind_leaf = 0.6;
uniform float wind_resp = 1.0;                         // отклик этого дерева: парусность против толщины
uniform bool evergreen = true;
uniform vec2 leaf_out = vec2(0.28, 0.36);              // распускание и листопад — доли года
uniform vec2 leaf_fall = vec2(0.8, 0.9);
uniform int plant_lod = 0;
// Трава — пучок целиком: весной вырастает, осенью сохнет по листу, зимой остаётся сухая ветошь (или ничего), под
// снегом полегает. Пучков в MultiMesh много, сетка одна — своё у каждого от места в мире (herb_place).
uniform bool herb = false;
uniform vec2 autumn = vec2(0.74, 0.82);                // листья желтеют — доли года
uniform float winter_keep = 0.0;                       // высота зимней ветоши, доля
uniform bool herb_far = false;                         // последний уровень: к концу дальности пучки уходят в землю
uniform float flora_snow[6];                           // снег по высотным поясам (как terra_wx)
uniform vec2 flora_snow_at = vec2(600.0, 0.0);         // шаг поясов, м; высота начала координат

vec3 plant_rot(vec3 v, vec3 k, float a) {
	float c = cos(a);
	float s = sin(a);
	return v * c + cross(k, v) * s + k * dot(k, v) * (1.0 - c);
}

float plant_hash(vec3 p) {
	return fract(sin(dot(p, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
}

float herb_place(vec3 origin) {
	return fract(sin(dot(floor(origin.xz * 50.0), vec2(12.9898, 78.233))) * 43758.5453);
}

// Рост пучка: масштаб в осях растения (xyz) и доля новой зелени (w). dist — до камеры, end — конец дальности, м.
vec4 herb_grow(vec3 origin, float dist, float end) {
	float h = herb_place(origin);
	float j = (h - 0.5) * 0.02;
	float up = evergreen ? 1.0 : smoothstep(leaf_out.x, leaf_out.y + 0.05, season - j);
	float live = evergreen ? 1.0 : up * (1.0 - smoothstep(leaf_fall.x, max(leaf_fall.y, leaf_fall.x + 0.02), season - j + 0.01));
	float f = clamp((origin.y + flora_snow_at.y) / flora_snow_at.x, 0.0, 4.999);
	float snow = mix(flora_snow[int(f)], flora_snow[int(f) + 1], fract(f));
	vec3 k = mix(vec3(min(1.0, winter_keep * 2.5), winter_keep, min(1.0, winter_keep * 2.5)), vec3(1.0), live);
	k.y *= 1.0 - 0.55 * snow * (1.0 - 0.5 * h);
	if (herb_far && end > 0.0) {
		k *= 1.0 - smoothstep(0.45 + 0.4 * h, 0.6 + 0.4 * h, dist / end);
	}
	return vec4(k, up);
}

// Зерно части для смены уровней: у главной ветви и стебля травы — своё (phase — одно на всех уровнях), у ствола — середина.
float plant_part(float phase, bool limb, vec3 origin) {
	return limb ? fract(phase * 7.31 + (herb ? herb_place(origin) : 0.0)) : 0.5;
}

// Смена уровня у листа, цветка, плода: сжимается к своему месту v_root, а у травы — вместе со стеблем к его корню stem.
void plant_swap(inout vec3 v, inout vec3 v_root, vec3 stem, float phase, vec2 share, vec3 origin) {
	if (herb && dot(stem, stem) > 1e-10) {
		float k = lod_size(share, plant_part(phase, true, origin));
		v = stem + (v - stem) * k;
		v_root = stem + (v_root - stem) * k;
	} else {
		float h = plant_hash(v_root + vec3(12.7));
		v = v_root + (v - v_root) * lod_size(share, herb ? fract(h + herb_place(origin)) : h);
	}
}

// окно по времени года: 0 до a, рост a → b, 1 до c, спад c → d (j — сдвиг органа)
float plant_window(vec4 w, float j) {
	float s = season - j;
	return smoothstep(w.x, w.y, s) * (1.0 - smoothstep(w.z, max(w.z + 1e-3, w.w), s));
}

float plant_foliage() {
	return evergreen ? 1.0 : smoothstep(leaf_out.x, leaf_out.y, season) * (1.0 - smoothstep(leaf_fall.x, leaf_fall.y, season));
}

float plant_gust(float t) {
	return 1.0 + flora_wind.w * (0.6 * sin(t * 0.37) * sin(t * 0.13 + 1.3) + 0.4 * sin(t * 1.1 + 0.4));
}

float plant_scale() {
	return grow < 0.999 ? mix(0.08, 1.0, smoothstep(0.0, 0.85, grow)) : 1.0;
}

// точка p под ветром wd (в осях растения); col, uv2, c0 — атрибуты её побега
vec3 plant_move(vec3 p, vec3 wd, vec4 col, vec2 uv2, vec4 c0, float t) {
	float wind = flora_wind.z;
	if (wind <= 0.0) {
		return p;
	}
	float gs = plant_scale();
	float H = max(0.5, plant_height) * gs;
	vec3 piv = c0.xyz * gs;
	vec3 up = vec3(0.0, 1.0, 0.0);
	vec3 wside = vec3(-wd.z, 0.0, wd.x);
	float w = wind * plant_gust(t);
	float fol = mix(0.35, 1.0, plant_foliage());
	float ph = col.g * 6.2831;
	// главная ветвь: поворот вокруг опоры, кончик — сильнее (r²)
	if (c0.w > 0.0) {
		vec3 rel = p - piv;
		float L = length(rel);
		if (L > 1e-5) {
			float r = clamp(L / max(0.2 * gs, c0.w * gs), 0.0, 1.5);
			float ws = sin(t * (1.4 + col.g * 0.8) + ph);
			float k = w * wind_branch * fol * wind_resp * r * r * 0.11;
			// покачивание побегов: непрерывное поле (фаза — от места), веточки и их листья — вместе
			float sec = w * wind_leaf * fol * r * r * r * 0.035 * sin(t * 3.1 + dot(p / gs, vec3(0.9, 0.4, 0.7)) * 1.7 + ph);
			vec3 dir = up * (ws * 0.6) + wd * (0.55 + 0.45 * ws) + wside * (sec * 4.0);
			p = piv + normalize(rel + dir * (k * L) + up * (sec * L)) * L;
		}
	}
	// ствол: наклон по ветру — поворот вокруг корня, угол растёт с высотой
	float h = clamp(p.y / H, 0.0, 1.3);
	float A = w * wind_trunk * fol * wind_resp * 0.17 * (0.75 + 0.25 * sin(t * 0.9 + 0.7));
	float As = w * wind_trunk * fol * wind_resp * 0.015 * sin(t * 1.3 + 1.7);
	float ah = pow(h, 1.5);
	p = plant_rot(p, normalize(cross(up, wd)), A * ah);
	return plant_rot(p, normalize(cross(up, wside)), As * ah);
}

// ветер мира — в осях растения
vec3 plant_wind_dir(mat4 model) {
	vec3 d = vec3(flora_wind.x, 0.0, flora_wind.y) * mat3(model);      // транспонированная: поворот обратно
	d.y = 0.0;
	return length(d) > 1e-5 ? normalize(d) : vec3(1.0, 0.0, 0.0);
}

// рост: побег вырастает из своего основания по своему времени, всё растение — из ростка
void plant_grow(inout vec3 v, vec4 c1) {
	if (grow < 0.999) {
		float e = smoothstep(c1.w, c1.w + 0.12, grow);
		v = (c1.xyz + (v - c1.xyz) * e) * plant_scale();
	}
}

// Время ветра у пучка: порыв бежит по лугу волной, у каждого — свой сдвиг качания.
float herb_time(float t, vec3 origin) {
	return t - dot(origin.xz, flora_wind.xy) * 0.22 + herb_place(origin) * 1.5;
}

// кора: каждая вершина — своим смещением; нормаль — по смещению соседней точки (вблизи)
void plant_deform(inout vec3 v, inout vec3 n, vec3 wd, vec4 col, vec2 uv2, vec4 c0, vec4 c1, float t, bool cheap) {
	plant_grow(v, c1);
	vec3 a = plant_move(v, wd, col, uv2, c0, t);
	if (!cheap) {
		n = normalize(plant_move(v + n * 0.05, wd, col, uv2, c0, t) - a);
	}
	v = a;
}

// лист, цветок, плод: целиком следует за местом крепления (c1) и трепещет поворотом вокруг него
void plant_deform_rigid(inout vec3 v, inout vec3 n, vec3 wd, float flutter, vec4 col, vec2 uv2, vec4 c0, vec4 c1, float t, bool cheap) {
	plant_grow(v, c1);
	vec3 base = c1.xyz * plant_scale();
	vec3 rel = v - base;
	float wind = flora_wind.z;
	if (wind > 0.0 && flutter > 0.0) {
		float fl = plant_hash(c1.xyz);
		float w = wind * plant_gust(t);
		float ang = w * wind_leaf * flutter * (0.25 + 0.45 * w) * sin(t * (5.0 + fl * 5.0) + fl * 6.2831);
		vec3 ax = normalize(vec3(fl - 0.5, 0.25, fract(fl * 7.13) - 0.5));
		rel = plant_rot(rel, ax, ang);
		n = plant_rot(n, ax, ang);
	}
	vec3 mb = plant_move(base, wd, col, uv2, c0, t);
	float L = length(rel);
	if (!cheap && L > 1e-5) {
		// поворот побега в месте крепления — лист наклоняется вместе с ним
		vec3 rel2 = normalize(plant_move(base + rel, wd, col, uv2, c0, t) - mb) * L;
		vec3 ax2 = cross(rel / L, rel2 / L);
		float s = length(ax2);
		if (s > 1e-5) {
			n = plant_rot(n, ax2 / s, asin(clamp(s, -1.0, 1.0)));
		}
		rel = rel2;
	}
	v = mb + rel;
}
