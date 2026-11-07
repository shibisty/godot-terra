// FL1 / FL2 (forest_light_plan.md): свет под пологом леса — общий код шейдеров рельефа, растений, камней, дорог.
// Карта полога у камеры (TerraFloraTrees, terra_canopy_map.glsl; ~1 м на 1 км окна, мипы): r — LAI столба (листовой
// индекс крон над точкой), g, b — LAI · низ и LAI · верх крон (м над землёй), a — LAI подлеска. Униформы — глобальные
// (project.godot [shader_globals]), их задаёт TerraFloraTrees:
//   terra_canopy_map  — карта;
//   terra_canopy_rect — угол x, z окна (м сцены), сторона (м; 0 — карты нет), высота земли не нужна: всё — «над землёй»;
//   terra_canopy_k    — x: гашение неба на единицу LAI (G · Ω), y: сила тени солнца сквозь полог (FL2), z: доля света,
//                       рассеянного листвой вниз (просвет и отражение листьев: под пологом не только «дыры» в небо),
//                       w: ширина полусферы (доля высоты кроны над точкой: радиус выборки);
//   terra_canopy_sun  — L.x / L.y, L.z / L.y (к солнцу), доля прямого света в освещении r = D / (D + A) (0 — солнца
//                       нет: ночь, сплошная облачность), начало перехода от карт теней к тени по карте (м от камеры:
//                       ближе — тени деревьев рисуют карты теней, дальше × 1.25 — карта полога). Задаёт TerraSky.
// Видимость неба в точке (FL1): LAI крон выше точки (по доле высоты кроны над ней), усреднённый по кругу радиусом ~
// высоты кроны над точкой (мип), V = exp(−k · LAI) + (1 − exp(−k · LAI)) · s — рассеянный свет (AO): небо в просветах
// и свет, прошедший сквозь листья и отражённый ими (доля s). Тень солнца (FL2): луч к солнцу через слой
// крон, 4 выборки, T = exp(−G · Σ LAD · путь).
global uniform sampler2D terra_canopy_map : filter_linear_mipmap;
global uniform vec4 terra_canopy_rect;
global uniform vec4 terra_canopy_k;
global uniform vec4 terra_canopy_sun;

// доля окна до края (плавно на нет к краю), 0 — вне карты
float terra_canopy_edge(vec2 uv) {
	vec2 e2 = min(uv, 1.0 - uv);
	return smoothstep(0.0, 0.08, min(e2.x, e2.y));
}

// LAI крон над высотой hag (м над землёй) по тексселю c (суммы)
float terra_canopy_lai_above(vec4 c, float hag) {
	if (c.r <= 1e-4) {
		return 0.0;
	}
	float lo = c.g / c.r;
	float hi = c.b / c.r;
	return c.r * clamp((hi - hag) / max(hi - lo, 0.5), 0.0, 1.0);
}

// видимость неба в точке wp (м сцены), hag — высота над землёй (м): кроны (и кусты) выше точки
float terra_canopy_sky(vec3 wp, float hag) {
	vec4 r = terra_canopy_rect;
	if (r.z <= 0.0 || terra_canopy_k.x <= 0.0) {
		return 1.0;
	}
	vec2 uv = (wp.xz - r.xy) / r.z;
	float edge = terra_canopy_edge(uv);
	if (edge <= 0.0) {
		return 1.0;
	}
	float texel = r.z / float(textureSize(terra_canopy_map, 0).x);
	// верх крон над точкой — по выборке ~4 м; радиус полусферы — доля высоты крон над точкой
	vec4 c0 = textureLod(terra_canopy_map, uv, log2(max(4.0 / texel, 1.0)));
	float top = c0.r > 1e-4 ? c0.b / c0.r : 0.0;
	float rad = max(terra_canopy_k.w * max(top - hag, 0.0), texel);
	vec4 c = textureLod(terra_canopy_map, uv, log2(max(2.0 * rad / texel, 1.0)));
	float t = exp(-terra_canopy_k.x * terra_canopy_lai_above(c, hag));
	float v = t + (1.0 - t) * terra_canopy_k.z;
	return mix(1.0, v, edge);
}

// пропускание прямого солнца сквозь полог (FL2) в точке wp, hag — высота над землёй; вблизи камеры (карты теней) — 1
float terra_canopy_sun_t(vec3 wp, float hag, vec3 cam) {
	vec4 r = terra_canopy_rect;
	if (r.z <= 0.0 || terra_canopy_k.y <= 0.0 || terra_canopy_sun.z <= 0.0) {
		return 1.0;
	}
	float fade = smoothstep(terra_canopy_sun.w, terra_canopy_sun.w * 1.25, distance(wp.xz, cam.xz));
	if (fade <= 0.0) {
		return 1.0;
	}
	vec2 uv = (wp.xz - r.xy) / r.z;
	float edge = terra_canopy_edge(uv);
	if (edge <= 0.0) {
		return 1.0;
	}
	float texel = r.z / float(textureSize(terra_canopy_map, 0).x);
	float lod = log2(max(2.0 / texel, 1.0));
	// слой крон над точкой (оценка по ~8 м): от max(hag, низ) до верха
	vec4 c0 = textureLod(terra_canopy_map, uv, log2(max(8.0 / texel, 1.0)));
	if (c0.r <= 1e-4) {
		// на открытом — кроны соседей между точкой и солнцем: слой 0..верх ближайших (по выборке шире)
		c0 = textureLod(terra_canopy_map, uv, log2(max(32.0 / texel, 1.0)));
		if (c0.r <= 1e-4) {
			return 1.0;
		}
	}
	float h0 = max(hag, c0.g / c0.r * 0.8);
	float h1 = c0.b / c0.r * 1.15 + 1.0;
	if (h1 <= h0) {
		return 1.0;
	}
	vec2 Lxz = terra_canopy_sun.xy;
	float sec = sqrt(1.0 + dot(Lxz, Lxz));     // путь на метр высоты
	float dh = (h1 - h0) / 4.0;
	float tau = 0.0;
	for (int k = 0; k < 4; k++) {
		float h = h0 + (float(k) + 0.5) * dh;
		vec2 p = wp.xz + Lxz * (h - hag);
		vec2 u = (p - r.xy) / r.z;
		vec4 c = textureLod(terra_canopy_map, u, lod);
		if (c.r > 1e-4) {
			float lo = c.g / c.r;
			float hi = c.b / c.r;
			if (h >= lo && h <= hi) {
				tau += c.r / max(hi - lo, 0.5) * dh * sec;   // LAD · путь
			}
		}
	}
	float T = exp(-0.5 * tau);
	return mix(1.0, T, terra_canopy_k.y * fade * edge);
}

// множитель альбедо для шейдеров без light() (как terra_cloud_albedo): прямой свет (доля r, по N.L) ослаблен на T,
// окружающий уже погашен видимостью неба V через AO: (D T + A V) / (D + A V); wp, nw — мир
float terra_canopy_albedo(vec3 wp, vec3 nw, float hag, vec3 cam, float V) {
	float T = terra_canopy_sun_t(wp, hag, cam);
	if (T >= 1.0) {
		return 1.0;
	}
	vec3 L = normalize(vec3(terra_canopy_sun.x, 1.0, terra_canopy_sun.y));
	float D = terra_canopy_sun.z * max(dot(nw, L), 0.0);
	float A = (1.0 - terra_canopy_sun.z) * V;
	return (D * T + A) / max(D + A, 1e-4);
}

// всё сразу для фрагмента (вид): vtx, nrm — VERTEX, NORMAL; base_y — y основания растения в мире (MODEL_MATRIX[3].y;
// у земли, дорог, камней — base_y > 1e8: точка у земли); ao, ala — AO и AO_LIGHT_AFFECT шейдера. Возврат: (множитель
// ALBEDO, новый AO, новый AO_LIGHT_AFFECT): рассеянный — × видимость неба, прямой — как был (+ солнце сквозь полог)
vec3 terra_canopy_light(vec3 vtx, vec3 nrm, mat4 inv_view, float base_y, vec3 cam, float ao, float ala, float soft) {
	if (terra_canopy_rect.z <= 0.0) {
		return vec3(1.0, ao, ala);
	}
	vec3 wp = (inv_view * vec4(vtx, 1.0)).xyz;
	float hag = base_y > 1.0e8 ? 0.1 : max(wp.y - base_y, 0.0);
	float cv = pow(terra_canopy_sky(wp, hag), soft);
	float direct = mix(1.0, ao, ala);               // множитель прямого света, как был
	float ao2 = ao * cv;
	float ala2 = ao2 < 0.999 ? clamp((1.0 - direct) / (1.0 - ao2), 0.0, 1.0) : ala;
	vec3 nw = normalize((inv_view * vec4(nrm, 0.0)).xyz);
	return vec3(terra_canopy_albedo(wp, nw, hag, cam, ao2), ao2, ala2);
}
