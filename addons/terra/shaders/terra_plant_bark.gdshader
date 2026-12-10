// FL: кора растения — трипланарная проекция рецепта коры лаборатории в осях растения (в покое: ветер не «плывёт»
// текстурой). Направление волокон — поле: у ствола — вверх, у главной ветви — от её опоры, у корня — от ствола;
// у развилки поле общее, поэтому стык ствол — ветка без шва и без растяжения на тонких побегах (UV не нужны).
// UV: x — радиус побега, м (молодая кора — у тонких), y — длина вдоль, м.
// Слои: кора (старая — рецепт, молодая — гладкая с чечевичками), под корой — луб, глубже — волокна древесины
// (у молодого дерева светлее). Видны там, где кора отвалилась (трухлявое, сухое), в дупле и в полой вершине.
// Оттенок по высоте, сухие ветви — серые, мох, земля на корнях, нагар, трутовики.
// Ветер, рост, слом, приминание, давление — terra_plant.gdshaderinc.
shader_type spatial;
render_mode cull_back, depth_draw_opaque;
// 24.11: время ветра/ряби - глобальная униформа (TerraTime), не TIME: шейдер с TIME заставляет редактор перерисовывать
// вид каждый кадр, даже когда всё стоит (замер стенда: 60 кадр/с в простое). TIME * x - как раньше (сек., сброс 3600).
global uniform float terra_time;
#include "res://addons/terra/shaders/terra_cloud_shadow.gdshaderinc"   // CL3: тени облаков
// 28.11: z — доля гашения неба пологом у коры при лучах (TerraFloraTrees.bark_canopy_rt; 1 — как было)
global uniform vec4 terra_leaf_fill;
global uniform float terra_bark_dbg;
#include "res://addons/terra/shaders/terra_canopy.gdshaderinc"         // FL1 / FL2: свет под пологом

#include "res://addons/terra/shaders/terra_plant.gdshaderinc"
#include "res://addons/terra/shaders/terra_weather_in.gdshaderinc"
#include "res://addons/terra/shaders/terra_plant_imp_bake.gdshaderinc"   // IM1: запекание импостера

// 13.11: упавший кусок у земли (stand_tree_break.gd): плоскость земли и сжатие — plant_ground_press
instance uniform vec4 ground_plane : instance_index(14) = vec4(0.0);
instance uniform vec4 ground_press : instance_index(15) = vec4(0.0);

// 13.11: огонь (stand_tree_fire.gd — у своей копии материала): очаг и фронт (plant_burn_d), b — x: ширина горения, м;
// y: время, с
uniform vec4 burn_a = vec4(0.0);
uniform vec4 burn_b = vec4(2.5, 0.0, 0.0, 0.0);
varying float v_burn;

uniform sampler2D bark_alb : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D bark_nrm : filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool bark_tex = false;
uniform float bark_tile = 0.6;        // м на тайл коры
uniform vec2 bark_tile2 = vec2(0.0);  // м на тайл (вдоль волокон, поперёк) — объёмная кора (V3); 0 — bark_tile
uniform float trunk_r = 0.3;          // радиус ствола у земли (поле волокон корней)
uniform vec3 tint : source_color = vec3(1.0);
uniform vec3 tint_top : source_color = vec3(1.0);
uniform float top_from = 0.5;
// 28.11: ширина перехода к верхнему оттенку, доля высоты (0.25 — как было: от top_from − 0.1 до + 0.15); 1 — градация
// от старой коры к молодой по всему стволу
uniform float top_blend = 0.25;
uniform vec3 tint_base : source_color = vec3(1.0);
uniform float base_to = 0.06;
uniform vec3 dead_tint : source_color = vec3(0.6);
uniform vec3 twig_tint : source_color = vec3(1.0);   // тонкие побеги (уровни 2–3) — у березы бурые, не белые
uniform float dead = 0.0;             // всё дерево мёртвое (серость коры)
uniform float bump = 1.0;
// молодая кора: побеги тоньше young_r.x — гладкие, к young_r.y — переходят в старую
uniform vec2 young_r = vec2(0.012, 0.05);
uniform vec3 young_color : source_color = vec3(0.42, 0.33, 0.26);
uniform float tree_age = 0.7;         // моложе дерево — светлее волокна, больше молодой коры
// мох — на верхних сторонах корней и комля (больше у трухлявых)
uniform float moss = 0.15;
uniform vec3 moss_color : source_color = vec3(0.34, 0.43, 0.17);
uniform vec3 soil_color : source_color = vec3(0.3, 0.24, 0.17);   // корни у земли и комель — в земле
// сгоревшее: нагар до доли высоты char_h (неровно), сила char_k
uniform float char_k = 0.0;
uniform float char_h = 0.6;
// трухлявое (rot_k) и сухое (peel_k): кора отваливается пятнами; край пятна — луб, середина — волокна
uniform float rot_k = 0.0;
uniform float peel_k = 0.0;
uniform vec3 inner_color : source_color = vec3(0.62, 0.45, 0.32);
uniform vec3 wood_color : source_color = vec3(0.55, 0.45, 0.33);
uniform vec3 fungus_color : source_color = vec3(0.47, 0.34, 0.21);
uniform vec3 fungus_edge : source_color = vec3(0.86, 0.8, 0.66);
// поверхность экземпляра (ползунки TerraPlant, без пересборки): x — мох (× вида), y — лишайник, z — смола свежая,
// w — смола засохшая; bark_fx2: x — повреждения свежие, y — старые
instance uniform vec4 bark_fx : instance_index(8) = vec4(1.0, 0.0, 0.0, 0.0);
instance uniform vec4 bark_fx2 : instance_index(9) = vec4(0.0);
uniform vec3 lichen_color : source_color = vec3(0.62, 0.66, 0.5);
uniform vec3 lichen_color2 : source_color = vec3(0.78, 0.7, 0.36);   // жёлтый (ксантория)
uniform vec3 resin_color : source_color = vec3(0.78, 0.45, 0.08);
uniform vec3 resin_dry_color : source_color = vec3(0.86, 0.82, 0.68);
uniform vec3 wound_color : source_color = vec3(0.86, 0.74, 0.52);    // свежая древесина под содранной корой
// стык ветви: сила перехода (у основания ветви кора — как у родителя) и складки «воротника»
uniform vec3 bark_mean = vec3(0.3, 0.25, 0.2);
uniform float junction_k = 1.0;
// VP11: параллакс коры с самозатенением (SPOM) — ствол и толстые части (трипланар), только LOD 0 вблизи: x — дальность,
// м (0 — выкл.; с 0.6 дальности глубина плавно гаснет), y — сила самозатенения 0..1, z — шагов поиска (под острым
// углом; сверху — 6), w — доля прямого солнца для приближения без E16. Высота — A bark_alb (0..1: объёмная кора —
// высота бейка, тайл лаборатории — его высота), размах — bark_depth, м. bark_sun — направление на солнце (мир).
uniform vec4 bark_pom = vec4(0.0, 0.0, 12.0, 0.5);
uniform float bark_depth = 0.02;
uniform vec3 bark_sun = vec3(0.0, 1.0, 0.0);

varying float v_h;
varying vec4 v_tube;    // развёртка: доля окружности, длина вдоль, м, доля стыка, окружность у основания, м
varying vec3 v_taxis;   // ось побега (в покое); длина 0 — развёртки нет (ствол — трипланарно)
varying float v_dead;
varying float v_ao;
varying float v_lvl;
varying float v_soil;
varying flat float v_rock;   // DC1.1: камень (UV.x < 0): без земли по низу, без волокон (простой трипланар)
varying float v_up;
varying vec3 v_rest;
varying vec3 v_rn;
varying vec3 v_along;
varying float v_r;
varying vec4 v_junc;
varying vec3 v_eye;     // VP11: от точки (в покое) к камере — в осях растения (линейно по треугольнику — точно)
varying vec3 v_sun;     // VP11: на солнце — в осях растения

float b_hash3(vec3 p) {
	return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453);
}

float b_noise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(mix(b_hash3(i), b_hash3(i + vec3(1, 0, 0)), f.x), mix(b_hash3(i + vec3(0, 1, 0)), b_hash3(i + vec3(1, 1, 0)), f.x), f.y);
	float b = mix(mix(b_hash3(i + vec3(0, 0, 1)), b_hash3(i + vec3(1, 0, 1)), f.x), mix(b_hash3(i + vec3(0, 1, 1)), b_hash3(i + vec3(1, 1, 1)), f.x), f.y);
	return mix(a, b, f.z);
}

void vertex() {
	v_burn = plant_burn_d(VERTEX, burn_a);
	v_h = VERTEX.y / max(0.5, plant_height);
	v_dead = COLOR.b;
	v_ao = COLOR.a;
	v_lvl = COLOR.r;
	v_rock = UV.x < -0.5 ? 1.0 : 0.0;
	v_r = v_rock > 0.5 ? 1.0 : UV.x;
	// корни: CUSTOM0.x — землистость (у ветвей CUSTOM0.w > 0 — опора качания)
	v_soil = CUSTOM0.w == 0.0 ? clamp(CUSTOM0.x, 0.0, 1.0) : 0.0;
	// у камня земля — только у самой кромки (низ ниже земли не виден; полоса 12 см залила бы мелкий камень целиком)
	v_soil = v_rock > 0.5 ? 0.5 * (1.0 - smoothstep(-0.03, 0.02, VERTEX.y)) : max(v_soil, 1.0 - smoothstep(-0.1, 0.12, VERTEX.y));
	v_up = NORMAL.y;
	v_rest = VERTEX;
	v_rn = NORMAL;
	// стык: UV2.x — доля (у корней — длина свисания: там стыка нет), касательная — ось ветви
	bool is_root_v = CUSTOM0.w == 0.0 && COLOR.r > 0.01;
	v_junc = is_root_v ? vec4(0.0) : vec4(TANGENT, clamp(UV2.x, 0.0, 1.0));
	// развёртка трубки (ветви, корни): доля стыка — из неё (у корней UV2.x занят свисанием)
	v_tube = CUSTOM2;
	v_taxis = CUSTOM3.w > 0.5 ? CUSTOM3.xyz : vec3(0.0);
	if (CUSTOM3.w > 0.5) {
		v_junc = vec4(TANGENT, clamp(CUSTOM2.z, 0.0, 1.0));
	}
	// поле волокон (в покое) — по точке на оси побега (вершина минус нормаль × радиус), а не по самой вершине:
	// поле лучами от опоры / от ствола, взятое в вершине, смотрит ровно на неё, и координата поперёк волокон
	// вырождается в постоянную — кора на ветвях и корнях размазывалась полосами
	vec3 up = vec3(0.0, 1.0, 0.0);
	vec3 axp = VERTEX - NORMAL * v_r;
	if (CUSTOM0.w > 0.0) {
		vec3 rel = axp - CUSTOM0.xyz;
		float L = length(rel);
		v_along = normalize(mix(up, rel / max(L, 1e-4), smoothstep(0.0, 0.9, L)));
	} else if (COLOR.r > 0.01) {
		vec3 hz = vec3(axp.x, 0.0, axp.z);
		float L = length(hz);
		v_along = normalize(mix(up, hz / max(L, 1e-4), smoothstep(trunk_r * 0.8, trunk_r * 2.5, L)));
	} else {
		v_along = v_rock > 0.5 ? normalize(vec3(0.62, 0.48, 0.62)) : up;
	}
	// VP11: параллакс коры — взгляд и солнце в осях растения (у MultiMesh в fragment() MODEL_MATRIX — без
	// преобразования экземпляра, поэтому здесь)
	v_eye = vec3(0.0);
	v_sun = vec3(0.0, 1.0, 0.0);
	if (bark_pom.x > 0.0 && !IN_SHADOW_PASS) {
		mat3 im = inverse(mat3(MODEL_MATRIX));
		v_eye = im * (CAMERA_POSITION_WORLD - (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz);
		v_sun = im * bark_sun;
	}
	// VP10: LOD ≥ 1 и тень — без пересчёта нормали по ветру (terra_plant.gdshaderinc)
	plant_deform_lod(VERTEX, NORMAL, COLOR, UV2, CUSTOM0, CUSTOM1, terra_time * time_scale, plant_lod >= 1 || (IN_SHADOW_PASS && plant_lod >= 0));
	// ветви и побеги (CUSTOM0.w > 0, опора — CUSTOM0.xyz) выпадают по одной, как листья; ствол — целиком (у LOD ≥ 1 в полосе 0 ↔ 1 не рисуется)
	plant_lod_blend(MODEL_MATRIX, CAMERA_POSITION_WORLD, plant_lod, CUSTOM0.w > 0.0 ? CUSTOM0.xyz : vec3(0.0), plant_hash(CUSTOM0.xyz + vec3(5.9)), CUSTOM0.w <= 0.0, VERTEX);   // 27.11: плавная смена LOD (кора LOD 1 в полосе не рисуется)
	if (v_rock < 0.5) {
		if (CUSTOM0.w > 0.0) {         // 13.11: ветви и побеги — к земле у упавшего куска (ствол — нет)
			VERTEX = plant_ground_press(VERTEX, CUSTOM1.xyz, MODEL_MATRIX, ground_plane, ground_press);
		}
		VERTEX = plant_actor_push(VERTEX, MODEL_MATRIX);     // 12.11: актор примиает и раздвигает (камни — нет)
	}
}

// одна плоскость проекции: координаты точки в плоскости (pu, pv), направление волокон в ней (au, av)
// → координаты текстуры (x — вдоль волокон) и оси плоскости в 3D для рельефа
vec2 b_plane(vec2 pp, vec2 a2, out vec2 dir) {
	float l = length(a2);
	dir = l > 0.08 ? a2 / l : vec2(0.0, 1.0);
	vec2 tl = bark_tile2.x > 0.0 ? bark_tile2 : vec2(bark_tile);
	return vec2(dot(pp, dir), dot(pp, vec2(-dir.y, dir.x))) / max(vec2(0.02), tl);
}

// веса плоскостей трипланара коры по нормали nn и направлению волокон al (al — в касательной плоскости)
vec3 bark_weights(vec3 nn, inout vec3 al) {
	// волокна — в касательной плоскости поверхности: там, где они смотрят почти по нормали (верх комля и корней у
	// ствола, верх ветви у стыка), проекция на главную плоскость вырождается в точку и кора размазывается полосами;
	// по поверхности — вниз по склону (комель → корни: так кора и идёт)
	vec3 als = al - nn * dot(al, nn);
	al = v_rock > 0.5 ? al : (length(als) > 0.15 ? normalize(als) : al);   // камень — оси плоскостей постоянны
	vec3 bw = pow(abs(nn), vec3(4.0));
	bw /= max(1e-4, bw.x + bw.y + bw.z);
	// плоскость, в которую волокна проецируются почти в точку, даёт полосы — её вес гасится
	vec3 pl = vec3(length(al.zy), length(al.xz), length(al.xy));
	vec3 bw2 = bw * mix(vec3(0.2), vec3(1.0), smoothstep(vec3(0.1), vec3(0.45), pl));
	return (bw2.x + bw2.y + bw2.z) > 1e-3 ? bw2 / (bw2.x + bw2.y + bw2.z) : bw;
}

// VP11: высота коры (A bark_alb, 0..1) в точке P (оси растения) — смесь плоскостей с весами w; gx, gy — производные
// исходной точки по экрану (мипы — как у самой коры, без прыжков по шагам поиска)
float bark_hgt(vec3 P, vec3 al, vec3 w, vec3 gx, vec3 gy) {
	vec2 d;
	float h = 0.0;
	if (w.x > 0.0) {
		h += w.x * textureGrad(bark_alb, b_plane(P.zy, al.zy, d), b_plane(gx.zy, al.zy, d), b_plane(gy.zy, al.zy, d)).a;
	}
	if (w.y > 0.0) {
		h += w.y * textureGrad(bark_alb, b_plane(P.xz, al.xz, d), b_plane(gx.xz, al.xz, d), b_plane(gy.xz, al.xz, d)).a;
	}
	if (w.z > 0.0) {
		h += w.z * textureGrad(bark_alb, b_plane(P.xy, al.xy, d), b_plane(gx.xy, al.xy, d), b_plane(gy.xy, al.xy, d)).a;
	}
	return h;
}

// VP11: SPOM коры: точка p сдвигается в касательной плоскости (нормаль nn) вдоль луча взгляда V до пересечения с
// высотой коры (поиск + деление пополам), затем луч к солнцу L — самозатенение sh (мягкий край — 12 % глубины).
// k — гашение по дальности. → сдвинутая точка (по ней — вся кора: цвет, рельеф, AO).
vec3 bark_spom(vec3 p, vec3 nn, vec3 al, vec3 V, vec3 L, float k, vec3 gx, vec3 gy, out float sh) {
	sh = 1.0;
	vec3 bw = bark_weights(nn, al);
	vec3 w = max(bw - 0.1, vec3(0.0));
	w /= max(w.x + w.y + w.z, 1e-4);
	float cv = dot(V, nn);
	float depth = bark_depth * k * smoothstep(0.05, 0.3, cv);
	if (depth < 1e-4) {
		return p;
	}
	vec3 tv = -(V - nn * cv) / max(cv, 0.05);
	float tvl = length(tv);
	if (tvl > 1.5) {
		tv *= 1.5 / tvl;
	}
	vec3 s3 = tv * depth;
	int ns = int(mix(bark_pom.z, 6.0, clamp(cv, 0.0, 1.0)));
	float stp = 1.0 / float(max(ns, 1));
	float lo = 0.0;
	float hi = 0.0;
	bool hit = false;
	for (int i = 1; i <= ns; i++) {
		float ld = float(i) * stp;
		if (1.0 - bark_hgt(p + s3 * ld, al, w, gx, gy) <= ld) {
			lo = ld - stp;
			hi = ld;
			hit = true;
			break;
		}
	}
	if (!hit) {
		return p;
	}
	for (int j = 0; j < 4; j++) {
		float mid = (lo + hi) * 0.5;
		if (1.0 - bark_hgt(p + s3 * mid, al, w, gx, gy) <= mid) {
			hi = mid;
		} else {
			lo = mid;
		}
	}
	float th = (lo + hi) * 0.5;
	vec3 ph = p + s3 * th;
	float cl = dot(L, nn);
	if (bark_pom.y > 0.0 && th > 0.02 && cl > 0.02) {
		vec3 tl = (L - nn * cl) / cl;
		float tll = length(tl);
		if (tll > 4.0) {
			tl *= 4.0 / tll;
		}
		float occ = 0.0;
		for (int i = 1; i <= 6; i++) {
			float u = th * float(i) / 6.0;
			float sd = 1.0 - bark_hgt(ph + tl * depth * u, al, w, gx, gy);
			occ = max(occ, clamp((th - u - sd) / 0.12, 0.0, 1.0) * (1.0 - 0.5 * float(i - 1) / 6.0));
		}
		sh = 1.0 - occ * bark_pom.y * smoothstep(0.02, 0.15, cl);
	}
	return ph;
}

// трипланарная кора по направлению волокон al в точке p (нормаль n — веса плоскостей)
// gx, gy — производные исходной точки по экрану (после сдвига параллакса мипы не прыгают на краях щелей)
void bark_tri(vec3 p, vec3 n, vec3 al, vec3 gx, vec3 gy, out vec3 c, out vec3 pert, out float rough, out float ao) {
	vec3 nn = normalize(n);
	vec3 bw = bark_weights(nn, al);
	vec2 dx;
	vec2 dy;
	vec2 dz;
	vec2 tx = b_plane(p.zy, al.zy, dx);
	vec2 ty = b_plane(p.xz, al.xz, dy);
	vec2 tz = b_plane(p.xy, al.xy, dz);
	vec2 d2;
	vec2 gxx = b_plane(gx.zy, al.zy, d2);
	vec2 gyx = b_plane(gy.zy, al.zy, d2);
	vec2 gxy = b_plane(gx.xz, al.xz, d2);
	vec2 gyy = b_plane(gy.xz, al.xz, d2);
	vec2 gxz = b_plane(gx.xy, al.xy, d2);
	vec2 gyz = b_plane(gy.xy, al.xy, d2);
	c = vec3(0.4, 0.33, 0.27);
	pert = vec3(0.0);
	rough = 0.85;
	ao = 1.0;
	if (bark_tex) {
		vec4 ax = textureGrad(bark_alb, tx, gxx, gyx);
		vec4 ay = textureGrad(bark_alb, ty, gxy, gyy);
		vec4 az = textureGrad(bark_alb, tz, gxz, gyz);
		vec4 a = ax * bw.x + ay * bw.y + az * bw.z;
		c = mix(a.rgb / 12.92, pow((a.rgb + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), a.rgb));
		vec4 nx = textureGrad(bark_nrm, tx, gxx, gyx);
		vec4 ny = textureGrad(bark_nrm, ty, gxy, gyy);
		vec4 nz4 = textureGrad(bark_nrm, tz, gxz, gyz);
		vec2 sx = nx.xy * 2.0 - 1.0;
		vec2 sy = ny.xy * 2.0 - 1.0;
		vec2 sz = nz4.xy * 2.0 - 1.0;
		pert += bw.x * (vec3(0.0, dx.y, dx.x) * sx.x + vec3(0.0, dx.x, -dx.y) * sx.y);
		pert += bw.y * (vec3(dy.x, 0.0, dy.y) * sy.x + vec3(-dy.y, 0.0, dy.x) * sy.y);
		pert += bw.z * (vec3(dz.x, dz.y, 0.0) * sz.x + vec3(-dz.y, dz.x, 0.0) * sz.y);
		ao = nx.b * bw.x + ny.b * bw.y + nz4.b * bw.z;
		rough = nx.a * bw.x + ny.a * bw.y + nz4.a * bw.z;
	}
}

// кора по развёртке трубки: x — вдоль (длина / тайл), y — вокруг (целое число тайлов на окружность у основания —
// шва по окружности нет); рельеф — в рамке «вдоль оси, вокруг» (как у плоскостей: y — ось × поворот на 90° у нормали)
void bark_tube(vec3 n, vec3 ax, vec4 tb, out vec3 c, out vec3 pert, out float rough, out float ao) {
	vec2 tl = bark_tile2.x > 0.0 ? bark_tile2 : vec2(bark_tile);
	float k = max(1.0, floor(tb.w / max(0.02, tl.y) + 0.5));
	vec2 uv = vec2(tb.y / max(0.02, tl.x), tb.x * k);
	vec3 nn = normalize(n);
	vec3 A = normalize(ax - nn * dot(ax, nn));
	vec3 B = cross(nn, A);
	c = vec3(0.4, 0.33, 0.27);
	pert = vec3(0.0);
	rough = 0.85;
	ao = 1.0;
	if (bark_tex) {
		vec4 a = texture(bark_alb, uv);
		c = mix(a.rgb / 12.92, pow((a.rgb + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), a.rgb));
		vec4 t = texture(bark_nrm, uv);
		vec2 sn = t.xy * 2.0 - 1.0;
		pert = A * sn.x + B * sn.y;
		ao = t.b;
		rough = t.a;
	}
}

void fragment() {
	vec3 imp_a = vec3(0.5);         // IM1: альбедо для запекания импостера
	float imp_leaf = 0.0;
	// VP11: производные точки коры — до ветвлений (для выборок параллакса)
	vec3 rgx = dFdx(v_rest);
	vec3 rgy = dFdy(v_rest);
	float pom_sh = 1.0;
	// 28.11 (bark_dbg=6): цвет коры по шагам — полосами по ширине кадра
	vec3 dbg_s0 = vec3(1.0, 0.0, 1.0);
	vec3 dbg_t = vec3(1.0, 0.0, 1.0);
	vec3 dbg_s1 = dbg_s0;
	vec3 dbg_s2 = dbg_s0;
	vec3 dbg_s3 = dbg_s0;
	vec3 dbg_s4 = dbg_s0;
	vec3 dbg_s5 = dbg_s0;
	vec3 dbg_s6 = dbg_s0;
	vec3 dbg_s7 = dbg_s0;
	if (v_dead > 1.5) {
		// трутовик: концентрические зоны, светлая кромка (UV.x — от корня полки к кромке)
		float r = UV.x;
		vec3 fc = mix(fungus_color * (0.8 + 0.2 * sin(r * 26.0)), fungus_edge, smoothstep(0.82, 1.0, r));
		ALBEDO = fc;
		imp_a = fc;
		ROUGHNESS = 0.85;
		AO = mix(0.5, 1.0, v_ao);
	} else {
		vec3 al = normalize(v_along);
		// стык: у основания ветви — вторая выборка коры по волокнам родителя (тот же рисунок, что на родителе в этой
		// точке пространства), плавно переходит в свою кору ветви: шва нет
		float jw = clamp(v_junc.w, 0.0, 1.0) * junction_k;
		vec3 ja = length(v_junc.xyz) > 0.5 ? normalize(v_junc.xyz) : al;
		float jk = smoothstep(0.0, 0.9, jw);
		vec3 c;
		vec3 pert;
		float rough;
		float ao;
		// VP11: параллакс — ствол и толстые части без развёртки (трипланар), ближе bark_pom.x, кора толще 3 см
		vec3 pb = v_rest;
		float bdist = length(VERTEX);
		if (bark_pom.x > 0.0 && bark_tex && bdist < bark_pom.x && length(v_taxis) <= 0.5 && v_r > 0.03) {
			float k = (1.0 - smoothstep(bark_pom.x * 0.6, bark_pom.x, bdist)) * smoothstep(0.03, 0.06, v_r);
			pb = bark_spom(v_rest, normalize(v_rn), al, normalize(v_eye), normalize(v_sun), k, rgx, rgy, pom_sh);
		}
		if (length(v_taxis) > 0.5) {
			bark_tube(v_rn, normalize(v_taxis), v_tube, c, pert, rough, ao);
		} else {
			bark_tri(pb, v_rn, al, rgx, rgy, c, pert, rough, ao);
		}
		if (jk > 0.01) {
			vec3 c2;
			vec3 pert2;
			float rough2;
			float ao2;
			// кора родителя — с нормалью, как у родителя в этой точке (поперёк его оси): та же проекция, что на нём
			// самом; у верха / низа ветви нормаль ветви вдоль оси родителя — проекция вырождалась в разводы
			vec3 rn = normalize(v_rn);
			vec3 np = rn - ja * dot(rn, ja);
			float npl = length(np);
			jk *= smoothstep(0.08, 0.3, npl);
			bark_tri(pb, npl > 1e-3 ? np / npl : rn, ja, rgx, rgy, c2, pert2, rough2, ao2);
			c = mix(c, c2, jk);
			pert = mix(pert, pert2, jk);
			rough = mix(rough, rough2, jk);
			ao = mix(ao, ao2, jk);
		}
		vec3 t = tint * mix(vec3(1.0), tint_top, smoothstep(top_from - 0.4 * max(top_blend, 0.01), top_from + 0.6 * max(top_blend, 0.01), v_h));
		t *= mix(tint_base, vec3(1.0), smoothstep(base_to * 0.3, base_to, v_h));
		dbg_s0 = c;
		dbg_t = t;
		c *= t;
		dbg_s1 = c;
		// молодая кора: гладкая, ровного цвета, с чечевичками (по радиусу коры: у стыка — как у родителя, без скачка)
		float young = 1.0 - smoothstep(young_r.x, young_r.y * mix(1.6, 1.0, tree_age), v_r);
		c *= mix(vec3(1.0), twig_tint, smoothstep(0.2, 0.8, young));
		float lent = step(0.93, b_noise3(v_rest * vec3(90.0, 30.0, 90.0)));
		vec3 yc = young_color * (0.9 + 0.2 * b_noise3(v_rest * 6.0)) * (1.0 + 0.35 * lent);
		c = mix(c, yc, young);
		dbg_s2 = c;
		float bump_k = 1.0 - 0.8 * young;
		rough = mix(rough, 0.55, young);
		c = mix(c, c * dead_tint * 1.3, clamp(max(v_dead, dead), 0.0, 1.0));
		dbg_s3 = c;
		float lum = dot(c, vec3(0.3, 0.55, 0.15));
		float nz = b_noise3(v_rest * 2.2) * 0.65 + b_noise3(v_rest * 7.0) * 0.35;
		// волокна: полосы вдоль поля — шум, сжатый вдоль волокон
		vec3 q = v_rest - al * dot(v_rest, al) * 0.93;
		float fib = b_noise3(q * 60.0) * 0.6 + b_noise3(q * 160.0) * 0.4;
		vec3 wood = wood_color * mix(1.3, 0.85, tree_age) * (0.75 + 0.45 * fib);
		wood = mix(wood, wood * vec3(0.52, 0.5, 0.47), rot_k * 0.85);   // трухлявая — серее и темнее
		vec3 inner = inner_color * mix(1.2, 0.9, tree_age) * (0.9 + 0.2 * fib);
		inner = mix(inner, inner * vec3(0.55, 0.5, 0.45), rot_k * 0.8);
		// кора отваливается: край пятна — луб (под корой), середина — волокна
		float pk = max(rot_k * 0.4, peel_k * 0.35);
		if (pk > 0.0) {
			float th = 1.0 - pk;
			float peel = smoothstep(th, th + 0.04, nz) * mix(0.5, 1.0, clamp(v_dead, 0.0, 1.0)) * (1.0 - young * 0.7);
			float deep = smoothstep(th + 0.06, th + 0.16, nz);
			vec3 under = mix(inner, wood, deep);
			c = mix(c, under, peel);
			rough = mix(rough, mix(0.7, 0.95, deep), peel);
			bump_k *= 1.0 - 0.7 * peel;
		}
		c = mix(c, c * vec3(0.7, 0.62, 0.52), rot_k * 0.4);
		dbg_s4 = c;
		// стык: складки коры кольцами вокруг оси ветви — лёгкий рельеф и тень в бороздах поверх общей текстуры
		if (jk > 0.01) {
			// складки — кольцами вокруг своей оси ветви (al), у самого стыка
			float along_j = dot(v_rest, al);
			vec3 q2 = v_rest + al * along_j * 2.5;
			float ridge = 1.0 - abs(2.0 * (b_noise3(q2 * 6.0) * 0.7 + b_noise3(q2 * 15.0 + 3.0) * 0.3) - 1.0);
			float e = 0.01;
			vec3 q3 = q2 + al * (e * 3.5);
			float rr = 1.0 - abs(2.0 * (b_noise3(q3 * 6.0) * 0.7 + b_noise3(q3 * 15.0 + 3.0) * 0.3) - 1.0);
			float k = smoothstep(0.5, 1.0, jk) * 0.5;
			c *= mix(1.0, 0.7 + 0.45 * ridge, k);
			pert += al * (rr - ridge) / e * 0.003 * k;
			ao = mix(ao, ao * (0.75 + 0.25 * ridge), k);
		}
		// мох: на верхних сторонах, у комля (и по стволу вверх — тем выше, чем больше мха), с теневой стороны
		float ma = clamp(moss * bark_fx.x + 0.1 * max(bark_fx.x - 1.0, 0.0), 0.0, 2.0);
		float north = smoothstep(-0.2, 0.7, dot(normalize(v_rn), normalize(vec3(-0.3, 0.0, -1.0))));
		float base_zone = 1.0 - smoothstep(0.0, 0.08 + 0.25 * clamp(ma, 0.0, 1.5), v_h);
		float region = max(smoothstep(0.15, 0.75, v_up) * (0.35 + 0.65 * max(v_soil, 1.0 - smoothstep(0.0, 0.25, v_h))),
			max(base_zone, v_soil) * (0.55 + 0.45 * north));
		region = max(region, north * 0.45 * smoothstep(0.6, 1.6, ma));
		float mk = ma > 0.001 ? smoothstep(0.35, 0.65, region * (0.4 + nz) * min(1.8, 0.45 + 1.4 * ma)) : 0.0;
		c = mix(c, moss_color * (0.55 + 0.45 * b_noise3(v_rest * 30.0)), mk);
		dbg_s5 = c;
		// лишайник: корочки по всей поверхности (больше на ветвях и с одной стороны), листоватые пятна, жёлтые точки
		float lich = bark_fx.y;
		if (lich > 0.0) {
			float ln = b_noise3(v_rest * 5.0) * 0.6 + b_noise3(v_rest * 17.0) * 0.4;
			float side = 0.6 + 0.4 * dot(normalize(v_rn), normalize(vec3(-0.5, 0.3, 0.8)));
			float lk = smoothstep(1.0 - lich * 0.65 * side, 1.04 - lich * 0.65 * side, ln) * (1.0 - mk);
			float ring = smoothstep(0.0, 0.05, abs(fract(ln * 9.0) - 0.5) - 0.3);
			vec3 lc = mix(lichen_color, lichen_color2, step(0.75, b_noise3(v_rest * 11.0 + 7.0)) * 0.8);
			c = mix(c, lc * (0.8 + 0.25 * ring), lk);
			rough = mix(rough, 0.95, lk);
			bump_k *= 1.0 - 0.4 * lk;
		}
		// земля на корнях и у комля (снизу больше)
		c = mix(c, soil_color * (0.8 + 0.4 * nz), v_soil * (1.0 - mk) * mix(0.9, 0.45, clamp(v_up, 0.0, 1.0)));
		dbg_s6 = c;
		// сгоревшее: нагар — до char_h, неровно; трещины-«крокодил»
		if (char_k > 0.0) {
			float ch = char_k * (1.0 - smoothstep(char_h - 0.08, char_h + 0.06, v_h + (nz - 0.5) * 0.25));
			vec3 cc = vec3(0.022, 0.02, 0.018) * (0.5 + 2.0 * lum) + vec3(0.02) * step(0.62, b_noise3(v_rest * vec3(9.0, 3.0, 9.0)));
			c = mix(c, cc, ch);
			rough = mix(rough, 0.6, ch);
		}
		// повреждения: свежие — содранная кора, светлая влажная древесина, задиры поперёк; старые — тёмная рана,
		// серая древесина, валик наплыва по краю (без мха внутри)
		float spec_add = 0.0;
		float along = dot(v_rest, al);
		vec3 perp = v_rest - al * along;
		if (bark_fx2.x > 0.0 || bark_fx2.y > 0.0) {
			float wn = b_noise3(v_rest * vec3(3.0, 1.2, 3.0) + 31.0) * 0.7 + b_noise3(v_rest * 9.0 + 5.0) * 0.3;
			// полосы коры, содранные вдоль волокон
			float wn2 = b_noise3(vec3(perp.x * 6.0, along * 0.8, perp.z * 6.0) + 17.0);
			float fresh = smoothstep(1.0 - bark_fx2.x * 0.3, 1.02 - bark_fx2.x * 0.3, wn * 0.55 + wn2 * 0.45) * (1.0 - young * 0.5);
			// задиры (когти, техника): короткие полосы поперёк волокон
			float scr = smoothstep(0.82, 0.9, b_noise3(vec3(along * 40.0, perp.x * 3.0, perp.z * 3.0)))
				* smoothstep(0.55, 0.7, b_noise3(v_rest * 1.5 + 3.0)) * bark_fx2.x;
			fresh = max(fresh, scr);
			float wo = b_noise3(v_rest * vec3(2.5, 1.0, 2.5) + 71.0) * 0.7 + b_noise3(v_rest * 8.0 + 9.0) * 0.3;
			float th = 1.0 - bark_fx2.y * 0.5;
			float old = smoothstep(th, th + 0.02, wo);
			float lip = smoothstep(th - 0.08, th, wo) * (1.0 - old);
			c = mix(c, c * 0.55, lip * 0.8);
			bump_k *= 1.0 + lip * 2.0;
			vec3 oldc = mix(wood, vec3(0.2, 0.19, 0.17), 0.6) * (0.65 + 0.4 * fib);
			c = mix(c, oldc, old);
			rough = mix(rough, 0.9, old);
			vec3 fc = wound_color * mix(1.1, 0.9, tree_age) * (0.8 + 0.3 * fib);
			c = mix(c, fc, fresh);
			rough = mix(rough, 0.45, fresh);
			spec_add += 0.15 * fresh;
			bump_k *= 1.0 - 0.6 * max(fresh, old);
		}
		// смола: свежая — янтарные блестящие капли и потёки вниз (от ран и сучков), засохшая — матовая светлая корка
		float rf = bark_fx.z;
		float ro = bark_fx.w;
		if (rf > 0.0 || ro > 0.0) {
			float src = b_noise3(v_rest * vec3(4.0, 1.5, 4.0) + 13.0);
			// потёки: шум, вытянутый вдоль ствола (вниз от места), с каплями
			float drip = b_noise3(vec3(perp.x * 14.0, along * 0.9, perp.z * 14.0) + 3.0);
			float blob = b_noise3(v_rest * 26.0 + 1.0);
			float rmask = smoothstep(0.84 - 0.12 * max(rf, ro), 0.9 - 0.12 * max(rf, ro), drip * 0.6 + src * 0.5) * (1.0 - young * 0.6);
			rmask = max(rmask, smoothstep(0.86, 0.9, blob * 0.5 + src * 0.6));
			float fresh_r = rmask * smoothstep(1.0 - rf, 1.04 - rf, src * 0.5 + 0.5);
			float dry_r = rmask * smoothstep(1.0 - ro, 1.04 - ro, b_noise3(v_rest * 3.0 + 41.0) * 0.5 + 0.5) * (1.0 - fresh_r);
			c = mix(c, resin_dry_color * (0.85 + 0.2 * blob), dry_r);
			rough = mix(rough, 0.8, dry_r);
			c = mix(c, resin_color * (0.6 + 0.5 * blob), fresh_r);
			rough = mix(rough, 0.08, fresh_r);
			spec_add += 0.5 * fresh_r;
			bump_k *= 1.0 - 0.8 * fresh_r;
		}
		// дупло и полая вершина (затенение генератора < 0.45): внутри волокна, темнеет и при прямом солнце
		float cav = smoothstep(0.03, 0.45, v_ao);
		c = mix(wood * 0.6, c, smoothstep(0.0, 0.6, cav));
		c *= mix(0.08, 1.0, cav);
		// снег (погода, TerraSnow): на верхней стороне ветвей и в щелях коры; в дупле — нет
		if (snow_amount > 0.001) {
			vec3 wp_s = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
			vec3 nw_s = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
			float sn = snow_on(snow_amount, nw_s, 0.35 + 0.3 * b_noise3(v_rest * 9.0), wp_s) * cav;
			c = mix(c, snow_color.rgb, sn);
			rough = mix(rough, 0.62, sn);
			bump_k *= 1.0 - 0.7 * sn;
		}
		// VP11: самозатенение коры — в щелях под мхом, снегом, в дупле слабее
		pom_sh = mix(1.0, pom_sh, cav * (1.0 - mk));
#ifndef TERRA_E16
		// стоковый Godot: тень солнца из шейдера не умножить — темнее доля цвета от прямого солнца (приближение: и в
		// тени крон щели темнеют на эту долю)
		if (pom_sh < 1.0) {
			c *= mix(1.0, pom_sh, bark_pom.w * smoothstep(0.0, 0.3, dot(normalize(v_sun), normalize(v_rn))));
		}
#endif
		dbg_s7 = c;
		ALBEDO = c;
		imp_a = c;
	ALBEDO *= terra_cloud_albedo_view(VERTEX, NORMAL, INV_VIEW_MATRIX);   // CL3: тени облаков
		ROUGHNESS = mix(1.0, rough, cav);
		SPECULAR = (0.5 + spec_add) * cav;
		{
			// 14.11: мокрая кора — пористая: темнеет сильно, плёнка в щелях и на гладком; с движком — не под крышей
			float wl = plant_wet_amount((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz) * TERRA_SKY_OPEN;
			vec3 wc = ALBEDO;
			float wr = ROUGHNESS;
			float ws = SPECULAR;
			plant_wet(wl, 0.55, wc, wr, ws);
			ALBEDO = wc;
			ROUGHNESS = wr;
			SPECULAR = ws;
		}
		AO = ao * mix(0.5, 1.0, v_ao);
		AO_LIGHT_AFFECT = 0.4;
		vec3 pv = (VIEW_MATRIX * MODEL_MATRIX * vec4(pert, 0.0)).xyz;
		NORMAL = normalize(NORMAL + pv * bump * bump_k * cav);
	}
#ifdef TERRA_E16
	// VP11, сборка Mariner (E16): самозатенение коры — множитель тени первого направленного света
	MAIN_LIGHT_SHADOW = pom_sh;
#endif
	// FL1 / FL2: под пологом — рассеянный × видимость неба, солнце сквозь кроны дальше карт теней
	{
		vec3 cl = terra_canopy_light(VERTEX, NORMAL, INV_VIEW_MATRIX, MODEL_MATRIX[3].y, CAMERA_POSITION_WORLD, AO, AO_LIGHT_AFFECT, terra_leaf_fill.z);
		ALBEDO *= cl.x;
		AO = cl.y;
		AO_LIGHT_AFFECT = cl.z;
	}
	// 28.11 (замер чёрных стволов, veg_bench ADV bark_dbg): 1 — серая кора 0.5 без своего AO (чистый свет сцены),
	// 2 — AO шейдера как свечение, 3 — итоговое альбедо как свечение, 4 — какой шейдер рисует (vec3(1.0, 0.0, 0.0))
	if (terra_bark_dbg > 0.5) {
		vec3 dbg_a = ALBEDO;
		float dbg_ao = AO;
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		if (terra_bark_dbg < 1.5) {
			ALBEDO = vec3(0.5);
			AO = 1.0;
			AO_LIGHT_AFFECT = 0.0;
		} else {
			ALBEDO = vec3(0.0);
			AO = 1.0;
			EMISSION = terra_bark_dbg < 2.5 ? vec3(dbg_ao) : (terra_bark_dbg < 3.5 ? dbg_a : (terra_bark_dbg < 4.5 ? vec3(1.0, 0.0, 0.0) : vec3(v_ao, clamp(v_dead, 0.0, 2.0) * 0.5, v_rock > 0.5 ? 1.0 : v_lvl)));
			if (terra_bark_dbg > 5.5) {
				float dbg_u = clamp((FRAGCOORD.x / VIEWPORT_SIZE.x - 0.21) / 0.45, 0.0, 0.999) * 8.0;
				int dbg_i = int(dbg_u);
				EMISSION = dbg_i == 0 ? dbg_s0 : (dbg_i == 1 ? dbg_s1 : (dbg_i == 2 ? dbg_s2 : (dbg_i == 3 ? dbg_s3 : (dbg_i == 4 ? dbg_s4 : (dbg_i == 5 ? dbg_s5 : (dbg_i == 6 ? dbg_s6 : dbg_s7))))));
				if (terra_bark_dbg > 6.5) {
					// 7: оттенки породы полосами — общий, верхний, комлевой, base_to × 5, доля высоты, высота / 30 м, итог t, текстура
					EMISSION = dbg_i == 0 ? tint : (dbg_i == 1 ? tint_top : (dbg_i == 2 ? tint_base : (dbg_i == 3 ? vec3(base_to * 5.0) : (dbg_i == 4 ? vec3(v_h, v_h < 0.0 ? 1.0 : 0.0, v_h != v_h ? 1.0 : 0.0) : (dbg_i == 5 ? vec3(plant_height / 30.0) : (dbg_i == 6 ? dbg_t : dbg_s0))))));
				}
				if (fract(dbg_u) < 0.03) {
					EMISSION = vec3(1.0);
				}
			}   // 5: затенение генератора, мёртвое, камень / уровень побега
		}
	}
	if (v_burn > -0.5) {     // 13.11: огонь — кора чернеет, по трещинам тлеют угли (полоса за фронтом), потом — зола
		float bw = max(burn_b.x, 0.1);
		float ch = smoothstep(-0.3, bw * 0.8, v_burn);
		ALBEDO = mix(ALBEDO, vec3(0.03, 0.025, 0.02), ch * 0.95);
		ROUGHNESS = mix(ROUGHNESS, 1.0, ch);
		vec3 bp = (inverse(MODEL_MATRIX) * (INV_VIEW_MATRIX * vec4(VERTEX, 1.0))).xyz;     // точка коры в осях растения
		float n = plant_vnoise3(bp * vec3(9.0, 3.0, 9.0)) * 0.65 + plant_vnoise3(bp * 23.0) * 0.35;
		float cr = smoothstep(0.52, 0.8, n);
		float hot = smoothstep(0.0, 0.25, v_burn) * (1.0 - smoothstep(bw * 1.5, bw * 4.0, v_burn));
		float fl = 0.75 + 0.25 * sin(burn_b.y * 6.0 + n * 20.0);
		EMISSION += plant_fire_col(cr) * cr * hot * fl * 3.0;
		ALBEDO = mix(ALBEDO, vec3(0.12, 0.115, 0.11), smoothstep(bw * 4.0, bw * 7.0, v_burn) * (1.0 - cr) * 0.4);   // зола
	}
	if (imp_bake > 0) {
		EMISSION = imp_bake_emit(imp_a, NORMAL, INV_VIEW_MATRIX, MODEL_MATRIX, v_ao, 0.0, 0.0);
		ALBEDO = vec3(0.0);
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		AO = 1.0;
	}
}
