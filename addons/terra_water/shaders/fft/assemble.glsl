#[compute]
#version 450
// Сборка: смещения (dx, dy, dz), уклоны и якобиан для шейдера, пена с памятью (копится там, где
// поверхность сжимается, тает со временем), уменьшенная копия для физики (2 каскада, rgba32f).
// W23: в deriv.xy - наклон СМЕЩЁННОЙ (лагранжевой) поверхности s' = A^-T s, s = ∇h в невозмущённых координатах,
// A = I + ∇D (2x2, с наклоном гребня W20/W22) - сжатие гребня вдоль хода волны круче, поперёк не меняется (раньше
// во фрагменте делили на изотропное sqrt(J)). У складки (det A -> 0 и < 0) det плавно ограничен снизу, |s'| мягко
// не выше SLOPE_MAX. Сумма s' по каскадам - приближение (точный A - от суммы каскадов), см. ocean_look_plan W23.
// Рябь (c3): только deriv (s', J, пена 0) - без смещений, физики и пены.
layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;
layout(rgba32f, set = 0, binding = 0) uniform readonly image2DArray fft_img;
layout(rgba16f, set = 0, binding = 1) uniform writeonly image2D disp_img;   // слой каскада, мип 0
layout(rgba16f, set = 0, binding = 2) uniform image2D deriv_img;
layout(rgba32f, set = 0, binding = 3) uniform writeonly image2D phys0;
layout(rgba32f, set = 0, binding = 4) uniform writeonly image2D phys1;

layout(push_constant, std430) uniform Params {
	vec4 foam;   // dt, скорость таяния, порог якобиана, прирост
	vec4 misc;   // N, P (размер копии для физики), каскад, WT9: сдвиг памяти пены x (тексели)
	vec4 lean;   // W20: направление бега волн (x, z), наклон гребня вперёд (м сдвига на м высоты), WT9: сдвиг z
} pc;

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	int N = int(pc.misc.x);
	if (id.x >= N || id.y >= N) {
		return;
	}
	int c = int(pc.misc.z);
	vec4 l0 = imageLoad(fft_img, ivec3(id, c * 3 + 0));
	vec4 l1 = imageLoad(fft_img, ivec3(id, c * 3 + 1));
	vec4 l2 = imageLoad(fft_img, ivec3(id, c * 3 + 2));
	float dx = l0.x, dy = l0.y, dz = l0.z, vy = l0.w;
	float sx = l1.x, sz = l1.y, dxdx = l1.z, dzdz = l1.w;
	float dxdz = l2.x, vx = l2.y, vz = l2.z;
	// W20: штормовая волна «падает» вперёд по ветру - гребень сдвинут по ходу, подошва назад: передний склон
	// круче заднего. Сдвиг d = L * h * dir; производные сдвига входят в якобиан (передний склон сжат сильнее).
	// W22: сдвиг не должен выворачивать поверхность - где с ним якобиан ниже J_MIN, наклон ослабляется до границы
	// (иначе при большом «Наклоне гребня» склон заворачивается листом сам на себя).
	float L = pc.lean.z * (c == 2 ? 0.5 : (c == 3 ? 0.0 : 1.0));
	vec2 ld = pc.lean.xy * L;
	const float J_MIN = 0.3;
	float J0 = (1.0 + dxdx) * (1.0 + dzdz) - dxdz * dxdz;
	float a_xx = dxdx + ld.x * sx, a_zz = dzdz + ld.y * sz;
	float a_xz = dxdz + ld.x * sz, a_zx = dxdz + ld.y * sx;
	float J = (1.0 + a_xx) * (1.0 + a_zz) - a_xz * a_zx;
	if (J < J_MIN && J < J0) {
		float s = clamp((J0 - J_MIN) / max(J0 - J, 1e-4), 0.0, 1.0);
		ld *= s;
		a_xx = dxdx + ld.x * sx;
		a_zz = dzdz + ld.y * sz;
		a_xz = dxdz + ld.x * sz;
		a_zx = dxdz + ld.y * sx;
		J = (1.0 + a_xx) * (1.0 + a_zz) - a_xz * a_zx;
	}
	// W23: наклон смещённой поверхности. ∂h/∂x_i = Σ_j ∂h/∂X_j ∂X_j/∂x_i -> s = A^T s', s' = A^-T s;
	// A = [[1 + ∂Dx/∂x, ∂Dx/∂z], [∂Dz/∂x, 1 + ∂Dz/∂z]], A^-T = adj / det: (1 + a_zz, -a_zx; -a_xz, 1 + a_xx) / J
	// det: при J >= DET_MIN + DET_W - как есть, ниже - плавно (C1) к DET_MIN: у складки наклон не уходит в бесконечность
	const float DET_MIN = 0.2;
	const float DET_W = 0.15;
	const float SLOPE_MAX = 3.5;   // мягкий предел |s'| (~74°): вывернутые тексели не дают «иголок» нормалей
	float Jc = J >= DET_MIN + DET_W ? J : DET_MIN + DET_W * exp((J - DET_MIN - DET_W) / DET_W);
	vec2 sp = vec2((1.0 + a_zz) * sx - a_zx * sz, (1.0 + a_xx) * sz - a_xz * sx) / Jc;
	float m = length(sp) / SLOPE_MAX;
	sp /= sqrt(sqrt(1.0 + m * m * m * m));     // |s'| / (1 + (|s'|/S)^4)^(1/4): до ~2 почти без изменений
	if (c == 3) {
		imageStore(deriv_img, id, vec4(sp, J, 0.0));
		return;
	}
	dx += ld.x * dy;
	dz += ld.y * dy;
	// WT9: сдвиг начала мира - память пены берётся из текселя, где эта точка мира была (один кадр сдвига)
	ivec2 fs = ivec2(int(pc.misc.w), int(pc.lean.w));
	float old = imageLoad(deriv_img, (fs == ivec2(0)) ? id : ((id + fs) % N)).a;
	// W17 (как GodotOceanWaves): пена копится, пока поверхность сжата сильнее порога (J < whitecap), - быстро,
	// пропорционально сжатию и времени; тает экспоненциально. Гребень покрывается целиком и тянет хвост.
	float f = old * exp(-pc.foam.x * pc.foam.y);
	// W19: мелкий каскад копит пену на более пологих гребнях - из неё берётся рисунок пены (рябь, полосы)
	float thr = pc.foam.z + (c == 2 ? 0.15 : 0.0);
	f += max(thr - J, 0.0) * pc.foam.w * pc.foam.x;
	f = clamp(f, 0.0, 1.0);
	imageStore(disp_img, id, vec4(dx, dy, dz, 0.0));
	imageStore(deriv_img, id, vec4(sp, J, f));
	int P = int(pc.misc.y);
	if (c < 2 && (id.x & 1) == 0 && (id.y & 1) == 0) {
		ivec2 q = id / 2;
		if (c == 0) {
			imageStore(phys0, q, vec4(dx, dy, dz, vy));
			imageStore(phys0, q + ivec2(P, 0), vec4(vx, vz, 0.0, 0.0));
		} else {
			imageStore(phys1, q, vec4(dx, dy, dz, vy));
			imageStore(phys1, q + ivec2(P, 0), vec4(vx, vz, 0.0, 0.0));
		}
	}
}
