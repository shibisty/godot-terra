// terracore: воксельный кусок рельефа (T1, claude/voxel_detail_plan.md). Плотность на узлах решётки
// (nx+1)×(ny+1)×(nz+1) с шагом cell от origin: > 0 — грунт. Основа — карта высот (h(x, z) − y); поверх — правки
// (выкопать / насыпать сферой, капсулой-тоннелем, скруглённым ящиком; мягкое смешивание; неровные стенки — 3D-шум).
// Сетка — surface nets (вершина в ячейке со сменой знака — среднее пересечений рёбер), нормаль — по градиенту.
// Маска «верх изменён»: столбец, где первый твёрдый сверху отличается от карты высот, — там дыра в рельефе CDLOD,
// а меш куска рисуется; в остальных столбцах меш рисует только подземные части (тоннели под нетронутым верхом).
#pragma once
#include <cstdint>
#include <vector>

namespace terra {

struct VoxOp {
	int op = 0;          // 0 — выкопать, 1 — насыпать, 2 — сгладить (сфера a, r; сила — smooth 0..1)
	int shape = 0;       // 0 — сфера, 1 — капсула (тоннель a → b), 2 — ящик (центр a, полуразмеры b), скруглённый r,
	                     // 3 — дно хода (наносы): капсула a → b радиуса r, ниже уровня «низ хода + fill» (насыпать)
	float a[3] = { 0, 0, 0 }, b[3] = { 0, 0, 0 };
	float r = 1.0f;
	float fill = 0.0f;   // м: толщина наносов над низом хода (shape 3)
	float smooth = 0.3f; // м, мягкость стыка с рельефом
	float rough = 0.0f;  // м, неровность стенок (3D-шум)
	float rough_scale = 1.0f;   // м
	uint32_t seed = 1;
};

struct VoxGrid {
	int nx = 0, ny = 0, nz = 0;   // ячеек
	float cell = 0.5f;
	float ox = 0, oy = 0, oz = 0;
	float nx0 = 0, ny0 = 0, nz0 = 0;   // сдвиг координат шума (соседние куски — один и тот же шум, без шва)
	std::vector<float> d;         // узлы: ((j·(nz+1)) + k)·(nx+1) + i, j — по y
	float at(int i, int j, int k) const {
		return d[((size_t)j * (nz + 1) + k) * (nx + 1) + i];
	}
};

// heights — (nx+1)·(nz+1) высот в узлах столбцов (x = ox + i·cell, z = oz + k·cell).
void voxel_density(const std::vector<float> &heights, const std::vector<VoxOp> &ops, VoxGrid &g);
void voxel_density_base(const std::vector<float> &heights, VoxGrid &g);
void voxel_apply(const VoxOp &o, VoxGrid &g);

struct VoxMesh {
	std::vector<float> pos, nrm;  // xyz
	std::vector<int> idx;
};
void voxel_mesh(const VoxGrid &g, VoxMesh &out);
// Луч по сетке (перебор треугольников): ближайшее t ≤ max_t, нормаль наружу.
bool mesh_raycast(const VoxMesh &m, const float from[3], const float dir[3], float max_t, float &t_hit, float nrm[3]);

// O6 (claude/terra_perf_plan.md): луч по полю плотности (d — узлы, как VoxGrid::d, без копии): шаг ½ ячейки, смена
// знака трилинейной плотности → уточнение делением пополам; нормаль наружу = −∇d. Координаты — от угла решётки.
// Тысячи раз дешевле перебора треугольников (кисть на каждом движении мыши); точка — в пределах ~½ ячейки от сетки.
bool voxel_raycast(const float *d, int nx, int ny, int nz, float cell, const float from[3], const float dir[3], float max_t,
		float &t_hit, float nrm[3]);

// Маска nx·nz по ячейкам столбцов (0..1, 1 — верх отличается от карты высот больше tol), расширена на dilate ячеек.
void voxel_top_mask(const VoxGrid &g, const std::vector<float> &heights, float tol, int dilate, std::vector<float> &mask);

} // namespace terra
