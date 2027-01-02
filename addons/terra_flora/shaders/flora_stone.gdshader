shader_type spatial;
// Камень — потребитель проекта материала (flora_surface.gdshaderinc): три проекции в осях камня, развёртка не нужна.
// Форма (генератор TerraFlora.rock_generate) сообщает в COLOR: r — глубина пор, g — свежий скол, b — пятно
// выветривания, a — открытость. По ним и по нормали — состояния материала: скол, окисная корка, мох; погода — от
// TerraWeather. Перенесено из старой Terra (terra_rock.gdshader).

render_mode cull_back, depth_draw_opaque;

#include "res://addons/terra_flora/shaders/flora_lod.gdshaderinc"
#include "res://addons/terra_flora/shaders/flora_surface.gdshaderinc"

uniform vec3 stone_offset = vec3(0.0);                 // место узора: у каждого камня своё
uniform vec3 stone_tone = vec3(1.0);                   // и свой лёгкий оттенок
uniform float chips = 1.0;
uniform float oxide = 0.0;
uniform float moss = 0.0;
uniform float pore_dark = 0.5;
uniform vec3 plain_color : source_color = vec3(0.45, 0.43, 0.41);
uniform vec3 oxide_color : source_color = vec3(0.34, 0.15, 0.06);
uniform vec3 moss_color : source_color = vec3(0.34, 0.43, 0.17);

varying vec3 v_obj;
varying vec3 v_nobj;
varying vec4 v_attr;
varying vec3 v_world;

varying flat vec2 v_lod;              // доля пикселей этого уровня детализации

void vertex() {
	v_obj = VERTEX;
	v_nobj = NORMAL;
	v_attr = COLOR;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_lod = lod_share(distance(NODE_POSITION_WORLD, MAIN_CAM_INV_VIEW_MATRIX[3].xyz), IN_SHADOW_PASS);
	if (min(v_lod.x, v_lod.y) <= 0.0) {
		VERTEX = vec3(0.0);                // уровень не виден — треугольников нет
	}
}

void fragment() {
	if (lod_gone(v_lod, FRAGCOORD.xy)) {
		discard;
	}
	vec3 p = v_obj;
	vec3 px3 = dFdx(p);
	vec3 py3 = dFdy(p);
	vec3 n0 = normalize(v_nobj);
	vec3 ng = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float px = max(length(dFdx(v_world)), length(dFdy(v_world)));
	float depth = v_attr.r;
	float open = v_attr.a;
	TerraWx x = prop_weather(v_world, ng, CAMERA_POSITION_WORLD, px);
	float nz = prop_noise3(p * 5.0 + stone_offset) * 0.6 + prop_noise3(p * 17.0 + stone_offset) * 0.4;
	float chip = clamp(v_attr.g * chips, 0.0, 1.0);
	float ox = clamp(oxide * 1.4 * smoothstep(0.35, 0.8, v_attr.b + 0.35 * (nz - 0.5)) * (1.0 - chip * 0.85) * (1.0 - depth * 0.6), 0.0, 1.0);
	// мох: сверху и с теневой стороны (север — −Z), в углублениях; не на свежем сколе
	float north = smoothstep(-0.2, 0.7, dot(ng, normalize(vec3(-0.3, 0.0, -1.0))));
	float mossy = moss > 0.001 ? clamp(moss * (smoothstep(-0.1, 0.8, ng.y) + 0.45 * north) * (0.55 + 0.9 * nz) * (1.0 - 0.6 * chip), 0.0, 1.0) : 0.0;

	vec3 col = plain_color * (0.8 + 0.4 * nz);
	float rough = 0.85;
	float ao = 1.0;
	float mh = 0.5;
	float spec = 0.45;
	vec3 nd = vec3(0.0);
	TerraOwn own = prop_own_none();
	if (prop_on) {
		PropSurf s = prop_none();
		vec3 w = pow(abs(n0), vec3(5.0));
		w /= w.x + w.y + w.z;
		w = max(w - 0.06, vec3(0.0));
		w /= w.x + w.y + w.z;
		vec4 la = vec4(0.0);
		vec4 lb = vec4(ox, chip, mossy, 0.0);
		vec3 q = p + stone_offset;
		vec2 t = 1.0 / prop_tile;
		if (w.x > 0.0) {
			prop_plane(q.zy * t, px3.zy * t, py3.zy * t, vec3(0.0, 0.0, 1.0), vec3(0.0, 1.0, 0.0), w.x, la, lb, x, s, own);
		}
		if (w.y > 0.0) {
			prop_plane(q.xz * t, px3.xz * t, py3.xz * t, vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0), w.y, la, lb, x, s, own);
		}
		if (w.z > 0.0) {
			prop_plane(q.xy * t, px3.xy * t, py3.xy * t, vec3(1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0), w.z, la, lb, x, s, own);
		}
		prop_own_done(own);
		col = prop_tinted(s);
		rough = s.rough;
		ao = s.ao;
		mh = s.h;
		nd = s.nd;
	}
	if (!prop_on || prop_st_slot[PROP_OXIDE] < 0) {
		col = mix(col, oxide_color * (0.7 + 0.6 * nz), ox * 0.85);
	}
	if (!prop_on || prop_st_slot[PROP_MOSS] < 0) {
		float mk = smoothstep(0.35, 0.6, mossy);
		col = mix(col, moss_color * (0.55 + 0.45 * prop_noise3(p * 60.0)), mk);
		rough = mix(rough, 0.95, mk);
	}
	col *= stone_tone * (1.0 - pore_dark * depth);
	mat3 to_world = mat3(normalize(MODEL_MATRIX[0].xyz), normalize(MODEL_MATRIX[1].xyz), normalize(MODEL_MATRIX[2].xyz));
	own.snd = to_world * own.snd;
	vec3 n = prop_normal(ng, to_world * nd);
	terra_states(x, own, v_world, px, ng, normalize(CAMERA_POSITION_WORLD - v_world), mh, prop_on ? prop_poro : 0.5, col, rough, ao, spec, n);
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = spec;
	AO = mix(1.0, ao * open, 0.85);
	AO_LIGHT_AFFECT = 0.6;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
