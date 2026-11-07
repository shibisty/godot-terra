#[compute]
#version 450
// Ближняя волновая сетка (W21: общая для всех источников в её области; уравнение волн с затуханием, как
// iWave/Тессендорф). Источники:
//  - своё судно: «давление» по осадке в каждой точке обвода (hull.gdshaderinc) - носовая волна, расходящиеся волны
//    Кельвина, кильватер, удары при вертикальной качке; волны, бегущие на борт, гасятся внутри пятна (без отражения);
//  - прочие тела (BuoyantBody, сорванные контейнеры, шлюпки, гидроциклы): эллипс ватерлинии с глубиной впадины
//    head (с CPU: NearWater.source_head - по осадке и скорости с числом Фруда: малое быстрое судно даёт
//    относительно крупную волну), те же правила;
//    W7: по краю эллипса - кольцо пены по ватерлинии (сила с CPU: NearWater.contact_foam - погода, ход), карта
//    пены уносит его следом и гасит - пена у всего, что плавает, даже у неподвижного;
//  - всплески (Ocean.splash): мгновенная воронка «мексиканская шляпа» (объём 0) - расходятся кольца.
// Выход: вид (r - высота, g - пена у тел и на рушащихся гребнях) для шейдера моря и карты пены; поток
// (h, vy, vx, vz) для физики (чтение на CPU) и переноса пены: высота и вертикальная скорость - БЕЗ своей впадины
// тела в его пятне (тело не тонет в собственном следе), горизонтальная - оценка скорости частиц бегущей волны.
// Сетка мировая (север/восток), центр следует за фокусом шагом в целую клетку - сдвиг учитывается при чтении.
// Terra (WT10): своё судно (обводы hull.gdshaderinc) - за WATER_SHIP (в аддоне не определён: судна нет).
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(r32f, set = 0, binding = 0) uniform restrict readonly image2D h_in;
layout(r32f, set = 0, binding = 1) uniform restrict readonly image2D v_in;
layout(r32f, set = 0, binding = 2) uniform restrict writeonly image2D h_out;
layout(r32f, set = 0, binding = 3) uniform restrict writeonly image2D v_out;
layout(rg16f, set = 0, binding = 4) uniform restrict writeonly image2D vis_out;    // r - высота, g - пена
layout(rgba16f, set = 0, binding = 5) uniform restrict writeonly image2D flow_out; // h, vy, vx, vz (физика)
layout(set = 0, binding = 6, std430) restrict readonly buffer Sources {
	vec4 src[];   // на источник 2 vec4: (центр x, z, вперёд x, z), (полудлина, полуширина, глубина впадины, -);
	              // после MAX_SOURCES источников - всплески: (x, z, радиус, амплитуда)
};

layout(push_constant, std430) uniform Params {
	mat4 ship_inv;     // мир -> корабль
	vec4 grid;         // начало x, z (мир), шаг клетки м, N
	vec4 sim;          // dt, скорость волны c, затухание, сила корпуса (× «Ship wake» × Фруд)
	ivec4 shift;       // сдвиг сетки в клетках (x, z) с прошлого шага; число источников; число всплесков
	vec4 misc;         // уровень моря, индекс первого всплеска в src, судно есть (1/0), -
} P;

// WATER_SHIP (Mariner): #include "../hull.gdshaderinc" - обводы судна; в Terra судна нет (include RDShaderFile
// обрабатывается до #ifdef, поэтому строки нет совсем)

float rd_h(ivec2 q, int n) {
	if (q.x < 0 || q.y < 0 || q.x >= n || q.y >= n) {
		return 0.0;
	}
	return imageLoad(h_in, q).r;
}

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	int n = int(P.grid.w);
	if (p.x >= n || p.y >= n) {
		return;
	}
	ivec2 q = p + P.shift.xy;            // та же точка мира в прошлой сетке
	float h = rd_h(q, n);
	float v = (q.x < 0 || q.y < 0 || q.x >= n || q.y >= n) ? 0.0 : imageLoad(v_in, q).r;
	float hxp = rd_h(q + ivec2(1, 0), n);
	float hxm = rd_h(q - ivec2(1, 0), n);
	float hzp = rd_h(q + ivec2(0, 1), n);
	float hzm = rd_h(q - ivec2(0, 1), n);
	float lap = hxp + hxm + hzp + hzm - 4.0 * h;
	float dx = P.grid.z;
	float dt = P.sim.x;
	float c = P.sim.y;
	float acc = c * c * lap / (dx * dx);  // вертикальное ускорение воды
	v += acc * dt;
	v *= 1.0 - P.sim.z * dt;
	vec2 wxz = P.grid.xy + (vec2(p) + 0.5) * dx;

	// --- источники: глубина впадины (target < 0) и вес пятна (1 - внутри, мягко к краю)
	float target = 0.0;
	float wk = 0.0;
	float contact = 0.0;   // W7: кольцо пены по ватерлинии тела (сила - b.w, по скорости и погоде)
#ifdef WATER_SHIP
	if (P.misc.z > 0.5) {
		// своё судно: осадка в точке (ватерлиния - средний уровень моря в осях судна)
		vec3 lp = (P.ship_inv * vec4(wxz.x, P.misc.x, wxz.y, 1.0)).xyz;
		if (abs(lp.z) < 86.0) {
			float hw = hl_half_at(lp.z, lp.y);
			if (hw > 0.0 && abs(lp.x) < hw) {
				float yk = hl_keel_y(lp.z);
				float draft = clamp(lp.y - yk, 0.0, 12.0) * smoothstep(hw, hw * 0.6, abs(lp.x));
				if (draft > 0.0) {
					target = -P.sim.w * draft;
					wk = 1.0;
				}
			}
		}
	}
#endif
	for (int i = 0; i < P.shift.z; i++) {
		vec4 a = src[i * 2];
		vec4 b = src[i * 2 + 1];
		vec2 d = wxz - a.xy;
		float r = max(b.x, b.y) * 1.5 + dx;
		if (dot(d, d) > r * r) {
			continue;
		}
		float lx = dot(d, a.zw);                       // вдоль
		float lz = dot(d, vec2(-a.w, a.z));            // поперёк
		float e = (lx * lx) / (b.x * b.x) + (lz * lz) / (b.y * b.y);
		float qe = (sqrt(e) - 1.0) / 0.3;
		contact = max(contact, b.w * exp(-qe * qe));
		if (e < 1.0) {
			float w = smoothstep(1.0, 0.55, e);
			target = min(target, -b.z * smoothstep(1.0, 0.25, e));
			wk = max(wk, w);
		}
	}
	float foam = 0.0;
	if (wk > 0.0) {
		float k = 6.0 * dt * wk;
		v = mix(v, (target - h) / max(dt, 1e-4) * 0.5, clamp(k, 0.0, 1.0));
		foam = clamp(abs(v) * 0.4, 0.0, 1.0) * wk;
	}
	// всплески (только на первом подшаге кадра): воронка с валом, объём 0 - (1 - s) e^-s, s = r^2 / R^2
	int s0 = int(P.misc.y);
	for (int i = 0; i < P.shift.w; i++) {
		vec4 s = src[s0 + i];
		vec2 d = wxz - s.xy;
		float R = max(s.z, dx);
		float rr = dot(d, d) / (R * R);
		if (rr < 9.0) {
			h -= s.w * (1.0 - rr) * exp(-rr);
		}
	}
	// губка у края сетки
	int e = min(min(p.x, p.y), min(n - 1 - p.x, n - 1 - p.y));
	float sponge = smoothstep(0.0, 18.0, float(e));
	v *= mix(0.9, 1.0, sponge);
	h += v * dt;
	h *= mix(0.97, 1.0, sponge);
	h = clamp(h, -4.0, 4.0);
	imageStore(h_out, p, vec4(h));
	imageStore(v_out, p, vec4(v));
	// пена: у тел - по скорости воды в пятне; вне пятен - бурление (быстрая вертикаль) и рушащийся гребень
	// (вертикальное ускорение гребня < -g/2)
	float outside = 1.0 - wk;
	foam = max(foam, smoothstep(1.2, 3.0, abs(v)) * outside * 0.6);   // правка 31.10: волны от качки тела - не бурление
	foam = max(foam, smoothstep(0.45, 0.8, -acc / 9.81) * step(0.05, h) * outside * 0.7);
	foam = max(foam, contact);
	imageStore(vis_out, p, vec4(h * sponge, foam, 0.0, 0.0));
	// физика: без своей впадины тела в пятне; скорость частиц бегущей волны - вдоль переноса фазы
	// (направление -(dh/dt) * grad h, для глубокой воды u = (g / c) h)
	vec2 grad = vec2(hxp - hxm, hzp - hzm) / (2.0 * dx);
	vec2 pd = -v * grad;
	float pl = length(pd);
	vec2 uh = pl > 1e-5 ? pd / pl * (9.81 / max(c, 0.5)) * h * smoothstep(1e-4, 1e-2, pl) : vec2(0.0);
	float ul = length(uh);
	if (ul > 2.0) {
		uh *= 2.0 / ul;
	}
	float h_free = h - target * wk;
	imageStore(flow_out, p, vec4(h_free, v * outside, uh * outside) * sponge);
}
