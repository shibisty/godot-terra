// terracore T1b (23.11.2026): сетка воксельного куска по блокам = сетка целиком; приращение (только задетые блоки после
// правки) = полная пересборка. Сравнение — множества треугольников по координатам вершин (вершины на стыках блоков
// повторяются, индексы другие).
#include "thirdparty/doctest.h"

#include "voxel_chunk.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <map>
#include <vector>

using namespace terra;

namespace {

using Tri = std::array<long long, 9>;

static long long qz(float v) {
	return (long long)std::llround(v * 4096.0);
}

static void tris(const VoxMesh &m, std::vector<Tri> &out) {
	for (size_t t = 0; t + 2 < m.idx.size(); t += 3) {
		Tri a;
		for (int c = 0; c < 3; c++)
			for (int q = 0; q < 3; q++) a[c * 3 + q] = qz(m.pos[(size_t)m.idx[t + c] * 3 + q]);
		// поворот тройки к наименьшей вершине (порядок обхода сохраняется)
		int best = 0;
		for (int c = 1; c < 3; c++) {
			if (std::lexicographical_compare(a.begin() + c * 3, a.begin() + c * 3 + 3, a.begin() + best * 3, a.begin() + best * 3 + 3))
				best = c;
		}
		Tri r;
		for (int c = 0; c < 3; c++)
			for (int q = 0; q < 3; q++) r[c * 3 + q] = a[((best + c) % 3) * 3 + q];
		out.push_back(r);
	}
}

static VoxGrid grid(int nx, int ny, int nz, std::vector<float> &h) {
	VoxGrid g;
	g.nx = nx;
	g.ny = ny;
	g.nz = nz;
	g.cell = 0.25f;
	h.resize((size_t)(nx + 1) * (nz + 1));
	for (int k = 0; k <= nz; k++)
		for (int i = 0; i <= nx; i++) h[(size_t)k * (nx + 1) + i] = 6.0f + 1.5f * std::sin(i * 0.11f) * std::cos(k * 0.07f);
	return g;
}

static VoxOp dig(float x, float y, float z, float r, uint32_t seed) {
	VoxOp o;
	o.op = 0;
	o.a[0] = x;
	o.a[1] = y;
	o.a[2] = z;
	o.r = r;
	o.smooth = 0.4f;
	o.rough = 0.25f;
	o.rough_scale = 1.0f;
	o.seed = seed;
	return o;
}

static std::vector<Tri> by_blocks(const VoxGrid &g, int B, std::map<int, VoxMesh> *keep = nullptr) {
	const int nb[3] = { voxel_block_count(g.nx, B), voxel_block_count(g.ny, B), voxel_block_count(g.nz, B) };
	std::vector<Tri> t;
	for (int bj = 0; bj < nb[1]; bj++)
		for (int bk = 0; bk < nb[2]; bk++)
			for (int bi = 0; bi < nb[0]; bi++) {
				VoxMesh m;
				voxel_mesh_block(g, B, bi, bj, bk, m);
				tris(m, t);
				if (keep) (*keep)[(bj * nb[2] + bk) * nb[0] + bi] = m;
			}
	std::sort(t.begin(), t.end());
	return t;
}

} // namespace

TEST_CASE("voxel blocks: union of block meshes == whole mesh (incl. uneven last blocks)") {
	std::vector<float> h;
	VoxGrid g = grid(37, 29, 41, h);    // не кратно блоку
	std::vector<VoxOp> ops = { dig(4.0f, 6.0f, 5.0f, 2.0f, 3), dig(6.5f, 5.0f, 7.0f, 1.5f, 4) };
	voxel_density(h, ops, g);
	VoxMesh whole;
	voxel_mesh(g, whole);
	std::vector<Tri> a;
	tris(whole, a);
	std::sort(a.begin(), a.end());
	REQUIRE(a.size() > 1000);
	for (int B : { 4, 8, 16, 64 }) {
		std::vector<Tri> b = by_blocks(g, B);
		CHECK(b.size() == a.size());
		CHECK(b == a);
	}
}

TEST_CASE("voxel blocks: incremental (dirty blocks only) == full rebuild") {
	std::vector<float> h;
	VoxGrid g = grid(48, 32, 48, h);
	voxel_density(h, { dig(6.0f, 6.0f, 6.0f, 2.0f, 1) }, g);
	const int B = 16;
	std::map<int, VoxMesh> blocks;
	by_blocks(g, B, &blocks);
	const int nb[3] = { voxel_block_count(g.nx, B), voxel_block_count(g.ny, B), voxel_block_count(g.nz, B) };
	// правка на стыке блоков (x = 4 м = узел 16)
	VoxOp o = dig(4.0f, 5.8f, 8.1f, 1.3f, 9);
	int lo[3], hi[3];
	REQUIRE(voxel_op_nodes(o, g, lo, hi));
	voxel_apply(o, g);
	const int N[3] = { g.nx, g.ny, g.nz };
	int b0[3], b1[3];
	for (int c = 0; c < 3; c++) {    // как в TerraCore::voxel_build
		const int l = std::max(0, lo[c] - 1), hh = std::min(N[c], hi[c] + 1);
		b0[c] = std::min(nb[c] - 1, l / B);
		b1[c] = std::min(nb[c] - 1, hh / B);
	}
	int redone = 0;
	for (int bj = b0[1]; bj <= b1[1]; bj++)
		for (int bk = b0[2]; bk <= b1[2]; bk++)
			for (int bi = b0[0]; bi <= b1[0]; bi++) {
				VoxMesh m;
				voxel_mesh_block(g, B, bi, bj, bk, m);
				blocks[(bj * nb[2] + bk) * nb[0] + bi] = m;
				redone++;
			}
	CHECK(redone < nb[0] * nb[1] * nb[2]);
	std::vector<Tri> inc;
	for (auto &kv : blocks) tris(kv.second, inc);
	std::sort(inc.begin(), inc.end());
	std::vector<Tri> full = by_blocks(g, B);
	CHECK(inc.size() == full.size());
	CHECK(inc == full);
}

// T1c: верх, совпадающий с картой высот, пропускается; приращение с пропуском (блоки на 2 + расширение маски) = полная.
TEST_CASE("voxel blocks: skip_top drops untouched top, incremental == full") {
	std::vector<float> h;
	VoxGrid g = grid(48, 32, 48, h);
	voxel_density(h, {}, g);
	std::vector<float> mask;
	voxel_top_mask(g, h, 0.1f, 1, mask);
	VoxSkipTop sk;
	sk.heights = h.data();
	sk.mask = mask.data();
	sk.tol = 0.125f;
	const int B = 16;
	const int nb[3] = { voxel_block_count(g.nx, B), voxel_block_count(g.ny, B), voxel_block_count(g.nz, B) };
	auto all = [&](const VoxSkipTop *s, std::map<int, VoxMesh> *keep) {
		std::vector<Tri> t;
		for (int bj = 0; bj < nb[1]; bj++)
			for (int bk = 0; bk < nb[2]; bk++)
				for (int bi = 0; bi < nb[0]; bi++) {
					VoxMesh m;
					voxel_mesh_block(g, B, bi, bj, bk, m, s);
					tris(m, t);
					if (keep) (*keep)[(bj * nb[2] + bk) * nb[0] + bi] = m;
				}
		std::sort(t.begin(), t.end());
		return t;
	};
	CHECK(all(&sk, nullptr).empty());          // нетронутый кусок — верх целиком у рельефа
	std::map<int, VoxMesh> blocks;
	all(&sk, &blocks);
	VoxOp o = dig(4.0f, 6.0f, 8.1f, 1.5f, 9);
	int lo[3], hi[3];
	REQUIRE(voxel_op_nodes(o, g, lo, hi));
	voxel_apply(o, g);
	voxel_top_mask(g, h, 0.1f, 1, mask);
	sk.mask = mask.data();
	const int N[3] = { g.nx, g.ny, g.nz };
	for (int bj = 0; bj < nb[1]; bj++)
		for (int bk = 0; bk < nb[2]; bk++)
			for (int bi = 0; bi < nb[0]; bi++) {
				const int bb[3] = { bi, bj, bk };
				bool dirty = true;
				for (int c = 0; c < 3; c++) {    // как в TerraCore::voxel_build при skip_top (e = 2 + dilate)
					const int l = std::max(0, lo[c] - 3), hh = std::min(N[c], hi[c] + 3);
					if (bb[c] < std::min(nb[c] - 1, l / B) || bb[c] > std::min(nb[c] - 1, hh / B)) dirty = false;
				}
				if (!dirty) continue;
				VoxMesh m;
				voxel_mesh_block(g, B, bi, bj, bk, m, &sk);
				blocks[(bj * nb[2] + bk) * nb[0] + bi] = m;
			}
	std::vector<Tri> inc;
	for (auto &kv : blocks) tris(kv.second, inc);
	std::sort(inc.begin(), inc.end());
	std::vector<Tri> full = all(&sk, nullptr), whole = all(nullptr, nullptr);
	CHECK(!full.empty());
	CHECK(full.size() < whole.size());
	CHECK(inc == full);
}
