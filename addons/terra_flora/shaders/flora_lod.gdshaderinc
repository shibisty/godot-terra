// Плавная смена уровней детализации. В полосе вокруг границы предмет рисуют обе сетки, и доля каждой считается каждый
// кадр по дальности. Растение сменяется по частям (как в старой Terra, plant_lod_blend): листья, цветы и травинки
// одного уровня сжимаются к месту крепления вразнобой, другого — так же вырастают; ствол и главные ветви сменяются
// каждая в свой миг — ветвь следующего уровня появляется ровно тогда, когда пропадает прежняя. Камень — одно тело:
// пиксели делятся между сетками узором шума. Тень меняется вместе с предметом.
// Дальности ставит TerraTree.spread: lod_range — начало, конец, полуширина полосы у начала и у конца, м;
// конец 0 — всегда видно.
// LOD_SHARED (TerraTree.share_lod): дальности — у материала уровня, общие для всех его кустов и деревьев. Своё значение
// у каждой сетки движок держит только для 4096 сеток на всю сцену — лесу этого мало. Тень за ближние уровни тогда
// отбрасывает сетка этого уровня: от камеры до его начала.
#ifdef LOD_SHARED
uniform vec4 lod_range = vec4(0.0);
#else
instance uniform vec4 lod_range = vec4(0.0);
#endif

const float LOD_SOFT = 0.3;            // какую часть полосы один лист сжимается

// 0…1 — доля этого уровня у начала (x) и у конца (y) дальности; 1 и 1 — сетка видна целиком.
vec2 lod_share(float dist, bool shadow) {
	if (lod_range.y <= 0.0) {
		return vec2(1.0);
	}
	vec2 band = max(lod_range.zw, vec2(0.01));
#ifdef LOD_SHARED
	if (shadow) {
		return vec2(1.0, clamp((lod_range.x - dist) / band.x * 0.5 + 0.5, 0.0, 1.0));
	}
#endif
	return vec2(lod_range.x <= 0.0 ? 1.0 : clamp((dist - lod_range.x) / band.x * 0.5 + 0.5, 0.0, 1.0),
		clamp((lod_range.y - dist) / band.y * 0.5 + 0.5, 0.0, 1.0));
}

// Часть растения с зерном h (0…1): сколько от неё осталось на этом уровне. У соседних уровней при одном h сумма — 1.
float lod_part(vec2 share, float h) {
	float leave = (share.y * (1.0 + LOD_SOFT) - h) / LOD_SOFT;
	float come = (share.x * (1.0 + LOD_SOFT) - (1.0 - h)) / LOD_SOFT;
	return clamp(min(leave, come), 0.0, 1.0);
}

// Лист, цветок, плод: размер (корень — площадь двух уровней вместе постоянна).
float lod_size(vec2 share, float h) {
	return sqrt(lod_part(share, h));
}

// Пиксель камня достался соседнему уровню (Jimenez 2014, interleaved gradient noise).
bool lod_gone(vec2 share, vec2 frag) {
	float n = fract(52.9829189 * fract(dot(floor(frag), vec2(0.06711056, 0.00583715))));
	return n >= share.y || 1.0 - n > share.x;
}
