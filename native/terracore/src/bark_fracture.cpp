// terracore: кора как рост и разрывы. См. bark_fracture.h.
#include "bark_fracture.h"

#include <algorithm>
#include <cmath>
#include <random>

namespace terra {

namespace {

inline uint32_t fh(int32_t a, int32_t b, uint32_t s) {
	uint32_t h = (uint32_t)a * 0x8da6b343u ^ (uint32_t)b * 0xd8163841u ^ s * 0xcb1ab31fu;
	h ^= h >> 15;
	h *= 0x2c1b3c6du;
	h ^= h >> 12;
	h *= 0x297a2d39u;
	h ^= h >> 15;
	return h;
}

inline float fr(int32_t a, int32_t b, uint32_t s) {
	return (fh(a, b, s) & 0xffffff) / 16777216.0f;
}

inline int pm(int a, int n) {
	const int r = a % n;
	return r < 0 ? r + n : r;
}

// периодический шум значений на решётке nx × ny (u, v — доли периода)
float wnoise(float u, float v, int nx, int ny, uint32_t s) {
	float sum = 0, amp = 1, norm = 0;
	for (int o = 0; o < 3; o++) {
		const float x = u * nx, y = v * ny;
		const int ix = (int)std::floor(x), iy = (int)std::floor(y);
		float fx = x - ix, fy = y - iy;
		fx = fx * fx * (3 - 2 * fx);
		fy = fy * fy * (3 - 2 * fy);
		const float a = fr(pm(ix, nx), pm(iy, ny), s + o), b = fr(pm(ix + 1, nx), pm(iy, ny), s + o);
		const float c = fr(pm(ix, nx), pm(iy + 1, ny), s + o), d = fr(pm(ix + 1, nx), pm(iy + 1, ny), s + o);
		sum += amp * (a + (b - a) * fx + (c - a) * fy + (a - b - c + d) * fx * fy);
		norm += amp;
		amp *= 0.5f;
		nx *= 2;
		ny *= 2;
	}
	return sum / norm;
}

inline float wrap01(float u) {
	u -= std::floor(u);
	return u >= 1.0f ? 0.0f : u;
}

struct Item {
	float u, w;
	int crack, born;
	float L;      // длина покоя куска эпидермиса справа от трещины (до следующей), м
	float thr;    // порог разрыва этого куска
};

struct Crack {
	int r0, r1;   // крайние полосы (r1 — «вниз» по y, r0 — «вверх»), длина в полосах
	int len;
	float wsum;
	int alive;    // 0 — остановилась
};

} // namespace

FractureField bark_fracture(const FractureParams &p) {
	FractureField out;
	const int R = std::max(4, p.rows);
	const float vy = p.size_y / R;
	std::mt19937 rng(p.seed * 2654435761u + 17u);
	std::uniform_real_distribution<float> U01(0.0f, 1.0f);
	std::normal_distribution<float> N01(0.0f, 1.0f);
	const int wnx = std::max(2, (int)std::lround(p.size_x / 0.03f)), wny = std::max(2, (int)std::lround(p.size_y / 0.06f));
	std::vector<std::vector<Item>> rows(R);
	std::vector<float> ring_L(R, p.size_x * p.g0);     // полосы без трещин: длина покоя кольца
	std::vector<float> ring_thr(R);
	for (int r = 0; r < R; r++) {
		// кольца без трещин рвутся в разное время (иначе все полосы трескаются разом, каждая — своей трещиной);
		// первые трещины успевают прорасти в соседние полосы
		ring_thr[r] = p.strain * (1.0f + 2.5f * U01(rng) * U01(rng));
	}
	std::vector<Crack> cracks;
	const float w0 = 0.0005f;
	auto comp = [&](float w) { return std::pow((w + w0) / 0.001f, p.kf); };
	const float ke = p.ke;   // податливость эпидермиса на долю окружности (больше — рвутся и короткие куски: чаще трещины)
	auto lenk = [&](int ci) {
		const float l = cracks[ci].len * vy;
		return std::clamp(l / std::max(1e-4f, p.open_len), 0.03f, 1.0f);
	};
	auto new_thr = [&]() { return p.strain * (1.0f + p.strain_var * (U01(rng) * 2.0f - 1.0f)); };
	// F2: рельеф поля стока (периодический по тайлу): лощины вытянуты вдоль волокон
	const int fnx = std::max(2, (int)std::lround(p.size_x / std::max(0.004f, p.flow_scale)));
	const int fny = std::max(1, (int)std::lround(p.size_y / std::max(0.004f, p.flow_scale * 4.0f)));
	auto phi = [&](float u, float v) { return wnoise(wrap01(u), wrap01(v), fnx, fny, p.seed + 91u); };
	// снос поперёк волокон на полосу (du): вниз по склону рельефа к лощине
	auto drift = [&](float u, int r) {
		if (p.flow <= 0.0f) return 0.0f;
		const float e = 0.25f / fnx;
		const float v = (r + 0.5f) / R;
		const float g = (phi(u + e, v) - phi(u - e, v)) / (2.0f * e);   // на долю окружности
		// доля окружности на полосу: склон × шаг вдоль, ограничено (не поперёк за одну полосу)
		return std::clamp(-p.flow * g * (vy / p.size_x) * 0.35f / fnx, -0.6f * vy / p.size_x, 0.6f * vy / p.size_x);
	};
	// слабейшее место на отрезке [ua, ub] полосы r
	auto weakest = [&](int r, float ua, float span) -> float {
		float best = 1e9f, bu = ua + span * 0.5f;
		for (int k = 1; k < 24; k++) {
			const float u = ua + span * k / 24.0f;
			float wv = p.weakness * wnoise(wrap01(u), (r + 0.5f) / R, wnx, wny, p.seed + 5u) + (1.0f - p.weakness) * U01(rng);
			if (p.flow > 0.0f) wv = wv * (1.0f - 0.25f * std::min(1.0f, p.flow)) + 0.25f * std::min(1.0f, p.flow) * phi(u, (r + 0.5f) / R);
			if (wv < best) {
				best = wv;
				bu = u;
			}
		}
		return wrap01(bu);
	};
	// вставить трещину в полосу r в точке u (разрезает кусок, длины покоя — пропорционально)
	auto insert = [&](int r, float u, int crack, int born, float w) {
		std::vector<Item> &row = rows[r];
		Item it{ u, w, crack, born, 0.0f, new_thr() };
		if (row.empty()) {
			it.L = ring_L[r];
			row.push_back(it);
			return;
		}
		// кусок, в который попадает u: правее трещины k
		int k = (int)row.size() - 1;
		for (int i = 0; i < (int)row.size(); i++) {
			if (row[i].u > u) {
				k = i - 1;
				break;
			}
		}
		if (k < 0) {
			k = (int)row.size() - 1;
		}
		const Item &a = row[k];
		const Item &b = row[(k + 1) % row.size()];
		float span = wrap01(b.u - a.u);
		if (span <= 0.0f) {
			span = 1.0f;
		}
		const float f = wrap01(u - a.u) / span;
		const float L = a.L;
		row[k].L = L * f;
		it.L = L * (1.0f - f);
		row.insert(row.begin() + (k + 1 > (int)row.size() ? 0 : k + 1), it);
		std::sort(row.begin(), row.end(), [](const Item &x, const Item &y) { return x.u < y.u; });
	};
	for (int st = 0; st < p.steps; st++) {
		const float C = p.size_x * (p.g0 + (1.0f - p.g0) * (st + 1) / (float)p.steps);
		// раскрытие и разрывы по полосам
		for (int r = 0; r < R; r++) {
			std::vector<Item> &row = rows[r];
			if (row.empty()) {
				if ((C - ring_L[r]) / ring_L[r] > ring_thr[r]) {
					const int id = (int)cracks.size();
					cracks.push_back({ r, r, 1, 0.0f, 1 });
					const float u = weakest(r, U01(rng), 1.0f);
					Item it{ u, 0.0001f, id, st, ring_L[r], new_thr() };   // раскроется в следующих шагах
					row.push_back(it);
				}
				continue;
			}
			const int n = (int)row.size();
			std::vector<float> dw(n, 0.0f);
			std::vector<int> brk;
			for (int i = 0; i < n; i++) {
				Item &a = row[i];
				const Item &b = row[(i + 1) % n];
				float du = wrap01(b.u - a.u);
				if (n == 1) {
					du = 1.0f;
				}
				const float space = du * C - 0.5f * (a.w + b.w);
				const float D = space - a.L;
				if (D <= 0.0f) {
					continue;
				}
				// раскрытие трещины пропорционально её длине (как у трещины Гриффитса): короткие остаются узкими —
				// нет круглых «дыр» из коротких широких трещин, прирост уходит в длинные
				const float ca = comp(a.w) * lenk(a.crack), cb = comp(b.w) * lenk(b.crack);
				const float ce = ke * a.L / p.size_x;
				const float beta = (ca + cb) / (ca + cb + ce);
				dw[i] += D * beta * ca / (ca + cb);
				dw[(i + 1) % n] += D * beta * cb / (ca + cb);
				if (D * (1.0f - beta) / a.L > a.thr) {
					brk.push_back(i);
				}
			}
			// трещина не шире своей длины × open_aspect (у короткой — узкая щель); остаток напряжения — в куске:
			// он рвётся ещё раз, а трещина раскроется, когда прорастёт в длину
			for (int i = 0; i < n; i++) {
				const float cap = std::max(0.0004f, cracks[row[i].crack].len * vy * p.open_aspect);
				row[i].w = std::min(row[i].w + dw[i], std::max(row[i].w, cap));
			}
			// разрывы: новая трещина в слабейшем месте куска (места — до вставок, индексы не сдвигаются)
			std::vector<float> at;
			for (int i : brk) {
				const Item &a = row[i];
				const Item &b = row[(i + 1) % n];
				float du = wrap01(b.u - a.u);
				if (n == 1) {
					du = 1.0f;
				}
				const float edge = 0.5f * (a.w + b.w) / C;
				const float ua = a.u + 0.5f * a.w / C + 0.2f * (du - edge);
				const float span = 0.6f * (du - edge);
				if (span > 0.0f) {
					at.push_back(weakest(r, ua, span));
				}
			}
			for (float u : at) {
				const int id = (int)cracks.size();
				cracks.push_back({ r, r, 1, 0.0f, 1 });
				insert(r, u, id, st, 0.0001f);
			}
		}
		// трещины растут в длину (быстро по сравнению с ростом ствола): проходы, пока хоть одна растёт
		for (int pass = 0; pass < std::max(1, p.speed); pass++) {
			bool grew = false;
		for (auto &c : cracks) {
			c.wsum = 0.0f;
		}
		for (int r = 0; r < R; r++) {
			for (const Item &it : rows[r]) {
				cracks[it.crack].wsum += it.w;
			}
		}
		const int nc = (int)cracks.size();
		for (int ci = 0; ci < nc; ci++) {
			Crack &c = cracks[ci];
			// трещина во всю длину тайла не замыкается сама на себя: её концы сошлись бы в соседних полосах на
			// разных местах — поперечный скачок (прямоугольные «выемки»); оставляем зазор в пару полос
			if (!c.alive || c.len >= R - 3) {
				continue;
			}
			const float mw = std::max(2e-4f, c.wsum / c.len);
			const float len_m = c.len * vy;
			if (p.max_len > 0.0f && len_m >= p.max_len) {
				c.alive = 0;
				continue;
			}
			const float ratio = len_m / mw;
			for (int dir = -1; dir <= 1; dir += 2) {
				const float thr = p.inglis * (1.0f + p.inglis_var * (U01(rng) * 2.0f - 1.0f));
				if (ratio < thr && c.len > 1) {
					continue;
				}
				const int rt = dir > 0 ? c.r1 : c.r0;
				const int rn = pm(rt + dir, R);
				// u кончика и его наклон
				float ut = -1.0f, up = -1.0f;
				for (const Item &it : rows[rt]) {
					if (it.crack == ci) {
						ut = it.u;
					}
				}
				if (ut < 0.0f) {
					continue;
				}
				const int rp = pm(rt - dir, R);
				for (const Item &it : rows[rp]) {
					if (it.crack == ci) {
						up = it.u;
					}
				}
				float slope = 0.0f;   // du на полосу
				if (up >= 0.0f) {
					float d = ut - up;
					d -= std::round(d);
					slope = d;
				}
				// соседняя трещина рядом — её наклон (переплетаются)
				float best = 1e9f, nslope = 0.0f;
				for (const Item &it : rows[rt]) {
					if (it.crack == ci) {
						continue;
					}
					float d = it.u - ut;
					d -= std::round(d);
					const float dm = std::fabs(d) * p.size_x;
					if (dm < best) {
						best = dm;
						float u2 = -1.0f;
						for (const Item &j : rows[rp]) {
							if (j.crack == it.crack) {
								u2 = j.u;
							}
						}
						if (u2 >= 0.0f) {
							float dd = it.u - u2;
							dd -= std::round(dd);
							nslope = dd;
						}
					}
				}
				const float infl = best < 0.04f ? p.follow : 0.0f;
				const float jit = 0.12f * p.jitter * vy / p.size_x * N01(rng);
				// инерция направления: трещина идёт плавно, отклонение копится медленно
				// наклон волокон (ива, каштан — косые гребни): трещина идёт под углом slant к оси, отклонения — от него
				const float s0 = dir * p.slant * vy / p.size_x;
				if (up < 0.0f) {
					slope = s0;
				}
				slope = s0 + (1.0f - infl * 0.5f) * 0.92f * (1.0f - 0.3f * std::min(1.0f, p.flow)) * (slope - s0) +
						infl * 0.5f * (nslope - s0) + jit + drift(ut, rt);
				const float un = wrap01(ut + slope);
				// не врезаться в соседнюю: рядом с другой трещиной — остановка
				bool stop = false;
				int join_id = -1;
				float join_u = 0.0f;
				for (const Item &it : rows[rn]) {
					float d = it.u - un;
					d -= std::round(d);
					if (it.crack == ci || std::fabs(d) * p.size_x < 0.5f * it.w + p.gap) {
						stop = true;
						if (it.crack != ci) {
							join_id = it.crack;
							// у её кромки со своей стороны (не внутри, иначе две трещины на одном месте)
							const float side = d > 0 ? -1.0f : 1.0f;
							join_u = wrap01(it.u + side * (0.5f * it.w + 0.0006f) / p.size_x);
						}
						break;
					}
				}
				if (stop) {
					// упёрлась в соседнюю: часть трещин сливается с ней (кончик доходит до её кромки — сеть борозд,
					// как у дуба), часть останавливается рядом
					// сливается, только если до соседней рукой подать: длинный боковой скачок за одну полосу —
					// поперечная «ступенька» (лесенка в бороздах)
					float jd = join_u - ut;
					jd -= std::round(jd);
					if (join_id >= 0 && std::fabs(jd) * p.size_x < 1.6f * vy && U01(rng) < p.join) {
						insert(rn, join_u, ci, st, 0.0001f);
						c.len++;
						if (dir > 0) {
							c.r1 = rn;
						} else {
							c.r0 = rn;
						}
						c.alive = 0;
						grew = true;
					} else if (U01(rng) < 0.3f) {
						c.alive = 0;
					}
					continue;
				}
				insert(rn, un, ci, st, 0.0001f);
				grew = true;
				c.len++;
				if (dir > 0) {
					c.r1 = rn;
				} else {
					c.r0 = rn;
				}
				if (c.len >= R - 3) {
					break;
				}
			}
		}
				if (!grew) {
				break;
			}
		}
}
	// ширина вдоль трещины сглажена (полосы склеены: кольцо не раскроется много шире соседних — нет «бусин»)
	if (p.smooth_rows > 0) {
		std::vector<std::vector<Item *>> chain(cracks.size());
		for (int ci = 0; ci < (int)cracks.size(); ci++) {
			const Crack &c = cracks[ci];
			for (int k = 0; k < std::min(c.len, R); k++) {
				const int r = pm(c.r0 + k, R);
				Item *f = nullptr;
				for (Item &it : rows[r]) {
					if (it.crack == ci) {
						f = &it;
						break;
					}
				}
				chain[ci].push_back(f);
			}
		}
		const int K = p.smooth_rows;
		for (auto &ch : chain) {
			const int n = (int)ch.size();
			if (n < 3) {
				continue;
			}
			const bool ring = n >= R;
			std::vector<float> w(n), out_w(n), uu(n), out_u(n);
			for (int i = 0; i < n; i++) {
				w[i] = ch[i] ? ch[i]->w : 0.0f;
			}
			// положение тоже сглажено (развёрнуто по окружности): случайный наклон на каждой полосе давал
			// ступеньки 1,4 мм на стенках борозды — «лесенку»
			{
				float prev = -1.0f, acc = 0.0f;
				for (int i = 0; i < n; i++) {
					const float u = ch[i] ? ch[i]->u : prev;
					if (prev >= 0.0f && u >= 0.0f) {
						float d = u - prev;
						d -= std::round(d);
						acc += d;
					} else if (u >= 0.0f) {
						acc = u;
					}
					uu[i] = acc;
					prev = u;
				}
			}
			for (int i = 0; i < n; i++) {
				float acc = 0, ws = 0;
				for (int d = -K; d <= K; d++) {
					int j = i + d;
					if (ring) {
						j = pm(j, n);
					} else if (j < 0 || j >= n) {
						continue;
					}
					const float g = 1.0f - std::fabs((float)d) / (K + 1);
					acc += g * w[j];
					ws += g;
				}
				out_w[i] = acc / ws;
				// u: без кольцевого замыкания (у трещины на всю длину развёртка не замкнута) — по своей цепочке
				float ua = 0, us = 0;
				for (int d = -K; d <= K; d++) {
					const int j = i + d;
					if (j < 0 || j >= n) {
						continue;
					}
					const float g = 1.0f - std::fabs((float)d) / (K + 1);
					ua += g * uu[j];
					us += g;
				}
				out_u[i] = ua / us;
			}
			for (int i = 0; i < n; i++) {
				if (ch[i]) {
					ch[i]->w = out_w[i];
					ch[i]->u = wrap01(out_u[i]);
				}
			}
		}
	}
	// трещины, так и не раскрывшиеся шире min_w, не видны (заросли / волосяные) — убираются: гребень между
	// соседними широкими бороздами цельный, без «швов досок»
	std::vector<char> keep(cracks.size(), 1);
	if (p.min_w > 0.0f) {
		std::vector<float> mx(cracks.size(), 0.0f);
		for (int r = 0; r < R; r++) {
			for (const Item &it : rows[r]) {
				mx[it.crack] = std::max(mx[it.crack], it.w);
			}
		}
		for (size_t c = 0; c < cracks.size(); c++) {
			keep[c] = mx[c] >= p.min_w;
		}
	}
	out.cracks = (int)cracks.size();
	out.rows.resize(R);
	double ws = 0, n = 0, area = 0;
	for (int r = 0; r < R; r++) {
		for (const Item &it : rows[r]) {
			if (!keep[it.crack]) {
				continue;
			}
			// концы трещины сужаются (иначе обрыв борозды — прямой поперечный край)
			const Crack &c = cracks[it.crack];
			float w = it.w;
			if (c.len < R) {
				const int k = pm(r - c.r0, R);
				const int d = std::min(k, c.len - 1 - k);
				// сужение на долю tip длины трещины (не меньше 4 полос): клин, не прямой обрыв
				const float T = std::max(4.0f, p.tip * c.len);
				w *= std::pow(std::clamp((d + 0.5f) / T, 0.0f, 1.0f), 0.8f);
			}
			out.rows[r].push_back({ it.u, w, it.crack, 1.0f - it.born / (float)std::max(1, p.steps) });
			ws += it.w;
			n += 1;
			area += it.w;
		}
	}
	out.mean_w = n > 0 ? (float)(ws / n) : 0.0f;
	out.area = (float)(area / (R * p.size_x));
	return out;
}

} // namespace terra
