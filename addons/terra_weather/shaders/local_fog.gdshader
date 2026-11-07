shader_type fog;
// LF (05.11): местный туман в объёмный туман Godot (FogVolume вокруг камеры, TerraLocalFog). Карта поля вокруг
// камеры (field: r - высота земли, g - уровень воды или -1e4, b - высота над сглаженным рельефом (< 0 - низина)),
// цвет земли (albedo_tex) и полог крон (TerraPlantLab, herb_canopy). Плотность (1/м) - сумма трёх:
//   - туман по рельефу (радиационный, погода state.fog): у земли valley, спад по высоте над землёй valley_h,
//     в низинах гуще и выше слой, на буграх тоньше;
//   - туман над водой (парение: вода теплее воздуха; погода): у поверхности steam, спад steam_h (несколько метров),
//     клочьями, к берегу на нет;
//   - лесная дымка под пологом (утро, после дождя): haze x покрытие кронами, до верха крон (GR1b: карта полога FL1;
//     без неё - карта флоры, до haze_h) - в ней видны лучи солнца сквозь кроны (тени солнца в объёмном тумане Godot).
// Цвет: рассеяние света сцены - ALBEDO (белёсый); отражённый свет земли (зелень, песок) - EMISSION = цвет земли x
// bounce (сила солнца x доля), у земли сильнее.
#include "res://addons/terra/shaders/terra_canopy.gdshaderinc"   // FL1: свет неба под пологом
uniform sampler2D field : filter_linear, repeat_disable;
uniform sampler2D albedo_tex : source_color, filter_linear, repeat_disable;
uniform sampler2D canopy_tex : hint_default_black, filter_linear, repeat_disable;
uniform sampler3D noise3 : filter_linear, repeat_enable;
uniform vec4 rect = vec4(0.0, 0.0, 1.0, 0.0);          // угол x, z, сторона м, есть (1)
uniform vec4 canopy_rect = vec4(0.0, 0.0, 1.0, 0.0);   // угол x, z, сторона м, есть (1)
uniform float valley = 0.0;
uniform float valley_h = 40.0;
uniform float steam = 0.0;
uniform float steam_h = 5.0;
uniform float haze = 0.0;
uniform float haze_h = 22.0;
uniform vec3 drift = vec3(0.0);                         // снос клочьев ветром, м
uniform vec3 bounce = vec3(0.0);
uniform vec3 multi = vec3(0.0);                         // многократное рассеяние в густом тумане: свет неба x доля
uniform float edge = 0.12;                              // доля стороны: к краю карты туман на нет
uniform float haze_albedo = 1.0;                        // GR2: доля рассеяния в дымке (0 - солнце в ней - ForestRaysEffect)
uniform float cov_floor = 0.0;                          // отладка (forest_bench hazeopen): покрытие не меньше

void fog() {
	DENSITY = 0.0;
	ALBEDO = vec3(0.92, 0.94, 0.96);
	EMISSION = vec3(0.0);
	vec3 wp = WORLD_POSITION;
	vec2 uv = (wp.xz - rect.xy) / rect.z;
	vec2 e2 = min(uv, 1.0 - uv);
	float ek = rect.w > 0.5 ? smoothstep(0.0, edge, min(e2.x, e2.y)) : 0.0;
	vec4 f = texture(field, clamp(uv, vec2(0.0), vec2(1.0)));
	float hag0 = wp.y - f.r;
	if (ek > 0.0 && hag0 > -1.0) {
		float hag = max(hag0, 0.0);
		vec3 q = wp - drift;
		float n1 = texture(noise3, q / vec3(140.0, 45.0, 140.0)).r;
		float n2 = texture(noise3, q / vec3(38.0, 14.0, 38.0) + vec3(0.37, 0.11, 0.73)).r;
		float pat = n1 * 0.65 + n2 * 0.35;
		float d = 0.0;
		if (valley > 0.0) {
			// низина (рельеф ниже сглаженного) - гуще и слой выше; бугор - тоньше
			float low = clamp(0.55 - f.b / 50.0, 0.15, 1.6);
			float hh = valley_h * mix(0.7, 1.6, clamp(-f.b / 60.0, 0.0, 1.0));
			d += valley * low * exp(-hag / max(hh, 1.0)) * mix(0.45, 1.35, smoothstep(0.3, 0.7, pat));
		}
		if (steam > 0.0 && f.g > -1000.0) {
			float hw = wp.y - f.g;
			if (hw > -0.5) {
				// парение: у самой воды плотно, через несколько метров на нет; клочья и «столбики» (мелкий шум)
				float sp = smoothstep(0.35, 0.75, n2 * 0.6 + n1 * 0.4);
				d += steam * exp(-max(hw, 0.0) / steam_h) * mix(0.15, 1.7, sp);
			}
		}
		float cov = 0.0;
		float top = haze_h;
		// GR1b: покрытие и верх слоя - по карте полога FL1 (LAI на ~24 м: дымка и в окнах полога - в ней видны столбы
		// солнца из окон), иначе - по карте флоры (покрытие .a, слой haze_h)
		vec4 cr = terra_canopy_rect;
		vec2 cu1 = (wp.xz - cr.xy) / max(cr.z, 1.0);
		if (cr.z > 0.0 && cu1.x > 0.0 && cu1.y > 0.0 && cu1.x < 1.0 && cu1.y < 1.0) {
			float texel = cr.z / float(textureSize(terra_canopy_map, 0).x);
			vec4 c = textureLod(terra_canopy_map, cu1, log2(max(24.0 / texel, 1.0)));
			cov = (1.0 - exp(-0.5 * c.r)) * terra_canopy_edge(cu1);
			top = c.r > 1e-3 ? c.b / c.r : 0.0;
		} else if (canopy_rect.w > 0.5) {
			vec2 cu = (wp.xz - canopy_rect.xy) / canopy_rect.z;
			if (cu.x > 0.0 && cu.y > 0.0 && cu.x < 1.0 && cu.y < 1.0) {
				cov = texture(canopy_tex, cu).a;
			}
		}
		cov = max(cov, cov_floor);
		top = max(top, haze_h * 0.5);
		float dh = 0.0;
		if (haze > 0.0) {
			// слой до верха крон, к верху на нет; у земли чуть гуще
			dh = haze * cov * (1.0 - smoothstep(top * 0.75, top * 1.1 + 2.0, hag)) * mix(1.15, 0.85, clamp(hag / top, 0.0, 1.0))
				* mix(0.7, 1.2, pat);
			d += dh;
		}
		DENSITY = d * ek;
		// GR2: дымка без рассеяния солнца (его рисует свой проход) - гасит и светится небом (EMISSION ниже)
		ALBEDO *= mix(1.0, haze_albedo, dh / max(d, 1e-6));
		// отражённый свет земли: у земли сильнее (свет снизу), выше - слабее; под пологом - зелень крон
		vec3 ga = mix(texture(albedo_tex, uv).rgb, vec3(0.07, 0.12, 0.05), cov);
		// туман из капель белый и со стороны тени: свет многократно рассеян (свет неба), а не только солнце вперёд
		EMISSION = ga * bounce * exp(-hag / 60.0) + multi * smoothstep(0.002, 0.03, d);
		// FL1: под пологом рассеянного света (неба и отражённого) меньше — по видимости неба (карта полога)
		EMISSION *= terra_canopy_sky(wp, hag);
		EMISSION += (1.0 - haze_albedo) * dh * multi * 40.0 * terra_canopy_sky(wp, hag);
	}
}
