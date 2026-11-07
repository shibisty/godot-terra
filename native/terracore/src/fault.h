// terracore: разломы (claude/landforms_plan.md, п. 6).
//
// Линия разлома — ломаная в мировых м. В клетке: знаковое расстояние d до линии (+ — справа по ходу линии, вид
// сверху: x — восток, z — юг), доля u
// вдоль неё. Уступ сглажен «возрастом»: S(d) = ½(1 + erf(d / scarp)) — профиль диффузии склона за время
// (scarp = 2√(κt), м); у свежего — узкий, у старого — пологий. Смещение к концам разлома затухает:
// taper(u) = (1 − (2u − 1)²)^0.6 (эллиптическое распределение сдвига вдоль разлома), за концами — 0.
// Типы:
//   normal  — сброс: крыло (+) опускается на throw, вглубь крыла — меньше (exp(−d/block): наклонённый блок);
//   reverse — взброс / надвиг: крыло (+) поднимается на throw, уступ круче (scarp × 0.5);
//   strike  — сдвиг: крылья сдвинуты вдоль линии навстречу (по offset/2 каждое), в зоне шириной scarp — плавно;
//             рельеф берётся со сдвигом (хребты, долины, реки рвутся и смещаются);
//   graben  — грабен: полоса шириной width между двумя сбросами опущена на throw; horst — поднята;
//   rift    — рифт: грабен + приподнятые плечи (shoulder × throw, спадают на block).
// Ослабленная зона (trench, trench_w): ров по линии — дроблёная порода (дальше по ней пойдёт долина).
#pragma once
#include <cstdint>
#include <string>
#include <vector>

namespace terra {

struct FaultParams {
	double cell = 16.0;
	double origin_x = 0.0, origin_z = 0.0;
	std::vector<double> line;     // x0, z0, x1, z1, … (мир, м)
	std::string type = "normal";
	float throw_m = 100.0f;       // м: вертикальное смещение
	float offset = 300.0f;        // м: сдвиг (strike)
	float width = 1500.0f;        // м: ширина грабена / горста / рифта
	float scarp = 60.0f;          // м: ширина уступа (возраст)
	float block = 3000.0f;        // м: затухание вглубь крыла
	float shoulder = 0.3f;        // доля throw: плечи рифта
	float trench = 0.0f;          // м: глубина рва ослабленной зоны
	float trench_w = 40.0f;       // м
	bool taper = true;
	int side = 1;                 // +1 / −1: какое крыло двигается
};

void fault_apply(const float *h, int W, int H, const FaultParams &p, float *out);

} // namespace terra
