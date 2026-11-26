// CL3: тени облаков на земле - общий код для шейдеров рельефа, растений и воды. Карта (CloudRenderer,
// clouds_shadow.glsl): r - пропускание прямого света облаками для точки на уровне моря; точка сцены переносится
// вдоль луча к солнцу на уровень моря (xz - L.xz / L.y * y) и читает карту одной выборкой. Униформы - глобальные
// (project.godot [shader_globals]), их задаёт TerraSky._update_cloud_shadow каждый кадр:
//   terra_cloud_shadow_rect - угол x, z карты (м сцены), размер (м), текселей (0 - теней нет);
//   terra_cloud_shadow_sun  - L.x / L.y, L.z / L.y, 1 / sun_k (средняя облачность уже в силе солнца), сила 0..1;
//   terra_cloud_shadow_k    - яркость прямого света, окружающего, sin высоты солнца, предел осветления.
// Свет сцены по-прежнему ослаблен облачностью равномерно (sun_k), карта даёт местное отклонение f = T / sun_k
// (под облаком темнее, в разрыве светлее), к краю карты - на нет. Без своего light() (рельеф, растения) прямой
// свет ослабить отдельно нельзя - множитель альбедо (D f + A) / (D + A), D - прямой по N.L, A - окружающий.
global uniform sampler2D terra_cloud_shadow;
global uniform vec4 terra_cloud_shadow_rect;
global uniform vec4 terra_cloud_shadow_sun;
global uniform vec4 terra_cloud_shadow_k;
// 19.11: высоты слоя, который даёт тень: x - основание, y - верх (м над уровнем моря; y <= x - не заданы).
// Карта - пропускание всего слоя для точки на уровне моря. Точка выше верха облаков тени не получает вовсе, внутри
// слоя - только от части над ней (T в степени доли толщины): вершина над облаками была в тени облаков под ней.
global uniform vec4 terra_cloud_shadow_alt;

// множитель прямого света солнца в точке wp (мир) - 1 без теней
float terra_cloud_direct(vec3 wp) {
	vec4 r = terra_cloud_shadow_rect;
	if (r.w < 0.5 || terra_cloud_shadow_sun.w <= 0.0) {
		return 1.0;
	}
	vec2 xz = wp.xz - terra_cloud_shadow_sun.xy * wp.y;
	vec2 uv = (xz - r.xy) / r.z;
	vec2 e2 = min(uv, 1.0 - uv);
	float edge = smoothstep(0.0, 0.12, min(e2.x, e2.y));
	if (edge <= 0.0 && !(terra_cloud_shadow_alt.y > terra_cloud_shadow_alt.x && wp.y > terra_cloud_shadow_alt.x)) {
		return 1.0;
	}
	float T = textureLod(terra_cloud_shadow, uv, 0.0).r;
	float above = 1.0;          // доля слоя облаков над точкой
	if (terra_cloud_shadow_alt.y > terra_cloud_shadow_alt.x) {
		above = clamp((terra_cloud_shadow_alt.y - wp.y) / (terra_cloud_shadow_alt.y - terra_cloud_shadow_alt.x), 0.0, 1.0);
		T = pow(max(T, 1e-4), above);
	}
	// над облаками солнце полное: общее ослабление света сцены облачностью (1 / sun_k) снимается целиком, без предела
	float f = min(T * terra_cloud_shadow_sun.z, mix(terra_cloud_shadow_sun.z, terra_cloud_shadow_k.w, above));
	// к краю карты - на нет; над облаками поправка нужна и за краем карты (там T = 1)
	return mix(1.0, f, max(edge, 1.0 - above) * terra_cloud_shadow_sun.w);
}

// множитель альбедо для шейдеров без light(): wp - мир, nw - нормаль в мире
float terra_cloud_albedo(vec3 wp, vec3 nw) {
	float f = terra_cloud_direct(wp);
	if (f == 1.0) {
		return 1.0;
	}
	vec3 L = normalize(vec3(terra_cloud_shadow_sun.x, 1.0, terra_cloud_shadow_sun.y));
	float D = terra_cloud_shadow_k.x * max(dot(nw, L), 0.0);
	float A = terra_cloud_shadow_k.y;
	return (D * f + A) / max(D + A, 1e-4);
}

// то же по VERTEX / NORMAL фрагмента (вид) - для шейдеров без мировых координат
float terra_cloud_albedo_view(vec3 vtx, vec3 nrm, mat4 inv_view) {
	return terra_cloud_albedo((inv_view * vec4(vtx, 1.0)).xyz, normalize((inv_view * vec4(nrm, 0.0)).xyz));
}

// VOL (05.11, «картинке не хватает объёма и контраста»): ручки вида растений - глобальная terra_look (TerraSky,
// F2 «Графика: объём»): x - тень внутри кроны 0..1, y - свет неба сверху (низ кроны и листья, смотрящие вниз, -
// темнее) 0..1, z - блеск листвы в пасмурно (доля приглушения) 0..1, w - пасмурность сейчас 0..1.
global uniform vec4 terra_look;
// LEAF3: свет неба (rgb, окружающий - TerraSky.amb_col_lin) для просвета листьев рассеянным светом
global uniform vec4 terra_look_amb;
// 25.11: тон листвы - множитель альбедо листьев, хвои, трав и дальних представлений (карточки, импостеры, воксели):
// цвета видов подбирались по затемнённым снимкам стенда и на экране слишком светлые. rgb - множитель, 1 - как есть.
global uniform vec4 terra_leaf_tone;

// затенение окружающего листа: ao - запечённое генератором (глубина в кроне), hf - доля высоты растения, nw - нормаль
// листа в мире («изогнутая» наружу от оси кроны). Возврат: (AO для окружающего, AO запечённое с усилением).
vec2 terra_look_leaf_ao(float ao, float hf, vec3 nw) {
	float cs = terra_look.x;
	float a2 = mix(ao, ao * ao * (1.4 - 0.4 * ao), cs);               // глубже в кроне - темнее (кривая круче)
	float ao_leaf = mix(mix(0.35, 0.16, cs), 1.0, a2);
	float top = smoothstep(0.15, 1.0, hf);
	float up = clamp(nw.y * 0.5 + 0.5, 0.0, 1.0);
	float sk = mix(1.0, mix(0.5, 1.0, top) * mix(0.7, 1.0, up), terra_look.y);
	return vec2(ao_leaf * sk, ao_leaf);
}

// множитель блеска листвы: в пасмурно небо - ровный светлый купол, его отражение на каждом листе белит крону
float terra_look_leaf_gloss() {
	return 1.0 - 0.6 * terra_look.z * terra_look.w;
}
