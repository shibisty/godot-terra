#define _USE_MATH_DEFINES
#include "fields.h"

#include <algorithm>
#include <cmath>
#include <limits>
#include <numeric>
#include <queue>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif
#ifndef M_SQRT2
#define M_SQRT2 1.41421356237309504880
#endif

namespace terra {

static const int DX8[8] = { 1, 1, 0, -1, -1, -1, 0, 1 };
static const int DZ8[8] = { 0, 1, 1, 1, 0, -1, -1, -1 };

// точное 1D-преобразование расстояний (Felzenszwalb & Huttenlocher 2012) — квадраты расстояний в отсчётах
static void edt1d(const std::vector<double> &f, int n, std::vector<double> &d, std::vector<int> &v, std::vector<double> &z) {
	int k = 0;
	v[0] = 0;
	z[0] = -1e300;
	z[1] = 1e300;
	for (int q = 1; q < n; q++) {
		double s;
		for (;;) {
			const int r = v[k];
			s = ((f[q] + double(q) * q) - (f[r] + double(r) * r)) / (2.0 * q - 2.0 * r);
			if (s <= z[k] && k > 0) {
				k--;
			} else {
				break;
			}
		}
		if (s <= z[k]) {   // k == 0 и парабола ниже — заменить
			v[0] = q;
			z[0] = -1e300;
			z[1] = 1e300;
			continue;
		}
		k++;
		v[k] = q;
		z[k] = s;
		z[k + 1] = 1e300;
	}
	k = 0;
	for (int q = 0; q < n; q++) {
		while (z[k + 1] < q) {
			k++;
		}
		const int r = v[k];
		d[q] = double(q - r) * (q - r) + f[r];
	}
}

void compute_fields(const float *h, int W, int H, const FieldParams &p, std::vector<std::vector<float>> &out,
		const float *floor) {
	const size_t N = (size_t)W * H;
	const float NaNf = std::numeric_limits<float>::quiet_NaN();
	out.assign(F_COUNT, std::vector<float>(N, NaNf));
	const double L = p.spacing;
	auto ok = [&](int i, int j) { return i >= 0 && j >= 0 && i < W && j < H && !std::isnan(h[(size_t)j * W + i]); };
	auto at = [&](int i, int j, float e) -> double {
		// значение соседа; нет — зеркало через центр (на краях и у пустот уклон по одной стороне)
		return ok(i, j) ? (double)h[(size_t)j * W + i] : (double)e;
	};
	// солнце: 5 положений в равноденствие (азимут −60..60° от юга, высота по широте)
	double sun[5][3];
	{
		const double lat = p.latitude * M_PI / 180.0;
		for (int k = 0; k < 5; k++) {
			const double hour = (k - 2) * 2.0 * M_PI / 24.0 * 2.0;   // −4 ч … +4 ч
			const double el = std::asin(std::max(0.05, std::cos(lat) * std::cos(hour)));
			const double az = std::atan2(std::sin(hour), std::cos(hour) * std::sin(lat));  // от юга
			// x — восток, y — вверх, z — юг
			sun[k][0] = std::cos(el) * std::sin(az);
			sun[k][1] = std::sin(el);
			sun[k][2] = std::cos(el) * std::cos(az);
		}
	}
	// ---- локальные поля ----
	for (int j = 0; j < H; j++) {
		for (int i = 0; i < W; i++) {
			const size_t c = (size_t)j * W + i;
			const float e0 = h[c];
			if (std::isnan(e0)) {
				continue;
			}
			// окно: a b c / d e f / g h i (b — север, j−1)
			auto v = [&](int di, int dj) -> double {
				const int ii = i + di, jj = j + dj;
				if (ok(ii, jj)) {
					return (double)h[(size_t)jj * W + ii];
				}
				// отражение: e − (противоположный − e)
				const int oi = i - di, oj = j - dj;
				return ok(oi, oj) ? 2.0 * e0 - (double)h[(size_t)oj * W + oi] : (double)e0;
			};
			const double a = v(-1, -1), b = v(0, -1), cc = v(1, -1);
			const double d = v(-1, 0), e = e0, f = v(1, 0);
			const double g = v(-1, 1), hh = v(0, 1), ii = v(1, 1);
			const double gx = ((cc + 2 * f + ii) - (a + 2 * d + g)) / (8 * L);   // dh/dx (восток)
			const double gz = ((g + 2 * hh + ii) - (a + 2 * b + cc)) / (8 * L);  // dh/dz (юг)
			const double grad = std::sqrt(gx * gx + gz * gz);
			out[F_SLOPE][c] = (float)(std::atan(grad) * 180.0 / M_PI);
			if (grad < 1e-9) {
				out[F_ASPECT][c] = -1.0f;
			} else {
				double asp = std::atan2(-gx, gz) * 180.0 / M_PI;   // направление вниз по склону от севера
				if (asp < 0) {
					asp += 360.0;
				}
				out[F_ASPECT][c] = (float)asp;
			}
			// Zevenbergen–Thorne (ось y — на север: H = (b − h)/2L)
			const double D = ((d + f) / 2 - e) / (L * L);
			const double E = ((b + hh) / 2 - e) / (L * L);
			const double F = (-a + cc + g - ii) / (4 * L * L);
			const double G = (-d + f) / (2 * L);
			const double Hh = (b - hh) / (2 * L);
			out[F_CURV][c] = (float)(2 * (D + E));
			const double gg = G * G + Hh * Hh;
			if (gg > 1e-12) {
				out[F_CURV_PROFILE][c] = (float)(-2 * (D * G * G + E * Hh * Hh + F * G * Hh) / gg);
				out[F_CURV_PLAN][c] = (float)(2 * (D * Hh * Hh + E * G * G - F * G * Hh) / gg);
			} else {
				out[F_CURV_PROFILE][c] = 0.0f;
				out[F_CURV_PLAN][c] = 0.0f;
			}
			// нормаль (x восток, y вверх, z юг)
			double nx = -gx, ny = 1.0, nz = -gz;
			const double nl = std::sqrt(nx * nx + ny * ny + nz * nz);
			nx /= nl;
			ny /= nl;
			nz /= nl;
			double ins = 0;
			for (int k = 0; k < 5; k++) {
				ins += std::max(0.0, nx * sun[k][0] + ny * sun[k][1] + nz * sun[k][2]);
			}
			ins /= 5.0;
			out[F_INSOLATION][c] = (float)ins;
			// температура: высота + солнце (ровное место при этой широте — нулевая поправка)
			double flat = 0;
			for (int k = 0; k < 5; k++) {
				flat += std::max(0.0, sun[k][1]);
			}
			flat /= 5.0;
			out[F_TEMPERATURE][c] = (float)(p.t0 - p.lapse * e + p.sun_temp * (ins - flat) / std::max(flat, 0.05));
		}
	}
	// ---- Priority-Flood (заполнение впадин) ----
	std::vector<float> fill(h, h + N);
	if (floor) {
		for (size_t c = 0; c < N; c++) {
			if (!std::isnan(floor[c]) && !std::isnan(fill[c]) && floor[c] > fill[c]) {
				fill[c] = floor[c];
			}
		}
	}
	std::vector<uint8_t> closed(N, 0);
	typedef std::pair<float, int64_t> PQ;
	std::priority_queue<PQ, std::vector<PQ>, std::greater<PQ>> open;
	std::vector<int64_t> pit;     // поднятые клетки (внутри впадин) — FIFO, без кучи (Barnes 2014, алг. 3)
	size_t pit_head = 0;
	for (int j = 0; j < H; j++) {
		for (int i = 0; i < W; i++) {
			const size_t c = (size_t)j * W + i;
			if (std::isnan(h[c])) {
				closed[c] = 1;
				continue;
			}
			bool edge = i == 0 || j == 0 || i == W - 1 || j == H - 1;
			for (int k = 0; k < 8 && !edge; k++) {
				if (!ok(i + DX8[k], j + DZ8[k])) {
					edge = true;
				}
			}
			// вода (ниже уровня моря) — тоже сток
			if (edge || h[c] <= p.water_level) {
				open.push(PQ(fill[c], (int64_t)c));
				closed[c] = 1;
			}
		}
	}
	for (;;) {
		int64_t c;
		if (pit_head < pit.size()) {
			c = pit[pit_head++];
		} else if (!open.empty()) {
			c = open.top().second;
			open.pop();
			if (pit_head > 65536) {   // очередь ям пуста — сжать
				pit.clear();
				pit_head = 0;
			}
		} else {
			break;
		}
		const int i = (int)(c % W), j = (int)(c / W);
		for (int k = 0; k < 8; k++) {
			const int ii = i + DX8[k], jj = j + DZ8[k];
			if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
				continue;
			}
			const size_t nn = (size_t)jj * W + ii;
			if (closed[nn]) {
				continue;
			}
			closed[nn] = 1;
			if (fill[nn] <= fill[c]) {
				const float lift = (float)(fill[c] + p.fill_eps);
				fill[nn] = std::nextafter(std::max(fill[nn], lift), std::numeric_limits<float>::infinity());
				pit.push_back((int64_t)nn);
			} else {
				open.push(PQ(fill[nn], (int64_t)nn));
			}
		}
	}
	for (size_t c = 0; c < N; c++) {
		if (!std::isnan(h[c])) {
			const double dep = (double)fill[c] - h[c];
			out[F_FILLED][c] = dep >= 0.01 ? fill[c] : NaNf;
			out[F_DEPRESSION][c] = (float)(dep < 0.01 ? 0.0 : dep);   // ε-подъём не считается низиной
		}
	}
	// ---- сток MFD по заполненному рельефу: от высоких к низким ----
	std::vector<int64_t> order;
	{
		std::vector<std::pair<float, int32_t>> keyed;
		keyed.reserve(N);
		for (size_t c = 0; c < N; c++) {
			if (!std::isnan(h[c])) {
				keyed.push_back(std::make_pair(-fill[c], (int32_t)c));
			}
		}
		std::sort(keyed.begin(), keyed.end());
		order.resize(keyed.size());
		for (size_t q = 0; q < keyed.size(); q++) {
			order[q] = keyed[q].second;
		}
	}
	std::vector<double> acc(N, 0.0);
	const double cell = L * L;
	for (int64_t c : order) {
		acc[c] += cell;
		const int i = (int)(c % W), j = (int)(c / W);
		double wsum = 0, w[8];
		for (int k = 0; k < 8; k++) {
			w[k] = 0;
			const int ii = i + DX8[k], jj = j + DZ8[k];
			if (!ok(ii, jj)) {
				continue;
			}
			const size_t nn = (size_t)jj * W + ii;
			const double dist = (k & 1) ? L * M_SQRT2 : L;
			const double drop = (double)fill[c] - fill[nn];
			if (drop <= 0) {
				continue;
			}
			// Freeman (1991): (tan β)^p · длина контура (Quinn: 0.5 для сторон, 0.354 для диагоналей)
			const float tb = (float)(drop / dist);
			w[k] = (double)(tb * expf((float)(p.flow_exp - 1.0) * logf(tb))) * ((k & 1) ? 0.354 : 0.5);
			wsum += w[k];
		}
		if (wsum <= 0) {
			continue;   // край / сток в никуда
		}
		for (int k = 0; k < 8; k++) {
			if (w[k] > 0) {
				acc[(size_t)(j + DZ8[k]) * W + (i + DX8[k])] += acc[c] * w[k] / wsum;
			}
		}
	}
	// впадина (озеро) — одна вода: всем её клеткам — сток её выхода (максимум по связной области), иначе сток
	// по ε-уклону внутри заполненной впадины рисует прямые линии
	{
		std::vector<int32_t> comp(N, -1);
		std::vector<int64_t> stack;
		std::vector<int64_t> cells;
		for (size_t c0 = 0; c0 < N; c0++) {
			if (comp[c0] >= 0 || std::isnan(h[c0]) || !(out[F_DEPRESSION][c0] > 0.0f)) {
				continue;
			}
			cells.clear();
			stack.clear();
			stack.push_back((int64_t)c0);
			comp[c0] = 1;
			double mx = 0;
			while (!stack.empty()) {
				const int64_t c = stack.back();
				stack.pop_back();
				cells.push_back(c);
				mx = std::max(mx, acc[c]);
				const int i = (int)(c % W), j = (int)(c / W);
				for (int k = 0; k < 8; k++) {
					const int ii = i + DX8[k], jj = j + DZ8[k];
					if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
						continue;
					}
					const size_t nn = (size_t)jj * W + ii;
					if (comp[nn] >= 0 || std::isnan(h[nn])) {
						continue;
					}
					if (out[F_DEPRESSION][nn] > 0.0f) {
						comp[nn] = 1;
						stack.push_back((int64_t)nn);
					}
				}
			}
			for (int64_t c : cells) {
				acc[c] = mx;
			}
		}
	}
	for (int64_t c : order) {
		const double a = acc[c] / L;   // удельная площадь: на единицу ширины контура
		out[F_FLOW][c] = (float)a;
		const double tanb = std::max(std::tan(out[F_SLOPE][c] * M_PI / 180.0), 0.001);
		// вода во впадине — насыщено: одно значение (сток выхода у соседних блоков может различаться)
		out[F_TWI][c] = out[F_DEPRESSION][c] > p.lake_depth ? 20.0f : (float)std::log(a / tanb);
	}
	// ---- расстояние до воды (EDT по строкам, затем по столбцам) ----
	{
		const double INF = 1e20;
		std::vector<double> g(N);
		bool any = false;
		for (size_t c = 0; c < N; c++) {
			const bool water = !std::isnan(h[c]) &&
					(h[c] <= p.water_level || out[F_DEPRESSION][c] > p.lake_depth);
			g[c] = water ? 0.0 : INF;
			any = any || water;
		}
		if (any) {
			const int M = std::max(W, H);
			std::vector<double> f(M), d(M), z(M + 1);
			std::vector<int> v(M);
			for (int j = 0; j < H; j++) {
				for (int i = 0; i < W; i++) {
					f[i] = g[(size_t)j * W + i];
				}
				edt1d(f, W, d, v, z);
				for (int i = 0; i < W; i++) {
					g[(size_t)j * W + i] = d[i];
				}
			}
			for (int i = 0; i < W; i++) {
				for (int j = 0; j < H; j++) {
					f[j] = g[(size_t)j * W + i];
				}
				edt1d(f, H, d, v, z);
				for (int j = 0; j < H; j++) {
					g[(size_t)j * W + i] = d[j];
				}
			}
		}
		for (size_t c = 0; c < N; c++) {
			if (!std::isnan(h[c])) {
				out[F_DIST_WATER][c] = any ? (float)(std::sqrt(g[c]) * L) : 1.0e6f;
			}
		}
	}
}

} // namespace terra
