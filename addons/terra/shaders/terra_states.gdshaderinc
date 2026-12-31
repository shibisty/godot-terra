// T5 (M4), погода: состояния земли — мокро, сухо, лёд, снег, лужи — поверх слоёв, одинаково для рельефа и кусков объёма.
// Сколько их в этом месте — от погоды по высоте над морем (TerraWeather → TerraTerrain.set_weather_ground) или от
// ползунков узла. Как они выглядят — от материала слоя: его свои состояния запечены (TerraLayerStates) и рисуются в
// terra_layers.gdshaderinc. Здесь — общий вид для слоёв, у которых своих состояний нет, и то, что от материала не
// зависит: где стоит вода, где лежит снег, что под водой моря.
// Формулы — из библиотеки редактора материалов (BpMaterialLib: bp_st_wet, bp_st_puddle, bp_st_dry, bp_st_ice,
// bp_st_snow, bp_ripples, bp_front; blueprintsjs, MIT) и из его вывода воды (BpMaterial: стоячая вода).
// Подключается из terra_layers.gdshaderinc.

const int TERRA_WX_BANDS = 6;                  // высотных поясов (WeatherGround.BANDS)
uniform bool terra_wx_on = false;              // есть хоть одно состояние (иначе весь расчёт пропускается)
uniform vec4 terra_wx[6];                      // по поясам: мокро, сухо, лёд, снег
uniform vec4 terra_wx_p[6];                    // по поясам: вода в лужах на плотном, среднем и пористом грунте
uniform float terra_wx_step = 600.0;           // высота пояса, м
uniform vec4 terra_wx_trend = vec4(1.0);       // куда идёт каждое: 1 — прибывает, −1 — убывает
uniform float terra_rain : hint_range(0.0, 1.0) = 0.0;      // круги от капель на лужах
uniform float terra_sea = -1.0e6;              // уровень моря, локальные м: ниже земля просто мокрая
// Время кругов, с: пишет TerraRenderer, пока есть дождь и лужи. TIME здесь нельзя — редактор перерисовывал бы вид всегда.
uniform float terra_rain_time = 0.0;
uniform vec2 terra_state_org = vec2(0.0);      // место камеры (xz) по модулю TERRA_ST_P, м — считается в double

const float TERRA_ST_P = 1024.0;               // период узоров состояний, м
const float TERRA_ST_RELIEF = 0.06;            // метров на единицу высоты материала (узел «Стоячая вода» наборов)

// Шум с точными координатами вблизи: точка — r (м от камеры) + terra_state_org, клетка — cell м (период кратен ей).
float terra_st_noise(vec2 r, float cell) {
	float per = TERRA_ST_P / cell;
	vec2 o = terra_state_org / cell;
	vec2 oi = floor(o);
	vec2 p = r / cell + (o - oi);
	vec2 i = floor(p);
	vec2 f = p - i;
	i += oi;
	f = f * f * (3.0 - 2.0 * f);
	vec2 a = mod(i, per);
	vec2 b = mod(i + 1.0, per);
	return mix(mix(hash2(a), hash2(vec2(b.x, a.y)), f.x), mix(hash2(vec2(a.x, b.y)), hash2(b), f.x), f.y);
}

// Шум, сходящий к среднему, когда клетка мельче двух пикселей (иначе вдали — рябь).
float terra_st_fade(vec2 r, float cell, float px) {
	float k = 1.0 - smoothstep(0.25, 0.5, px / cell);
	return k > 0.0 ? mix(0.5, terra_st_noise(r, cell), k) : 0.5;
}

// bp_front (рост): первыми меняются места с малым полем.
float terra_st_front(float amount, float field, float width) {
	float a = clamp(amount, 0.0, 1.0) * (1.0 + 2.0 * width) - width;
	return smoothstep(field - width, field + width, a);
}

// bp_ripples: круги от капель, наклон воды по xz. Клетка 12.5 см (в наборах — 14 см, Scale 28 на плитку 4 м; здесь — кратно периоду).
vec2 terra_st_ripples(vec2 r, float rate, float t) {
	const float CELL = 0.125;
	vec2 o = terra_state_org / CELL;
	vec2 oi = floor(o);
	vec2 p = r / CELL + (o - oi);
	vec2 g = vec2(0.0);
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 c = floor(p) + vec2(float(i), float(j));
			vec2 cw = mod(c + oi, TERRA_ST_P / CELL);
			float hx = hash2(cw);
			float cyc = t * (0.7 + 0.5 * hash2(cw + vec2(0.0, 20011.0))) + hx * 13.0;
			vec2 cc = cw + vec2(0.0, 30011.0 + 101.0 * mod(floor(cyc), 97.0));
			if (hash2(cc) > rate) {
				continue;
			}
			float ph = fract(cyc);
			vec2 d = p - (c + 0.2 + 0.6 * vec2(hash2(cc + vec2(10007.0, 0.0)), hash2(cc + vec2(20011.0, 0.0))));
			float l = length(d);
			float x = (l - ph * 1.1) * 9.0;
			if (l > 1e-4) {
				g += sin(x * PI) * exp(-x * x * 0.5) * (1.0 - ph) * (1.0 - ph) * d / l;
			}
		}
	}
	return -g * 0.7;
}

#include "res://addons/terra/shaders/terra_shore.gdshaderinc"

// Состояния в точке.
struct TerraWx {
	vec4 s;         // мокро, сухо, лёд, снег: сколько здесь — с учётом неба над точкой, уклона и моря
	vec3 pool;      // вода в лужах по классам грунта
	float sky;
	float place;    // −0.5…0.5: неровность по местности — где состояние наступает раньше
	float far;      // 0…1: вид издали — границы по средней высоте и месту, а не по рисунку плитки
	TerraShore shore;   // накат моря: вода, плёнка, пена (terra_shore.gdshaderinc)
};

// y — высота точки, локальные м (origin_y — высота начала координат); sky 0…1 — открыто ли небу (под сводом дождя,
// инея и снега нет); ng — нормаль геометрии; r, px — как у terra_states.
TerraWx terra_wx_at(float y, float sky, vec3 ng, vec3 r, float px) {
	TerraWx x;
	x.s = vec4(0.0);
	x.pool = vec3(0.0);
	x.sky = sky;
	x.place = 0.0;
	x.far = 0.0;
	x.shore.sheet = 0.0;
	x.shore.depth = 0.0;
	x.shore.film = 0.0;
	x.shore.wet = 0.0;
	x.shore.foam = 0.0;
	if (!terra_wx_on) {
		return x;
	}
	float f = clamp((y + origin_y) / terra_wx_step, 0.0, float(TERRA_WX_BANDS) - 1.001);
	int i = int(f);
	f -= float(i);
	// на отвесном мокро слабее, снизу — никак; на крутом снег не лежит: от 35° до 55° (ДОПУЩЕНИЕ)
	x.s = mix(terra_wx[i], terra_wx[i + 1], f) * sky * vec4(smoothstep(-0.3, 0.5, ng.y), 1.0, 1.0, smoothstep(0.57, 0.82, ng.y));
	x.pool = mix(terra_wx_p[i], terra_wx_p[i + 1], f).xyz * sky;
	// под водой моря и у самой кромки — просто мокро (ДОПУЩЕНИЕ: полоса 0.3 м)
	float sea = 1.0 - smoothstep(0.0, 0.3, y - terra_sea);
	// море передало берег: мокро там, куда достаёт накат
	if (terra_shore_on) {
		x.shore = terra_shore(r, y - terra_sea, ng, px);
		sea = x.shore.wet;
	}
	x.s = mix(x.s, vec4(1.0, 0.0, 0.0, 0.0), sea);
	x.pool *= 1.0 - sea;
	// Высота и пороги материала повторяются плиткой 4 м — проталины вставали ровной сеткой (кадр ПК 31.12): границу
	// двигают пятна 8 и 32 м, вдали — почти одни они (ДОПУЩЕНИЕ: размеры и доли — на глаз)
	x.far = smoothstep(2.0, 20.0, length(r));
	x.place = (0.5 + 0.5 * x.far) * (0.5 * terra_st_fade(r.xz, 8.0, px) + 0.5 * terra_st_fade(r.xz, 32.0, px) - 0.5);
	return x;
}

// Что слои уже нарисовали сами (terra_layers.gdshaderinc).
struct TerraOwn {
	vec4 w;         // доля слоёв со своим: мокро, сухо, лёд, снег
	vec4 snow;      // свой снег: цвет (линейный), покрытие; умножены на доли слоёв
	vec3 snd;       // …наклон нормали
	float srough;   // …шероховатость
};

// r — место от камеры, px — размер пикселя на поверхности, м; ng — нормаль геометрии; view — взгляд из точки к камере,
// мир; h, poro — высота и пористость материала.
void terra_states(TerraWx x, TerraOwn own, vec3 r, float px, vec3 ng, vec3 view, float h, float poro, inout vec3 col, inout float rough, inout float ao, inout float spec, inout vec3 n) {
	if (!terra_wx_on) {
		return;
	}
	float water = 0.0;
	float pool = 0.0;       // стоячая вода
	float frozen = 0.0;     // …и лёд на ней
	poro = clamp(poro, 0.0, 1.0);
	// высота материала для границ состояний: вдали — ближе к средней
	float hf = mix(h, 0.35, 0.75 * x.far);
	if (x.s.x > 0.001) {
		// первыми намокают низкие места и места капель
		float f = 0.5 * hf + 0.5 * terra_st_fade(r.xz, 0.125, px) + x.place * 0.4;
		float wet = terra_st_front(x.s.x, f, 0.15) * (1.0 - own.w.x);
		float soak = wet * poro;
		col *= mix(1.0, 0.38, soak);
		col = mix(col, col * col * 2.2, soak * 0.25);
		rough = mix(rough, min(rough, 0.18 + 0.32 * poro), wet);
		water = max(wet, x.s.x * own.w.x) * 0.3;
	}
	if (x.s.y * (1.0 - own.w.y) > 0.001) {
		// bp_st_dry без трещин: светлее, пыльнее, шершавее; первыми сохнут высокие места
		float dry = terra_st_front(x.s.y, 1.0 - 0.5 * hf - 0.5 * terra_st_fade(r.xz, 0.25, px) + x.place * 0.4, 0.2) * (1.0 - own.w.y);
		vec3 dusty = mix(vec3(dot(col, vec3(0.2126, 0.7152, 0.0722))), col, 0.65) * 1.3 + vec3(0.02, 0.018, 0.012);
		col = mix(col, min(dusty, vec3(1.0)), dry);
		rough = mix(rough, min(rough + 0.25, 1.0), dry);
	}
	if (x.s.z * (1.0 - own.w.z) > 0.001) {
		// bp_st_ice: влага в порах замерзает, на выступах — иней; кристаллы ~4 мм
		float ice = terra_st_front(x.s.z, 1.0 - 0.6 * hf - 0.4 * terra_st_fade(r.xz, 0.25, px) + x.place * 0.4, 0.2) * (1.0 - own.w.z);
		float f = ice * 0.55 * smoothstep(0.0, 0.6, ng.y);
		float g = terra_st_fade(r.xz, 0.00390625, px);
		float rime = smoothstep(1.0 - 1.15 * f - 0.05, 1.0 - 1.15 * f + 0.05, g) * smoothstep(0.0, 0.12, f);
		// кристаллы мельче пикселя: шум сошёлся к 0.5 — вместо порога среднее покрытие
		rime = mix(rime, f, smoothstep(0.25, 0.5, px / 0.00390625));
		col *= 1.0 - 0.15 * ice * poro * 0.5;
		rough = mix(rough, rough * 0.75, ice * poro * 0.5);
		col = mix(col, min(col * 1.2 + vec3(0.13, 0.14, 0.155), vec3(1.0)) * (0.86 + 0.24 * g), rime);
		rough = mix(rough, 0.72, rime);
	}
	// лужи — по грунту: на плотном вода стоит дольше (классы WeatherGround: пористость 0.2, 0.5, 0.8 — ДОПУЩЕНИЕ)
	float puddles = poro < 0.5 ? mix(x.pool.x, x.pool.y, clamp((poro - 0.2) / 0.3, 0.0, 1.0)) : mix(x.pool.y, x.pool.z, clamp((poro - 0.5) / 0.3, 0.0, 1.0));
	if (puddles > 0.001) {
		// Вода стоит на ровном: уровень (в единицах высоты материала) падает с уклоном и гуляет по местности — неровности
		// крупнее плитки в карте высот материала нет (ДОПУЩЕНИЕ: до ~8°, пятна 4 и 16 м).
		float place = 0.6 * terra_st_fade(r.xz, 16.0, px) + 0.4 * terra_st_fade(r.xz, 4.0, px);
		float level = mix(-0.75, 0.95, puddles) + (place - 0.5) * 1.6 - (1.0 - ng.y) * 120.0;
		float dh = level - h;
		const float EDGE = 0.03;
		// вдали берег мельче пикселя — плавнее
		float e = EDGE + 0.25 * smoothstep(0.01, 0.3, px);
		float cover = smoothstep(0.0, e, dh) * x.sky;
		float shore = smoothstep(-e * 5.0, 0.0, dh) * (1.0 - cover) * x.sky;
		float soak = max(cover, shore) * poro;
		col *= mix(1.0, 0.4, soak);
		rough = mix(rough, min(rough, 0.2), max(shore, cover));
		water = max(water, cover);
		if (cover > 0.001) {
			float depth = max(dh, 0.0) * TERRA_ST_RELIEF;
			vec2 rip = vec2(0.0);
			frozen = smoothstep(0.25, 0.6, x.s.z);
			float rk = terra_rain * (1.0 - smoothstep(0.02, 0.06, px)) * (1.0 - frozen);
			if (rk > 0.001) {
				rip = terra_st_ripples(r.xz, terra_rain * 0.6, terra_rain_time) * rk;
			}
			vec3 nw = normalize(vec3(rip.x, 1.0, rip.y));
			// дно сквозь воду: муть поглощает свет по пути вниз и вверх
			float ndv = max(dot(nw, view), 1e-4);
			vec3 tr = exp(-vec3(0.8, 1.0, 1.35) / 0.04 * depth * (1.0 + 1.0 / max(ndv, 0.2)));
			float c = cover * smoothstep(0.0, 0.002, depth);
			col = mix(col, col * tr + vec3(0.023, 0.013, 0.007) * (1.0 - tr), c);
			n = normalize(mix(n, nw, c));
			pool = c;
			rough = mix(rough, 0.074, c);
			spec = mix(spec, 0.3536, c);
			ao = mix(ao, 1.0, c);
			// bp_st_ice: лёд на луже — светлее воды, мутный пятнами
			if (frozen > 0.0) {
				float k = c * frozen;
				float murk = 0.6 + 0.8 * terra_st_fade(r.xz, 0.5, px);
				col = mix(col, col * 0.7 + vec3(0.16, 0.2, 0.25) * murk, k);
				rough = mix(rough, 0.07 + 0.12 * murk, k);
			}
		}
	}
	if (terra_shore_on) {
		terra_shore_draw(x.shore, r, px, ng, col, rough, ao, spec, n);
	}
	// в открытой воде снег тает, на льду лежит (ДОПУЩЕНИЕ)
	float lie = 1.0 - pool * (1.0 - frozen);
	if (own.snow.a * lie > 0.001) {
		// свой снег слоёв: цвет и рельеф — от материала
		float c = own.snow.a * lie;
		col = mix(col, own.snow.rgb / own.snow.a, c);
		rough = mix(rough, own.srough / own.snow.a, c);
		vec3 d = own.snd / own.snow.a;
		d -= ng * dot(d, ng);
		n = normalize(mix(n, normalize(d + ng * max(sqrt(max(0.0, 1.0 - dot(d, d))), 0.05)), c));
		spec = mix(spec, 0.5, c);
	}
	float amount = x.s.w * lie;
	// свой снег материала бывает тонким и при полном количестве (мох): глубокий закрывает любой материал целиком
	// (ДОПУЩЕНИЕ: от 0.7 до 0.97 — примерно от 6 до 18 мм воды в снеге)
	float common = 1.0 - own.w.w * (1.0 - smoothstep(0.7, 0.97, amount));
	if (amount * common > 0.001) {
		// низкие места и наносы — первыми
		float drift = 0.65 * terra_st_fade(r.xz, 2.0, px) + 0.35 * terra_st_fade(r.xz, 0.5, px);
		float rise = 0.6 * hf + 0.4 * drift + x.place * 0.3;
		float cover = terra_st_front(amount, rise, 0.12) * smoothstep(0.0, 0.05, amount) * common;
		float t = smoothstep(0.0, 1.0, (amount - rise * 0.9) * 2.2);
		// полный снег закрывает и высокое
		t = max(t, (amount - 0.9) * 10.0);
		float g = terra_st_fade(r.xz, 0.00390625, px);      // кристаллы ~4 мм
		float closed = smoothstep(0.12, 0.55, t);
		float c = cover * max(closed, smoothstep(1.0 - 2.2 * t - 0.06, 1.0 - 2.2 * t + 0.06, g));
		float lum = dot(col, vec3(0.2126, 0.7152, 0.0722));
		vec3 thin = mix(col, vec3(lum), 0.4) * 1.5 + vec3(0.1, 0.105, 0.115);
		vec3 sc = mix(thin, vec3(0.86, 0.9, 0.95), smoothstep(0.2, 0.85, t));
		sc = mix(sc, sc * vec3(0.86, 0.93, 1.0), smoothstep(0.65, 1.0, t) * (1.0 - g) * 0.6);
		float slush = water * (1.0 - smoothstep(0.15, 0.55, t));
		sc *= (1.0 - 0.4 * slush) * (0.86 + 0.28 * g);
		col = mix(col, min(sc, vec3(1.0)), c);
		float facet = smoothstep(0.88, 0.97, g) * closed * (1.0 - slush);
		rough = mix(rough, mix(mix(0.6, 0.22, facet), 0.2, slush), c);
		spec = mix(spec, 0.5, c);
		// тонкий снег повторяет землю, у толстого — свой рельеф: наклон наносов 6 см на 0.5 м
		vec3 sn = ng;
		if (c > 0.001 && px < 0.25) {
			const float DE = 0.05;
			float h0 = terra_st_noise(r.xz, 0.5);
			vec2 gr = vec2(terra_st_noise(r.xz + vec2(DE, 0.0), 0.5), terra_st_noise(r.xz + vec2(0.0, DE), 0.5)) - h0;
			sn = normalize(ng - vec3(gr.x, 0.0, gr.y) * (0.06 / DE) * (1.0 - smoothstep(0.1, 0.25, px)));
		}
		n = normalize(mix(n, normalize(mix(n, sn, smoothstep(0.2, 0.8, t))), c));
		ao = mix(ao, 1.0, c * 0.8);
	}
}
