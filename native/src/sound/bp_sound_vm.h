#pragma once
// A compiled sound graph: objects of the runtime (bp_sound_dsp.h) and a per-sample command list over a file of
// double registers. The GDScript compiler (addons/blueprints/sound/bp_sound.gd) emits it; it is the same program
// as the JavaScript that compiler.ts of blueprintsjs emits — the commands run in the order of its statements,
// and every expression is evaluated in the order of the JavaScript. Changing a graph needs no rebuild.
//
// Command = opcode, then its operands (int32): registers (r), object indices (o), immediates (#).
#include "bp_sound_dsp.h"

#include <string>
#include <vector>

namespace bpsound {

enum Op {
	OP_MOV = 1, // d a
	OP_ADD, OP_SUB, OP_MUL, OP_DIV, OP_SDIV, OP_POW, OP_MIN, OP_MAX, OP_LT, OP_GT, OP_EQ, // d a b
	OP_ABS, OP_SQRT, OP_EXP, OP_LOG10, OP_SIN, OP_ROUND, // d a
	OP_CLAMP, // d x a b
	OP_OR, // d a b: a || b
	OP_SEL, // d c a b: c ? a : b
	OP_TRIG, // d #k: (i === 0 ? T[k] : 0)
	OP_EVERY, // #mask #skip: skip the next #skip words unless (i & mask) === 0
	OP_FIELD, // d o #field
	OP_POISSON, // d o rate
	OP_LAG, // d o x t
	OP_NOISE, // d o #color
	OP_OSC, // d o #shape f
	OP_HOLD, // d o rate #glide
	OP_BQ_SET, // o #type f q gain
	OP_BQ_TICK, // d o x
	OP_DELAY, // d o x t fb
	OP_PAN, // o az
	OP_DIST, // o x d az #delay
	OP_PRECIP_CONFIG, // o rate near far dh cover capN capF lam
	OP_PRECIP, // o
	OP_DRIPS, // o rate size fall radius dh
	OP_EXT, // o
	OP_FOLIAGE, // o U N radius dh U0 mass chord
	OP_MERGE, // o #a #b #c #d (streams)
	OP_SPLIT, // o #s wa wb wc wd
	OP_SURFACE_SET, // o #material wet water ice snow gain
	OP_SURFACE, // o #s
	OP_BUBBLES, // o rate min max exponent excursion distance width
	OP_GUSTS, // o wind gust height z0 length
	OP_AEOLIAN, // o U N dMin dMax len rMin rMax St CL
	OP_EAR, // o U I C shelter rho
	OP_WHISTLE, // d o U w S V L level dist c rho
	OP_THUNDER, // o trig rate dist spread bearing top el tort seg clap #texture
	OP_METER, // #k a: M[k] = a (meter code)
	OP_COUNT
};

/** Fields an output reads from an object (OP_FIELD). */
enum Field {
	F_L = 0, F_R, F_U, F_MEAN, F_I, F_FLUX, F_TRUEN, F_RATE, F_LAST_RMIN, F_G0, F_G1, F_AIR_C, F_AIR_RHO,
};

/** A stream operand: -1 — no impacts, else object × 4 + output (Split has four). */
inline int stream_ref(int obj, int sub = 0) { return obj * 4 + sub; }

struct ProgramDesc {
	std::vector<double> regs; // initial values: parameters first (P), then constants and states
	int np = 0; // parameters (registers 0 … np-1)
	int sr_reg = -1; // register the sample rate is put into
	std::vector<int32_t> code, meter_code;
	std::vector<std::vector<double>> objects; // [type, args…]
	std::vector<std::string> ext; // external channels: names, in the order of their objects
	std::vector<int> ext_obj;
	int out_l = -1, out_r = -1;
	int air_t = -1, air_rh = -1, air_p = -1;
	int nm = 1, nt = 1;
	double full_scale = 100;
};

class Program {
public:
	double sr;
	Rng rng;
	Rng jitter;
	Air air;
	Viz viz;
	Meter meter;
	double pFS;
	std::vector<double> reg;
	int np = 0;
	std::vector<double> M;
	std::vector<uint8_t> T;
	std::vector<std::unique_ptr<Obj>> objs;
	std::vector<std::string> ext;
	std::vector<int> ext_obj;
	/** The last block before the scale to full scale (tests). */
	std::vector<double> last_l, last_r;
	/** Registers after sample `debug_i` of the block (tests). */
	int debug_i = -1;
	std::vector<double> debug_regs;

	/** Builds the program (objects in their order: the random numbers they draw are those of the web). */
	Program(const ProgramDesc &d, double sample_rate, uint32_t seed, uint32_t jitter_seed);
	/** Empty when the description is consistent, else what is wrong. */
	std::string error;
	void process(float *L, float *R, int n);
	External *external(const std::string &channel);

private:
	ProgramDesc desc;
	Impacts &stream(int ref);
	void run(const int32_t *code, size_t len, int i);
	bool check();
};

} // namespace bpsound
