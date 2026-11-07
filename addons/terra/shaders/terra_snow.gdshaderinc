// Снег — слоем поверх любого материала (как пена на воде в Mariner), а не отдельной поверхностью
// (claude/landforms_plan.md, раздел 19). Материал под снегом остаётся своим: его высота (низины текстуры) и его
// детальная нормаль решают, где снег лёг, а где материал проступает; освещение снега считается по снегу — белый,
// с рассеянием под поверхностью (SSS), искрами льдинок, мягкий — и даёт правильный контраст с тёмным камнем.
//
// Покрытие (snow_coverage) по «количеству снега» S (0..1; 1 — сплошной покров); способ — uniform snow_* ниже
// (пресеты — TerraSnow.STYLES), части складываются по max:
//   засыпка: снег заполняет низины материала до уровня ≈ 1.15·S (как порог пены по её количеству) — при малом S
//            снег только в щелях и ямках, при большом проступают лишь выступы (верх камней, кочки);
//   пороша:  на гранях, смотрящих вверх (детальная нормаль), — пятнами; доля площади пятен ≈ S;
//   сход:    на крутом (по детальной нормали круче ~60°) снег не держится — скальные стенки, рёбра, уступы
//            остаются тёмными даже при S = 1 (снег — только на полках).
// Поверхность снега (snow_surface): толстый снег сглаживает рельеф материала (нормаль — к крупной), свой рельеф —
// мягкие бугры и ветровая рябь (заструги поперёк ветра), искры — редкие ячейки 4–8 мм с гладкой случайно
// повёрнутой гранью (блестят, только когда грань между солнцем и глазом; мельче пикселя — гаснут), шероховатость
// ~0.6, рассеяние под поверхностью — snow_sss.

uniform float snow_amount : hint_range(0.0, 1.0) = 0.0;     // погода: снег везде (поверх местного)
uniform vec4 snow_color : source_color = vec4(0.92, 0.94, 0.97, 1.0);
uniform float snow_wind_dir = 0.0;                           // °, направление ветра (рябь — поперёк)
uniform float snow_sparkle = 1.0;
uniform float snow_sss = 0.4;
// Способ укладки (TerraSnow.STYLES — пресеты; каждую часть можно крутить отдельно, части складываются по max):
uniform float snow_h_dir = 1.0;        // высота материала: +1 — засыпка низин (оседает), −1 — шапки на выступах (свежий,
                                       // штиль), 0 — высота не важна
uniform float snow_dust_w = 1.0;       // пороша на гранях вверх (0..1)
uniform float snow_dust_deg = 40.0;    // грань «вверх» — до этого угла от горизонтали … (°, середина перехода)
uniform float snow_noise_w = 0.0;      // пятна по маске шума (0..1): доля площади ≈ количеству
uniform float snow_noise_m = 1.5;      // м, размер пятен
uniform float snow_edge = 0.06;        // ширина края засыпки (по высоте материала 0..1; меньше — резче)
uniform float snow_shed_deg = 60.0;    // круче — снег не держится (°, по детальной нормали)
uniform float snow_drape = 0.85;       // толстый снег сглаживает рельеф материала (0 — повторяет, 1 — гладкий)
uniform int snow_nmode = 0;            // нормаль: 0 — смешать, 1 — сложить наклоны (снег повторяет рельеф материала
                                       // и добавляет свой), 2 — заменить (снег своей нормалью, резко по краю)

float snow_h3(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.71, 0.113, 0.419));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float snow_vn(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = snow_h3(vec3(i, 1.0));
	float b = snow_h3(vec3(i + vec2(1.0, 0.0), 1.0));
	float c = snow_h3(vec3(i + vec2(0.0, 1.0), 1.0));
	float d = snow_h3(vec3(i + vec2(1.0, 1.0), 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float snow_fbm(vec2 p) {
	return 0.55 * snow_vn(p) + 0.3 * snow_vn(p * 2.03 + 5.1) + 0.15 * snow_vn(p * 4.1 + 11.7);
}

// Доля покрытия. S — количество снега, h — высота материала 0..1 (0 — низины текстуры), nd — детальная нормаль
// (мир), q — точка (мир xz; пятна, пороша).
float snow_coverage(float S, float h, vec3 nd, vec2 q) {
	if (S <= 0.001) {
		return 0.0;
	}
	float noise = snow_fbm(q * 0.7);
	float e = max(0.005, snow_edge);
	// засыпка (низины) или шапки (выступы): порог по высоте материала растёт с количеством; |h_dir| — насколько
	// важна высота (0 — порог один на всё: снег сплошь, как только хватит количества). Части — долей площади,
	// не прозрачностью: снег везде плотный, полупрозрачен только край.
	float hh = mix(0.5, snow_h_dir >= 0.0 ? h : 1.0 - h, abs(snow_h_dir));
	float level = S * 1.15 + (noise - 0.5) * 0.25 * (1.0 - S);
	float fill = smoothstep(-e, e, level - hh);
	// пороша на гранях вверх, пятнами (доля площади ≈ количеству × вес)
	float c0 = cos(radians(clamp(snow_dust_deg + 17.0, 1.0, 89.0)));
	float c1 = cos(radians(clamp(snow_dust_deg - 17.0, 0.0, 88.0)));
	float up = smoothstep(c0, c1, nd.y);
	float dust = smoothstep(noise - 0.07, noise + 0.07, S * 1.2 * snow_dust_w * up);
	// пятна по маске (как splat-маска): своя крупность, доля площади ≈ количеству × вес
	float mask = 0.0;
	if (snow_noise_w > 0.0) {
		float nm = snow_fbm(q / max(0.05, snow_noise_m) + 17.3);
		mask = smoothstep(nm - e, nm + e, S * snow_noise_w);
	}
	// сход с крутого
	float sa = 1.0 - cos(radians(clamp(snow_shed_deg - 6.0, 1.0, 89.0)));
	float sb = 1.0 - cos(radians(clamp(snow_shed_deg + 6.0, 2.0, 90.0)));
	float shed = 1.0 - smoothstep(sa, sb, 1.0 - nd.y);
	return clamp(max(max(fill, dust), mask), 0.0, 1.0) * shed;
}

// Рельеф поверхности снега (м) в точке q (мир xz): бугры 2.5 м и 0.7 м, рябь поперёк ветра (~0.25 м).
float snow_relief(vec2 q) {
	float a = radians(snow_wind_dir);
	vec2 wd = vec2(cos(a), sin(a));
	float along = dot(q, wd);
	float across = dot(q, vec2(-wd.y, wd.x));
	// рябь: гребни поперёк ветра с разной длиной волны (0.2–0.4 м), рвутся и изгибаются, полями
	float ph = along * mix(16.0, 30.0, snow_vn(q * 0.07 + 9.0)) + snow_vn(vec2(along * 0.5, across * 0.8)) * 9.0;
	float rip = pow(sin(ph) * 0.5 + 0.5, 2.0) * smoothstep(0.3, 0.7, snow_vn(vec2(along * 0.35, across * 1.2) + 4.0));
	rip *= smoothstep(0.45, 0.8, snow_vn(q * 0.12 + 3.0));      // рябь — полями, не везде
	return 0.09 * snow_fbm(q * 0.4) + 0.035 * snow_fbm(q * 1.4 + 7.0) + 0.0022 * rip;
}

// Снег поверх материала: цвет, нормаль (мир), шероховатость; sss — сила рассеяния под поверхностью.
// cov — доля покрытия, S — количество (толщина: сглаживание рельефа материала), n — крупная нормаль (мир),
// q — мир xz, pix — размер пикселя на земле (м), dist — до камеры (м).
void snow_surface(float cov, float S, vec3 n, vec2 q, float pix, float dist, inout vec3 col, inout vec3 nd,
		inout float rough, out float sss) {
	sss = 0.0;
	if (cov <= 0.001) {
		return;
	}
	// толстый снег сглаживает рельеф материала (заменить — снег своей нормалью от крупной формы)
	vec3 ns = snow_nmode == 2 ? n : normalize(mix(nd, n, clamp(S * 1.3, 0.0, 1.0) * snow_drape));
	vec3 ns0 = ns;      // без своего рельефа снега (для «сложить наклоны»)
	// свой рельеф — вблизи (дальше — гаснет; мельче пикселя не считается)
	float rk = 1.0 - smoothstep(60.0, 250.0, dist);
	if (rk > 0.0) {
		float e = max(0.03, pix);
		float h0 = snow_relief(q);
		float gx = (snow_relief(q + vec2(e, 0.0)) - h0) / e;
		float gz = (snow_relief(q + vec2(0.0, e)) - h0) / e;
		ns = normalize(ns + vec3(-gx, 0.0, -gz) * rk * clamp(S * 1.5, 0.3, 1.0));
	}
	float rg = 0.62;
	// искры: ячейки 5 мм; грань — гладкая и случайно наклонена (до ~35°); мельче пикселя — нет
	float cs = 0.005;
	float gk = snow_sparkle * (1.0 - smoothstep(cs * 0.6, cs * 2.0, pix)) * (1.0 - smoothstep(6.0, 14.0, dist));
	if (gk > 0.0) {
		vec2 cell = floor(q / cs);
		float hh = snow_h3(vec3(cell, 7.0));
		if (hh < 0.06) {
			vec3 r3 = vec3(snow_h3(vec3(cell, 11.0)), snow_h3(vec3(cell, 13.0)), snow_h3(vec3(cell, 17.0))) * 2.0 - 1.0;
			vec3 facet = normalize(ns + r3 * 0.6);
			ns = normalize(mix(ns, facet, gk));
			rg = mix(rg, 0.05, gk);
		}
	}
	float tone = 0.95 + 0.05 * snow_vn(q * 0.3);
	col = mix(col, snow_color.rgb * tone, cov);
	if (snow_nmode == 1) {
		// сложить наклоны (без укорочения нормали при частичном покрытии): наклон материала, сглаженный толщей
		// по доле покрытия, + наклоны своего рельефа снега × покрытие
		vec3 nb = normalize(mix(nd, n, clamp(S * 1.3, 0.0, 1.0) * snow_drape * cov));
		vec2 sl = nb.xz / max(nb.y, 0.05) + (ns.xz / max(ns.y, 0.05) - ns0.xz / max(ns0.y, 0.05)) * cov;
		nd = normalize(vec3(sl.x, 1.0, sl.y));
	} else if (snow_nmode == 2) {
		nd = normalize(mix(nd, ns, smoothstep(0.35, 0.6, cov)));
	} else {
		nd = normalize(mix(nd, ns, cov));
	}
	rough = mix(rough, rg, cov);
	sss = cov * snow_sss;
}

// Снег на предмете (деревья, дороги): доля покрытия по количеству S, нормали (мир), высоте материала h (0..1),
// точке wp (мир) — пятнистость комьями ~0.4 м.
float snow_on(float S, vec3 nw, float h, vec3 wp) {
	if (S <= 0.001) {
		return 0.0;
	}
	return snow_coverage(S, h, nw, wp.xz * 3.1 + vec2(wp.y * 1.3, -wp.y * 0.9));
}
