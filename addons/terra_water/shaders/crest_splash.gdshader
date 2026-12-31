shader_type spatial;
// W14 (2.5D): частицы падения языка и всплеска волны-убийцы - запись 2D MPM (tools/ocean/bake_crest_splash.py),
// сечение повторено вдоль гребня (CrestSplash): экземпляр = частица записи в своём срезе фронта. Время среза - как
// у языка W13 (rogue.gdshaderinc: начало на линии центра + |поперёк| / скорость обрушения), место - гребень 0
// пакета сейчас + смещение записи (в осях гребня). Билборд, вытянут по скорости (капли/клочья), мягкий, свет
// неба и солнца (на просвет ярче); невидимые - за камеру (вырождены).
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, shadows_disabled, fog_disabled;

uniform vec4 rogue_a = vec4(0.0);       // как в rogue.gdshaderinc: (ход x, z, k, omega)
uniform vec4 rogue_b = vec4(0.0);       // (центр пакета x, z, амплитуда, фаза)
uniform vec4 rogue_c = vec4(1.0, 1.0, 0.0, 0.0);   // (sigma_l, sigma_c, q, вкл)
uniform vec4 rogue_d = vec4(0.0);       // (начало записи W13, с игры; время записи на секунду игры; скорость вдоль гребня; сила)
uniform vec4 rogue_e = vec4(1.0, 1.0, 1.0, 0.0);   // (lambda в игре, ..., номер гребня)
uniform sampler2D splash_tex : filter_linear, repeat_disable;
uniform vec4 splash_p = vec4(0.8, 0.0667, 1.0, 1.0);  // (время записи первого кадра, шаг кадра, кадров, частиц)
uniform float ocean_time = 0.0;
uniform float sea_level = 0.0;
uniform vec3 tint : source_color = vec3(0.86, 0.9, 0.93);
uniform vec3 fx_sun_col = vec3(1.0);   // Terra: свет - от TerraOcean.light_params (не глобальная униформа)
uniform vec3 fx_amb_col = vec3(0.5, 0.55, 0.6);
uniform vec3 fx_sun_dir = vec3(0.3, 0.6, -0.75);
uniform mat4 ship_inv;           // мир -> оси судна (main.gd)
uniform vec4 ship_zone = vec4(0.0);     // W15: зона передачи в жидкость у судна (полуширина, полудлина, верх, вкл)

varying float v_alpha;

void vertex() {
	v_alpha = 0.0;
	vec4 cu = INSTANCE_CUSTOM;            // (частица, поперёк от центра, сдвиг вдоль, размер)
	vec2 dir = rogue_a.xy;
	float sc = cu.y;
	float tg = ocean_time - rogue_d.x - abs(sc) / max(rogue_d.z, 0.1);
	float f = (tg * rogue_d.y - splash_p.x) / splash_p.y;
	float lam = rogue_e.x;
	vec3 c = vec3(0.0, -1.0e6, 0.0);
	vec3 vel = vec3(0.0);
	if (rogue_c.w > 0.5 && rogue_d.w > 0.0 && f >= 0.0 && f <= splash_p.z - 1.0) {
		float u = (cu.x + 0.5) / splash_p.w;
		vec4 s = textureLod(splash_tex, vec2(u, (f + 0.5) / splash_p.z), 0.0);
		vec4 s1 = textureLod(splash_tex, vec2(u, (min(f + 1.0, splash_p.z - 1.0) + 0.5) / splash_p.z), 0.0);
		float s_crest = (1.5707963 + 6.2831853 * rogue_e.w + rogue_a.w * ocean_time - rogue_b.w) / rogue_a.z;
		vec2 perp = vec2(-dir.y, dir.x);
		vec2 xz = dir * (s_crest + s.x * lam + cu.z) + perp * (dot(rogue_b.xy, perp) + sc);
		c = vec3(xz.x, sea_level + s.y * lam * rogue_d.w, xz.y);
		// скорость в осях гребня за кадр записи + бег гребня: капля вытянута по скорости (смаз за ~1/30 с)
		vec2 dv = (s1.xy - s.xy) * lam / splash_p.y * rogue_d.y;     // м/с игры в осях гребня
		vel = vec3(dir.x, 0.0, dir.y) * (dv.x + rogue_a.w / rogue_a.z) + vec3(0.0, dv.y, 0.0);
		v_alpha = s.z * rogue_d.w * exp(-0.5 * sc * sc / (rogue_c.y * rogue_c.y * 0.36));
		// к концу записи - гаснет
		v_alpha *= 1.0 - smoothstep(splash_p.z - 4.0, splash_p.z - 1.0, f);
		// W15: у судна вода уже в жидкости MPM (CrestImpact) - частицы записи там не рисуются (иначе пролетают
		// сквозь борт, рубку и стёкла)
		if (ship_zone.w > 0.5) {
			vec3 lp = (ship_inv * vec4(c, 1.0)).xyz;
			vec3 q = vec3(abs(lp.x) - ship_zone.x, lp.y - ship_zone.z, abs(lp.z) - ship_zone.y);
			float out_d = max(q.x, max(q.y, q.z));        // > 0 - вне зоны
			v_alpha *= smoothstep(-1.0, 2.0, out_d);
		}
	}
	float size = lam / 260.0 * cu.w * (v_alpha > 0.002 ? 1.0 : 0.0);
	vec4 vc = VIEW_MATRIX * vec4(c, 1.0);
	// вытянуть по экранной скорости: ось x квада - вдоль скорости (длина ~ путь за 1/30 с), y - поперёк
	vec2 vv = (VIEW_MATRIX * vec4(vel, 0.0)).xy;
	float vl = length(vv);
	vec2 ax = vl > 1e-3 ? vv / vl : vec2(1.0, 0.0);
	vec2 ay = vec2(-ax.y, ax.x);
	float stretch = 1.0 + vl / 30.0 / max(size, 1e-3);
	vc.xy += ax * VERTEX.x * size * min(stretch, 6.0) + ay * VERTEX.y * size;
	POSITION = PROJECTION_MATRIX * vc;
	v_alpha /= sqrt(min(stretch, 6.0));          // смазанная капля прозрачнее
}

void fragment() {
	vec2 q = UV * 2.0 - 1.0;
	float a = exp(-3.0 * dot(q, q)) * v_alpha * 0.45;     // мягкая капля/клок пены
	if (a < 0.003) {
		discard;
	}
	// свет: небо + солнце, на просвет (против солнца) - ярче (капли рассеивают вперёд)
	vec3 vdir = normalize((INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz);
	float fwd = pow(max(dot(vdir, normalize(fx_sun_dir)), 0.0), 6.0);   // fx_sun_dir - к солнцу
	ALBEDO = tint * (fx_amb_col * 1.1 + fx_sun_col * (0.35 + 1.2 * fwd));
	ALPHA = a;
}
