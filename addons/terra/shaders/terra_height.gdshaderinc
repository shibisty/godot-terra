// TS2: высота рельефа из массива текстур TerraGpuHeights (по слою на уровень пирамиды, тороидальное окно WIN×WIN
// тайлов). Одна функция для вершин и пикселей; CPU-копия — TerraGpuHeights.sample_like_shader (тест сверяет).
// terra_lv_a[ур] = (угол окна x, z — локальные м; шаг ур., м; сторона слоя, тексели)
// terra_lv_b[ур] = (сдвиг тора x, z — тексели; маска заполненных слотов окна (бит j·3 + i); 0)
// Нет данных (слот не заполнен, вне окна, пустота) — уровень грубее; нигде нет — TERRA_NONE.

uniform sampler2DArray terra_heights : filter_linear, repeat_enable;
uniform vec4 terra_lv_a[24];
uniform vec4 terra_lv_b[24];
uniform int terra_levels = 1;

const float TERRA_NONE = -1.0e30;

const int TERRA_WIN = 3;
const float TERRA_SLOT = 256.0;

bool terra_slot_ok(int mask, vec2 c) {
	int bit = int(floor(c.y / TERRA_SLOT)) * TERRA_WIN + int(floor(c.x / TERRA_SLOT));
	return ((mask >> bit) & 1) == 1;
}

// Высота уровня lv в локальной точке p (м); ok = false — у этого уровня здесь данных нет.
float terra_height_level(vec2 p, int lv, out bool ok) {
	vec4 a = terra_lv_a[lv];
	vec4 b = terra_lv_b[lv];
	vec2 u = (p - a.xy) / a.z;
	ok = false;
	if (u.x < 0.0 || u.y < 0.0 || u.x >= a.w - 1.0 || u.y >= a.w - 1.0) {
		return TERRA_NONE;
	}
	vec2 c0 = floor(u);
	int mask = int(b.z);
	if (!terra_slot_ok(mask, c0) || !terra_slot_ok(mask, c0 + vec2(1.0, 0.0)) ||
			!terra_slot_ok(mask, c0 + vec2(0.0, 1.0)) || !terra_slot_ok(mask, c0 + vec2(1.0))) {
		return TERRA_NONE;
	}
	vec2 t = mod(u + b.xy, a.w);
	float h = textureLod(terra_heights, vec3((t + 0.5) / a.w, float(lv)), 0.0).r;
	ok = h > -1.0e29;
	return h;
}

// Самый подробный уровень от lv0 и грубее, где есть данные; TERRA_NONE — нигде.
float terra_height(vec2 p, int lv0) {
	for (int lv = lv0; lv < terra_levels; lv++) {
		bool ok;
		float h = terra_height_level(p, lv, ok);
		if (ok) {
			return h;
		}
	}
	return TERRA_NONE;
}

// V3: маска дыр уровня 0 (TerraRenderer.holes: 1 — дыра; кусок объёма рисует там сам). Точка p (локальные м) — в
// ячейке уровня 0, все 4 отсчёта которой — дыра (выборки точно в центрах текселей). Нет данных — не дыра.
uniform sampler2DArray terra_holes : filter_nearest, repeat_enable;
uniform vec4 terra_ho_a = vec4(0.0, 0.0, 1.0, 0.0);
uniform vec4 terra_ho_b = vec4(0.0);

bool terra_in_hole(vec2 p) {
	vec4 a = terra_ho_a;
	vec4 b = terra_ho_b;
	if (a.w < 2.0 || b.z < 0.5) {
		return false;
	}
	vec2 u = (p - a.xy) / a.z;
	if (u.x < 0.0 || u.y < 0.0 || u.x >= a.w - 1.0 || u.y >= a.w - 1.0) {
		return false;
	}
	vec2 c0 = floor(u);
	int mask = int(b.z);
	if (!terra_slot_ok(mask, c0) || !terra_slot_ok(mask, c0 + vec2(1.0, 0.0)) ||
			!terra_slot_ok(mask, c0 + vec2(0.0, 1.0)) || !terra_slot_ok(mask, c0 + vec2(1.0))) {
		return false;
	}
	for (int k = 0; k < 4; k++) {
		vec2 c = c0 + vec2(float(k & 1), float(k >> 1));
		vec2 t = mod(c + b.xy, a.w);
		if (textureLod(terra_holes, vec3((t + 0.5) / a.w, 0.0), 0.0).r < 0.5) {
			return false;
		}
	}
	return true;
}

// ---- TS5: отладочная раскраска по полю признака (второй массив текстур, те же окна, свои маски слотов) ----
uniform sampler2DArray terra_overlay : filter_linear, repeat_enable;
uniform vec4 terra_ov_b[24];

float terra_overlay_level(vec2 p, int lv, out bool ok) {
	vec4 a = terra_lv_a[lv];
	vec4 b = terra_ov_b[lv];
	vec2 u = (p - a.xy) / a.z;
	ok = false;
	if (u.x < 0.0 || u.y < 0.0 || u.x >= a.w - 1.0 || u.y >= a.w - 1.0) {
		return TERRA_NONE;
	}
	vec2 c0 = floor(u);
	int mask = int(b.z);
	if (!terra_slot_ok(mask, c0) || !terra_slot_ok(mask, c0 + vec2(1.0, 0.0)) ||
			!terra_slot_ok(mask, c0 + vec2(0.0, 1.0)) || !terra_slot_ok(mask, c0 + vec2(1.0))) {
		return TERRA_NONE;
	}
	vec2 t = mod(u + b.xy, a.w);
	float v = textureLod(terra_overlay, vec3((t + 0.5) / a.w, float(lv)), 0.0).r;
	ok = v > -1.0e29;
	return v;
}

// ---- TS6: control map (третий массив текстур, те же окна; слово 24 бита — точно во float32) ----
// base 6 бит | overlay 6 бит << 6 | blend 8 бит << 12; id 63 — «авто». Без control нигде — всё «авто».
uniform sampler2DArray terra_control : filter_nearest, repeat_enable;
uniform vec4 terra_ctl_b[24];

const float TERRA_CONTROL_AUTO = 4095.0;

// 4 слова вокруг точки p (отсчёты c0, c0+x, c0+z, c0+xz) с уровня lv0 или грубее; f — доли внутри ячейки.
bool terra_control4(vec2 p, int lv0, out vec4 cw, out vec2 f) {
	for (int lv = lv0; lv < terra_levels; lv++) {
		vec4 a = terra_lv_a[lv];
		vec4 b = terra_ctl_b[lv];
		int mask = int(b.z);
		if (mask == 0) {
			continue;
		}
		vec2 u = (p - a.xy) / a.z;
		if (u.x < 0.0 || u.y < 0.0 || u.x >= a.w - 1.0 || u.y >= a.w - 1.0) {
			continue;
		}
		vec2 c0 = floor(u);
		if (!terra_slot_ok(mask, c0) || !terra_slot_ok(mask, c0 + vec2(1.0, 0.0)) ||
				!terra_slot_ok(mask, c0 + vec2(0.0, 1.0)) || !terra_slot_ok(mask, c0 + vec2(1.0))) {
			continue;
		}
		f = u - c0;
		ivec2 t0 = ivec2(mod(c0 + b.xy, a.w));
		ivec2 t1 = ivec2(mod(c0 + vec2(1.0) + b.xy, a.w));
		cw = vec4(texelFetch(terra_control, ivec3(t0.x, t0.y, lv), 0).r,
				texelFetch(terra_control, ivec3(t1.x, t0.y, lv), 0).r,
				texelFetch(terra_control, ivec3(t0.x, t1.y, lv), 0).r,
				texelFetch(terra_control, ivec3(t1.x, t1.y, lv), 0).r);
		return true;
	}
	cw = vec4(TERRA_CONTROL_AUTO);
	f = vec2(0.0);
	return false;
}

// ---- T5 (M5): слова правил слоёв (TerraRules: что значит «авто») — четвёртый массив, уровни rules_min_level и грубее ----
uniform sampler2DArray terra_rules : filter_nearest, repeat_enable;
uniform vec4 terra_rule_b[24];
uniform int rules_min_level = 99;

bool terra_rules4(vec2 p, int lv0, out vec4 cw, out vec2 f) {
	for (int lv = max(lv0, rules_min_level); lv < terra_levels; lv++) {
		vec4 a = terra_lv_a[lv];
		vec4 b = terra_rule_b[lv];
		int mask = int(b.z);
		if (mask == 0) {
			continue;
		}
		vec2 u = (p - a.xy) / a.z;
		if (u.x < 0.0 || u.y < 0.0 || u.x >= a.w - 1.0 || u.y >= a.w - 1.0) {
			continue;
		}
		vec2 c0 = floor(u);
		if (!terra_slot_ok(mask, c0) || !terra_slot_ok(mask, c0 + vec2(1.0, 0.0)) ||
				!terra_slot_ok(mask, c0 + vec2(0.0, 1.0)) || !terra_slot_ok(mask, c0 + vec2(1.0))) {
			continue;
		}
		f = u - c0;
		ivec2 t0 = ivec2(mod(c0 + b.xy, a.w));
		ivec2 t1 = ivec2(mod(c0 + vec2(1.0) + b.xy, a.w));
		cw = vec4(texelFetch(terra_rules, ivec3(t0.x, t0.y, lv), 0).r,
				texelFetch(terra_rules, ivec3(t1.x, t0.y, lv), 0).r,
				texelFetch(terra_rules, ivec3(t0.x, t1.y, lv), 0).r,
				texelFetch(terra_rules, ivec3(t1.x, t1.y, lv), 0).r);
		return true;
	}
	cw = vec4(TERRA_CONTROL_AUTO);
	f = vec2(0.0);
	return false;
}

// Раскраска по зонам: ближайший тексель (категория не интерполируется).
float terra_overlay_nearest(vec2 p, int lv, out bool ok) {
	vec4 a = terra_lv_a[lv];
	vec4 b = terra_ov_b[lv];
	vec2 u = (p - a.xy) / a.z;
	ok = false;
	if (u.x < 0.0 || u.y < 0.0 || u.x >= a.w - 1.0 || u.y >= a.w - 1.0) {
		return TERRA_NONE;
	}
	vec2 c = floor(u + 0.5);
	if (!terra_slot_ok(int(b.z), c)) {
		return TERRA_NONE;
	}
	ivec2 t = ivec2(mod(c + b.xy, a.w));
	float v = texelFetch(terra_overlay, ivec3(t.x, t.y, lv), 0).r;
	ok = v > -1.0e29;
	return v;
}
