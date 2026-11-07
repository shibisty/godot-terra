// terracore V0.4: сетка из SDF — ствол, толстые ветви и корни дерева одним объёмом (гладкое объединение
// конусов вдоль осей), без швов на стыках. Сечение — с продольными гребнями / желобами (fluting), закрученными
// по длине. Разрежённо: SDF считается только в блоках 8³ у поверхности; сетка — surface nets.
// На вершину — данные проекции коры: ближайшая точка оси, направление оси, радиус, длина вдоль линии, опорная
// нормаль рамки (перенос вдоль линии) — шейдер считает угол вокруг оси и uv коры сам (без швов развёртки).
#pragma once
#include <cstdint>
#include <vector>

namespace terra {

struct SdfLine {
	std::vector<float> pts;   // x, y, z, r на точку
	float flute_amp = 0.0f;   // доля радиуса: глубина гребней
	int flute_n = 0;          // гребней по окружности
	float twist = 0.0f;       // рад / м — закрутка гребней
	float r_ref = 0.0f;       // радиус для развёртки коры (0 — радиус первой точки)
	float seed = 0.0f;
	float broken = 0.0f;      // > 0 — конец обломан: срез с щепой (глубина зубцов — доля радиуса)
};

struct SdfParams {
	float cell = 0.02f;       // м
	float smooth = 0.06f;     // м — радиус гладкого объединения
	float knobs = 0.0f;       // наплывы: доля радиуса
	float knob_scale = 0.4f;  // м
	uint32_t seed = 1;
};

struct SdfMesh {
	std::vector<float> pos, nrm;          // xyz
	std::vector<float> c0, c1, c2;        // xyzw: (ось x,y,z, s), (направление оси, r_ref), (нормаль рамки, линия)
	std::vector<float> c3;                // x — вес стыка (0..1)
	std::vector<int32_t> idx;
	int blocks = 0;
	double ms = 0;
};

SdfMesh sdf_mesh_lines(const std::vector<SdfLine> &lines, const SdfParams &p);

} // namespace terra
