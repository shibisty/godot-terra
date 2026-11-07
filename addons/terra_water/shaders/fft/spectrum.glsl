#[compute]
#version 450
// Спектр моря: целевая амплитуда A(k) по JONSWAP (ветер) + узкая зыбь, A(k) тянется к цели с постоянной
// времени по длине волны (рябь встаёт за секунды, крупная волна - за десятки секунд).
// Каскад c хранит только свою полосу |k| - каскады не дублируют энергию.
// W23: 4-й каскад (c3, плитка ~5 м) - рябь 0.5 м - 4.5 см: капиллярно-гравитационная дисперсия
// ω² = (g k + σ/ρ k³)·tanh(k h), только ветер (без зыби), свой масштаб (доля дисперсии наклонов Кокса-Манка, ЦП:
// OceanFFT.ripple_alpha_for) с плавным переходом от масштаба ветрового моря у границы 0.5 м (спектр непрерывен) и
// капиллярным хвостом (кривизна растёт к капиллярной области как c_границы / c(k), Elfouhaily 1997); встаёт и
// гаснет за ~1 с.
// W24: мелководье - спектр TMA (Bouws et al. 1985): JONSWAP × φ(ω, h) Китайгородского (кусочное приближение
// Thompson & Vincent 1983, как OceanFFT.tma_phi) у ветрового моря и зыби; перевод S(ω) -> S(k) по полной групповой
// скорости dω/dk (с производной tanh(kh)) - на ЦП масштаб alpha нормирован по тому же ∫ J φ dω.
layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;
layout(r32f, set = 0, binding = 0) uniform image2DArray amp_img;

layout(push_constant, std430) uniform Params {
	vec4 tile;   // L0, L1, L2, L3
	vec4 wind;   // dir.xy, omega_p, alpha (масштаб к Hs)
	vec4 swell;  // dir.xy, omega_p, alpha
	vec4 misc;   // norm ветра, norm зыби, dt, snap (1 - сразу к цели)
	vec4 band;   // граница 0|1, граница 1|2, граница 2|3 (λ 0.5 м), k_max ряби
	vec4 spread; // W10: степень по ветру n_p, степень против ветра n_m, доля волн против ветра; W20: спад степени выше пика
	vec4 rip;    // W23: масштаб ряби (alpha), σ/ρ (м³/с²), глубина (м), N
} pc;

const float G = 9.81;
const float PI = 3.14159265;

// интеграл cos^n по полукругу (приближение, n >= 0.5; ошибка < 3 %)
float cos_int(float n) {
	return sqrt(2.0 * PI / (n + 0.5));
}

float jonswap(float w, float wp, float gamma) {
	float r = wp / w;
	float s = pow(w, -5.0) * exp(-1.25 * r * r * r * r);
	float sigma = w <= wp ? 0.07 : 0.09;
	float d = (w - wp) / (sigma * wp);
	return s * pow(gamma, exp(-0.5 * d * d));
}

// W24: множитель глубины Китайгородского (TMA): 1 на глубокой воде, гасит длинные волны на мелководье
float tma_phi(float w, float h) {
	float wh = w * sqrt(max(h, 0.01) / G);
	if (wh <= 1.0) {
		return 0.5 * wh * wh;
	}
	if (wh < 2.0) {
		return 1.0 - 0.5 * (2.0 - wh) * (2.0 - wh);
	}
	return 1.0;
}

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	int N = int(pc.rip.w);
	if (id.x >= N || id.y >= N) {
		return;
	}
	int c = id.z;
	float L = pc.tile[c];
	ivec2 n = ivec2(id.x < N / 2 ? id.x : id.x - N, id.y < N / 2 ? id.y : id.y - N);
	vec2 k = vec2(n) * (2.0 * PI / L);
	float kl = length(k);
	float kmin = c == 0 ? 0.0 : pc.band[c - 1];
	float kmax = pc.band[c];
	float target = 0.0;
	if (kl > 1e-6 && kl >= kmin && kl < kmax && n.x != -N / 2 && n.y != -N / 2) {
		// дисперсия с глубиной и (W23) поверхностным натяжением
		float kh = min(kl * pc.rip.z, 20.0);
		float th = tanh(kh);
		float w = sqrt((G * kl + pc.rip.y * kl * kl * kl) * th);
		vec2 kd = k / kl;
		// W10: угловое распределение как «модифицированный спектр Филлипса» (Lars Schmidt, прототип воды 2018):
		// по ветру cos^n_p, против ветра доля d * |cos|^n_m (встречная толчея); нормировка (интеграл по кругу = 1)
		// считается на ЦП (misc.x). n_p ~2 - широкий веер, крест волн; 6-10 - длинные согласованные гребни.
		float ct = dot(kd, pc.wind.xy);
		float dwind;
		if (pc.spread.w > 0.0 && w > pc.wind.z) {
			// W20: короткие волны молодого (штормового) моря идут веером - степень падает выше пика
			// (Mitsuyasu, Hasselmann: s ~ (w/wp)^-2.5); мелкие волны пересекают крупные под углом - грани
			float np = max(pc.spread.x * pow(w / pc.wind.z, -pc.spread.w), 1.0);
			float nm = max(np * 0.5, 0.5);
			float norm = 1.0 / (cos_int(np) + pc.spread.z * cos_int(nm));
			dwind = norm * (ct >= 0.0 ? pow(ct, np) : pc.spread.z * pow(-ct, nm));
		} else {
			dwind = pc.misc.x * (ct >= 0.0 ? pow(ct, pc.spread.x) : pc.spread.z * pow(-ct, pc.spread.y));
		}
		float S;
		if (c == 3) {
			// W23: рябь - от ветра; у границы масштаб ветрового моря, дальше - свой, с капиллярным хвостом
			float kb = pc.band.z;
			float cb = sqrt(G / kb + pc.rip.y * kb);     // фазовая скорость на границе (глубокая вода)
			float s = smoothstep(kb, 2.0 * kb, kl);
			float a = mix(pc.wind.w, pc.rip.x * cb / (w / kl), s);
			S = a * jonswap(w, pc.wind.z, 3.3) * dwind;
		} else {
			S = pc.wind.w * jonswap(w, pc.wind.z, 3.3) * dwind;
			float cs = max(dot(kd, pc.swell.xy), 0.0);
			float c2 = cs * cs, c4 = c2 * c2, c8 = c4 * c4;
			S += pc.swell.w * jonswap(w, pc.swell.z, 7.0) * pc.misc.y * c8 * c8;
		}
		S *= tma_phi(w, pc.rip.z);    // W24: TMA (у ряби на любой глубине >= 0.5 м φ = 1)
		// S(omega,theta) -> S(kx,kz): dω/dk = [(g + 3 σ/ρ k²) tanh(kh) + (g k + σ/ρ k³) h sech²(kh)] / 2ω
		// (W23 - натяжение; W24 - член sech² мелководья, на глубине kh >> 1 нуль, как раньше)
		float dwdk = ((G + 3.0 * pc.rip.y * kl * kl) * th + (G * kl + pc.rip.y * kl * kl * kl) * pc.rip.z * (1.0 - th * th)) / (2.0 * w);
		float Sk = S * dwdk / kl;
		float dk = 2.0 * PI / L;
		target = sqrt(2.0 * Sk * dk * dk);
	}
	float cur = imageLoad(amp_img, id).r;
	float lam = 2.0 * PI / max(kl, 1e-4);
	float tau = c == 3 ? 1.0 : 3.0 + lam * 0.18;    // W23: рябь отвечает на ветер за ~секунду
	cur = pc.misc.w > 0.5 ? target : mix(cur, target, 1.0 - exp(-pc.misc.z / tau));
	imageStore(amp_img, id, vec4(cur, 0.0, 0.0, 0.0));
}
