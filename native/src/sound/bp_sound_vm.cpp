// A compiled sound graph run per sample. See bp_sound_vm.h.
#include "bp_sound_vm.h"

namespace bpsound {

static Impacts NONE_IMPACTS(1);

// operands of each command: r — register, o — object, i — immediate, s — stream, e — skip, k — meter, t — trigger
static const char *SIG[OP_COUNT] = {
	"", // 0
	"rr", // MOV
	"rrr", "rrr", "rrr", "rrr", "rrr", "rrr", "rrr", "rrr", "rrr", "rrr", "rrr", // ADD … EQ
	"rr", "rr", "rr", "rr", "rr", "rr", // ABS … ROUND
	"rrrr", // CLAMP
	"rrr", // OR
	"rrrr", // SEL
	"rt", // TRIG
	"ie", // EVERY
	"roi", // FIELD
	"ror", // POISSON
	"rorr", // LAG
	"roi", // NOISE
	"roir", // OSC
	"rori", // HOLD
	"oirrr", // BQ_SET
	"ror", // BQ_TICK
	"rorrr", // DELAY
	"or", // PAN
	"orrri", // DIST
	"orrrrrrrr", // PRECIP_CONFIG
	"o", // PRECIP
	"orrrrr", // DRIPS
	"o", // EXT
	"orrrrrrr", // FOLIAGE
	"ossss", // MERGE
	"osrrrr", // SPLIT
	"oirrrrr", // SURFACE_SET
	"os", // SURFACE
	"orrrrrrr", // BUBBLES
	"orrrrr", // GUSTS
	"orrrrrrrrr", // AEOLIAN
	"orrrrr", // EAR
	"rorrrrrrrrr", // WHISTLE
	"orrrrrrrrrri", // THUNDER
	"kr", // METER
};

// object type each command works on (0: none / any)
static int op_object(int op) {
	switch (op) {
		case OP_POISSON: return OBJ_POISSON;
		case OP_LAG: return OBJ_LAG;
		case OP_NOISE: return OBJ_NOISE;
		case OP_OSC: return OBJ_OSC;
		case OP_HOLD: return OBJ_HOLD;
		case OP_BQ_SET:
		case OP_BQ_TICK: return OBJ_BIQUAD;
		case OP_DELAY: return OBJ_DELAY;
		case OP_PAN: return OBJ_PAN;
		case OP_DIST: return OBJ_DISTANCE;
		case OP_PRECIP_CONFIG:
		case OP_PRECIP: return OBJ_PRECIP;
		case OP_DRIPS: return OBJ_DRIPS;
		case OP_EXT: return OBJ_EXTERNAL;
		case OP_FOLIAGE: return OBJ_FOLIAGE;
		case OP_MERGE: return OBJ_MERGE;
		case OP_SPLIT: return OBJ_SPLIT;
		case OP_SURFACE_SET:
		case OP_SURFACE: return OBJ_SURFACE;
		case OP_BUBBLES: return OBJ_BUBBLES;
		case OP_GUSTS: return OBJ_GUSTS;
		case OP_AEOLIAN: return OBJ_AEOLIAN;
		case OP_EAR: return OBJ_EAR;
		case OP_WHISTLE: return OBJ_WHISTLE;
		case OP_THUNDER: return OBJ_THUNDER;
		default: return 0;
	}
}

/** The biquad of a Filter node is an object of its own type (it has no class in the web: `new H.Biquad()`). */
struct BiquadObj : Obj {
	Biquad q;
	BiquadObj() { type = OBJ_BIQUAD; }
};

Program::Program(const ProgramDesc &d, double sample_rate, uint32_t seed, uint32_t jitter_seed) :
		sr(sample_rate), rng(seed), jitter(jitter_seed), air(sample_rate), viz(512), meter(sample_rate), desc(d) {
	pFS = 2e-5 * js::pow(10, d.full_scale / 20);
	reg = d.regs;
	np = d.np;
	if (d.sr_reg >= 0 && d.sr_reg < (int)reg.size()) reg[d.sr_reg] = sample_rate;
	M.assign(std::max(1, d.nm), 0.0);
	T.assign(std::max(1, d.nt), 0);
	ext = d.ext;
	ext_obj = d.ext_obj;
	for (const std::vector<double> &o : d.objects) {
		int t = o.empty() ? 0 : (int)o[0];
		double a1 = o.size() > 1 ? o[1] : 0;
		Obj *p = nullptr;
		switch (t) {
			case OBJ_POISSON: p = new Poisson(sr, &rng); break;
			case OBJ_LAG: p = new Lag(sr); break;
			case OBJ_NOISE: p = new Noise(&rng); break;
			case OBJ_OSC: p = new Osc(sr); break;
			case OBJ_HOLD: p = new Hold(sr, &rng); break;
			case OBJ_BIQUAD: p = new BiquadObj(); break;
			case OBJ_DELAY: p = new Delay(sr, a1 > 0 ? a1 : 4); break;
			case OBJ_PAN: p = new PanGains(); break;
			case OBJ_DISTANCE: p = new Distance(sr, &air); break;
			case OBJ_PRECIP: p = new Precip(sr, &rng, a1 != 0); break;
			case OBJ_DRIPS: p = new Drips(sr, &rng); break;
			case OBJ_EXTERNAL: p = new External(sr, &jitter); break;
			case OBJ_FOLIAGE: p = new Foliage(sr, &rng); break;
			case OBJ_MERGE: p = new Merge(); break;
			case OBJ_SPLIT: p = new Split(&rng); break;
			case OBJ_SURFACE: p = new Surface(sr, &rng, &air, &viz); break;
			case OBJ_BUBBLES: p = new Bubbles(sr, &rng, &air); break;
			case OBJ_GUSTS: p = new Gusts(sr, &rng); break;
			case OBJ_AEOLIAN: p = new Aeolian(sr, &rng, &air); break;
			case OBJ_EAR: p = new EarWind(sr, &rng); break;
			case OBJ_WHISTLE: p = new Whistle(sr, &rng); break;
			case OBJ_THUNDER: p = new Thunder(sr, &rng, &air, &viz); break;
			default:
				error = "unknown object type " + std::to_string(t);
				p = new PanGains();
		}
		objs.emplace_back(p);
	}
	if (error.empty() && !check()) {
		if (error.empty()) error = "bad program";
	}
}

External *Program::external(const std::string &channel) {
	for (size_t i = 0; i < ext.size(); i++)
		if (ext[i] == channel && i < ext_obj.size()) {
			int o = ext_obj[i];
			if (o >= 0 && o < (int)objs.size() && objs[o]->type == OBJ_EXTERNAL) return static_cast<External *>(objs[o].get());
		}
	return nullptr;
}

Impacts &Program::stream(int ref) {
	if (ref < 0) return NONE_IMPACTS;
	Obj *o = objs[ref >> 2].get();
	int sub = ref & 3;
	switch (o->type) {
		case OBJ_PRECIP: return static_cast<Precip *>(o)->out;
		case OBJ_DRIPS: return static_cast<Drips *>(o)->out;
		case OBJ_EXTERNAL: return static_cast<External *>(o)->out;
		case OBJ_FOLIAGE: return static_cast<Foliage *>(o)->out;
		case OBJ_MERGE: return static_cast<Merge *>(o)->out;
		case OBJ_SPLIT: return static_cast<Split *>(o)->outs[sub];
		default: return NONE_IMPACTS;
	}
}

static bool is_stream_obj(int t) {
	return t == OBJ_PRECIP || t == OBJ_DRIPS || t == OBJ_EXTERNAL || t == OBJ_FOLIAGE || t == OBJ_MERGE || t == OBJ_SPLIT;
}

bool Program::check() {
	int nr = (int)reg.size();
	int no = (int)objs.size();
	auto chk = [&](const std::vector<int32_t> &code) -> bool {
		size_t pc = 0;
		while (pc < code.size()) {
			int op = code[pc];
			if (op <= 0 || op >= OP_COUNT) {
				error = "bad command " + std::to_string(op) + " at " + std::to_string(pc);
				return false;
			}
			const char *sig = SIG[op];
			size_t len = 0;
			while (sig[len]) len++;
			if (pc + 1 + len > code.size()) {
				error = "truncated command at " + std::to_string(pc);
				return false;
			}
			for (size_t k = 0; k < len; k++) {
				int v = code[pc + 1 + k];
				switch (sig[k]) {
					case 'r':
						if (v < 0 || v >= nr) {
							error = "bad register at " + std::to_string(pc);
							return false;
						}
						break;
					case 'o': {
						if (op == OP_FIELD && v == -1 && (code[pc + 3] == F_AIR_C || code[pc + 3] == F_AIR_RHO)) break;
						if (v < 0 || v >= no) {
							error = "bad object at " + std::to_string(pc);
							return false;
						}
						int want = op_object(op);
						if (want && objs[v]->type != want) {
							error = "wrong object at " + std::to_string(pc);
							return false;
						}
						break;
					}
					case 's':
						if (v >= 0 && ((v >> 2) >= no || !is_stream_obj(objs[v >> 2]->type))) {
							error = "bad stream at " + std::to_string(pc);
							return false;
						}
						break;
					case 'k':
						if (v < 0 || v >= (int)M.size()) {
							error = "bad meter at " + std::to_string(pc);
							return false;
						}
						break;
					case 't':
						if (v < 0 || v >= (int)T.size()) {
							error = "bad trigger at " + std::to_string(pc);
							return false;
						}
						break;
					case 'e':
						if (v < 0 || pc + 1 + len + v > code.size()) {
							error = "bad skip at " + std::to_string(pc);
							return false;
						}
						break;
					default:
						break;
				}
			}
			if (op == OP_FIELD) {
				int o = code[pc + 2];
				int f = code[pc + 3];
				if (f < F_L || f > F_AIR_RHO) {
					error = "bad field at " + std::to_string(pc);
					return false;
				}
				(void)o;
			}
			pc += 1 + len;
		}
		return true;
	};
	if (desc.out_l < 0 || desc.out_l >= nr || desc.out_r < 0 || desc.out_r >= nr) {
		error = "bad output registers";
		return false;
	}
	if (desc.air_t < 0 || desc.air_t >= nr || desc.air_rh < 0 || desc.air_rh >= nr || desc.air_p < 0 || desc.air_p >= nr) {
		error = "bad air registers";
		return false;
	}
	return chk(desc.code) && chk(desc.meter_code);
}

static double field(Obj *o, int f, Air &air) {
	switch (f) {
		case F_AIR_C: return air.c;
		case F_AIR_RHO: return air.rho;
		default: break;
	}
	if (!o) return NAN;
	switch (o->type) {
		case OBJ_DISTANCE: {
			Distance *p = static_cast<Distance *>(o);
			return f == F_L ? p->L : f == F_R ? p->R : NAN;
		}
		case OBJ_SURFACE: {
			Surface *p = static_cast<Surface *>(o);
			return f == F_L ? p->L : f == F_R ? p->R : NAN;
		}
		case OBJ_BUBBLES: {
			Bubbles *p = static_cast<Bubbles *>(o);
			return f == F_L ? p->L : f == F_R ? p->R : NAN;
		}
		case OBJ_AEOLIAN: {
			Aeolian *p = static_cast<Aeolian *>(o);
			return f == F_L ? p->L : f == F_R ? p->R : NAN;
		}
		case OBJ_EAR: {
			EarWind *p = static_cast<EarWind *>(o);
			return f == F_L ? p->L : f == F_R ? p->R : NAN;
		}
		case OBJ_THUNDER: {
			Thunder *p = static_cast<Thunder *>(o);
			if (f == F_LAST_RMIN) return p->has_last ? p->last_rMin : 0;
			return f == F_L ? p->L : f == F_R ? p->R : NAN;
		}
		case OBJ_GUSTS: {
			Gusts *p = static_cast<Gusts *>(o);
			return f == F_U ? p->U : f == F_MEAN ? p->mean : f == F_I ? p->I : NAN;
		}
		case OBJ_PRECIP: {
			Precip *p = static_cast<Precip *>(o);
			return f == F_FLUX ? p->flux : f == F_TRUEN ? p->trueN : NAN;
		}
		case OBJ_FOLIAGE: return f == F_RATE ? static_cast<Foliage *>(o)->rate : NAN;
		case OBJ_PAN: {
			PanGains *p = static_cast<PanGains *>(o);
			return f == F_G0 ? p->g[0] : f == F_G1 ? p->g[1] : NAN;
		}
		default: return NAN;
	}
}

void Program::run(const int32_t *code, size_t clen, int i) {
	double *r = reg.data();
	size_t pc = 0;
	while (pc < clen) {
		const int32_t *c = code + pc;
		switch (c[0]) {
			case OP_MOV: r[c[1]] = r[c[2]]; pc += 3; break;
			case OP_ADD: r[c[1]] = r[c[2]] + r[c[3]]; pc += 4; break;
			case OP_SUB: r[c[1]] = r[c[2]] - r[c[3]]; pc += 4; break;
			case OP_MUL: r[c[1]] = r[c[2]] * r[c[3]]; pc += 4; break;
			case OP_DIV: r[c[1]] = r[c[2]] / r[c[3]]; pc += 4; break;
			case OP_SDIV: r[c[1]] = r[c[3]] != 0 ? r[c[2]] / r[c[3]] : 0; pc += 4; break;
			case OP_POW: r[c[1]] = js::pow(r[c[2]], r[c[3]]); pc += 4; break;
			case OP_MIN: r[c[1]] = js::min(r[c[2]], r[c[3]]); pc += 4; break;
			case OP_MAX: r[c[1]] = js::max(r[c[2]], r[c[3]]); pc += 4; break;
			case OP_LT: r[c[1]] = r[c[2]] < r[c[3]] ? 1 : 0; pc += 4; break;
			case OP_GT: r[c[1]] = r[c[2]] > r[c[3]] ? 1 : 0; pc += 4; break;
			case OP_EQ: r[c[1]] = r[c[2]] == r[c[3]] ? 1 : 0; pc += 4; break;
			case OP_ABS: r[c[1]] = js::abs(r[c[2]]); pc += 3; break;
			case OP_SQRT: r[c[1]] = js::sqrt(r[c[2]]); pc += 3; break;
			case OP_EXP: r[c[1]] = js::exp(r[c[2]]); pc += 3; break;
			case OP_LOG10: r[c[1]] = js::log10(r[c[2]]); pc += 3; break;
			case OP_SIN: r[c[1]] = js::sin(r[c[2]]); pc += 3; break;
			case OP_ROUND: r[c[1]] = js::round(r[c[2]]); pc += 3; break;
			case OP_CLAMP: r[c[1]] = clamp(r[c[2]], r[c[3]], r[c[4]]); pc += 5; break;
			case OP_OR: r[c[1]] = js::truthy(r[c[2]]) ? r[c[2]] : r[c[3]]; pc += 4; break;
			case OP_SEL: r[c[1]] = js::truthy(r[c[2]]) ? r[c[3]] : r[c[4]]; pc += 5; break;
			case OP_TRIG: r[c[1]] = i == 0 ? T[c[2]] : 0; pc += 3; break;
			case OP_EVERY: pc += 3 + ((i & c[1]) == 0 ? 0 : c[2]); break;
			case OP_FIELD: r[c[1]] = field(c[2] >= 0 ? objs[c[2]].get() : nullptr, c[3], air); pc += 4; break;
			case OP_POISSON: r[c[1]] = static_cast<Poisson *>(objs[c[2]].get())->tick(r[c[3]]); pc += 4; break;
			case OP_LAG: r[c[1]] = static_cast<Lag *>(objs[c[2]].get())->tick(r[c[3]], r[c[4]]); pc += 5; break;
			case OP_NOISE: {
				Noise *o = static_cast<Noise *>(objs[c[2]].get());
				r[c[1]] = c[3] == 1 ? o->pink() : c[3] == 2 ? o->brown() : o->white();
				pc += 4;
				break;
			}
			case OP_OSC: r[c[1]] = static_cast<Osc *>(objs[c[2]].get())->tick(c[3], r[c[4]]); pc += 5; break;
			case OP_HOLD: r[c[1]] = static_cast<Hold *>(objs[c[2]].get())->tick(r[c[3]], c[4]); pc += 5; break;
			case OP_BQ_SET: static_cast<BiquadObj *>(objs[c[1]].get())->q.set(c[2], sr, r[c[3]], r[c[4]], r[c[5]]); pc += 6; break;
			case OP_BQ_TICK: r[c[1]] = static_cast<BiquadObj *>(objs[c[2]].get())->q.tick(r[c[3]]); pc += 4; break;
			case OP_DELAY: r[c[1]] = static_cast<Delay *>(objs[c[2]].get())->tick(r[c[3]], r[c[4]], r[c[5]]); pc += 6; break;
			case OP_PAN: pan_gains(r[c[2]], static_cast<PanGains *>(objs[c[1]].get())->g); pc += 3; break;
			case OP_DIST: static_cast<Distance *>(objs[c[1]].get())->tick(r[c[2]], r[c[3]], r[c[4]], c[5]); pc += 6; break;
			case OP_PRECIP_CONFIG:
				static_cast<Precip *>(objs[c[1]].get())->config(r[c[2]], r[c[3]], r[c[4]], r[c[5]], r[c[6]], r[c[7]], r[c[8]], r[c[9]]);
				pc += 10;
				break;
			case OP_PRECIP: static_cast<Precip *>(objs[c[1]].get())->tick(); pc += 2; break;
			case OP_DRIPS: static_cast<Drips *>(objs[c[1]].get())->tick(r[c[2]], r[c[3]], r[c[4]], r[c[5]], r[c[6]]); pc += 7; break;
			case OP_EXT: static_cast<External *>(objs[c[1]].get())->tick(); pc += 2; break;
			case OP_FOLIAGE:
				static_cast<Foliage *>(objs[c[1]].get())->tick(r[c[2]], r[c[3]], r[c[4]], r[c[5]], r[c[6]], r[c[7]], r[c[8]]);
				pc += 9;
				break;
			case OP_MERGE: static_cast<Merge *>(objs[c[1]].get())->tick(stream(c[2]), stream(c[3]), stream(c[4]), stream(c[5])); pc += 6; break;
			case OP_SPLIT: static_cast<Split *>(objs[c[1]].get())->tick(stream(c[2]), r[c[3]], r[c[4]], r[c[5]], r[c[6]]); pc += 7; break;
			case OP_SURFACE_SET: static_cast<Surface *>(objs[c[1]].get())->set(c[2], r[c[3]], r[c[4]], r[c[5]], r[c[6]], r[c[7]]); pc += 8; break;
			case OP_SURFACE: static_cast<Surface *>(objs[c[1]].get())->tick(stream(c[2])); pc += 3; break;
			case OP_BUBBLES:
				static_cast<Bubbles *>(objs[c[1]].get())->tick(r[c[2]], r[c[3]], r[c[4]], r[c[5]], r[c[6]], r[c[7]], r[c[8]]);
				pc += 9;
				break;
			case OP_GUSTS: static_cast<Gusts *>(objs[c[1]].get())->tick(r[c[2]], r[c[3]], r[c[4]], r[c[5]], r[c[6]]); pc += 7; break;
			case OP_AEOLIAN:
				static_cast<Aeolian *>(objs[c[1]].get())->tick(r[c[2]], r[c[3]], r[c[4]], r[c[5]], r[c[6]], r[c[7]], r[c[8]], r[c[9]], r[c[10]]);
				pc += 11;
				break;
			case OP_EAR: static_cast<EarWind *>(objs[c[1]].get())->tick(r[c[2]], r[c[3]], r[c[4]], r[c[5]], r[c[6]]); pc += 7; break;
			case OP_WHISTLE:
				r[c[1]] = static_cast<Whistle *>(objs[c[2]].get())->tick(r[c[3]], r[c[4]], r[c[5]], r[c[6]], r[c[7]], r[c[8]], r[c[9]], r[c[10]], r[c[11]]);
				pc += 12;
				break;
			case OP_METER: M[c[1]] = r[c[2]]; pc += 3; break;
			case OP_THUNDER:
				static_cast<Thunder *>(objs[c[1]].get())->tick(r[c[2]], r[c[3]], r[c[4]], r[c[5]], r[c[6]], r[c[7]], r[c[8]], r[c[9]], r[c[10]], r[c[11]], c[12]);
				pc += 13;
				break;
			default: pc = clen; break;
		}
	}
}

void Program::process(float *L, float *R, int n) {
	if (!error.empty()) {
		for (int i = 0; i < n; i++) L[i] = R[i] = 0;
		return;
	}
	double *r = reg.data();
	air.set(r[desc.air_t], r[desc.air_rh], r[desc.air_p] / 10);
	for (int i = 0; i < n; i++) {
		run(desc.code.data(), desc.code.size(), i);
		if (i == debug_i) debug_regs = reg;
		double l_ = r[desc.out_l];
		double r_ = r[desc.out_r];
		meter.tick(l_, r_);
		if ((int)last_l.size() != n) {
			last_l.assign(n, 0.0);
			last_r.assign(n, 0.0);
		}
		last_l[i] = l_;
		last_r[i] = r_;
		L[i] = (float)(l_ / pFS);
		R[i] = (float)(r_ / pFS);
		if (i == 0)
			for (uint8_t &t : T) t = 0;
		if (i == n - 1) run(desc.meter_code.data(), desc.meter_code.size(), i);
	}
}

} // namespace bpsound
