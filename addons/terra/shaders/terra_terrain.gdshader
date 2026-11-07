// TS2: рельеф Terrain Studio — сетка CDLOD (TerraCDLOD, экземпляры MultiMesh), высоты — terra_height.gdshaderinc.
// Экземпляр: MODEL_MATRIX — угол узла (локальные м) и размер (масштаб x/z), INSTANCE_CUSTOM = (уровень данных,
// начало морфинга, конец морфинга, ячеек по стороне: G или G/2 — четверть родителя; лишние вершины сетки G
// совпадают и дают вырожденные треугольники). Вершины сетки G×G в [0,1]²; морфинг съезжает нечётные вершины на сетку
// уровня грубее (по расстоянию до камеры: по горизонтали и высоте камеры над землёй — как в TerraCDLOD).
// Нормаль пикселя — по высотам уровня, выбранного по размеру пикселя (не по LOD сетки: освещение не «дышит»).
// TS6: материал — типы поверхностей (TerraSurfaceLibrary, массивы текстур) по control map: 4 соседних слова
// (по 2 поверхности) → веса, «авто» (id 63) раскрывается правилами (трава / земля / скала / снег / песок у воды),
// 3 самые весомые поверхности смешиваются по высоте текстуры; на крутых склонах — вторая проекция (бипланар),
// вблизи — анти-тайлинг (два сдвинутых отсчёта, Quilez); пористость → влажность, лужи.
shader_type spatial;
render_mode world_vertex_coords, cull_back, diffuse_burley, specular_schlick_ggx;
#include "res://addons/terra/shaders/terra_cloud_shadow.gdshaderinc"   // CL3: тени облаков
#include "res://addons/terra/shaders/terra_canopy.gdshaderinc"         // FL1 / FL2: свет под пологом

#include "res://addons/terra/shaders/terra_height.gdshaderinc"
#include "res://addons/terra/shaders/terra_snow.gdshaderinc"

uniform float terra_grid = 32.0;           // ячеек на узел
uniform vec4 terra_cam = vec4(0.0);        // локальная позиция камеры xyz, w — высота камеры над землёй
// Кривизна планеты: радиус, м (0 — плоско). Сетка изгибается вокруг камеры: точка на расстоянии s по поверхности
// и высоте h → (R + h)·sin(s/R) по горизонтали, h·cos(s/R) − 2R·sin²(s/(2R)) по вертикали — дальнее уходит за
// горизонт и «вырастает» при приближении. Данные, коллизия, кисти — в плоских координатах (как во флайт-симах).
uniform float planet_radius = 6371000.0;
uniform float terra_spacing0 = 1.0;        // шаг уровня 0, м
uniform vec2 terra_origin_mod = vec2(0.0); // начало мира mod 8192 м — процедурный узор не прыгает при сдвиге
uniform bool show_lod = false;
uniform float snowline = 2200.0;
// снег — слоем поверх материалов (terra_snow.gdshaderinc): поверхность «снег» (auto[3]) из правил, краски и зон
// становится количеством снега, а не материалом; плюс снег из control map (биты 20–23, задача «снег») и погода
uniform bool snow_overlay = true;
// Способ смешивания поверхностей в переходах (TerraTerrain.blend_*; claude/terrain_tool_plan.md, раздел 62):
uniform int blend_mode = 0;            // 0 — по высоте материала (камень из щелей почвы), 1 — линейно по весам (мягко,
                                       // как splat), 2 — резко (сильнейший, без смешивания — стилизация, отладка)
uniform float blend_contrast = 1.0;    // резкость смешивания по высоте: ×вклад высоты и ×узость порога (0.25..4)
uniform float blend_noise = 0.0;       // рваность края шумом (0 — нет; 0.3 — заметно): к весу каждого слоя — свой шум
uniform float blend_noise_m = 0.8;     // м, крупность шума края
uniform bool blend_ragged = true;      // широкие переходы (лес ↔ грязь) — веса из смещённой шумом точки (рвано на метры)
uniform float snow_curv = 4.0;   // снег по форме: в ложбинах (кулуары, барранкосы) больше, на рёбрах меньше
uniform float origin_y = 0.0;              // начало по высоте (мировая высота = локальная + origin_y)
uniform vec3 brush_pos = vec3(0.0, -1.0, 0.0); // курсор кисти: x, z (локальные м), y — радиус (≤ 0 — нет)
uniform vec4 brush_color : source_color = vec4(1.0, 0.85, 0.2, 1.0);
uniform float brush_inner = 0.5; // внутреннее кольцо — доля радиуса (жёсткость кисти; ≥ 1 — нет)
uniform int overlay_level = -1;            // TS5: уровень полей признаков; < 0 — раскраски нет
uniform vec2 overlay_range = vec2(0.0, 1.0);
uniform int overlay_mode = 0;              // 0 — линейно, 1 — циклично (экспозиция), 2 — логарифм (сток)
uniform float overlay_alpha = 0.85;
uniform float perf_tick = 0.0;            // O0: замер — вид перерисовывается каждый кадр (значение не используется)

// ---- TS6: поверхности ----
uniform sampler2DArray surf_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray surf_normal : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform int surf_count = 0;
uniform bool surf_textured = false;
uniform vec4 surf_a[32];   // 1/масштаб, сила нормали, контраст высоты, пористость
uniform vec4 surf_b[32];   // оттенок rgb, множитель шероховатости
uniform vec4 surf_c[32];   // средний цвет rgb, крупная вариация
// TS6c: материалы лаборатории — атласы 4×4 угловых тайлов Ванга (слой на материал); d = (слой или −1, зерно
// раскладки, res / S, поле / S). Тайл ячейки — по хешу цветов её углов (как C++ mat_tile_index).
uniform vec4 surf_d[32];
uniform sampler2DArray surf_walb : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2DArray surf_wnrm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
// TS6c+: микроуровень (камера вплотную): e = (слой микроатласа или −1, зерно, res / S, поле / S),
// f = (1 / тайл микро м, сила, глубина рельефа для параллакса м, 0)
uniform vec4 surf_e[32];
uniform vec4 surf_g[32];   // TS6c: x — ширина перехода, м
// TS6c: слои деталей поверх поверхностей (до 4): атласы Ванга деталей (albedo RGB + A покрытие, нормаль nx nz AO
// шероховатость, extra R — число объекта, G — высота над землёй)
uniform sampler2DArray det_alb : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2DArray det_nrm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2DArray det_ext : filter_linear, repeat_disable;
uniform int det_count = 0;
uniform vec4 det_a[4];     // слой атласа, зерно раскладки, res / S, поле / S
uniform vec4 det_b[4];     // 1 / тайл м, плотность в источнике, reach м за краем, плотность везде
uniform vec4 det_c[4];     // частота пятен 1/м, сила пятен, предел уклона (1 − cos), res
uniform int det_mask[4];   // поверхности-источники (биты)
uniform float det_distance = 40.0;      // ближе — разнос деталей за край источника (дальше — только внутри)
uniform float det_far = 1500.0;         // O3: дальше — слоёв деталей нет (гаснут с 0.7 этой дальности; вдали они дёшевы, а их средний цвет заметен)
uniform float surf3_distance = 100000.0; // O3: дальше — третья поверхность смеси только если её вес ≥ 25 % (выкл.: меняет цвет вдали)
uniform vec4 surf_f[32];
uniform sampler2DArray surf_malb : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2DArray surf_mnrm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float micro_distance = 8.0;        // дальше — микроуровня нет (только статистика: шероховатость)
uniform float pom_distance = 0.0;          // параллакс по высоте тайлов Ванга ближе этого, м (0 — выключен)
uniform int pom_steps = 24;                // наибольшее число шагов (под острым углом); сверху — меньше
// VP11: самозатенение параллакса (SPOM): сила 0..1 (0 — нет), шагов луча к солнцу; pom_sun.xyz — направление на
// солнце (локальные оси рельефа), w — доля прямого солнца в освещении пикселя для приближения без E16 (0 — солнца нет)
uniform float pom_shadow = 0.0;
uniform int pom_shadow_steps = 8;
uniform vec4 pom_sun = vec4(0.0, 1.0, 0.0, 0.0);
uniform int surf_auto[5];  // трава, земля, скала, снег, песок
uniform float wetness = 0.0;
uniform float water_level = 0.0;
// WT1 (вода): местный уровень воды (карта воды аддона «Вода»: озёра, реки, лужи; уровень продолжен от уреза на ~10 м -
// мокрая полоса выше воды), мир м; те же окна, что высоты (terra_lv_a), свои маски слотов. Нет воды - TERRA_NONE.
uniform sampler2DArray terra_water : filter_nearest, repeat_enable;
uniform vec4 terra_wat_b[24];
uniform bool water_map_on = false;
uniform vec3 water_bed_tint = vec3(0.55, 0.6, 0.5);   // WT5: дно под водой водоёма - темнее и в цвет толщи
uniform int material_quality = 2;
uniform float origin_y_mod = 0.0;
uniform float soil_wetness = 0.6;          // TS6a: влажность почвы из правил (TWI, низины)
uniform vec4 zone_colors[32];              // TS6a: раскраска по зонам

// T1: воксельные куски рельефа (TerraVoxelChunk) — тот же шейдер (цвета совпадают на стыке), сетка куска —
// с voxel_mode. Дыры: маски «верх изменён» кусков в атласе (8 слотов по горизонтали), rect = (x0, z0, 1/шx, 1/шz) в
// локальных м. Рельеф не рисуется, где маска ≥ 0.5; кусок — наоборот (кроме подземных частей: тоннели под нетронутым
// верхом — глубже vox_tol под картой высот).
instance uniform bool voxel_mode = false;
uniform int vox_count = 0;
uniform vec4 vox_rect[8];
uniform float vox_tol[8];
uniform sampler2D vox_atlas : filter_linear, repeat_disable;
// VP8 / VP5: полог леса вдали (TerraFloraTrees, карта terra_flora_map.glsl): дальше конца леса деревьев нет — рельеф
// тонируется цветом крон по их покрытию (rgb — корень из линейного, a — покрытие), с flora_fade.x до полного к .y
uniform sampler2D flora_map : filter_linear, repeat_disable;
uniform vec4 flora_map_rect = vec4(0.0, 0.0, 1.0, 0.0);   // угол x, z (локальные м), сторона (м), вкл 1/0
uniform vec4 flora_fade = vec4(2000.0, 3000.0, 1.0, 0.92); // начало, полный тон (м), сила, шероховатость полога
// VP9: покров земли под растениями (та же ячейка, что flora_map): цвет трав и подстилки (rgb — корень из линейного), a —
// сила; везде (и вблизи): просветы между травами — не голая земля. flora_ground_k: вкл 1/0, сила, пятна шума (доля), 0
uniform sampler2D flora_ground : filter_linear, repeat_disable;
uniform vec4 flora_ground_k = vec4(0.0, 0.55, 0.4, 0.0);
// VP9: проверка покрова травами (test/flora_gpu_check.gd): a > 0.5 — рельеф светится ключевым цветом rgb (видна
// голая земля — пиксели этого цвета)
uniform vec4 debug_key = vec4(0.0);

varying vec3 v_pos;
varying float v_valid;
varying float v_level;

// sin(x) / x без потери точности у нуля (ряд) — для кривизны планеты
float terra_sinc(float x) {
	if (abs(x) < 0.02) {
		float x2 = x * x;
		return 1.0 - x2 / 6.0 + x2 * x2 / 120.0;
	}
	return sin(x) / x;
}

void vertex() {
	if (voxel_mode) {
		// сетка куска: вершины уже в мире (локальные м сцены), нормаль — сетки
		v_valid = 1.0;
		v_level = 0.0;
		VERTEX = VERTEX;
		v_pos = VERTEX;
	} else {
	int lv = int(INSTANCE_CUSTOM.x + 0.5);
	float node_size = MODEL_MATRIX[0][0];
	vec2 node_o = MODEL_MATRIX[3].xz;
	float cells = max(INSTANCE_CUSTOM.w, 1.0);
	float cell = node_size / cells;
	vec2 g = (VERTEX.xz - node_o) / cell;          // координаты в ячейках узла (0..cells)
	g = floor(g + 0.5);
	vec2 p = node_o + g * cell;
	float h0 = terra_height(p, lv);
	float dxz = length(p - terra_cam.xz);
	float d = length(vec2(dxz, terra_cam.w));
	float m = clamp((d - INSTANCE_CUSTOM.y) / max(INSTANCE_CUSTOM.z - INSTANCE_CUSTOM.y, 1e-3), 0.0, 1.0);
	vec2 odd = mod(g, 2.0);
	vec2 gm = g - odd * m;
	p = node_o + gm * cell;
	float h = terra_height(p, lv);
	v_valid = h > -1.0e29 ? 1.0 : 0.0;
	if (v_valid < 0.5) {
		h = -10000.0;
	}
	// нормаль вершины (свет вдали и тени) — по шагу уровня
	float s = cell * (1.0 + m);
	float hx = terra_height(p + vec2(s, 0.0), lv);
	float hz = terra_height(p + vec2(0.0, s), lv);
	if (hx < -1.0e29) { hx = h; }
	if (hz < -1.0e29) { hz = h; }
	NORMAL = normalize(vec3(h - hx, s, h - hz));
	VERTEX = vec3(p.x, h, p.y);
	v_pos = VERTEX;
	v_level = float(lv) + m;
	}
	if (planet_radius > 0.0) {
		vec2 p = v_pos.xz;
		float h = v_pos.y;
		vec2 dv = p - terra_cam.xz;
		float sd = length(dv);
		if (sd > 1e-3) {
			vec2 dir = dv / sd;
			float th = min(sd / planet_radius, 3.14159);
			float st = sin(th);
			float ct = cos(th);
			float hl = h - terra_cam.y + terra_cam.w;    // высота над землёй под камерой (центр изгиба — под ней)
			// R·sin θ и 2R·sin²(θ/2) — через sinc: у GPU sin() малого угла точен лишь абсолютно (~5e-7), а R·5e-7 —
			// это метры: вершины «плавали» бы при движении камеры
			float sc = terra_sinc(th);
			float sc2 = terra_sinc(th * 0.5);
			float horiz = (sd + hl * th) * sc;
			float vert = hl * ct - sd * th * 0.5 * sc2 * sc2;
			VERTEX = vec3(terra_cam.x + dir.x * horiz, terra_cam.y - terra_cam.w + vert, terra_cam.z + dir.y * horiz);
			// нормаль наклоняется вместе с поверхностью
			float nd = dot(NORMAL.xz, dir);
			vec2 nperp = NORMAL.xz - dir * nd;
			float nd2 = nd * ct + NORMAL.y * st;
			NORMAL = normalize(vec3(nperp.x + dir.x * nd2, -nd * st + NORMAL.y * ct, nperp.y + dir.y * nd2));
		}
	}
}

// Turbo (Mikhailov 2019), полиномиальное приближение
vec3 turbo(float t) {
	t = clamp(t, 0.0, 1.0);
	const vec4 kr = vec4(0.13572138, 4.61539260, -42.66032258, 132.13108234);
	const vec4 kg = vec4(0.09140261, 2.19418839, 4.84296658, -14.18503333);
	const vec4 kb = vec4(0.10667330, 12.64194608, -60.58204836, 110.36276771);
	const vec2 kr2 = vec2(-152.94239396, 59.28637943);
	const vec2 kg2 = vec2(4.27729857, 2.82956604);
	const vec2 kb2 = vec2(-89.90310912, 27.34824973);
	vec4 v4 = vec4(1.0, t, t * t, t * t * t);
	vec2 v2 = v4.zw * v4.z;
	return vec3(dot(v4, kr) + dot(v2, kr2), dot(v4, kg) + dot(v2, kg2), dot(v4, kb) + dot(v2, kb2));
}

float hash2(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash2(i), hash2(i + vec2(1.0, 0.0)), f.x), mix(hash2(i + vec2(0.0, 1.0)), hash2(i + vec2(1.0)), f.x), f.y);
}

float fbm(vec2 p) {
	float a = 0.5;
	float s = 0.0;
	for (int i = 0; i < 4; i++) {
		s += a * vnoise(p);
		p *= 2.03;
		a *= 0.5;
	}
	return s;
}

uint wang_mix(uint x) {
	x ^= x >> 16u;
	x *= 0x7feb352du;
	x ^= x >> 15u;
	x *= 0x846ca68bu;
	x ^= x >> 16u;
	return x;
}

uint wang_comb(uint a, uint b) {
	return wang_mix(a ^ (b + 0x9e3779b9u + (a << 6u) + (a >> 2u)));
}

uint wang_corner(ivec2 c, uint seed) {
	uint h = wang_comb(wang_comb(wang_mix(seed * 0x9E3779B1u + 0x51ED27u), uint(c.x)), uint(c.y));
	return (h >> 7u) & 1u;
}

// uv — в тайлах (мир / размер тайла); результат — uv атласа; grad — множитель производных
vec2 wang_uv(vec2 uv, vec4 d) {
	vec2 cell = floor(uv);
	ivec2 ic = ivec2(cell);
	uint s = uint(d.y);
	uint idx = wang_corner(ic, s) | (wang_corner(ic + ivec2(1, 0), s) << 1u) | (wang_corner(ic + ivec2(0, 1), s) << 2u)
		| (wang_corner(ic + ivec2(1, 1), s) << 3u);
	vec2 t = vec2(float(idx % 4u), float(idx / 4u));
	return (t + d.w + (uv - cell) * d.z) * 0.25;
}

// VP11: высота (A атласа Ванга, 0..1) поверхности pid в точке P (мир, м) — смесь проекций (верх xz, бок zy — по x,
// бок xy — по z) с весами w (x, y, z — как wsx, wt, wsz); производные — исходной точки (мипы не прыгают по шагам).
float tpom_h(vec3 P, int pid, vec3 w, vec3 dpx, vec3 dpy) {
	float psc = surf_a[pid].x;
	vec4 pd = surf_d[pid];
	float pk = pd.z * 0.25 * psc;
	float h = 0.0;
	if (w.y > 0.0) {
		h += w.y * textureGrad(surf_walb, vec3(wang_uv(P.xz * psc, pd), pd.x), dpx.xz * pk, dpy.xz * pk).a;
	}
	if (w.x > 0.0) {
		h += w.x * textureGrad(surf_walb, vec3(wang_uv(P.zy * psc, pd), pd.x), dpx.zy * pk, dpy.zy * pk).a;
	}
	if (w.z > 0.0) {
		h += w.z * textureGrad(surf_walb, vec3(wang_uv(P.xy * psc, pd), pd.x), dpx.xy * pk, dpy.xy * pk).a;
	}
	return h;
}

// Резкое увеличение (вплотную, тексель больше ~1.5 пикселя): 4 соседних текселя с весами «билинейно ×
// exp(k·высота)» — край объекта (лист, камешек, след) проходит по перепаду высоты, а не размывается на тексель
// (как у SDF-текста). mag — пикселей на тексель.
void wang_sharp(vec2 wuv, float layer, float mag, inout vec4 a, inout vec4 nr) {
	if (mag < 1.3) {
		return;
	}
	vec2 ts = vec2(textureSize(surf_walb, 0).xy);
	vec2 tc = wuv * ts - 0.5;
	vec2 fl = floor(tc);
	vec2 f = tc - fl;
	ivec2 i0 = ivec2(fl);
	int li = int(layer + 0.5);
	vec4 a00 = texelFetch(surf_walb, ivec3(i0, li), 0);
	vec4 a10 = texelFetch(surf_walb, ivec3(i0 + ivec2(1, 0), li), 0);
	vec4 a01 = texelFetch(surf_walb, ivec3(i0 + ivec2(0, 1), li), 0);
	vec4 a11 = texelFetch(surf_walb, ivec3(i0 + ivec2(1, 1), li), 0);
	vec4 n00 = texelFetch(surf_wnrm, ivec3(i0, li), 0);
	vec4 n10 = texelFetch(surf_wnrm, ivec3(i0 + ivec2(1, 0), li), 0);
	vec4 n01 = texelFetch(surf_wnrm, ivec3(i0 + ivec2(0, 1), li), 0);
	vec4 n11 = texelFetch(surf_wnrm, ivec3(i0 + ivec2(1, 1), li), 0);
	float hm = max(max(a00.a, a10.a), max(a01.a, a11.a));
	const float k = 70.0;
	float w00 = (1.0 - f.x) * (1.0 - f.y) * exp(k * (a00.a - hm));
	float w10 = f.x * (1.0 - f.y) * exp(k * (a10.a - hm));
	float w01 = (1.0 - f.x) * f.y * exp(k * (a01.a - hm));
	float w11 = f.x * f.y * exp(k * (a11.a - hm));
	float ws = max(w00 + w10 + w01 + w11, 1e-6);
	vec4 sa = (a00 * w00 + a10 * w10 + a01 * w01 + a11 * w11) / ws;
	vec4 sn = (n00 * w00 + n10 * w10 + n01 * w01 + n11 * w11) / ws;
	float t = smoothstep(1.3, 3.0, mag);
	a = mix(a, sa, t);
	nr = mix(nr, sn, t);
}

// Веса поверхностей в точке p (control map + правила зон / встроенные правила): три сильнейшие и влажность почвы.
// Отдельно — чтобы спросить и в смещённой точке (широкие рваные переходы, плотность деталей у края источника).
struct TerraW {
	int i0;
	int i1;
	int i2;
	float w0;
	float w1;
	float w2;
	float wet;
	float snow;     // количество снега 0..1 (поверх материалов)
};

// WT1: местный уровень воды в точке p с уровня lv0 и грубее (ближайший отсчёт: уровень - категория по водоёму);
// слот заполнен, но воды нет - TERRA_NONE (грубее не смотрим: та же карта); слот не заполнен - уровень грубее.
float terra_water_at(vec2 p, int lv0) {
	if (!water_map_on) {
		return TERRA_NONE;
	}
	for (int lv = lv0; lv < terra_levels; lv++) {
		vec4 a = terra_lv_a[lv];
		vec4 b = terra_wat_b[lv];
		int mask = int(b.z);
		if (mask == 0) {
			continue;
		}
		vec2 u = (p - a.xy) / a.z;
		if (u.x < 0.0 || u.y < 0.0 || u.x >= a.w - 1.0 || u.y >= a.w - 1.0) {
			continue;
		}
		vec2 c = floor(u + 0.5);
		if (!terra_slot_ok(mask, c)) {
			continue;
		}
		ivec2 t = ivec2(mod(c + b.xy, a.w));
		float v = texelFetch(terra_water, ivec3(t.x, t.y, lv), 0).r;
		return v > -1.0e29 ? v : TERRA_NONE;
	}
	return TERRA_NONE;
}

// Уровень воды для берега и дна: общий (море) или местный, что выше.
float water_eff(vec2 p, int lv0) {
	return max(water_level, terra_water_at(p, lv0));
}

TerraW terra_weights(vec2 p, int lvn, float slope, float hw, float n1, float n2, float wl) {
	// --- веса поверхностей из control map ---
	vec4 cw;
	vec2 cf;
	terra_control4(p, lvn, cw, cf);
	int ids[12];
	float ws[12];
	int nw = 0;
	vec4 bw = vec4((1.0 - cf.x) * (1.0 - cf.y), cf.x * (1.0 - cf.y), (1.0 - cf.x) * cf.y, cf.x * cf.y);
	float snow_c = 0.0;
	for (int k = 0; k < 4; k++) {
		snow_c += bw[k] * float((int(cw[k] + 0.5) >> 20) & 15) / 15.0;
	}
	for (int k = 0; k < 8; k++) {
		int iw = int(cw[k / 2] + 0.5);
		float tt = float((iw >> 12) & 255) / 255.0;
		int id = (k % 2 == 0) ? (iw & 63) : ((iw >> 6) & 63);
		float w = bw[k / 2] * ((k % 2 == 0) ? 1.0 - tt : tt);
		if (w <= 0.0) {
			continue;
		}
		bool found = false;
		for (int j2 = 0; j2 < nw; j2++) {
			if (ids[j2] == id) {
				ws[j2] += w;
				found = true;
				break;
			}
		}
		if (!found) {
			ids[nw] = id;
			ws[nw] = w;
			nw++;
		}
	}
	// «авто» → правила
	float wa = 0.0;
	for (int j2 = 0; j2 < nw; j2++) {
		if (ids[j2] == 63 || ids[j2] >= surf_count) {
			wa += ws[j2];
			ws[j2] = 0.0;
		}
	}
	float soilwet = 0.0;
	if (wa > 0.0) {
		// «авто» → правила зон и слоёв (TerraZones), если посчитаны; иначе встроенные правила
		vec4 rw;
		vec2 rf;
		if (terra_rules4(p, lvn, rw, rf)) {
			vec4 rb = vec4((1.0 - rf.x) * (1.0 - rf.y), rf.x * (1.0 - rf.y), (1.0 - rf.x) * rf.y, rf.x * rf.y);
			for (int k = 0; k < 8; k++) {
				int iw = int(rw[k / 2] + 0.5);
				float tt = float((iw >> 12) & 255) / 255.0;
				int id = (k % 2 == 0) ? (iw & 63) : ((iw >> 6) & 63);
				float w = wa * rb[k / 2] * ((k % 2 == 0) ? 1.0 - tt : tt);
				if (k % 2 == 0) {
					soilwet += rb[k / 2] * float((iw >> 20) & 15) / 15.0;
				}
				if (w <= 0.0 || id >= surf_count) {
					continue;
				}
				bool found = false;
				for (int j2 = 0; j2 < nw; j2++) {
					if (ids[j2] == id) {
						ws[j2] += w;
						found = true;
						break;
					}
				}
				if (!found && nw < 12) {
					ids[nw] = id;
					ws[nw] = w;
					nw++;
				}
			}
			soilwet *= wa;
		} else {
			float rk = smoothstep(0.28, 0.42, slope + (n2 - 0.5) * 0.15);
			float sn = smoothstep(snowline - 150.0, snowline + 150.0, hw + (n1 - 0.5) * 300.0) * (1.0 - smoothstep(0.35, 0.55, slope));
			float sd = 1.0 - smoothstep(wl + 1.0, wl + 3.0, hw + (n2 - 0.5) * 2.0);
			float so = clamp(smoothstep(0.55, 0.72, n1) * 0.8 + smoothstep(0.16, 0.28, slope), 0.0, 1.0);
			// высокогорье: ниже снеговой линии на 300–900 м трава редеет — щебень, скала (шлак на вулкане)
			float alp = smoothstep(snowline - 900.0, snowline - 250.0, hw + (n2 - 0.5) * 200.0);
			rk = max(rk, alp * (0.55 + 0.35 * n1));
			so = max(so, alp);
			float w_rock = rk;
			float w_snow = sn * (1.0 - w_rock);
			float rest = 1.0 - w_rock - w_snow;
			float w_sand = rest * sd;
			float rest2 = rest - w_sand;
			float w_soil = rest2 * so;
			float aw[5] = float[5](rest2 - w_soil, w_soil, w_rock, w_snow, w_sand);
			for (int k = 0; k < 5; k++) {
				float w = aw[k] * wa;
				int id = surf_auto[k];
				if (w <= 0.0 || id < 0 || id >= surf_count) {
					continue;
				}
				bool found = false;
				for (int j2 = 0; j2 < nw; j2++) {
					if (ids[j2] == id) {
						ws[j2] += w;
						found = true;
						break;
					}
				}
				if (!found && nw < 12) {
					ids[nw] = id;
					ws[nw] = w;
					nw++;
				}
			}
		}
	}
	// снег — не материал: его доля → количество снега, под ним — остальные (или скала / земля по уклону)
	float snow_s = 0.0;
	if (snow_overlay && surf_auto[3] >= 0) {
		float tot = 0.0;
		for (int j2 = 0; j2 < nw; j2++) {
			tot += ws[j2];
		}
		for (int j2 = 0; j2 < nw; j2++) {
			if (ids[j2] == surf_auto[3]) {
				snow_s += ws[j2];
				ws[j2] = 0.0;
			}
		}
		if (snow_s > 0.0) {
			float rest = max(tot - snow_s, 0.0);
			if (rest < 0.5 * tot && nw < 12) {
				// под сплошным снегом — скала на склонах, земля на ровном
				int under = slope > 0.25 ? surf_auto[2] : surf_auto[1];
				if (under >= 0) {
					ids[nw] = under;
					ws[nw] = 0.5 * tot - rest;
					nw++;
				}
			}
			snow_s /= max(tot, 1e-5);
		}
	}
	// три самые весомые
	int sid[3] = int[3](-1, -1, -1);
	float sw[3] = float[3](0.0, 0.0, 0.0);
	for (int r = 0; r < 3; r++) {
		int best = -1;
		float bwv = 0.0;
		for (int j2 = 0; j2 < nw; j2++) {
			if (ws[j2] > bwv) {
				bwv = ws[j2];
				best = j2;
			}
		}
		if (best < 0) {
			break;
		}
		sid[r] = ids[best];
		sw[r] = bwv;
		ws[best] = 0.0;
	}
	TerraW o;
	o.i0 = sid[0];
	o.i1 = sid[1];
	o.i2 = sid[2];
	o.w0 = sw[0];
	o.w1 = sw[1];
	o.w2 = sw[2];
	o.wet = soilwet;
	o.snow = max(snow_c, snow_s);
	return o;
}

// Доля поверхностей маски (бит — номер поверхности) среди весов.
float terra_mask_w(TerraW t, int mask) {
	float s = max(t.w0 + t.w1 + t.w2, 1e-5);
	float m = 0.0;
	if (t.i0 >= 0 && ((mask >> t.i0) & 1) != 0) { m += t.w0; }
	if (t.i1 >= 0 && ((mask >> t.i1) & 1) != 0) { m += t.w1; }
	if (t.i2 >= 0 && ((mask >> t.i2) & 1) != 0) { m += t.w2; }
	return m / s;
}

// маска куска в точке (−1 — точка не в куске), его допуск — в tol
float vox_hole(vec2 p, out float tol) {
	tol = 0.0;
	for (int i = 0; i < 8; i++) {
		if (i >= vox_count) {
			break;
		}
		vec2 uv = (p - vox_rect[i].xy) * vox_rect[i].zw;
		if (uv.x >= 0.0 && uv.y >= 0.0 && uv.x <= 1.0 && uv.y <= 1.0) {
			tol = vox_tol[i];
			vec2 ts = vec2(textureSize(vox_atlas, 0));
			// слот i: столбцы [i·w, (i+1)·w) атласа; полтекселя у краёв — без подмешивания соседнего слота
			float w = ts.x / 8.0;
			float u = (float(i) * w + clamp(uv.x * w, 0.5, w - 0.5)) / ts.x;
			return texture(vox_atlas, vec2(u, uv.y)).r;
		}
	}
	return -1.0;
}

void fragment() {
	if (v_valid < 0.5) {
		discard;
	}
	vec2 p = v_pos.xz;
	float vtol;
	float vmask = vox_count > 0 ? vox_hole(p, vtol) : -1.0;
	float vdep = 0.0;
	if (voxel_mode) {
		float th = terra_height(p, 0);
		vdep = th > -1.0e29 ? th - v_pos.y : 0.0;
		// верх куска, совпадающий с картой высот, рисует рельеф; кусок — только изменённое и подземное
		// перекрытие с рельефом по краю дыры (кусок держит полосу, где маска ещё мала) — без щелей на стыке
		if (vmask < 0.1 && abs(vdep) < max(vtol, 0.05)) {
			discard;
		}
	} else if (vmask >= 0.75) {
		// рельеф уходит глубже внутрь полосы куска (маска расширена на ячейку): край рельефа лежит на верхе куска,
		// снизу (из ямы) он отсечён — щели «на небо» вдоль кромки нет
		discard;
	}
	// уровень для нормали — по размеру пикселя
	float fp = max(length(fwidth(p)), terra_spacing0);
	int lvn = clamp(int(floor(log2(fp / terra_spacing0))), 0, terra_levels - 1);
	float s = terra_spacing0 * exp2(float(lvn));
	float hl = terra_height(p - vec2(s, 0.0), lvn);
	float hr = terra_height(p + vec2(s, 0.0), lvn);
	float hd = terra_height(p - vec2(0.0, s), lvn);
	float hu = terra_height(p + vec2(0.0, s), lvn);
	vec3 n;
	if (voxel_mode) {
		n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	} else if (hl < -1.0e29 || hr < -1.0e29 || hd < -1.0e29 || hu < -1.0e29) {
		n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	} else {
		n = normalize(vec3(hl - hr, 2.0 * s, hd - hu));
	}
	float slope = 1.0 - n.y;
	if (voxel_mode && hl > -1.0e29 && hr > -1.0e29 && hd > -1.0e29 && hu > -1.0e29) {
		// у поверхности правила («авто»: трава / скала по уклону) — по уклону карты высот, а не сетки куска (нормаль
		// сетки на кромке выреза наклонена — была бы полоса скалы вдоль края ямы)
		float sh = 1.0 - normalize(vec3(hl - hr, 2.0 * s, hd - hu)).y;
		slope = mix(sh, slope, smoothstep(0.1, 0.5, abs(vdep)));
	}
	float hw = v_pos.y + origin_y;
	vec2 q = p + terra_origin_mod;
	float n1 = fbm(q * 0.013);
	float n2 = fbm(q * 0.11);
	float dist = length(v_pos - terra_cam.xyz);

	// --- веса поверхностей ---
	float wl_eff = water_eff(p, lvn);      // WT1: уровень воды по месту (море или водоём)
	TerraW tw = terra_weights(p, lvn, slope, hw, n1, n2, wl_eff);
	// TS6c: ширина перехода пары поверхностей (surf_g.x, м): широкий (лес ↔ грязь) — веса из смещённой шумом точки
	// (рваный переход на метры), узкий (грязь ↔ камень) — резче смешивание по высоте ниже
	if (tw.i1 >= 0 && tw.w1 > 0.02 * (tw.w0 + tw.w1)) {
		float trw = max(surf_g[tw.i0].x, surf_g[tw.i1].x);
		if (blend_ragged && trw > 0.6 && dist < 400.0) {
			vec2 dq = vec2(fbm(q * (0.6 / trw)), fbm(q * (0.6 / trw) + vec2(31.7, 11.3))) - 0.5;
			tw = terra_weights(p + dq * trw * 1.8, lvn, slope, hw, n1, n2, wl_eff);
		}
	}
	if (voxel_mode) {
		// под картой высот (стены и свод пещеры, срез): почва, глубже — скала; переход неровный (шум)
		// стенки и свод — почва; крутой срез у самой поверхности — тоже почва (правило «авто» дало бы скалу)
		float under = max(smoothstep(0.1, 0.5, vdep), smoothstep(0.92, 0.6, n.y) * smoothstep(-0.3, 0.05, vdep));
		if (under > 0.0) {
			int soil = surf_auto[1];
			int rock = surf_auto[2];
			float rk = smoothstep(0.8, 2.2, vdep + 0.9 * (n2 - 0.5));
			tw.w0 *= 1.0 - under;
			tw.i1 = soil;
			tw.w1 = soil >= 0 ? under * (1.0 - rk) : 0.0;
			tw.i2 = rock;
			tw.w2 = rock >= 0 ? under * rk : 0.0;
			if (tw.w0 < 1e-4) {
				tw.i0 = rock >= 0 ? rock : soil;
				tw.w0 = 1e-4;
			}
		}
	}
	// O3: вдали третья поверхность смеси — только если заметна (каждая — до 3 проекций × 2 текстуры)
	if (tw.i2 >= 0 && dist > surf3_distance && tw.w2 < 0.25 * (tw.w0 + tw.w1 + tw.w2)) {
		// гаснет плавно (без линии на дальности), затем не считается совсем
		tw.w2 *= 1.0 - smoothstep(surf3_distance, surf3_distance * 1.5, dist);
		if (tw.w2 <= 0.0) {
			tw.i2 = -1;
		}
	}
	int sid[3] = int[3](tw.i0, tw.i1, tw.i2);
	float sw[3] = float[3](tw.w0, tw.w1, tw.w2);
	float soilwet = tw.wet;
	float wsum = max(sw[0] + sw[1] + sw[2], 1e-5);

	vec3 col = vec3(0.0);
	float rough = 0.9;
	float por = 0.0;
	float hmix = 0.5;
	float hmat = 0.5 + (n2 - 0.5) * 0.6;   // высота материала 0..1 (низины текстуры) — для снега
	vec3 nd = n;              // нормаль с деталью
	float pom_sh = 1.0;       // VP11: самозатенение параллакса (1 — света не убавляет)
	if (sid[0] < 0) {
		col = vec3(0.3, 0.3, 0.25);
	} else if (!surf_textured || material_quality == 0) {
		for (int r = 0; r < 3; r++) {
			if (sid[r] >= 0) {
				col += surf_c[sid[r]].rgb * sw[r] / wsum;
				por += surf_a[sid[r]].w * sw[r] / wsum;
			}
		}
		col *= 0.85 + 0.3 * n2;
	} else {
		// проекции: верхняя (xz) и, на склонах, боковая по доминирующей оси (бипланар)
		vec3 pw = vec3(q.x, v_pos.y + origin_y_mod, q.y);
		vec3 dpx = dFdx(pw);
		vec3 dpy = dFdy(pw);
		// трипланар: веса проекций (верх xz, бок zy — по x, бок xy — по z) ~ |n|⁸; раньше был бипланар по
		// доминирующей оси — на смене оси шов «ёлочкой», а пологие склоны тянули рисунок вдоль уклона
		bool side = material_quality >= 2 && n.y < 0.93;
		vec3 w3 = pow(abs(n), vec3(8.0));
		w3 /= max(w3.x + w3.y + w3.z, 1e-6);
		float wt = side ? w3.y : 1.0;
		float wsx = side ? w3.x : 0.0;
		float wsz = side ? w3.z : 0.0;
		bool notile = material_quality >= 2 && dist < 150.0;   // O3: анти-тайлинг дальше не заметен (было 400 м)
		// VP11: параллакс с самозатенением (SPOM) по высоте главной поверхности-материала (A атласа Ванга) — объём
		// вплотную, и на склонах: точка выборки сдвигается в касательной плоскости рельефа (по нормали n) вдоль луча
		// взгляда — всеми проекциями сразу (верх и бока трипланара), высота — смесь проекций с весом больше 0.1
		// (непрерывно: проекция у края веса в поиск не входит). Шаги — по углу (сверху 6, под острым углом до
		// pom_steps), сдвиг не больше 1.5 глубины (без размазывания вдоль взгляда), затем деление пополам — без
		// «ступенек» слоёв. Дальше 0.6 pom_distance глубина плавно гаснет — к pom_distance остаётся нормаль (без
		// линии). Без шума и дрожания по кадрам: под TAA / DLSS не «плывёт». Самозатенение — луч к солнцу по той же
		// карте высот (мягкий край: проникновение на 6 % глубины — у земли рельеф мелкий, иначе тень почти не видна),
		// только при pom_shadow > 0.
		if (material_quality >= 2 && pom_distance > 0.0 && dist < pom_distance && sid[0] >= 0
				&& surf_d[sid[0]].x >= 0.0 && surf_f[sid[0]].z > 0.0) {
			int pid = sid[0];
			vec3 vd = normalize(terra_cam.xyz - v_pos);
			float cv = dot(vd, n);
			// веса проекций для высоты: проекция с весом < 0.1 в поиск не входит (без разрыва у края её веса)
			vec3 pwt = side ? max(vec3(wsx, wt, wsz) - 0.1, vec3(0.0)) : vec3(0.0, 1.0, 0.0);
			pwt /= max(pwt.x + pwt.y + pwt.z, 1e-4);
			float pfade = 1.0 - smoothstep(pom_distance * 0.6, pom_distance, dist);
			// скользящий взгляд — глубина меньше (иначе «ступени» поиска и размазывание)
			float depth = surf_f[pid].z * min(surf_a[pid].y, 1.0) * pfade * smoothstep(0.05, 0.25, cv);
			if (depth > 1e-4) {
				// сдвиг в касательной плоскости на единицу глубины (доли depth) вдоль луча взгляда внутрь рельефа
				vec3 tv = -(vd - n * cv) / max(cv, 0.05);
				float tvl = length(tv);
				if (tvl > 1.5) {
					tv *= 1.5 / tvl;
				}
				vec3 sh3 = tv * depth;
				int ns = int(mix(float(pom_steps), 6.0, clamp(cv, 0.0, 1.0)));
				float stp = 1.0 / float(max(ns, 1));
				float lo = 0.0;
				float hi = 0.0;
				bool hit = false;
				for (int i = 1; i <= ns; i++) {
					float ld = float(i) * stp;
					if (1.0 - tpom_h(pw + sh3 * ld, pid, pwt, dpx, dpy) <= ld) {
						lo = ld - stp;
						hi = ld;
						hit = true;
						break;
					}
				}
				float th = 0.0;
				if (hit) {
					for (int k = 0; k < 5; k++) {
						float mid = (lo + hi) * 0.5;
						if (1.0 - tpom_h(pw + sh3 * mid, pid, pwt, dpx, dpy) <= mid) {
							hi = mid;
						} else {
							lo = mid;
						}
					}
					th = (lo + hi) * 0.5;
					pw += sh3 * th;
				}
				// самозатенение: от точки пересечения (глубина th) — к солнцу, пока луч не выйдет наверх
				float cl = dot(pom_sun.xyz, n);
				if (pom_shadow > 0.0 && th > 0.02 && cl > 0.02) {
					// подъём на единицу глубины — сдвиг (pom_sun − n·cl) / cl; при низком солнце — не дальше 4 глубин
					vec3 tl = (pom_sun.xyz - n * cl) / cl;
					float tll = length(tl);
					if (tll > 4.0) {
						tl *= 4.0 / tll;
					}
					float occ = 0.0;
					int nsh = max(pom_shadow_steps, 1);
					for (int i = 1; i <= nsh; i++) {
						float u = th * float(i) / float(nsh);
						float sd = 1.0 - tpom_h(pw + tl * depth * u, pid, pwt, dpx, dpy);
						// луч на глубине th − u; поверхность выше луча (sd меньше) — тень; дальние заслоны — мягче
						occ = max(occ, clamp((th - u - sd) / 0.06, 0.0, 1.0) * (1.0 - 0.5 * float(i - 1) / float(nsh)));
					}
					pom_sh = 1.0 - occ * pom_shadow * smoothstep(0.02, 0.15, cl);
				}
			}
		}
		vec4 alb[3];
		vec4 nrm[3];
		float hb[3];
		float ha[3] = float[3](0.5, 0.5, 0.5);
		for (int r = 0; r < 3; r++) {
			alb[r] = vec4(0.0);
			nrm[r] = vec4(0.5, 0.5, 0.9, 1.0);
			hb[r] = -10.0;
			int id = sid[r];
			if (id < 0) {
				continue;
			}
			float sc = surf_a[id].x;
			vec4 wd = surf_d[id];
			bool wang = wd.x >= 0.0;
			float wk = wd.z * 0.25;
			// верх
			vec2 uv = pw.xz * sc;
			vec2 gx = dpx.xz * sc;
			vec2 gy = dpy.xz * sc;
			vec4 a;
			vec4 nr;
			if (wang) {
				vec2 wuv = wang_uv(uv, wd);
				a = textureGrad(surf_walb, vec3(wuv, wd.x), gx * wk, gy * wk);
				nr = textureGrad(surf_wnrm, vec3(wuv, wd.x), gx * wk, gy * wk);
				if (material_quality >= 2 && dist < 6.0) {
					float tpx = max(length(gx * wk), length(gy * wk)) * float(textureSize(surf_walb, 0).x);
					wang_sharp(wuv, wd.x, 1.0 / max(tpx, 1e-5), a, nr);
				}
				vec4 me = surf_e[id];
				if (me.x >= 0.0) {
					// TS6c+: микроуровень (mip-фильтр по размеру пикселя), маска среднего уровня: в воде (гладко) зерна нет;
					// дальше micro_distance — только статистика (шероховатость)
					float msc = surf_f[id].x;
					vec2 mgx = dpx.xz * msc;
					vec2 mgy = dpy.xz * msc;
					float mres = me.z / max(1e-4, me.w) * 8.0;     // res (поле = 8)
					float tpp = max(length(mgx), length(mgy)) * mres;
					// mip-карты сами усредняют мелочь (без мерцания) — вес гаснет только по расстоянию
					float mw = 1.0 - smoothstep(micro_distance * 0.6, micro_distance, dist);
					float mmask = smoothstep(0.12, 0.3, nr.z) * surf_f[id].y;
					if (mw * mmask > 0.003) {
						float mk = me.z * 0.25;
						vec2 muv = wang_uv(pw.xz * msc, me);
						vec4 ma = textureGrad(surf_malb, vec3(muv, me.x), mgx * mk, mgy * mk);
						vec4 mn = textureGrad(surf_mnrm, vec3(muv, me.x), mgx * mk, mgy * mk);
						float k = mw * mmask;
						a.rgb *= mix(1.0, ma.r * 2.0, k);
						nr.xy = clamp(nr.xy + (mn.xy - 0.5) * k, 0.0, 1.0);
						nr.z = mix(nr.z, nr.z * (0.6 + 0.8 * mn.z), k);
						nr.w *= mix(1.0, mn.w, k);
					}
					// мельче пикселя: усреднённые микрограни → шире распределение (Toksvig-подобно)
					nr.z = min(1.0, nr.z + 0.06 * max(1.0 - mw, smoothstep(1.0, 8.0, tpp)) * mmask);
				}
			} else {
				a = textureGrad(surf_albedo, vec3(uv, float(id)), gx, gy);
				nr = textureGrad(surf_normal, vec3(uv, float(id)), gx, gy);
			}
			if (notile && !wang) {
				// анти-тайлинг: второй отсчёт со сдвигом, выбор по низкочастотному шуму (Quilez, «texture repetition» 3)
				float l = vnoise(uv * 0.37) * 8.0;
				float il = floor(l);
				float fl = fract(l);
				vec2 offa = sin(vec2(3.0, 7.0) * il);
				vec2 offb = sin(vec2(3.0, 7.0) * (il + 1.0));
				vec4 a1 = textureGrad(surf_albedo, vec3(uv + offa, float(id)), gx, gy);
				vec4 a2 = textureGrad(surf_albedo, vec3(uv + offb, float(id)), gx, gy);
				vec4 n1t = textureGrad(surf_normal, vec3(uv + offa, float(id)), gx, gy);
				vec4 n2t = textureGrad(surf_normal, vec3(uv + offb, float(id)), gx, gy);
				float tb = smoothstep(0.2, 0.8, fl - 0.1 * dot(a1.rgb - a2.rgb, vec3(1.0)));
				a = mix(a1, a2, tb);
				nr = mix(n1t, n2t, tb);
			}
			// возмущение нормали в мире: верхняя проекция — оси x и z
			vec3 pert = vec3(nr.x * 2.0 - 1.0, 0.0, nr.y * 2.0 - 1.0) * wt;
			if (side) {
				// боковые проекции (каждая — если её вес заметен)
				a *= wt;
				vec2 nzw = nr.zw * wt;
				for (int ax = 0; ax < 2; ax++) {
					float ws = ax == 0 ? wsx : wsz;
					if (ws < 0.01) {
						continue;
					}
					vec2 uv2 = (ax == 0 ? pw.zy : pw.xy) * sc;
					vec2 gx2 = (ax == 0 ? dpx.zy : dpx.xy) * sc;
					vec2 gy2 = (ax == 0 ? dpy.zy : dpy.xy) * sc;
					vec4 as;
					vec4 ns;
					if (wang) {
						vec2 wuv2 = wang_uv(uv2, wd);
						as = textureGrad(surf_walb, vec3(wuv2, wd.x), gx2 * wk, gy2 * wk);
						ns = textureGrad(surf_wnrm, vec3(wuv2, wd.x), gx2 * wk, gy2 * wk);
					} else {
						as = textureGrad(surf_albedo, vec3(uv2, float(id)), gx2, gy2);
						ns = textureGrad(surf_normal, vec3(uv2, float(id)), gx2, gy2);
					}
					vec2 d = ns.xy * 2.0 - 1.0;
					pert += (ax == 0 ? vec3(0.0, d.y, d.x) : vec3(d.x, d.y, 0.0)) * ws;
					a += as * ws;
					nzw += ns.zw * ws;
				}
				float wsum3 = wt + (wsx >= 0.01 ? wsx : 0.0) + (wsz >= 0.01 ? wsz : 0.0);
				a /= wsum3;
				nr = vec4(nr.xy, nzw / wsum3);
				pert /= wsum3;
			}
			alb[r] = a;
			ha[r] = a.a;
			nrm[r] = vec4(pert, nr.w);
			nrm[r].xyz *= surf_a[id].y;
			hb[r] = sw[r] / wsum + a.a * surf_a[id].z * 0.5 * blend_contrast;
			if (blend_noise > 0.0 && dist < 600.0) {
				hb[r] += (fbm(q / max(0.05, blend_noise_m) + vec2(float(r) * 17.3, float(id) * 5.1)) - 0.5) * blend_noise
					* (1.0 - smoothstep(300.0, 600.0, dist));
			}
			nrm[r] = vec4(nrm[r].xyz, nr.w);
			// шероховатость — в b исходного nr
			alb[r].a = nr.z * surf_b[id].w;
		}
		// смешивание по высоте
		// резкость перехода — по более узкой из пары (камень режет сразу, лесная земля — мягко)
		float trn = sid[1] >= 0 ? min(surf_g[sid[0]].x, surf_g[sid[1]].x) : 1.0;
		float mx = max(hb[0], max(hb[1], hb[2])) - mix(0.03, 0.3, smoothstep(0.05, 2.0, trn)) / max(0.1, blend_contrast);
		float b0 = max(hb[0] - mx, 0.0);
		float b1 = max(hb[1] - mx, 0.0);
		float b2 = max(hb[2] - mx, 0.0);
		if (blend_mode == 1) {
			// линейно: веса как есть (шум края — тоже к весам)
			float hn = blend_noise > 0.0 ? 1.0 : 0.0;
			b0 = sid[0] >= 0 ? max(mix(sw[0] / wsum, hb[0] - ha[0] * surf_a[sid[0]].z * 0.5 * blend_contrast, hn), 0.0) : 0.0;
			b1 = sid[1] >= 0 ? max(mix(sw[1] / wsum, hb[1] - ha[1] * surf_a[sid[1]].z * 0.5 * blend_contrast, hn), 0.0) : 0.0;
			b2 = sid[2] >= 0 ? max(mix(sw[2] / wsum, hb[2] - ha[2] * surf_a[sid[2]].z * 0.5 * blend_contrast, hn), 0.0) : 0.0;
		} else if (blend_mode == 2) {
			float hm = max(hb[0], max(hb[1], hb[2]));
			b0 = hb[0] >= hm ? 1.0 : 0.0;
			b1 = hb[1] >= hm && b0 == 0.0 ? 1.0 : 0.0;
			b2 = hb[2] >= hm && b0 + b1 == 0.0 ? 1.0 : 0.0;
		}
		float bs = max(b0 + b1 + b2, 1e-5);
		vec3 bwt = vec3(b0, b1, b2) / bs;
		vec3 pert = vec3(0.0);
		float ao = 0.0;
		rough = 0.0;
		hmix = 0.0;
		hmat = 0.0;
		for (int r = 0; r < 3; r++) {
			int id = sid[r];
			if (id < 0) {
				continue;
			}
			float w = bwt[r];
			vec3 cc = alb[r].rgb * surf_b[id].rgb;
			// крупная вариация цвета
			cc *= mix(1.0, 0.75 + 0.5 * n1, surf_c[id].w);
			col += cc * w;
			rough += alb[r].a * w;
			pert += nrm[r].xyz * w;
			ao += nrm[r].w * w;
			por += surf_a[id].w * w;
			hmix += (hb[r] - sw[r] / wsum) * w;
			hmat += ha[r] * w;
		}
		col *= mix(1.0, ao, 0.6);
		// детальная нормаль гаснет вдали (мип-карты нормалей не сохраняют наклон)
		float fade = 1.0 - smoothstep(150.0, 600.0, dist);
		nd = normalize(n + (pert - dot(pert, n) * n) * fade);
		// TS6c: слои деталей (листья, хвоя, камни, мусор…) поверх поверхностей — объектами целиком: у объекта своё
		// случайное число (ext.r), видны объекты с числом < плотности (не градиентом). Плотность — от поверхностей-
		// источников (маска) с ослаблением на reach м за их краем, рваная (шум), без крутых склонов.
		// под землёй (стены пещеры) — без деталей поверхности (трава, листья)
		int det_n = (voxel_mode && vdep > 0.25) ? 0 : det_count;
		// O3: вдали деталей нет (их средний цвет — уже в поверхности), у края дальности — гаснут
		float det_fade = 1.0 - smoothstep(det_far * 0.7, det_far, dist);
		if (det_fade <= 0.0) {
			det_n = 0;
		}
		// O3: разнос за край источника — две точки на пиксель на все слои (было — по две на слой: до 8 расчётов весов)
		bool reach_on = det_n > 0 && dist < det_distance;
		TerraW twr[2];
		float rmax = 0.0;
		if (reach_on) {
			for (int di = 0; di < det_n; di++) {
				if (det_mask[di] != 0) {
					rmax = max(rmax, det_b[di].z);
				}
			}
			reach_on = rmax > 0.05;
		}
		if (reach_on) {
			float ang = fbm(q * 0.31) * 6.2832;
			for (int k = 0; k < 2; k++) {
				float a2 = ang + float(k) * 3.14159;
				vec2 o = vec2(cos(a2), sin(a2)) * rmax * (0.45 + 0.35 * vnoise(q * 0.7 + float(k) * 5.0));
				twr[k] = terra_weights(p + o, lvn, slope, hw, n1, n2, wl_eff);
			}
		}
		for (int di = 0; di < det_n; di++) {
			vec4 da = det_a[di];
			vec4 db = det_b[di];
			vec4 dc = det_c[di];
			float dd = db.w;
			if (det_mask[di] != 0) {
				float w0 = terra_mask_w(tw, det_mask[di]);
				float wr = 0.0;
				if (reach_on && db.z > 0.05 && w0 < 0.98) {
					// слой с меньшим разносом — слабее (точки на общем, наибольшем разносе)
					float kr = clamp(db.z / rmax, 0.0, 1.0) * 0.4;
					wr = (terra_mask_w(twr[0], det_mask[di]) + terra_mask_w(twr[1], det_mask[di])) * kr;
				}
				dd += db.y * max(w0, wr);
			}
			// пусто — без шума и выборок
			if (dd <= 0.002) {
				continue;
			}
			dd *= mix(1.0, 0.25 + 1.5 * fbm(q * dc.x + float(di) * 3.1), dc.y);
			dd *= 1.0 - smoothstep(dc.z - 0.04, dc.z, slope);
			dd *= det_fade;
			if (dd <= 0.002) {
				continue;
			}
			vec2 duv = wang_uv(pw.xz * db.x, da);
			vec4 al = texture(det_alb, vec3(duv, da.x));
			vec4 ex = texture(det_ext, vec3(duv, da.x));
			// вблизи — по числу объекта, вдали (тексель мельче пикселя) — по средней доле
			float tpp = length(dpx.xz) * db.x * dc.w;
			float vis_s = al.a * clamp((dd - ex.r) * 25.0, 0.0, 1.0) * step(0.01, ex.r);
			float vis = mix(vis_s, al.a * clamp(dd, 0.0, 1.0), smoothstep(0.8, 2.5, tpp));
			if (vis <= 0.001) {
				continue;
			}
			vec4 dn = texture(det_nrm, vec3(duv, da.x));
			col = mix(col, al.rgb * mix(1.0, dn.b, 0.6), vis);
			rough = mix(rough, dn.a, vis);
			vec2 sl = dn.xy * 2.0 - 1.0;
			nd = normalize(mix(nd, normalize(n + vec3(sl.x, 0.0, sl.y) * 1.4 * fade), vis));
		}
	}
	// влажность: дождь и берег; пористые темнеют, плотные блестят; лужи на ровном в низинах текстуры
	float shore = 1.0 - smoothstep(wl_eff + 0.2, wl_eff + 1.5, hw);
	float wet = max(max(wetness, shore), soilwet * soil_wetness);
	col *= mix(1.0, 0.45, wet * por);
	rough = mix(rough, mix(0.08, 0.45, por), wet);
	// WT5: дно водоёма (местный уровень выше общего): под водой темнее с глубиной и в цвет ила - сквозь воду озера
	// и реки оно видно таким (море - своё: толща в шейдере моря)
	if (wl_eff > water_level + 0.001 && hw < wl_eff) {
		float dep = wl_eff - hw;
		col *= mix(vec3(1.0), water_bed_tint * mix(1.0, 0.55, smoothstep(0.5, 4.0, dep)), smoothstep(0.0, 0.3, dep));
	}
	if (wetness > 0.35) {
		float pm = smoothstep(0.45, 0.6, fbm(q * 0.05));
		float pud = smoothstep(0.0, 0.05, (wetness - 0.35) * 0.5 - hmix * 0.5) * smoothstep(0.96, 0.99, n.y) * pm;
		col = mix(col, col * 0.35, pud);
		rough = mix(rough, 0.02, pud);
		nd = normalize(mix(nd, n, pud));
	}
	// снег поверх материала (под землёй — нет); ветер и сход собирают его в ложбины, рёбра выдуваются
	float snow_q = max(tw.snow, snow_amount);
	if (snow_q > 0.001 && snow_curv > 0.0 && !voxel_mode && hl > -1.0e29 && hr > -1.0e29 && hd > -1.0e29
			&& hu > -1.0e29) {
		// ложбины (cv > 0) собирают снег — белые «языки» ниже снеговой линии; рёбра (cv < 0) выдуваются — тёмные
		// полосы скал выше неё (как кулуары и рёбра Фудзи)
		// кольцо 3c против кольца c на уровне на 2 грубее пикселя (окно грубого уровня шире — все 8 выборок с одного
		// уровня, без швов окон; масштаб — ложбины, а не зерно)
		int lvc = min(lvn + 2, terra_levels - 1);
		float c1 = terra_spacing0 * exp2(float(lvc));
		float c3 = 3.0 * c1;
		float r1 = terra_height(p + vec2(c1, 0.0), lvc) + terra_height(p - vec2(c1, 0.0), lvc)
				+ terra_height(p + vec2(0.0, c1), lvc) + terra_height(p - vec2(0.0, c1), lvc);
		float r3 = terra_height(p + vec2(c3, 0.0), lvc) + terra_height(p - vec2(c3, 0.0), lvc)
				+ terra_height(p + vec2(0.0, c3), lvc) + terra_height(p - vec2(0.0, c3), lvc);
		float c9 = 9.0 * c1;
		float r9 = terra_height(p + vec2(c9, 0.0), lvc) + terra_height(p - vec2(c9, 0.0), lvc)
				+ terra_height(p + vec2(0.0, c9), lvc) + terra_height(p - vec2(0.0, c9), lvc);
		if (r1 > -1.0e29 && r3 > -1.0e29 && r9 > -1.0e29) {
			// полосой частот: кривизна ложбин минус кривизна крупной формы (выпуклость конуса — не «ребро»)
			float cv = clamp((r3 - r1) / (8.0 * c1) - (r9 - r3) / (24.0 * c1), -0.4, 0.4);
			snow_q = clamp(snow_q + snow_curv * cv * (cv > 0.0 ? 1.0 : 1.6), 0.0, 1.0);
		}
	}
	if (voxel_mode && vdep > 0.25) {
		snow_q = 0.0;
	}
	if (flora_map_rect.w > 0.5 && flora_ground_k.x > 0.5) {
		vec2 fuv = (p - flora_map_rect.xy) / flora_map_rect.z;
		vec2 fe = min(fuv, 1.0 - fuv);
		if (fe.x > 0.0 && fe.y > 0.0) {
			vec4 fg = texture(flora_ground, fuv);
			// пятна: травы гуще и реже, подстилка светлее и темнее (шум мира 3 и 11 м)
			float pn = fbm(q * 0.33) * 0.65 + fbm(q * 0.09 + 17.0) * 0.35;
			float gk = fg.a * flora_ground_k.y * mix(1.0, smoothstep(0.25, 0.75, pn), flora_ground_k.z)
				* smoothstep(0.0, 0.04, min(fe.x, fe.y)) * (1.0 - snow_q);
			col = mix(col, fg.rgb * fg.rgb * mix(0.85, 1.15, pn), gk);
			rough = mix(rough, 0.85, gk);
		}
	}
	if (flora_map_rect.w > 0.5 && dist > flora_fade.x) {
		vec2 fuv = (p - flora_map_rect.xy) / flora_map_rect.z;
		vec2 fe = min(fuv, 1.0 - fuv);
		if (fe.x > 0.0 && fe.y > 0.0) {
			vec4 fm = texture(flora_map, fuv);
			float fk = fm.a * smoothstep(flora_fade.x, flora_fade.y, dist) * flora_fade.z * smoothstep(0.0, 0.04, min(fe.x, fe.y));
			col = mix(col, fm.rgb * fm.rgb, fk);
			rough = mix(rough, flora_fade.w, fk);
		}
	}
	float sss_k = 0.0;
	if (snow_q > 0.001) {
		float pixm = length(fwidth(v_pos));
		float cov = snow_coverage(snow_q, hmat, nd, q);
		snow_surface(cov, snow_q, n, q, pixm, dist, col, nd, rough, sss_k);
		pom_sh = mix(pom_sh, 1.0, clamp(cov, 0.0, 1.0));     // снег лежит поверх рельефа материала
	}
#ifdef TERRA_E16
	// VP11, сборка Mariner (E16): самозатенение — множитель тени первого направленного света (только прямое солнце)
	MAIN_LIGHT_SHADOW = pom_sh;
#else
	// VP11, стоковый Godot: тень солнца из шейдера не умножить — приближение: темнее только доля цвета, которую даёт
	// прямое солнце (pom_sun.w × освещённость по нормали). Неточно: в тени деревьев и облаков щели тоже темнеют
	// (на долю pom_sun.w), и гасит и небо в этой доле — поэтому доля умеренная.
	if (pom_sh < 1.0) {
		col *= mix(1.0, pom_sh, pom_sun.w * smoothstep(0.0, 0.3, dot(pom_sun.xyz, nd)));
	}
#endif
	if (show_lod) {
		float l = v_level;
		vec3 lc = 0.5 + 0.5 * cos(6.2831 * (l * 0.13 + vec3(0.0, 0.33, 0.67)));
		col = mix(col, lc, 0.6);
	}
	if (overlay_level >= 0) {
		bool ok;
		float v = overlay_mode == 3 ? terra_overlay_nearest(p, overlay_level, ok) : terra_overlay_level(p, overlay_level, ok);
		if (ok) {
			vec3 oc;
			if (overlay_mode == 3) {
				// зоны: цвет главной зоны, темнее — где она слабее (переход)
				int iv = int(v + 0.5);
				int z1 = iv & 255;
				float w1 = float((iv >> 16) & 255) / 255.0;
				oc = z1 < 32 ? zone_colors[z1].rgb * (0.45 + 0.55 * w1) : vec3(0.2);
			} else if (overlay_mode == 1) {
				// циклично: экспозиция (−1 — ровно, серым)
				oc = v < 0.0 ? vec3(0.5) : 0.5 + 0.5 * cos(6.2831 * (v / 360.0 + vec3(0.0, 0.33, 0.67)));
			} else {
				float x = overlay_mode == 2 ? log(max(v, 1e-6)) / log(10.0) : v;
				oc = turbo((x - overlay_range.x) / max(overlay_range.y - overlay_range.x, 1e-9));
			}
			col = mix(col, oc, overlay_alpha);
		}
	}
	if (brush_pos.y > 0.0) {
		// как в UE: внешнее кольцо — радиус, внутреннее — жёсткость, мягкое свечение по весу кисти
		float d = length(p - brush_pos.xz);
		float w = max(fwidth(d), 1e-4);
		float ring = 1.0 - smoothstep(w, 2.0 * w, abs(d - brush_pos.y));
		float ri = brush_pos.y * clamp(brush_inner, 0.0, 1.0);
		float ring_i = brush_inner < 0.995 ? (1.0 - smoothstep(w, 2.0 * w, abs(d - ri))) * 0.8 : 0.0;
		float wgt = 1.0 - smoothstep(ri, brush_pos.y, d);
		float glow = wgt * wgt * 0.35;
		col = mix(col, brush_color.rgb, max(max(ring, ring_i), glow));
		col += brush_color.rgb * glow * 0.25;
	}
	if (debug_key.a > 0.5) {
		col = vec3(0.0);
		EMISSION = debug_key.rgb * debug_key.a;
	}
	ALBEDO = col;
	ALBEDO *= terra_cloud_albedo(v_pos, nd);   // CL3: тени облаков (v_pos, nd - мир)
	// FL1 / FL2: под пологом леса — рассеянный свет × видимость неба (LAI крон над землёй), солнце сквозь кроны дальше
	// карт теней (там деревья тень не рисуют)
	if (terra_canopy_rect.z > 0.0) {
		float cv = terra_canopy_sky(v_pos, 0.0);
		AO = cv;
		ALBEDO *= terra_canopy_albedo(v_pos, nd, 0.0, CAMERA_POSITION_WORLD, cv);
	}
	// сглаживание бликов (Tokuyoshi & Kaplanyan 2019): где нормаль быстро меняется между соседними пикселями
	// (мелкий рельеф текстуры вдали, зерно), распределение микрограней шире — блики не мерцают
	vec3 dndx = dFdx(nd);
	vec3 dndy = dFdy(nd);
	float nvar = 0.25 * (dot(dndx, dndx) + dot(dndy, dndy));
	float ra = rough * rough;
	rough = sqrt(clamp(ra * ra + min(2.0 * nvar, 0.18), 0.0, 1.0));
	rough = sqrt(rough);
	ROUGHNESS = clamp(rough, 0.02, 1.0);
	if (planet_radius > 0.0) {
		// кривизна: нормаль пикселя наклоняется так же, как сетка в vertex()
		vec2 dv = v_pos.xz - terra_cam.xz;
		float sd = length(dv);
		if (sd > 1e-3) {
			vec2 dir = dv / sd;
			float th = min(sd / planet_radius, 3.14159);
			float st = sin(th);
			float ct = cos(th);
			float a = dot(nd.xz, dir);
			vec2 perp = nd.xz - dir * a;
			float a2 = a * ct + nd.y * st;
			nd = normalize(vec3(perp.x + dir.x * a2, -a * st + nd.y * ct, perp.y + dir.y * a2));
		}
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(nd, 0.0)).xyz);
	SSS_STRENGTH = sss_k;
}
