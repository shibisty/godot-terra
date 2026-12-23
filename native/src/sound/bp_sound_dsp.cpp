// Physical sound runtime (port of dsp.ts of blueprintsjs, MIT). See bp_sound_dsp.h.
#include "bp_sound_dsp.h"

#include <algorithm>
#include <cmath>

namespace bpsound {

int32_t to_int32(double x) {
	if (!std::isfinite(x)) return 0;
	double t = std::trunc(x);
	double m = std::fmod(t, 4294967296.0);
	if (m < 0) m += 4294967296.0;
	uint32_t u = (uint32_t)m;
	return (int32_t)u;
}

/* ------------------------------------------------------------------ random */
Rng::Rng(uint32_t seed) {
	s = seed ? seed : 0x9e3779b9u;
	spare = NAN;
}

static inline uint32_t imul(uint32_t a, uint32_t b) { return a * b; }

double Rng::next() {
	s = s + 0x6d2b79f5u;
	uint32_t t = s;
	t = imul(t ^ (t >> 15), t | 1u);
	t ^= t + imul(t ^ (t >> 7), t | 61u);
	return (double)(t ^ (t >> 14)) / 4294967296.0;
}

double Rng::gauss() {
	if (spare == spare) {
		double g = spare;
		spare = NAN;
		return g;
	}
	double u = next();
	while (u < 1e-12) u = next();
	double v = next();
	double m = js::sqrt(-2 * js::log(u));
	spare = m * js::sin(TAU * v);
	return m * js::cos(TAU * v);
}

/* ------------------------------------------------------------------ air */
double air_alpha(double f, double tc, double rh, double kPa) {
	double T = tc + 273.15;
	double T0 = 293.15;
	double pr = 101.325;
	double pa = kPa;
	double C = -6.8346 * js::pow(273.16 / T, 1.261) + 4.6151;
	double h = rh * js::pow(10, C) * (pr / pa);
	double frO = (pa / pr) * (24 + (4.04e4 * h * (0.02 + h)) / (0.391 + h));
	double frN = (pa / pr) * js::pow(T / T0, -0.5) * (9 + 280 * h * js::exp(-4.17 * (js::pow(T / T0, -1.0 / 3) - 1)));
	double f2 = f * f;
	return (8.686 * f2 *
			(1.84e-11 * (pr / pa) * js::sqrt(T / T0) +
					js::pow(T / T0, -2.5) * ((0.01275 * js::exp(-2239.1 / T)) / (frO + f2 / frO) + (0.1068 * js::exp(-3352 / T)) / (frN + f2 / frN))));
}

Air::Air(double p_sr) : sr(p_sr) {
	for (int i = 0; i < N; i++) k[i] = fc[i] = 0;
	c = sound_speed(20);
	set(20, 50, 101.325);
}

void Air::set(double p_tc, double p_rh, double p_kPa) {
	p_tc = clamp(js::truthy(p_tc) ? p_tc : 0, -40, 50);
	p_rh = clamp(js::truthy(p_rh) ? p_rh : 0, 1, 100);
	p_kPa = clamp(js::truthy(p_kPa) ? p_kPa : 101.325, 50, 110);
	double k0 = js::round(p_tc * 4), k1 = js::round(p_rh), k2 = js::round(p_kPa * 4);
	if (has_key && same(k0, key[0]) && same(k1, key[1]) && same(k2, key[2])) return;
	has_key = true;
	key[0] = k0;
	key[1] = k1;
	key[2] = k2;
	tc = p_tc;
	rh = p_rh;
	kPa = p_kPa;
	c = sound_speed(tc);
	rho = (kPa * 1000) / (287.05 * (tc + 273.15));
	double fMax = js::min(20000, sr * 0.45);
	double lr = js::log(dMax / dMin);
	for (int i = 0; i < N; i++) {
		double d = dMin * js::exp((lr * i) / (N - 1));
		double f = INF;
		if (air_alpha(fMax, tc, rh, kPa) * d >= 3) {
			double lo = js::log(10);
			double hi = js::log(fMax);
			for (int it = 0; it < 40; it++) {
				double mid = 0.5 * (lo + hi);
				if (air_alpha(js::exp(mid), tc, rh, kPa) * d >= 3) hi = mid;
				else lo = mid;
			}
			f = js::exp(0.5 * (lo + hi));
		}
		fc[i] = f;
		k[i] = f == INF ? 1 : 1 - js::exp((-TAU * f) / sr);
	}
}

double Air::idx(double d) const {
	return (js::log(clamp(d, dMin, dMax) / dMin) / js::log(dMax / dMin)) * (N - 1);
}

static inline int js_index(double x) {
	// Math.min(N - 2, Math.floor(x)) used as an index: NaN reads undefined (NaN arithmetic) — kept as NaN by callers.
	return (int)x;
}

double Air::cutoff(double d) const {
	double x = idx(d);
	double fi = js::min(N - 2, js::floor(x));
	if (fi != fi) return NAN;
	int i = js_index(fi);
	double a = fc[i];
	double b = fc[i + 1];
	if (a == INF || b == INF) return a == INF && b == INF ? INF : js::min(a, b);
	return a + (b - a) * (x - i);
}

double Air::coef(double d) const {
	double x = idx(d);
	double fi = js::min(N - 2, js::floor(x));
	if (fi != fi) return NAN;
	int i = js_index(fi);
	return k[i] + (k[i + 1] - k[i]) * (x - i);
}

/* ------------------------------------------------------------------ filters */
Biquad &Biquad::set(int type, double sr, double f, double q, double db) {
	double nkey = f * 1e3 + q * 7.31 + db * 0.17 + (double)type * 1e9;
	if (nkey == key) return *this;
	key = nkey;
	double w = (TAU * clamp(f, 1, sr * 0.49)) / sr;
	double cw = js::cos(w);
	double sw = js::sin(w);
	double al = sw / (2 * js::max(q, 1e-3));
	double A = js::pow(10, db / 40);
	double nb0, nb1, nb2, na0, na1, na2;
	switch (type) {
		case BQ_HIGHPASS:
			nb0 = (1 + cw) / 2;
			nb1 = -(1 + cw);
			nb2 = nb0;
			na0 = 1 + al;
			na1 = -2 * cw;
			na2 = 1 - al;
			break;
		case BQ_BANDPASS:
			nb0 = al;
			nb1 = 0;
			nb2 = -al;
			na0 = 1 + al;
			na1 = -2 * cw;
			na2 = 1 - al;
			break;
		case BQ_NOTCH:
			nb0 = 1;
			nb1 = -2 * cw;
			nb2 = 1;
			na0 = 1 + al;
			na1 = -2 * cw;
			na2 = 1 - al;
			break;
		case BQ_ALLPASS:
			nb0 = 1 - al;
			nb1 = -2 * cw;
			nb2 = 1 + al;
			na0 = 1 + al;
			na1 = -2 * cw;
			na2 = 1 - al;
			break;
		case BQ_PEAK:
			nb0 = 1 + al * A;
			nb1 = -2 * cw;
			nb2 = 1 - al * A;
			na0 = 1 + al / A;
			na1 = -2 * cw;
			na2 = 1 - al / A;
			break;
		case BQ_LOWSHELF: {
			double s = 2 * js::sqrt(A) * al;
			nb0 = A * (A + 1 - (A - 1) * cw + s);
			nb1 = 2 * A * (A - 1 - (A + 1) * cw);
			nb2 = A * (A + 1 - (A - 1) * cw - s);
			na0 = A + 1 + (A - 1) * cw + s;
			na1 = -2 * (A - 1 + (A + 1) * cw);
			na2 = A + 1 + (A - 1) * cw - s;
			break;
		}
		case BQ_HIGHSHELF: {
			double s = 2 * js::sqrt(A) * al;
			nb0 = A * (A + 1 + (A - 1) * cw + s);
			nb1 = -2 * A * (A - 1 + (A + 1) * cw);
			nb2 = A * (A + 1 + (A - 1) * cw - s);
			na0 = A + 1 - (A - 1) * cw + s;
			na1 = 2 * (A - 1 - (A + 1) * cw);
			na2 = A + 1 - (A - 1) * cw - s;
			break;
		}
		default:
			nb0 = (1 - cw) / 2;
			nb1 = 1 - cw;
			nb2 = nb0;
			na0 = 1 + al;
			na1 = -2 * cw;
			na2 = 1 - al;
	}
	b0 = nb0 / na0;
	b1 = nb1 / na0;
	b2 = nb2 / na0;
	a1 = na1 / na0;
	a2 = na2 / na0;
	return *this;
}

double Noise::pink() {
	double w = rng->white();
	b[0] = 0.99886 * b[0] + w * 0.0555179;
	b[1] = 0.99332 * b[1] + w * 0.0750759;
	b[2] = 0.969 * b[2] + w * 0.153852;
	b[3] = 0.8665 * b[3] + w * 0.3104856;
	b[4] = 0.55 * b[4] + w * 0.5329522;
	b[5] = -0.7616 * b[5] - w * 0.016898;
	double y = b[0] + b[1] + b[2] + b[3] + b[4] + b[5] + b[6] + w * 0.5362;
	b[6] = w * 0.115926;
	return y * 0.19;
}

double Osc::tick(int shape, double f) {
	ph += f / sr;
	ph -= js::floor(ph);
	double p = ph;
	switch (shape) {
		case 1:
			return 2 * p - 1;
		case 2:
			return p < 0.5 ? 1 : -1;
		case 3:
			return 1 - 4 * js::abs(p - 0.5);
		default:
			return js::sin(TAU * p);
	}
}

Delay::Delay(double p_sr, double maxSec) : sr(p_sr) {
	type = OBJ_DELAY;
	n = 1 << (int)js::ceil(js::log2(js::max(16, maxSec * p_sr + 4)));
	buf.assign(n, 0.f);
}

double Delay::tick(double x, double sec, double fb) {
	double d = clamp(sec * sr, 1, n - 3);
	double i = js::floor(d);
	double fr = d - i;
	int m = n - 1;
	double a = buf[to_int32(w - i) & m];
	double b = buf[to_int32(w - i - 1) & m];
	double y = a + (b - a) * fr;
	buf[w] = (float)(x + y * fb);
	w = (w + 1) & m;
	return y;
}

Ring::Ring(int n) {
	size = 1 << (int)js::ceil(js::log2(n));
	L.assign(size, 0.f);
	R.assign(size, 0.f);
	mask = size - 1;
}

/* ------------------------------------------------------------------ impacts */
Impacts::Impacts(int p_cap) : cap(p_cap), m(p_cap, 0.0), v(p_cap, 0.0), D(p_cap, 0.0), x(p_cap, 0.0), z(p_cap, 0.0), dh(p_cap, 0.0), e(p_cap, 0.0), liq(p_cap, 0.0), tau(p_cap, 0.0), w(p_cap, 0.0), kind(p_cap, 0.0) {}

int Impacts::push(double pm, double pv, double pD, double px, double pz, double pdh, double pe, double pliq, double ptau, double pw, double pkind) {
	int i = n;
	if (i >= cap) return -1;
	m[i] = pm;
	v[i] = pv;
	D[i] = pD;
	x[i] = px;
	z[i] = pz;
	dh[i] = pdh;
	e[i] = pe;
	liq[i] = pliq;
	tau[i] = ptau;
	w[i] = pw;
	kind[i] = pkind;
	n = i + 1;
	return i;
}

int Impacts::copy(const Impacts &s, int i) {
	return push(s.m[i], s.v[i], s.D[i], s.x[i], s.z[i], s.dh[i], s.e[i], s.liq[i], s.tau[i], s.w[i], s.kind[i]);
}

Impacts &Merge::tick(const Impacts &a, const Impacts &b, const Impacts &c, const Impacts &d) {
	out.n = 0;
	const Impacts *s[4] = {&a, &b, &c, &d};
	for (int k = 0; k < 4; k++)
		for (int i = 0; i < s[k]->n; i++) out.copy(*s[k], i);
	return out;
}

void Split::tick(const Impacts &src, double a, double b, double c, double d) {
	outs[0].n = outs[1].n = outs[2].n = outs[3].n = 0;
	a = js::max(0, a);
	b = js::max(0, b);
	c = js::max(0, c);
	d = js::max(0, d);
	double s = a + b + c + d;
	if (s <= 0) return;
	for (int i = 0; i < src.n; i++) {
		double u = rng->next() * s;
		outs[u < a ? 0 : u < a + b ? 1 : u < a + b + c ? 2 : 3].copy(src, i);
	}
}

/* ------------------------------------------------------------------ precipitation */
void Precip::config(double rate, double near, double far, double dh, double cover, double capN, double capF, double lam) {
	double nk[8] = {rate, near, far, dh, cover, capN, capF, lam};
	if (has_key) {
		bool eq = true;
		for (int i = 0; i < 8; i++)
			if (!same(nk[i], key[i])) eq = false;
		if (eq) return;
	}
	has_key = true;
	for (int i = 0; i < 8; i++) key[i] = nk[i];
	near = js::max(0.05, near);
	far = js::max(near, far);
	c_near = near;
	c_far = far;
	c_dh = dh;
	c_cover = clamp(cover, 0, 1);
	c_lam = lam;
	double d0 = hail ? 5 : 0.1;
	double d1 = hail ? 50 : 6;
	nb = hail ? 225 : 118;
	dD = (d1 - d0) / nb;
	double R = js::max(0, rate);
	double lamb = hail ? js::max(0.05, lam) : 4.1 * js::pow(js::max(R, 1e-3), -0.21);
	double rho = hail ? RHO_ICE : RHO_W;
	double water = 0;
	std::vector<double> F(nb, 0.0);
	for (int i = 0; i < nb; i++) {
		double D = d0 + (i + 0.5) * dD;
		double v = hail ? hail_vt(D) : rain_vt(D);
		F[i] = js::exp(-lamb * D) * v * dD;
		water += F[i] * ((PI / 6) * js::pow(D * 1e-3, 3)) * (rho / RHO_W);
		Dt[i] = D;
	}
	double N0 = R > 0 ? R / 3.6e6 / water : 0;
	double fl = 0, k = 0, q = 0, dSum = 0;
	std::vector<double> Q(nb, 0.0);
	for (int i = 0; i < nb; i++) {
		double D = Dt[i];
		double v = hail ? hail_vt(D) : rain_vt(D);
		double m = rho * (PI / 6) * js::pow(D * 1e-3, 3);
		double f = F[i] * N0;
		fl += f;
		dSum += f * D;
		k += f * 0.5 * m * v * v;
		Q[i] = f * js::sqrt(0.5 * m * v * v);
		q += Q[i];
	}
	flux = fl;
	ke = k;
	meanD = fl > 0 ? dSum / fl : 0;
	double acc = 0;
	for (int i = 0; i < nb; i++) {
		acc += q > 0 ? Q[i] / q : 1.0 / nb;
		cdf[i] = acc;
		double pTrue = fl > 0 ? (F[i] * N0) / fl : 0;
		double pDraw = q > 0 ? Q[i] / q : 1.0 / nb;
		wt[i] = pDraw > 0 ? js::sqrt(pTrue / pDraw) : 0;
	}
	double aN = PI * near * near * c_cover;
	double aF = PI * (far * far - near * near) * c_cover;
	trueN = fl * aN;
	trueF = fl * aF;
	rateN = js::min(trueN, js::max(1, capN));
	rateF = js::min(trueF, js::max(1, capF));
	wN = rateN > 0 ? js::sqrt(trueN / rateN) : 0;
	wF = rateF > 0 ? js::sqrt(trueF / rateF) : 0;
	leftN = -1;
	leftF = -1;
}

int Precip::bin() {
	double u = rng->next();
	int lo = 0, hi = nb - 1;
	while (lo < hi) {
		int mid = (lo + hi) >> 1;
		if (cdf[mid] < u) lo = mid + 1;
		else hi = mid;
	}
	return lo;
}

void Precip::emit(double r0, double r1, double w) {
	int b = bin();
	double D = Dt[b] + (rng->next() - 0.5) * dD;
	double v = hail ? hail_vt(D) : rain_vt(D);
	double rho = hail ? RHO_ICE : RHO_W;
	double m = rho * (PI / 6) * js::pow(D * 1e-3, 3);
	double r = js::sqrt(r0 * r0 + rng->next() * (r1 * r1 - r0 * r0));
	double a = rng->next() * TAU;
	out.push(m, v, D * 1e-3, r * js::sin(a), -r * js::cos(a), c_dh, hail ? 0.5 : 0, hail ? 0 : 1, 0, w * wt[b], hail ? 2 : 1);
}

Impacts &Precip::tick() {
	Impacts &o = out;
	o.n = 0;
	if (rateN > 0) {
		if (leftN < 0) leftN = (rng->exp() * sr) / rateN;
		leftN -= 1;
		while (leftN <= 0 && o.n < o.cap) {
			emit(0, c_near, wN);
			leftN += (rng->exp() * sr) / rateN;
		}
	}
	if (rateF > 0 && c_far > c_near) {
		if (leftF < 0) leftF = (rng->exp() * sr) / rateF;
		leftF -= 1;
		while (leftF <= 0 && o.n < o.cap) {
			emit(c_near, c_far, wF);
			leftF += (rng->exp() * sr) / rateF;
		}
	}
	return o;
}

Impacts &Drips::tick(double rate, double Dmm, double fall, double radius, double dh) {
	Impacts &o = out;
	o.n = 0;
	if (!(rate > 0)) return o;
	if (left < 0) left = (rng->exp() * sr) / rate;
	left -= 1;
	while (left <= 0 && o.n < o.cap) {
		left += (rng->exp() * sr) / rate;
		double D = js::max(0.5, Dmm * (1 + 0.12 * rng->gauss())) * 1e-3;
		double v = js::min(rain_vt(D * 1e3), js::sqrt(2 * G * js::max(0.01, fall)));
		double r = radius * js::sqrt(rng->next());
		double a = rng->next() * TAU;
		o.push(RHO_W * (PI / 6) * D * D * D, v, D, r * js::sin(a), -r * js::cos(a), dh, 0, 1, 0, 1, 3);
	}
	return o;
}

void External::push(const float *data, int len, double span) {
	int n = (int)js::floor(len / 8.0);
	for (int k = 0; k < n; k++) {
		if (tail - head >= CAP) head++;
		int j = (int)(tail % CAP);
		for (int f = 0; f < 8; f++) q[j * 8 + f] = data[k * 8 + f];
		t[j] = (double)now + js::floor(((k + jitter->next()) / js::max(1, n)) * span * sr);
		tail++;
	}
}

Impacts &External::tick() {
	Impacts &o = out;
	o.n = 0;
	while (head < tail && o.n < o.cap) {
		int j = (int)(head % CAP);
		if (t[j] > (double)now) break;
		int b = j * 8;
		o.push(q[b + 4], js::abs(q[b + 3]), q[b + 5], q[b], q[b + 2], q[b + 1], q[b + 7], q[b + 6], 0, 1, 4);
		head++;
	}
	now++;
	return o;
}

/* ------------------------------------------------------------------ materials */
static const Material MATERIALS[] = {
	// name, kind, tauS, eta, lp, splash, grains?, n, share, grainTau, E, rho, nu, h, lx, ly, etaI, baffled, couple
	{"asphalt", MAT_RIGID, 0, 2.40e-06, 0, 0, false, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, false, 1},
	{"stone", MAT_RIGID, 0, 2.60e-06, 0, 0, false, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, false, 1},
	{"concrete", MAT_RIGID, 0, 2.40e-06, 0, 0, false, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, false, 1},
	{"soil", MAT_SOFT, 4e-4, 1.20e-06, 6000, 0, false, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, false, 1},
	{"mud", MAT_SOFT, 8e-4, 1.00e-06, 4000, 0.6, false, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, false, 1},
	{"grass", MAT_SOFT, 6e-4, 1.50e-06, 4500, 0, true, 3, 0.25, 1.5e-4, 0, 0, 0, 0, 0, 0, 0, false, 1},
	{"sand", MAT_SOFT, 1e-3, 8.00e-07, 3000, 0, false, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, false, 1},
	{"gravel", MAT_RIGID, 0, 2.20e-06, 0, 0, true, 2, 0.35, 6e-5, 0, 0, 0, 0, 0, 0, 0, false, 1},
	{"litter", MAT_PLATE, 2e-4, 1.00e-06, 0, 0, true, 4, 0.4, 8e-5, 8e8, 500, 0.3, 2e-4, 0.06, 0.04, 0.12, false, 0.005},
	{"snow", MAT_SOFT, 5e-3, 2.00e-07, 700, 0, false, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, false, 1},
	{"ice", MAT_RIGID, 0, 3.00e-06, 0, 0, false, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, false, 1},
	{"leaves", MAT_PLATE, 1e-4, 1.00e-06, 0, 0, false, 0, 0, 0, 3e7, 800, 0.3, 2.5e-4, 0.08, 0.05, 0.3, false, 0.005},
	{"metal", MAT_PLATE, 0, 1.00e-06, 0, 0, false, 0, 0, 0, 2.05e11, 7850, 0.29, 5e-4, 1.0, 2.0, 0.004, true, 1},
	{"car", MAT_PLATE, 0, 1.00e-06, 0, 0, false, 0, 0, 0, 2.05e11, 7850, 0.29, 8e-4, 1.2, 1.6, 0.01, true, 1},
	{"wood", MAT_PLATE, 5e-5, 1.50e-06, 0, 0, false, 0, 0, 0, 1.1e10, 550, 0.3, 0.02, 0.15, 2.0, 0.015, true, 1},
	{"glass", MAT_PLATE, 0, 1.00e-06, 0, 0, false, 0, 0, 0, 6.9e10, 2500, 0.23, 0.004, 0.8, 1.2, 0.002, true, 1},
	{"tent", MAT_PLATE, 2e-4, 1.00e-06, 0, 0, false, 0, 0, 0, 2e9, 1100, 0.35, 2e-4, 1.5, 2.0, 0.06, true, 0.01},
	{"water", MAT_WATER, 0, 6.00e-07, 0, 0, false, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, false, 1},
};
static const int MAT_ASPHALT = 0, MAT_SNOW = 9, MAT_ICE = 10, MAT_WATER_I = 17;

const Material *material(int index) {
	if (index < 0 || index >= material_count()) return &MATERIALS[MAT_ASPHALT];
	return &MATERIALS[index];
}
int material_count() { return (int)(sizeof(MATERIALS) / sizeof(MATERIALS[0])); }

static const double BUBBLE_EPS = 0.03, BUBBLE_KAPPA = 1.5e-3, BUBBLE_XI = 0.1;

static double radiation_efficiency(double f, double fc, const Material *mat, double c) {
	double s = f < fc ? js::sqrt(f / fc) : 1;
	if (!mat->baffled) {
		double ka = ((TAU * f) / c) * 0.5 * js::min(mat->lx, mat->ly);
		double k2 = ka * ka;
		s = js::min(s, js::min(1, k2 / 2) * (k2 / (1 + k2)));
	}
	return s;
}

Surface::Surface(double p_sr, Rng *r, Air *a, Viz *v) : sr(p_sr), rng(r), air(a), viz(v), tmp(8192, 0.f) {
	type = OBJ_SURFACE;
	dirty = (int)tmp.size();
	mat = &MATERIALS[MAT_ASPHALT];
	for (int i = 0; i < B * M; i++) mf[i] = a1[i] = a2[i] = y1[i] = y2[i] = sw[i] = s2w[i] = rr[i] = dk[i] = share[i] = 0;
	for (int i = 0; i < M; i++) eIn[i] = 0;
}

void Surface::set(int mat_index, double p_wet, double p_water, double p_ice, double p_snow, double gainDb) {
	wet = clamp(p_wet, 0, 1);
	water = clamp(p_water, 0, 1);
	ice = clamp(p_ice, 0, 1);
	snow = js::max(0, p_snow);
	gain = js::pow(10, gainDb / 20);
	double kw = js::round(wet * 50);
	if (has_key && key_mat == mat_index && same(kw, key_wet)) return;
	has_key = true;
	key_mat = mat_index;
	key_wet = kw;
	mat = material(mat_index);
	modal = mat->kind == MAT_PLATE;
	if (modal) modes(mat);
}

void Surface::modes(const Material *m) {
	double c = air->c;
	double rho0 = air->rho;
	Db = (m->E * js::pow(m->h, 3)) / (12 * (1 - m->nu * m->nu));
	ms = m->rho * m->h;
	fc = ((c * c) / TAU) * js::sqrt(ms / Db);
	double fLo = 60;
	double fHi = js::min(16000, sr * 0.45);
	double k0 = (PI / 2) * js::sqrt(Db / ms);
	double etaI = m->etaI + 0.03 * wet;
	std::vector<double> list;
	for (int b = 0; b < B; b++) {
		double sx = m->lx * (1 + 0.06 * rng->gauss());
		double sy = m->ly * (1 + 0.06 * rng->gauss());
		list.clear();
		double mMax = js::min(400, js::ceil(sx * js::sqrt(fHi / k0)));
		double nMax = js::min(400, js::ceil(sy * js::sqrt(fHi / k0)));
		for (int mm = 1; mm <= mMax; mm++)
			for (int q = 1; q <= nMax; q++) {
				double f = k0 * (js::pow(mm / sx, 2) + js::pow(q / sy, 2));
				if (f >= fLo && f <= fHi) list.push_back(f);
			}
		std::stable_sort(list.begin(), list.end());
		int len = (int)list.size();
		for (int k = 0; k < M; k++) {
			int i = b * M + k;
			double f;
			if (len >= M) {
				int lo = (int)js::floor(((double)k * len) / M);
				int hi = (int)js::max(lo + 1, js::floor(((double)(k + 1) * len) / M));
				f = list[lo + (int)js::floor(rng->next() * (hi - lo))];
			} else
				f = len ? list[k % len] * (1 + 0.01 * k) : 0;
			if (!(f > 0)) f = 0;
			double sigma = radiation_efficiency(f, fc, m, c);
			double etaR = (rho0 * c * sigma) / (TAU * js::max(f, 1) * ms);
			double etaT = etaI + etaR;
			double d = PI * f * etaT;
			double r = js::exp(-d / sr);
			double w = (TAU * f) / sr;
			mf[i] = f;
			dk[i] = d;
			rr[i] = r;
			a1[i] = 2 * r * js::cos(w);
			a2[i] = r * r;
			sw[i] = js::sin(w) / r;
			s2w[i] = js::sin(2 * w) / (r * r);
			share[i] = etaR / etaT;
			y1[i] = y2[i] = 0;
		}
	}
	dfRep = (fHi - fLo) / M;
}

void Surface::commit(int len, double e2, double d, double az, int delay, bool abs) {
	if (len > dirty) dirty = len;
	double dt = 1 / sr;
	double s = 1;
	if (!abs) {
		double e = 0;
		for (int j = 0; j < len; j++) e += (double)tmp[j] * (double)tmp[j];
		e *= dt;
		if (!(e > 0) || !(e2 > 0)) return;
		s = js::sqrt(e2 / e);
	}
	s *= gain;
	double *p = pan_gains(az, pan);
	double gl = p[0] * s;
	double gr = p[1] * s;
	double k = air->coef(d);
	int tail = k >= 1 ? 0 : (int)js::min(4000, js::ceil(5 / k));
	int n = std::min(len + tail, ring.size - delay - 1);
	double y = 0;
	for (int j = 0; j < n; j++) {
		double x = j < len ? (double)tmp[j] : 0;
		y += k * (x - y);
		ring.add(delay + j, y * gl, y * gr);
	}
	energy += e2 * gain * gain;
}

int Surface::dgauss(int o, double sigma) {
	int half = (int)js::max(2, js::ceil(3.5 * sigma * sr));
	int n = std::min((int)tmp.size() - o, 2 * half + 1);
	for (int j = 0; j < n; j++) {
		double t = (double)(j - half) / sr / sigma;
		tmp[o + j] = (float)((double)tmp[o + j] + -t * js::exp(-0.5 * t * t));
	}
	return o + n;
}

void Surface::tick(const Impacts &ev) {
	for (int i = 0; i < ev.n; i++) hit(ev, i);
	if (modal) ring_modes();
	else {
		ring.take();
		L = ring.l;
		R = ring.r;
	}
}

void Surface::ring_modes() {
	ring.take();
	double s = 0;
	for (int i = 0; i < B * M; i++) {
		double y = a1[i] * y1[i] - a2[i] * y2[i];
		y2[i] = y1[i];
		y1[i] = y;
		s += y;
	}
	L = ring.l + s * gain;
	R = ring.r + s * gain;
}

void Surface::hit(const Impacts &ev, int i) {
	double m = ev.m[i];
	double v = ev.v[i];
	double D = js::max(ev.D[i], 1e-5);
	double x = ev.x[i];
	double z = ev.z[i];
	double dh = ev.dh[i];
	double w = ev.w[i];
	if (!(m > 0) || !(v > 0) || !(w > 0)) return;
	double d = js::max(0.3, js::sqrt(x * x + z * z + dh * dh));
	double az = js::atan2(x, -z);
	int delay = (int)js::min(ring.size - 9000, js::round((d / air->c) * sr));
	bool solid = ev.liq[i] < 0.5;
	const Material *mt = mat;
	double u = rng->next();
	double snowCover = smooth(0, 0.03, snow);
	bool onWater = false;
	if (u < water) {
		if (rng->next() < ice) mt = &MATERIALS[MAT_ICE];
		else {
			mt = &MATERIALS[MAT_WATER_I];
			onWater = true;
		}
	} else {
		u = rng->next();
		if (u < snowCover) mt = &MATERIALS[MAT_SNOW];
		else if (rng->next() < ice) mt = &MATERIALS[MAT_ICE];
	}
	double omega = dh > 0.5 ? 4 * PI : TAU;
	double e = ev.e[i];
	double J = m * v * (1 + e);
	double ke = 0.5 * m * v * v * w * w;
	double tau = ev.tau[i];
	if (!(tau > 0)) {
		if (solid) {
			double Es = 5e9;
			tau = 2.87 * js::pow((m * m) / ((D / 2) * Es * Es * v), 0.2);
		} else
			tau = D / v;
	}
	tau += mt->tauS * (solid ? 0.5 : 1);
	if (mt == &MATERIALS[MAT_SNOW]) tau += 2e-3;
	int T = (int)tmp.size();
	// contact noise
	std::fill(tmp.begin(), tmp.begin() + std::min(dirty, T), 0.f);
	dirty = 0;
	int len = dgauss(0, js::max(tau / 2, 0.6 / sr));
	double gShare = 0;
	if (mt->has_grains) {
		int nk = (int)js::max(1, js::round(mt->grain_n * (0.5 + rng->next())));
		for (int k = 0; k < nk; k++) {
			int o = (int)js::min(T - 64, js::floor(rng->range(0.2e-3, 4e-3) * sr));
			// в JavaScript множители считаются слева направо; в C++ порядок не задан (MSVC берёт правый первым)
			double ga = rng->range(0.2, 1);
			double a = ga * (rng->next() < 0.5 ? -1 : 1);
			int half = (int)js::max(2, js::ceil(3.5 * mt->grainTau * sr));
			for (int j = 0; j <= 2 * half && o + j < T; j++) {
				double t = (double)(j - half) / sr / mt->grainTau;
				tmp[o + j] = (float)((double)tmp[o + j] + a * -t * js::exp(-0.5 * t * t) * 0.6);
			}
			len = std::max(len, std::min(T, o + 2 * half + 1));
		}
		gShare = mt->grain_share;
	}
	if (mt->lp > 0) {
		double k = 1 - js::exp((-TAU * mt->lp) / sr);
		double py1 = 0, py2 = 0;
		int n = (int)js::min(T, len + js::ceil(3 / k));
		for (int j = 0; j < n; j++) {
			py1 += k * ((double)tmp[j] - py1);
			py2 += k * (py1 - py2);
			tmp[j] = (float)py2;
		}
		len = n;
	}
	double eC = mt->eta * ke * (1 + gShare);
	commit(len, (eC * air->rho * air->c) / (omega * d * d), d, az, delay);
	double total = (eC * air->rho * air->c) / (omega * d * d);
	// splash of the water film / of the puddle
	double film = onWater ? 1 : (js::truthy(mt->splash) ? mt->splash : 0) + wet * 0.8;
	if (film > 0.01 && !solid) {
		double ts = 1.2e-3 * js::max(0.3, (D * 1e3) / 2);
		int n = (int)js::min(T, js::ceil(5 * ts * sr));
		double prev = 0;
		for (int j = 0; j < n; j++) {
			double wv = rng->white();
			tmp[j] = (float)((wv - prev) * js::exp(-(double)j / (ts * sr)));
			prev = wv;
		}
		double eS = 0.35 * film * mt->eta * ke;
		commit(n, (eS * air->rho * air->c) / (omega * d * d), d, az, delay);
		total += (eS * air->rho * air->c) / (omega * d * d);
	}
	if (onWater && !solid) total += bubble(D * 1e3, w, d, az, delay);
	if (mt->kind == MAT_PLATE && mt == mat) total += plate(J, m, v, tau, w, d, az, delay);
	if (viz) viz->add(x, z, 10 * js::log10(js::max(total, 1e-30) / (P_REF * P_REF * 0.01)), ev.kind[i]);
}

double Surface::bubble(double Dmm, double w, double d, double az, int delay) {
	double a = 0;
	double reg = js::exp(-0.5 * js::pow((Dmm - 0.95) / 0.1, 2));
	if (rng->next() < reg) a = 0.22e-3 * (1 + 0.08 * rng->gauss());
	else if (Dmm > 2.2 && rng->next() < 0.5 * smooth(2.2, 2.8, Dmm)) a = 0.4e-3 * js::pow(5, rng->next());
	if (!(a > 0)) return 0;
	double P0 = air->kPa * 1000;
	double f0 = js::sqrt((3 * 1.4 * P0) / RHO_W) / (TAU * a);
	if (f0 > sr * 0.45) return 0;
	double dmp = 0.13 / a + 0.0072 * js::pow(a, -1.5);
	double amp = (BUBBLE_KAPPA * RHO_W * a * a * a * js::pow(TAU * f0, 2) * BUBBLE_EPS * (0.7 + 0.6 * rng->next()) * w) / d;
	int n = (int)js::min((double)tmp.size(), js::ceil((6.9 / dmp) * sr));
	double ph = 0, e = 0;
	for (int j = 0; j < n; j++) {
		double t = j / sr;
		double f = f0 * (1 + BUBBLE_XI * dmp * t);
		ph += (TAU * f) / sr;
		double s = amp * js::exp(-dmp * t) * js::sin(ph);
		tmp[j] = (float)s;
		e += s * s;
	}
	commit(n, 0, d, az, delay, true);
	return e / sr;
}

double Surface::plate(double J, double m, double v, double tau, double w, double d, double az, int delay) {
	const Material *mt = mat;
	int T = (int)tmp.size();
	int n = (int)js::max(2, js::round(tau * sr));
	double F0 = (J * PI) / (2 * tau);
	int len = std::min(T, n + 8);
	for (int j = 0; j < len; j++) tmp[j] = (float)(j < n ? F0 * js::sin((PI * (j + 0.5)) / n) : 0);
	double aHalf = 0.5 * js::min(mt->lx, mt->ly);
	double fEdge = air->c / (TAU * aHalf);
	double kE = js::exp((-TAU * fEdge) / sr);
	double xp = 0, yp = 0, e = 0;
	double k = (air->rho * w) / (TAU * d * ms);
	for (int j = 0; j < len; j++) {
		double xv = (double)tmp[j] * k;
		yp = kE * (yp + xv - xp);
		xp = xv;
		tmp[j] = (float)yp;
		e += yp * yp;
	}
	commit(len, 0, d, az, delay, true);
	double total = e / sr;
	double Z = 8 * js::sqrt(Db * ms);
	double Y = 1 / Z;
	double r = (Z * tau) / js::max(m, 1e-12);
	double eCap = 0.5 * m * v * v * w * w * ((4 * r) / ((1 + r) * (1 + r)));
	int b = (int)js::floor(rng->next() * B);
	double eSum = 0;
	for (int q = 0; q < M; q++) {
		int i = b * M + q;
		double f = mf[i];
		if (!(f > 0)) {
			eIn[q] = 0;
			continue;
		}
		double x = PI * f * tau;
		double den = 1 - 4 * f * f * tau * tau;
		double spec = js::abs(den) < 1e-6 ? PI / 4 : js::cos(x) / den;
		eIn[q] = Y * 2 * js::pow(J * spec, 2) * dfRep * w * w;
		eSum += eIn[q];
	}
	double lim = (eSum > eCap ? eCap / eSum : 1) * mt->couple;
	for (int q = 0; q < M; q++) {
		int i = b * M + q;
		if (!(eIn[q] > 0)) continue;
		double eRad = eIn[q] * lim * share[i];
		double A = js::sqrt((4 * dk[i] * eRad * air->rho * air->c) / (TAU * d * d)) * rng->gauss();
		y1[i] -= A * sw[i];
		y2[i] -= A * s2w[i];
		total += (eRad * air->rho * air->c) / (TAU * d * d);
	}
	return total;
}

void Bubbles::tick(double rate, double aMin, double aMax, double gamma, double eps, double dist, double width) {
	if (rate > 0) {
		if (left < 0) left = (rng->exp() * sr) / rate;
		left -= 1;
		int guard = 0;
		while (left <= 0 && guard++ < 8) {
			left += (rng->exp() * sr) / rate;
			one(aMin * 1e-3, aMax * 1e-3, gamma, eps, dist, width);
		}
	}
	ring.take();
	L = ring.l;
	R = ring.r;
}

void Bubbles::one(double a0, double a1, double g, double eps, double dist, double width) {
	a0 = js::max(2e-5, js::min(a0, a1));
	a1 = js::max(a0 * 1.0001, a1);
	double u = rng->next();
	double a;
	if (js::abs(g - 1) < 1e-3) a = a0 * js::pow(a1 / a0, u);
	else {
		double p = 1 - g;
		a = js::pow(js::pow(a0, p) + u * (js::pow(a1, p) - js::pow(a0, p)), 1 / p);
	}
	double P0 = air->kPa * 1000;
	double f0 = js::sqrt((3 * 1.4 * P0) / RHO_W) / (TAU * a);
	if (f0 > sr * 0.45) return;
	double dmp = 0.13 / a + 0.0072 * js::pow(a, -1.5);
	double d = js::max(0.3, dist * (1 + 0.5 * (rng->next() * 2 - 1)));
	double e = eps * js::exp(0.7 * rng->gauss());
	double amp = (BUBBLE_KAPPA * RHO_W * a * a * a * js::pow(TAU * f0, 2) * e) / d;
	int n = (int)js::min(ring.size - 16, js::ceil((6.9 / dmp) * sr));
	double k = air->coef(d);
	double *p = pan_gains(width * (rng->next() * 2 - 1) * (PI / 2), pan);
	double ph = 0, y = 0;
	for (int j = 0; j < n; j++) {
		double t = j / sr;
		ph += (TAU * f0 * (1 + BUBBLE_XI * dmp * t)) / sr;
		y += k * (amp * js::exp(-dmp * t) * js::sin(ph) - y);
		ring.add(j, y * p[0], y * p[1]);
	}
}

/* ------------------------------------------------------------------ wind */
double Gusts::tick(double u10, double gust, double z, double z0, double Lsc) {
	const int step = 32;
	if (cnt <= 0) {
		cnt = step;
		z0 = clamp(z0, 1e-4, 2);
		z = js::max(z, z0 * 1.5);
		double mn = js::max(0, u10) * (js::log(z / z0) / js::log(10 / z0));
		double In = 1 / js::log(z / z0);
		if (gust > u10 && u10 > 0.1) In = (gust / u10 - 1) / 3.5;
		In = clamp(In, 0, 0.8);
		double T = js::max(0.5, Lsc) / js::max(mn, 0.5);
		double dt = step / sr;
		double s = In * mn;
		u += (-u / T) * dt + s * js::sqrt((2 * dt) / T) * rng->gauss();
		a = b;
		b = js::max(0, mn + u);
		mean = mn;
		I = In;
	}
	cnt--;
	U = b + (a - b) * ((double)cnt / step);
	return U;
}

Aeolian::Aeolian(double p_sr, Rng *r, Air *a) : sr(p_sr), rng(r), air(a) {
	type = OBJ_AEOLIAN;
	double pan[2];
	for (int k = 0; k < K; k++) {
		loc[k] = 0;
		g[k] = 0;
		pan_gains((r->next() * 2 - 1) * 1.3, pan);
		pl[k] = pan[0];
		pr[k] = pan[1];
	}
}

void Aeolian::tick(double U, double N, double dMin, double dMax, double len, double rMin, double rMax, double St, double CL) {
	if (cnt <= 0) {
		cnt = 64;
		double c = air->c;
		double rho = air->rho;
		rMin = js::max(0.5, rMin);
		rMax = js::max(rMin * 1.01, rMax);
		double inv2 = (2 * js::log(rMax / rMin)) / (rMax * rMax - rMin * rMin);
		double rEff = 1 / js::sqrt(inv2);
		lp.set(sr, air->cutoff(rEff));
		lp2.set(sr, air->cutoff(rEff));
		double dt = 64 / sr;
		dMin = js::max(1e-4, dMin * 1e-3);
		dMax = js::max(dMin, dMax * 1e-3);
		for (int k = 0; k < K; k++) {
			loc[k] += (-loc[k] / 0.4) * dt + 0.15 * js::sqrt((2 * dt) / 0.4) * rng->gauss();
			double d = dMin * js::pow(dMax / dMin, (k + 0.5) / K);
			double u = js::max(0, U * (1 + loc[k]));
			double Re = (u * d) / NU_AIR;
			double f = (St * u) / d;
			double lc = 5 * d;
			double nSeg = js::max(1, len / lc);
			double p = ((St * rho * u * u * u * CL * lc) / (4 * c)) * (1 / js::sqrt(3)) * js::sqrt(nSeg * js::max(0, N) / K) * js::sqrt(inv2);
			double q = 10;
			double ok = f > 20 && f < sr * 0.45 ? smooth(40, 120, Re) : 0;
			bq[k].set(BQ_BANDPASS, sr, clamp(f, 20, sr * 0.45), q);
			double nv = (PI / 2) * (f / q) / (sr / 2);
			g[k] = ok * p / js::sqrt(js::max(nv, 1e-9));
		}
	}
	cnt--;
	double l = 0, r = 0;
	for (int k = 0; k < K; k++) {
		if (g[k] <= 0) continue;
		double y = bq[k].tick(rng->white() * 1.7320508) * g[k];
		l += y * pl[k];
		r += y * pr[k];
	}
	L = lp.tick(l);
	R = lp2.tick(r);
}

Impacts &Foliage::tick(double U, double N, double radius, double dh, double U0, double leafG, double chord) {
	Impacts &o = out;
	o.n = 0;
	double ch = js::max(0.01, chord);
	double rt = js::max(0, N) * ((0.05 * js::max(0, U - U0)) / ch) * 0.3;
	rate = rt;
	if (!(rt > 0)) {
		left = -1;
		return o;
	}
	if (left < 0) left = (rng->exp() * sr) / rt;
	left -= 1;
	while (left <= 0 && o.n < o.cap) {
		left += (rng->exp() * sr) / rt;
		double r = js::max(0.5, radius * js::sqrt(rng->next()));
		double a = rng->next() * TAU;
		double v = 0.12 * U * (0.5 + rng->next());
		double x = r * js::sin(a);
		double z = -r * js::cos(a);
		double h = dh + rng->range(-1, 1);
		o.push(leafG * 1e-3 * 0.2, v, ch * 0.3, x, z, h, 0.3, 0, 6e-4, 1, 5);
	}
	return o;
}

void EarWind::tick(double U, double I, double C, double shelter, double rho) {
	if (cnt <= 0) {
		cnt = 64;
		double fc = clamp(U / (PI * 0.18), 5, 400);
		a.set(BQ_LOWPASS, sr, fc, 0.6);
		b.set(BQ_LOWPASS, sr, fc, 0.6);
		g = C * rho * js::max(0.02, I) * U * U * (1 - clamp(shelter, 0, 1));
	}
	cnt--;
	double c = n1.pink();
	double l = a.tick(0.6 * c + 0.8 * n2.pink());
	double r = b.tick(0.6 * c + 0.8 * n1.pink());
	L = l * g * 2.2;
	R = r * g * 2.2;
}

double Whistle::tick(double U, double w, double S, double V, double Lneck, double level, double dist, double c, double rho) {
	if (cnt <= 0) {
		cnt = 64;
		S = js::max(1e-6, S * 1e-4);
		V = js::max(1e-6, V * 1e-3);
		double Le = js::max(1e-3, Lneck * 1e-2) + 1.7 * js::sqrt(S / PI);
		double fr = (c / TAU) * js::sqrt(S / (V * Le));
		double fs = (0.3 * U) / js::max(1e-3, w * 1e-2);
		double lock = js::exp(-js::pow(((fs / js::max(fr, 1)) - 1) / 0.2, 2));
		bq.set(BQ_BANDPASS, sr, clamp(fr, 20, sr * 0.45), 40);
		double target = lock * level * 0.5 * rho * U * U / js::max(0.3, dist);
		double nv = (PI / 2) * (fr / 40) / (sr / 2);
		g = target / js::sqrt(js::max(nv, 1e-9));
		f = fr;
	}
	cnt--;
	env += 0.0005 * (1 - env);
	out = bq.tick(rng->white() * 1.7320508) * g;
	return out;
}

/* ------------------------------------------------------------------ thunder */
static const double TH_SIGMA = 0.4557632, TH_PEAK = 1.9420966;
static const int TH_RATE = 8000;
static const double TH_XO[8] = {22.4, 44.7, 89.4, 178.9, 357.8, 715.5, 1431, 2862};

struct V3 {
	double x, y, z;
};
static inline V3 cross(const V3 &a, const V3 &b) { return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}; }
static inline V3 norm(const V3 &a) {
	double l = js::hypot(a.x, a.y, a.z);
	if (!js::truthy(l)) l = 1;
	return {a.x / l, a.y / l, a.z / l};
}
static V3 rotate(const V3 &v, const V3 &k, double t) {
	double c = js::cos(t);
	double s = js::sin(t);
	V3 kv = cross(k, v);
	double kd = k.x * v.x + k.y * v.y + k.z * v.z;
	return norm({v.x * c + kv.x * s + k.x * kd * (1 - c), v.y * c + kv.y * s + k.y * kd * (1 - c), v.z * c + kv.z * s + k.z * kd * (1 - c)});
}

double pulse_len(double rc, double r, double h0) {
	double x = r / (10.46 * rc);
	if (x <= 1) return 0.53 * rc;
	double b = 0.386 + 0.147 * (js::log(x) - js::max(h0, 0) / 16000);
	return js::max(rc * js::pow(js::max(b, 1e-6), 2.0 / 3), 0.53 * rc);
}

struct ThunderJob {
	struct Seg {
		V3 m, ax;
		double r;
	};
	std::vector<Seg> segs;
	size_t i = 0;
	double el, c, t0, rMin = INF, rMax = 0;
	int n = 0;
	std::vector<float> pcm, pan, pw;
	std::vector<double> ts;
	double clapDb;
	int texture;
	int64_t start;
	double bearing, dist;
	bool gen = false;
	// the generator of the web as a resumable state
	int line = 0;
	std::vector<float> xs, outPan, out, env, tmp, clap;
	std::vector<float> shp, cum;
	int tn = 0, b = 0, ii = 0, len = 0;
	double k = 0, acc = 0, pwr = 0, decay = 0, g = 0, f = 0;
	Biquad bp1, bp2, nb1, nb2;
	double roll = 0;
};

Thunder::Thunder(double p_sr, Rng *r, Air *a, Viz *v) : sr(p_sr), rng(r), air(a), viz(v) { type = OBJ_THUNDER; }
Thunder::~Thunder() {}

ThunderJob *Thunder::strike(double dist, double bearing, double top, double el, double tort, double seg, double clapDb, int texture) {
	double px = dist * js::sin(bearing);
	double pz = -dist * js::cos(bearing);
	std::vector<V3> pts;
	pts.push_back({px, top - 1.7, pz});
	V3 d = {0, -1, 0};
	double sig = ((tort * PI) / 180) * js::sqrt(PI / 2);
	V3 q = {px, top - 1.7, pz};
	for (int n = 0; q.y > -1.7 && n < 20000; n++) {
		double w0 = rng->white();
		double w1 = rng->white();
		double w2 = rng->white();
		V3 ax = cross(d, {w0, w1, w2});
		double al = js::hypot(ax.x, ax.y, ax.z);
		if (al < 1e-6) {
			ax = cross(d, {1, 0, 0});
			al = js::hypot(ax.x, ax.y, ax.z);
		}
		ax = {ax.x / al, ax.y / al, ax.z / al};
		d = rotate(d, ax, rng->gauss() * sig);
		if (d.y > -0.3) d = norm({d.x, -0.3, d.z});
		q = {q.x + d.x * seg, q.y + d.y * seg, q.z + d.z * seg};
		pts.push_back(q);
	}
	auto job = std::make_unique<ThunderJob>();
	ThunderJob &J = *job;
	J.ts.push_back(0);
	if (rng->next() >= 1.0 / 3) {
		int n = 2;
		while (n < 8 && rng->next() > 1 / 2.67) n++;
		for (int k = 0; k < n - 1; k++) J.ts.push_back(J.ts.back() + js::exp(js::log(0.06) + rng->gauss() * 0.5));
	}
	J.el = el * js::pow(3, rng->next() * 2 - 1);
	J.c = air->c;
	J.t0 = air->tc + 273.15;
	J.clapDb = clapDb;
	J.texture = texture;
	J.start = t;
	J.bearing = bearing;
	J.dist = dist;
	for (size_t i = 0; i + 1 < pts.size(); i++) {
		const V3 &a = pts[i];
		const V3 &b = pts[i + 1];
		V3 m = {(a.x + b.x) / 2, (a.y + b.y) / 2, (a.z + b.z) / 2};
		double r = js::hypot(m.x, m.y, m.z);
		J.rMin = js::min(J.rMin, r);
		J.rMax = js::max(J.rMax, r);
		J.segs.push_back({m, {b.x - a.x, b.y - a.y, b.z - a.z}, r});
	}
	const double R = TH_RATE;
	J.n = (int)(js::ceil(((J.rMax - J.rMin) / J.c) * R) + js::ceil(0.3 * R));
	J.pcm.assign(J.n, 0.f);
	J.pan.assign(J.n, 0.f);
	J.pw.assign(J.n, 0.f);
	ThunderJob *raw = job.get();
	jobs.push_back(std::move(job));
	if (viz) viz->add(px, pz, 120, 6);
	return raw;
}

bool Thunder::render(ThunderJob &J, int budget) {
	const double R = TH_RATE;
	double c = J.c;
	double gam = 0.0098;
	double rCurv = (2 * J.t0) / gam;
	double P_GROUND = 101325;
	int used = 0;
	while (J.i < J.segs.size() && used < budget) {
		const ThunderJob::Seg &S = J.segs[J.i++];
		const V3 &m = S.m;
		const V3 &ax = S.ax;
		double r = S.r;
		double l = js::hypot(ax.x, ax.y, ax.z);
		if (r < 1 || l < 1e-3) continue;
		V3 v = {m.x / r, m.y / r, m.z / r};
		double psi = js::asin(clamp(js::abs((v.x * ax.x + v.y * ax.y + v.z * ax.z) / l), 0, 1));
		double dir = TH_PEAK * js::exp(-(psi * psi) / (2 * TH_SIGMA * TH_SIGMA));
		double h = m.y;
		double p0 = P_GROUND * js::exp(-js::max(h, 0) / 8000);
		double rc = js::sqrt(J.el / (PI * p0));
		double lpos = pulse_len(rc, r, h);
		double l0 = 0.53 * rc;
		double tt = lpos / c;
		double W = 0.0018 * J.el * l;
		double fEn = ((W * dir) / (4 * PI * r * r)) * (l0 / lpos);
		double xh = js::hypot(m.x, m.z);
		double lsh = js::sqrt((4 * J.t0 * js::max(h, 0)) / gam);
		if (xh > lsh) {
			double fp = 1 / (2 * tt);
			double k = (TAU * fp) / c;
			double db = js::min(25, 8.686 * 0.882 * js::pow(k / (2 * rCurv * rCurv), 1.0 / 3) * (xh - lsh));
			fEn *= js::pow(10, -db / 10);
		}
		double fc = air->cutoff(r);
		double kf = fc == INF ? 1 : 1 - js::exp((-TAU * js::min(fc, R * 0.45)) / R);
		double i0 = js::floor(((r - J.rMin) / c) * R);
		int nw = (int)js::max(js::floor(2 * tt * R), 2);
		int mb = (int)js::max(js::floor(((l * js::sin(psi)) / c) * R), 1);
		int tot = nw + mb;
		J.shp.assign(tot, 0.f);
		J.cum.assign(tot + 1, 0.f);
		double acc = 0;
		for (int j = 0; j < tot; j++) {
			acc += j < nw ? 1 - (2.0 * j) / (nw - 1) : 0;
			J.cum[j + 1] = (float)acc;
		}
		double se = 0;
		for (int j = 0; j < tot; j++) {
			double v2 = ((double)J.cum[j + 1] - (double)J.cum[std::max(j + 1 - mb, 0)]) / mb;
			J.shp[j] = (float)v2;
			se += v2 * v2;
		}
		double amp = js::sqrt((air->rho * c * fEn * R) / js::max(se, 1e-12));
		int tail = (int)(js::floor((5 * R) / (TAU * js::min(fc, R))) + 2);
		double az = js::atan2(m.x, -m.z);
		double y = 0;
		for (int j = 0; j < tot + tail; j++) {
			double x = j < tot ? amp * (double)J.shp[j] : 0;
			y += kf * (x - y);
			double idx = i0 + j;
			if (idx >= J.n) break;
			int ix = (int)idx;
			J.pcm[ix] = (float)((double)J.pcm[ix] + y);
			double e = y * y;
			J.pan[ix] = (float)((double)J.pan[ix] + e * js::sin(az));
			J.pw[ix] = (float)((double)J.pw[ix] + e);
		}
		used += tot + tail;
	}
	return J.i >= J.segs.size();
}

#define TH_YIELD(n)        \
	do {                   \
		J.line = n;        \
		return false;      \
	} while (0)

bool Thunder::compose(ThunderJob &J) {
	const double R = TH_RATE;
	switch (J.line) {
		case 0:
		case 1:
			goto L_render;
		case 2:
			goto L2;
		case 3:
			goto L3;
		case 4:
			goto L4;
		case 5:
			goto L5;
		case 6:
			goto L6;
		default:
			return true;
	}
L_render:
	if (!render(J, 40000)) TH_YIELD(1);
	{
		// texture: repeated strokes, then octave envelopes on noise
		const std::vector<double> &ts = J.ts;
		int n1 = (int)J.pcm.size();
		J.tn = n1 + (int)js::ceil(ts.back() * R) + 1;
		J.xs.assign(J.tn, 0.f);
		J.outPan.assign(J.tn, 0.f);
		for (size_t k = 0; k < ts.size(); k++) {
			double a = k == 0 ? 1 : SQRT1_2;
			int o = (int)js::floor(ts[k] * R);
			for (int j = 0; j < n1; j++) {
				J.xs[o + j] = (float)((double)J.xs[o + j] + a * (double)J.pcm[j]);
				double s = J.pw[j] > 0 ? (double)J.pan[j] / (double)J.pw[j] : 0;
				J.outPan[o + j] = (float)s;
			}
		}
	}
	if (J.texture) {
		J.out.assign(J.tn, 0.f);
		J.k = 1 - js::exp(-1 / (0.3 * R));
		for (J.b = 0; J.b < 9; J.b++) {
			{
				static const double edges[10] = {11.2, 22.4, 44.7, 89.4, 178.9, 357.8, 715.5, 1431, 2862, 3900};
				double fcen = js::sqrt(edges[J.b] * edges[J.b + 1]);
				double q = fcen / (edges[J.b + 1] - edges[J.b]);
				J.bp1 = Biquad();
				J.bp1.set(BQ_BANDPASS, R, fcen, q);
				J.bp2 = Biquad();
				J.bp2.set(BQ_BANDPASS, R, fcen, q);
				J.nb1 = Biquad();
				J.nb1.set(BQ_BANDPASS, R, fcen, q);
				J.nb2 = Biquad();
				J.nb2.set(BQ_BANDPASS, R, fcen, q);
				J.env.assign(J.tn, 0.f);
				J.acc = 0;
			}
			for (J.ii = 0; J.ii < J.tn; J.ii++) {
				{
					double y = J.bp2.tick(J.bp1.tick((double)J.xs[J.ii]));
					J.acc += J.k * (y * y - J.acc);
					J.env[J.ii] = (float)J.acc;
				}
				if ((J.ii & 16383) == 16383) TH_YIELD(2);
			L2:;
			}
			J.acc = 0;
			for (J.ii = J.tn - 1; J.ii >= 0; J.ii--) {
				J.acc += J.k * ((double)J.env[J.ii] - J.acc);
				J.env[J.ii] = (float)J.acc;
				if ((J.ii & 16383) == 0) TH_YIELD(3);
			L3:;
			}
			J.tmp.assign(J.tn, 0.f);
			J.pwr = 0;
			for (J.ii = 0; J.ii < J.tn; J.ii++) {
				{
					double y = J.nb2.tick(J.nb1.tick(rng->gauss()));
					J.tmp[J.ii] = (float)y;
					J.pwr += y * y;
				}
				if ((J.ii & 16383) == 16383) TH_YIELD(4);
			L4:;
			}
			J.pwr = js::max(J.pwr / J.tn, 1e-30);
			for (int i = 0; i < J.tn; i++) J.out[i] = (float)((double)J.out[i] + (double)J.tmp[i] * js::sqrt(js::max((double)J.env[i], 0) / J.pwr));
			TH_YIELD(5);
		L5:;
		}
	} else
		J.out = J.xs;
	{
		int a0 = (int)R;
		int a1 = std::min((int)(3 * R), J.tn);
		if (a1 - a0 < R / 2) {
			a0 = 0;
			a1 = J.tn;
		}
		double lr = 0;
		for (int i = a0; i < a1; i++) lr += (double)J.out[i] * (double)J.out[i];
		J.roll = js::sqrt(lr / js::max(1, a1 - a0));
	}
	// clap: a broadband burst per stroke
	J.len = (int)js::floor(2 * sr);
	J.clap.assign(J.len, 0.f);
	J.acc = air->cutoff(J.rMin); // fcMin
	for (J.b = 0; J.b < 8; J.b++) {
		{
			static const double fcs[8] = {31.5, 63, 125, 250, 500, 1000, 2000, 4000};
			J.f = fcs[J.b];
		}
		if (J.f > sr * 0.4) continue;
		{
			J.bp1 = Biquad();
			J.bp1.set(BQ_BANDPASS, sr, J.f, 1.41);
			J.bp2 = Biquad();
			J.bp2.set(BQ_BANDPASS, sr, J.f, 1.41);
			J.decay = 8 + ((34 - 8) * (double)J.b) / (8 - 1);
			double airDb = J.f > J.acc ? 6 * js::log2(J.f / J.acc) : 0;
			J.g = js::pow(10, -airDb / 20);
		}
		for (J.ii = 0; J.ii < J.len; J.ii++) {
			{
				double tt = J.ii / sr;
				double env = (1 - js::exp(-tt / 0.04)) * js::pow(10, (-J.decay * tt) / 20);
				J.clap[J.ii] = (float)((double)J.clap[J.ii] + J.bp2.tick(J.bp1.tick(rng->gauss())) * env * J.g);
			}
			if ((J.ii & 16383) == 16383) TH_YIELD(6);
		L6:;
		}
	}
	{
		double e3 = 0;
		int n3 = (int)js::min(J.len, js::floor(0.3 * sr));
		for (int i = 0; i < n3; i++) e3 += (double)J.clap[i] * (double)J.clap[i];
		double gain = (J.roll * js::pow(10, J.clapDb / 20)) / js::max(js::sqrt(e3 / n3), 1e-12);
		for (int i = 0; i < J.len; i++) J.clap[i] = (float)((double)J.clap[i] * gain);
	}
	J.line = 99;
	J.xs.clear();
	J.env.clear();
	J.tmp.clear();
	J.pcm.clear();
	J.pcm.shrink_to_fit();
	return true;
}

void Thunder::tick(double trigger, double rate, double dist, double spread, double bearing, double top, double el, double tort, double seg, double clapDb, int texture) {
	if (trigger > 0.5 || (rate > 0 && poisson(rate / 60))) {
		double dd = js::max(50, dist * (spread > 0 ? js::exp(spread * rng->gauss() * 0.5) : 1));
		double br = spread > 0 ? (bearing * PI) / 180 + rng->gauss() * spread : (bearing * PI) / 180;
		strike(dd, br, top, el, tort, seg, clapDb, texture);
	}
	if ((t & 127) == 0 && !jobs.empty()) {
		ThunderJob &job = *jobs[0];
		job.gen = true;
		if (compose(job)) {
			std::unique_ptr<ThunderJob> done = std::move(jobs[0]);
			jobs.erase(jobs.begin());
			int64_t arrive = done->start + (int64_t)js::round((done->rMin / done->c) * sr);
			has_last = true;
			last_rMin = done->rMin;
			last_rMax = done->rMax;
			last_segs = (int)done->segs.size();
			last_strokes = (int)done->ts.size();
			last_dur = (double)done->out.size() / TH_RATE;
			int64_t at = std::max(arrive, t + 1);
			plays.push_back({std::move(done), at});
		}
	}
	double l = 0, r = 0;
	for (int k = (int)plays.size() - 1; k >= 0; k--) {
		Play &p = plays[k];
		int64_t i = t - p.at;
		if (i < 0) continue;
		ThunderJob &job = *p.job;
		double pos = ((double)i * TH_RATE) / sr;
		double jf = js::floor(pos);
		int64_t j = (int64_t)jf;
		int outLen = (int)job.out.size();
		double y = 0;
		if (j < outLen - 1) {
			double fr = pos - jf;
			y = (double)job.out[j] + ((double)job.out[j + 1] - (double)job.out[j]) * fr;
			pan_gains(js::asin(clamp((double)job.outPan[j], -1, 1)), pan);
		} else
			pan_gains(js::asin(clamp(js::sin(job.bearing), -1, 1)), pan);
		double cy = 0;
		for (size_t s = 0; s < job.ts.size(); s++) {
			int64_t ci = i - (int64_t)js::floor(job.ts[s] * sr);
			if (ci >= 0 && ci < (int64_t)job.clap.size()) cy += (double)job.clap[ci] * (s == 0 ? 1 : SQRT1_2);
		}
		double cpan = js::sin(job.bearing);
		double cl = SQRT2 * js::cos(((cpan + 1) * PI) / 4);
		double cr = SQRT2 * js::sin(((cpan + 1) * PI) / 4);
		l += y * pan[0] + cy * cl;
		r += y * pan[1] + cy * cr;
		if (j >= outLen && i >= (int64_t)job.clap.size() + (int64_t)js::floor(job.ts.back() * sr)) plays.erase(plays.begin() + k);
	}
	L = l;
	R = r;
	t++;
}

bool Thunder::poisson(double perSec) {
	if (left < 0) left = (rng->exp() * sr) / perSec;
	left -= 1;
	if (left <= 0) {
		left = (rng->exp() * sr) / perSec;
		return true;
	}
	return false;
}

/* ------------------------------------------------------------------ distance */
void Distance::tick(double x, double d, double az, int useDelay) {
	d = js::max(0.1, d);
	if (cnt <= 0) {
		cnt = 64;
		k = air->coef(d);
		pan_gains((az * PI) / 180, pan);
	}
	cnt--;
	double y = useDelay ? delay.tick(x, d / air->c, 0) : x;
	lp.y += k * (y - lp.y);
	y = lp.y / d;
	L = y * pan[0];
	R = y * pan[1];
}

/* ------------------------------------------------------------------ meters */
std::vector<Biquad> a_weighting(double sr) {
	double w1 = TAU * 20.598997;
	double w2 = TAU * 107.65265;
	double w3 = TAU * 737.86223;
	double w4 = TAU * 12194.217;
	double K = 2 * sr;
	double secs[3][6] = {
		{1, 0, 0, 1, 2 * w1, w1 * w1},
		{1, 0, 0, 1, w2 + w3, w2 * w3},
		{0, 0, 1, 1, 2 * w4, w4 * w4},
	};
	std::vector<Biquad> out(3);
	for (int s = 0; s < 3; s++) {
		double b2 = secs[s][0], b1 = secs[s][1], b0 = secs[s][2], a2 = secs[s][3], a1 = secs[s][4], a0 = secs[s][5];
		double B0 = b2 * K * K + b1 * K + b0;
		double B1 = 2 * b0 - 2 * b2 * K * K;
		double B2 = b2 * K * K - b1 * K + b0;
		double A0 = a2 * K * K + a1 * K + a0;
		double A1 = 2 * a0 - 2 * a2 * K * K;
		double A2 = a2 * K * K - a1 * K + a0;
		Biquad &q = out[s];
		q.b0 = B0 / A0;
		q.b1 = B1 / A0;
		q.b2 = B2 / A0;
		q.a1 = A1 / A0;
		q.a2 = A2 / A0;
	}
	double w = (TAU * 1000) / sr;
	double mag = 1;
	for (Biquad &q : out) {
		double cr = js::cos(-w);
		double ci = js::sin(-w);
		auto re = [](double pcr, double pci, double a, double b, double c, double &o0, double &o1) {
			o0 = a + b * pcr + c * (pcr * pcr - pci * pci);
			o1 = b * pci + c * 2 * pcr * pci;
		};
		double nr, ni, dr, di;
		re(cr, ci, q.b0, q.b1, q.b2, nr, ni);
		re(cr, ci, 1, q.a1, q.a2, dr, di);
		mag *= js::hypot(nr, ni) / js::hypot(dr, di);
	}
	out[2].b0 /= mag;
	out[2].b1 /= mag;
	out[2].b2 /= mag;
	return out;
}

Meter::Meter(double p_sr) : sr(p_sr), aL(a_weighting(p_sr)), aR(a_weighting(p_sr)) { k = 1 - js::exp(-1 / p_sr); }

void Meter::tick(double l, double r) {
	double al = l, ar = r;
	for (Biquad &q : aL) al = q.tick(al);
	for (Biquad &q : aR) ar = q.tick(ar);
	z += k * (0.5 * (l * l + r * r) - z);
	a += k * (0.5 * (al * al + ar * ar) - a);
	double p = js::max(js::abs(l), js::abs(r));
	if (p > peak) peak = p;
	n++;
}

} // namespace bpsound
