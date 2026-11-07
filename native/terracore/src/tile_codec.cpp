#include "tile_codec.h"

#include <cmath>
#include <cstring>

namespace terra {

static inline int32_t quantize(float h, double quantum) {
	double q = std::round((double)h / quantum);
	if (q > QMAX) {
		q = QMAX;
	} else if (q < -QMAX) {
		q = -QMAX;
	}
	return (int32_t)q;
}

std::vector<uint8_t> encode_heights(const float *h, int n, double quantum) {
	const size_t count = (size_t)n * (size_t)n;
	std::vector<int32_t> q(count);
	bool has_void = false;
	for (size_t i = 0; i < count; i++) {
		if (std::isnan(h[i])) {
			has_void = true;
			q[i] = 0;
		} else {
			q[i] = quantize(h[i], quantum);
		}
	}
	const size_t mask_bytes = has_void ? (count + 7) / 8 : 0;
	std::vector<uint8_t> out(1 + mask_bytes + count * 4, 0);
	out[0] = has_void ? 1 : 0;
	if (has_void) {
		for (size_t i = 0; i < count; i++) {
			if (std::isnan(h[i])) {
				out[1 + (i >> 3)] |= (uint8_t)(1u << (i & 7));
			}
		}
	}
	uint8_t *planes = out.data() + 1 + mask_bytes;
	for (int y = 0; y < n; y++) {
		for (int x = 0; x < n; x++) {
			const size_t i = (size_t)y * n + x;
			const int64_t left = x > 0 ? q[i - 1] : 0;
			const int64_t up = y > 0 ? q[i - n] : 0;
			const int64_t ul = (x > 0 && y > 0) ? q[i - n - 1] : 0;
			const uint32_t r = (uint32_t)(int32_t)((int64_t)q[i] - (left + up - ul));
			planes[i] = (uint8_t)(r & 0xFF);
			planes[count + i] = (uint8_t)((r >> 8) & 0xFF);
			planes[2 * count + i] = (uint8_t)((r >> 16) & 0xFF);
			planes[3 * count + i] = (uint8_t)((r >> 24) & 0xFF);
		}
	}
	return out;
}

bool decode_heights(const uint8_t *data, size_t size, int n, double quantum, float *out) {
	const size_t count = (size_t)n * (size_t)n;
	if (size < 1) {
		return false;
	}
	const bool has_void = (data[0] & 1) != 0;
	const size_t mask_bytes = has_void ? (count + 7) / 8 : 0;
	if (size != 1 + mask_bytes + count * 4) {
		return false;
	}
	const uint8_t *mask = data + 1;
	const uint8_t *planes = data + 1 + mask_bytes;
	std::vector<int32_t> q(count);
	for (int y = 0; y < n; y++) {
		for (int x = 0; x < n; x++) {
			const size_t i = (size_t)y * n + x;
			const uint32_t r = (uint32_t)planes[i] | ((uint32_t)planes[count + i] << 8) |
					((uint32_t)planes[2 * count + i] << 16) | ((uint32_t)planes[3 * count + i] << 24);
			const int64_t left = x > 0 ? q[i - 1] : 0;
			const int64_t up = y > 0 ? q[i - n] : 0;
			const int64_t ul = (x > 0 && y > 0) ? q[i - n - 1] : 0;
			q[i] = (int32_t)((int64_t)(int32_t)r + left + up - ul);
		}
	}
	for (size_t i = 0; i < count; i++) {
		if (has_void && (mask[i >> 3] & (1u << (i & 7)))) {
			out[i] = NAN;
		} else {
			out[i] = (float)((double)q[i] * quantum);
		}
	}
	return true;
}

template <typename T>
static void downsample_t(const T *const children[4], int n, T *out, T empty) {
	const int half = (n - 1) / 2;
	for (int py = 0; py < n; py++) {
		// ребёнок по z и отсчёт в нём; на общем крае (py == half) — сначала нижний, потом верхний
		for (int px = 0; px < n; px++) {
			T v = empty;
			bool found = false;
			for (int cj = 0; cj < 2 && !found; cj++) {
				const int ly = py - cj * half;
				if (ly < 0 || ly > half) {
					continue;
				}
				for (int ci = 0; ci < 2 && !found; ci++) {
					const int lx = px - ci * half;
					if (lx < 0 || lx > half) {
						continue;
					}
					const T *c = children[cj * 2 + ci];
					if (c == nullptr) {
						continue;
					}
					v = c[(size_t)(ly * 2) * n + (size_t)(lx * 2)];
					found = true;
				}
			}
			out[(size_t)py * n + px] = v;
		}
	}
}

void downsample_heights(const float *const children[4], int n, float *out) {
	downsample_t<float>(children, n, out, NAN);
}

void downsample_u32(const uint32_t *const children[4], int n, uint32_t *out) {
	downsample_t<uint32_t>(children, n, out, 0u);
}

void downsample_u32_empty(const uint32_t *const children[4], int n, uint32_t *out, uint32_t empty) {
	downsample_t<uint32_t>(children, n, out, empty);
}

bool min_max(const float *h, size_t count, float &mn, float &mx) {
	bool any = false;
	mn = INFINITY;
	mx = -INFINITY;
	for (size_t i = 0; i < count; i++) {
		const float v = h[i];
		if (std::isnan(v)) {
			continue;
		}
		any = true;
		mn = v < mn ? v : mn;
		mx = v > mx ? v : mx;
	}
	if (!any) {
		mn = mx = 0.0f;
	}
	return any;
}

} // namespace terra
