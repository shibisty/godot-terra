// Волна-убийца: пакет волн поверх моря (та же формула - Ocean._rogue_eval на CPU).
// a = (направление хода, k, omega), b = (центр пакета, амплитуда с ростом, фаза), c = (sigma_l, sigma_c, q, вкл):
// c.w > 0.5 - пакет есть, c.w - 1 - наклон гребня L (Ocean.rogue_lean): при обрушении вершина выносится вперёд на
// L a (1 + sin th) / 2 - передний склон круче, тыл положе (Alagan Chella et al. 2016: перед обрушением передний
// склон почти отвесный, тыл ~0.08). f.x - стадия обрушения 0..1 (Ocean.rogue_spill): пена осыпается по переднему
// склону от вершины (обливное обрушение - так ломается волна в открытом море, не трубой).
uniform vec4 rogue_a = vec4(0.0);
uniform vec4 rogue_b = vec4(0.0);
uniform vec4 rogue_c = vec4(1.0, 1.0, 0.0, 0.0);
uniform vec4 rogue_f = vec4(0.0);
// W13: заворачивание гребня - запись 2D MPM (tools/ocean/bake_crest_curl.py, Ocean.shader_rogue_curl):
// d = (начало записи на линии центра, с игры; время записи на секунду игры; скорость обрушения вдоль гребня, м/с;
// сила 0..1), e = (длина волны в игре, м; кадров; шаг кадра записи, с; номер гребня).
// Текстура: по x - метка профиля в осях гребня (фаза от подошвы до подошвы, гребень - 0.5), по y - кадры;
// g - подъём воды / lambda (только вертикаль: нижняя огибающая обрушения - под языком склон; r = 0, сетка моря
// не перехлёстывается - сам язык рисует CrestLip отдельной сеткой, правка 30.10 (2)), b - пена.
uniform vec4 rogue_d = vec4(0.0);
uniform vec4 rogue_e = vec4(1.0, 1.0, 1.0, 0.0);
uniform sampler2D rogue_curl_tex : filter_linear, repeat_disable;

// Смещение заворачивания в невозмущённой точке p (вдоль хода, вверх), его производные по лагранжевой
// координате вдоль хода и пена записи. Только выбранный гребень (по фазе сейчас), до начала записи в этом месте
// фронта - ничего. Запись - форма в осях гребня (не частицы), только вертикаль.
vec2 rogue_curl(vec2 p, float t, float th, out vec2 dd, out float foam) {
	dd = vec2(0.0);
	foam = 0.0;
	if (rogue_d.w <= 0.0) {
		return vec2(0.0);
	}
	float ph = (th - 1.5707963) / 6.2831853;
	float n = floor(ph + 0.5);
	if (abs(n - rogue_e.w) > 0.5) {
		return vec2(0.0);
	}
	vec2 dir = rogue_a.xy;
	float sc = dot(p - rogue_b.xy, vec2(-dir.y, dir.x));
	float tg = t - rogue_d.x - abs(sc) / max(rogue_d.z, 0.1);
	if (tg <= 0.0) {
		return vec2(0.0);
	}
	float tl = tg * rogue_d.y;                             // время записи
	float rec_end = rogue_e.y * rogue_e.z;
	float wl = rogue_d.w * exp(-0.5 * sc * sc / (rogue_c.y * rogue_c.y * 0.36));
	wl *= 1.0 - smoothstep(rec_end - 0.3, rec_end + 1.2, tl);   // к концу записи - язык тает в пену
	if (wl <= 0.0) {
		return vec2(0.0);
	}
	float u = ph - n + 0.5;
	float v = clamp((tl / rogue_e.z + 0.5) / rogue_e.y, 0.5 / rogue_e.y, 1.0 - 0.5 / rogue_e.y);
	float du = 1.0 / float(textureSize(rogue_curl_tex, 0).x);
	vec4 c0 = textureLod(rogue_curl_tex, vec2(u, v), 0.0);
	vec2 cp = textureLod(rogue_curl_tex, vec2(u + du, v), 0.0).rg;
	vec2 cm = textureLod(rogue_curl_tex, vec2(u - du, v), 0.0).rg;
	dd = (cp - cm) / (2.0 * du) * wl;                     // d(смещение/lambda)/du = d(смещение)/dxi
	foam = c0.b * wl;
	return c0.rg * rogue_e.x * wl;
}

// Смещение пакета в невозмущённой точке p; slope - уклон высоты (dh/dx, dh/dz), fold - сжатие (как 1 - J).
// curl_k - доля обрушения (наклон гребня и язык записи, 0..1): 0 - пакет без обрушения (сжатие для пены).
vec3 rogue_disp_k(vec2 p, float t, float curl_k, out vec2 slope, out float fold) {
	slope = vec2(0.0);
	fold = 0.0;
	if (rogue_c.w < 0.5) {
		return vec3(0.0);
	}
	vec2 d = rogue_a.xy;
	vec2 rel = p - rogue_b.xy;
	float sl = dot(rel, d);
	float sc = dot(rel, vec2(-d.y, d.x));
	float env = exp(-0.5 * (sl * sl / (rogue_c.x * rogue_c.x) + sc * sc / (rogue_c.y * rogue_c.y)));
	float a = rogue_b.z * env;
	float th = rogue_a.z * dot(d, p) - rogue_a.w * t + rogue_b.w;
	float co = cos(th);
	float si = sin(th);
	float ka = rogue_a.z * a;
	float s2 = 0.5 * rogue_a.z * a * a;            // 2-я гармоника Стокса (как в Ocean._rogue_eval)
	slope = d * (ka * co + 2.0 * s2 * rogue_a.z * sin(2.0 * th));
	// наклон гребня при обрушении (Ocean._rogue_eval): вершина вперёд, передний склон круче
	float lean = max(rogue_c.w - 1.0, 0.0) * a * 0.5 * curl_k;
	fold = rogue_c.z * ka * si - rogue_a.z * lean * co;
	float dxl = rogue_c.z * a * co + lean * (1.0 + si);
	vec3 r = vec3(dxl * d.x, a * si - s2 * cos(2.0 * th), dxl * d.y);
	// W13: язык гребня - смещение записи (лагранжево: сетка моря перехлёстывается над склоном)
	vec2 dd;
	float cf;
	vec2 cu = rogue_curl(p, t, th, dd, cf) * curl_k;
	dd *= curl_k;
	slope += d * dd.y;
	fold -= dd.x;
	return r + vec3(d.x * cu.x, cu.y, d.y * cu.x);
}

vec3 rogue_disp(vec2 p, float t, out vec2 slope, out float fold) {
	return rogue_disp_k(p, t, 1.0, slope, fold);
}


// W13: пена языка и вес заворачивания в точке (для фрагмента).
float rogue_curl_foam(vec2 p, float t) {
	if (rogue_d.w <= 0.0 || rogue_c.w < 0.5) {
		return 0.0;
	}
	float th = rogue_a.z * dot(rogue_a.xy, p) - rogue_a.w * t + rogue_b.w;
	vec2 dd;
	float cf;
	rogue_curl(p, t, th, dd, cf);
	return cf;
}

// Нормаль пакета по настоящему наклону: касательная в сечении (1 - fold, наклон) - сжатый передний склон
// наклонённого гребня круче, чем говорят наклоны по меткам (normalize(-sl.x, 1, -sl.y) не делит на якобиан).
// Возвращает поправку к нормали из наклонов.
vec3 rogue_curl_normal_fix(vec2 r_sl, float r_fold) {
	if (rogue_c.w < 0.5) {
		return vec3(0.0);
	}
	vec2 d = rogue_a.xy;
	float ty = dot(r_sl, d);
	vec2 ns = normalize(vec2(-ty, 1.0 - r_fold));
	vec3 n_true = vec3(d.x * ns.x, ns.y, d.y * ns.x);
	vec3 n_flat = normalize(vec3(-d.x * ty, 1.0, -d.y * ty));
	return n_true - n_flat;
}


// Пена обливного обрушения: от вершины вниз по переднему склону, длина растёт со стадией (f.x), ярче у центра
// пакета. Фаза от вершины - по метке (сетка моря - метки).
float rogue_spill_foam(vec2 p, float t) {
	if (rogue_c.w < 0.5 || rogue_f.x <= 0.0) {
		return 0.0;
	}
	vec2 d = rogue_a.xy;
	vec2 rel = p - rogue_b.xy;
	float sl = dot(rel, d);
	float sc = dot(rel, vec2(-d.y, d.x));
	float env = exp(-0.5 * (sl * sl / (rogue_c.x * rogue_c.x) + sc * sc / (rogue_c.y * rogue_c.y)));
	float th = rogue_a.z * dot(d, p) - rogue_a.w * t + rogue_b.w;
	float ph = mod(th - 1.5707963 + 3.1415927, 6.2831853) - 3.1415927;    // 0 - вершина, > 0 - передний склон
	float len = 0.25 + 1.1 * rogue_f.x;                                     // рад фазы вниз по фронту
	float band = smoothstep(-0.35, 0.0, ph) * (1.0 - smoothstep(len - 0.35, len, ph));
	return band * rogue_f.x * smoothstep(0.35, 0.8, env);
}
