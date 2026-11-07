// W8 (план W): сетка моря по экрану - кольца вокруг камеры (CDLOD / клип-карты), общий меш OceanSurface
// (OceanGrid.build_arrays). Шаг вершин - по размеру клетки на экране с учётом высоты камеры:
//     s*(d) = c · d · clamp(d / h, 1, A),  λ = log2(s* / s_min)
// Решётки уровней L (шаг s_min·2^L) привязаны к миру: вершина прилипает к решётке своего кольца, поднимается по
// уровням, пока λ в родительской точке >= L+1 (лишние треугольники вырождаются), и плавно едет к родителю
// (геоморф) - без T-стыков, без скачков и «дыхания» сетки. Копия на CPU для тестов - OceanGrid.place.
// Числа решёток - целые/полуцелые в базовых шагах от начала O (точны во float до 2^23).
uniform vec2 grid_origin = vec2(0.0);   // O: начало решёток (мир xz, м), кратно s_min·2^grid_ltop
uniform vec2 grid_center = vec2(0.5);   // центр меша, базовые шаги от O (полуцелое × 2^K: вершины не на линиях решётки)
uniform vec2 grid_cam = vec2(0.0);      // камера xz, базовые шаги от O
uniform int grid_k = 0;                 // K: октава масштаба меша (шаг кольца 0 - s_min·2^K)
uniform int grid_ltop = 20;
uniform float grid_s_min = 0.1;         // м, самый мелкий шаг
uniform float grid_h = 20.0;            // м, высота камеры над морем для плотности (|h|, не ниже s_min / c меша)
uniform float grid_c = 0.0057;          // рад: размер клетки на экране (пиксели × угол пикселя)
uniform float grid_aniso = 6.0;         // A: предел вытянутости клетки на экране
uniform float grid_far = 100000.0;      // м, внешний край юбки

float grid_lambda(vec2 cq) {
	vec2 w = (cq - grid_cam) * grid_s_min;
	float d2 = dot(w, w) + grid_h * grid_h;
	float s = grid_c * min(d2 / grid_h, grid_aniso * sqrt(d2));
	return log2(max(s / grid_s_min, 1.0));
}

// Вершина меша (VERTEX: x, z - единицы меша; y = 2·кольцо + граница, -1 - внешний край юбки) -> место в базовых
// шагах от O. s_eff - шаг сетки здесь, м (с геоморфом: непрерывен); lod - уровень + μ (-1 - юбка); bary - угол
// треугольника (раскраска (i + k) mod 3 решётки кольца) для отладочной сетки.
vec2 grid_place(vec3 vtx, out float s_eff, out float lod, out vec3 bary) {
	if (vtx.y < -0.5) {
		s_eff = grid_far;
		lod = -1.0;
		bary = vec3(1.0);
		return grid_cam + vtx.xz * (grid_far / grid_s_min);
	}
	float ring = floor(vtx.y * 0.5 + 0.25);
	float bnd = vtx.y - 2.0 * ring;
	float rs = float(1 << int(ring + 0.5));
	float corner = mod(vtx.x / rs + vtx.z / rs, 3.0);
	bary = vec3(corner < 0.5 ? 1.0 : 0.0, abs(corner - 1.0) < 0.5 ? 1.0 : 0.0, corner > 1.5 ? 1.0 : 0.0);
	int L = grid_k + int(ring + bnd + 0.5);
	float S = float(1 << L);
	vec2 q = grid_center + vtx.xz * float(1 << grid_k);
	vec2 c = floor(q / S) * S;
	float lam_p = 0.0;
	bool done = false;
	for (int i = 0; i < 12; i++) {
		vec2 par = floor(c / (2.0 * S)) * (2.0 * S);
		lam_p = grid_lambda(par);
		if (lam_p < float(L + 1) || L >= grid_ltop) {
			done = true;
			break;
		}
		c = par;
		L += 1;
		S *= 2.0;
	}
	vec2 par2 = floor(c / (2.0 * S)) * (2.0 * S);
	if (!done) {
		lam_p = grid_lambda(par2);
	}
	float mu = L >= grid_ltop ? 0.0 : clamp((lam_p - float(L) - 0.5) / 0.5, 0.0, 1.0);
	s_eff = grid_s_min * S * (1.0 + mu);
	lod = float(L) + mu;
	return c - (c - par2) * mu;
}
