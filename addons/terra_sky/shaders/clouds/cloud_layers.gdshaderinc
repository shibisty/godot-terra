// WS1: слои облаков по родам ВМО - общий код объёмного марша для вычислительного прохода (clouds_march.glsl,
// CloudRenderer) и шейдера неба (terra_sky.gdshader: куб отражений и запасной марш без RenderingDevice).
// Код - общее подмножество GLSL и языка шейдеров Godot (без неявных int->float). До включения определить:
//   LAYER(i)     - i-й vec4 униформ слоёв (по CL_VEC4 на слой, раскладка - CloudLayers.pack_march)
//   LAYER_COUNT  - число слоёв марша (int)
//   LIT(i)       - i-й vec4 света облаков (CL_LIT_VEC4, раскладка - CloudLight.pack)
//   SHAPE_TEX, DETAIL_TEX - запечённый шум Перлин-Уорли 128^3 / Уорли 32^3 (sampler3D, повтор)
//   CL_TIME      - время, с
// Слой (6 x vec4): A - основание, верх формы (м), ослабление (1/км), покрытие; B - форма (0 пелена, 1 клетки,
// 2 башня Cb, 3 линза), ячейка (м), показатель купола / радиус ствола (м), вытяжка по ветру; C - снос x, z (м),
// ветер x, z; D - эрозия, фаза жизни, зерно, доля пелены под ячейками; E - волны основания (м), длина волны (м),
// снос наковальни (м/м), флаги; F - масштаб детали (м), темнота низа, радиус наковальни (м), масштаб шума (м).
// CL3: у клеток (Cu, Sc, Ac) и башен Cb E.z - наклон по ветру высоты (м на м высоты: верх сносится по ветру), E.y -
// подъём клубов (м/с: шум клубов идёт вверх - кучевые «кипят»; у пелены E.y - длина волны основания).
// Свет (CL, CloudLight): солнце на высоте точки - пропускание атмосферы по функции Чепмена (закат на высоте облаков,
// земная тень), фаза из трёх лобов Хеньи-Гринстейна, 3 октавы многократного рассеяния (Wrenninge) + диффузия сквозь
// толщу с нижней границей (потолок темноты), «порошок» от взгляда (Schneider), окружающий - небо сверху, земля и
// горизонт снизу; воздушная перспектива по расстоянию до облака - в свет воздуха. Выход марша - готовый свет.

const float R_E = 6371000.0;
const int CL_VEC4 = 6;
const int CL_LIT_VEC4 = 8;
const vec3 CL_BETA_R = vec3(5.8e-6, 13.5e-6, 33.1e-6);
const float CL_BETA_M = 21e-6;
const float CL_DIFF = 0.12;       // диффузия сквозь толщу: доля (CloudLight.DIFF)
const float CL_DIFF_K = 0.14;     // и спад по толще к светилу (CloudLight.DIFF_K)
const vec3 CL_BETA_O = vec3(0.65e-6, 1.881e-6, 0.085e-6);

float cl_remap(float v, float a, float b, float c, float d) {
	return c + (v - a) / max(b - a, 1e-4) * (d - c);
}

float cl_hg(float c, float g) {
	float g2 = g * g;
	return (1.0 - g2) / (4.0 * 3.14159265 * pow(1.0 + g2 - 2.0 * g * c, 1.5));
}

// функция Чепмена (приближение Шюлера, GPU Pro 3): толща от высоты h (в шкалах высот) по косинусу mu до края
// атмосферы; X - радиус Земли в шкалах высот (тот же - CloudLight.chapman)
float cl_chap(float X, float h, float mu) {
	float c = sqrt(1.5707963 * (X + h));
	if (mu >= 0.0) {
		return c / (c * mu + 1.0) * exp(-h);
	}
	float x0 = sqrt(1.0 - mu * mu) * (X + h);
	float c0 = sqrt(1.5707963 * x0);
	return 2.0 * c0 * exp(min(X - x0, 60.0)) - c / (1.0 - c * mu) * exp(-h);
}

// оптическая толща к светилу от высоты h (м) по косинусу mu к местной вертикали: Рэлей, Ми, озон (слой 25 км)
vec3 cl_light_tau(float h, float mu) {
	h = max(h, 0.0);
	vec3 t = CL_BETA_R * (8000.0 * cl_chap(R_E / 8000.0, h / 8000.0, mu));
	t += vec3(CL_BETA_M * 1.1 * 1200.0 * cl_chap(R_E / 1200.0, h / 1200.0, mu));
	float q = (R_E + h) / (R_E + 25000.0);
	float mu25 = sqrt(max(1.0 - (1.0 - mu * mu) * q * q, 0.0));
	float am = mu > -0.2 ? 1.0 / (mu25 + 0.03) : 40.0;
	return t + CL_BETA_O * 17000.0 * am;
}

// фаза облака: узкий лоб вперёд (серебряный край), широкий вперёд (свет растекается у светила), назад; k - октава
float cl_phase(float c, float fw, float k) {
	return mix(0.62, 0.45, clamp(fw, 0.0, 1.5)) * cl_hg(c, 0.85 * k) + 0.35 * fw * cl_hg(c, 0.35 * k) + 0.2 * cl_hg(c, -0.25 * k);
}

// свет воздуха по направлению (воздушная перспектива облаков): у горизонта к светилу / от него, выше - LIT(5)
vec3 cl_air(vec3 rd) {
	vec2 h = rd.xz;
	float hl = length(h);
	float ws = hl > 1e-4 ? 0.5 + 0.5 * dot(h / hl, LIT(6).xy) : 0.5;
	ws *= ws;
	ws *= ws;
	vec3 hor = mix(LIT(4).rgb, LIT(3).rgb, ws * ws);
	return mix(hor, LIT(5).rgb, smoothstep(0.06, 0.5, rd.y));
}

// хэш ячейки -> 4 числа 0..1 (тот же - CloudLayers.hash42 на CPU)
vec4 cl_hash42(vec2 p) {
	p = mod(p, 4096.0);
	vec4 a = fract(vec4(p.x * 0.1031, p.y * 0.1030, p.x * 0.0973, p.y * 0.1099));
	a += dot(a, a.wzxy + 33.33);
	return fract(vec4((a.x + a.y) * a.z, (a.x + a.z) * a.y, (a.y + a.z) * a.w, (a.z + a.w) * a.x));
}

vec2 cl_sphere(vec3 o, vec3 d, float r) {
	float b = dot(o, d);
	float c = dot(o, o) - r * r;
	float h = b * b - c;
	if (h < 0.0) {
		return vec2(-1.0);
	}
	h = sqrt(h);
	return vec2(-b - h, -b + h);
}

// первый отрезок луча в оболочке между сферами rb < rt (x > y - нет)
vec2 cl_shell(vec3 o, vec3 d, float rb, float rt) {
	vec2 to = cl_sphere(o, d, rt);
	if (to.y <= 0.0) {
		return vec2(1.0, -1.0);
	}
	float a = max(to.x, 0.0);
	float b = to.y;
	vec2 ti = cl_sphere(o, d, rb);
	if (ti.y > 0.0) {
		if (ti.x > a) {
			b = min(b, ti.x);        // впереди внутренняя сфера: до входа в неё
		} else {
			a = max(a, ti.y);        // камера под основанием: от выхода из неё
		}
	}
	return vec2(a, b);
}

// карта покрытия: крупный масштаб шума формы (48 км), как в Mariner
float cl_cov_raw(vec2 q) {
	return textureLod(SHAPE_TEX, vec3(q.x / 48000.0, 0.37, q.y / 48000.0), 0.0).r;
}

float cl_cov_map(float wc, float cov) {
	return clamp(cl_remap(wc, 1.0 - cov * 1.25, 1.15 - cov * 0.6, 0.0, 1.0), 0.0, 1.0) * clamp(cov * 1.6, 0.0, 1.0);
}

// плотность слоя li (0..1) в точке: p.xz - мир (м), p.y - высота над морем; hf - доля высоты облака (0 низ, 1 верх),
// ak - доля окружающего света (толстые слои снизу темнее); sd - безопасный шаг (м): ближе облаков слоя нет (пусто
// по высоте или до ближайшей башни Cb) - марш перешагивает пустоту
float cl_layer(int li, vec3 p, bool detail, out float hf, out float ak, out float sd) {
	int o = li * CL_VEC4;
	vec4 LA = LAYER(o);
	vec4 LB = LAYER(o + 1);
	vec4 LC = LAYER(o + 2);
	vec4 LD = LAYER(o + 3);
	vec4 LE = LAYER(o + 4);
	vec4 LF = LAYER(o + 5);
	hf = 0.0;
	ak = 1.0;
	sd = 0.0;
	float base = LA.x;
	float top = LA.y;
	float cov = LA.w;
	if (p.y < base - LE.x || p.y > top + LE.x) {
		sd = max(base - LE.x - p.y, p.y - top - LE.x);
		return 0.0;
	}
	int kind = int(LB.x + 0.5);
	int fl = int(LE.w + 0.5);
	vec2 q = p.xz - LC.xy;
	vec2 wd = LC.zw;
	float u = dot(q, wd);
	float v = dot(q, vec2(-wd.y, wd.x));
	float wc = cl_cov_raw(q);
	float H = max(top - base, 1.0);
	float d = 0.0;
	float ao = 1.0;
	if (kind == 0) {
		// пелена (St, As, Ns): основание и верх в мягких волнах, при большом покрытии - сплошная
		float lowf = textureLod(SHAPE_TEX, vec3(q.x / 21000.0, 0.61, q.y / 21000.0), 0.0).r;
		float und = LE.x * (lowf - 0.5) * 2.0;
		if (LE.y > 0.0) {
			und += LE.x * 0.5 * sin(u / LE.y * 6.2831853);
		}
		float hb = base + und;
		float ht = top + und * 0.5;
		hf = (p.y - hb) / max(ht - hb, 1.0);
		if (hf < 0.0 || hf > 1.0) {
			return 0.0;
		}
		float cmap = cl_cov_map(wc, cov);
		if (cmap <= 0.001) {
			return 0.0;
		}
		vec4 s = textureLod(SHAPE_TEX, vec3(q.x / LF.w, p.y / (LF.w * 0.4), q.y / LF.w), 0.0);
		float low = s.g * 0.625 + s.b * 0.25 + s.a * 0.125;
		float n = clamp(cl_remap(s.r, -(1.0 - low), 1.0, 0.0, 1.0), 0.0, 1.0);
		n = mix(n, 1.0, cov * cov * 0.85);
		float prof = smoothstep(0.0, 0.18, hf) * (1.0 - smoothstep(0.65, 1.0, hf));
		d = clamp(cl_remap(n * prof, 1.0 - cmap, 1.0, 0.0, 1.0), 0.0, 1.0) * cmap;
	} else if (kind == 1 || kind == 3) {
		// клетки (Cu, Sc, Ac): ячейки Вороного - плоское основание, купол (k = 2) или башенка (k = 5); вытяжка - валы.
		// линза (Ac lenticularis): гладкая, толще в середине, к краю на нет; стопка - две тонких
		float st = LB.w;
		// CL3: наклон по ветру высоты - ячейка ищется в точке, сдвинутой назад по ветру на shear x высоту над
		// основанием (верх облака сносится по ветру; основание на месте)
		float shz = kind == 1 ? LE.z * max(p.y - base, 0.0) : 0.0;
		u -= shz;
		q -= wd * shz;
		// неровные края: сдвиг точки шумом (~0.15 ячейки), у линз - едва
		vec4 wn = textureLod(SHAPE_TEX, vec3(q.x / (LB.y * 3.1), p.y / (LB.y * 2.0), q.y / (LB.y * 3.1)) + vec3(0.0, 0.0, 0.5), 0.0);
		float wk = kind == 1 ? 0.22 : 0.05;
		vec2 g = kind == 1 ? vec2(u / (LB.y * st), v / LB.y) : vec2(u / LB.y, v / (LB.y * st));
		g += (wn.gb - vec2(0.5)) * wk * 2.0;
		float cl = clamp(cov + (wc - 0.67) * 2.5 * (1.0 - cov), 0.0, 1.0);    // r шума формы: 0.55..0.8, среднее 0.67
		float pa = kind == 1 ? clamp(cl * 1.6, 0.0, 1.0) : cl;
		vec2 gi = floor(g);
		float best = 0.0;
		float bz = 0.0;
		for (int yy = -1; yy <= 1; yy++) {
			for (int xx = -1; xx <= 1; xx++) {
				vec2 id = gi + vec2(float(xx), float(yy));
				vec4 h = cl_hash42(id + vec2(LD.z * 17.0, 0.0));
				if (h.x > pa) {
					continue;
				}
				// CL: ячейка появляется плавно (растёт с покрытием): карта покрытия меняется по месту - без швов по
				// линии порога и без «выскакивания» облаков при смене покрытия
				float pres = max(smoothstep(h.x, h.x + 0.12, pa), smoothstep(0.9, 1.0, pa));   // сплошные - все целиком
				vec2 fp = id + vec2(0.2) + 0.6 * h.yz - g;
				float shp = 0.0;
				float z = 0.0;
				if (kind == 1) {
					float r = mix(0.3, 0.5, h.w) * mix(0.8, 1.15, cl) * (0.35 + 0.65 * pres);
					float hr = mix(0.45, 1.0, fract(h.w * 7.31 + h.y * 3.7)) * (0.3 + 0.7 * pres);
					if ((fl & 4) != 0) {
						r *= 0.65;                                      // castellanus: узкие башенки
						hr = mix(0.35, 1.0, fract(h.w * 7.31 + h.y * 3.7));
					}
					float dd = length(fp) / r;
					if (dd >= 1.45) {
						continue;
					}
					z = (p.y - base) / max(H * hr, 1.0);
					if (z < 0.0 || z > 1.0) {
						continue;
					}
					// купол: k = 2 - полусфера (humilis), больше - выше и уже кверху (congestus, башенки)
					// CL2: у слившихся ячеек (сплошные Sc) купол - пологий (k -> 1): толща к краю ячейки сходит на нет
					// плавно, а не обрывом - пятна не «вырезаны из бумаги» (плотность при этом та же - цена прежняя)
					float kz = mix(min(LB.z, 3.0), 1.0, smoothstep(0.75, 1.0, cl));
					float taper = 1.0 - clamp((LB.z - 2.0) * 0.2, 0.0, 0.5) * z;
					float rr = dd / taper;
					shp = 1.0 - (rr * rr + pow(z, kz));
					// CL: «цветная капуста» - на куполе две-три башенки поменьше (свои центр, радиус и высота по хэшу
					// ячейки): неровный силуэт и верх клубами, основание общее плоское; в грубых шагах к светилу - нет
					for (int j = 0; j < 2; j++) {
						if (!detail) {
							break;
						}
						float fj = float(j);
						float aj = 6.2831853 * fract(h.y * 3.17 + h.z * 1.93 + fj * 0.381);
						vec2 off = vec2(cos(aj), sin(aj)) * r * mix(0.35, 0.6, fract(h.w * 5.1 + fj * 0.47));
						float rj = r * mix(0.42, 0.6, fract(h.z * 7.7 + fj * 0.29));
						float hj = hr * mix(0.55, 0.95, fract(h.y * 9.3 + fj * 0.61));
						float zj = (p.y - base) / max(H * hj, 1.0);
						float dj = length(fp - off) / (rj * (1.0 - clamp((LB.z - 2.0) * 0.2, 0.0, 0.5) * zj));
						shp = max(shp, 1.0 - (dj * dj + pow(clamp(zj, 0.0, 2.0), kz)));
					}
				} else {
					float r = mix(0.22, 0.38, h.w) * (0.35 + 0.65 * pres);
					float dd = length(fp) / r;
					if (dd >= 1.0) {
						continue;
					}
					float mid = base + H * (0.5 + 0.25 * (h.y - 0.5));
					float zz = (p.y - mid) / (0.5 * H);
					float th = 1.0 - dd * dd;
					if ((fl & 8) != 0 && h.z > 0.45) {
						shp = th * 0.42 - abs(abs(zz) - 0.5);           // стопка: две линзы друг над другом
					} else {
						shp = th - abs(zz);
					}
					z = (p.y - base) / H;
				}
				if (shp > best) {
					best = shp;
					bz = z;
				}
			}
		}
		// сплошная пелена у основания ячеек (Sc, Ac)
		if (LD.w > 0.0) {
			// CL2: толща пелены - в волнах крупного шума (тот же, что гнёт края): просветы между ячейками не одним тоном
			float zf = (p.y - base) / max(H * 0.4 * mix(0.45, 1.35, smoothstep(0.55, 0.8, wn.r)), 1.0);
			float fp2 = LD.w * cl * smoothstep(0.0, 0.25, zf) * (1.0 - smoothstep(0.55, 1.0, zf));
			if (fp2 > best) {
				best = fp2;
				bz = zf * 0.4;
			}
		}
		if (best <= 0.0) {
			return 0.0;
		}
		hf = bz;
		// CL2: затенение неба (окружающего) глубиной под огибающей ячейки: вершины клубов (огибающая ~0) видят небо,
		// дно впадин между клубами (клубы вырезаны глубоко под огибающей) - меньше; бесплатно (огибающая уже есть)
		ao = 1.0 / (1.0 + 2.5 * clamp(LIT(6).z, 0.0, 2.0) * max(best + 0.1, 0.0));
		// клубы: Уорли (яркое - центры клубов) выпирает купол наружу и вдавливает между клубами; CL: два масштаба
		// (второй - мельче в 2.7 раза, со сдвигом), у плоского основания слабее, кверху сильнее
		// CL3: клубы поднимаются (шум клубов идёт вверх со скоростью E.y) - кучевые «кипят», а не только плывут
		float boil = kind == 1 ? mod(CL_TIME * LE.y, LF.w * 64.0) : 0.0;
		vec4 s = textureLod(SHAPE_TEX, vec3(q.x, p.y - boil, q.y) / LF.w, 0.0);
		float billow = s.g * 0.6 + s.b * 0.4;      // без a: Уорли 16-64 на 128 текселях - сетка вблизи
		float rel = LIT(6).z;
		if (kind == 1 && rel > 0.0 && detail) {
			vec4 s2 = textureLod(SHAPE_TEX, vec3(q.x, (p.y - boil * 1.6) * 1.3, q.y) / (LF.w * 0.37) + vec3(0.31, 0.17, 0.53), 0.0);
			billow = mix(billow, s2.g * 0.55 + s2.b * 0.45, 0.4);
		}
		float rough = kind == 3 ? 0.12 : 0.85 * mix(0.6, 1.25, smoothstep(0.0, 0.5, bz)) * clamp(rel, 0.0, 2.0);
		if (kind == 1) {
			// клубы - шары: середина клуба выпирает, между клубами - впадина (Уорли 1 - F1 растянут на 0..1); при
			// сплошном покрытии ячейки сливаются - впадины мельче, без просветов
			float merge = smoothstep(0.75, 1.0, cl);
			billow = mix(smoothstep(0.3, 0.85, billow) * 0.8 + 0.1, billow, merge);
			rough *= 1.0 - 0.5 * merge;
			best += 0.2 * merge;
		}
		d = clamp((best + (billow - 0.5) * rough) * (kind == 3 ? 5.0 : 3.0), 0.0, 1.0);
		if (kind == 1) {
			d *= smoothstep(0.0, 0.04, bz);                           // плоское основание
		}
	} else if (kind == 2) {
		// башня Cb: ствол чуть шире кверху; наковальня - плоская шапка, сносится ветром высоты; вымя под ней
		float z = (p.y - base) / H;
		if (z < 0.0 || z > 1.0) {
			return 0.0;
		}
		vec2 g = q / LB.y;
		vec2 gi = floor(g);
		float best = 0.0;
		float rmax = max(LB.z * 1.25, LF.z * 1.55 + LE.z * H * 0.5) * 1.1 + LE.z * H * 0.35;   // CL3: + наклон ствола
		sd = LB.y - rmax;                     // в 3x3 ячейках башен нет: до соседних - не ближе ячейки
		for (int yy = -1; yy <= 1; yy++) {
			for (int xx = -1; xx <= 1; xx++) {
				vec2 id = gi + vec2(float(xx), float(yy));
				vec4 h = cl_hash42(id + vec2(LD.z * 17.0, 0.0));
				if (h.x > cov) {
					continue;
				}
				float pres = smoothstep(h.x, h.x + 0.08, cov);     // башня растёт с покрытием, не выскакивает
				vec2 c = (id + vec2(0.25) + 0.5 * h.yz) * LB.y;
				sd = min(sd, length(q - c) - rmax);
				// CL3: ствол наклонён по ветру высоты (до трети сноса наковальни у верха)
				c += wd * (LE.z * 0.35 * max(p.y - base, 0.0));
				// ствол шире кверху и расплывается под наковальню (у capillatus), верх - купол над наковальней
				float rt = LB.z * (0.7 + 0.5 * z) * (1.0 + (LF.z > 0.0 ? 0.7 : 0.15) * smoothstep(0.55, 0.85, z));
				rt *= 0.3 + 0.7 * pres;
				float tower = 1.0 - length(q - c) / rt - pow(z / max(pres, 0.05), 8.0);
				best = max(best, tower);
				if (LF.z > 0.0) {
					// наковальня: эллипс, вытянутый по ветру высоты и сдвинутый по нему (против ветра - едва)
					vec2 dq = q - c - wd * (LF.z * 0.55 + LE.z * H * clamp(z - 0.5, 0.0, 1.0));
					float au = dot(dq, wd) / LF.z;
					float av = dot(dq, vec2(-wd.y, wd.x)) / (LF.z * 0.55);
					float da = length(vec2(au, av));
					if (da < 1.0) {
						float za = 0.7 + 0.16 * da * da + 0.04 * max(au, 0.0);   // низ наковальни: у ствола ниже, к краю выше
						float pz = smoothstep(za, za + 0.04, z) * (1.0 - smoothstep(0.93, 1.0, z));
						best = max(best, (1.0 - da * da) * pz);
						if ((fl & 1) != 0 && da < 0.85) {
							float lobe = textureLod(DETAIL_TEX, vec3(q.x / 2600.0, 0.5, q.y / 2600.0), 0.0).r;
							float zb = za - 0.07 * lobe * lobe;
							float pm = smoothstep(zb, zb + 0.012, z) * (1.0 - smoothstep(za, za + 0.03, z));
							best = max(best, pm * lobe * (1.0 - da) * 0.9);
						}
					}
				}
			}
		}
		sd = max(sd, 0.0);
		if (best <= 0.0) {
			return 0.0;
		}
		hf = z;
		ao = 1.0 / (1.0 + 2.0 * clamp(LIT(6).z, 0.0, 2.0) * max(best + 0.1, 0.0));
		float boil = mod(CL_TIME * LE.y, LF.w * 64.0);     // CL3: башня кипит (клубы вверх)
		vec4 s = textureLod(SHAPE_TEX, vec3(q.x, (p.y - boil) * 0.7, q.y) / LF.w, 0.0);
		float billow = s.g * 0.6 + s.b * 0.4;      // без a: Уорли 16-64 на 128 текселях - сетка вблизи
		d = clamp((best + (billow - 0.5) * 0.7) * 3.0, 0.0, 1.0) * smoothstep(0.0, 0.01, z);
	}
	if (detail && d > 0.0) {
		vec3 dq = vec3(q.x, p.y, q.y) / LF.x + vec3(0.0, CL_TIME * 0.004, 0.0);
		vec4 dt = textureLod(DETAIL_TEX, dq, 0.0);
		float hfbm = dt.r * 0.625 + dt.g * 0.25 + dt.b * 0.125;
		float dmod = mix(hfbm, 1.0 - hfbm, clamp(hf * 10.0, 0.0, 1.0));   // низ - клочья, верх - клубы
		if ((fl & 16) != 0) {
			dmod = mix(1.0 - hfbm * 0.3, dmod, clamp(hf * 3.0, 0.0, 1.0));  // рваное основание (St fractus, Ns)
		}
		// CL: эрозия сильнее (рельеф): тонкие края тают клочьями, плотная середина держится
		d = clamp(cl_remap(d, dmod * (0.25 + 0.2 * LIT(6).z) * LD.x, 1.0, 0.0, 1.0), 0.0, 1.0);
	}
	ak = ao / (1.0 + LF.y * (1.0 - hf));      // степенно: толстые слои снизу темнее (предел темноты - в марше)
	return d;
}

// ослабление (1/м) всех слоёв в точке; hf, ak - главного слоя; sd - безопасный шаг по всем слоям
float cl_extinction(vec3 p, bool detail, out float hf, out float ak, out float sd) {
	float s = 0.0;
	float best = 0.0;
	hf = 0.5;
	ak = 1.0;
	sd = 1e9;
	for (int i = 0; i < LAYER_COUNT; i++) {
		float h1;
		float a1;
		float s1;
		float d = cl_layer(i, p, detail, h1, a1, s1);
		sd = min(sd, s1);
		if (d > 0.0) {
			float e = d * LAYER(i * CL_VEC4).z * 0.001;
			s += e;
			if (e > best) {
				best = e;
				hf = h1;
				ak = a1;
			}
		}
	}
	return s;
}

// Марш луча из ro (мир, м) по направлению rd через все слои: отрезки слоёв (пустые - мимо, перекрытые - слиты),
// шаги - по длине отрезков. L - к светилу, n_steps - шагов на весь путь, jit - сдвиг шага 0..1, lsteps - шагов к
// светилу (2..6), haze - дымка (м: облако на высоте 1 км на таком расстоянии уходит в свет воздуха на 63 %),
// max_t - дальность (м). Свет - LIT(i) (CloudLight.pack). Выход: rgb - свет облаков (в цвете, с дымкой),
// a - пропускание.
vec4 cl_march(vec3 ro, vec3 rd, vec3 L, float n_steps, float jit, int lsteps, float haze, float max_t) {
	vec4 res = vec4(0.0, 0.0, 0.0, 1.0);
	if (LAYER_COUNT <= 0) {
		return res;
	}
	vec3 o = vec3(0.0, R_E + max(ro.y, 1.0), 0.0);
	float tmax = max_t;
	vec2 ge = cl_sphere(o, rd, R_E);
	if (ge.x > 0.0) {
		tmax = min(tmax, ge.x);
	}
	vec2 seg[6];
	int ns = 0;
	for (int i = 0; i < LAYER_COUNT; i++) {
		vec4 LA = LAYER(i * CL_VEC4);
		float ua = LAYER(i * CL_VEC4 + 4).x;
		vec2 s = cl_shell(o, rd, R_E + LA.x - ua, R_E + LA.y + ua);
		s.x = max(s.x, 0.0);
		s.y = min(s.y, tmax);
		if (s.y <= s.x) {
			continue;
		}
		int k = ns;
		while (k > 0 && seg[k - 1].x > s.x) {
			seg[k] = seg[k - 1];
			k--;
		}
		seg[k] = s;
		ns++;
	}
	int m = 0;
	for (int k = 0; k < ns; k++) {
		if (m > 0 && seg[k].x <= seg[m - 1].y) {
			seg[m - 1].y = max(seg[m - 1].y, seg[k].y);
		} else {
			seg[m] = seg[k];
			m++;
		}
	}
	if (m == 0) {
		return res;
	}
	float total = 0.0;
	for (int k = 0; k < m; k++) {
		total += seg[k].y - seg[k].x;
	}
	float cos_t = dot(rd, L);
	float fw = LIT(5).w;
	float ms = LIT(3).w;
	float ph0 = cl_phase(cos_t, fw, 1.0);
	float ph1 = cl_phase(cos_t, fw, 0.5);
	float ph2 = cl_phase(cos_t, fw, 0.25);
	// «порошок» от взгляда: со стороны солнца края светлые, впадины между клубами темнее; против солнца - нет
	float pk = LIT(2).w * (0.5 - 0.5 * cos_t);
	float floor_k = LIT(1).w;
	float fwc = 0.5 + 0.5 * cos_t;
	fwc *= fwc;
	float dfw = 0.7 + 1.3 * fw * fwc * fwc * fwc;
	bool atm = LIT(0).w > 0.5;
	// тёплый закат: у низкого светила свет на облаке насыщеннее (тонмаппер AgX обесцвечивает яркое)
	float satk = 1.0 + LIT(6).w * 0.7 * (1.0 - smoothstep(0.04, 0.4, L.y));
	float lgrow = lsteps < 6 ? 2.6 : 1.9;
	// шаг: не крупнее «близкого» (растёт с расстоянием) - длинный отрезок у горизонта иначе шагал бы по 0.5 км
	// сквозь облака в 1-2 км (полосы); всего шагов - не больше ~1.8 x n_steps (цена как в Mariner: до 1.6 x),
	// пустоту перешагивает безопасный шаг (sd), вход в облако уточняется мелкими шагами (fine)
	float near_ds = 6000.0 / max(n_steps, 8.0);
	int max_iter = int(n_steps * 1.8) + 12;
	float T = 1.0;
	vec3 col = vec3(0.0);
	float dist_w = 0.0;
	float h_w = 0.0;
	int iter = 0;
	int fine = 0;             // шагов мелко после входа в облако из пустоты (поверхность плотных облаков - десятки м)
	float last = 0.0;         // прошлый шаг по пустоте
	for (int k = 0; k < 6; k++) {
		if (k >= m || T < 0.015) {
			break;
		}
		float len = seg[k].y - seg[k].x;
		float nk = max(n_steps * len / max(total, 1.0), 8.0);
		float ds0 = len / nk;
		float t = seg[k].x + min(ds0, near_ds * (1.0 + seg[k].x / 8000.0)) * jit;
		for (int i = 0; i < 400; i++) {
			if (t > seg[k].y || T < 0.015 || iter >= max_iter) {
				break;
			}
			iter++;
			float ds = min(ds0, near_ds * (1.0 + t / 8000.0));
			if (fine > 0) {
				ds *= 0.3;
				fine--;
			}
			vec3 pc = o + rd * t;
			float rr = length(pc);
			vec3 wp = vec3(ro.x + rd.x * t, rr - R_E, ro.z + rd.z * t);
			float hf;
			float ak;
			float sd;
			float st = cl_extinction(wp, true, hf, ak, sd);
			if (st > 1e-7 && last > 0.0) {
				// вошли из пустоты: назад на прошлый шаг и дальше мелко - край облака не «лесенкой» по шагам марша
				t = max(t - last, seg[k].x);
				last = 0.0;
				fine = 6;
				continue;
			}
			if (st > 1e-7) {
				// к светилу в местной вертикали точки (у дальних облаков к солнцу - снизу: подсветка нижней кромки
				// после заката), шаги растущей длины, деталь - только в первых двух
				float mu = dot(pc, L) / rr;
				vec3 Ll = normalize(vec3(L.x, mu, L.z));
				float od = 0.0;
				float l = 60.0;
				// CL2 (цена): глубоко в облаке (видно < 30 %) деталь - только в первом шаге к светилу
				int jd = T > 0.3 ? 2 : 1;
				float odx = T > 0.3 ? 36.0 : 18.0;
				// CL2: точка выборки - случайная внутри своего отрезка (сдвиг по пикселю, кадру и шагу; накопление
				// по кадрам усредняет), а не на его конце: шаги к светилу растут (60 м .. 1.5 км), и выборка на конце
				// давала толщу «ступенями» - пелена Sc и тени клубов Cu одним тоном с резкой границей
				float lt = 0.0;
				float lu = fract(jit * 7.31 + float(iter) * 0.3819);
				for (int j = 0; j < 6; j++) {
					// CL2 (цена): толща уже такая, что свет солнца - только диффузия у предела темноты (глубоко в облаке,
					// где видно < 30 %, - раньше): дальше не шагаем
					if (j >= lsteps || od > odx) {
						break;
					}
					lu = fract(lu + 0.618034);
					float h2;
					float a2;
					float s2;
					od += cl_extinction(wp + Ll * (lt + l * lu), j < jd, h2, a2, s2) * l;
					lt += l;
					l *= lgrow;
				}
				// октавы многократного рассеяния (ослабление x0.5, вклад x0.5, фаза x0.5) + диффузия сквозь толщу
				// (два потока: степенной спад) - то, чего нет в октавах (глубже в толще), вперёд сильнее: просвет у
				// солнца в пелене. CL2: диффузия слабее и спадает круче (1/(1+k od)^2: была почти постоянной белой
				// добавкой - тени и впадины без рельефа, сплошные Sc - одним тоном); глубже - предел темноты
				float e4 = exp(-od * 0.25);
				float s_l = ph0 * exp(-od) + ms * (0.5 * ph1 * exp(-od * 0.5) + 0.25 * ph2 * e4
					+ CL_DIFF * dfw / ((1.0 + CL_DIFF_K * od) * (1.0 + CL_DIFF_K * od)));
				s_l *= mix(1.0, 1.0 - exp(-st * 600.0), pk);
				vec3 sunc = LIT(0).rgb;
				if (atm) {
					sunc *= exp(-cl_light_tau(wp.y, mu));
					sunc = max(mix(vec3(dot(sunc, vec3(0.2126, 0.7152, 0.0722))), sunc, satk), vec3(0.0));
				}
				// окружающий: снизу - земля и горизонт (+ доля неба сбоку), сверху - небо; толща снизу затеняет
				// степенно и не ниже доли потолка
				float up = clamp(hf, 0.0, 1.0);
				vec3 amb = mix(LIT(2).rgb + LIT(1).rgb * 0.1, LIT(1).rgb, up * up * (3.0 - 2.0 * up));
				amb *= LIT(4).w * ak;
				// CL2: потолок темноты - на весь свет точки (солнце + небо), мягко: светлее порога - почти без
				// изменений (тени и впадины сохраняют рельеф), темнее - подтягивается к порогу; порог - доля
				// изотропно освещённого облака (солнце на высоте точки) и неба, цвет - их смесь
				vec3 Ls = sunc * s_l + amb;
				vec3 fc = floor_k * (sunc * 0.05 + LIT(1).rgb * 0.7);
				float fy = max(dot(fc, vec3(0.2126, 0.7152, 0.0722)), 1e-6);
				float ry = dot(Ls, vec3(0.2126, 0.7152, 0.0722)) / fy;
				Ls += fc * (pow(ry * ry * ry + 1.0, 0.3333333) - ry);   // мягкий максимум (колено p = 3)
				float tr = exp(-st * ds);
				float a = T * (1.0 - tr);
				col += a * Ls;
				dist_w += t * a;
				h_w += wp.y * a;
				T *= tr;
				t += ds;
			} else {
				last = fine > 0 ? 0.0 : max(ds * 1.6, sd);
				t += fine > 0 ? ds : last;        // пусто: шаг крупнее, до башен Cb - сразу
			}
		}
	}
	float wsum = max(1.0 - T, 1e-4);
	// воздушная перспектива по расстоянию до облака: воздух у земли плотнее (облака на высоте яснее); ближние 3 км -
	// без дымки (плотная пелена над головой не просвечивает); дальние уходят в свет воздуха, а не в чистое небо
	float hc = h_w / wsum;
	float dens = exp(-max(hc - 1000.0, 0.0) / 3000.0);
	float fade = exp(-max(dist_w / wsum - 3000.0, 0.0) * dens / max(haze, 1000.0));
	col = col * fade + cl_air(rd) * (1.0 - T) * (1.0 - fade);
	return vec4(col, T);
}
