// T1: глубина по месту из карты острова (IslandField.height_image: RGF - h_i высота острова, м; w - вес острова).
// Общий для шейдеров Godot (море, дно, суша) и GLSL (карта пены, foam_map.glsl): только функции, без uniform -
// текстуру и прямоугольник объявляет тот, кто включает. rect = (начало x, z мира, размер м, N точек; 0 - нет).
// CPU-зеркало - LandModel / IslandField.height_at (одна формула: h = mix(-D, max(h_i, -D), w)).

// (h_i, w) в мировой точке p; вне карты - (0, 0): глобальная глубина
vec2 land_sample(sampler2D t, vec4 rect, vec2 p) {
	if (rect.w < 1.5) {
		return vec2(0.0);
	}
	vec2 u = (p - rect.xy) / rect.z;
	if (any(lessThan(u, vec2(0.0))) || any(greaterThan(u, vec2(1.0)))) {
		return vec2(0.0);
	}
	// точка i карты - центр текселя i: u * (N - 1) + 0.5
	vec2 uv = (u * (rect.w - 1.0) + 0.5) / rect.w;
	return textureLod(t, uv, 0.0).rg;
}

// высота дна / суши (м над уровнем моря) при глобальной глубине D
float land_height(sampler2D t, vec4 rect, float D, vec2 p) {
	vec2 s = land_sample(t, rect, p);
	return mix(-D, max(s.x, -D), s.y);
}

// T1: обмеление (LandModel.shoal_k): множитель амплитуды волн длины lam на глубине h
float land_shoal_k(float lam, float h) {
	return sqrt(tanh(6.2831853 * max(h, 0.0) / max(lam, 0.01)));
}

// T1: предел обрушения (LandModel.depth_limit): Hs <= 0.55 h, мягко
float land_depth_limit(float h, float hs) {
	if (hs <= 1e-4) {
		return h > 0.0 ? 1.0 : 0.0;
	}
	return tanh(max(0.55 * h / hs, 0.0));
}
