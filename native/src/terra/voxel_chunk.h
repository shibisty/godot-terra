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
	int op = 0;          // 0 — выкопать, 1 — насыпать, 2 — сгладить (сфера a, r; сила — smooth 0..1),
	                     // 3 — «рельеф сверху» (V3): в столбцах, где field не NaN, плотность = field − y (правка
	                     // рельефа обычной кистью там, где под верхом нет воздуха); решётка поля — мировая, шаг cell
	                     // 5 — «верх по разнице высот» (V4): field — Δ высоты верха столбца, м (NaN — не трогать);
	                     // опустить — пересечение с полупространством, поднять — заполнение (см. voxel_apply)
	                     // 6 — «лист по разнице высот» (V4): пол (shape 0) или потолок (shape 1) полости; field — Δ
	                     // высоты листа, base — нынешняя высота листа в тех же узлах (см. voxel_apply)
	std::vector<float> field;   // op 3, 5, 6: fnx·fnz узлов от (fx0, fz0)
	float fx0 = 0, fz0 = 0;
	int fnx = 0, fnz = 0;
	int fstep = 1;              // op 5: шаг поля в ячейках решётки (отсчёты тайлов — реже узлов)
	std::vector<float> base;    // op 5, fstep > 1: высоты тайлов до правки в тех же отсчётах (см. voxel_apply)
	int shape = 0;       // 0 — сфера, 1 — капсула (тоннель a → b), 2 — ящик (центр a, полуразмеры b), скруглённый r,
	                     // 3 — дно хода (наносы): капсула a → b радиуса r, ниже уровня «низ хода + fill» (насыпать),
	                     // 4 — усечённый конус / цилиндр a → b, радиус r у a, r2 у b (V3, фигура объёма)
	float a[3] = { 0, 0, 0 }, b[3] = { 0, 0, 0 };
	float r = 1.0f;
	float r2 = 1.0f;     // shape 4: радиус у b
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
// V4: каноническая плотность — значения в полосе ±band, на сетке int16 (шаг band / 32767): то же хранится на диске
// и в отмене, сравнение — побитовое. band ≤ 0 — ничего.
void voxel_band(VoxGrid &g, float band);
// Узлы, которые правка может изменить (её AABB + мягкость + неровность + ячейка), включительно; false — мимо куска.
bool voxel_op_nodes(const VoxOp &o, const VoxGrid &g, int i0[3], int i1[3]);

struct VoxMesh {
	std::vector<float> pos, nrm;  // xyz
	std::vector<int> idx;
};
void voxel_mesh(const VoxGrid &g, VoxMesh &out);
// T1b (23.11.2026): сетка по блокам B³ ячеек — правка кисти пересобирает только задетые блоки (кусок 24 м целиком —
// 16–25 мс на отпечаток). Блок (bi, bj, bk) владеет рёбрами с узлом-основанием в [b·B, b·B + B) по каждой оси (последний
// блок — до n включительно); вершины ячеек со сдвигом −1 от блока считает сам — те же числа, что у соседа (без щелей,
// вершины на стыке блоков повторяются). Сумма сеток всех блоков = voxel_mesh (те же треугольники).
int voxel_block_count(int cells, int B);
// вершины сетки — по касательным плоскостям в пересечениях рёбер (острые рёбра без «пилы»); false — среднее пересечений
extern bool voxel_sharp;
// T1c (24.11.2026): верх куска, совпадающий с картой высот, не нужен — его рисует рельеф (шейдер куска его отбрасывал
// discard'ом, замер: 6 кусков на экране — +38 мс кадра). Грань пропускается, если у всех 4 вершин маска столбца
// («верх изменён», после расширения) < 0,05 и |высота карты − y| < tol.
struct VoxSkipTop {
	const float *heights = nullptr;   // (nx+1)·(nz+1), координаты решётки
	const float *mask = nullptr;      // nx·nz
	float tol = 0.0f;
};
void voxel_mesh_block(const VoxGrid &g, int B, int bi, int bj, int bk, VoxMesh &out, const VoxSkipTop *skip = nullptr);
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
