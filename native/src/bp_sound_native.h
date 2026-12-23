// Звуковые графы Terra на C++ (GDExtension): исполнитель программы, которую собирает BpSound (GDScript), и поток
// AudioStream для AudioStreamPlayer. Среда выполнения - порт dsp.ts blueprintsjs (src/sound/bp_sound_dsp.*),
// программа - объекты среды и покомандный список на сэмпл (src/sound/bp_sound_vm.*).
#pragma once

#include "sound/bp_sound_vm.h"

#include <godot_cpp/classes/audio_stream.hpp>
#include <godot_cpp/classes/audio_stream_playback.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>

#include <memory>
#include <mutex>

namespace godot {

class BpSoundNative : public RefCounted {
	GDCLASS(BpSoundNative, RefCounted)

	static constexpr int BLOCK = 128;
	static constexpr int HIST = 8192;

	std::recursive_mutex mutex;
	std::unique_ptr<bpsound::Program> prog, old;
	double fade = 1;
	float bl[BLOCK], br[BLOCK], tl[BLOCK], tr[BLOCK];
	int pos = BLOCK;
	double sr = 48000;
	std::vector<float> hl, hr;
	int64_t hw = 0;
	int64_t samples = 0, last_take = 0;
	double busy = 0, busy_from = 0;
	int64_t viz_read = 0;
	double monitor = 1;
	String error;

	void next_block();

protected:
	static void _bind_methods();

public:
	BpSoundNative();
	String load(const Dictionary &program, double sample_rate, int64_t seed, int64_t jitter_seed);
	void stop();
	bool is_loaded();
	String get_error();
	double get_sample_rate();
	void set_value(int index, double value);
	double get_value(int index);
	void trigger(int index);
	bool impacts(const String &channel, const PackedFloat32Array &data, double span);
	PackedFloat32Array render(int frames);
	void mix(AudioFrame *buffer, int frames);
	PackedFloat64Array meters();
	PackedFloat64Array levels();
	PackedFloat64Array meter_raw();
	PackedFloat64Array last_block();
	PackedFloat64Array debug_regs(int sample);
	PackedFloat32Array take_viz();
	PackedFloat64Array bands();
	void set_monitor_db(double db);
	double get_monitor_db();
	PackedInt32Array stats();

	static double air_alpha(double f, double tc, double rh, double kpa);
	static double sound_speed(double tc);
	static double rain_vt(double dmm);
	static double js_pow(double x, double y);
	static double js_exp(double x);
	static double js_log(double x);
	static double js_sin(double x);
	static double js_cos(double x);
	static double js_cbrt(double x);
};

class BpSoundPlayback : public AudioStreamPlayback {
	GDCLASS(BpSoundPlayback, AudioStreamPlayback)

protected:
	static void _bind_methods() {}

public:
	Ref<BpSoundNative> engine;
	bool active = false;
	double position = 0;
	void _start(double p_from_pos) override;
	void _stop() override;
	bool _is_playing() const override;
	double _get_playback_position() const override;
	void _seek(double p_position) override;
	int32_t _mix(AudioFrame *p_buffer, float p_rate_scale, int32_t p_frames) override;
};

class BpSoundStream : public AudioStream {
	GDCLASS(BpSoundStream, AudioStream)

	Ref<BpSoundNative> engine;

protected:
	static void _bind_methods();

public:
	void set_engine(const Ref<BpSoundNative> &p_engine);
	Ref<BpSoundNative> get_engine() const;
	Ref<AudioStreamPlayback> _instantiate_playback() const override;
	String _get_stream_name() const override;
	double _get_length() const override;
	bool _is_monophonic() const override;
};

} // namespace godot
