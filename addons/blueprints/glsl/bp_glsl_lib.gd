@tool
class_name BpGlslLib
extends RefCounted
## Библиотека функций GLSL, общая для графов-шейдеров: узел просит функцию по имени (`c.use("fbm")`),
## компилятор вставляет каждую один раз, зависимости раньше. Тексты функций - из blueprintsjs
## packages/webgl/src/glsl-lib.ts (MIT) без изменений; файл создан скриптом, не править руками.

const HELPERS := {
	"hash13": {
		"deps": [],
		"code": "float bp_hash13(vec3 p) {\n  p = fract(p * 0.1031);\n  p += dot(p, p.zyx + 31.32);\n  return fract((p.x + p.y) * p.z);\n}",
	},
	"hash33": {
		"deps": [],
		"code": "vec3 bp_hash33(vec3 p) {\n  p = fract(p * vec3(0.1031, 0.1030, 0.0973));\n  p += dot(p, p.yxz + 33.33);\n  return fract((p.xxy + p.yxx) * p.zyx);\n}",
	},
	"vnoise": {
		"deps": ["hash13"],
		"code": "float bp_vnoise(vec3 p) {\n  vec3 i = floor(p);\n  vec3 f = fract(p);\n  f = f * f * (3.0 - 2.0 * f);\n  float a = mix(bp_hash13(i), bp_hash13(i + vec3(1.0, 0.0, 0.0)), f.x);\n  float b = mix(bp_hash13(i + vec3(0.0, 1.0, 0.0)), bp_hash13(i + vec3(1.0, 1.0, 0.0)), f.x);\n  float c = mix(bp_hash13(i + vec3(0.0, 0.0, 1.0)), bp_hash13(i + vec3(1.0, 0.0, 1.0)), f.x);\n  float d = mix(bp_hash13(i + vec3(0.0, 1.0, 1.0)), bp_hash13(i + vec3(1.0, 1.0, 1.0)), f.x);\n  return mix(mix(a, b, f.y), mix(c, d, f.y), f.z);\n}",
	},
	"fbm": {
		"deps": ["vnoise"],
		"code": "float bp_fbm(vec3 p, float detail, float rough) {\n  float sum = 0.0;\n  float amp = 1.0;\n  float norm = 0.0;\n  float freq = 1.0;\n  float oct = clamp(detail, 0.0, 8.0) + 1.0;\n  for (int i = 0; i < 9; i++) {\n    float w = clamp(oct - float(i), 0.0, 1.0);\n    if (w <= 0.0) break;\n    sum += w * amp * bp_vnoise(p * freq);\n    norm += w * amp;\n    amp *= rough;\n    freq *= 2.0;\n  }\n  return sum / max(norm, 0.00001);\n}",
	},
	"voronoi": {
		"deps": ["hash33"],
		"code": "vec4 bp_voronoi(vec3 p, float rnd) {\n  vec3 g = floor(p);\n  vec3 f = fract(p);\n  float best = 8.0;\n  vec3 cell = vec3(0.0);\n  for (int z = -1; z <= 1; z++) {\n    for (int y = -1; y <= 1; y++) {\n      for (int x = -1; x <= 1; x++) {\n        vec3 o = vec3(float(x), float(y), float(z));\n        vec3 h = bp_hash33(g + o);\n        vec3 d = o + mix(vec3(0.5), h, rnd) - f;\n        float dist = length(d);\n        if (dist < best) {\n          best = dist;\n          cell = bp_hash33(g + o + 7.7);\n        }\n      }\n    }\n  }\n  return vec4(best, cell);\n}",
	},
	"checker": {
		"deps": [],
		"code": "float bp_checker(vec3 p) {\n  vec3 q = floor(p);\n  return mod(q.x + q.y + q.z, 2.0);\n}",
	},
	"fresnel": {
		"deps": [],
		"code": "float bp_fresnel(float ior, vec3 n, vec3 v) {\n  float f0 = (1.0 - ior) / (1.0 + ior);\n  f0 *= f0;\n  float c = clamp(1.0 - max(dot(normalize(n), normalize(v)), 0.0), 0.0, 1.0);\n  return f0 + (1.0 - f0) * pow(c, 5.0);\n}",
	},
	"normalmap": {
		"deps": [],
		"code": "vec3 bp_normalmap(vec3 tn, float strength, vec3 n, vec3 p, vec2 uv) {\n  vec3 dp1 = dFdx(p);\n  vec3 dp2 = dFdy(p);\n  vec2 duv1 = dFdx(uv);\n  vec2 duv2 = dFdy(uv);\n  vec3 dp2perp = cross(dp2, n);\n  vec3 dp1perp = cross(n, dp1);\n  vec3 T = dp2perp * duv1.x + dp1perp * duv2.x;\n  vec3 B = dp2perp * duv1.y + dp1perp * duv2.y;\n  float invmax = inversesqrt(max(max(dot(T, T), dot(B, B)), 0.0000001));\n  vec3 t = tn * 2.0 - 1.0;\n  t.xy *= strength;\n  return normalize(t.x * (T * invmax) + t.y * (B * invmax) + t.z * n);\n}",
	},
	"bump": {
		"deps": [],
		"code": "vec3 bp_bump(float h, float strength, vec3 n, vec3 p) {\n  vec3 dpdx = dFdx(p);\n  vec3 dpdy = dFdy(p);\n  float dhdx = dFdx(h);\n  float dhdy = dFdy(h);\n  vec3 r1 = cross(dpdy, n);\n  vec3 r2 = cross(n, dpdx);\n  float det = dot(dpdx, r1);\n  vec3 grad = sign(det) * (dhdx * r1 + dhdy * r2);\n  return normalize(abs(det) * n - strength * grad);\n}",
	},
	"maprange": {
		"deps": [],
		"code": "float bp_maprange(float v, float a, float b, float c, float d) {\n  float t = (b - a) != 0.0 ? (v - a) / (b - a) : 0.0;\n  return c + t * (d - c);\n}",
	},
	"tendrils": {
		"deps": [],
		"code": "float bp_th(float n) {\n  return fract(sin(n * 43.1 + 17.3) * 43758.5453);\n}\n\nfloat bp_tendril_growth(float id, float t, vec4 flow, vec3 ph) {\n  float phase = fract(t * flow.w + bp_th(id * 3.71));\n  float gEnd = ph.x;\n  float hEnd = gEnd + ph.y;\n  float rEnd = hEnd + ph.z;\n  if (phase < gEnd) return smoothstep(0.0, 1.0, phase / gEnd);\n  if (phase < hEnd) return 1.0;\n  if (phase < rEnd) return 1.0 - smoothstep(0.0, 1.0, (phase - hEnd) / ph.z);\n  return 0.0;\n}\n\nvec3 bp_tendril_point(float id, float u, float growth, float t, vec4 flow) {\n  vec3 seed = vec3(0.15 + bp_th(id * 1.17) * 0.7, 0.02, 0.15 + bp_th(id * 2.31 + 9.1) * 0.7);\n  float freq = flow.y * (0.6 + bp_th(id * 4.19) * 0.8);\n  float phase = bp_th(id * 5.53) * 6.28318;\n  float spd = flow.z * (0.7 + bp_th(id * 7.11) * 0.6);\n  float a1 = u * freq + phase + t * spd;\n  float a2 = u * freq * 1.2 + phase + t * spd * 0.9;\n  float a3 = u * freq * 2.3 + t * spd * 1.7 + bp_th(id * 8.23) * 6.28;\n  float a4 = u * freq * 1.9 + t * spd * 1.3 + bp_th(id * 9.17) * 6.28;\n  float xOff = flow.x * (sin(a1) + 0.35 * sin(a3)) * u;\n  float zOff = flow.x * (cos(a2) + 0.35 * cos(a4)) * u;\n  return vec3(seed.x + xOff, seed.y + u * growth * (1.0 - seed.y - 0.01), seed.z + zOff);\n}\n\nfloat bp_ray_sphere(vec3 ro, vec3 rd, vec3 c, float r) {\n  vec3 oc = ro - c;\n  float b = dot(oc, rd);\n  float det = b * b - dot(oc, oc) + r * r;\n  if (det < 0.0) return -1.0;\n  float t = -b - sqrt(det);\n  return t > 0.0 ? t : -1.0;\n}\n\nfloat bp_sphere_shadow(vec3 p, vec3 L, vec3 c, float r, float strength, float soft) {\n  vec3 oc = p - c;\n  float b = dot(oc, L);\n  if (b > 0.0) return 1.0;\n  float d = sqrt(max(0.0, dot(oc, oc) - b * b));\n  return mix(1.0 - strength, 1.0, smoothstep(r * 0.25, r * (1.0 + 1.2 * soft), d));\n}\n\nvec3 bp_tendril_trace(vec3 ro, vec3 rd, vec3 L, float t, vec4 geo, vec4 flow, vec3 ph, vec4 wall, vec2 tsh, vec3 shp,\n                      vec3 wallCol, vec3 wallShadowCol, vec3 colA, vec3 colB,\n                      out float hitWall, out vec3 wallPos, out vec3 wallN) {\n  vec3 inv = 1.0 / rd;\n  vec3 tFv = max(-ro * inv, (1.0 - ro) * inv);\n  float tFar = min(min(tFv.x, tFv.y), tFv.z);\n  vec3 n0;\n  if (tFv.x <= tFv.y && tFv.x <= tFv.z) n0 = vec3(-sign(rd.x), 0.0, 0.0);\n  else if (tFv.y <= tFv.z) n0 = vec3(0.0, -sign(rd.y), 0.0);\n  else n0 = vec3(0.0, 0.0, -sign(rd.z));\n  vec3 wp = ro + rd * tFar;\n\n  float tNearest = tFar;\n  float hitId = -1.0;\n  float hitU = 0.0;\n  vec3 hitC = vec3(0.0);\n  float shadow = 1.0;\n  int count = int(geo.x);\n  for (int i = 0; i < 16; i++) {\n    if (i >= count) break;\n    float fi = float(i);\n    float growth = bp_tendril_growth(fi, t, flow, ph);\n    if (growth <= 0.002) continue;\n    for (int j = 0; j < 28; j++) {\n      float u = float(j) / 27.0;\n      if (u > growth) break;\n      vec3 c = bp_tendril_point(fi, u, growth, t, flow);\n      float r = mix(geo.y, geo.z, u);\n      float ts = bp_ray_sphere(ro, rd, c, r);\n      if (ts > 0.0 && ts < tNearest) {\n        tNearest = ts;\n        hitId = fi;\n        hitU = u;\n        hitC = c;\n      }\n      shadow *= bp_sphere_shadow(wp, L, c, r * shp.z, shp.x, shp.y);\n    }\n  }\n\n  hitWall = 0.0;\n  wallPos = vec3(0.0);\n  wallN = vec3(0.0);\n  if (hitId >= 0.0) {\n    vec3 p = ro + rd * tNearest;\n    vec3 n = normalize(p - hitC);\n    float diff = max(dot(n, L), 0.0);\n    float spec = pow(max(dot(n, normalize(L - rd)), 0.0), 48.0) * tsh.x;\n    float rim = pow(1.0 - max(dot(n, -rd), 0.0), 2.5) * tsh.y;\n    vec3 tcol = mix(colA, colB, bp_th(hitId * 13.17)) * mix(0.85, 1.1, hitU);\n    return tcol * (wall.x * 0.8 + diff) + vec3(spec) + tcol * rim;\n  }\n  vec3 lit = wallCol * (wall.x + max(dot(n0, L), 0.0) * wall.y);\n  vec3 absN = abs(n0);\n  vec3 dFaces = min(wp, 1.0 - wp) * (1.0 - absN) + absN;\n  float ao = mix(1.0, smoothstep(0.0, 0.15, min(min(dFaces.x, dFaces.y), dFaces.z)), wall.w);\n  hitWall = 1.0;\n  wallPos = wp;\n  wallN = n0;\n  return mix(wallShadowCol, lit, shadow) * ao;\n}\n\nvec3 bp_tendril_room(vec3 ro, vec3 rd, vec3 L, float t, vec4 geo, vec4 flow, vec3 ph, vec4 wall, vec2 tsh, vec3 shp,\n                     vec3 wallCol, vec3 wallShadowCol, vec3 colA, vec3 colB) {\n  float hw;\n  vec3 wp;\n  vec3 wn;\n  vec3 col = bp_tendril_trace(ro, rd, L, t, geo, flow, ph, wall, tsh, shp, wallCol, wallShadowCol, colA, colB, hw, wp, wn);\n  if (hw > 0.5 && wall.z > 0.0) {\n    float hw2;\n    vec3 wp2;\n    vec3 wn2;\n    vec3 refl = bp_tendril_trace(wp + wn * 0.001, reflect(rd, wn), L, t, geo, flow, ph, wall, tsh, shp, wallCol, wallShadowCol, colA, colB, hw2, wp2, wn2);\n    col = mix(col, refl, wall.z);\n  }\n  return col;\n}",
	},
	"rain": {
		"deps": [],
		"code": "float bp_rain_h(float n) {\n  return fract(sin(n * 127.1 + 0.73) * 43758.5453);\n}\n\nfloat bp_rain_h2(vec2 p) {\n  return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);\n}\n\nfloat bp_rain_path(float y, float a, float b) {\n  return 0.2 * sin(y * 2.3 + a) + 0.08 * sin(y * 5.1 + b);\n}\n\nvec4 bp_rain_slide(vec2 p, float t, float amount, float seed) {\n  float col = floor(p.x);\n  float h1 = bp_rain_h(col + seed);\n  float h2 = bp_rain_h(col * 1.71 + seed + 3.1);\n  float h3 = bp_rain_h(col * 2.37 + seed + 7.7);\n  float period = 1.6 + h1 * 2.4;\n  float yy = p.y + t * (0.25 + h2 * 0.5) + h3 * period;\n  float row = floor(yy / period);\n  float hr = bp_rain_h2(vec2(col, row) + seed);\n  if (hr > amount) return vec4(0.0);\n  float ly = yy - row * period;\n  float cy = period * 0.25;\n  float a = hr * 31.0;\n  float b = h1 * 17.0;\n  float lx = fract(p.x) - 0.5;\n  float r = 0.16 + 0.08 * hr;\n  vec2 d = vec2(lx - bp_rain_path(p.y - (ly - cy), a, b), (ly - cy) * 0.85);\n  float mask = smoothstep(r, r * 0.55, length(d));\n  float tr = (ly - cy) / (period * 0.6);\n  float inTrail = step(0.0, tr) * step(tr, 1.0);\n  float sp = 0.28;\n  float tcell = floor(p.y / sp);\n  vec2 td = vec2(lx - bp_rain_path((tcell + 0.5) * sp, a, b), (fract(p.y / sp) - 0.5) * sp);\n  float ts = r * (0.25 + 0.35 * bp_rain_h2(vec2(col, tcell) + seed)) * (1.0 - tr);\n  float tmask = ts > 0.002 ? smoothstep(ts, ts * 0.5, length(td)) * inTrail * step(0.3, bp_rain_h2(vec2(tcell, col) + seed + 5.0)) : 0.0;\n  float trail = smoothstep(r * 1.2, r * 0.4, abs(lx - bp_rain_path(p.y, a, b))) * inTrail * (1.0 - tr * 0.6);\n  if (mask >= tmask) return vec4(d / r, mask, trail);\n  return vec4(td / max(ts, 0.001), tmask, trail);\n}\n\nvec3 bp_rain_static(vec2 p, float t, float amount, float seed) {\n  vec2 id = floor(p);\n  vec2 f = fract(p) - 0.5;\n  vec3 h = vec3(bp_rain_h2(id + seed), bp_rain_h2(id * 1.3 + seed + 4.1), bp_rain_h2(id * 0.7 + seed + 9.3));\n  vec2 c = (h.xy - 0.5) * 0.6;\n  float life = fract(t * (0.05 + 0.1 * h.z) + h.x);\n  float r = (0.1 + 0.22 * h.y) * smoothstep(0.0, 0.05, life) * smoothstep(1.0, 0.6, life) * step(h.z, amount * 0.75);\n  vec2 d = f - c;\n  if (r < 0.002) return vec3(0.0);\n  return vec3(d / r, smoothstep(r, r * 0.5, length(d)));\n}\n\nvec4 bp_rain(vec2 uv, float t, float amount, float size, float aspect, float radial) {\n  float scale = 6.0 / max(size, 0.05);\n  vec2 q;\n  vec2 tangent = vec2(1.0, 0.0);\n  vec2 up = vec2(0.0, 1.0);\n  if (radial > 0.5) {\n    vec2 c = (uv - 0.5) * vec2(aspect, 1.0);\n    float r = max(length(c), 0.0001);\n    q = vec2(atan(c.y, c.x) / 6.2831853 * floor(scale * 4.0), -r * scale * 1.5);\n    up = -c / r;\n    tangent = vec2(-c.y, c.x) / r;\n  } else {\n    q = vec2(uv.x * aspect, uv.y) * scale;\n  }\n  vec4 s1 = bp_rain_slide(q, t, amount * 0.85, 0.0);\n  vec4 s2 = bp_rain_slide(q * vec2(2.0, 1.7), t * 1.1, amount * 0.7, 11.3);\n  vec3 st = bp_rain_static(q * vec2(1.5, 1.5), t, amount, 3.7);\n  vec3 st2 = bp_rain_static(q * vec2(4.0, 4.0), t * 1.3, amount, 8.1);\n  if (st2.z > st.z) st = st2;\n  float trail = max(s1.w, s2.w);\n  float m = st.z * (1.0 - trail);\n  vec2 n = st.xy * m;\n  if (s2.z > m) {\n    m = s2.z;\n    n = s2.xy * s2.z;\n  }\n  if (s1.z > m) {\n    m = s1.z;\n    n = s1.xy * s1.z;\n  }\n  return vec4(n.x * tangent + n.y * up, m, trail);\n}",
	},
	"umbrella": {
		"deps": [],
		"code": "vec3 bp_umbrella(vec3 color, vec2 uv, float ribs, float aspect) {\n  vec2 dir = vec2(uv.x, 1.0 - uv.y) - 0.5;\n  dir.x *= aspect;\n  float dist = length(dir);\n  float ang = atan(dir.y, dir.x);\n  float sector = 6.2831853 / max(ribs, 1.0);\n  float secAng = mod(ang + sector * 0.5, sector) - sector * 0.5;\n  float ribIdx = floor((ang + 3.14159265) / sector);\n  float wobble = (sin(dist * 16.0 + ribIdx * 4.7) * 0.018 + sin(dist * 37.0 - ribIdx * 2.3) * 0.008) * dist;\n  secAng += wobble * smoothstep(0.0, 0.1, dist);\n  float screenDist = abs(secAng) * dist;\n  float ribW = mix(0.006, 0.0008, smoothstep(0.0, 0.55, dist));\n  float rib = (1.0 - smoothstep(ribW * 0.15, ribW, screenDist)) * (1.0 - smoothstep(0.55, 0.75, dist));\n  float highlight = rib * 0.06 * max(0.0, step(0.0, secAng) * 2.0 - 1.0);\n  float panelEdge = smoothstep(0.0, sector * 0.35 * max(0.01, dist), screenDist);\n  float panelShade = (1.0 - panelEdge * panelEdge) * 0.025 * smoothstep(0.03, 0.25, dist);\n  float panelTint = mod(ribIdx, 2.0) * 0.012 - 0.006;\n  float cap = (1.0 - smoothstep(0.008, 0.016, dist)) * 0.18;\n  float ring = max(0.0, 1.0 - abs(dist - 0.02) / 0.004) * 0.06;\n  float vig = smoothstep(0.05, 0.7, dist);\n  float darken = rib * 0.14 + panelShade + cap + ring + vig * vig * 0.14;\n  return color * (1.0 - darken) + vec3(highlight + panelTint);\n}",
	},
	"flame": {
		"deps": ["fbm"],
		"code": "vec4 bp_flame(vec2 uv, vec2 origin, float t, float intensity, float height, float width, float turb, float speed) {\n  float I = clamp(intensity, 0.0, 1.5);\n  float Ic = min(I, 1.0);\n  float h = max(height * mix(0.28, 1.0, Ic), 0.02);\n  float w = max(width * mix(2.4, 1.0, Ic), 0.02);\n  vec2 p = uv - origin;\n  float y = p.y / h;\n  float yc = clamp(y, 0.0, 1.0);\n  float sway = (bp_fbm(vec3(y * 1.3 - t * speed * 0.9, t * 0.45, 7.1), 2.0, 0.5) - 0.5) * 0.6 * w * yc;\n  float x = (p.x - sway) / w;\n  // rolling turbulence and vertical tongues, both rising\n  vec3 q = vec3(x * 2.2, y * 2.0 - t * speed * 2.0, t * 0.4);\n  float n = bp_fbm(q * 1.5, 4.0, 0.55) * 0.6 + bp_fbm(q * 3.4 + vec3(3.7, 0.0, 1.3), 3.0, 0.5) * 0.4;\n  float tongues = bp_fbm(vec3(x * mix(8.0, 3.2, Ic), y * 0.9 - t * speed * 1.5, t * 0.3 + 9.0), 3.0, 0.5);\n  // body: wide and round at the base, pointed at the top; flatter when the fire is low\n  float halfWidth = mix(1.0, 0.1, pow(yc, mix(0.9, 1.5, Ic)));\n  float body = 1.0 - abs(x) / halfWidth;\n  float breakup = turb * mix(1.6, 0.85, Ic);\n  float heat = body - (n - 0.38) * breakup * (0.5 + 1.2 * yc) - (tongues - 0.42) * breakup * (0.3 + 1.6 * yc) - max(y - 1.0, 0.0) * 1.6;\n  heat *= smoothstep(-0.025 - 0.04 * n, 0.012, p.y); // ragged base, a little way down between the logs\n  heat = max(heat, 0.0) * (0.6 + 0.6 * Ic) * smoothstep(0.0, 0.3, I); // almost only embers left at the very end\n  float flicker = 0.85 + 0.3 * bp_fbm(vec3(t * 3.1, 0.5, 2.3), 2.0, 0.5);\n  float glow = exp(-length(vec2(p.x / (w * 2.2), (p.y - h * 0.25) / (h * 1.1 + 0.05))) * 2.6) * (0.2 + 0.8 * Ic);\n  return vec4(heat, glow * flicker, flicker, 0.0);\n}",
	},
	"sparks": {
		"deps": ["hash13"],
		"code": "float bp_sparks(vec2 uv, vec2 origin, float t, float amount, float speed, float spread, float height) {\n  vec2 p = uv - origin;\n  float y = p.y / max(height, 0.01);\n  float cone = smoothstep(max(spread, 0.001) * (0.35 + y * 1.3), 0.0, abs(p.x)) * smoothstep(0.0, 0.06, p.y) * (1.0 - smoothstep(0.35, 1.0, y));\n  float m = 0.0;\n  for (int L = 0; L < 3; L++) {\n    float fl = float(L);\n    float sc = 22.0 + fl * 11.0;\n    vec2 g = vec2(p.x * sc, (p.y - t * speed * (0.55 + 0.22 * fl)) * sc);\n    g.x += sin(g.y * 0.3 + fl * 3.0 + t * 1.3) * 0.7;\n    vec2 id = floor(g);\n    vec2 f = fract(g) - 0.5;\n    float h = bp_hash13(vec3(id, fl * 7.0 + 1.0));\n    if (h > clamp(amount, 0.0, 1.0) * 0.3) continue;\n    vec2 c = (vec2(bp_hash13(vec3(id, 3.1 + fl)), bp_hash13(vec3(id, 5.7 + fl))) - 0.5) * 0.7;\n    vec2 d = f - c;\n    d.y *= 0.3;\n    float blink = 0.5 + 0.5 * sin(t * (5.0 + h * 40.0) + h * 60.0);\n    m += smoothstep(0.075, 0.0, length(d)) * (0.4 + 0.6 * blink);\n  }\n  return m * cone;\n}",
	},
	"smoke": {
		"deps": ["fbm"],
		"code": "float bp_smoke(vec2 uv, vec2 origin, float t, float density, float drift, float height, float width) {\n  vec2 p = uv - origin;\n  float y = max(p.y, 0.0) / max(height, 0.01);\n  float x = (p.x - drift * y * y * height) / (max(width, 0.01) * (0.45 + y * 1.4));\n  vec3 q = vec3(p.x * 3.0 - drift * t * 0.12, p.y * 2.2 - t * 0.22, t * 0.07);\n  float n = bp_fbm(q * 2.2, 5.0, 0.55);\n  float plume = exp(-x * x * 1.6) * smoothstep(0.02, 0.2, y) * (1.0 - smoothstep(0.65, 1.15, y));\n  return clamp(plume * smoothstep(0.32, 0.78, n) * density * 1.7, 0.0, 1.0);\n}",
	},
	"campground": {
		"deps": ["fbm"],
		"code": "vec4 bp_campground(vec2 uv, vec2 origin, float t, float intensity, float horizon, float radius, float logCount) {\n  float ground = smoothstep(horizon + 0.015, horizon - 0.015, uv.y);\n  vec2 d = (uv - origin) * vec2(1.0, 2.8);\n  // fine gritty soil: high frequency, foreshortened toward the horizon\n  float grit = bp_fbm(vec3(uv.x * 260.0, uv.y * 520.0, 0.0), 2.0, 0.5);\n  float light = exp(-length(d) / max(radius, 0.01) * 2.6) * (0.65 + 0.7 * grit);\n  float logs = 0.0;\n  for (int i = 0; i < 12; i++) {\n    float fi = float(i);\n    if (fi >= logCount) break;\n    float a = fi / max(logCount, 1.0) * 3.14159 + 0.3 + 0.35 * sin(fi * 2.3);\n    vec2 dir = vec2(cos(a), sin(a) * 0.3 - 0.12);\n    float len = 0.15 + 0.09 * fract(sin(fi * 12.9898) * 43758.5453);\n    vec2 c = origin + vec2(0.012 * sin(fi * 5.1), -0.015);\n    vec2 pa = uv - (c - dir * len);\n    vec2 ba = dir * 2.0 * len;\n    float k = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);\n    float r = 0.013 + 0.009 * fract(sin(fi * 7.77) * 1234.5);\n    logs = max(logs, smoothstep(r, r * 0.55, length(pa - ba * k)));\n  }\n  float e = bp_fbm(vec3(uv * vec2(55.0, 90.0), t * 0.7), 3.0, 0.6);\n  vec2 dn = (uv - origin) * vec2(1.0, 2.4) / max(radius * 0.38, 0.01);\n  float near = exp(-dot(dn, dn));\n  float embers = smoothstep(0.5, 0.78, e) * near * mix(0.3, 1.0, logs) * (0.35 + 0.65 * clamp(1.15 - intensity * 0.6, 0.0, 1.0)) * max(logs, ground);\n  return vec4(light * ground, embers, logs, ground);\n}",
	},
}


## Имена в порядке зависимостей. `table` - где искать (свой набор семейства поверх этого).
static func resolve(names: Array, table: Dictionary = HELPERS) -> Array:
	var out: Array = []
	var seen := {}
	for n in names:
		_visit(n, table, seen, out)
	return out


static func _visit(n: String, table: Dictionary, seen: Dictionary, out: Array) -> void:
	if seen.has(n):
		return
	seen[n] = true
	var h: Variant = table.get(n)
	if h == null:
		return
	for d in h.get("deps", []):
		_visit(d, table, seen, out)
	out.append(n)
