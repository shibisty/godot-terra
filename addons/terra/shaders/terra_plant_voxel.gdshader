// VP2v (прототип): дальнее дерево вокселями (TerraPlantVoxels). Сетка — N четырёхугольников, вершина: (угол x,
// угол y, номер вокселя); воксель — из текстуры данных vox_data (6 текселей RGBA8): x, y, z, затенение | непрозрачность
// коры, листвы, цветов, плодов | нормаль (октаэдр), её длина, здоровье листа | яркость атласа, молодая и сухая кора,
// разброс по x, y | середина содержимого в клетке, разброс по z | толща вдоль осей / средняя (плотность — по
// направлению взгляда; в проходе теней — по направлению света). Прямоугольник лицом к камере (в проходе теней — к
// источнику света) там, где содержимое клетки, размером по его разбросу в плоскости экрана (ствол — узкий и высокий;
// меньше клетки — плотнее: покрытие то же): свет, тени, туман, TAA — обычные Godot. Рассеянный свет — смесь: доля
// нормалей в одну сторону (длина средней R) — по средней, остальные — как во все стороны (¼); кора — видимая сторона. Покрытие — случайным отбрасыванием по непрозрачности (хеш пикселя, вокселя и
// кадра: TAA усредняет), цвет — как у листвы (terra_plant_leaf.gdshader), коры, цветов и плодов по времени года
// (листопад, цветение, плоды — без пересборки). Ветер — только наклон ствола (terra_plant.gdshaderinc).
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, skip_vertex_transform;
// 24.11: время ветра/ряби - глобальная униформа (TerraTime), не TIME: шейдер с TIME заставляет редактор перерисовывать
// вид каждый кадр, даже когда всё стоит (замер стенда: 60 кадр/с в простое). TIME * x - как раньше (сек., сброс 3600).
global uniform float terra_time;
#include "res://addons/terra/shaders/terra_cloud_shadow.gdshaderinc"   // CL3: тени облаков
#include "res://addons/terra/shaders/terra_canopy.gdshaderinc"         // FL1 / FL2: свет под пологом

#include "res://addons/terra/shaders/terra_plant.gdshaderinc"

uniform sampler2D vox_data : filter_nearest, repeat_disable;
uniform int vox_count = 0;
uniform vec3 vox_origin = vec3(0.0);
uniform float vox_cell = 1.0;
// квадрат крупнее клетки (нет щелей между вокселями под углом); непрозрачность — по площади меньше (пропускание
// толщи — то же)
uniform float vox_grow = 1.25;
// VP10: то же в проходе теней (1 — квадрат в клетку; VP9 — как vox_grow)
uniform float vox_shadow_grow = 1.0;
// 14.11: тень вокселей — пятнами: в проходе теней воксель отбрасывает тень целиком или не отбрасывает вовсе (с той же
// вероятностью — его непрозрачностью; узор неподвижный, свой у дерева), а не каждый пиксель карты теней по отдельности.
// Пропускание кроны в среднем то же, но свет под пологом — пятна солнца и тень, как в лесу, а не ровная полутень
// (ground 14.11: земля под пологом — вся на 6 % света, без единого пятна). 0 — как было (по пикселям).
uniform float vox_shadow_clump = 1.0;
// узор отбрасывания меняется по кадрам (с TAA — гладко; без — неподвижный шум)
uniform bool vox_temporal = true;
// нормаль: разброс (длина средней < 1) — к камере (видимая часть трубки ствола или «шара» листвы смотрит на нас)
uniform float vox_view_spread = 1.0;
// пятно по содержимому клетки (середина и разброс); выкл. — квадрат во всю клетку в её середине
uniform bool vox_splat = true;
// VP10: круглое мягкое пятно (не квадрат): толща пятна — по профилю 1 − r²/2 (r — доля полуширины, в углах 0),
// средняя по квадрату — та же, что у ровного (пропускание вокселя в среднем то же); вблизи (клетка 4–6 пикс.) крона —
// мягкими пятнами, а не кубами. 0 — квадрат.
uniform float vox_round = 1.0;
// свет: доля модели «видимая сторона» против «облака» (light()), сила блика
uniform float vox_view_light = 0.5;
uniform float vox_spec = 1.0;
// множители классов (кора, листва, цветы, плоды) — проверки
uniform vec4 vox_class = vec4(1.0);
// листва (как terra_plant_leaf.gdshader)
uniform vec3 color_live : source_color = vec3(0.37, 0.5, 0.19);
uniform vec3 color_dry : source_color = vec3(0.77, 0.6, 0.18);
uniform vec3 color_dead : source_color = vec3(0.43, 0.36, 0.25);
uniform vec2 autumn = vec2(0.74, 0.82);
uniform vec3 color_autumn : source_color = vec3(0.78, 0.55, 0.16);
uniform vec3 color_spring : source_color = vec3(0.55, 0.7, 0.25);
uniform float translucency = 0.45;
uniform float sun_shade = 0.5;
uniform float under_light = 0.25;
uniform float top_gloss = 0.55;
uniform float tex_color = 0.0;
uniform vec3 leaf_tex_color : source_color = vec3(0.5);
// кора (как terra_plant_bark.gdshader, без рисунка: средний цвет текстуры)
uniform vec3 bark_color = vec3(0.3, 0.25, 0.2);      // линейный (bark_mean)
uniform vec3 bark_tint : source_color = vec3(1.0);
uniform vec3 bark_tint_top : source_color = vec3(1.0);
uniform float bark_top_from = 0.5;
uniform float bark_top_blend = 0.25;
uniform vec3 bark_tint_base : source_color = vec3(1.0);
uniform float bark_base_to = 0.06;
uniform vec3 young_color : source_color = vec3(0.42, 0.33, 0.26);
uniform vec3 twig_tint : source_color = vec3(1.0);
uniform vec3 dead_tint : source_color = vec3(0.6);
// цветы
uniform vec3 flower_color : source_color = vec3(0.9);
uniform vec4 flower_bloom = vec4(0.3, 0.34, 0.37, 0.4);
uniform float flower_spread = 0.02;
uniform vec3 color_faded : source_color = vec3(0.55, 0.45, 0.3);
// плоды
uniform vec4 fruit = vec4(-1.0, 0.0, 0.0, 0.0);
uniform float fruit_spread = 0.03;
uniform int fruit_type = 1;
uniform vec3 color_unripe : source_color = vec3(0.5, 0.65, 0.2);
uniform vec3 color_ripe : source_color = vec3(0.75, 0.15, 0.1);
uniform vec3 fruit_tex_color : source_color = vec3(0.6);

varying flat vec3 v_alb;
varying flat vec3 v_bl;
varying flat vec3 v_nrm;
varying flat float v_alpha;
varying flat float v_seed;
varying flat float v_shadow;   // 14.11: проход теней (тень пятнами)
varying flat float v_ao;
varying flat float v_rough;
varying flat vec3 v_nhat;
varying flat vec2 v_rw;   // длина средней нормали, доля коры (сплошное: видимая сторона)
varying vec2 v_cr;        // VP10: место в квадрате пятна (−1…1)
// 26.11: собственная тень кроны — место вокселя в кроне (вид): направление от середины кроны, длина — доля радиуса
varying flat vec3 v_cs;

vec3 vox_oct(vec2 e) {
	vec3 n = vec3(e, 1.0 - abs(e.x) - abs(e.y));
	float t = max(-n.z, 0.0);
	n.x += n.x >= 0.0 ? -t : t;
	n.y += n.y >= 0.0 ? -t : t;
	return normalize(n);
}

// непрозрачность класса → толща (площадь в тени / грань)
float vox_tau(float a) {
	return -log(1.0 - min(a, 0.996));
}

// листопадные: доля листвы на месте (площадь карточки — квадрат «распускания»), весна, осень — средние по трём листьям
// со своими сроками (у каждого листа свой срок, как в шейдере листвы)
vec3 vox_leaf_state(float h) {
	if (evergreen) {
		return vec3(1.0, 0.0, 0.0);
	}
	vec3 r = vec3(0.0);
	for (int i = 0; i < 3; i++) {
		float hh = fract(h + float(i) / 3.0);
		float out_k = smoothstep(leaf_out.x + hh * 0.02, leaf_out.y + hh * 0.03, season);
		float fall_t = mix(leaf_fall.x, leaf_fall.y, hh);
		float on = out_k * (1.0 - smoothstep(fall_t, fall_t + 0.01, season));
		float a0 = mix(autumn.x, autumn.y, hh * 0.8);
		r += vec3(on * on, 1.0 - smoothstep(leaf_out.y, leaf_out.y + 0.06, season), smoothstep(a0, a0 + 0.03, season));
	}
	return r / 3.0;
}

uint vox_hash(uint x) {
	x ^= x >> 16u;
	x *= 0x7feb352du;
	x ^= x >> 15u;
	x *= 0x846ca68bu;
	x ^= x >> 16u;
	return x;
}

void vertex() {
	int id = int(VERTEX.z + 0.5);
	vec2 cr = VERTEX.xy * 2.0 - 1.0;
	v_cr = cr;
	v_shadow = IN_SHADOW_PASS ? vox_shadow_clump : 0.0;
	v_alpha = 0.0;
	v_alb = vec3(0.0);
	v_bl = vec3(0.0);
	v_nrm = vec3(0.0, 0.0, 1.0);
	v_seed = 0.0;
	v_ao = 1.0;
	v_rough = 0.7;
	v_nhat = vec3(0.0, 0.0, 1.0);
	v_rw = vec2(0.0);
	if (id >= vox_count) {
		// лишние четырёхугольники общей сетки — схлопнуть в точку (не растеризуются)
		VERTEX = vec3(0.0, 0.0, 1.0);
		NORMAL = vec3(0.0, 0.0, 1.0);
	} else {
		ivec2 b = ivec2((id % 256) * 6, id / 256);
		mat3 mv = mat3(MODELVIEW_MATRIX);
		vec4 t0 = texelFetch(vox_data, b, 0);
		vec4 t1 = texelFetch(vox_data, b + ivec2(1, 0), 0);
		vec4 t2 = texelFetch(vox_data, b + ivec2(2, 0), 0);
		vec4 t3 = texelFetch(vox_data, b + ivec2(3, 0), 0);
		vec4 t4 = texelFetch(vox_data, b + ivec2(4, 0), 0);
		vec4 t5 = texelFetch(vox_data, b + ivec2(5, 0), 0);
		vec3 g = floor(t0.xyz * 255.0 + 0.5);
		vec3 c = vox_origin + (g + 0.5) * vox_cell;
		// пятно: середина содержимого; размер на экране — ±√3 СКО по осям растения, спроецированных на экран
		// (равномерно заполненная клетка — квадрат в клетку), не больше проекции клетки
		vec3 sg = vec3(t3.z, t3.w, t4.w) * 0.5 * vox_cell;
		vec2 cube = 0.5 * vox_cell * vec2(abs(mv[0].x) + abs(mv[1].x) + abs(mv[2].x), abs(mv[0].y) + abs(mv[1].y) + abs(mv[2].y));
		float sc = length(MODEL_MATRIX[0].xyz);
		vec2 hxy = vec2(0.5 * vox_cell * sc);
		if (vox_splat) {
			c += (t4.xyz - 0.5) * vox_cell;
			vec2 sv = sqrt(vec2(dot(sg * sg, vec3(mv[0].x * mv[0].x, mv[1].x * mv[1].x, mv[2].x * mv[2].x)),
				dot(sg * sg, vec3(mv[0].y * mv[0].y, mv[1].y * mv[1].y, mv[2].y * mv[2].y))));
			hxy = clamp(1.732 * sv, 0.08 * cube, cube);
		}
		float h = plant_hash(g * 1.37 + vec3(0.71));
		// время года: листва, цветы, плоды
		vec3 ls = vox_leaf_state(h);
		float j = (h - 0.5) * 2.0 * flower_spread;
		float fk = plant_window(flower_bloom, j);
		float fade = smoothstep(flower_bloom.z, flower_bloom.w, season - j);
		float fs = 1.0;
		float ripe = 1.0;
		if (fruit.x >= 0.0) {
			float s = season - (fract(h * 7.3) - 0.5) * 2.0 * fruit_spread;
			fs = s < fruit.x ? 0.0 : mix(0.15, 1.0, smoothstep(fruit.x, fruit.y, s));
			ripe = smoothstep(fruit.y - 0.04, fruit.z, s);
			float drop_t = mix(fruit.z, fruit.w, fract(h * 3.1));
			fs *= fruit_type == 6 ? 1.0 - smoothstep(drop_t, drop_t + 0.025, s) : 1.0 - step(drop_t, s);
		}
		// плотность по направлению взгляда (оси растения): толща вдоль осей, между ними — по квадратам косинусов
		vec3 vm = PROJECTION_MATRIX[3][3] != 0.0 ? vec3(0.0, 0.0, 1.0) : -normalize((MODELVIEW_MATRIX * vec4(c, 1.0)).xyz);
		vm = normalize(transpose(mv) * vm);
		float kv = dot(t5.xyz * 3.0, vm * vm);
		vec4 a1 = t1 * vox_class;
		float tw = min(1.0, a1.x * kv);
		float tl = vox_tau(a1.y) * ls.x * kv;
		float tf = vox_tau(a1.z) * fk * kv;
		float tr = 0.0;
		// пятно меньше клетки (доля f площади квадрата в клетку) — плотнее: листва — толща / f, кора и плоды (сплошные) —
		// доля / f; но не меньше нужного для покрытия
		float a_sol = 1.0 - (1.0 - tw) * (1.0 - min(1.0, a1.w * fs * fs * kv));
		float t_soft = tl + tf;
		float f = 4.0 * hxy.x * hxy.y / (vox_cell * vox_cell * sc * sc);
		float a_cell = 1.0 - (1.0 - a_sol) * exp(-t_soft);
		if (f < a_cell) {
			hxy *= sqrt(a_cell / max(f, 1e-4));
			f = a_cell;
		}
		// VP10: в проходе теней квадрат — в клетку (без запаса vox_grow: заливка карт теней ×0.64), непрозрачность — та же
		// по пропусканию (щели между вокселями под углом в тени не видны: тень размыта фильтром)
		float vgrow = IN_SHADOW_PASS ? vox_shadow_grow : vox_grow;
		float g2 = vgrow * vgrow;
		float a_in = 1.0 - (1.0 - min(1.0, a_sol / f)) * exp(-t_soft / f);
		v_alpha = 1.0 - pow(1.0 - a_in, 1.0 / g2);
		// VP9 (замер VP8 на ПК: воксели ~4 мс на 1 млн треугольников): в проходе теней цвет и свет не нужны — только
		// место, размер и покрытие (вершинная работа × каскады)
		if (!IN_SHADOW_PASS) {
		tw = -log(1.0 - min(tw, 0.996));
		tr = vox_tau(min(1.0, a1.w * kv)) * fs * fs;
		float tau = tw + tl + tf + tr;
		float ao = t0.w;
		v_ao = ao;
		// листва — как terra_plant_leaf.gdshader (средние по клетке: здоровье, яркость атласа, затенение)
		float health = t2.w;
		vec3 base = mix(color_dead, color_dry, smoothstep(0.0, 0.45, health));
		base = mix(base, color_live, smoothstep(0.45, 0.9, health));
		base = mix(base, color_spring * mix(0.6, 1.0, health), ls.y * 0.6);
		base = mix(base, mix(color_autumn, color_dry, 0.18) * mix(0.7, 1.0, health), ls.z);
		// (у сеток — ещё тон / насыщенность / яркость каждого листа v_tone: в среднем по клетке — ноль)
		base *= mix(vec3(1.0), mix(vec3(0.84, 0.9, 0.93), vec3(1.14, 1.12, 0.9), smoothstep(0.3, 1.0, ao)), sun_shade);
		vec3 leaf = base * t3.x / 0.35;
		leaf = mix(leaf, leaf_tex_color * base / max(color_live, vec3(0.05)), tex_color);
		// половина видимых листьев — изнанкой (светлее, серее)
		vec3 gry = vec3(dot(leaf, vec3(0.3, 0.55, 0.15)));
		leaf = mix(leaf, mix(leaf, mix(gry, leaf, 0.75) * 1.25, under_light), 0.5);
		// кора: средний цвет текстуры × оттенки по высоте, молодая, сухая
		float hy = c.y / max(0.5, plant_height);
		float yb = floor(t3.y * 255.0 + 0.5);
		float young = mod(yb, 16.0) / 15.0;
		float drya = floor(yb / 16.0) / 15.0;
		vec3 bt = bark_tint * mix(vec3(1.0), bark_tint_top, smoothstep(bark_top_from - 0.4 * max(bark_top_blend, 0.01), bark_top_from + 0.6 * max(bark_top_blend, 0.01), hy));
		bt *= mix(bark_tint_base, vec3(1.0), smoothstep(bark_base_to * 0.3, bark_base_to, hy));
		vec3 wood = bark_color * bt;
		wood *= mix(vec3(1.0), twig_tint, smoothstep(0.2, 0.8, young));
		wood = mix(wood, young_color, young);
		wood = mix(wood, wood * dead_tint * 1.3, drya);
		vec3 flw = mix(flower_color, color_faded * 0.8, fade * 0.8);
		vec3 frc = mix(color_unripe, color_ripe, ripe);
		if (fruit_type == 5) {
			frc = fruit_tex_color * mix(color_unripe, vec3(1.0), ripe);
		} else if (fruit_type == 4) {
			frc *= 0.875;
		}
		float it = tau > 1e-5 ? 1.0 / tau : 0.0;
		v_alb = (tw * wood + tl * leaf + tf * flw + tr * frc) * it;
		v_bl = (tl * leaf * vec3(1.15, 1.2, 0.6) * translucency * mix(0.4, 1.0, ao) + tf * flw * 0.6) * it;
		v_rough = mix(0.85, 0.62 - 0.1 * top_gloss, (tl + tf) * it);
		v_rw = vec2(t2.z, (tw + tr) * it);
		// 26.11: собственная тень кроны (сила — terra_leaf_tone.w): у дальних деревьев не было тёмной стороны — каждый
		// воксель получал не меньше четверти солнца, кроны сливались (замер по кадрам KCD2: светлое к тёмному 10–13,
		// у нашего дальнего леса 3.6). Середина кроны — 0.6 высоты растения (допущение), радиус — 0.45 высоты.
		vec3 coff = c - vec3(0.0, 0.6 * plant_height, 0.0);
		v_cs = normalize((MODELVIEW_MATRIX * vec4(coff, 0.0)).xyz + vec3(0.0, 0.0, 1e-5))
			* clamp(length(coff) / max(0.45 * plant_height, 0.1), 0.0, 1.0);
		}
		// ветер — наклон ствола (ветви вдали не видны)
		c = plant_move_free(c, vec4(0.0), vec2(0.0), vec4(0.0), terra_time * time_scale);
		vec3 cv = (MODELVIEW_MATRIX * vec4(c, 1.0)).xyz;
		VERTEX = cv + vec3(cr * hxy * vgrow, 0.0);
		// нормаль: средняя; разброс — к камере
		vec3 n = vox_oct(t2.xy * 2.0 - 1.0);
		float R = t2.z;
		vec3 nv = normalize((MODELVIEW_MATRIX * vec4(n, 0.0)).xyz);
		vec3 V = PROJECTION_MATRIX[3][3] != 0.0 ? vec3(0.0, 0.0, 1.0) : normalize(-cv);
		v_nrm = normalize(R * nv + ((1.0 - R) * vox_view_spread + 0.02) * V);
		NORMAL = v_nrm;
		v_nhat = nv;
		// VP9: узор покрытия — по месту дерева (не по номеру экземпляра: порядок в группе меняют генерация и отбор Hi-Z
		// каждый кадр — узор мерцал бы)
		v_seed = float(id) + float(uint(abs(MODEL_MATRIX[3].x * 3.7 + MODEL_MATRIX[3].z * 6.1)) % 251u) * 65536.0;
	}
}

void fragment() {
	// покрытие: пиксель закрыт с вероятностью непрозрачности (свой узор у каждого вокселя — перекрытия складываются
	// как 1 − Π(1 − a))
	uvec2 px = uvec2(FRAGCOORD.xy);
	uint fr = vox_temporal ? uint(terra_time * 60.0) : 0u;
	uint s = vox_hash(px.x + vox_hash(px.y + vox_hash(uint(v_seed) + vox_hash(fr))));
	if (v_shadow > 0.5) {
		s = vox_hash(uint(v_seed) * 2654435769u + 40503u);
	}
	float a = v_alpha;
	if (vox_round > 0.0) {
		// толща −ln(1 − a) × 1.5 · (1 − r²/2): среднее профиля по квадрату — 2/3, × 1.5 — та же толща в среднем
		float w = max(0.0, 1.0 - 0.5 * dot(v_cr, v_cr));
		float tau = -log(1.0 - min(a, 0.996));
		a = mix(a, 1.0 - exp(-1.5 * w * tau), vox_round);
	}
	if (float(s >> 8u) * (1.0 / 16777216.0) >= a) {
		discard;
	}
	ALBEDO = v_alb;
	ALBEDO *= terra_cloud_albedo_view(VERTEX, NORMAL, INV_VIEW_MATRIX) * terra_leaf_tone.rgb;   // CL3: тени облаков; 25.11: тон листвы
	NORMAL = v_nrm;
	ROUGHNESS = v_rough;
	SPECULAR = 0.4;
	AO = mix(0.35, 1.0, v_ao);
	AO_LIGHT_AFFECT = 0.6;
	BACKLIGHT = v_bl;
	// FL1 / FL2: под пологом — рассеянный × видимость неба, солнце сквозь кроны дальше карт теней
	{
		vec3 cl = terra_canopy_light(VERTEX, NORMAL, INV_VIEW_MATRIX, MODEL_MATRIX[3].y, CAMERA_POSITION_WORLD, AO, AO_LIGHT_AFFECT, 0.6);
		ALBEDO *= cl.x;
		AO = cl.y;
		AO_LIGHT_AFFECT = cl.z;
	}
}

void light() {
	// рассеянный: смесь моделей — «облако»: доля R нормалей по средней, остальные во все стороны (среднее max(0, n·l)
	// по сфере — ¼); «видимая сторона»: нормаль к камере по разбросу (хвоинки, побеги, кора — цилиндры: видна их
	// сторона к нам); vox_view_light — доля второй (кора и плоды — всегда она). Просвет — как у Godot.
	float d_soft = v_rw.x * max(dot(v_nhat, LIGHT), 0.0) + (1.0 - v_rw.x) * 0.25;
	float d_view = max(dot(NORMAL, LIGHT), 0.0);
	float d = mix(mix(d_soft, d_view, vox_view_light), d_view, v_rw.y);
	// 26.11: собственная тень кроны: сторона от света и глубина — темнее (v_cs · LIGHT: −1 — дальний от света край)
	float crown_sh = mix(1.0, smoothstep(-0.55, 0.35, dot(v_cs, LIGHT)), terra_leaf_tone.w);
	DIFFUSE_LIGHT += ATTENUATION * LIGHT_COLOR / PI * (vec3(d) + BACKLIGHT * (1.0 - d)) * crown_sh;
	// блик (листья с глянцем): нормированный Блинн — Фонг по шероховатости, Шлик с F0 = 0.16 · 0.4²
	vec3 hv = normalize(VIEW + LIGHT);
	float sh = 2.0 / max(0.02, pow(ROUGHNESS, 4.0)) - 2.0;
	float fr = 0.0256 + (1.0 - 0.0256) * pow(1.0 - max(dot(hv, VIEW), 0.0), 5.0);
	SPECULAR_LIGHT += ATTENUATION * LIGHT_COLOR * fr * (sh + 8.0) / (8.0 * PI) * pow(max(dot(NORMAL, hv), 0.0), sh) * d_view * vox_spec * crown_sh;
}