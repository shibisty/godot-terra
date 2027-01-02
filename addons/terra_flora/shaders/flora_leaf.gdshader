shader_type spatial;
// Листва и хвоя — карточки. Форма листа, жилки и объём — из атласа породы (генератор), всё остальное — цвет, глянец,
// весна, осень, увядание, вода, иней, снег — из проекта материала (flora_surface.gdshaderinc). Состояния у каждого
// листа свои: распускается, желтеет и опадает он в свой срок. Перенесено из старой Terra (terra_plant_leaf.gdshader).
// COLOR.b — здоровье листа (1 — живой, 0 — мёртвый), COLOR.a — затенение внутри кроны.

render_mode cull_disabled, depth_draw_opaque;

#include "res://addons/terra_flora/shaders/flora_lod.gdshaderinc"
#include "res://addons/terra_flora/shaders/flora_surface.gdshaderinc"
#include "res://addons/terra_flora/shaders/flora_plant.gdshaderinc"

uniform sampler2D leaf_tex : filter_linear_mipmap_anisotropic, repeat_disable;       // RG — серый рисунок, A — силуэт, B — он же без поправки мипов
uniform sampler2D leaf_nrm : hint_normal, filter_linear_mipmap, repeat_disable;
uniform float leaf_bump = 0.7;
uniform vec2 leaf_card = vec2(0.2);                    // карточка поперёк и вдоль, м: размер рисунка материала на листе
uniform float translucency = 0.45;
uniform float burnt = 0.0;
uniform float herb_dry = 1.0;                         // сухие листья среди лета: у злаков есть всегда, у прочих — только у больных
// цвета общих формул — для состояний, которых у материала нет
uniform vec3 color_live : source_color = vec3(0.37, 0.5, 0.19);
uniform vec3 color_dry : source_color = vec3(0.77, 0.6, 0.18);
uniform vec3 color_autumn : source_color = vec3(0.78, 0.55, 0.16);
uniform vec3 color_spring : source_color = vec3(0.55, 0.7, 0.25);
// разброс цвета: на лист и на ветку
uniform float hue_var = 0.03;
uniform float val_var = 0.15;
uniform float branch_var = 0.5;
uniform float sun_shade = 0.5;                         // листья света (снаружи) и тени (внутри кроны)
uniform float under_light = 0.25;                      // низ листа светлее и матовее
// дальние LOD листопадных: без листьев часть карточек — голые веточки (тонких побегов там нет)
uniform bool winter_twigs = false;
uniform sampler2D twig_tex : filter_linear_mipmap, repeat_disable;      // каждый мип-уровень нарисован заново
uniform float twig_cover[7];                           // доля закрытого на карточке по мип-уровням
uniform vec3 twig_color : source_color = vec3(0.36, 0.3, 0.26);
uniform float twig_keep = 1.0;

varying float v_ao;
varying float v_leaf;                 // зерно листа
varying vec4 v_life;                  // −, молодой, мёртвый, осень
varying float v_on;                   // на ветке (1) или опал (0)
varying vec2 v_tone;
varying vec3 v_world;


void vertex() {
	float far = distance(NODE_POSITION_WORLD, MAIN_CAM_INV_VIEW_MATRIX[3].xyz);
	float time = flora_time;
	vec4 hg = vec4(1.0);
	if (herb) {
		hg = herb_grow(NODE_POSITION_WORLD, far, lod_range.y);
		time = herb_time(time, NODE_POSITION_WORLD);
	}
	vec3 at = CUSTOM1.xyz;
	v_ao = COLOR.a;
	v_leaf = plant_hash(at + vec3(9.7));
	float h = plant_hash(at);
	float hb = plant_hash(CUSTOM0.xyz + vec3(7.1));
	float hb2 = plant_hash(floor(at * 1.7) + vec3(3.3));
	v_tone = (mix(vec2(h, v_leaf), vec2(hb, hb2), branch_var) * 2.0 - 1.0) * vec2(hue_var, val_var);
	v_life = vec4(0.0, 0.0, 1.0 - smoothstep(0.2, 0.85, COLOR.b), 0.0);
	v_on = 1.0;
	if (herb) {
		// лист отрастает и сохнет в свой срок; сухой прошлогодний стоит, пока его не сменит зелёный
		float place = herb_place(NODE_POSITION_WORLD);
		h = fract(h + place);
		v_leaf = fract(v_leaf + place);
		v_tone = (mix(vec2(h, v_leaf), vec2(place, fract(place * 7.3)), branch_var) * 2.0 - 1.0) * vec2(hue_var, val_var);
		v_life.z *= herb_dry;
		if (!evergreen) {
			v_life.y = 1.0 - smoothstep(leaf_out.y, leaf_out.y + 0.08, season);
			float a0 = mix(autumn.x, autumn.y, h);
			v_life.w = max(smoothstep(a0, a0 + 0.05, season), 1.0 - smoothstep(h * 0.8, h * 0.8 + 0.2, hg.w));
		}
	} else if (!evergreen) {
		// каждый лист — в свой срок: распускание, желтизна, опадает (сжимается к черешку)
		float fall_t = mix(leaf_fall.x, leaf_fall.y, h);
		v_on = smoothstep(leaf_out.x + h * 0.02, leaf_out.y + h * 0.03, season) * (1.0 - smoothstep(fall_t, fall_t + 0.01, season));
		v_life.y = 1.0 - smoothstep(leaf_out.y, leaf_out.y + 0.06, season);
		float a0 = mix(autumn.x, autumn.y, h * 0.8);
		v_life.w = smoothstep(a0, a0 + 0.04, season);
		if (!winter_twigs || v_leaf > twig_keep) {
			VERTEX = at + (VERTEX - at) * v_on;
		}
	}
	VERTEX *= hg.xyz;
	vec3 root = CUSTOM1.xyz * hg.xyz;
	plant_swap(VERTEX, root, CUSTOM0.xyz * hg.xyz, COLOR.g, lod_share(far, IN_SHADOW_PASS), NODE_POSITION_WORLD);
	plant_deform_rigid(VERTEX, NORMAL, plant_wind_dir(MODEL_MATRIX), 1.0, COLOR, UV2, CUSTOM0, vec4(root, CUSTOM1.w), time, plant_lod >= 1 || (IN_SHADOW_PASS && !herb));
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// Закрыт ли пиксель: вблизи — силуэт по порогу. Вдали лист мельче пикселя, и порог слепил бы карточку в пластину —
// там пиксель закрыт с вероятностью, равной доле закрытого в нём; точки держатся за карточку и не мельтешат
// (from — уровни мипов, между которыми идёт замена; у веточек позже: точками линия не читается)
// (Wyman, McGuire 2017, hashed alpha testing).
bool leaf_open(vec4 t, vec2 texel, vec2 dx, vec2 dy, float seed, vec2 from) {
	float lod = 0.5 * log2(max(max(dot(dx, dx), dot(dy, dy)), 1e-8));
	float soft = smoothstep(from.x, from.y, lod);
	float h = hash2(floor(texel * exp2(-max(floor(lod + 0.5), 0.0))) + floor(seed * 4096.0) * vec2(17.0, 59.0));
	return mix(t.a, t.b, soft) >= mix(0.5, 0.04 + 0.92 * h, soft);
}

void fragment() {
	float fine = 1.0 - smoothstep(0.003, 0.025, length(fwidth(v_world)));      // лист крупнее нескольких пикселей
	vec3 face = normalize(cross(dFdx(v_world), dFdy(v_world)));                 // грань карточки, мир
	vec2 udx = dFdx(UV);
	vec2 udy = dFdy(UV);
	// рисунок материала на листе: у каждого листа — своё место плитки
	vec2 luv = UV * 2.0 * leaf_card / prop_tile;
	vec2 ldx = dFdx(luv);
	vec2 ldy = dFdy(luv);
	float px = max(length(dFdx(v_world)), length(dFdy(v_world)));
	if (winter_twigs && v_on < 0.5) {
		// уровень — целый: между двумя рисунками штрих распался бы. Чем он гуще, тем меньше карточек с веточками
		vec2 size = vec2(textureSize(twig_tex, 0));
		float lod = 0.25 * log2(max(dot(udx * size, udx * size) * dot(udy * size, udy * size), 1e-8));
		int lv = clamp(int(floor(lod - 0.9 + fract(v_leaf * 31.7))), 0, 6);
		vec4 tw = textureLod(twig_tex, UV, float(lv));
		if (v_leaf > twig_keep * pow(twig_cover[0] / twig_cover[lv], 0.75) || tw.a < 0.5) {
			discard;
		}
		// снег лежит на веточках полосками сверху — издали это светлая примесь
		TerraWx x = prop_weather(v_world, vec3(0.0, 1.0, 0.0), CAMERA_POSITION_WORLD, px);
		float lying = 0.5 * x.s.w * smoothstep(0.35, 0.65, tw.r + (v_leaf - 0.5) * 0.4);
		ALBEDO = mix(twig_color * (0.8 + 0.4 * tw.r), vec3(0.75, 0.79, 0.85), lying);
		ROUGHNESS = 0.9;
		SPECULAR = 0.25;
		AO = mix(0.5, 1.0, v_ao);
	} else {
		vec4 leaf = texture(leaf_tex, UV);
		vec2 size = vec2(textureSize(leaf_tex, 0));
		if (!leaf_open(leaf, UV * size, udx * size, udy * size, v_leaf, vec2(0.5, 2.0))) {
			discard;
		}
		float lum = prop_linear(leaf.rgb).g / 0.35;            // жилки и тени рисунка вокруг 1
		bool under = !FRONT_FACING;
		if (dot(face, CAMERA_POSITION_WORLD - v_world) < 0.0) {
			face = -face;
		}
		if (herb) {
			under = face.y < -0.1;
		}
		// погода: дождь и снег ложатся на верх листа; внутри кроны их меньше
		// карточка — пучок листьев, часть их всегда смотрит вверх: наклон для погоды мягче наклона карточки
		vec3 up = normalize(mix(face, vec3(0.0, 1.0, 0.0), 0.5));
		TerraWx x = prop_weather(v_world, up, CAMERA_POSITION_WORLD, px);
		x.s *= vec4(under ? 0.5 : 1.0, 1.0, under ? 0.3 : 1.0, under ? 0.0 : 1.0) * mix(0.35, 1.0, smoothstep(0.1, 0.6, v_ao));
		vec4 lb = vec4(0.0, 0.0, 0.0, burnt);

		vec3 col = color_live;
		float rough = 0.55;
		float ao = 1.0;
		float mh = 0.5;
		float spec = 0.4;
		vec2 tilt = vec2(0.0);
		TerraOwn own = prop_own_none();
		if (prop_on) {
			PropSurf s = prop_none();
			prop_plane(luv + vec2(v_leaf * 7.0, fract(v_leaf * 13.7)), ldx, ldy, vec3(1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0), 1.0, v_life, lb, x, s, own);
			prop_own_done(own);
			col = prop_tinted(s);
			rough = s.rough;
			ao = s.ao;
			mh = s.h;
			tilt = s.nd.xy;
		}
		if (!prop_on || prop_st_slot[PROP_YOUNG] < 0) {
			col = mix(col, color_spring, v_life.y * 0.6);
		}
		if (!prop_on || prop_st_slot[PROP_DEAD] < 0) {
			col = mix(col, color_dry, v_life.z);
			rough = mix(rough, 0.85, v_life.z);
		}
		if (!prop_on || prop_st_slot[PROP_AUTUMN] < 0) {
			col = mix(col, color_autumn, v_life.w);
		}
		if (!prop_on || prop_st_slot[PROP_BURNT] < 0) {
			col = mix(col, vec3(0.03, 0.025, 0.02), burnt);
		}
		// разброс: тон (к жёлтому или к синему) и яркость листа; снаружи кроны светлее и желтее, внутри — темнее
		col *= (1.0 + v_tone.y) * vec3(1.0 + v_tone.x * 4.0, 1.0, 1.0 - v_tone.x * 4.0);
		col *= mix(vec3(1.0), mix(vec3(0.84, 0.9, 0.93), vec3(1.14, 1.12, 0.9), smoothstep(0.3, 1.0, v_ao)), sun_shade);
		col *= lum;
		if (under) {
			col = mix(col, mix(vec3(dot(col, vec3(0.3, 0.55, 0.15))), col, 0.75) * 1.25, under_light);
			rough = min(rough + 0.2, 1.0);
			spec *= 0.5;
		}
		vec3 n = face;
		own.snd = vec3(0.0);
		terra_states(x, own, v_world, px, up, normalize(CAMERA_POSITION_WORLD - v_world), mh, prop_on ? prop_poro : 0.15, col, rough, ao, spec, n);
		float snowy = max(own.snow.a, 0.0);
		ALBEDO = col;
		ROUGHNESS = mix(max(rough, 0.88), rough, fine);        // лист мельче пикселя — без искр
		SPECULAR = spec * mix(0.75, 1.0, fine);
		AO = ao * mix(0.35, 1.0, v_ao);
		AO_LIGHT_AFFECT = 0.35;
		// просвет: желтее самого листа (хлорофилл пропускает жёлто-зелёный), под снегом меньше
		vec4 nm = texture(leaf_nrm, UV);
		BACKLIGHT = col * vec3(1.15, 1.2, 0.6) * translucency * mix(0.4, 1.0, v_ao) * mix(1.25, 0.8, nm.a) * (1.0 - 0.7 * snowy);
		// нормали «изогнуты» наружу от оси кроны (генератор), у обеих сторон карточки одни: крона светится как объём
		if (herb) {
			// луг светится как земля под ним: видимая сторона ленты, склонённая к вертикали
			vec3 up_v = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
			NORMAL = normalize(NORMAL * (dot(NORMAL, VIEW) < 0.0 ? -1.0 : 1.0) + up_v * 0.9);
		} else if (under) {
			NORMAL = -NORMAL;
		}
		NORMAL_MAP = vec3(clamp(nm.rg + tilt * 0.35, vec2(0.0), vec2(1.0)), 1.0);
		NORMAL_MAP_DEPTH = leaf_bump * mix(0.35, 1.0, fine);
	}
}
