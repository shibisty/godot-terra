// T5 (M4): состояния земли — мокро, лужи, снег — поверх слоёв, одинаково для рельефа и кусков объёма. Карты слоёв
// запечены сухими, поэтому состояния считаются здесь, по цвету, высоте, шероховатости и пористости готовой смеси слоёв.
// Формулы — из библиотеки редактора материалов (BpMaterialLib: bp_st_wet, bp_st_puddle, bp_st_snow, bp_ripples,
// bp_front; blueprintsjs, MIT) и из его вывода воды (BpMaterial: стоячая вода). Свои графы-состояния материалов (узел
// «Применить состояние») землёй не читаются (ДОПУЩЕНИЕ): состояние у всей земли общее.
// Подключается из terra_layers.gdshaderinc.

uniform float terra_wet : hint_range(0.0, 1.0) = 0.0;       // мокрая земля
uniform float terra_puddles : hint_range(0.0, 1.0) = 0.0;   // уровень воды в лужах
uniform float terra_rain : hint_range(0.0, 1.0) = 0.0;      // круги от капель на лужах
uniform float terra_snow : hint_range(0.0, 1.0) = 0.0;      // снег: доля и толщина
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

// r — место от камеры, px — размер пикселя на поверхности, м; ng — нормаль геометрии, sky 0…1 — открыто ли небу (под
// сводом дождя и снега нет); view — взгляд из точки к камере, мир; h, poro — высота и пористость материала.
void terra_states(vec3 r, float px, vec3 ng, float sky, vec3 view, float h, float poro, inout vec3 col, inout float rough, inout float ao, inout float spec, inout vec3 n) {
	if (sky <= 0.001 || terra_wet + terra_puddles + terra_snow <= 0.001) {
		return;
	}
	float water = 0.0;
	float pool = 0.0;       // стоячая вода
	poro = clamp(poro, 0.0, 1.0);
	if (terra_wet > 0.001) {
		// первыми намокают низкие места и места капель; отвесное — слабее, снизу — никак (ДОПУЩЕНИЕ)
		float f = 0.5 * h + 0.5 * terra_st_fade(r.xz, 0.125, px);
		float wet = terra_st_front(terra_wet, f, 0.15) * sky * smoothstep(-0.3, 0.5, ng.y);
		float soak = wet * poro;
		col *= mix(1.0, 0.38, soak);
		col = mix(col, col * col * 2.2, soak * 0.25);
		rough = mix(rough, min(rough, 0.18 + 0.32 * poro), wet);
		water = wet * 0.3;
	}
	if (terra_puddles > 0.001) {
		// Вода стоит на ровном: уровень (в единицах высоты материала) падает с уклоном и гуляет по местности — неровности
		// крупнее плитки в карте высот материала нет (ДОПУЩЕНИЕ: до ~8°, пятна 4 и 16 м).
		float place = 0.6 * terra_st_fade(r.xz, 16.0, px) + 0.4 * terra_st_fade(r.xz, 4.0, px);
		float level = mix(-0.75, 0.95, terra_puddles) + (place - 0.5) * 1.6 - (1.0 - ng.y) * 120.0;
		float dh = level - h;
		const float EDGE = 0.03;
		// вдали берег мельче пикселя — плавнее
		float e = EDGE + 0.25 * smoothstep(0.01, 0.3, px);
		float cover = smoothstep(0.0, e, dh) * sky;
		float shore = smoothstep(-e * 5.0, 0.0, dh) * (1.0 - cover) * sky;
		float soak = max(cover, shore) * poro;
		col *= mix(1.0, 0.4, soak);
		rough = mix(rough, min(rough, 0.2), max(shore, cover));
		water = max(water, cover);
		if (cover > 0.001) {
			float depth = max(dh, 0.0) * TERRA_ST_RELIEF;
			vec2 rip = vec2(0.0);
			float rk = terra_rain * (1.0 - smoothstep(0.02, 0.06, px));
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
		}
	}
	if (terra_snow > 0.001) {
		// низкие места и наносы — первыми; на крутом снег не лежит (ДОПУЩЕНИЕ: от 35° до 55°)
		float drift = 0.65 * terra_st_fade(r.xz, 2.0, px) + 0.35 * terra_st_fade(r.xz, 0.5, px);
		// вдали высота материала повторяется плиткой 4 м — проталины вставали ровной сеткой (кадр ПК 31.12): там её доля
		// меньше, а линию снега двигают наносы 8 и 32 м (ДОПУЩЕНИЕ: размеры и доли — на глаз)
		float far = smoothstep(8.0, 40.0, length(r));
		float place = 0.5 * terra_st_fade(r.xz, 8.0, px) + 0.5 * terra_st_fade(r.xz, 32.0, px);
		float rise = 0.6 * mix(h, 0.35, 0.65 * far) + 0.4 * drift + far * (place - 0.5) * 0.3;
		float lie = smoothstep(0.57, 0.82, ng.y) * sky;
		float amount = terra_snow * lie * (1.0 - pool);     // в открытой воде снег тает (ДОПУЩЕНИЕ; льда пока нет)
		float cover = terra_st_front(amount, rise, 0.12) * smoothstep(0.0, 0.05, amount);
		float t = smoothstep(0.0, 1.0, (amount - rise * 0.9) * 2.2);
		if (terra_snow > 0.9) {
			// полный снег закрывает и высокое
			t = max(t, (terra_snow - 0.9) * 10.0 * lie);
		}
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
