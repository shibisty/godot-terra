// Накат на берег: вода, взбежавшая по земле, плёнка за ней и мокрая земля там, где она прошла. Рисует сама земля - по
// своей точной высоте, поэтому край воды не зависит от сетки моря и кончается не чертой, а прозрачным переходом. Море
// (addons/terra_water) сверху только добавляет толщу и тает к урезу (ocean_fft.gdshaderinc: thin_depth).
// Устройство - по мысли пользователя для воды мувимейкера (X-Ray): одна доля воды от мелкого дна до края наката, под
// ней слои мокрого песка; код свой. Памяти нет: набеги - функция времени, поэтому «когда вода отсюда ушла» считается в
// точке для четырёх последних волн, и мокрое сохнет само.
//   - набеги - те же, что у воды: волны, дошедшие до уреза (SurfZone.swash: взбег Стокдона 2006, баллистика по склону),
//     срезы линии прибоя и карта «точка -> срез» приходят из SurfZone через TerraTerrain.set_shore;
//   - где прибоя нет (тихий берег, подветренная сторона, вдали) - слабый плеск terra_shore_calm;
//   - узор волн - наклоны каскадов FFT моря, пена - рисунок пены моря: на плёнке тот же узор, что на воде.
// Подключается из terra_states.gdshaderinc (нужны terra_st_noise, terra_st_fade, terra_cam). Копия часов набега на GDScript -
// TerraShoreLink.front (тесты).

uniform bool terra_shore_on = false;           // море есть и передало берег (иначе - прежняя мокрая полоса 0.3 м)
uniform float terra_shore_time = 0.0;          // время моря, с
uniform float terra_shore_reach = 0.3;         // выше этого, м над морем, вода и сырость не достают
uniform bool terra_shore_surf = false;         // есть срезы прибоя
// срезы, 3 строки: (период с, фаза прихода наката, H у линии м, уклон пляжа), (место вдоль берега м, фаза высоты
// волны, задержка наката с, связан со следующим), (хаос, вес конца куска, -, -)
uniform sampler2D terra_shore_sec : filter_nearest, repeat_disable;
uniform sampler2D terra_shore_map : filter_nearest, repeat_disable;   // дробный номер среза + 1 у систем волн 0 и 1
uniform vec4 terra_shore_rect = vec4(0.0, 0.0, 1.0, 1.0);             // начало x, z, размер м, точек карты
uniform vec4 terra_shore_calm = vec4(0.0, 4.0, 0.0, 0.0);             // плеск без прибоя: высота волны м, период с
uniform sampler2DArray terra_shore_wave : filter_linear_mipmap, repeat_enable;   // наклоны каскадов моря (OceanFFT)
uniform vec4 terra_shore_tile = vec4(23.0, 5.3, 0.0, 0.0);            // плитки каскадов 2 и 3 м, есть ли они
uniform sampler2D terra_shore_foam_tex : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform vec3 terra_shore_absorb = vec3(0.42, 0.11, 0.075);            // ослабление света водой, 1/м
uniform vec3 terra_shore_foam_col = vec3(0.82, 0.87, 0.9);

const float TERRA_SHORE_G = 9.81;
const int TERRA_SHORE_WAVES = 4;               // набегов в памяти: текущий и три прежних
const float TERRA_SHORE_FILM_T = 5.0;          // с: за сколько плёнка воды уходит в песок (ДОПУЩЕНИЕ, как в мувимейкере)
const float TERRA_SHORE_RUN_MAX = 1.6;         // м: SurfZone.RUNUP_MAX
const float TERRA_SHORE_TONGUE = 0.35;         // доля взбега: языки дальше ровной кромки не больше (ДОПУЩЕНИЕ)
const float TERRA_SHORE_CAP = 0.1;             // м: на столько вода поднимается по песку сама (ДОПУЩЕНИЕ)

struct TerraShore {
	float sheet;    // вода есть сейчас: 1 под набежавшей волной, у края сходит на нет
	float depth;    // ...её слой, м
	float film;     // плёнка: под водой и сразу за ней 1, тает за несколько секунд
	float wet;      // мокрая земля
	float foam;     // пена: кромка волны, кружево за ней, нитка на верхней границе
};

// взбег м волны высотой h периодом t на пляже уклона b - SurfZone.runup
float terra_shore_runup(float h, float t, float b) {
	float hl = h * TERRA_SHORE_G * t * t / 6.2831853;
	return min(1.1 * (0.35 * b * sqrt(hl) + 0.5 * sqrt(hl * (0.563 * b * b + 0.004))), TERRA_SHORE_RUN_MAX);
}

// множитель высоты волны n (наборы волн) - SurfZone.wave_scale и amp
float terra_shore_amp(float n, float along, float t, float pk) {
	float blk_n = max(floor(45.0 / max(t, 1.0) + 0.5), 7.0);
	float blk = floor(n / blk_n);
	float hb = fract(sin(mod(blk, 1000.0) * 78.233 + 1.31) * 43758.5453);
	float r = n - blk * blk_n - floor(hb * (blk_n - 5.0));
	float sc = 0.85;
	if (r >= 0.0 && r < 4.0) {
		sc = r < 1.0 ? 1.0 : (r < 2.0 ? 1.08 : (r < 3.0 ? 1.15 : 1.04));
	} else if (r >= 4.0 && r < 6.0) {
		sc = 0.7;
	}
	float h = fract(sin(mod(n, 1000.0) * 12.9898) * 43758.5453);
	return clamp(sc * (0.95 + 0.1 * h) * (1.0 + 0.05 * sin(along + 1.7 * n)) * (1.0 + 0.1 * pk), 0.55, 1.15);
}

// пики вдоль берега - SurfZone.peak
float terra_shore_peak(float a, float tt) {
	return 0.6 * sin(a * 0.035 + tt * 0.031 + 0.7 * sin(a * 0.011)) + 0.4 * sin(a * 0.09 - tt * 0.047 + 1.9);
}

// (дробный номер среза + 1 (0 - нет) - surf_map_u, доля точек карты вокруг со срезом: у края полосы - к нулю)
vec2 terra_shore_u(vec2 p, int ch) {
	vec2 g = (p - terra_shore_rect.xy) / terra_shore_rect.z * terra_shore_rect.w - 0.5;
	ivec2 i0 = ivec2(floor(g));
	vec2 fr = g - vec2(i0);
	ivec2 mx = ivec2(int(terra_shore_rect.w) - 1);
	vec2 mc = texelFetch(terra_shore_map, clamp(i0 + ivec2(step(vec2(0.5), fr)), ivec2(0), mx), 0).rg;
	float uc = ch == 0 ? mc.x : mc.y;
	if (uc < 0.5) {
		return vec2(0.0);
	}
	float acc = 0.0;
	float sum = 0.0;
	for (int k = 0; k < 4; k++) {
		ivec2 o = ivec2(k & 1, k >> 1);
		vec2 mv = texelFetch(terra_shore_map, clamp(i0 + o, ivec2(0), mx), 0).rg;
		float v = ch == 0 ? mv.x : mv.y;
		if (v > 0.5 && abs(v - uc) <= 2.5) {
			float w = (o.x == 1 ? fr.x : 1.0 - fr.x) * (o.y == 1 ? fr.y : 1.0 - fr.y);
			acc += v * w;
			sum += w;
		}
	}
	return vec2(sum > 1e-6 ? acc / sum : uc, sum);
}

// Четыре последних набега: psi - фаза наката (целая часть - номер волны), hw - высота волны у линии, sh - уклон,
// along, a - место вдоль берега, k_foam - сколько пены, cov - вес полосы прибоя здесь; r - место от камеры, z - высота земли над морем.
void terra_shore_waves(float psi, float t_per, float hw, float sh, float along, float pk, float k_foam, float cov, vec3 r, float z, float px, inout TerraShore o) {
	float n0 = floor(psi);
	float ts0 = (psi - n0) * t_per;
	float rm = terra_shore_runup(hw, t_per, sh);
	float lobe = clamp(2.5 * rm / sh, 1.0, 12.0);          // м: языки шириной в пару размахов (ДОПУЩЕНИЕ)
	for (int k = 0; k < TERRA_SHORE_WAVES; k++) {
		float n = n0 - float(k);
		float run = terra_shore_runup(hw * terra_shore_amp(n, along, t_per, pk), t_per, sh);
		if (run < 0.02) {
			continue;
		}
		float td = min(2.0 * sqrt(2.0 * TERRA_SHORE_G * run) / (TERRA_SHORE_G * sh), 0.75 * t_per);
		// языки: у каждой волны свои; не ближе ровной кромки, по которой взбегает вода моря
		vec3 own = vec3(37.0 * mod(n, 23.0), 0.0, 53.0 * mod(n, 19.0));
		float ton = 0.7 * terra_st_fade(r.xz + own.xz, exp2(floor(log2(lobe))), px) + 0.3 * terra_st_fade(r.xz + own.zx, 0.5, px);
		float top = run * (1.0 + TERRA_SHORE_TONGUE * ton);
		float ts = ts0 + float(k) * t_per;
		float q = clamp(1.0 - max(z, 0.0) / top, 0.0, 1.0);
		float left = 0.5 * (1.0 + sqrt(q)) * td;            // вода отсюда ушла, с от начала набега
		float over = top - z;
		float soft = 0.004 + 0.12 * top;                    // край мокрого - не черта
		if (k == 0 && ts < td) {
			float ph = ts / td;
			float zt = top * (1.0 - (1.0 - 2.0 * ph) * (1.0 - 2.0 * ph));
			float lap = (0.01 + 0.3 * zt) * (0.6 + 0.8 * terra_st_fade(r.xz + own.zx, 0.25, px));
			float s = (1.0 - smoothstep(-0.35 * lap, lap, z - zt)) * smoothstep(0.0, 0.06, ph);
			o.sheet = max(o.sheet, s);
			o.depth = max(o.depth, min(0.3 * max(zt - z, 0.0), 0.5) * mix(1.0, 0.45, ph));
			o.film = max(o.film, s);
			// пена: у самой кромки гуще, за ней - кружево
			float back = (zt - z) / sh;                      // м от края по склону
			float edge = back > 0.0 ? exp(-back / 0.35) : exp(back / 0.05);
			float lace = back > 0.0 ? 0.36 * exp(-back / 2.0) : 0.0;
			o.foam = max(o.foam, max(edge * (ph < 0.5 ? 0.9 : 0.6), lace) * smoothstep(0.0, 0.08, ph) * (1.0 - smoothstep(0.85, 1.0, ph)) * k_foam);
		}
		float age = ts - left;
		if (age > 0.0) {
			o.film = max(o.film, exp(-age / TERRA_SHORE_FILM_T) * smoothstep(0.0, soft, over));
			// нитка пены там, докуда волна дошла
			float line_ = exp(-abs(over) / sh / (over > 0.0 ? 0.06 : 0.025)) * exp(-age / 3.0);
			o.foam = max(o.foam, 0.35 * line_ * k_foam);
		}
	}
	// мокрое держится, пока волны достают: выше самой большой - кайма, куда вода поднимается по песку сама
	float high = rm * (1.0 + TERRA_SHORE_TONGUE);
	float ragged = z * (1.0 + 0.5 * (terra_st_fade(r.xz, 1.0, px) - 0.5) + 0.25 * (terra_st_fade(r.xz, 0.25, px) - 0.5));
	o.wet = max(o.wet, cov - cov * 0.4 * smoothstep(0.75 * high, high, ragged) - cov * 0.6 * smoothstep(high, 1.25 * high + TERRA_SHORE_CAP, ragged));
}

// r - место от камеры, z - высота земли над морем м, ng - нормаль, px - размер пикселя м
TerraShore terra_shore(vec3 r, float z, vec3 ng, float px) {
	TerraShore o;
	o.sheet = 0.0;
	o.depth = 0.0;
	o.film = 0.0;
	o.wet = 0.0;
	o.foam = 0.0;
	if (z > terra_shore_reach) {
		return o;
	}
	if (z < -0.6) {
		o.wet = 1.0;
		return o;
	}
	vec2 p = r.xz + terra_cam.xz;
	// тихий плеск: где-то раньше, где-то позже (ДОПУЩЕНИЕ: сдвиг фазы пятнами 16 м)
	float sh0 = clamp(length(ng.xz) / max(ng.y, 0.1), 0.04, 0.3);
	float psi0 = terra_shore_time / terra_shore_calm.y + 2.5 * terra_st_noise(r.xz, 16.0);
	terra_shore_waves(psi0, terra_shore_calm.y, terra_shore_calm.x, sh0, 0.0, 0.0, 0.25, 1.0, r, z, px, o);
	if (terra_shore_surf) {
		vec2 u = (p - terra_shore_rect.xy) / terra_shore_rect.z;
		if (u.x > 0.0 && u.y > 0.0 && u.x < 1.0 && u.y < 1.0) {
			for (int c = 0; c < 2; c++) {
				vec2 ic = terra_shore_u(p, c);
				float idx = ic.x;
				if (idx < 0.5) {
					continue;
				}
				int s = int(floor(idx - 1.0));
				vec4 a0 = texelFetch(terra_shore_sec, ivec2(s, 0), 0);
				vec4 a1 = texelFetch(terra_shore_sec, ivec2(s, 1), 0);
				float w = a1.w > 0.5 ? clamp(idx - 1.0 - float(s), 0.0, 1.0) : 0.0;
				if (w > 0.0) {
					a0 = mix(a0, texelFetch(terra_shore_sec, ivec2(s + 1, 0), 0), w);
					a1 = mix(a1, texelFetch(terra_shore_sec, ivec2(s + 1, 1), 0), w);
				}
				float t = terra_shore_time;
				float pk = terra_shore_peak(a1.x, t / a0.x);
				float psi = (t - a1.z) / a0.x - a0.y + 0.1 * terra_shore_peak(a1.x, (t - a1.z) / a0.x);
				terra_shore_waves(psi, a0.x, a0.z, a0.w, a1.y, pk, 1.0, smoothstep(0.3, 1.0, ic.y), r, z, px, o);
			}
		}
	}
	// ниже уреза землю закрывает море: плёнка и пена - его
	float up = smoothstep(-0.25, 0.0, z);
	o.film = max(o.film, 1.0 - smoothstep(0.0, 0.02, z)) * up;
	o.sheet *= up;
	o.foam *= up;
	return o;
}

// Вода поверх мокрой земли: слой, узор волн моря, пена.
void terra_shore_draw(TerraShore o, vec3 r, float px, vec3 ng, inout vec3 col, inout float rough, inout float ao, inout float spec, inout vec3 n) {
	if (o.film < 0.004 && o.foam < 0.004) {
		return;
	}
	vec2 p = r.xz + terra_cam.xz;
	vec2 sl = vec2(0.0);
	if (terra_shore_tile.z > 0.5) {
		sl = texture(terra_shore_wave, vec3(p / terra_shore_tile.x, 2.0)).rg + texture(terra_shore_wave, vec3(p / terra_shore_tile.y, 3.0)).rg;
	}
	// под водой - узор волн целиком, на плёнке - слабый: её держит песок (ДОПУЩЕНИЕ: 0.2)
	float k = mix(0.2, 0.7, o.sheet);
	vec3 nw = normalize(ng / max(ng.y, 0.2) - vec3(sl.x, 0.0, sl.y) * k);
	float f = o.film;
	col *= mix(vec3(1.0), exp(-terra_shore_absorb * 2.5 * (o.depth + 0.02)), o.sheet);
	n = normalize(mix(n, nw, f));
	// неровный песок под плёнкой дробит отражение; под водой оно чистое; рябь мельче пикселя - в шероховатость
	rough = mix(rough, mix(0.22, 0.07, o.sheet) + 0.1 * smoothstep(0.02, 0.5, px), f);
	spec = mix(spec, 0.3536, f);          // F0 воды 0.02
	ao = mix(ao, 1.0, f);
	if (o.foam > 0.004) {
		// порог по рисунку пены моря: густая - пятном, редкая - сеткой нитей
		vec2 q = r.xz + terra_state_org;
		float h = 0.6 * texture(terra_shore_foam_tex, q / 2.56).r + 0.4 * texture(terra_shore_foam_tex, q / 0.64 + vec2(0.37)).r;
		float far_k = smoothstep(0.03, 0.15, px);
		float cv = mix(smoothstep(1.0 - o.foam, 1.12 - o.foam, h + 0.06), o.foam, far_k) * step(0.01, o.foam);
		col = mix(col, terra_shore_foam_col, cv * 0.9);
		rough = mix(rough, 0.6, cv);
		n = normalize(mix(n, ng, 0.5 * cv));
	}
}
