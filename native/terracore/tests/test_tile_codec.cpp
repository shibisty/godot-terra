// terracore: кодек высот, пирамида, min/max, генератор — без движка.
#include "thirdparty/doctest.h"

#include "terrain_gen.h"
#include "tile_codec.h"

#include <cmath>
#include <cstring>
#include <algorithm>
#include <vector>

using namespace terra;

static std::vector<float> field(int n, int seed, bool voids) {
	std::vector<float> h((size_t)n * n);
	for (int j = 0; j < n; j++) {
		for (int i = 0; i < n; i++) {
			h[(size_t)j * n + i] = (float)(300.0 + 120.0 * std::sin(i * 0.031 + seed) * std::cos(j * 0.022));
		}
	}
	if (voids) {
		for (int k = 0; k < 2000; k += 7) {
			h[(size_t)(k * 31) % h.size()] = NAN;
		}
	}
	return h;
}

TEST_CASE("encode/decode within half a quantum, voids preserved") {
	const int n = 257;
	for (bool voids : { false, true }) {
		const std::vector<float> h = field(n, 3, voids);
		const std::vector<uint8_t> enc = encode_heights(h.data(), n, 0.001);
		std::vector<float> dec(h.size());
		REQUIRE(decode_heights(enc.data(), enc.size(), n, 0.001, dec.data()));
		for (size_t i = 0; i < h.size(); i++) {
			REQUIRE(std::isnan(h[i]) == std::isnan(dec[i]));
			if (!std::isnan(h[i])) {
				CHECK(std::fabs(h[i] - dec[i]) <= 0.0005 + 1e-4);
			}
		}
		CHECK_FALSE(decode_heights(enc.data(), enc.size() - 1, n, 0.001, dec.data()));
	}
}

TEST_CASE("extreme values clamp, residuals fit int32") {
	const int n = 3;
	float h[9] = { 1e9f, -1e9f, 1e9f, -1e9f, 1e9f, -1e9f, 1e9f, -1e9f, 1e9f };
	const std::vector<uint8_t> enc = encode_heights(h, n, 0.001);
	float d[9];
	REQUIRE(decode_heights(enc.data(), enc.size(), n, 0.001, d));
	for (int i = 0; i < 9; i++) {
		CHECK(std::fabs(std::fabs(d[i]) - QMAX * 0.001) < 1.0);
		CHECK((d[i] > 0) == (h[i] > 0));
	}
}

TEST_CASE("downsample is exact decimation, missing child is NaN") {
	const int n = 9, half = 4;
	std::vector<float> c0 = field(n, 1, false), c1 = field(n, 2, false), c3 = field(n, 4, false);
	const float *ch[4] = { c0.data(), c1.data(), nullptr, c3.data() };
	std::vector<float> p((size_t)n * n);
	downsample_heights(ch, n, p.data());
	CHECK(p[1 * n + 2] == c0[2 * n + 4]);
	CHECK(p[1 * n + half + 1] == c1[2 * n + 2]);
	CHECK(p[(half + 1) * n + half + 2] == c3[2 * n + 4]);
	CHECK(std::isnan(p[(half + 2) * n + 1]));
	CHECK(p[0 * n + half] == c0[0 * n + n - 1]); // общий край — ребёнок 0
}

TEST_CASE("min_max ignores NaN") {
	float h[5] = { NAN, 3.0f, -2.0f, NAN, 7.5f };
	float mn, mx;
	CHECK(min_max(h, 5, mn, mx));
	CHECK(mn == -2.0f);
	CHECK(mx == 7.5f);
	float e[2] = { NAN, NAN };
	CHECK_FALSE(min_max(e, 2, mn, mx));
}

TEST_CASE("generator: deterministic, levels are decimations") {
	GenParams p;
	p.seed = 12;
	TerrainGen g(p);
	const int n = 17;
	std::vector<float> a((size_t)n * n), b((size_t)n * n);
	g.tile(-512, 768, n, 1.0, a.data());
	g.tile(-256, 384, n, 2.0, b.data());
	CHECK(b[2 * n + 3] == a[4 * n + 6]);
	CHECK(g.height(200000.0, -200000.0) == g.height(200000.0, -200000.0));
	CHECK(std::fabs(g.height(1000.0, 1000.0)) < 5000.0);
}

#include "brush.h"
#include "surface_tex.h"

TEST_CASE("brush: raise within radius, shared edges equal, smooth reads neighbours") {
	const int n = 9;
	std::vector<float> a((size_t)n * n, 10.0f), b((size_t)n * n, 10.0f);
	std::vector<float> da = a, db = b;
	std::vector<const float *> src = { a.data(), b.data() };
	std::vector<float *> dst = { da.data(), db.data() };
	std::vector<int64_t> tx = { 0, 1 }, tz = { 0, 0 };
	BrushParams p;
	p.op = BRUSH_RAISE;
	p.cx = 8.0;      // общий край x = 8 (n − 1)
	p.cz = 4.0;
	p.radius = 3.0;
	p.strength = 1.0;
	p.dt = 1.0;
	p.hardness = 0.0;
	std::vector<int64_t> ch;
	CHECK(brush_apply(src, dst, tx, tz, n, p, nullptr, ch) > 0);
	CHECK(da[4 * n + 8] == doctest::Approx(11.0));
	CHECK(db[4 * n + 0] == da[4 * n + 8]);
	CHECK(da[4 * n + 4] == 10.0f);  // 4 отсчёта от центра — вне радиуса 3
	// сглаживание пика на краю: соседи берутся из соседнего тайла
	std::vector<float> s1((size_t)n * n, 0.0f), s2((size_t)n * n, 0.0f);
	s1[4 * n + 8] = 9.0f;
	s2[4 * n + 0] = 9.0f;
	std::vector<float> d1 = s1, d2 = s2;
	std::vector<const float *> ss = { s1.data(), s2.data() };
	std::vector<float *> dd = { d1.data(), d2.data() };
	p.op = BRUSH_SMOOTH;
	p.strength = 1.0;
	p.radius = 1.5;
	p.hardness = 0.99;
	brush_apply(ss, dd, tx, tz, n, p, nullptr, ch);
	CHECK(d1[4 * n + 8] == doctest::Approx(1.0));   // среднее 3×3: 9 / 9
	CHECK(d2[4 * n + 0] == d1[4 * n + 8]);
}

TEST_CASE("downsample_merge keeps parent where children are missing") {
	const int n = 5;
	std::vector<float> c0((size_t)n * n, 1.0f), par((size_t)n * n, 7.0f);
	const float *ch[4] = { c0.data(), nullptr, nullptr, nullptr };
	downsample_merge(ch, n, par.data());
	CHECK(par[0] == 1.0f);
	CHECK(par[4 * n + 4] == 7.0f);
}

#include "fields.h"

TEST_CASE("fields: plane slope/aspect, paraboloid curvature, bowl depression, flow down a plane, distance") {
	const int W = 41, H = 41;
	FieldParams p;
	p.spacing = 2.0;
	std::vector<std::vector<float>> f;
	// плоскость, поднимается на север (z −): h = −0.5·z → уклон atan(0.5), вниз — на юг (180°)
	std::vector<float> h((size_t)W * H);
	for (int j = 0; j < H; j++) {
		for (int i = 0; i < W; i++) {
			h[(size_t)j * W + i] = (float)(100.0 - 0.5 * j * p.spacing);
		}
	}
	compute_fields(h.data(), W, H, p, f);
	const size_t c = 20 * W + 20;
	CHECK(f[F_SLOPE][c] == doctest::Approx(std::atan(0.5) * 180.0 / M_PI).epsilon(1e-4));
	CHECK(f[F_ASPECT][c] == doctest::Approx(180.0).epsilon(1e-4));
	CHECK(std::fabs(f[F_CURV][c]) < 1e-5);
	// сток по плоскости на юг: площадь растёт с удалением от верхнего края (строка j → ~ (j+1)·L)
	CHECK(f[F_FLOW][30 * W + 20] > f[F_FLOW][10 * W + 20] * 2.0);
	// параболоид h = k(x² + z²): лапласиан 4k (моря нет — дно чаши выше уровня воды)
	p.water_level = -1e9;
	const double k = 0.01;
	for (int j = 0; j < H; j++) {
		for (int i = 0; i < W; i++) {
			const double x = (i - 20) * p.spacing, z = (j - 20) * p.spacing;
			h[(size_t)j * W + i] = (float)(k * (x * x + z * z));
		}
	}
	compute_fields(h.data(), W, H, p, f);
	CHECK(f[F_CURV][c] == doctest::Approx(4 * k).epsilon(1e-3));
	// чаша: перелив через середину края (16 м) → в центре низина 16 м и вода → расстояние 0, у края > 0
	CHECK(f[F_DEPRESSION][c] == doctest::Approx(16.0).epsilon(1e-3));   // перелив — середина края: 0.01·40²
	CHECK(f[F_DIST_WATER][c] == 0.0f);
	CHECK(f[F_DEPRESSION][0] == 0.0f);
	CHECK(f[F_DIST_WATER][0] > 0.0f);
	// склон на юг теплее и светлее склона на север (северное полушарие)
	for (int j = 0; j < H; j++) {
		for (int i = 0; i < W; i++) {
			h[(size_t)j * W + i] = (float)(i < W / 2 ? 0.0 : 0.0) + (float)((j < H / 2) ? (H / 2 - j) * 1.0 : (j - H / 2) * 1.0);
		}
	}
	compute_fields(h.data(), W, H, p, f);
	// северная половина (j малые) — склон смотрит на юг (вниз к центру)
	CHECK(f[F_INSOLATION][10 * W + 20] > f[F_INSOLATION][30 * W + 20]);
	CHECK(f[F_TEMPERATURE][10 * W + 20] > f[F_TEMPERATURE][30 * W + 20] - 0.5);
}

TEST_CASE("TS6: control_paint rule and paint_apply seams") {
	using namespace terra;
	const uint32_t D = CONTROL_DEFAULT;
	CHECK(control_paint(D, 3, 1.0) == 3u + (3u << 6));
	const uint32_t h = control_paint(D, 3, 0.5);
	CHECK((h & 63u) == CONTROL_AUTO_ID);
	CHECK(((h >> 6) & 63u) == 3u);
	CHECK(control_paint(3u | (3u << 6), CONTROL_AUTO_ID, 1.0) == D);
	CHECK(control_paint(h, 3, 0.0) == h);
	// два тайла рядом: общий край одинаковый
	const int n = 33;
	std::vector<uint32_t> a((size_t)n * n, D), b((size_t)n * n, D), a2 = a, b2 = b;
	std::vector<const uint32_t *> src = { a.data(), b.data() };
	std::vector<uint32_t *> dst = { a2.data(), b2.data() };
	std::vector<int64_t> tx = { 0, 1 }, tz = { 0, 0 }, ch;
	BrushParams p;
	p.op = BRUSH_PAINT;
	p.cx = 32;
	p.cz = 16;
	p.radius = 8;
	p.strength = 1;
	p.hardness = 0.8;
	p.surface = 5;
	p.edge_noise = 0.5;
	p.noise_freq = 0.2;
	const int64_t total = paint_apply(src, dst, tx, tz, n, p, ch);
	CHECK(total > 0);
	CHECK(ch[0] > 0);
	CHECK(ch[1] > 0);
	for (int j = 0; j < n; j++) {
		CHECK(a2[(size_t)j * n + n - 1] == b2[(size_t)j * n]);
	}
	CHECK(a2[16 * n + 32] == 5u + (5u << 6));
}

TEST_CASE("TS6: procedural surfaces are tileable") {
	using namespace terra;
	const int s = 32;
	std::vector<uint8_t> al((size_t)s * s * 4), nr((size_t)s * s * 4);
	for (int k = 0; k < SURF_COUNT; k++) {
		make_surface(k, s, 1, al.data(), nr.data());
		double seam = 0, inner = 0;
		for (int j = 0; j < s; j++) {
			seam += std::abs((int)al[((size_t)j * s + s - 1) * 4 + 3] - (int)al[((size_t)j * s) * 4 + 3]);
			inner += std::abs((int)al[((size_t)j * s + 16) * 4 + 3] - (int)al[((size_t)j * s + 15) * 4 + 3]);
		}
		CHECK(seam <= inner * 2.5 + 64);
	}
}

#include "zones.h"

TEST_CASE("TS6a: zones — curve, parse, steep → rock, flat → soil, seams with noise") {
	using namespace terra;
	ZoneCurve c;
	c.lo0 = 10;
	c.lo1 = 20;
	c.hi1 = 30;
	c.hi0 = 40;
	CHECK(zone_curve(c, 5) == 0.0f);
	CHECK(zone_curve(c, 25) == 1.0f);
	CHECK(zone_curve(c, 15) == doctest::Approx(0.5f));
	// 2 зоны (ровно / круто), 2 слоя (порода, почва до 30°)
	std::vector<double> a = { 1, 2, 2, 4, 0.5, 20, 6, 50, 8, 2, 1, 0, 9, 15, 0.5, 0 };
	a.insert(a.end(), { 4, 100, 0.1, 0, 50, 0 });
	a.insert(a.end(), { 0, 1, 0.3, 0.3, 20, 1, 0, 0, 0, 20, 30, 1 });
	a.insert(a.end(), { 1, 0, 1, 0, 0, 0, 15, 25, 1, 1, -1, 1, -1 });
	a.insert(a.end(), { 1, 0, 1, 0, 20, 30, 0, 0, 1, 1, -1, 1, -1 });
	ZoneParams p;
	REQUIRE(p.parse(a.data(), (int64_t)a.size()));
	CHECK(p.zones.size() == 2);
	CHECK(p.layers.size() == 2);
	const int n = 65, m = n - 1;
	// поле уклона: по x растёт 0 → 60° через три тайла; высота 100
	std::vector<std::vector<float>> slope(9, std::vector<float>((size_t)n * n)), h(9, std::vector<float>((size_t)n * n, 100.0f));
	const float *nb[9][ZF_COUNT] = {};
	for (int k = 0; k < 9; k++) {
		const int dx = k % 3 - 1;
		for (int j = 0; j < n; j++) {
			for (int i = 0; i < n; i++) {
				slope[k][(size_t)j * n + i] = std::max(0.0f, std::min(60.0f, (float)((dx + 1) * m + i) * 60.0f / (3 * m)));
			}
		}
		nb[k][0] = slope[k].data();
		nb[k][ZF_HEIGHT] = h[k].data();
	}
	std::vector<uint32_t> ctl((size_t)n * n), info((size_t)n * n);
	compute_zones(nb, n, 0, 0, p, ctl.data(), info.data());
	// центральный тайл: уклон 20..40°; слева — почва, справа — порода
	CHECK((ctl[32 * n + 1] & 63u) == 0u);
	CHECK((ctl[32 * n + 63] & 63u) == 4u);
	// соседний тайл справа (сдвиг полей): общий край совпадает
	const float *nb2[9][ZF_COUNT] = {};
	for (int k = 0; k < 9; k++) {
		const int dx = k % 3 - 1;
		const int src = std::min(8, k + 1);   // сдвиг на тайл вправо (правый край — повтор)
		nb2[k][0] = dx < 1 ? slope[src].data() : slope[k].data();
		nb2[k][ZF_HEIGHT] = h[k].data();
	}
	std::vector<uint32_t> ctl2((size_t)n * n), info2((size_t)n * n);
	compute_zones(nb2, n, 1, 0, p, ctl2.data(), info2.data());
	int same = 0;
	for (int j = 0; j < n; j++) {
		same += (ctl[(size_t)j * n + m] & 63u) == (ctl2[(size_t)j * n] & 63u);
	}
	CHECK(same >= n - 2);
}

#include "erosion.h"

TEST_CASE("TS4: erosion — mass kept, deterministic across threads, channels and deposits") {
	using namespace terra;
	const int W = 64, H = 64;
	std::vector<float> h((size_t)W * H);
	for (int j = 0; j < H; j++) {
		for (int i = 0; i < W; i++) {
			const float r = std::sqrt((float)((i - 32) * (i - 32) + (j - 32) * (j - 32)));
			h[(size_t)j * W + i] = std::max(0.0f, 60.0f - r * 2.0f) + 2.0f * std::sin(i * 0.7f) * std::cos(j * 0.5f);
		}
	}
	ErosionParams p;
	p.cell = 2.0;
	p.sea_level = -50.0f;
	Erosion a, b;
	a.setup(h.data(), W, H, p);
	b.setup(h.data(), W, H, p);
	a.run(80, 1);
	b.run(40, 3);
	b.run(40, 2);
	std::vector<float> ha((size_t)W * H), hb((size_t)W * H);
	a.heights(ha.data());
	b.heights(hb.data());
	CHECK(std::memcmp(ha.data(), hb.data(), ha.size() * sizeof(float)) == 0);
	double s0 = 0, s1 = 0;
	int ero = 0, dep = 0;
	for (size_t k = 0; k < h.size(); k++) {
		s0 += h[k];
		s1 += ha[k];
		ero += ha[k] - h[k] < -0.1f;
		dep += ha[k] - h[k] > 0.1f;
	}
	CHECK(std::fabs(s1 - s0) / h.size() < 0.5);
	CHECK(ero > 20);
	CHECK(dep > 20);
}

#include "areas.h"

TEST_CASE("areas: polygon distance, mask feather, inpaint plane, affine resample, blend") {
	const double sq[8] = { 0, 0, 10, 0, 10, 10, 0, 10 };
	CHECK(terra::polygon_sdist(sq, 4, 5, 5) == doctest::Approx(5.0));
	CHECK(terra::polygon_sdist(sq, 4, 12, 5) == doctest::Approx(-2.0));
	std::vector<float> m(16 * 16);
	terra::polygon_mask(sq, 4, 4.0, 16, 16, -2, -2, 1.0, m.data());
	CHECK(m[(5 + 2) * 16 + (5 + 2)] == doctest::Approx(1.0f));    // глубже края
	CHECK(m[(5 + 2) * 16 + (1 + 2)] > 0.0f);
	CHECK(m[(5 + 2) * 16 + (1 + 2)] < 0.5f);
	CHECK(m[(5 + 2) * 16 + (12 + 2)] == 0.0f);
	// заплатка: плоскость восстанавливается
	const int W = 64;
	std::vector<float> a(W * W), mk(W * W);
	for (int j = 0; j < W; j++) {
		for (int i = 0; i < W; i++) {
			const bool in = (i - 32) * (i - 32) + (j - 32) * (j - 32) < 20 * 20;
			a[j * W + i] = in ? 99.0f : 1.0f + 0.5f * i + 0.25f * j;
			mk[j * W + i] = in ? 1.0f : 0.0f;
		}
	}
	terra::inpaint_laplace(a.data(), mk.data(), W, W, 30);
	float err = 0;
	for (int j = 0; j < W; j++) {
		for (int i = 0; i < W; i++) {
			err = std::max(err, std::fabs(a[j * W + i] - (1.0f + 0.5f * i + 0.25f * j)));
		}
	}
	CHECK(err < 0.05f);
	// сдвиг на 3 м по x, высоты ×2 + 1
	std::vector<float> src(8 * 8), out(8 * 8);
	for (int k = 0; k < 64; k++) {
		src[k] = (float)(k % 8);
	}
	const double A[6] = { 1, 0, -3, 0, 1, 0 };
	const double P[3] = { 1, 0, 0 };
	terra::resample_affine(src.data(), 8, 8, 0, 0, 1, 8, 8, 0, 0, 1, A, 2.0, P, out.data());
	CHECK(out[2 * 8 + 5] == doctest::Approx(2.0 * 2 + 1));
	CHECK(std::isnan(out[2 * 8 + 1]));
	std::vector<float> h(4, 10.0f), s = { 20, 20, 5, NAN }, w = { 1, 0.5f, 1, 1 }, d(4);
	terra::area_blend(h.data(), s.data(), 0, w.data(), 1.0f, 2, 4, d.data());
	CHECK(d[0] == doctest::Approx(10.0f));
	CHECK(d[1] == doctest::Approx(5.0f));
	CHECK(d[2] == 0.0f);    // max: ниже — без изменений
	CHECK(d[3] == 0.0f);    // NaN
}

#include "relief_image.h"

TEST_CASE("relief image: water, hillshade, NaN") {
	const int n = 32;
	std::vector<float> h(n * n);
	for (int j = 0; j < n; j++) {
		for (int i = 0; i < n; i++) {
			h[j * n + i] = (float)(i - 8) * 2.0f;     // склон вверх на восток
		}
	}
	h[0] = NAN;
	terra::ReliefParams p;
	p.hmin = 0;
	p.hmax = 50;
	p.water = 0;
	std::vector<uint8_t> o(n * n * 4);
	terra::relief_image(h.data(), n, p, nullptr, nullptr, 0, nullptr, nullptr, 0, nullptr, o.data());
	CHECK(o[3] == 0);                                        // NaN — прозрачно
	const uint8_t *w = &o[(5 * n + 2) * 4];                  // под водой
	CHECK(w[2] > w[0]);
	const uint8_t *l = &o[(5 * n + 20) * 4];                 // суша, склон к западу от света? (свет с СЗ, склон смотрит на З)
	CHECK(l[3] == 255);
	CHECK(l[1] > l[2]);                                      // зелёно-жёлтая суша
}

#include "material_lab.h"

static terra::MatRecipe test_recipe() {
	terra::MatRecipe r;
	r.tile_m = 1.0f;
	r.res = 128;
	r.seed = 5;
	terra::MatOp n;
	n.type = terra::MOP_NOISE;
	n.scale = 0.15f;
	n.amp = 0.01f;
	n.octaves = 3;
	n.density = 1;
	r.ops.push_back(n);
	terra::MatOp p;
	p.type = terra::MOP_SCATTER;
	p.shape = terra::SH_PEBBLE;
	p.scale = 0.02f;
	p.amp = 0.012f;
	p.density = 60;
	p.clump = 0.5f;
	p.clump_scale = 0.05f;
	p.has_color = true;
	r.ops.push_back(p);
	terra::MatOp s;
	s.type = terra::MOP_STAMP;
	s.shape = terra::SH_BOOT;
	s.scale = 0.28f;
	s.aspect = 2.6f;
	s.amp = 0.02f;
	s.density = 2;
	r.ops.push_back(s);
	terra::MatOp c;
	c.type = terra::MOP_CRACKS;
	c.scale = 0.08f;
	c.amp = 0.004f;
	c.width = 0.006f;
	r.ops.push_back(c);
	terra::MatOp g;
	g.type = terra::MOP_GRAIN;
	g.scale = 0.0015f;
	g.spread = 0.6f;
	g.density = 0.6f;
	g.glint = 0.5f;
	r.ops.push_back(g);
	terra::MatOp sm;
	sm.type = terra::MOP_SMOOTH;
	sm.radius = 0.01f;
	sm.strength = 0.5f;
	r.ops.push_back(sm);
	return r;
}

TEST_CASE("material lab: corner Wang tiles are seamless, differ inside, compose") {
	const terra::MatRecipe r = test_recipe();
	std::vector<terra::MatTile> t;
	terra::material_bake_all(r, terra::MAT_GUTTER, t, 4);
	REQUIRE(t.size() == 16);
	const int g = terra::MAT_GUTTER, res = r.res, S = res + 2 * g;
	CHECK(t[0].size == S);
	int pairs = 0;
	float worst = 0;
	for (int a = 0; a < 16; a++) {
		for (int b = 0; b < 16; b++) {
			// b справа от a: правое ребро a (c1, c3) = левое ребро b (c0, c2)
			if (((a >> 1) & 1) == (b & 1) && ((a >> 3) & 1) == ((b >> 2) & 1)) {
				pairs++;
				for (int j = 0; j < S; j++) {
					for (int k = -g; k < g; k++) {
						const float ha = t[a].height[(size_t)j * S + g + res + k];
						const float hb = t[b].height[(size_t)j * S + g + k];
						worst = std::max(worst, std::fabs(ha - hb));
					}
				}
			}
			// b снизу от a: нижнее ребро a (c2, c3) = верхнее ребро b (c0, c1)
			if (((a >> 2) & 1) == (b & 1) && ((a >> 3) & 1) == ((b >> 1) & 1)) {
				for (int k = -g; k < g; k++) {
					for (int i = 0; i < S; i++) {
						const float ha = t[a].height[(size_t)(g + res + k) * S + i];
						const float hb = t[b].height[(size_t)(g + k) * S + i];
						worst = std::max(worst, std::fabs(ha - hb));
					}
				}
			}
		}
	}
	CHECK(pairs == 64);
	CHECK(worst < 1e-5f);
	// середины разные
	double diff = 0;
	for (int j = res / 3; j < 2 * res / 3; j++) {
		for (int i = res / 3; i < 2 * res / 3; i++) {
			diff += std::fabs(t[0].height[(size_t)(j + g) * S + i + g] - t[5].height[(size_t)(j + g) * S + i + g]);
		}
	}
	CHECK(diff > 0.01);
	// есть рельеф, вода нет, блёстки есть
	float lo = 1e9f, hi = -1e9f;
	int glints = 0;
	for (size_t k = 0; k < t[3].height.size(); k++) {
		lo = std::min(lo, t[3].height[k]);
		hi = std::max(hi, t[3].height[k]);
		glints += t[3].extra[k * 4 + 1] > 0;
	}
	CHECK(hi - lo > 0.004f);
	CHECK(glints > 0);
	int w = 0, h = 0;
	const auto img = terra::material_compose(t, res, g, -3, 7, 4, 3, 2, r.seed, 0, 315, 45, w, h);
	CHECK(w == 4 * res / 2);
	CHECK(h == 3 * res / 2);
	CHECK(img.size() == (size_t)w * h * 4);
	// раскладка по хешу использует несколько разных тайлов
	int used[16] = {};
	for (int z = 0; z < 20; z++)
		for (int x = 0; x < 20; x++) used[terra::mat_tile_index(x, z, 9)]++;
	int kinds = 0;
	for (int k = 0; k < 16; k++) kinds += used[k] > 0;
	CHECK(kinds == 16);
}
