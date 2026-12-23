#[compute]
#version 450
// Terra V2: горы по стоку на видеокарте — перенос шейдера Schott, Paris, Fournier, Guérin, Galin 2023 «Large-scale
// terrain authoring through interactive erosion simulation» (ACM TOG 42(5); код github.com/H-Schott/StreamPowerErosion,
// data/shaders/spe_shader.glsl, MIT License, © 2023 Schott). Шаг явный: водосбор A — за проход на одну клетку дальше
// (MFD: доля соседа ∝ уклон^p_flow), размыв по закону мощности потока k·A^p_sa·S^p_sl к самому крутому соседу,
// склоны — лапласиан (k_h), осыпь — k_d·S (режим 2), не ниже приёмника, поднятие dt·uplift·U(x).
// Отличия от оригинала (V2): границы окна и клетки вне маски не меняются (базис — исходный рельеф, у Шотта край = 0);
// внутри маски размыв и поднятие × вес маски; проход копирования out → in вместо смены буферов на CPU.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) restrict buffer InElevation { float hf[]; };
layout(set = 0, binding = 1, std430) restrict buffer InStreamArea { float stream[]; };
layout(set = 0, binding = 2, std430) restrict buffer OutElevation { float out_hf[]; };
layout(set = 0, binding = 3, std430) restrict buffer OutStreamArea { float out_stream[]; };
layout(set = 0, binding = 4, std430) restrict readonly buffer Uplift { float upliftBuffer[]; };
layout(set = 0, binding = 5, std430) restrict readonly buffer Noise { float noiseBuffer[]; };
layout(set = 0, binding = 6, std430) restrict readonly buffer Mask { float maskBuffer[]; };
layout(set = 0, binding = 7, std430) restrict readonly buffer Base { float baseBuffer[]; };

layout(push_constant, std430) uniform Params {
	int nx;
	int ny;
	int pass_id;
	int erosionMode;     // 0 — поток; 1 — + склоны (лапласиан); 2 — + осыпь
	float cell;          // м (cellDiag = (cell, cell))
	float uplift;
	float k;
	float k_d;
	float k_h;
	float p_sa;
	float p_sl;
	float dt;
	float p_flow;
	float pad0;
	float pad1;
	float pad2;
} pc;

const ivec2 next8[8] = ivec2[8](ivec2(0, 1), ivec2(1, 1), ivec2(1, 0), ivec2(1, -1),
								ivec2(0, -1), ivec2(-1, -1), ivec2(-1, 0), ivec2(-1, 1));

int ToIndex1D(int i, int j) { return i + pc.nx * j; }
int ToIndex1D(ivec2 p) { return p.x + pc.nx * p.y; }
vec2 ArrayPoint(ivec2 p) { return vec2(p) * vec2(pc.cell); }

float Slope(ivec2 p, ivec2 q) {
	if (p.x < 0 || p.x >= pc.nx || p.y < 0 || p.y >= pc.ny) return 0.0;
	if (q.x < 0 || q.x >= pc.nx || q.y < 0 || q.y >= pc.ny) return 0.0;
	if (p == q) return 0.0;
	float d = length(ArrayPoint(q) - ArrayPoint(p));
	return (hf[ToIndex1D(q)] - hf[ToIndex1D(p)]) / d;
}

float Stream(ivec2 p) {
	if (p.x < 0 || p.x >= pc.nx || p.y < 0 || p.y >= pc.ny) return 0.0;
	return stream[ToIndex1D(p)];
}

float Laplacian(ivec2 p) {
	float lapl = 0.0;
	int i = p.x;
	int j = p.y;
	float c2 = pc.cell * pc.cell;
	if (i == 0)
		lapl += (hf[ToIndex1D(i, j)] - 2.0 * hf[ToIndex1D(i + 1, j)] + hf[ToIndex1D(i + 2, j)]) / c2;
	else if (i == pc.nx - 1)
		lapl += (hf[ToIndex1D(i, j)] - 2.0 * hf[ToIndex1D(i - 1, j)] + hf[ToIndex1D(i - 2, j)]) / c2;
	else
		lapl += (hf[ToIndex1D(i + 1, j)] - 2.0 * hf[ToIndex1D(i, j)] + hf[ToIndex1D(i - 1, j)]) / c2;
	if (j == 0)
		lapl += (hf[ToIndex1D(i, j)] - 2.0 * hf[ToIndex1D(i, j + 1)] + hf[ToIndex1D(i, j + 2)]) / c2;
	else if (j == pc.ny - 1)
		lapl += (hf[ToIndex1D(i, j)] - 2.0 * hf[ToIndex1D(i, j - 1)] + hf[ToIndex1D(i, j - 2)]) / c2;
	else
		lapl += (hf[ToIndex1D(i, j + 1)] - 2.0 * hf[ToIndex1D(i, j)] + hf[ToIndex1D(i, j - 1)]) / c2;
	return lapl;
}

ivec2 GetFlowSteepest(ivec2 p) {
	ivec2 d = ivec2(0, 0);
	float maxSlope = 0.0;
	for (int i = 0; i < 8; i++) {
		float ss = Slope(p + next8[i], p);
		if (ss > maxSlope) {
			maxSlope = ss;
			d = next8[i];
		}
	}
	return d;
}

float GetFlowLpCoeff(ivec2 bot, ivec2 top) {
	float s = Slope(bot, top);
	if (s <= 0.0) return 0.0;
	float slope_sum = 0.0;
	for (int i = 0; i < 8; i++) {
		float ss = Slope(top + next8[i], top);
		if (ss > 0.0) slope_sum += pow(ss, pc.p_flow);
	}
	return pow(s, pc.p_flow) / slope_sum;
}

float WaterLp(ivec2 p) {
	float water = 0.0;
	for (int i = 0; i < 8; i++) {
		ivec2 q = p + next8[i];
		water += Stream(q) * GetFlowLpCoeff(p, q);
	}
	return water;
}

void main() {
	int x = int(gl_GlobalInvocationID.x);
	int y = int(gl_GlobalInvocationID.y);
	if (x >= pc.nx || y >= pc.ny) return;
	int id = ToIndex1D(x, y);
	ivec2 p = ivec2(x, y);
	if (pc.pass_id == 1) {
		hf[id] = out_hf[id];
		stream[id] = out_stream[id];
		return;
	}
	float cellArea = 1.0 * length(vec2(pc.cell));
	float m = maskBuffer[id];
	// край окна и клетки вне маски — базис (исходный рельеф), водосбор — как у Шотта на краю
	if (p.x == 0 || p.x == pc.nx - 1 || p.y == 0 || p.y == pc.ny - 1 || m <= 0.0) {
		out_hf[id] = baseBuffer[id];
		out_stream[id] = cellArea + ((m <= 0.0 && !(p.x == 0 || p.x == pc.nx - 1 || p.y == 0 || p.y == pc.ny - 1)) ? WaterLp(p) : 0.0);
		return;
	}
	float h = hf[id];
	float a = cellArea + WaterLp(p);
	ivec2 d = GetFlowSteepest(p);
	float receiver = hf[ToIndex1D(p + d)];
	float pslope = abs(Slope(p + d, p));
	float kNoise = noiseBuffer[id];
	float spe = pc.k * kNoise * pow(a, pc.p_sa) * pow(pslope, pc.p_sl);
	float noiseFactor = 1.0 + 0.5 * (noiseBuffer[id] - 0.5);
	float newH = h;
	if (pc.erosionMode == 0)
		newH -= m * pc.dt * (spe) * noiseFactor;
	else if (pc.erosionMode == 1)
		newH -= m * pc.dt * (spe - pc.k_h * Laplacian(p)) * noiseFactor;
	else
		newH -= m * pc.dt * (spe - pc.k_h * Laplacian(p) - pc.k_d * pslope) * noiseFactor;
	newH = max(newH, receiver);
	newH += m * pc.dt * pc.uplift * upliftBuffer[id];
	out_hf[id] = newH;
	out_stream[id] = a;
}
