// terracore: выбор узлов CDLOD (TS2) — та же логика, что addons/terra/runtime/terra_cdlod.gd (запасной путь и
// эталон тестов). Результат — сразу буфер экземпляров MultiMesh (16 float: Transform3D + custom).
#pragma once
#include <cstdint>
#include <vector>

namespace terra {

struct CdlodParams {
	double cam_x = 0, cam_z = 0, cam_h = 0;   // мир, м; высота камеры над землёй
	double origin_x = 0, origin_z = 0;        // локальные = мир − начало
	double h_lo = -12000, h_hi = 12000;       // диапазон высот (локальные) для отсечения
	int grid = 32;
	double lod_k = 3.0, morph_frac = 0.75, spacing = 1.0;
	int min_level = 0, max_level = 11, max_nodes = 4096;
};

struct Plane4 {
	float nx, ny, nz, d;   // Godot Plane: distance_to(p) = n·p − d; > 0 — снаружи
};

class Cdlod {
public:
	Cdlod(const CdlodParams &p, const std::vector<Plane4> &frustum) : p(p), fr(frustum) {}
	// Узлы: x0, z0 (мир), размер, уровень, начало и конец морфинга.
	struct Node {
		double x0, z0, size;
		int level;
		double ms, me;
		int cells;
	};
	std::vector<Node> nodes;
	int visited = 0;
	void select();
	// Буфер MultiMesh (16 float на экземпляр) в локальных координатах.
	void to_buffer(std::vector<float> &out) const;

private:
	CdlodParams p;
	std::vector<Plane4> fr;
	double node_size(int q) const { return p.grid * p.spacing * double(1LL << q); }
	double range_of(int q) const { return p.lod_k * node_size(q); }
	double dist(int q, int64_t ix, int64_t iz) const;
	bool visible(int q, int64_t ix, int64_t iz) const;
	void add(int q, double x0, double z0, double s, int cells);
	bool sel(int q, int64_t ix, int64_t iz);
};

} // namespace terra
