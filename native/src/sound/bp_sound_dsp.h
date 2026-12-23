#pragma once
// Physical sound runtime: a C++ port of packages/sound/src/runtime/dsp.ts of blueprintsjs (MIT) — everything a
// compiled sound graph calls at audio rate. The arithmetic is written in the order of the JavaScript (the same
// doubles), Float32Array buffers are float here, and the math is bp_jsmath (V8's fdlibm), so a program renders
// the same samples as in the web editor (Node 22). The physics, its sources and its assumptions are described
// at each model in dsp.ts and in docs/physics.md of the sound editor; here only what differs is said.
#include "bp_jsmath.h"

#include <cstdint>
#include <limits>
#include <memory>
#include <vector>

namespace bpsound {

constexpr double PI = 3.141592653589793;
constexpr double TAU = PI * 2;
constexpr double SQRT2 = 1.4142135623730951;
constexpr double SQRT1_2 = 0.7071067811865476;
constexpr double P_REF = 2e-5;
constexpr double G = 9.81;
constexpr double RHO_W = 1000;
constexpr double RHO_ICE = 900;
constexpr double NU_AIR = 1.5e-5;
constexpr double INF = std::numeric_limits<double>::infinity();

inline double clamp(double x, double a, double b) { return x < a ? a : x > b ? b : x; }
inline double smooth(double a, double b, double x) {
	double t = clamp((x - a) / (b - a), 0, 1);
	return t * t * (3 - 2 * t);
}
/** ToInt32 of JavaScript (bit operations on numbers). */
int32_t to_int32(double x);
/** The same text in JavaScript: equal numbers, or both NaN (keys built with template strings). */
inline bool same(double a, double b) { return a == b || (a != a && b != b); }

/* ------------------------------------------------------------------ random */
/** Seeded generator (mulberry32). */
struct Rng {
	uint32_t s;
	double spare;
	explicit Rng(uint32_t seed = 1);
	double next();
	double range(double a, double b) { return a + (b - a) * next(); }
	double gauss();
	double exp() { return -js::log(1 - next()); }
	double white() { return next() * 2 - 1; }
};

/* ------------------------------------------------------------------ air (ISO 9613-1) */
double air_alpha(double f, double tc, double rh, double kPa);
inline double sound_speed(double tc) { return 331.3 * js::sqrt(1 + tc / 273.15); }

struct Air {
	double sr;
	static constexpr int N = 72;
	double dMin = 0.25, dMax = 40000;
	double k[N], fc[N];
	bool has_key = false;
	double key[3] = {0, 0, 0};
	double tc = 20, rh = 50, kPa = 101.325;
	double c, rho = 1.204;
	explicit Air(double p_sr);
	void set(double tc, double rh, double kPa);
	double alpha(double f) const { return air_alpha(f, tc, rh, kPa); }
	double idx(double d) const;
	double cutoff(double d) const;
	double coef(double d) const;
};

/* ------------------------------------------------------------------ filters */
enum BqType { BQ_NONE = 0, BQ_LOWPASS = 1, BQ_HIGHPASS, BQ_BANDPASS, BQ_NOTCH, BQ_PEAK, BQ_LOWSHELF, BQ_HIGHSHELF, BQ_ALLPASS };

struct Biquad {
	double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0, z1 = 0, z2 = 0;
	double key = NAN;
	Biquad &set(int type, double sr, double f, double q, double db = 0);
	double tick(double x) {
		double y = b0 * x + z1;
		z1 = b1 * x - a1 * y + z2;
		z2 = b2 * x - a2 * y;
		return y;
	}
	void reset() { z1 = z2 = 0; }
};

struct OnePole {
	double y = 0, k = 1, f = -1;
	OnePole &set(double sr, double p_f) {
		if (p_f != f) {
			f = p_f;
			k = p_f >= sr * 0.5 ? 1 : 1 - js::exp((-TAU * js::max(p_f, 0.01)) / sr);
		}
		return *this;
	}
	double tick(double x) {
		y += k * (x - y);
		return y;
	}
};

/* ------------------------------------------------------------------ objects of a program */
enum ObjType {
	OBJ_POISSON = 1, OBJ_LAG, OBJ_NOISE, OBJ_OSC, OBJ_HOLD, OBJ_BIQUAD, OBJ_DELAY, OBJ_PAN, OBJ_DISTANCE,
	OBJ_PRECIP, OBJ_DRIPS, OBJ_EXTERNAL, OBJ_FOLIAGE, OBJ_MERGE, OBJ_SPLIT, OBJ_SURFACE, OBJ_BUBBLES,
	OBJ_GUSTS, OBJ_AEOLIAN, OBJ_EAR, OBJ_WHISTLE, OBJ_THUNDER,
};

struct Obj {
	int type = 0;
	virtual ~Obj() {}
};

struct Noise : Obj {
	Rng *rng;
	double b[7] = {0, 0, 0, 0, 0, 0, 0};
	double br = 0;
	explicit Noise(Rng *r) : rng(r) { type = OBJ_NOISE; }
	double white() { return rng->white() * 1.7320508; }
	double pink();
	double brown() {
		br = 0.995 * br + rng->white() * 0.1;
		return br * 3.2;
	}
};

struct Lag : Obj {
	double sr, y = NAN;
	explicit Lag(double p_sr) : sr(p_sr) { type = OBJ_LAG; }
	double tick(double x, double t) {
		if (y != y) y = x;
		double k = t <= 0 ? 1 : 1 - js::exp(-1 / (t * sr));
		y += k * (x - y);
		return y;
	}
};

struct Osc : Obj {
	double sr, ph = 0;
	explicit Osc(double p_sr) : sr(p_sr) { type = OBJ_OSC; }
	double tick(int shape, double f);
};

struct Delay : Obj {
	double sr;
	int n;
	std::vector<float> buf;
	int w = 0;
	Delay(double p_sr, double maxSec);
	double tick(double x, double sec, double fb);
};

struct Hold : Obj {
	double sr;
	Rng *rng;
	double t = 0, v, prev;
	Hold(double p_sr, Rng *r) : sr(p_sr), rng(r) {
		type = OBJ_HOLD;
		v = r->next();
		prev = v;
	}
	double tick(double rate, int glide) {
		t += rate / sr;
		if (t >= 1) {
			t -= js::floor(t);
			prev = v;
			v = rng->next();
		}
		return glide ? prev + (v - prev) * smooth(0, 1, t) : v;
	}
};

struct Poisson : Obj {
	double sr;
	Rng *rng;
	double left = -1;
	Poisson(double p_sr, Rng *r) : sr(p_sr), rng(r) { type = OBJ_POISSON; }
	double tick(double rate) {
		if (!(rate > 0)) {
			left = -1;
			return 0;
		}
		if (left < 0) left = (rng->exp() * sr) / rate;
		left -= 1;
		if (left <= 0) {
			left = (rng->exp() * sr) / rate;
			return 1;
		}
		return 0;
	}
};

/** Equal-power pan gains: L² + R² = 2. */
inline double *pan_gains(double az, double *out) {
	double p = js::sin(az);
	double a = ((p + 1) * PI) / 4;
	out[0] = SQRT2 * js::cos(a);
	out[1] = SQRT2 * js::sin(a);
	return out;
}

struct PanGains : Obj {
	double g[2] = {0, 0};
	PanGains() { type = OBJ_PAN; }
};

struct Ring {
	std::vector<float> L, R;
	int mask, size, pos = 0;
	double l = 0, r = 0;
	explicit Ring(int n = 1 << 16);
	void add(int off, double pl, double pr) {
		int i = (pos + off) & mask;
		L[i] = (float)((double)L[i] + pl);
		R[i] = (float)((double)R[i] + pr);
	}
	void take() {
		int i = pos;
		l = L[i];
		r = R[i];
		L[i] = 0;
		R[i] = 0;
		pos = (i + 1) & mask;
	}
};

/* ------------------------------------------------------------------ impacts */
struct Impacts {
	int cap, n = 0;
	std::vector<double> m, v, D, x, z, dh, e, liq, tau, w, kind;
	explicit Impacts(int p_cap = 16);
	int push(double pm, double pv, double pD, double px, double pz, double pdh, double pe, double pliq, double ptau, double pw, double pkind);
	int copy(const Impacts &src, int i);
};

/** Hits for the editor's map: x, z, level (dB at the listener), kind. */
struct Viz {
	int n;
	std::vector<float> buf;
	int64_t w = 0, count = 0;
	int every = 1, skip = 0;
	explicit Viz(int p_n = 512) : n(p_n), buf(p_n * 4, 0.f) {}
	void add(double x, double z, double db, double kind) {
		if (++skip < every) return;
		skip = 0;
		int o = (int)(w % n) * 4;
		buf[o] = (float)x;
		buf[o + 1] = (float)z;
		buf[o + 2] = (float)db;
		buf[o + 3] = (float)kind;
		w++;
		count++;
	}
};

struct Merge : Obj {
	Impacts out{32};
	Merge() { type = OBJ_MERGE; }
	Impacts &tick(const Impacts &a, const Impacts &b, const Impacts &c, const Impacts &d);
};

struct Split : Obj {
	Rng *rng;
	Impacts outs[4] = {Impacts(16), Impacts(16), Impacts(16), Impacts(16)};
	explicit Split(Rng *r) : rng(r) { type = OBJ_SPLIT; }
	void tick(const Impacts &src, double a, double b, double c, double d);
};

inline double rain_vt(double Dmm) { return js::max(0.1, 9.65 - 10.3 * js::exp(-0.6 * Dmm)); }
inline double hail_vt(double Dmm) { return 8.445 * js::pow(Dmm / 10, 0.553); }

struct Precip : Obj {
	double sr;
	Rng *rng;
	bool hail;
	Impacts out{16};
	bool has_key = false;
	double key[8];
	int nb = 0;
	double Dt[240], cdf[240], wt[240];
	double dD = 0, flux = 0, rateN = 0, rateF = 0, leftN = -1, leftF = -1, wN = 1, wF = 1;
	double c_near = 6, c_far = 40, c_dh = -1.7, c_cover = 1, c_lam = 0.5;
	double ke = 0, meanD = 0, trueN = NAN, trueF = NAN;
	Precip(double p_sr, Rng *r, bool p_hail) : sr(p_sr), rng(r), hail(p_hail) { type = OBJ_PRECIP; }
	void config(double rate, double near, double far, double dh, double cover, double capN, double capF, double lam);
	int bin();
	void emit(double r0, double r1, double w);
	Impacts &tick();
};

struct Drips : Obj {
	double sr;
	Rng *rng;
	Impacts out{8};
	double left = -1;
	Drips(double p_sr, Rng *r) : sr(p_sr), rng(r) { type = OBJ_DRIPS; }
	Impacts &tick(double rate, double Dmm, double fall, double radius, double dh);
};

/** Impacts from outside. The web spreads a batch over the frame with Math.random(); here a seeded generator. */
struct External : Obj {
	double sr;
	Rng *jitter;
	Impacts out{16};
	static constexpr int CAP = 8192;
	std::vector<double> q, t;
	int64_t head = 0, tail = 0, now = 0;
	External(double p_sr, Rng *j) : sr(p_sr), jitter(j), q(8 * CAP, 0.0), t(CAP, 0.0) { type = OBJ_EXTERNAL; }
	void push(const float *data, int len, double span);
	Impacts &tick();
};

/* ------------------------------------------------------------------ surfaces */
enum MatKind { MAT_RIGID, MAT_SOFT, MAT_PLATE, MAT_WATER };
struct Material {
	const char *name;
	int kind;
	double tauS, eta, lp, splash;
	bool has_grains;
	double grain_n, grain_share, grainTau;
	double E, rho, nu, h, lx, ly, etaI;
	bool baffled;
	double couple;
};
/** MATERIAL_KEYS order of nodes.ts. */
const Material *material(int index);
int material_count();

struct Surface : Obj {
	double sr;
	Rng *rng;
	Air *air;
	Viz *viz;
	Ring ring{1 << 17};
	std::vector<float> tmp;
	int dirty;
	double pan[2] = {0, 0};
	const Material *mat;
	bool has_key = false;
	int key_mat = -1;
	double key_wet = 0;
	double L = 0, R = 0, gain = 1;
	static constexpr int B = 4, M = 20;
	double mf[B * M], a1[B * M], a2[B * M], y1[B * M], y2[B * M], sw[B * M], s2w[B * M], rr[B * M], dk[B * M], share[B * M];
	double eIn[M];
	double dfRep = 1;
	bool modal = false;
	double wet = 0, water = 0, ice = 0, snow = 0;
	double Db = 0, ms = 0, fc = 0;
	double energy = 0;
	Surface(double p_sr, Rng *r, Air *a, Viz *v);
	void set(int mat_index, double wet, double water, double ice, double snow, double gainDb);
	void modes(const Material *m);
	void commit(int len, double e2, double d, double az, int delay, bool abs = false);
	int dgauss(int o, double sigma);
	void tick(const Impacts &ev);
	void ring_modes();
	void hit(const Impacts &ev, int i);
	double bubble(double Dmm, double w, double d, double az, int delay);
	double plate(double J, double m, double v, double tau, double w, double d, double az, int delay);
};

struct Bubbles : Obj {
	double sr;
	Rng *rng;
	Air *air;
	Ring ring{1 << 15};
	double left = -1, L = 0, R = 0;
	double pan[2] = {0, 0};
	Bubbles(double p_sr, Rng *r, Air *a) : sr(p_sr), rng(r), air(a) { type = OBJ_BUBBLES; }
	void tick(double rate, double aMin, double aMax, double gamma, double eps, double dist, double width);
	void one(double a0, double a1, double g, double eps, double dist, double width);
};

/* ------------------------------------------------------------------ wind */
struct Gusts : Obj {
	double sr;
	Rng *rng;
	double u = 0, a = 0, b = 0, U = 0, I = 0, mean = 0;
	int cnt = 0;
	Gusts(double p_sr, Rng *r) : sr(p_sr), rng(r) { type = OBJ_GUSTS; }
	double tick(double u10, double gust, double z, double z0, double Lsc);
};

struct Aeolian : Obj {
	double sr;
	Rng *rng;
	Air *air;
	static constexpr int K = 12;
	Biquad bq[K];
	double loc[K], pl[K], pr[K], g[K];
	int cnt = 0;
	OnePole lp, lp2;
	double L = 0, R = 0;
	Aeolian(double p_sr, Rng *r, Air *a);
	void tick(double U, double N, double dMin, double dMax, double len, double rMin, double rMax, double St, double CL);
};

struct Foliage : Obj {
	double sr;
	Rng *rng;
	Impacts out{8};
	double left = -1, rate = 0;
	Foliage(double p_sr, Rng *r) : sr(p_sr), rng(r) { type = OBJ_FOLIAGE; }
	Impacts &tick(double U, double N, double radius, double dh, double U0, double leafG, double chord);
};

struct EarWind : Obj {
	double sr;
	Rng *rng;
	Biquad a, b;
	Noise n1, n2;
	double L = 0, R = 0, g = 0;
	int cnt = 0;
	EarWind(double p_sr, Rng *r) : sr(p_sr), rng(r), n1(r), n2(r) { type = OBJ_EAR; }
	void tick(double U, double I, double C, double shelter, double rho);
};

struct Whistle : Obj {
	double sr;
	Rng *rng;
	Biquad bq;
	double out = 0, g = 0, env = 0, f = 0;
	int cnt = 0;
	Whistle(double p_sr, Rng *r) : sr(p_sr), rng(r) { type = OBJ_WHISTLE; }
	double tick(double U, double w, double S, double V, double Lneck, double level, double dist, double c, double rho);
};

/* ------------------------------------------------------------------ thunder */
double pulse_len(double rc, double r, double h0);

struct ThunderJob;
struct Thunder : Obj {
	double sr;
	Rng *rng;
	Air *air;
	Viz *viz;
	std::vector<std::unique_ptr<ThunderJob>> jobs;
	struct Play {
		std::unique_ptr<ThunderJob> job;
		int64_t at;
	};
	std::vector<Play> plays;
	double L = 0, R = 0;
	int64_t t = 0;
	double pan[2] = {0, 0};
	bool has_last = false;
	double last_rMin = 0, last_rMax = 0, last_dur = 0;
	int last_segs = 0, last_strokes = 0;
	double left = -1;
	Thunder(double p_sr, Rng *r, Air *a, Viz *v);
	~Thunder();
	ThunderJob *strike(double dist, double bearing, double top, double el, double tort, double seg, double clapDb, int texture);
	/** One slice of the composition (a `next()` of the generator of the web): true when done. */
	bool compose(ThunderJob &job);
	bool render(ThunderJob &job, int budget);
	void tick(double trigger, double rate, double dist, double spread, double bearing, double top, double el, double tort, double seg, double clapDb, int texture);
	bool poisson(double perSec);
};

/* ------------------------------------------------------------------ distance */
struct Distance : Obj {
	double sr;
	Air *air;
	Delay delay;
	OnePole lp;
	double pan[2] = {0, 0};
	double L = 0, R = 0, k = 1;
	int cnt = 0;
	Distance(double p_sr, Air *a) : sr(p_sr), air(a), delay(p_sr, 3) { type = OBJ_DISTANCE; }
	void tick(double x, double d, double az, int useDelay);
};

/* ------------------------------------------------------------------ meters */
std::vector<Biquad> a_weighting(double sr);

struct Meter {
	double sr;
	std::vector<Biquad> aL, aR;
	double z = 0, a = 0, peak = 0, k;
	int64_t n = 0;
	explicit Meter(double p_sr);
	void tick(double l, double r);
	static double db(double ms) { return 10 * js::log10(js::max(ms, 1e-20) / (P_REF * P_REF)); }
};

} // namespace bpsound
