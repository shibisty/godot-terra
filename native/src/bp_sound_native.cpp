// Звуковые графы Terra на C++ (см. bp_sound_native.h).
#include "bp_sound_native.h"

#include <godot_cpp/core/class_db.hpp>

#include <chrono>
#include <cmath>

using namespace godot;

BpSoundNative::BpSoundNative() {
	hl.assign(HIST, 0.f);
	hr.assign(HIST, 0.f);
	for (int i = 0; i < BLOCK; i++) bl[i] = br[i] = tl[i] = tr[i] = 0;
}

static std::vector<double> to_doubles(const Variant &v) {
	std::vector<double> out;
	if (v.get_type() == Variant::PACKED_FLOAT64_ARRAY) {
		PackedFloat64Array a = v;
		out.resize(a.size());
		for (int64_t i = 0; i < a.size(); i++) out[i] = a[i];
	} else if (v.get_type() == Variant::PACKED_FLOAT32_ARRAY) {
		PackedFloat32Array a = v;
		out.resize(a.size());
		for (int64_t i = 0; i < a.size(); i++) out[i] = a[i];
	} else if (v.get_type() == Variant::ARRAY) {
		Array a = v;
		out.resize(a.size());
		for (int64_t i = 0; i < a.size(); i++) out[i] = (double)a[i];
	}
	return out;
}

static std::vector<int32_t> to_ints(const Variant &v) {
	std::vector<int32_t> out;
	if (v.get_type() == Variant::PACKED_INT32_ARRAY) {
		PackedInt32Array a = v;
		out.resize(a.size());
		for (int64_t i = 0; i < a.size(); i++) out[i] = a[i];
	} else if (v.get_type() == Variant::PACKED_INT64_ARRAY) {
		PackedInt64Array a = v;
		out.resize(a.size());
		for (int64_t i = 0; i < a.size(); i++) out[i] = (int32_t)a[i];
	} else if (v.get_type() == Variant::ARRAY) {
		Array a = v;
		out.resize(a.size());
		for (int64_t i = 0; i < a.size(); i++) out[i] = (int32_t)(int64_t)a[i];
	}
	return out;
}

String BpSoundNative::load(const Dictionary &p, double sample_rate, int64_t seed, int64_t jitter_seed) {
	bpsound::ProgramDesc d;
	d.regs = to_doubles(p.get("regs", Variant()));
	d.np = (int)(int64_t)p.get("np", 0);
	d.sr_reg = (int)(int64_t)p.get("sr_reg", -1);
	d.code = to_ints(p.get("code", Variant()));
	d.meter_code = to_ints(p.get("meter_code", Variant()));
	Array objs = p.get("objects", Array());
	for (int64_t i = 0; i < objs.size(); i++) d.objects.push_back(to_doubles(objs[i]));
	PackedStringArray ext = p.get("ext", PackedStringArray());
	for (int64_t i = 0; i < ext.size(); i++) d.ext.push_back(ext[i].utf8().get_data());
	std::vector<int32_t> eo = to_ints(p.get("ext_obj", Variant()));
	d.ext_obj.assign(eo.begin(), eo.end());
	std::vector<int32_t> out = to_ints(p.get("out", Variant()));
	std::vector<int32_t> air = to_ints(p.get("air", Variant()));
	if (out.size() == 2) {
		d.out_l = out[0];
		d.out_r = out[1];
	}
	if (air.size() == 3) {
		d.air_t = air[0];
		d.air_rh = air[1];
		d.air_p = air[2];
	}
	d.nm = (int)(int64_t)p.get("nm", 1);
	d.nt = (int)(int64_t)p.get("nt", 1);
	d.full_scale = (double)p.get("full_scale", 100.0);
	if (d.np < 0 || d.np > (int)d.regs.size()) return "bad parameter count";
	auto np = std::make_unique<bpsound::Program>(d, sample_rate, (uint32_t)seed, (uint32_t)jitter_seed);
	if (!np->error.empty()) return String(np->error.c_str());
	std::lock_guard<std::recursive_mutex> lock(mutex);
	if (prog && sample_rate == sr) {
		// the new program fades in over the old one (no click when the graph changes), as the worklet does
		old = std::move(prog);
		fade = 0;
	} else {
		old.reset();
		fade = 1;
	}
	sr = sample_rate;
	prog = std::move(np);
	viz_read = 0;
	error = "";
	return "";
}

void BpSoundNative::stop() {
	std::lock_guard<std::recursive_mutex> lock(mutex);
	prog.reset();
	old.reset();
	pos = BLOCK;
}

bool BpSoundNative::is_loaded() {
	std::lock_guard<std::recursive_mutex> lock(mutex);
	return (bool)prog;
}

String BpSoundNative::get_error() { return error; }
double BpSoundNative::get_sample_rate() { return sr; }

void BpSoundNative::set_value(int index, double value) {
	std::lock_guard<std::recursive_mutex> lock(mutex);
	if (prog && index >= 0 && index < prog->np) prog->reg[index] = value;
}

double BpSoundNative::get_value(int index) {
	std::lock_guard<std::recursive_mutex> lock(mutex);
	if (prog && index >= 0 && index < prog->np) return prog->reg[index];
	return 0;
}

void BpSoundNative::trigger(int index) {
	std::lock_guard<std::recursive_mutex> lock(mutex);
	if (prog && index >= 0 && index < (int)prog->T.size()) prog->T[index] = 1;
}

bool BpSoundNative::impacts(const String &channel, const PackedFloat32Array &data, double span) {
	std::lock_guard<std::recursive_mutex> lock(mutex);
	if (!prog) return false;
	bpsound::External *e = prog->external(channel.utf8().get_data());
	if (!e) return false;
	e->push(data.ptr(), (int)data.size(), span > 0 ? span : 1.0 / 60);
	return true;
}

void BpSoundNative::next_block() {
	auto t0 = std::chrono::steady_clock::now();
	if (!prog) {
		for (int i = 0; i < BLOCK; i++) bl[i] = br[i] = 0;
	} else {
		prog->process(bl, br, BLOCK);
		if (old) {
			old->process(tl, tr, BLOCK);
			for (int i = 0; i < BLOCK; i++) {
				fade = std::min(1.0, fade + 1.0 / 2048);
				double a = std::sin((fade * bpsound::PI) / 2);
				double b = std::cos((fade * bpsound::PI) / 2);
				bl[i] = (float)(bl[i] * a + tl[i] * b);
				br[i] = (float)(br[i] * a + tr[i] * b);
			}
			if (fade >= 1) old.reset();
		}
	}
	for (int i = 0; i < BLOCK; i++) {
		int k = (int)(hw % HIST);
		hl[k] = bl[i];
		hr[k] = br[i];
		hw++;
	}
	samples += BLOCK;
	busy += std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
	pos = 0;
}

PackedFloat32Array BpSoundNative::render(int frames) {
	std::lock_guard<std::recursive_mutex> lock(mutex);
	PackedFloat32Array out;
	if (frames <= 0) return out;
	out.resize((int64_t)frames * 2);
	float *w = out.ptrw();
	for (int i = 0; i < frames; i++) {
		if (pos >= BLOCK) next_block();
		w[i * 2] = bl[pos];
		w[i * 2 + 1] = br[pos];
		pos++;
	}
	return out;
}

void BpSoundNative::mix(AudioFrame *buffer, int frames) {
	std::lock_guard<std::recursive_mutex> lock(mutex);
	for (int i = 0; i < frames; i++) {
		if (pos >= BLOCK) next_block();
		buffer[i].left = (float)(bl[pos] * monitor);
		buffer[i].right = (float)(br[pos] * monitor);
		pos++;
	}
}

PackedFloat64Array BpSoundNative::meters() {
	std::lock_guard<std::recursive_mutex> lock(mutex);
	PackedFloat64Array out;
	if (!prog) return out;
	out.resize(prog->M.size());
	for (size_t i = 0; i < prog->M.size(); i++) out[i] = prog->M[i];
	return out;
}

PackedFloat64Array BpSoundNative::levels() {
	std::lock_guard<std::recursive_mutex> lock(mutex);
	PackedFloat64Array out;
	out.resize(4);
	if (!prog) {
		out[0] = out[1] = NAN;
		out[2] = NAN;
		out[3] = 0;
		return out;
	}
	bpsound::Meter &m = prog->meter;
	out[0] = bpsound::Meter::db(m.a);
	out[1] = bpsound::Meter::db(m.z);
	out[2] = m.peak;
	double secs = (double)(samples - (int64_t)busy_from) / sr;
	out[3] = secs > 0 ? busy / secs : 0;
	busy = 0;
	busy_from = (double)samples;
	m.peak = 0;
	return out;
}

PackedFloat64Array BpSoundNative::meter_raw() {
	std::lock_guard<std::recursive_mutex> lock(mutex);
	PackedFloat64Array out;
	if (!prog) return out;
	out.push_back(prog->meter.z);
	out.push_back(prog->meter.a);
	out.push_back(prog->meter.peak);
	return out;
}

PackedFloat64Array BpSoundNative::last_block() {
	std::lock_guard<std::recursive_mutex> lock(mutex);
	PackedFloat64Array out;
	if (!prog) return out;
	for (size_t i = 0; i < prog->last_l.size(); i++) {
		out.push_back(prog->last_l[i]);
		out.push_back(prog->last_r[i]);
	}
	return out;
}

PackedFloat64Array BpSoundNative::debug_regs(int sample) {
	std::lock_guard<std::recursive_mutex> lock(mutex);
	PackedFloat64Array out;
	if (!prog) return out;
	if (sample >= 0) {
		prog->debug_i = sample;
		return out;
	}
	for (double v : prog->debug_regs) out.push_back(v);
	return out;
}

PackedFloat32Array BpSoundNative::take_viz() {
	std::lock_guard<std::recursive_mutex> lock(mutex);
	PackedFloat32Array out;
	if (!prog) return out;
	bpsound::Viz &v = prog->viz;
	int64_t from = std::max(viz_read, v.w - (int64_t)v.n);
	int64_t cnt = v.w - from;
	out.resize(cnt * 4);
	for (int64_t k = 0; k < cnt; k++) {
		int64_t o = ((from + k) % v.n) * 4;
		for (int j = 0; j < 4; j++) out[k * 4 + j] = v.buf[o + j];
	}
	viz_read = v.w;
	double dt = (double)(samples - last_take) / sr;
	last_take = samples;
	// keep the map at a few hundred events per second (as the worklet does)
	if (dt > 0) v.every = std::max(1, (int)std::lround((double)cnt / (dt * 400)));
	return out;
}

static void fft(std::vector<double> &re, std::vector<double> &im) {
	int n = (int)re.size();
	for (int i = 1, j = 0; i < n; i++) {
		int bit = n >> 1;
		for (; j & bit; bit >>= 1) j ^= bit;
		j ^= bit;
		if (i < j) {
			std::swap(re[i], re[j]);
			std::swap(im[i], im[j]);
		}
	}
	for (int len = 2; len <= n; len <<= 1) {
		double ang = (-2 * bpsound::PI) / len;
		double wr = std::cos(ang), wi = std::sin(ang);
		for (int i = 0; i < n; i += len) {
			double cr = 1, ci = 0;
			for (int j = 0; j < len / 2; j++) {
				int a = i + j, b = a + len / 2;
				double xr = re[b] * cr - im[b] * ci;
				double xi = re[b] * ci + im[b] * cr;
				re[b] = re[a] - xr;
				im[b] = im[a] - xi;
				re[a] += xr;
				im[a] += xi;
				double t = cr * wr - ci * wi;
				ci = cr * wi + ci * wr;
				cr = t;
			}
		}
	}
}

PackedFloat64Array BpSoundNative::bands() {
	// third-octave levels (25 Hz … 16 kHz), dB re full scale, of the last 8192 samples: Hann window, the mean square
	// of L and R (the spectrum of the editor's stage.ts / audio.ts)
	std::vector<float> l(HIST), r(HIST);
	double rate;
	{
		std::lock_guard<std::recursive_mutex> lock(mutex);
		for (int i = 0; i < HIST; i++) {
			int64_t k = (hw + i) % HIST;
			l[i] = hl[k];
			r[i] = hr[k];
		}
		rate = sr;
	}
	const int N = HIST;
	const int NB = 29;
	std::vector<double> win(N), re(N), im(N);
	double sw = 0;
	for (int i = 0; i < N; i++) {
		win[i] = 0.5 - 0.5 * std::cos((2 * bpsound::PI * i) / N);
		sw += win[i] * win[i];
	}
	PackedFloat64Array out;
	out.resize(NB);
	std::vector<double> acc(NB, 0.0);
	for (int ch = 0; ch < 2; ch++) {
		const std::vector<float> &x = ch == 0 ? l : r;
		for (int i = 0; i < N; i++) {
			re[i] = x[i] * win[i];
			im[i] = 0;
		}
		fft(re, im);
		for (int b = 0; b < NB; b++) {
			double fcen = 1000 * std::pow(2.0, (b - 16) / 3.0);
			double lo = (fcen / std::pow(2.0, 1.0 / 6) / rate) * N;
			double hi = (fcen * std::pow(2.0, 1.0 / 6) / rate) * N;
			double s = 0;
			for (int k = std::max(1, (int)std::lround(lo)); k < std::min(N / 2, (int)std::lround(hi)); k++) s += re[k] * re[k] + im[k] * im[k];
			acc[b] += (2 * s) / (N * sw) / 2;
		}
	}
	for (int b = 0; b < NB; b++) out[b] = 10 * std::log10(std::max(acc[b], 1e-20));
	return out;
}

void BpSoundNative::set_monitor_db(double db) {
	std::lock_guard<std::recursive_mutex> lock(mutex);
	monitor = std::pow(10.0, db / 20);
}

double BpSoundNative::get_monitor_db() { return 20 * std::log10(std::max(monitor, 1e-9)); }

PackedInt32Array BpSoundNative::stats() {
	std::lock_guard<std::recursive_mutex> lock(mutex);
	PackedInt32Array out;
	out.resize(3);
	out[0] = prog ? (int)prog->objs.size() : 0;
	out[1] = prog ? (int)prog->reg.size() : 0;
	out[2] = prog ? (int)prog->T.size() : 0;
	return out;
}

double BpSoundNative::air_alpha(double f, double tc, double rh, double kpa) { return bpsound::air_alpha(f, tc, rh, kpa); }
double BpSoundNative::sound_speed(double tc) { return bpsound::sound_speed(tc); }
double BpSoundNative::rain_vt(double dmm) { return bpsound::rain_vt(dmm); }
double BpSoundNative::js_pow(double x, double y) { return js::pow(x, y); }

double BpSoundNative::js_exp(double x) { return js::exp(x); }
double BpSoundNative::js_log(double x) { return js::log(x); }
double BpSoundNative::js_sin(double x) { return js::sin(x); }
double BpSoundNative::js_cos(double x) { return js::cos(x); }
double BpSoundNative::js_cbrt(double x) { return js::cbrt(x); }

void BpSoundNative::_bind_methods() {
	ClassDB::bind_method(D_METHOD("load", "program", "sample_rate", "seed", "jitter_seed"), &BpSoundNative::load);
	ClassDB::bind_method(D_METHOD("stop"), &BpSoundNative::stop);
	ClassDB::bind_method(D_METHOD("is_loaded"), &BpSoundNative::is_loaded);
	ClassDB::bind_method(D_METHOD("get_sample_rate"), &BpSoundNative::get_sample_rate);
	ClassDB::bind_method(D_METHOD("set_value", "index", "value"), &BpSoundNative::set_value);
	ClassDB::bind_method(D_METHOD("get_value", "index"), &BpSoundNative::get_value);
	ClassDB::bind_method(D_METHOD("trigger", "index"), &BpSoundNative::trigger);
	ClassDB::bind_method(D_METHOD("impacts", "channel", "data", "span"), &BpSoundNative::impacts);
	ClassDB::bind_method(D_METHOD("render", "frames"), &BpSoundNative::render);
	ClassDB::bind_method(D_METHOD("meters"), &BpSoundNative::meters);
	ClassDB::bind_method(D_METHOD("levels"), &BpSoundNative::levels);
	ClassDB::bind_method(D_METHOD("meter_raw"), &BpSoundNative::meter_raw);
	ClassDB::bind_method(D_METHOD("last_block"), &BpSoundNative::last_block);
	ClassDB::bind_method(D_METHOD("debug_regs", "sample"), &BpSoundNative::debug_regs);
	ClassDB::bind_method(D_METHOD("take_viz"), &BpSoundNative::take_viz);
	ClassDB::bind_method(D_METHOD("bands"), &BpSoundNative::bands);
	ClassDB::bind_method(D_METHOD("set_monitor_db", "db"), &BpSoundNative::set_monitor_db);
	ClassDB::bind_method(D_METHOD("get_monitor_db"), &BpSoundNative::get_monitor_db);
	ClassDB::bind_method(D_METHOD("stats"), &BpSoundNative::stats);
	ClassDB::bind_static_method("BpSoundNative", D_METHOD("air_alpha", "f", "tc", "rh", "kpa"), &BpSoundNative::air_alpha);
	ClassDB::bind_static_method("BpSoundNative", D_METHOD("sound_speed", "tc"), &BpSoundNative::sound_speed);
	ClassDB::bind_static_method("BpSoundNative", D_METHOD("rain_vt", "dmm"), &BpSoundNative::rain_vt);
	ClassDB::bind_static_method("BpSoundNative", D_METHOD("js_pow", "x", "y"), &BpSoundNative::js_pow);
	ClassDB::bind_static_method("BpSoundNative", D_METHOD("js_exp", "x"), &BpSoundNative::js_exp);
	ClassDB::bind_static_method("BpSoundNative", D_METHOD("js_log", "x"), &BpSoundNative::js_log);
	ClassDB::bind_static_method("BpSoundNative", D_METHOD("js_sin", "x"), &BpSoundNative::js_sin);
	ClassDB::bind_static_method("BpSoundNative", D_METHOD("js_cos", "x"), &BpSoundNative::js_cos);
	ClassDB::bind_static_method("BpSoundNative", D_METHOD("js_cbrt", "x"), &BpSoundNative::js_cbrt);
}

/* ------------------------------------------------------------------ AudioStream */
void BpSoundPlayback::_start(double p_from_pos) {
	active = true;
	position = 0;
}
void BpSoundPlayback::_stop() { active = false; }
bool BpSoundPlayback::_is_playing() const { return active; }
double BpSoundPlayback::_get_playback_position() const { return position; }
void BpSoundPlayback::_seek(double p_position) {}

int32_t BpSoundPlayback::_mix(AudioFrame *p_buffer, float p_rate_scale, int32_t p_frames) {
	if (!active || engine.is_null()) {
		for (int i = 0; i < p_frames; i++) p_buffer[i].left = p_buffer[i].right = 0;
		return p_frames;
	}
	engine->mix(p_buffer, p_frames);
	position += p_frames / std::max(1.0, engine->get_sample_rate());
	return p_frames;
}

void BpSoundStream::set_engine(const Ref<BpSoundNative> &p_engine) { engine = p_engine; }
Ref<BpSoundNative> BpSoundStream::get_engine() const { return engine; }

Ref<AudioStreamPlayback> BpSoundStream::_instantiate_playback() const {
	Ref<BpSoundPlayback> p;
	p.instantiate();
	p->engine = engine;
	return p;
}
String BpSoundStream::_get_stream_name() const { return "Terra sound graph"; }
double BpSoundStream::_get_length() const { return 0; }
bool BpSoundStream::_is_monophonic() const { return true; }

void BpSoundStream::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_engine", "engine"), &BpSoundStream::set_engine);
	ClassDB::bind_method(D_METHOD("get_engine"), &BpSoundStream::get_engine);
	ADD_PROPERTY(PropertyInfo(Variant::OBJECT, "engine", PROPERTY_HINT_RESOURCE_TYPE, "BpSoundNative", PROPERTY_USAGE_NONE), "set_engine", "get_engine");
}
