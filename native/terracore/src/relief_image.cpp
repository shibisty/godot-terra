#include "relief_image.h"

#include <algorithm>
#include <cmath>

namespace terra {

namespace {
struct C3 {
	float r, g, b;
};

C3 lerp3(C3 a, C3 b, float t) {
	return { a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t };
}

C3 hypso(float t) {
	static const C3 k[6] = { { 0.33f, 0.52f, 0.30f }, { 0.50f, 0.63f, 0.34f }, { 0.74f, 0.70f, 0.46f },
		{ 0.62f, 0.50f, 0.38f }, { 0.55f, 0.52f, 0.50f }, { 0.96f, 0.96f, 0.97f } };
	static const float at[6] = { 0.0f, 0.2f, 0.45f, 0.7f, 0.86f, 1.0f };
	t = std::max(0.0f, std::min(1.0f, t));
	for (int i = 1; i < 6; i++) {
		if (t <= at[i]) {
			return lerp3(k[i - 1], k[i], (t - at[i - 1]) / (at[i] - at[i - 1]));
		}
	}
	return k[5];
}
} // namespace

void relief_image(const float *h, int n, const ReliefParams &p, const int32_t *info, const float *zone_rgb, int nzones,
		const int32_t *control, const float *surf_rgb, int nsurf, const float *sediment, uint8_t *out,
		const int32_t *rules) {
	const float az = p.sun_az * 3.14159265f / 180.0f, el = p.sun_el * 3.14159265f / 180.0f;
	// свет: азимут от севера (−z) по часовой, x — восток
	const float lx = std::sin(az) * std::cos(el), lz = -std::cos(az) * std::cos(el), ly = std::sin(el);
	const float span = std::max(1e-3f, p.hmax - p.hmin);
	auto at = [&](int i, int j) -> float {
		i = std::max(0, std::min(n - 1, i));
		j = std::max(0, std::min(n - 1, j));
		return h[(size_t)j * n + i];
	};
	for (int j = 0; j < n; j++) {
		for (int i = 0; i < n; i++) {
			const size_t k = (size_t)j * n + i;
			uint8_t *o = out + k * 4;
			const float v = h[k];
			if (std::isnan(v)) {
				o[0] = o[1] = o[2] = o[3] = 0;
				continue;
			}
			float hl = at(i - 1, j), hr = at(i + 1, j), hu = at(i, j - 1), hd = at(i, j + 1);
			if (std::isnan(hl)) hl = v;
			if (std::isnan(hr)) hr = v;
			if (std::isnan(hu)) hu = v;
			if (std::isnan(hd)) hd = v;
			const float dx = (hr - hl) / (float)(2.0 * p.spacing) * p.exag, dz = (hd - hu) / (float)(2.0 * p.spacing) * p.exag;
			const float nl = 1.0f / std::sqrt(dx * dx + dz * dz + 1.0f);
			const float dot = (-dx * lx - dz * lz + ly) * nl;
			// ровное — 1, к свету — светлее, от света — темнее (мягко: цвет гипсометрии остаётся читаемым)
			const float shade = std::max(0.3f, std::min(1.2f, 0.45f + 0.55f * dot / std::max(0.2f, ly)));
			C3 c;
			const bool under = v < p.water;
			if (under) {
				const float d = std::min(1.0f, (p.water - v) / std::max(1.0f, span * 0.25f));
				c = lerp3({ 0.25f, 0.50f, 0.70f }, { 0.05f, 0.14f, 0.32f }, d);
			} else {
				c = hypso((v - std::max(p.hmin, p.water > -1e8f ? p.water : p.hmin)) / span);
			}
			if (p.mode == 1) {
				c = { 0.8f, 0.8f, 0.8f };
			} else if (p.mode == 2 && info && zone_rgb && !under) {
				const int z = info[k] & 255;
				if (z < nzones) {
					c = { zone_rgb[z * 3], zone_rgb[z * 3 + 1], zone_rgb[z * 3 + 2] };
				}
			} else if (p.mode == 3 && (control || rules) && surf_rgb && !under) {
				uint32_t w = control ? (uint32_t)control[k] : 63u | (63u << 6);
				if ((w & 63u) == 63u && rules) {
					w = (uint32_t)rules[k];
				}
				const int b = (int)(w & 63u), ov = (int)((w >> 6) & 63u);
				const float t = (float)((w >> 12) & 255u) / 255.0f;
				if (b < nsurf) {
					C3 cb = { surf_rgb[b * 3], surf_rgb[b * 3 + 1], surf_rgb[b * 3 + 2] };
					if (ov < nsurf && t > 0) {
						cb = lerp3(cb, { surf_rgb[ov * 3], surf_rgb[ov * 3 + 1], surf_rgb[ov * 3 + 2] }, t);
					}
					c = cb;
				}
			} else if (p.mode == 4 && sediment) {
				const float s = std::max(-1.0f, std::min(1.0f, sediment[k] / std::max(1e-4f, p.sed_range)));
				c = s >= 0 ? lerp3({ 0.85f, 0.85f, 0.85f }, { 0.15f, 0.35f, 0.95f }, s)
						   : lerp3({ 0.85f, 0.85f, 0.85f }, { 0.90f, 0.25f, 0.15f }, -s);
			}
			float m = under ? 0.75f + 0.25f * shade : shade;
			if (p.contour > 0) {
				const float q = std::floor(v / p.contour);
				if (std::floor(hr / p.contour) != q || std::floor(hd / p.contour) != q) {
					const bool major = std::fmod(std::fabs(std::max(q, std::floor(hr / p.contour))), 5.0f) < 0.5f;
					m *= major ? 0.55f : 0.78f;
				}
			}
			o[0] = (uint8_t)std::min(255.0f, c.r * m * 255.0f + 0.5f);
			o[1] = (uint8_t)std::min(255.0f, c.g * m * 255.0f + 0.5f);
			o[2] = (uint8_t)std::min(255.0f, c.b * m * 255.0f + 0.5f);
			o[3] = 255;
		}
	}
}

} // namespace terra
