#include "terrain_gen.h"

#include "../thirdparty/FastNoiseLite.h"

namespace terra {

using fastnoiselite::FastNoiseLite;

struct TerrainGen::Impl {
	FastNoiseLite cont, ridge, hills, detail;
};

static void setup(FastNoiseLite &n, int seed, double freq, FastNoiseLite::FractalType ft, int octaves) {
	n.SetNoiseType(FastNoiseLite::NoiseType_OpenSimplex2);
	n.SetSeed(seed);
	n.SetFrequency((float)freq);
	n.SetFractalType(ft);
	n.SetFractalOctaves(octaves);
	n.SetFractalLacunarity(2.0f);
	n.SetFractalGain(0.5f);
}

TerrainGen::TerrainGen(const GenParams &prm) : impl(new Impl), p(prm) {
	setup(impl->cont, p.seed, p.continent_freq, FastNoiseLite::FractalType_FBm, 5);
	setup(impl->ridge, p.seed + 1, p.mountain_freq, FastNoiseLite::FractalType_Ridged, 7);
	setup(impl->hills, p.seed + 2, p.hills_freq, FastNoiseLite::FractalType_FBm, 5);
	setup(impl->detail, p.seed + 3, p.detail_freq, FastNoiseLite::FractalType_FBm, 3);
	if (p.spec_amp != 0.0) {
		spec = spectral_cached(p.spec);
	}
}

TerrainGen::~TerrainGen() {
	delete impl;
}

double smoothstep(double a, double b, double x) {
	double t = (x - a) / (b - a);
	t = t < 0.0 ? 0.0 : (t > 1.0 ? 1.0 : t);
	return t * t * (3.0 - 2.0 * t);
}

double TerrainGen::height(double x, double z) const {
	const double c = impl->cont.GetNoise(x, z);
	const double mask = smoothstep(0.05, 0.45, c);
	const double r = (impl->ridge.GetNoise(x, z) + 1.0) * 0.5;
	const double hl = impl->hills.GetNoise(x, z);
	const double d = impl->detail.GetNoise(x, z);
	if (spec) {
		// спектр — крупное (хребты), шум холмов — средние детали мельче границы: гуще на гребнях, тише в долинах
		const double env = 1.0 + (mask - 1.0) * p.spec_mask;
		const double s = spec->sample(x, z);
		return p.base + c * p.continent_amp + mask * r * r * p.mountain_amp + env * s * p.spec_amp +
				hl * p.hills_amp * (0.3 + 0.7 * s) * (0.4 + 0.6 * env) + d * p.detail_amp;
	}
	return p.base + c * p.continent_amp + mask * r * r * p.mountain_amp +
			hl * p.hills_amp * (0.35 + 0.65 * (1.0 - mask)) + d * p.detail_amp;
}

void TerrainGen::tile(int64_t gx0, int64_t gz0, int n, double spacing, float *out) const {
	for (int j = 0; j < n; j++) {
		const double z = (double)(gz0 + j) * spacing;
		for (int i = 0; i < n; i++) {
			const double x = (double)(gx0 + i) * spacing;
			out[(size_t)j * n + i] = (float)height(x, z);
		}
	}
}

} // namespace terra
