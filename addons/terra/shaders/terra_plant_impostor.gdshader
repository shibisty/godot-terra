// IM1 (11.11): импостер дерева средней дальности (вместо сетки LOD 2: 45–140 пикс. высоты) — TerraPlantImpostor.
// Атлас — полусфера видов сверху и сбоку (полуоктаэдр, IMP_N × IMP_N видов, вид — клетка IMP_CELL пикс.), на каждый
// ключевой кадр времени года — слой массива текстур: imp_tex0 — альбедо (sRGB, домножено на покрытие) и покрытие,
// imp_tex1 — нормаль в осях растения (октаэдр), затенение в кроне, доля листвы. Четырёхугольник — к камере (в проходе
// теней — к источнику света), радиус — шар дерева; пиксель берётся из 4 ближайших видов (вес — билинейный по сетке
// видов) и 2 ближайших ключей времени года. Ветер — наклон ствола (как у вокселей), снег — по нормали атласа, свет,
// тени, туман, TAA — обычные Godot.
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, skip_vertex_transform;
// 24.11: время ветра/ряби - глобальная униформа (TerraTime), не TIME: шейдер с TIME заставляет редактор перерисовывать
// вид каждый кадр, даже когда всё стоит (замер стенда: 60 кадр/с в простое). TIME * x - как раньше (сек., сброс 3600).
global uniform float terra_time;
#include "res://addons/terra/shaders/terra_cloud_shadow.gdshaderinc"   // CL3: тени облаков
#include "res://addons/terra/shaders/terra_canopy.gdshaderinc"         // FL1 / FL2: свет под пологом

#include "res://addons/terra/shaders/terra_plant.gdshaderinc"

#define IMP_N 8
uniform sampler2DArray imp_tex0 : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2DArray imp_tex1 : filter_linear_mipmap, repeat_disable;
// шар дерева в осях растения (центр, радиус) и половина клетки вида (м)
uniform vec4 imp_sphere = vec4(0.0, 5.0, 0.0, 5.0);
uniform float imp_half = 5.1;
// ключи времени года (доли года, по возрастанию; 1 ключ — вечнозелёные)
uniform vec4 imp_keys0 = vec4(0.55, 0.0, 0.0, 0.0);
uniform vec4 imp_keys1 = vec4(0.0);
uniform int imp_nkeys = 1;
uniform float imp_cut = 0.5;          // порог покрытия
uniform float imp_mip_max = 3.0;      // мипы не дальше (клетка вида 96 пикс. → 12 пикс.: соседние виды не смешиваются)
uniform float translucency = 0.45;
uniform float top_gloss = 0.55;

// параметры групп деревьев (TerraFloraTrees._set_state у тени сеткой) — у импостера без действия
instance uniform float leaf_scale : instance_index(10) = 1.0;
instance uniform float shadow_keep : instance_index(12) = 1.0;
// 14.11: тень сеткой (группы «только тень») — с окнами: в проходе теней клетки мира 0.35 м выпадают (доля shadow_keep
// остаётся) — сквозь крону на землю проходят пятна солнца, как у листовых сеток (там выпадают карточки).
varying flat float v_sh_keep;

varying vec4 v_uv01;      // точка на виде (м) в 4 ближайших видах
varying vec4 v_uv23;
varying flat vec4 v_w;    // веса видов
varying flat vec4 v_cell; // клетка вида 0 (i, j), ключи (слой a, слой b)
varying flat float v_kb;  // вес ключа b
varying flat float v_lod_keep;   // 27.11: плавная смена LOD 1 ↔ 2 — доля покрытия (1 — весь)
varying vec3 v_world;

vec3 imp_oct_dec(vec2 u) {
	vec2 p = u * 2.0 - 1.0;
	vec3 n = vec3(p.x, 1.0 - abs(p.x) - abs(p.y), p.y);
	if (n.y < 0.0) {
		n.xz = (1.0 - abs(n.zx)) * vec2(n.x >= 0.0 ? 1.0 : -1.0, n.z >= 0.0 ? 1.0 : -1.0);
	}
	return normalize(n);
}

// полуоктаэдр (верхняя полусфера, ось y): направление → [0, 1]²
vec2 imp_hemi(vec3 d) {
	d.y = max(d.y, 0.0);
	d /= abs(d.x) + abs(d.y) + abs(d.z);
	return vec2(d.x + d.z, d.z - d.x) * 0.5 + 0.5;
}

vec3 imp_hemi_dec(vec2 u) {
	vec2 p = u * 2.0 - 1.0;
	float x = 0.5 * (p.x - p.y);
	float z = 0.5 * (p.x + p.y);
	return normalize(vec3(x, 1.0 - abs(x) - abs(z), z));
}

// базис вида d (к зрителю): вправо, вверх — как камера запекания (TerraPlantImpostor.frame_basis)
void imp_basis(vec3 d, out vec3 r, out vec3 u) {
	vec3 up = abs(d.y) > 0.999 ? vec3(0.0, 0.0, -1.0) : vec3(0.0, 1.0, 0.0);
	r = normalize(cross(up, d));
	u = cross(d, r);
}

vec2 imp_proj(vec3 q, vec2 cell) {
	vec3 d = imp_hemi_dec(cell / float(IMP_N - 1));
	vec3 r;
	vec3 u;
	imp_basis(d, r, u);
	return vec2(dot(q, r), dot(q, u));
}

float imp_key(int k) {
	return k < 4 ? imp_keys0[k] : imp_keys1[k - 4];
}

void vertex() {
	v_sh_keep = IN_SHADOW_PASS ? shadow_keep : 1.0;
	vec3 c = imp_sphere.xyz;
	// 27.11: плавная смена LOD 1 ↔ 2 (plant_lod_keep2): ширина экземпляра несёт долю, оси x, z — вернуть
	float lod_r;
	v_lod_keep = plant_lod_keep2(MODEL_MATRIX, CAMERA_POSITION_WORLD, lod_r);
	mat3 mv3 = mat3(MODELVIEW_MATRIX);
	mv3[0] = mv3[0] / lod_r;
	mv3[2] = mv3[2] / lod_r;
	c.xz /= lod_r;
	// ветер — наклон ствола (как у вокселей: ветви вдали не видны)
	vec3 cw = plant_move_free(c, vec4(0.0), vec2(0.0), vec4(0.0), terra_time * time_scale);
	vec3 cv = (MODELVIEW_MATRIX * vec4(cw, 1.0)).xyz;
	bool ortho = PROJECTION_MATRIX[3][3] != 0.0;
	vec3 V = ortho ? vec3(0.0, 0.0, 1.0) : normalize(-cv);
	vec3 rv = normalize(cross(vec3(0.0, 1.0, 0.0), V));
	if (abs(V.y) > 0.999) {
		rv = vec3(1.0, 0.0, 0.0);
	}
	vec3 uv_ = cross(V, rv);
	float sc = length(mv3[0]);
	vec2 corner = UV * 2.0 - 1.0;
	float R = imp_sphere.w * sc;
	VERTEX = cv + (rv * corner.x + uv_ * corner.y) * R;
	// направление на зрителя и точка вершины — в осях растения
	mat3 inv = inverse(mv3);
	vec3 d = normalize(inv * V);
	vec3 q = inv * (VERTEX - cv);
	vec2 f = imp_hemi(d) * float(IMP_N - 1);
	vec2 i0 = clamp(floor(f), vec2(0.0), vec2(float(IMP_N - 2)));
	vec2 t = clamp(f - i0, 0.0, 1.0);
	// веса видов — билинейные, обострённые (w³): ближайший вид почти целиком, смесь — только у середины между видами
	// (средняя четырёх видов размывала крону)
	vec4 w = vec4((1.0 - t.x) * (1.0 - t.y), t.x * (1.0 - t.y), (1.0 - t.x) * t.y, t.x * t.y);
	w = w * w * w;
	v_w = w / max(w.x + w.y + w.z + w.w, 1e-6);
	v_uv01 = vec4(imp_proj(q, i0), imp_proj(q, i0 + vec2(1.0, 0.0)));
	v_uv23 = vec4(imp_proj(q, i0 + vec2(0.0, 1.0)), imp_proj(q, i0 + vec2(1.0, 1.0)));
	// ключи времени года: соседние по кругу
	float s = fract(season);
	int n = max(imp_nkeys, 1);
	int ka = n - 1;
	for (int k = 0; k < n; k++) {
		if (imp_key(k) <= s) {
			ka = k;
		}
	}
	int kb = (ka + 1) % n;
	float sa = imp_key(ka);
	float sb = imp_key(kb);
	float span = sb - sa;
	span = span <= 0.0 ? span + 1.0 : span;
	float ds = s - sa;
	ds = ds < -1e-4 ? ds + 1.0 : max(ds, 0.0);       // ровно на ключе — вес 0 (fract(1 − ε) дал бы 1)
	v_kb = n > 1 && span > 1e-4 ? smoothstep(0.25, 0.75, clamp(ds / span, 0.0, 1.0)) : 0.0;
	v_cell = vec4(i0, float(ka), float(kb));
	v_world = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	NORMAL = V;
}

void imp_take(vec2 xy, vec2 cell, float w, float layer, float lod, inout vec4 a0, inout vec4 a1) {
	if (w <= 1e-4 || abs(xy.x) > imp_half || abs(xy.y) > imp_half) {
		return;
	}
	vec2 uv = (cell + 0.5 + vec2(xy.x, -xy.y) / (2.0 * imp_half)) / float(IMP_N);
	vec4 t0 = textureLod(imp_tex0, vec3(uv, layer), lod);
	vec4 t1 = textureLod(imp_tex1, vec3(uv, layer), lod);
	a0 += vec4(t0.rgb, t0.a) * w;
	a1 += t1 * (w * t0.a);
}

void fragment() {
	if (v_sh_keep < 1.0) {
		vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
		if (fract(sin(dot(floor(wp / 0.35), vec3(12.9898, 78.233, 37.719))) * 43758.5453) > v_sh_keep) {
			discard;
		}
	}
	vec2 sz = vec2(textureSize(imp_tex0, 0).xy);
	vec2 uvp = v_uv01.xy / (2.0 * imp_half) * sz / float(IMP_N);
	vec2 dx = dFdx(uvp);
	vec2 dy = dFdy(uvp);
	float lod = clamp(0.5 * log2(max(max(dot(dx, dx), dot(dy, dy)), 1e-8)), 0.0, imp_mip_max);
	vec4 a0 = vec4(0.0);
	vec4 a1 = vec4(0.0);
	vec2 c0 = v_cell.xy;
	for (int k = 0; k < 2; k++) {
		float kw = k == 0 ? 1.0 - v_kb : v_kb;
		if (kw <= 1e-3) {
			continue;
		}
		float layer = k == 0 ? v_cell.z : v_cell.w;
		imp_take(v_uv01.xy, c0, v_w.x * kw, layer, lod, a0, a1);
		imp_take(v_uv01.zw, c0 + vec2(1.0, 0.0), v_w.y * kw, layer, lod, a0, a1);
		imp_take(v_uv23.xy, c0 + vec2(0.0, 1.0), v_w.z * kw, layer, lod, a0, a1);
		imp_take(v_uv23.zw, c0 + vec2(1.0, 1.0), v_w.w * kw, layer, lod, a0, a1);
	}
	vec4 at = a1 / max(a0.a, 1e-4);
	// листва — порог покрытия; кора и веточки (тонкое: голая крона зимой) — случайный порог 0.05–0.5 по пикселю и месту
	// дерева (неподвижный узор: TAA сглаживает до полупрозрачного), покрытые наполовину и больше (ствол) — сплошные
	float thr = imp_cut;
	if (at.w < 0.5) {
		vec2 fp = floor(FRAGCOORD.xy) + fract(MODEL_MATRIX[3].xz * 0.37) * 97.0;
		thr = mix(0.05, 0.5, fract(sin(dot(fp, vec2(12.9898, 78.233))) * 43758.5453));   // ствол (≥ 0.5) — сплошной
	}
	if (a0.a < thr) {
		discard;
	}
	if (v_lod_keep < 0.999) {      // в полосе смены LOD — узор точек по пикселю (TAA сглаживает до полупрозрачного)
		vec2 lp = floor(FRAGCOORD.xy) + fract(MODEL_MATRIX[3].xz * 0.61) * 53.0;
		if (fract(sin(dot(lp, vec2(39.3468, 11.135))) * 43758.5453) > v_lod_keep) {
			discard;
		}
	}
	vec3 alb = a0.rgb / max(a0.a, 1e-4);
	vec3 no = imp_oct_dec(at.xy);
	vec3 nw = normalize(mat3(MODEL_MATRIX) * no);
	vec3 nv = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
	float ao = at.z;
	float leaf = at.w;
	// снег — на верхах кроны (по нормали атласа), внутри кроны меньше
	float sn = 0.0;
	if (snow_amount > 0.001) {
		sn = snow_on(snow_amount * 1.15, nw, 0.5, v_world) * smoothstep(0.1, 0.5, ao);
		alb = mix(alb, snow_color.rgb, sn);
	}
	ALBEDO = alb;
	if (terra_lod_dbg > 0.5 && v_lod_keep < 0.999) {
		ALBEDO = mix(vec3(1.0, 0.0, 1.0), vec3(1.0, 0.6, 1.0), v_lod_keep);      // импостер в полосе — пурпурный
	}
	ALBEDO *= terra_cloud_albedo_view(VERTEX, nv, INV_VIEW_MATRIX) * terra_leaf_tone.rgb;   // CL3: тени облаков; 25.11: тон листвы
	NORMAL = nv;
	ROUGHNESS = mix(mix(0.9, mix(0.82, 0.6, top_gloss), leaf), 0.62, sn);
	SPECULAR = 0.3 * mix(0.6, 1.0, leaf) * terra_look_leaf_gloss();
	{
		// 14.11: мокрая крона вдали — темнее, с блеском
		float wl = plant_wet_amount((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz) * (1.0 - sn);
		vec3 wc = ALBEDO;
		float wr = ROUGHNESS;
		float ws = SPECULAR;
		plant_wet(wl, mix(0.55, 0.15, leaf), wc, wr, ws);
		ALBEDO = wc;
		ROUGHNESS = max(wr, 0.3);
		SPECULAR = ws;
	}
	AO = mix(0.35, 1.0, ao);
	AO_LIGHT_AFFECT = 0.6;
	BACKLIGHT = alb * vec3(1.15, 1.2, 0.6) * translucency * leaf * mix(0.4, 1.0, ao) * (1.0 - 0.7 * sn);
	// FL1 / FL2: под пологом — рассеянный × видимость неба, солнце сквозь кроны дальше карт теней
	{
		vec3 cl = terra_canopy_light(VERTEX, NORMAL, INV_VIEW_MATRIX, MODEL_MATRIX[3].y, CAMERA_POSITION_WORLD, AO, AO_LIGHT_AFFECT, 0.6);
		ALBEDO *= cl.x;
		AO = cl.y;
		AO_LIGHT_AFFECT = cl.z;
	}
}
