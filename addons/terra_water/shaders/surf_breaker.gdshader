shader_type spatial;
// Этап 2 обрушения: язык ныряющей прибойной волны (SurfZone). Вода прибоя (склон, бор, пена) - в шейдере моря
// (surf.gdshaderinc, правка 31.10); здесь - только струя: K точек дуги записи от гребня до конца окна впереди
// струи (tools/ocean/bake_surf.py), сплошной полосой вдоль линии прибоя. Точки, не помеченные как язык (лежат на
// воде), - на 0.15 H_b под поле высот воды, и пиксели между ними отбрасываются: язык выходит из склона, стыка нет.
// VERTEX: x - номер среза, y - точка дуги. Шторм (хаос) - языка нет.
render_mode world_vertex_coords, cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

#include "res://addons/terra_water/shaders/surf.gdshaderinc"

uniform sampler2DArray surf_lip : filter_linear, repeat_disable;
uniform float ocean_time = 0.0;
uniform float sea_level = 0.0;
uniform vec3 deep_color : source_color = vec3(0.0, 0.03, 0.085);
uniform vec3 scatter_color : source_color = vec3(0.0, 0.2, 0.34);
uniform vec3 foam_color : source_color = vec3(0.82, 0.87, 0.9);
uniform vec3 sun_dir = vec3(0.3, 0.5, -0.8);
uniform vec3 sun_color = vec3(1.0);
uniform float water_roughness = 0.15;
uniform sampler2D foam_tex : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform vec3 fx_amb_col = vec3(0.5, 0.55, 0.6);   // Terra: свет неба - от TerraOcean.light_params (не глобальная униформа)

varying float v_foam;
varying float v_lab;
varying vec2 v_p;
varying float v_age;     // SB1.1: 0..1 - от выброса струи до касания (к концу рвётся в пену)
varying float v_end;     // SB1.1: 0..1 - у концов куска линии / плеч пика (рвётся с краёв)

vec4 lip_at(float j, float f, int li) {
	return textureLod(surf_lip, vec3((j + 0.5) / surf_dim.z, (f + 0.5) / surf_dim.y, float(li)), 0.0);
}

void vertex() {
	int s = int(VERTEX.x + 0.5);
	float j = VERTEX.y;
	SurfSec S = surf_sec_mix(s, -1, 0.0);
	float psi = surf_psi(S, ocean_time);      // SB1: часы по полю фазы с рефракцией (SB1.1: с пиками)
	float n = floor(psi);
	float tau = (psi - n) * S.T;
	float pk = surf_peak(S, ocean_time);
	// SB1.1 (видео 05.11: язык - прямые жёсткие плиты с обрубленными концами): к концам куска язык сжимается в
	// гребень (размер x вес), у плеч пиков - меньше
	float ew = smoothstep(0.0, 1.0, S.edge);
	float ls = S.hb * surf_amp(n, S.pw, S.T, pk) * mix(0.15, 1.0, S.edge);
	float ts = sqrt(ls / SURF_G);
	int li = int(max(S.rec, 0.0) + 0.5);
	vec4 ra = surf_ra[li];
	float fdt = ra.x * ts;
	float fmax = ra.w - 1.0;
	float f = tau / fdt;
	float vis = S.rec >= 0.0 && f < fmax ? (1.0 - S.chaos) * smoothstep(0.3 * fmax, 0.45 * fmax, f) * step(0.02, ew) : 0.0;
	float fc = clamp(f, 0.0, fmax);
	vec4 r = lip_at(j, fc, li);
	vec4 rm = lip_at(max(j - 1.0, 0.0), fc, li);
	vec4 rp = lip_at(min(j + 1.0, surf_dim.z - 1.0), fc, li);
	float lab = r.w * vis;
	float hy = surf_hf_at(r.x, fc, li);
	// SB1.3 (скриншот: вертикальные панели под гребнем): скрытые точки - под самой водой, а не на -ls (квад между
	// видимой и скрытой точкой был стеной в высоту волны)
	float y = vis > 0.0 ? mix(hy - 0.15, r.y, lab) : hy - 0.3;
	vec2 xz = S.p + S.sh * (r.x * ls);
	// по высоте и вперёд от вершины гребня - сжатие к концам (ниже воды - как у моря)
	VERTEX = vec3(xz.x, sea_level + y * ls * mix(0.6, 1.0, ew), xz.y);
	v_age = clamp((f / fmax - 0.45) / 0.55, 0.0, 1.0);
	v_end = 1.0 - ew * smoothstep(-0.6, 0.2, pk);
	vec2 t2 = rp.xy - rm.xy;
	vec2 n2 = normalize(vec2(-t2.y, t2.x) + vec2(0.0, 1e-5));
	NORMAL = normalize(vec3(S.sh.x * n2.x, n2.y, S.sh.y * n2.x));
	v_foam = r.z * lab;
	v_lab = lab;
	v_p = xz;
}

void fragment() {
	// SB1.1: край языка рваный (было - ровный обрез по v_lab 0.5), к касанию и к концам струя рвётся в клочья
	// SB4: рисунок рваного края крупнее (мелкий давал серые «осколки стекла»)
	float pat = texture(foam_tex, v_p / 9.0).r;
	float pat2 = texture(foam_tex, v_p / 3.4 + vec2(0.37, 0.61)).r;
	float rag = 0.5 * pat + 0.5 * pat2;
	float cut = 0.5 + 0.35 * max(rag - 0.5, 0.0) + 0.45 * max(v_age * v_age, v_end);   // SB1.3: не ниже 0.5
	if (v_lab < cut) {
		discard;
	}
	// пена струи - рисунок пены моря (кучки), край мягкий; SB1.1 - белеет к касанию (струя насыщается воздухом)
	float fo = smoothstep(0.1, 0.6, v_foam + (pat - 0.5) * 0.4);
	fo = max(fo, smoothstep(0.0, 0.7, v_age + 0.3 * v_end) * (0.55 + 0.45 * pat2));
	// SB4: у рваного края струя - брызги и пена (край - белый, а не срез воды)
	fo = max(fo, 1.0 - smoothstep(cut, cut + 0.14, v_lab));
	vec3 water = deep_color + scatter_color * 1.1 + fx_amb_col * scatter_color * 0.5;
	ALBEDO = mix(water, foam_color, fo);
	ROUGHNESS = mix(water_roughness, 0.85, fo);
	SPECULAR = 0.5;
	// тонкая струя против солнца - бирюзовый просвет
	vec3 vdir = normalize((INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz);
	float back = pow(max(dot(vdir, normalize(sun_dir)), 0.0), 3.0);
	// SB4: тонкий лист воды светится и рассеянным светом неба (бирюзовый, а не серый), против солнца - ярче
	EMISSION = scatter_color * (sun_color * back * 0.8 + fx_amb_col * 0.7) * (1.0 - fo);
}
