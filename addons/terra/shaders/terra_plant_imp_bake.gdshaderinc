// IM1 (11.11): запекание импостера дерева (TerraPlantImpostor). Шейдеры растений (кора, листва, хвоя, цветы, плоды)
// в конце fragment(): при imp_bake > 0 свет не нужен — значение уходит в EMISSION (окружение запекания чёрное, без
// света и тумана, тональная кривая линейная, буфер float):
//   1 — альбедо (линейное, без снега: snow_amount у копий материалов 0; до множителей облаков и полога);
//   2 — нормаль в осях растения (октаэдр, xy) и затенение в кроне (COLOR.a — запечённая глубина);
//   3 — доля листвы (1 — лист, хвоя, цветок: просвет; 0 — кора, веточки, плоды) и здоровье листа.
// В игре imp_bake = 0: ветка не берётся.
uniform int imp_bake = 0;

// Октаэдр полной сферы (ось — y): нормаль → [0, 1]².
vec2 imp_oct(vec3 n) {
	n /= abs(n.x) + abs(n.y) + abs(n.z);
	vec2 p = n.xz;
	if (n.y < 0.0) {
		p = (1.0 - abs(p.yx)) * vec2(p.x >= 0.0 ? 1.0 : -1.0, p.y >= 0.0 ? 1.0 : -1.0);
	}
	return p * 0.5 + 0.5;
}

// Значение запекания (EMISSION) для режима imp_bake: alb — альбедо (линейное), n_view — нормаль вида (видимой
// стороны), ao — затенение в кроне 0..1, leaf — доля листвы, health — здоровье листа.
vec3 imp_bake_emit(vec3 alb, vec3 n_view, mat4 inv_view, mat4 model, float ao, float leaf, float health) {
	if (imp_bake == 1) {
		return max(alb, vec3(0.0));
	}
	if (imp_bake == 2) {
		vec3 nw = (inv_view * vec4(n_view, 0.0)).xyz;
		vec3 no = normalize(inverse(mat3(model)) * nw);
		return vec3(imp_oct(no), clamp(ao, 0.0, 1.0));
	}
	return vec3(leaf, health, 0.0);
}
