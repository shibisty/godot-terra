extends SceneTree
## Снимки стенда для разбора (12.11): та же сцена, что «Игра» (Фудзи, настройки игрока), камера по списку видов набора,
## на каждый вид — подождать, пока мир и лес вокруг достроятся, и снять кадр. Кадры и index.txt (место, пояс флоры,
## высота камеры, кадр мс) — в user://shots/<набор>_<время>/ (на ПК: %APPDATA%\Godot\app_userdata\terrain\shots).
## ПК: shots.bat <набор> в папке проекта. Наборы — SETS ниже; вид:
##   {"name", "biome": id пояса флоры — самое близкое к игроку место, где пояс почти наверняка (≥ 0.9; нет — лучшее),
##    "h": высота глаз над землёй, "pitch": наклон взгляда °, "look": "up" — вверх по склону / "down" / "across",
##    "dist": от игрока ищем не дальше (м), "skip": пропустить ближайших найденных мест (другое место того же пояса),
##    "species": вид яруса трав — камера в 1.5 м от его места (правила флоры, поиск 30 м вокруг места пояса)}
##   или {"name", "player": true, "yaw": поворот от направления на вершину °, "h", "pitch"} — от места игрока.

const SETS := {
	# DC1.1: покров у земли — щебень, подушки мха, кочки (claude/decima_look_plan.md)
	"cover": [
		{"name": "conifer_eye", "biome": "conifer", "h": 1.7, "pitch": -14.0, "look": "up"},
		{"name": "conifer_close", "biome": "conifer", "h": 1.7, "pitch": -55.0, "look": "across"},
		# 13.11: разбор «одни листья вплотную» в хвойном поясе — то же место сверху и в обратную сторону
		{"name": "conifer_above", "biome": "conifer", "h": 6.0, "pitch": -70.0, "look": "up"},
		{"name": "conifer_back", "biome": "conifer", "h": 1.7, "pitch": -14.0, "look": "down"},
		{"name": "conifer_away", "biome": "conifer", "h": 1.7, "pitch": -14.0, "look": "up", "player_away": 60.0},
		{"name": "conifer_far", "biome": "conifer", "h": 1.7, "look": "up", "orbit": [25.0, 12.0]},
		{"name": "rocks_eye", "biome": "rocks", "h": 1.7, "pitch": -12.0, "look": "up"},
		{"name": "rocks_close", "biome": "rocks", "h": 1.7, "pitch": -55.0, "look": "across"},
		{"name": "bog_eye", "biome": "bog", "h": 1.7, "pitch": -12.0, "look": "across"},
		{"name": "bog_close", "biome": "bog", "h": 1.7, "pitch": -55.0, "look": "across"},
		{"name": "treeline_eye", "biome": "treeline", "h": 1.7, "pitch": -10.0, "look": "up"},
		{"name": "alpine_eye", "biome": "alpine", "h": 1.7, "pitch": -10.0, "look": "up"},
		{"name": "meadow_eye", "biome": "meadow", "h": 1.7, "pitch": -10.0, "look": "across"},
		# у растения вида: камера в 1.5 м от места, где правила флоры ставят этот вид (поиск 30 м вокруг места пояса)
		{"name": "stones_rocks", "biome": "rocks", "species": "stones_small", "h": 1.2},
		{"name": "stones_conifer", "biome": "conifer", "species": "stones_small", "h": 1.2},
		{"name": "cushion_conifer", "biome": "conifer", "species": "moss_cushion", "h": 1.2},
		{"name": "cushion_bog", "biome": "bog", "species": "moss_cushion", "h": 1.2},
		{"name": "tussock_bog", "biome": "bog", "species": "tussock", "h": 1.4},
	],
	# 12.11: небо — солнце и луна днём и ночью, лунный свет, ярусы облаков. «sky»: noon / elev:<° солнца> (после
	# полудня) / moon_day (луна и солнце выше 20°) / night (луна выше всего за ночь; без луны — полночь); «moon»: full /
	# new — год с такой фазой в этот же день (время года леса не меняется); «aim»: sun / moon / away (от солнца) + pitch
	"sky": [
		{"open": true, "name": "noon_sun", "player": true, "sky": "noon", "aim": "sun", "h": 2.6},
		{"open": true, "name": "sun_15deg", "player": true, "sky": "elev:15", "aim": "sun", "h": 2.6},
		{"open": true, "name": "sunset", "player": true, "sky": "elev:1", "aim": "sun", "h": 2.6},
		{"open": true, "name": "moon_by_day", "player": true, "sky": "moon_day", "aim": "moon", "h": 2.6},
		{"open": true, "name": "clouds_zenith", "player": true, "sky": "noon", "aim": "away", "pitch": 65.0, "h": 2.6},
		{"open": true, "name": "clouds_horizon", "player": true, "sky": "elev:30", "aim": "away", "pitch": 6.0, "h": 2.6},
		{"open": true, "name": "full_moon_sky", "player": true, "sky": "night", "moon": "full", "aim": "moon", "h": 2.6},
		{"open": true, "name": "full_moon_ground", "player": true, "sky": "night", "moon": "full", "aim": "away_moon", "pitch": -6.0, "h": 2.6},
		{"open": true, "name": "new_moon_sky", "player": true, "sky": "night", "moon": "new", "aim": "away", "pitch": 35.0, "h": 2.6},
		{"open": true, "name": "new_moon_ground", "player": true, "sky": "night", "moon": "new", "aim": "away", "pitch": -6.0, "h": 2.6},
		# 13.11: Персеиды — 12 авг. 2:30, вид на радиант (Персей, северо-восток); 3 метеора потока и спорадический, застывшие
		{"open": true, "name": "perseids", "player": true, "sky": "date:224:2.5", "aim": "radiant", "pitch": 35.0, "h": 2.6, "meteors": "perseids"},
		# 13.11: ярусы облаков — сценарии погоды (тёплый фронт: Ci → Cs → As/Ac → Ns), в index.txt — слои с высотой основания
		{"open": true, "name": "layers_fair", "player": true, "sky": "elev:35", "aim": "away", "pitch": 18.0, "h": 2.6, "scenario": "fair"},
		{"open": true, "name": "layers_front_far", "player": true, "sky": "elev:35", "aim": "away", "pitch": 18.0, "h": 2.6, "scenario": "warm_front_24h", "ago": 12.0},
		{"open": true, "name": "layers_front_near", "player": true, "sky": "elev:35", "aim": "away", "pitch": 18.0, "h": 2.6, "scenario": "warm_front_24h", "ago": 19.0},
		{"open": true, "name": "layers_storm", "player": true, "sky": "elev:35", "aim": "away", "pitch": 12.0, "h": 2.6, "scenario": "storm"},
	],
	# быстрый общий вид: три вида замера veg_bench
	"views": [
		{"name": "v1_summit", "player": true, "yaw": 0.0, "h": 1.65, "pitch": -2.0},
		{"name": "v2_back", "player": true, "yaw": 180.0, "h": 1.65, "pitch": -1.0},
		{"name": "v3_above", "player": true, "yaw": 0.0, "h": 60.0, "pitch": -8.0},
	],
	# 13.11: мокрость и снег движка (G4 / G4b) под открытым небом и под навесом (G1 — карта сверху): поляна, полдень,
	# навес 5×5 м на столбах и ящик рядом (стандартный материал с мокростью и снегом движка)
	"wet": [
		{"open": true, "name": "dry_wide", "player": true, "sky": "noon", "wet": 0.0, "snow": 0.0, "h": 1.7, "pitch": -10.0},
		{"open": true, "name": "rain_wide", "player": true, "sky": "noon", "wet": 0.9, "snow": 0.0, "h": 1.7, "pitch": -10.0},
		{"open": true, "name": "rain_shelter", "player": true, "sky": "noon", "wet": 0.9, "snow": 0.0, "h": 1.7, "look_shelter": 0.0},
		{"open": true, "name": "snow_wide", "player": true, "sky": "noon", "wet": 0.0, "snow": 0.8, "h": 1.7, "pitch": -10.0},
		{"open": true, "name": "snow_shelter", "player": true, "sky": "noon", "wet": 0.0, "snow": 0.8, "h": 1.7, "look_shelter": 0.0},
		{"open": true, "name": "snow_roof", "player": true, "sky": "noon", "wet": 0.0, "snow": 0.8, "h": 5.5, "look_shelter": 2.7},
	],
	# 14.11: лес по референсам (CryEngine, KCD2, RDR2) — свет, дымка, лучи, объём, сглаживание, LOD: ельник против солнца
	# и по солнцу, широколиственный сбоку и против солнца, опушка из леса и с поляны, лес сверху вдаль (LOD)
	"forest": [
		{"name": "conifer_backlit", "biome": "conifer", "sky": "elev:20", "look": "sun", "h": 1.7, "pitch": 4.0},
		{"name": "conifer_sunlit", "biome": "conifer", "sky": "elev:35", "look": "away", "h": 1.7, "pitch": -4.0},
		{"name": "broadleaf_side", "biome": "broadleaf", "sky": "elev:40", "look": "sun_side", "h": 1.7, "pitch": 2.0},
		{"name": "broadleaf_rays", "biome": "broadleaf", "sky": "elev:25", "look": "sun", "h": 1.7, "pitch": 10.0},
		{"name": "mixed_edge_out", "biome": "mixed", "edge": "out", "sky": "elev:30", "h": 1.7},
		{"name": "mixed_edge_in", "biome": "mixed", "edge": "in", "sky": "elev:30", "h": 1.7, "aim_h": 8.0},
		{"name": "forest_far", "biome": "mixed", "edge": "in", "sky": "elev:30", "h": 30.0, "aim_h": 0.0, "aim_d": 500.0},
		# 14.11: кора и мох вблизи (параллакс с самозатенением, блики, объём мха — запрос пользователя, CryEngine)
		{"name": "bark_close", "tree": 0, "break": "", "aim": "trunk", "dist": 1.4, "h": 1.5, "sky": "elev:35"},
		{"name": "bark_low_sun", "tree": 1, "break": "", "aim": "trunk", "dist": 1.6, "h": 1.2, "sky": "elev:12"},
		{"name": "moss_close", "biome": "conifer", "species": "moss_cushion", "h": 0.9, "sky": "elev:35"},
	],
	# 14.11: почему стволы чёрные (кора 5–7 из 255 при траве 26–39). Прогон 01:56: гасит DDGI (ствол 8 → 22 без него),
	# FL1 / GTAO / самозатенение коры — нет. Теперь: ствол-заместитель RT ×0.7 (внутри ствола), без стволов в RT,
	# с большим смещением зондов (ddgi_bias 0.8). Прогон 02:04: стволы и смещение ни при чём — под пологом DDGI втрое
	# темнее без него (ельник 15 / 51): кроны-заместители без рассеяния листвы. Теперь: альбедо крон ×1 / ×3 / ×6
	# («alb1», «alb6»; ×3 — по умолчанию; 15 с на вид — зонды DDGI сходятся). Прогон 02:10: альбедо крон не влияет.
	# Прогон 02:15: без крон в лучах ствол 53 (как без DDGI 50) — кроны для лучей слишком плотные; луг с DDGI на 25 %
	# темнее. Прогон 02:22: непрозрачность ×0.4 — лишь 21. Причина — задние грани крон: DDGI считает их «зонд внутри».
	# Прогон 02:31: двусторонние кроны не помогли. Решение пользователя: DDGI не трогать, работать экспозицией. Теперь:
	# доля адаптации автоэкспозиции стенда 0.6 (как есть) / 0.8 / 1.0 (лес и луг). Прогон 02:41: 1.0 — ельник 10 → 16,
	# ствол без изменений (средняя — по светлой половине кадра). Теперь: отброс тёмных 25 % / 10 % (было 50 %),
	# с долей 0.6 и 0.8; «probe» — яркость в центре кадра (ствол) и внизу (земля)
	# 14.11, древостой: жердняк ниже и реже, крона ели и пихты с половины высоты. aefix-пара — доля земли на солнце,
	# остальное — как выглядит: вниз, с высоты глаз вбок от солнца и против солнца. Прогон 06:49: на солнце 1 % / 0.3 %
	# земли, свет под пологом — ровная полутень (воксельная тень — по пикселям). Теперь: тень вокселей пятнами, объём
	# в тени — основание трав темнее (0.4, было 0.62: ao62) и земля под травой темнее (0.5, было 0: gao0). Прогон 07:11:
	# то же (1 % / 0.2 %) — но место одно, под двумя елями 24 и 28 м в 2 и 5 м от камеры: не показательно. Оценка по
	# правилам (ЦП, конусы крон): в среднем на солнце ~19 % / 15 %. Теперь: 8 мест каждого леса (сдвиги до 50 м), пары
	# без теней / с тенями при постоянной экспозиции. Прогоны 15:22 и 16:15 (8 мест): на солнце 5.7 % → 10.1 % (ельник),
	# 3.0 % → 7.8 % (смешанный) после лесной формы крон. Теперь — как выглядит (обычная экспозиция, два места каждого
	# леса: вниз, вбок, против солнца, по солнцу) и замер широколиственного леса (4 места)
	# 14.11: стенд «Фудзи 2» — одна сухая земля на весь остров, без растительности (StandGame.variant = "soil"):
	# от места игрока — на вершину, вдоль склона, вниз к морю, под ноги, крупно; солнце 35° и низкое 12°
	"soil": [
		# 14.11, прогон 21:27: круг у камеры ушёл (микроуровень умножал цвет на 0.42 вместо 1). Теперь — пятна зон с
		# высоты: край мягче (вдали смешивание почти линейное, резкость зон 1.2, рваность 1.6 / 35 м) и из чего разница
		# пятен: цвет без света (albedo), ровные нормали материала (nrm0), без пятен тона (tone0)
		{"name": "high", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "elev:35"},
		{"name": "high_albedo", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "elev:35", "off": ["albedo"]},
		{"name": "high_nrm0", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "elev:35", "off": ["nrm0"]},
		{"name": "high_tone0", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "elev:35", "off": ["tone0"]},
		{"name": "mid", "player": true, "yaw": 0.0, "h": 30.0, "pitch": -10.0, "sky": "elev:35"},
		{"name": "mid_albedo", "player": true, "yaw": 0.0, "h": 30.0, "pitch": -10.0, "sky": "elev:35", "off": ["albedo"]},
		{"name": "eye", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "elev:35"},
		{"name": "mountain_across", "biome": "conifer", "look": "across", "pitch": -8.0, "h": 1.7, "sky": "elev:35"},
		{"name": "steep_across", "biome": "rocks", "look": "across", "pitch": -8.0, "h": 1.7, "sky": "elev:35"},
		{"name": "feet", "biome": "conifer", "look": "across", "pitch": -30.0, "h": 1.7, "sky": "elev:35"},
		# 15.11: тёмные угловатые пятна на дальней равнине (steep_across) — тени далёкого рельефа или зоны? Без всех теней и
		# только без трассированных
		# 15.11: рытвины по линии стока (rill): склон вблизи с рытвинами и без, крупно на склоне, вниз по склону
		{"name": "steep_across_rill0", "biome": "rocks", "look": "across", "pitch": -8.0, "h": 1.7, "sky": "elev:35", "off": ["rill0"]},
		{"name": "mountain_rill0", "biome": "conifer", "look": "across", "pitch": -8.0, "h": 1.7, "sky": "elev:35", "off": ["rill0"]},
		{"name": "steep_feet", "biome": "rocks", "look": "across", "pitch": -35.0, "h": 1.7, "sky": "elev:35"},
		{"name": "steep_feet_rill0", "biome": "rocks", "look": "across", "pitch": -35.0, "h": 1.7, "sky": "elev:35", "off": ["rill0"]},
		{"name": "steep_feet_rilldbg", "biome": "rocks", "look": "across", "pitch": -35.0, "h": 1.7, "sky": "elev:35", "off": ["rilldbg"]},
		{"name": "mountain_rilldbg", "biome": "conifer", "look": "across", "pitch": -8.0, "h": 1.7, "sky": "elev:35", "off": ["rilldbg"]},
		{"name": "steep_across_shoff", "biome": "rocks", "look": "across", "pitch": -8.0, "h": 1.7, "sky": "elev:35", "off": ["shoff"]},
		{"name": "steep_across_rtsh0", "biome": "rocks", "look": "across", "pitch": -8.0, "h": 1.7, "sky": "elev:35", "off": ["rtsh"]},
	],
	# 15.11: набор soil_depth (имя с soil — стенд «Фудзи 2»): глубина материала земли — низкое солнце 12° (тени от комьев и камней), глаз / колено / рука над землёй; без
	# параллакса (tpom), параллакс 12 м (tpom12), без самозатенения (psh0)
	"soil_depth": [
		{"name": "eye_low", "biome": "conifer", "look": "across", "pitch": -25.0, "h": 1.7, "sky": "elev:12"},
		{"name": "eye_low_flat", "biome": "conifer", "look": "across", "pitch": -25.0, "h": 1.7, "sky": "elev:12", "off": ["tpom"]},
		{"name": "eye_low_12", "biome": "conifer", "look": "across", "pitch": -25.0, "h": 1.7, "sky": "elev:12", "off": ["tpom12"]},
		{"name": "knee_low", "biome": "conifer", "look": "across", "pitch": -32.0, "h": 0.5, "sky": "elev:12"},
		{"name": "knee_low_flat", "biome": "conifer", "look": "across", "pitch": -32.0, "h": 0.5, "sky": "elev:12", "off": ["tpom"]},
		{"name": "knee_low_psh0", "biome": "conifer", "look": "across", "pitch": -32.0, "h": 0.5, "sky": "elev:12", "off": ["psh0"]},
		{"name": "hand_low", "biome": "conifer", "look": "across", "pitch": -45.0, "h": 0.25, "sky": "elev:12"},
		{"name": "hand_low_flat", "biome": "conifer", "look": "across", "pitch": -45.0, "h": 0.25, "sky": "elev:12", "off": ["tpom"]},
		{"name": "knee_sun35", "biome": "conifer", "look": "across", "pitch": -32.0, "h": 0.5, "sky": "elev:35"},
		{"name": "steep_knee_low", "biome": "rocks", "look": "across", "pitch": -32.0, "h": 0.5, "sky": "elev:12"},
		{"name": "steep_knee_low_flat", "biome": "rocks", "look": "across", "pitch": -32.0, "h": 0.5, "sky": "elev:12", "off": ["tpom"]},
	],
	# 15.11: самозатенение рельефа материала: тень от комьев и камней на соседнюю землю (SPOM, 12 шагов), затенение рассеянного
	# света в щелях и у подножий (parallax_ao) — днём и в лунном свете (свет луны берёт и параллакс). ao0 — без затенения неба в
	# рельефе, psh0 — без теней, ao0+psh0 — как было
	"soil_shadow": [
		{"name": "knee_low", "biome": "conifer", "look": "across", "pitch": -32.0, "h": 0.5, "sky": "elev:12"},
		{"name": "knee_low_ao0", "biome": "conifer", "look": "across", "pitch": -32.0, "h": 0.5, "sky": "elev:12", "off": ["ao0"]},
		{"name": "knee_low_psh0", "biome": "conifer", "look": "across", "pitch": -32.0, "h": 0.5, "sky": "elev:12", "off": ["psh0"]},
		{"name": "knee_low_old", "biome": "conifer", "look": "across", "pitch": -32.0, "h": 0.5, "sky": "elev:12", "off": ["ao0", "psh0"]},
		{"name": "hand_low", "biome": "conifer", "look": "across", "pitch": -45.0, "h": 0.25, "sky": "elev:12"},
		{"name": "hand_low_old", "biome": "conifer", "look": "across", "pitch": -45.0, "h": 0.25, "sky": "elev:12", "off": ["ao0", "psh0"]},
		{"name": "eye_sun35", "biome": "conifer", "look": "across", "pitch": -10.0, "h": 1.7, "sky": "elev:35"},
		{"name": "eye_sun35_old", "biome": "conifer", "look": "across", "pitch": -10.0, "h": 1.7, "sky": "elev:35", "off": ["ao0", "psh0"]},
		{"name": "knee_moon", "biome": "conifer", "look": "across", "pitch": -32.0, "h": 0.5, "sky": "night", "moon": "full"},
		{"name": "knee_moon_old", "biome": "conifer", "look": "across", "pitch": -32.0, "h": 0.5, "sky": "night", "moon": "full", "off": ["ao0", "psh0"]},
		{"name": "eye_moon", "biome": "conifer", "look": "across", "pitch": -10.0, "h": 1.7, "sky": "night", "moon": "full"},
	],
	# 15.11: подбор тона земли (ground_grade: насыщенность / яркость / тепло): g0 — как есть, gA — спокойнее (0.75 / 0.9 / −0.02),
	# gB — серо-коричневая (0.55 / 0.8 / −0.05), gC — тёмная базальтовая (0.4 / 0.65 / −0.07)
	"soil_tone": [
		{"name": "high_g0", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "elev:35"},
		{"name": "high_gA", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "elev:35", "off": ["gA"]},
		{"name": "high_gB", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "elev:35", "off": ["gB"]},
		{"name": "high_gC", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "elev:35", "off": ["gC"]},
		{"name": "eye_g0", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "elev:35"},
		{"name": "eye_gA", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "elev:35", "off": ["gA"]},
		{"name": "eye_gB", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "elev:35", "off": ["gB"]},
		{"name": "eye_gC", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "elev:35", "off": ["gC"]},
		{"name": "feet_g0", "biome": "conifer", "look": "across", "pitch": -30.0, "h": 1.7, "sky": "elev:35"},
		{"name": "feet_gA", "biome": "conifer", "look": "across", "pitch": -30.0, "h": 1.7, "sky": "elev:35", "off": ["gA"]},
		{"name": "feet_gB", "biome": "conifer", "look": "across", "pitch": -30.0, "h": 1.7, "sky": "elev:35", "off": ["gB"]},
		{"name": "feet_gC", "biome": "conifer", "look": "across", "pitch": -30.0, "h": 1.7, "sky": "elev:35", "off": ["gC"]},
	],
	# 15.11: тон земли (ground_grade из ландшафта) при разном освещении: полдень, 35°, золотой час 12°, закат 3°, пасмурно (фронт),
	# гроза, ночь; g0 — без коррекции для сравнения
	"soil_light": [
		{"name": "high_noon", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "noon"},
		{"name": "eye_noon", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "noon"},
		{"name": "feet_noon", "biome": "conifer", "look": "across", "pitch": -30.0, "h": 1.7, "sky": "noon"},
		{"name": "high_sun35", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "elev:35"},
		{"name": "eye_sun35", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "elev:35"},
		{"name": "high_gold12", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "elev:12"},
		{"name": "eye_gold12", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "elev:12"},
		{"name": "feet_gold12", "biome": "conifer", "look": "across", "pitch": -30.0, "h": 1.7, "sky": "elev:12"},
		{"name": "high_sunset3", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "elev:3"},
		{"name": "eye_sunset3", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "elev:3"},
		{"name": "feet_sunset3", "biome": "conifer", "look": "across", "pitch": -30.0, "h": 1.7, "sky": "elev:3"},
		{"name": "eye_noon_g0", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "noon", "off": ["g0"]},
		{"name": "high_overcast", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0},
		{"name": "eye_overcast", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0},
		{"name": "eye_overcast_g0", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "off": ["g0"]},
		{"name": "high_storm", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "elev:35", "scenario": "storm"},
		{"name": "eye_storm", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "elev:35", "scenario": "storm"},
		{"name": "high_night", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "night"},
		{"name": "eye_night", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "night"},
	],
	# 15.11: ночь на земле «Фудзи 2»: с луной (полнолуние) и без неё (новолуние) — как KCD2; fog0 — без тумана (объёмный лунный свет)
	# 15.11: дождь и мокрость земли: плёнка (намокание / высыхание пятнами), лужи с кругами, струйки по склону
	"soil_wet": [
		{"name": "dry", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -22.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 0.0},
		{"name": "wet50", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -22.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 0.5},
		{"name": "wet100", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -22.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0},
		{"name": "rain_slope", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "grain": 0.8},
		{"name": "rain_slope_hand", "player": true, "yaw": 0.0, "h": 0.5, "pitch": -30.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "grain": 0.8},
		{"name": "after_slope", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 0.8, "grain": 0.0},
		{"name": "low_dry", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -22.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 0.0, "low": true},
		{"name": "low_pud30", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -22.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 0.6, "gpud": 0.3, "low": true},
		{"name": "low_pud60", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -22.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 0.8, "gpud": 0.6, "low": true},
		{"name": "low_pud100", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -22.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 1.0, "low": true},
		{"name": "low_rain_pud", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -22.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.7, "grain": 0.7, "low": true},
		{"name": "low_hand_rain", "player": true, "yaw": 0.0, "h": 0.5, "pitch": -30.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.7, "grain": 0.7, "low": true},
		{"name": "low_sun_pud", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -22.0, "sky": "elev:35", "gwet": 0.6, "gpud": 0.7, "low": true},
		{"name": "low_close_rain", "player": true, "yaw": 0.0, "h": 0.3, "pitch": -32.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 1.0, "grain": 0.9, "low": true},
		{"name": "low_close_sun", "player": true, "yaw": 0.0, "h": 0.3, "pitch": -32.0, "sky": "elev:35", "gwet": 1.0, "gpud": 1.0, "grain": 0.9, "low": true},
		{"name": "low_high_rain", "player": true, "yaw": 0.0, "h": 60.0, "pitch": -18.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.7, "grain": 0.7, "low": true},
	],
	# 15.11: лужи — вода аддона (TerraPuddles), камера у найденной лужи (gpudcam — расстояние до неё, м)
	"soil_pud": [
		{"name": "p100_far", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -14.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 1.0, "grain": 0.0, "gpudcam": 10.0},
		{"name": "p100_rain", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -14.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 1.0, "grain": 0.8, "gpudcam": 10.0},
		{"name": "p60_far", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -14.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 0.8, "gpud": 0.6, "grain": 0.0, "gpudcam": 10.0},
		{"name": "p30_far", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -14.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 0.6, "gpud": 0.3, "grain": 0.0, "gpudcam": 10.0},
		{"name": "p100_low", "player": true, "yaw": 0.0, "h": 0.4, "pitch": -8.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 1.0, "grain": 0.0, "gpudcam": 4.0},
		{"name": "p100_low_rain", "player": true, "yaw": 0.0, "h": 0.4, "pitch": -8.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 1.0, "grain": 0.9, "gpudcam": 4.0},
		{"name": "p100_close", "player": true, "yaw": 0.0, "h": 0.25, "pitch": -25.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 1.0, "grain": 0.9, "gpudcam": 1.8},
		{"name": "p100_sun", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -14.0, "sky": "elev:35", "gwet": 1.0, "gpud": 1.0, "grain": 0.0, "gpudcam": 10.0},
		{"name": "p100_sun_low", "player": true, "yaw": 0.0, "h": 0.4, "pitch": -8.0, "sky": "elev:35", "gwet": 1.0, "gpud": 1.0, "grain": 0.0, "gpudcam": 4.0},
		{"name": "p100_high", "player": true, "yaw": 0.0, "h": 40.0, "pitch": -30.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 1.0, "grain": 0.0, "gpudcam": 40.0},
		{"name": "age0_fresh", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -14.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 1.0, "grain": 0.0, "gage": 0.0, "gbloom": 0.0, "gpudcam": 10.0},
		{"name": "age60_settled", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -14.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 1.0, "grain": 0.0, "gage": 60.0, "gbloom": 0.0, "gpudcam": 10.0},
		{"name": "age120_bloom30", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -14.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 1.0, "grain": 0.0, "gage": 130.0, "gbloom": 0.3, "gpudcam": 10.0},
		{"name": "age200_bloom70", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -14.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 1.0, "grain": 0.0, "gage": 200.0, "gbloom": 0.7, "gpudcam": 10.0},
		{"name": "age300_bloom100", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -14.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 1.0, "grain": 0.0, "gage": 300.0, "gbloom": 1.0, "gpudcam": 10.0},
		{"name": "age200_bloom70_low", "player": true, "yaw": 0.0, "h": 0.4, "pitch": -8.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 1.0, "grain": 0.0, "gage": 200.0, "gbloom": 0.7, "gpudcam": 5.0},
	],
	# 15.11: стекание воды по склону 10–20° (струйки по линии уклона, сбоку)
	# 16.11: растяжение камней на склонах — склоны ~20°, ~32°, ~42° (уклон steepg), с глаз и с колена; *_flat — без параллакса
	# (что тянет: проекция или параллакс)
	"soil_stretch": [
		{"name": "s20_hand", "player": true, "yaw": 0.0, "h": 0.3, "pitch": -40.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "off": []},
		{"name": "s20_hand_old", "player": true, "yaw": 0.0, "h": 0.3, "pitch": -40.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "off": ["pmb0"]},
		{"name": "s20_knee", "player": true, "yaw": 0.0, "h": 0.6, "pitch": -35.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "off": []},
		{"name": "s20_knee_old", "player": true, "yaw": 0.0, "h": 0.6, "pitch": -35.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "off": ["pmb0"]},
		{"name": "s20_eye", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -20.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "off": []},
		{"name": "s20_eye_old", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -20.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "off": ["pmb0"]},
		{"name": "s32_hand", "player": true, "yaw": 0.0, "h": 0.3, "pitch": -40.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.56, 0.7], "off": []},
		{"name": "s32_hand_old", "player": true, "yaw": 0.0, "h": 0.3, "pitch": -40.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.56, 0.7], "off": ["pmb0"]},
		{"name": "s32_knee", "player": true, "yaw": 0.0, "h": 0.6, "pitch": -35.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.56, 0.7], "off": []},
		{"name": "s32_knee_old", "player": true, "yaw": 0.0, "h": 0.6, "pitch": -35.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.56, 0.7], "off": ["pmb0"]},
		{"name": "s32_eye", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -20.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.56, 0.7], "off": []},
		{"name": "s32_eye_old", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -20.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.56, 0.7], "off": ["pmb0"]},
	],
	# DG0 (16.11): цена камней-сеток — без камней / ~20 тыс. / без теней / ~40 тыс.
	"soil_stones": [
		{"name": "eye", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -20.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42]},
		{"name": "eye_far", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -8.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42]},
		{"name": "knee", "player": true, "yaw": 0.0, "h": 0.6, "pitch": -35.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42]},
		{"name": "hand", "player": true, "yaw": 0.0, "h": 0.3, "pitch": -40.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42]},
		{"name": "eye_back", "player": true, "h": 1.7, "pitch": -20.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "yaw": 180.0},
	],
	# проба: то же, что soil_stones, но с мелкой крошкой в текстуре (см. _start)
	"soil_crumb3": [
		{"name": "eye", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -20.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42]},
		{"name": "eye_far", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -8.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42]},
		{"name": "knee", "player": true, "yaw": 0.0, "h": 0.6, "pitch": -35.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42]},
		{"name": "hand", "player": true, "yaw": 0.0, "h": 0.3, "pitch": -40.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42]},
		{"name": "eye_back", "player": true, "h": 1.7, "pitch": -20.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "yaw": 180.0},
	],
	# 17.11: программный растеризатор движка (V5) против сеток на мелком ярусе; крошка ×1 и ×8
	# 18.11: плотная сетка ближней зоны со смещением по высоте материала (шаг вершин 4 / 2 / 1 см) против параллакса
	"soil_tess": [
		{"name": "knee_off", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.6, "pitch": -35.0, "dpatch": 0.0},
		{"name": "knee_4cm", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.6, "pitch": -35.0, "dpatch": 0.04},
		{"name": "knee_2cm", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.6, "pitch": -35.0, "dpatch": 0.02},
		{"name": "knee_1cm", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.6, "pitch": -35.0, "dpatch": 0.01},
		{"name": "hand_off", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.3, "pitch": -40.0, "dpatch": 0.0},
		{"name": "hand_4cm", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.3, "pitch": -40.0, "dpatch": 0.04},
		{"name": "hand_2cm", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.3, "pitch": -40.0, "dpatch": 0.02},
		{"name": "hand_1cm", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.3, "pitch": -40.0, "dpatch": 0.01},
		{"name": "eye_2cm", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.7, "pitch": -20.0, "dpatch": 0.02},
		{"name": "low_2cm", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.15, "pitch": -8.0, "dpatch": 0.02},
		{"name": "low_off", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.15, "pitch": -8.0},
	],
	# 18.11: мерцание / дрожание картинки на месте и шлейф неба при повороте — по сглаживанию и по глубине рельефа
	"soil_flick": [
		{"name": "still_dlss", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 40, "burst": 8, "ups": "dlss"},
		{"name": "still_dlss_clean", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 40, "burst": 8, "ups": "dlss", "clean": 1},
		{"name": "still_off_clean", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 40, "burst": 8, "ups": "off", "clean": 1},
		{"name": "still_dlss_flat", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 40, "burst": 8, "ups": "dlss", "pomz": 0.0},
		{"name": "still_dlss_nostones", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 40, "burst": 8, "ups": "dlss", "nostones": 1},
		{"name": "still_fsr2", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 40, "burst": 8, "ups": "fsr2"},
		{"name": "still_taa", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 40, "burst": 8, "ups": "taa"},
		{"name": "still_off", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 40, "burst": 8, "ups": "off"},
		{"name": "still_off_flat", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 40, "burst": 8, "ups": "off", "pomz": 0.0},
		{"name": "spin_dlss", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 40, "burst": 6, "spin": 6.0, "ups": "dlss"},
		{"name": "spin_fsr2", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 40, "burst": 6, "spin": 6.0, "ups": "fsr2"},
		{"name": "spin_taa", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 40, "burst": 6, "spin": 6.0, "ups": "taa"},
		{"name": "spin_off", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 40, "burst": 6, "spin": 6.0, "ups": "off"},
	],
	# 18.11: цена настроек при постоянном разрешении (DLSS 77 %, без зерна и резкости): что съедает кадр на стенде «земля»
	"soil_cost": [
		{"name": "base", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.6, "pitch": -35.0, "settle": 40, "ups": "dlss", "clean": 1},
		{"name": "no_probes", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.6, "pitch": -35.0, "settle": 40, "ups": "dlss", "clean": 1, "probes": 0},
		{"name": "no_ddgi", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.6, "pitch": -35.0, "settle": 40, "ups": "dlss", "clean": 1, "adv": {"ddgi": "off"}},
		{"name": "no_rtsh", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.6, "pitch": -35.0, "settle": 40, "ups": "dlss", "clean": 1, "adv": {"rt_shadows": "off"}},
		{"name": "no_rt", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.6, "pitch": -35.0, "settle": 40, "ups": "dlss", "clean": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "no_rt_gtao", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.6, "pitch": -35.0, "settle": 40, "ups": "dlss", "clean": 1, "adv": {"ddgi": "off", "rt_shadows": "off", "gtao": "off"}},
		{"name": "no_rt_contact", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.6, "pitch": -35.0, "settle": 40, "ups": "dlss", "clean": 1, "adv": {"ddgi": "off", "rt_shadows": "off", "contact_shadows": "off"}},
		{"name": "no_rt_relief", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.6, "pitch": -35.0, "settle": 40, "ups": "dlss", "clean": 1, "adv": {"ddgi": "off", "rt_shadows": "off", "relief": "off"}},
		{"name": "no_rt_flat", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.6, "pitch": -35.0, "settle": 40, "ups": "dlss", "clean": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "pomz": 0.0},
		{"name": "no_rt_nostones", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.6, "pitch": -35.0, "settle": 40, "ups": "dlss", "clean": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "nostones": 1},
		{"name": "no_rt_tess2", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.6, "pitch": -35.0, "settle": 40, "ups": "dlss", "clean": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "dpatch": 0.02},
		{"name": "base_again", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 0.6, "pitch": -35.0, "settle": 40, "ups": "dlss", "clean": 1},
	],
	# 18.11: рывки картинки и небо при повороте в НАСТОЯЩИХ кадрах: динамическое разрешение против постоянного; поворот —
	# последний кадр серии против устоявшегося кадра того же вида
	"soil_jerk": [
		{"name": "still_fixed", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "burst": 12, "ups": "dlss"},
		{"name": "still_dyn30", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "burst": 12, "ups": "dlss", "dyn": 30},
		{"name": "still_dyn30_nort", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "burst": 12, "ups": "dlss", "dyn": 30, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "still_dyn60", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "burst": 12, "ups": "dlss", "dyn": 60},
		{"name": "spin_dlss", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "burst": 6, "spin": 6.0, "ups": "dlss", "adv": {"motion_blur": "off"}},
		{"name": "spin_off", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "burst": 6, "spin": 6.0, "ups": "off", "adv": {"motion_blur": "off"}},
		{"name": "spin_dlss_dyn30", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "burst": 6, "spin": 6.0, "ups": "dlss", "dyn": 30, "adv": {"motion_blur": "off"}},
		{"name": "spin_dlss_blur", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "burst": 6, "spin": 6.0, "ups": "dlss"},
		{"name": "spin_slow_dlss", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "burst": 6, "spin": 1.0, "ups": "dlss", "adv": {"motion_blur": "off"}},
	],
	# 18.11: небо при повороте: камеру поворачивает её собственный _process (как в игре) — со старым порядком обновления
	# (после облаков и рельефа) и с новым (раньше всех); против поворота напрямую
	"soil_sky": [
		{"name": "spin_direct", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "ups": "dlss", "burst": 6, "spin": 6.0, "adv": {"motion_blur": "off"}},
		{"name": "spin_cam_old", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "ups": "dlss", "burst": 6, "spin": 6.0, "adv": {"motion_blur": "off"}, "spin_cam": 1, "cam_prio": 0},
		{"name": "spin_cam_new", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "ups": "dlss", "burst": 6, "spin": 6.0, "adv": {"motion_blur": "off"}, "spin_cam": 1},
		{"name": "spin_cam_old2", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "ups": "dlss", "burst": 6, "spin": 6.0, "adv": {"motion_blur": "off"}, "spin_cam": 1, "cam_prio": 0},
		{"name": "spin_cam_new2", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "ups": "dlss", "burst": 6, "spin": 6.0, "adv": {"motion_blur": "off"}, "spin_cam": 1},
	],
	# 18.11: шаги динамического разрешения против сдвигов картинки — серии по 70 кадров, камера стоит
	"soil_dyn": [
		{"name": "fixed", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "ups": "dlss", "burst": 70},
		{"name": "dyn30", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "ups": "dlss", "burst": 70, "dyn": 30},
		{"name": "dyn30_nort", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "ups": "dlss", "burst": 70, "dyn": 30, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "dyn24_nort", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "ups": "dlss", "burst": 70, "dyn": 24, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "dyn40_nort", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "ups": "dlss", "burst": 70, "dyn": 40, "adv": {"ddgi": "off", "rt_shadows": "off"}},
	],
	# 18.11: шаг масштаба 3D посреди серии (как у регулятора динамического разрешения): сдвиг и скачок картинки после шага
	"soil_step": [
		{"name": "dlss_steps", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "burst": 60, "ups": "dlss", "steps": [15, 0.72, 30, 0.67, 45, 0.77]},
		{"name": "fsr2_steps", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "burst": 60, "ups": "fsr2", "steps": [15, 0.72, 30, 0.67, 45, 0.77]},
		{"name": "dlss_steps_half", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "h": 1.0, "pitch": -12.0, "settle": 60, "clean": 1, "burst": 60, "ups": "dlss", "steps": [15, 0.55, 30, 0.5, 45, 0.55]},
	],
	# 18.11: точность float32 вдали от нуля мира (стенд — в 20 км, плавающее начало выключено): камера сдвигается на доли
	# мм за кадр — движется ли картинка плавно или стоит и прыгает
	# 18.11: камера стоит — что шевелится в тенях у мелких камней: по одному выключателю на кадр, 10 кадров подряд
	"soil_shade": [
		{"name": "base", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0},
		{"name": "no_rtsh", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "adv": {"rt_shadows": "off"}},
		{"name": "no_ddgi", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "adv": {"ddgi": "off"}},
		{"name": "no_probes", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "probes": 0},
		{"name": "no_contact", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "adv": {"contact_shadows": "off"}},
		{"name": "no_gtao", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "adv": {"gtao": "off"}},
		{"name": "no_rt", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "no_rt_flat", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "adv": {"ddgi": "off", "rt_shadows": "off"}, "pomz": 0.0},
		{"name": "off_base", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "clean": 1, "ups": "off", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0},
		{"name": "off_no_rt", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "clean": 1, "ups": "off", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "adv": {"ddgi": "off", "rt_shadows": "off"}},
	],
	# 18.11: мерцание света на камнях — экранные зонды (L1) или отражения (L2), и что дают их настройки
	"soil_probe": [
		{"name": "base", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 90, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0},
		{"name": "no_refl", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 90, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "refl": 0},
		{"name": "hyst_097", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 90, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "physt": 0.97},
		{"name": "hyst_099", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 90, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "physt": 0.99},
		{"name": "size_8", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 90, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "psize": 8},
		{"name": "size_32", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 90, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "psize": 32},
		{"name": "size_8_hyst_097", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 90, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "psize": 8, "physt": 0.97},
		{"name": "no_probes", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 90, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "probes": 0},
	],
	# 18.11: патч движка L1b — зонды в центре плитки против случайных; камера стоит и едет (5 мм за кадр)
	"soil_probe2": [
		{"name": "fixed", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 90, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0},
		{"name": "jitter", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 90, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "pjit": 1},
		{"name": "fixed_hyst_097", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 90, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "physt": 0.97},
		{"name": "fixed_no_refl", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 90, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "refl": 0},
		{"name": "no_probes", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 90, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "probes": 0},
		{"name": "move_fixed", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 90, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "slide": 5.0},
		{"name": "move_jitter", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 90, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "slide": 5.0, "pjit": 1},
		{"name": "move_no_probes", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 90, "clean": 1, "ups": "dlss", "burst": 10, "keep": 10, "h": 0.3, "pitch": -40.0, "slide": 5.0, "probes": 0},
	],
	# 18.11: дальний план в движении (ход 0.15 м и поворот 0.5° за кадр) — мерцание и линии; по одному выключателю на кадр
	"soil_far": [
		{"name": "user", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "ups": "dlss", "burst": 16, "keep": 16, "h": 1.7, "pitch": -5.0, "walk": 0.15, "turn": 0.5, "dyn": 30},
		{"name": "base", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "ups": "dlss", "burst": 16, "keep": 16, "h": 1.7, "pitch": -5.0, "walk": 0.15, "turn": 0.5, "clean": 1},
		{"name": "no_mblur", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "ups": "dlss", "burst": 16, "keep": 16, "h": 1.7, "pitch": -5.0, "walk": 0.15, "turn": 0.5, "clean": 1, "adv": {"motion_blur": "off"}},
		{"name": "no_probes", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "ups": "dlss", "burst": 16, "keep": 16, "h": 1.7, "pitch": -5.0, "walk": 0.15, "turn": 0.5, "clean": 1, "adv": {"motion_blur": "off"}, "probes": 0},
		{"name": "jitter", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "ups": "dlss", "burst": 16, "keep": 16, "h": 1.7, "pitch": -5.0, "walk": 0.15, "turn": 0.5, "clean": 1, "adv": {"motion_blur": "off"}, "pjit": 1},
		{"name": "nostones", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "ups": "dlss", "burst": 16, "keep": 16, "h": 1.7, "pitch": -5.0, "walk": 0.15, "turn": 0.5, "clean": 1, "adv": {"motion_blur": "off"}, "nostones": 1},
		{"name": "flat", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "ups": "dlss", "burst": 16, "keep": 16, "h": 1.7, "pitch": -5.0, "walk": 0.15, "turn": 0.5, "clean": 1, "adv": {"motion_blur": "off"}, "pomz": 0.0},
		{"name": "no_rt", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "ups": "dlss", "burst": 16, "keep": 16, "h": 1.7, "pitch": -5.0, "walk": 0.15, "turn": 0.5, "clean": 1, "adv": {"motion_blur": "off", "ddgi": "off", "rt_shadows": "off"}},
		{"name": "off", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "ups": "off", "burst": 16, "keep": 16, "h": 1.7, "pitch": -5.0, "walk": 0.15, "turn": 0.5, "clean": 1, "adv": {"motion_blur": "off"}},
		{"name": "still", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "ups": "dlss", "burst": 16, "keep": 16, "h": 1.7, "pitch": -5.0, "clean": 1, "adv": {"motion_blur": "off"}},
	],
	# 19.11: телепорт по карте — вершина (как на видео), середина склона и обратно; что ломается после переноса
	"soil_tp": [
		{"name": "home_before", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-7507.0, 20628.0]},
		{"name": "summit", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0]},
		{"name": "summit_yaw120", "player": true, "yaw": 120.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0]},
		{"name": "summit_no_probes", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "probes": 0},
		{"name": "summit_no_ddgi", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "adv": {"ddgi": "off"}},
		{"name": "summit_no_rt", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "summit_nostones", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "nostones": 1},
		{"name": "summit_flat", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "pomz": 0.0},
		{"name": "summit_off", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "off", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0]},
		{"name": "mid", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-4563.0, 15414.0]},
		{"name": "home_after", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-7507.0, 20628.0]},
		{"name": "home_after_no_ddgi", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-7507.0, 20628.0], "adv": {"ddgi": "off"}},
	],
	# 19.11: вершина внутри слоя облаков (основание 1200 м, толщина 6000 м): что рисуется, когда камера в облаке
	"soil_cloud": [
		{"name": "clear", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "ccov": 0.0},
		{"name": "clear_up", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": 25.0, "tp": [-304.0, 101.0], "ccov": 0.0},
		{"name": "cloud", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "ccov": 1.0},
		{"name": "cloud_up", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": 25.0, "tp": [-304.0, 101.0], "ccov": 1.0},
		{"name": "cloud_yaw120", "player": true, "yaw": 120.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "ccov": 1.0},
		{"name": "cloud_yaw240", "player": true, "yaw": 240.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "ccov": 1.0},
		{"name": "cloud_no_ddgi", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "ccov": 1.0, "adv": {"ddgi": "off"}},
		{"name": "cloud_no_fog", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "ccov": 1.0, "off": ["fog0", "vfog0"]},
		{"name": "user", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0]},
		{"name": "user_yaw120", "player": true, "yaw": 120.0, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "burst": 4, "keep": 2, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0]},
	],
	# 19.11: прямые линии на грунте, белые пятна и мерцание в кратере — с погодой как в игре (без "gwet") и всухую
	"soil_lines": [
		{"name": "crater_user", "player": true, "yaw": 0.0, "sky": "elev:35", "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0]},
		{"name": "crater_dry", "player": true, "yaw": 0.0, "sky": "elev:35", "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "gwet": 0.0},
		{"name": "crater_user_no_ddgi", "player": true, "yaw": 0.0, "sky": "elev:35", "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "adv": {"ddgi": "off"}},
		{"name": "crater_user_no_probes", "player": true, "yaw": 0.0, "sky": "elev:35", "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "probes": 0},
		{"name": "crater_user_nostones", "player": true, "yaw": 0.0, "sky": "elev:35", "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "nostones": 1},
		{"name": "crater_user_no_rt", "player": true, "yaw": 0.0, "sky": "elev:35", "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "crater_user_showlod", "player": true, "yaw": 0.0, "sky": "elev:35", "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "off": ["showlod"]},
		{"name": "home_user", "player": true, "yaw": 0.0, "sky": "elev:35", "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-7507.0, 20628.0]},
		{"name": "home_dry", "player": true, "yaw": 0.0, "sky": "elev:35", "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-7507.0, 20628.0], "gwet": 0.0},
		{"name": "home_user_showlod", "player": true, "yaw": 0.0, "sky": "elev:35", "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-7507.0, 20628.0], "off": ["showlod"]},
	],
	# 19.11: то же, что soil_lines, но небо и время — как в игре (без "sky"), кратер с четырёх сторон
	"soil_lines2": [
		{"name": "crater_y0", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0]},
		{"name": "crater_y90", "player": true, "yaw": 90.0, "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0]},
		{"name": "crater_y180", "player": true, "yaw": 180.0, "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0]},
		{"name": "crater_y270", "player": true, "yaw": 270.0, "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0]},
		{"name": "crater_y180_dry", "player": true, "yaw": 180.0, "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "gwet": 0.0},
		{"name": "crater_y180_no_ddgi", "player": true, "yaw": 180.0, "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "adv": {"ddgi": "off"}},
		{"name": "crater_y180_no_rt", "player": true, "yaw": 180.0, "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "crater_y180_showlod", "player": true, "yaw": 180.0, "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "off": ["showlod"]},
		{"name": "home_y0", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-7507.0, 20628.0]},
		{"name": "home_y180", "player": true, "yaw": 180.0, "settle": 90, "ups": "dlss", "clean": 1, "burst": 10, "keep": 10, "h": 1.7, "pitch": -8.0, "tp": [-7507.0, 20628.0]},
	],
	# 19.11: вид из записи F9 в кратере (бледные столбики у камней) — по одному выключателю на кадр
	"soil_rec": [
		{"name": "as_game", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "dyn": 30},
		{"name": "clean", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1},
		{"name": "nostones", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "nostones": 1},
		{"name": "flat", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "pomz": 0.0},
		{"name": "no_probes", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "probes": 0},
		{"name": "no_ddgi", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "adv": {"ddgi": "off"}},
		{"name": "no_rt", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "no_contact", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "adv": {"contact_shadows": "off"}},
		{"name": "no_gtao", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "adv": {"gtao": "off"}},
		{"name": "dry", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "gwet": 0.0},
		{"name": "off", "player": true, "yaw": 0.0, "settle": 90, "ups": "off", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1},
		{"name": "showlod", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "off": ["showlod"]},
	],
	# 19.11: бледные столбики у камней — только при низком масштабе кадра? масштаб, сглаживание и выключатели на виде из записи
	"soil_rec2": [
		{"name": "s077_user", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231]},
		{"name": "s050_user", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "scale": 0.5},
		{"name": "s050_clean", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "scale": 0.5},
		{"name": "s060_clean", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "scale": 0.6},
		{"name": "s067_clean", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "scale": 0.67},
		{"name": "s050_nostones", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "scale": 0.5, "nostones": 1},
		{"name": "s050_flat", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "scale": 0.5, "pomz": 0.0},
		{"name": "s050_no_probes", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "scale": 0.5, "probes": 0},
		{"name": "s050_no_rt", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "scale": 0.5, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "s050_no_mblur", "player": true, "yaw": 0.0, "settle": 90, "ups": "dlss", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "scale": 0.5, "adv": {"motion_blur": "off"}},
		{"name": "s050_fsr2", "player": true, "yaw": 0.0, "settle": 90, "ups": "fsr2", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "scale": 0.5},
		{"name": "s050_bilinear", "player": true, "yaw": 0.0, "settle": 90, "ups": "off", "burst": 4, "keep": 2, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "clean": 1, "scale": 0.5},
	],
	# 19.11: что даёт сетка DDGI: с экранными зондами, одна сетка, её каналы порознь (отскок солнца / свет неба), без DDGI
	"soil_gi": [
		{"name": "crater_base", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0]},
		{"name": "crater_grid", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "probes": 0},
		{"name": "crater_grid_lights_only", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "probes": 0, "gi_sky": 0.0},
		{"name": "crater_grid_sky_only", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "probes": 0, "gi_lights": 0.0},
		{"name": "crater_no_ddgi", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "adv": {"ddgi": "off"}},
		{"name": "wall_base", "player": true, "yaw": 270.0, "sky": "elev:35", "gwet": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0]},
		{"name": "wall_grid", "player": true, "yaw": 270.0, "sky": "elev:35", "gwet": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "probes": 0},
		{"name": "wall_grid_lights_only", "player": true, "yaw": 270.0, "sky": "elev:35", "gwet": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "probes": 0, "gi_sky": 0.0},
		{"name": "wall_grid_sky_only", "player": true, "yaw": 270.0, "sky": "elev:35", "gwet": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "probes": 0, "gi_lights": 0.0},
		{"name": "wall_no_ddgi", "player": true, "yaw": 270.0, "sky": "elev:35", "gwet": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "pitch": -8.0, "tp": [-304.0, 101.0], "adv": {"ddgi": "off"}},
		{"name": "home_base", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "pitch": -8.0, "tp": [-7507.0, 20628.0]},
		{"name": "home_grid", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "pitch": -8.0, "tp": [-7507.0, 20628.0], "probes": 0},
		{"name": "home_grid_lights_only", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "pitch": -8.0, "tp": [-7507.0, 20628.0], "probes": 0, "gi_sky": 0.0},
		{"name": "home_grid_sky_only", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "pitch": -8.0, "tp": [-7507.0, 20628.0], "probes": 0, "gi_lights": 0.0},
		{"name": "home_no_ddgi", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "pitch": -8.0, "tp": [-7507.0, 20628.0], "adv": {"ddgi": "off"}},
	],
	# 19.11: то же разложение света на виде из записи F9, время и небо — как в игре
	"soil_gi2": [
		{"name": "base", "player": true, "yaw": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231]},
		{"name": "grid", "player": true, "yaw": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "probes": 0},
		{"name": "grid_lights_only", "player": true, "yaw": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "probes": 0, "gi_sky": 0.0},
		{"name": "grid_sky_only", "player": true, "yaw": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "probes": 0, "gi_lights": 0.0},
		{"name": "no_ddgi", "player": true, "yaw": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "adv": {"ddgi": "off"}},
		{"name": "no_rt", "player": true, "yaw": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "base_s050", "player": true, "yaw": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "scale": 0.5},
		{"name": "grid_s050", "player": true, "yaw": 0.0, "settle": 240, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "probes": 0, "scale": 0.5},
	],
	# 19.11: цвет рельефа в сцене для лучей: сетка DDGI с настоящим средним цветом грунта, с прежним серо-зелёным и с чёрным
	"soil_gi3": [
		{"name": "probes", "player": true, "yaw": 0.0, "settle": 300, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231]},
		{"name": "grid_true_albedo", "player": true, "yaw": 0.0, "settle": 300, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "probes": 0},
		{"name": "grid_old_albedo", "player": true, "yaw": 0.0, "settle": 300, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "probes": 0, "palb": [0.32, 0.33, 0.27]},
		{"name": "grid_black", "player": true, "yaw": 0.0, "settle": 300, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "probes": 0, "palb": [0.0, 0.0, 0.0]},
		{"name": "probes_old_albedo", "player": true, "yaw": 0.0, "settle": 300, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "palb": [0.32, 0.33, 0.27]},
		{"name": "no_ddgi", "player": true, "yaw": 0.0, "settle": 300, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "adv": {"ddgi": "off"}},
	],
	# 19.11: откуда свет экранных зондов: с цветом прошлого кадра для попаданий (как есть) и без него (патч L1d)
	"soil_gi4": [
		{"name": "probes", "player": true, "yaw": 0.0, "settle": 300, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231]},
		{"name": "probes_no_reuse", "player": true, "yaw": 0.0, "settle": 300, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "preuse": 0},
		{"name": "grid", "player": true, "yaw": 0.0, "settle": 300, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "probes": 0},
		{"name": "probes_no_reuse_black", "player": true, "yaw": 0.0, "settle": 300, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "preuse": 0, "palb": [0.0, 0.0, 0.0]},
		{"name": "probes_again", "player": true, "yaw": 0.0, "settle": 300, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231]},
		{"name": "no_ddgi", "player": true, "yaw": 0.0, "settle": 300, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "adv": {"ddgi": "off"}},
	],
	# 19.11: повтор вида из последней записи F9 (место, время, влажность, масштаб кадра) — по одному выключателю на кадр,
	# затем поворот на месте (3° за кадр) и бег вперёд (0.25 м за кадр)
	"soil_replay": [
		{"name": "as_game", "rec": "last", "settle": 120, "ups": "dlss", "burst": 8, "keep": 8},
		{"name": "clean", "rec": "last", "settle": 120, "ups": "dlss", "burst": 8, "keep": 8, "clean": 1},
		{"name": "clean_s077", "rec": "last", "settle": 120, "ups": "dlss", "burst": 8, "keep": 8, "clean": 1, "scale": 0.77},
		{"name": "dry", "rec": "last", "settle": 120, "ups": "dlss", "burst": 8, "keep": 8, "clean": 1, "gwet": 0.0, "gpud": 0.0, "grain": 0.0},
		{"name": "nostones", "rec": "last", "settle": 120, "ups": "dlss", "burst": 8, "keep": 8, "clean": 1, "nostones": 1},
		{"name": "flat", "rec": "last", "settle": 120, "ups": "dlss", "burst": 8, "keep": 8, "clean": 1, "pomz": 0.0},
		{"name": "no_probes", "rec": "last", "settle": 120, "ups": "dlss", "burst": 8, "keep": 8, "clean": 1, "probes": 0},
		{"name": "no_ddgi", "rec": "last", "settle": 120, "ups": "dlss", "burst": 8, "keep": 8, "clean": 1, "adv": {"ddgi": "off"}},
		{"name": "no_rt", "rec": "last", "settle": 120, "ups": "dlss", "burst": 8, "keep": 8, "clean": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "no_contact", "rec": "last", "settle": 120, "ups": "dlss", "burst": 8, "keep": 8, "clean": 1, "adv": {"contact_shadows": "off"}},
		{"name": "no_shadow_cache", "rec": "last", "settle": 120, "ups": "dlss", "burst": 8, "keep": 8, "clean": 1, "adv": {"shadow_cache": "off"}},
		{"name": "showlod", "rec": "last", "settle": 120, "ups": "dlss", "burst": 8, "keep": 8, "clean": 1, "off": ["showlod"]},
		{"name": "turn", "rec": "last", "settle": 120, "ups": "dlss", "clean": 1, "walk": 0.0, "turn": 3.0, "burst": 24, "keep": 24},
		{"name": "turn_no_shadow_cache", "rec": "last", "settle": 120, "ups": "dlss", "clean": 1, "walk": 0.0, "turn": 3.0, "burst": 24, "keep": 24, "adv": {"shadow_cache": "off"}},
		{"name": "turn_no_rt", "rec": "last", "settle": 120, "ups": "dlss", "clean": 1, "walk": 0.0, "turn": 3.0, "burst": 24, "keep": 24, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "run", "rec": "last", "settle": 120, "ups": "dlss", "clean": 1, "walk": 0.25, "burst": 24, "keep": 24},
		{"name": "run_flat", "rec": "last", "settle": 120, "ups": "dlss", "clean": 1, "walk": 0.25, "burst": 24, "keep": 24, "pomz": 0.0},
		{"name": "run_nostones", "rec": "last", "settle": 120, "ups": "dlss", "clean": 1, "walk": 0.25, "burst": 24, "keep": 24, "nostones": 1},
	],
	# 19.11: бег по склону (место из записи F9 18:28): блоки камней появляются на бегу квадратами; дальность сеток
	"soil_run": [
		{"name": "still", "player": true, "yaw": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "scale": 0.5, "burst": 4, "keep": 2},
		{"name": "run", "player": true, "yaw": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "scale": 0.5, "walk": 0.3, "burst": 24, "keep": 24},
		{"name": "run_nostones", "player": true, "yaw": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "scale": 0.5, "walk": 0.3, "burst": 24, "keep": 24, "nostones": 1},
		{"name": "run_range_400", "player": true, "yaw": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "scale": 0.5, "walk": 0.3, "burst": 24, "keep": 24, "srange": 400.0},
		{"name": "run_range_600", "player": true, "yaw": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "scale": 0.5, "walk": 0.3, "burst": 24, "keep": 24, "srange": 600.0},
		{"name": "still_range_400", "player": true, "yaw": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "scale": 0.5, "burst": 4, "keep": 2, "srange": 400.0},
		{"name": "still_range_600", "player": true, "yaw": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "scale": 0.5, "burst": 4, "keep": 2, "srange": 600.0},
		{"name": "run_s077", "player": true, "yaw": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "walk": 0.3, "burst": 24, "keep": 24, "scale": 0.77},
		{"name": "run_user", "player": true, "yaw": 0.0, "settle": 120, "ups": "dlss", "h": 1.7, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "scale": 0.5, "walk": 0.3, "burst": 24, "keep": 24},
	],
	# 19.11: шаг 0 плана оптимизации (soil_perf_plan.md): время GPU по проходам движка на трёх видах (ровное место,
	# кратер, склон), масштаб 0,50 / 0,77 / 1,00 и выключатели по одному; виды «вверх» и «вниз» — доля неба в кадре.
	# Запуск с --gpu-profile (ставит shots.bat); таблица — perf.csv рядом с кадрами.
	"soil_perf": [
		{"name": "warm", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "pitch": -8.0, "scale": 0.77},
		{"name": "flat_s050", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "pitch": -8.0, "scale": 0.5},
		{"name": "flat_s077", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "pitch": -8.0, "scale": 0.77},
		{"name": "flat_s077_nort", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "pitch": -8.0, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "crater_s050", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "scale": 0.5},
		{"name": "crater_s077", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "scale": 0.77},
		{"name": "crater_s077_nort", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "slope_s050", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "scale": 0.5},
		{"name": "slope_s077", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "scale": 0.77},
		{"name": "slope_s077_nort", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "flat_s077_norelief", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "pitch": -8.0, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off", "relief": "off"}},
		{"name": "flat_s077_noprobes", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "pitch": -8.0, "scale": 0.77, "probes": 0},
		{"name": "flat_s077_nostones", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "pitch": -8.0, "scale": 0.77, "nostones": 1},
		{"name": "flat_s077_skyq0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "pitch": -8.0, "scale": 0.77, "skyq": 0},
		{"name": "up_s077", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "pitch": 30.0, "scale": 0.77},
		{"name": "up_s077_nort", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "pitch": 30.0, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "up_s077_skyq0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "pitch": 30.0, "scale": 0.77, "skyq": 0},
		{"name": "up_s077_ccov0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "pitch": 30.0, "scale": 0.77, "ccov": 0.0},
		{"name": "down_s077", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "pitch": -55.0, "scale": 0.77},
		{"name": "down_s077_nort", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "pitch": -55.0, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		# масштаб 1,00 — в конце: 19.11 прогон упал на первом таком виде (системе не хватило памяти)
		{"name": "flat_s100", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "pitch": -8.0, "scale": 1.0},
		{"name": "crater_s100", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "scale": 1.0},
		{"name": "slope_s100", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "scale": 1.0},
	],
	# 19.11: цена записи глубины параллакса: тот же замер на варианте шейдера рельефа без TERRA_POMZ (у рельефа снова
	# есть раннее отсечение по глубине, предпроход не ищет луч параллакса). Сравнивать с теми же видами soil_perf.
	"soil_perf_nz": [
		{"name": "warm", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -8.0},
		{"name": "flat_s077", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -8.0},
		{"name": "flat_s077_nort", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -8.0, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "down_s077", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -55.0},
		{"name": "down_s077_nort", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -55.0, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "crater_s077", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231]},
		{"name": "crater_s077_nort", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "slope_s077", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31]},
		{"name": "slope_s077_nort", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "adv": {"ddgi": "off", "rt_shadows": "off"}},
	],
	# 19.11: цена слагаемых материала рельефа без трассировки: вниз на ровное и стены кратера; по одному выключателю:
	# matq1 — качество материала 1 (без боковых проекций, параллакса, анти-повтора), tpom — без параллакса,
	# psh0 — без самозатенения, mic0 — без микроуровня, tone0 — без вариации тона, nrm0 — без нормалей материала
	"soil_perf_mat": [
		{"name": "warm", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -8.0},
		{"name": "down_base", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -55.0, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "down_matq1", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -55.0, "adv": {"ddgi": "off", "rt_shadows": "off"}, "off": ["matq1"]},
		{"name": "down_tpom", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -55.0, "adv": {"ddgi": "off", "rt_shadows": "off"}, "off": ["tpom"]},
		{"name": "down_psh0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -55.0, "adv": {"ddgi": "off", "rt_shadows": "off"}, "off": ["psh0"]},
		{"name": "down_mic0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -55.0, "adv": {"ddgi": "off", "rt_shadows": "off"}, "off": ["mic0"]},
		{"name": "down_tone0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -55.0, "adv": {"ddgi": "off", "rt_shadows": "off"}, "off": ["tone0"]},
		{"name": "down_nrm0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -55.0, "adv": {"ddgi": "off", "rt_shadows": "off"}, "off": ["nrm0"]},
		{"name": "down_base2", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -55.0, "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "crater_base", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "adv": {"ddgi": "off", "rt_shadows": "off"}},
		{"name": "crater_matq1", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "adv": {"ddgi": "off", "rt_shadows": "off"}, "off": ["matq1"]},
		{"name": "crater_tpom", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "adv": {"ddgi": "off", "rt_shadows": "off"}, "off": ["tpom"]},
		{"name": "crater_psh0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "adv": {"ddgi": "off", "rt_shadows": "off"}, "off": ["psh0"]},
		{"name": "crater_mic0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "adv": {"ddgi": "off", "rt_shadows": "off"}, "off": ["mic0"]},
		{"name": "crater_tone0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "adv": {"ddgi": "off", "rt_shadows": "off"}, "off": ["tone0"]},
		{"name": "crater_nrm0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "adv": {"ddgi": "off", "rt_shadows": "off"}, "off": ["nrm0"]},
		{"name": "crater_base2", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "adv": {"ddgi": "off", "rt_shadows": "off"}},
	],
	# 19.11: патч E16b (раннее отсечение по глубине у рельефа с глубиной параллакса): «после» и «до» вперемежку в одном
	# прогоне, без трассировки, масштаб 0,77
	"soil_perf_far": [
		{"name": "warm", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0},
		{"name": "warm_old", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "nofar": 1},
		{"name": "flat_new1", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0},
		{"name": "flat_old1", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "nofar": 1},
		{"name": "flat_new2", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0},
		{"name": "flat_old2", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "nofar": 1},
		{"name": "slope_new1", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31]},
		{"name": "slope_old1", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "nofar": 1},
		{"name": "slope_new2", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31]},
		{"name": "slope_old2", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "nofar": 1},
		{"name": "crater_new1", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231]},
		{"name": "crater_old1", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "nofar": 1},
		{"name": "crater_new2", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231]},
		{"name": "crater_old2", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "nofar": 1},
		{"name": "down_new1", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -55.0},
		{"name": "down_old1", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -55.0, "nofar": 1},
		{"name": "down_new2", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -55.0},
		{"name": "down_old2", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -55.0, "nofar": 1},
	],
	# 19.11: замеры «А / Б» внутри вида (ключ "ab"): патч E16b (Б — без раннего отсечения), пустая пара «то же / то же»
	# (уровень шума метода) и слагаемые материала по одному; без трассировки, масштаб 0,77
	"soil_perf_ab": [
		{"name": "warm", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0]},
		{"name": "flat_far", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"nofar": 1}},
		{"name": "flat_same", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {}},
		{"name": "flat_tpom", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"off": ["tpom"]}},
		{"name": "flat_psh0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"off": ["psh0"]}},
		{"name": "flat_mic0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"off": ["mic0"]}},
		{"name": "flat_tone0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"off": ["tone0"]}},
		{"name": "slope_far", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"nofar": 1}},
		{"name": "slope_same", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {}},
		{"name": "slope_tpom", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"off": ["tpom"]}},
		{"name": "slope_psh0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"off": ["psh0"]}},
		{"name": "slope_mic0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"off": ["mic0"]}},
		{"name": "slope_tone0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"off": ["tone0"]}},
		{"name": "crater_far", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"nofar": 1}},
		{"name": "crater_same", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {}},
		{"name": "crater_tpom", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"off": ["tpom"]}},
		{"name": "crater_psh0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"off": ["psh0"]}},
		{"name": "crater_mic0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"off": ["mic0"]}},
		{"name": "crater_tone0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"off": ["tone0"]}},
	],
	# 19.11: разбор базовой цены материала рельефа замером «А / Б»: matq0 — без текстур, matq1 — только верхняя проекция
	# без параллакса, rag0 — без рваных переходов, s3 — без слабой третьей поверхности; камни; и трассировка целиком:
	# тени по лучам и DDGI (в этих двух видах А — с трассировкой)
	"soil_perf_ab2": [
		{"name": "warm", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0]},
		{"name": "flat_matq0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"off": ["matq0"]}},
		{"name": "flat_matq1", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"off": ["matq1"]}},
		{"name": "flat_rag0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"off": ["rag0"]}},
		{"name": "flat_s3", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"off": ["s3"]}},
		{"name": "flat_nostones", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"nostones": 1}},
		{"name": "flat_rtsh", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"adv": {"rt_shadows": "off"}}},
		{"name": "flat_ddgi", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"adv": {"ddgi": "off"}}},
		{"name": "slope_matq0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"off": ["matq0"]}},
		{"name": "slope_matq1", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"off": ["matq1"]}},
		{"name": "slope_rag0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"off": ["rag0"]}},
		{"name": "slope_s3", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"off": ["s3"]}},
		{"name": "slope_nostones", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"nostones": 1}},
		{"name": "slope_rtsh", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"adv": {"rt_shadows": "off"}}},
		{"name": "slope_ddgi", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"adv": {"ddgi": "off"}}},
		{"name": "crater_matq0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"off": ["matq0"]}},
		{"name": "crater_matq1", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"off": ["matq1"]}},
		{"name": "crater_rag0", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"off": ["rag0"]}},
		{"name": "crater_s3", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"off": ["s3"]}},
		{"name": "crater_nostones", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"nostones": 1}},
		{"name": "crater_rtsh", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"adv": {"rt_shadows": "off"}}},
		{"name": "crater_ddgi", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"adv": {"ddgi": "off"}}},
	],
	# 20.11: пол цены рельефа (без текстур остаётся 29–45 мс кадра): веса поверхностей, нормаль по высотам, шум, тени
	# солнца, тень облаков — по одному; и трассировка заново (в soil_perf_ab2 её пары испортил регулятор разрешения)
	"soil_perf_ab3": [
		{"name": "warm", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0]},
		{"name": "flat_weights", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"perf": 1}},
		{"name": "flat_normal", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"perf": 2}},
		{"name": "flat_noise", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"perf": 3}},
		{"name": "flat_shoff", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"off": ["shoff"]}},
		{"name": "flat_cshadow", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"cshadow": 0}},
		{"name": "flat_rtsh", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"adv": {"rt_shadows": "off"}}},
		{"name": "flat_ddgi", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"adv": {"ddgi": "off"}}},
		{"name": "slope_weights", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"perf": 1}},
		{"name": "slope_normal", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"perf": 2}},
		{"name": "slope_noise", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"perf": 3}},
		{"name": "slope_shoff", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"off": ["shoff"]}},
		{"name": "slope_cshadow", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"cshadow": 0}},
		{"name": "slope_rtsh", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"adv": {"rt_shadows": "off"}}},
		{"name": "slope_ddgi", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"adv": {"ddgi": "off"}}},
		{"name": "crater_weights", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"perf": 1}},
		{"name": "crater_normal", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"perf": 2}},
		{"name": "crater_noise", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"perf": 3}},
		{"name": "crater_shoff", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"off": ["shoff"]}},
		{"name": "crater_cshadow", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"cshadow": 0}},
		{"name": "crater_rtsh", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"adv": {"rt_shadows": "off"}}},
		{"name": "crater_ddgi", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "cshadow": 1, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"adv": {"ddgi": "off"}}},
	],
	# 20.11: быстрый путь расчёта весов поверхностей: fast — Б без него (общий путь); calc — остаток цены расчёта (А: веса
	# посчитаны, одна поверхность; Б: не считаются); multi — цена остальных поверхностей смеси (Б: одна главная);
	# pic_* — кадры для сверки картинки (общий путь, быстрый, быстрый ещё раз)
	"soil_perf_ab4": [
		{"name": "warm", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0]},
		{"name": "flat_fast", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"perf": 5}},
		{"name": "flat_calc", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "perf": 4, "ab": {"perf": 1}},
		{"name": "flat_multi", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"perf": 4}},
		{"name": "flat_pic_slow", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "perf": 5},
		{"name": "flat_pic_fast", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0]},
		{"name": "flat_pic_fast2", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0]},
		{"name": "slope_fast", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"perf": 5}},
		{"name": "slope_calc", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "perf": 4, "ab": {"perf": 1}},
		{"name": "slope_multi", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"perf": 4}},
		{"name": "slope_pic_slow", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "perf": 5},
		{"name": "slope_pic_fast", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31]},
		{"name": "slope_pic_fast2", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31]},
		{"name": "crater_fast", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"perf": 5}},
		{"name": "crater_calc", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "perf": 4, "ab": {"perf": 1}},
		{"name": "crater_multi", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"perf": 4}},
		{"name": "crater_pic_slow", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "perf": 5},
		{"name": "crater_pic_fast", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231]},
		{"name": "crater_pic_fast2", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231]},
	],
	# 20.11: патч GB4 — материал рельефа один раз (в предпроходе): mp — замер «А / Б» без трассировки (Б — как раньше),
	# mp_rt — с трассировкой; pic_* — кадры для сверки картинки (как раньше, новый, новый ещё раз), в конце — мокрый грунт
	"soil_perf_mp": [
		{"name": "warm", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0]},
		{"name": "flat_mp", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"nomp": 1}},
		{"name": "flat_mp_rt", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "ab": {"nomp": 1}},
		{"name": "flat_pic_old", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "nomp": 1},
		{"name": "flat_pic_new", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0]},
		{"name": "flat_pic_new2", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0]},
		{"name": "slope_mp", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"nomp": 1}},
		{"name": "slope_mp_rt", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "ab": {"nomp": 1}},
		{"name": "slope_pic_old", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "nomp": 1},
		{"name": "slope_pic_new", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31]},
		{"name": "slope_pic_new2", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31]},
		{"name": "crater_mp", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "adv": {"ddgi": "off", "rt_shadows": "off"}, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"nomp": 1}},
		{"name": "crater_mp_rt", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "ab": {"nomp": 1}},
		{"name": "crater_pic_old", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "nomp": 1},
		{"name": "crater_pic_new", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231]},
		{"name": "crater_pic_new2", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231]},
		{"name": "wet_pic_old", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "gwet": 1.0, "gpud": 0.5, "nomp": 1},
		{"name": "wet_pic_new", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": -8.0, "tp": [-7507.0, 20628.0], "gwet": 1.0, "gpud": 0.5},
	],
	# 20.11: мокрый грунт и лужи — сверка картинки GB4 с закреплённой камерой ("pose"; у вида от игрока на ровном месте
	# камера на мокром грунте встаёт на разную высоту — кадры несравнимы)
	"soil_perf_wet": [
		{"name": "slope_wet_old", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "gwet": 1.0, "gpud": 0.5, "nomp": 1},
		{"name": "slope_wet_new", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "gwet": 1.0, "gpud": 0.5},
		{"name": "slope_wet_new2", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "gwet": 1.0, "gpud": 0.5},
		{"name": "crater_wet_old", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "gwet": 1.0, "gpud": 0.5, "nomp": 1},
		{"name": "crater_wet_new", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "gwet": 1.0, "gpud": 0.5},
		{"name": "crater_wet_new2", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "gwet": 1.0, "gpud": 0.5},
	],
	# 20.11: ручейки на склонах без движения (rivulet_flow 0): дождь (still), для сравнения — бегущие как было (flow), после
	# дождя (after); серии по 12 кадров — проверка, что узор стоит
	"soil_rivulet": [
		{"name": "slope_still", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "grain": 0.8, "burst": 12, "keep": 3},
		{"name": "slope_flow", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "grain": 0.8, "rflow": 1.0, "burst": 12, "keep": 3},
		{"name": "slope_after", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "grain": 0.0, "burst": 12, "keep": 3},
		{"name": "crater_still", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "grain": 0.8, "burst": 12, "keep": 3},
		{"name": "crater_flow", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "grain": 0.8, "rflow": 1.0, "burst": 12, "keep": 3},
		{"name": "crater_after", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "grain": 0.0, "burst": 12, "keep": 3},
	],
	# 20.11: тонкие неподвижные ручейки-нити (rstyle 0) против русел карты стока (rstyle 1, как было); dbg 3 — R: сила
	# струйки, G: узор (без бликов)
	"soil_rivulet2": [
		{"name": "slope_threads", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "grain": 0.8, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "burst": 12, "keep": 3},
		{"name": "slope_threads_dbg", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "grain": 0.8, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "dbg": 3.0},
		{"name": "slope_channels", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "grain": 0.8, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "rstyle": 1},
		{"name": "slope_channels_dbg", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "grain": 0.8, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -17.06, 53.31], "rstyle": 1, "dbg": 3.0},
		{"name": "crater_threads", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "grain": 0.8, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "burst": 12, "keep": 3},
		{"name": "crater_threads_dbg", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "grain": 0.8, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "dbg": 3.0},
		{"name": "crater_channels", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "grain": 0.8, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "rstyle": 1},
		{"name": "crater_channels_dbg", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "grain": 0.8, "tp": [61.9, 293.4], "pose": [61.9313, 3419.138, 293.4416, -50.65656, 30.45231], "rstyle": 1, "dbg": 3.0},
		{"name": "slope_threads_low", "player": true, "sky": "elev:35", "settle": 120, "ups": "dlss", "clean": 1, "scale": 0.77, "yaw": 0.0, "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "grain": 0.8, "tp": [2430.02, 12938.87], "pose": [2430.02, 1476.281, 12938.87, -35.0, 53.31], "h": 0.6},
	],
	# 20.11: дождь у камеры (TerraRain): слабый / ливень без ветра / ливень с ветром 10 м/с; навес перед камерой (струи с
	# кромки, ветер, капель после дождя), под навесом (капли не проходят крышу); ночь; серии по 6 кадров — движение
	"soil_rainfx": [
		{"name": "heavy_calm", "player": true, "sky": "elev:20", "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "gwet": 1.0, "gpud": 0.6, "pitch": 0.0, "grain": 1.0, "wind": [0.5, 0.0], "burst": 6, "keep": 2},
		{"name": "heavy_wind", "player": true, "sky": "elev:20", "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "gwet": 1.0, "gpud": 0.6, "pitch": 0.0, "grain": 1.0, "wind": [10.0, 270.0, 15.0], "burst": 6, "keep": 2},
		{"name": "shelter_calm", "player": true, "sky": "elev:20", "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "gwet": 1.0, "gpud": 0.6, "pitch": 0.0, "grain": 1.0, "wind": [0.5, 0.0], "shelter": 1, "burst": 6, "keep": 2},
		{"name": "shelter_wind", "player": true, "sky": "elev:20", "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "gwet": 1.0, "gpud": 0.6, "pitch": 0.0, "grain": 1.0, "wind": [8.0, 270.0, 12.0], "shelter": 1, "burst": 6, "keep": 2},
		{"name": "roof_top", "player": true, "sky": "elev:20", "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "gwet": 1.0, "gpud": 0.6, "pitch": -28.0, "grain": 1.0, "wind": [0.5, 0.0], "shelter": 1, "shelter_dy": -1.7, "shelter_at": [3.2, 0.0], "burst": 6, "keep": 2},
		{"name": "under_shelter", "player": true, "sky": "elev:20", "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "gwet": 1.0, "gpud": 0.6, "pitch": 20.0, "grain": 1.0, "wind": [0.5, 0.0], "shelter": 1, "shelter_at": [0.0, 0.0], "burst": 6, "keep": 2},
		{"name": "shelter_after", "player": true, "sky": "elev:20", "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "gwet": 1.0, "gpud": 0.6, "pitch": 0.0, "grain": 0.0, "wind": [0.5, 0.0], "shelter": 1, "shelter_flow": 0.15, "burst": 6, "keep": 2},
		{"name": "puddle_rain", "player": true, "sky": "elev:20", "settle": 150, "ups": "dlss", "clean": 1, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "h": 0.6, "pitch": -12.0, "gwet": 1.0, "gpud": 1.0, "grain": 0.9, "wind": [0.5, 0.0], "gpudcam": 3.0, "burst": 6, "keep": 2},
		{"name": "dry_ground_rain", "player": true, "sky": "elev:20", "settle": 150, "ups": "dlss", "clean": 1, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "h": 0.6, "pitch": -15.0, "gwet": 0.0, "gpud": 0.0, "grain": 0.9, "wind": [0.5, 0.0], "burst": 6, "keep": 2},
		{"name": "night_heavy", "player": true, "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "gwet": 1.0, "gpud": 0.6, "pitch": 0.0, "grain": 1.0, "wind": [4.0, 270.0, 7.0], "sky": "elev:-8", "burst": 6, "keep": 2},
	],
	# 20.11: намокание и лужи по погоде (без ручной мокрости): сценарий тёплого фронта, часы от начала — грунт мокнет
	# по мере дождя, лужи копятся и сохнут после; в index.txt — осадки, мокрость погоды и рельефа
	"soil_wetup": [
		{"name": "t22h", "player": true, "sky": "elev:20", "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "pitch": -14.0, "scenario": "warm_front_24h", "ago": 22.0},
		{"name": "t24h", "player": true, "sky": "elev:20", "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "pitch": -14.0, "scenario": "warm_front_24h", "ago": 24.0},
		{"name": "t25h", "player": true, "sky": "elev:20", "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "pitch": -14.0, "scenario": "warm_front_24h", "ago": 25.0},
		{"name": "t26h", "player": true, "sky": "elev:20", "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "pitch": -14.0, "scenario": "warm_front_24h", "ago": 26.0},
		{"name": "t28h", "player": true, "sky": "elev:20", "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "pitch": -14.0, "scenario": "warm_front_24h", "ago": 28.0},
		{"name": "t30h", "player": true, "sky": "elev:20", "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "pitch": -14.0, "scenario": "warm_front_24h", "ago": 30.0},
		{"name": "t32h", "player": true, "sky": "elev:20", "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "pitch": -14.0, "scenario": "warm_front_24h", "ago": 32.0},
		{"name": "t36h", "player": true, "sky": "elev:20", "settle": 150, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "pitch": -14.0, "scenario": "warm_front_24h", "ago": 36.0},
	],
	# 20.11: звук на открытом месте (патч движка AU1): источник перед камерой на 20 / 300 / 1000 м, запись выхода и
	# разбор — потеря частот против фильтра движка и ISO 9613-1, задержка d / c; wav хлопков в папке прогона
	"soil_sound": [
		{"name": "au1", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "pitch": 0.0, "tp": [-7507.0, 20628.0], "snd": 1},
	],
	# 20.11 (A5): рельеф и лес на пути звука (TerraSoundPaths): вокруг камеры в хвойном поясе — открытое место, место
	# за холмом и за лесом; запись тонов против ожидаемой громкости и среза голоса и модели ISO 9613-2
	"sound_path": [
		{"name": "a5_conifer", "biome": "conifer", "sky": "elev:35", "look": "away", "h": 1.7, "pitch": 0.0, "settle": 60, "snd": "path"},
	],
	# 20.11: эхо от склонов (TerraSoundEcho): хлопок в 30 м впереди на дне кратера «Фудзи 2» (место наборов crater_*:
	# игрок на земле, 1,7 м; поза «как в игре» висит над кратером на 3419 м — там эха нет), лучи по рельефу —
	# отражатели; запись против расчёта узла, wav прямого и эха в папке прогона
	# 21.11 (X2 + X3): среда и реверб — ящик из фанеры, навес, поле; щелчок в 2 м, запись прямого и шины TerraRoom
	"soil_env": [
		{"name": "env_room", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "pitch": 0.0, "snd": "env"},
	],
	# 21.11 (X4): эхо от геометрии — бетонная стена 30 × 10 м в 40 м за камерой на ровном месте, щелчок в 30 м впереди
	# 21.11 (X5): оглушение — тон до и после 5 импульсов по 116 дБА SEL, запись шины Master
	# 22.11: реверб по среде источника — ящик фанеры с проёмом: источник в ящике / камера в ящике / оба в ящике
	"soil_env_src": [
		{"name": "env_src", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "pitch": 0.0, "snd": "env_src"},
	],
	# 22.11: навес стенда дождя с телом физики — среда X2 / X3 под ним (крыша 4 × 3 м на 2,5–2,9 м) и в поле рядом
	"soil_shelter_snd": [
		{"name": "under_shelter_snd", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "pitch": 20.0, "shelter": 1, "shelter_at": [0.0, 0.0], "snd": "env_real"},
		{"name": "open_snd", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "pitch": 0.0, "snd": "env_real"},
	],
	# 22.11 (A6): гром по Few (1986) и Ribner & Roy (1982) — сверка формул, гром на 0,3…30 км (файлы), удар 1 км впереди
	"soil_thunder": [
		{"name": "thunder", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "pitch": 5.0, "snd": "thunder"},
	],
	"soil_hearing": [
		{"name": "hearing", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "pitch": 0.0, "snd": "hearing"},
	],
	# 21.11: хвост леса — однократное рассеяние на стволах (хвойный пояс), щелчок в 2 м, запись шины TerraRoom
	"soil_forest_env": [
		# лес стенда — стволы 0,2 × 20 м по сетке 5 м вокруг камеры на ровном месте (поиск пояса «conifer» дважды давал
		# голый склон; лес Terra у телепорта не успевал достроиться)
		{"name": "forest_env", "player": true, "tp": [-7507.0, 20628.0], "sky": "elev:35", "gwet": 0.0, "yaw": 0.0, "h": 1.7, "pitch": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "scale": 0.77, "snd": "forest"},
	],
	# 21.11: эхо кромки леса — полог стенда 200 × 60 м в 80 м за камерой (без построек), щелчок в 30 м впереди
	"soil_echo_forest": [
		{"name": "echo_forest", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "pitch": 0.0, "snd": "echo_forest"},
	],
	# 21.11: настоящий лес Terra («Фудзияма», не «Фудзи 2»): хвост леса летом и зимой (снег рельефа 0,8 — отклик Коли
	# «зима») в ельнике и в широколиственном лесу; эхо кромки — открытое место (пояс «луг»), кромка в 50–150 м за спиной
	"sound_forest": [
		{"name": "forest_conifer", "biome": "conifer", "sky": "elev:35", "look": "up", "h": 1.7, "pitch": 0.0, "settle": 60, "snd": "forest_real"},
		{"name": "forest_conifer_winter", "biome": "conifer", "sky": "elev:35", "look": "up", "h": 1.7, "pitch": 0.0, "settle": 60, "snd": "forest_winter"},
		{"name": "forest_broadleaf", "biome": "broadleaf", "sky": "elev:35", "look": "up", "h": 1.7, "pitch": 0.0, "settle": 60, "snd": "forest_real"},
		{"name": "echo_edge", "biome": "meadow", "edge_echo": true, "sky": "elev:35", "h": 1.7, "settle": 60, "snd": "echo_edge"},
	],
	"soil_echo_wall": [
		{"name": "echo_wall", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-7507.0, 20628.0], "pitch": 0.0, "snd": "echo_wall"},
	],
	"soil_echo": [
		{"name": "echo_crater", "player": true, "sky": "elev:35", "gwet": 0.0, "settle": 60, "ups": "dlss", "clean": 1, "h": 1.7, "scale": 0.77, "yaw": 0.0, "tp": [-304.0, 101.0], "pitch": 0.0, "snd": "echo"},
	],
	"soil_prec": [
		{"name": "hand_025mm", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "clean": 1, "ups": "dlss", "burst": 36, "h": 0.3, "pitch": -40.0, "slide": 0.25},
		{"name": "hand_1mm", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "clean": 1, "ups": "dlss", "burst": 36, "h": 0.3, "pitch": -40.0, "slide": 1.0},
		{"name": "eye_1mm", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "clean": 1, "ups": "dlss", "burst": 36, "h": 1.7, "pitch": -20.0, "slide": 1.0},
		{"name": "hand_5mm", "player": true, "yaw": 0.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "settle": 60, "clean": 1, "ups": "dlss", "burst": 36, "h": 0.3, "pitch": -40.0, "slide": 5.0},
	],
	"soil_swr": [
		{"name": "knee_sw", "player": true, "yaw": 0.0, "h": 0.6, "pitch": -35.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "swr": 1},
		{"name": "knee_mesh", "player": true, "yaw": 0.0, "h": 0.6, "pitch": -35.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42]},
		{"name": "eye_sw", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -20.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "swr": 1},
		{"name": "eye_mesh", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -20.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42]},
		{"name": "knee_sw_x8", "player": true, "yaw": 0.0, "h": 0.6, "pitch": -35.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "crumbk": 8.0, "swr": 1},
		{"name": "knee_mesh_x8", "player": true, "yaw": 0.0, "h": 0.6, "pitch": -35.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "crumbk": 8.0},
		{"name": "eye_sw_x8", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -20.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "crumbk": 8.0, "swr": 1},
		{"name": "eye_mesh_x8", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -20.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "crumbk": 8.0},
		{"name": "hand_sw_x8", "player": true, "yaw": 0.0, "h": 0.3, "pitch": -40.0, "sky": "elev:35", "gwet": 0.0, "steep": true, "steepg": [0.3, 0.42], "crumbk": 8.0, "swr": 1},
	],
	"soil_slope": [
		{"name": "steep_dry", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -14.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 0.0, "steep": true},
		{"name": "steep_rain", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -14.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "grain": 0.8, "steep": true},
		{"name": "steep_rain_hand", "player": true, "yaw": 0.0, "h": 0.5, "pitch": -28.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "grain": 0.8, "steep": true},
		{"name": "steep_after", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -14.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 0.8, "gpud": 0.4, "grain": 0.0, "steep": true},
		{"name": "steep_dbg1", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -14.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "grain": 0.8, "steep": true, "dbg": 4.0},
		{"name": "steep_dbg2", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -14.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "grain": 0.8, "steep": true, "dbg": 7.0},
		{"name": "steep_dbg5", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -14.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "grain": 0.8, "steep": true, "dbg": 6.0},
		{"name": "steep_close", "player": true, "yaw": 0.0, "h": 1.0, "pitch": -40.0, "sky": "elev:35", "scenario": "warm_front_24h", "ago": 19.0, "gwet": 1.0, "gpud": 0.5, "grain": 0.8, "steep": true},
	],
	"soil_night": [
		{"name": "full_ground", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "night", "moon": "full", "aim": "away_moon"},
		{"name": "full_ground_mg1", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "night", "moon": "full", "aim": "away_moon", "off": ["mg1"]},
		{"name": "full_ground_mg2", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "night", "moon": "full", "aim": "away_moon", "off": ["mg2"]},
		{"name": "full_moon_tilt", "player": true, "yaw": 0.0, "h": 1.7, "pitch": 0.0, "sky": "night", "moon": "full", "aim": "moon", "tilt": 18.0},
		{"name": "full_moon_tilt_vol0", "player": true, "yaw": 0.0, "h": 1.7, "pitch": 0.0, "sky": "night", "moon": "full", "aim": "moon", "tilt": 18.0, "off": ["vol0"]},
		{"name": "full_moon_tilt_vol3", "player": true, "yaw": 0.0, "h": 1.7, "pitch": 0.0, "sky": "night", "moon": "full", "aim": "moon", "tilt": 18.0, "off": ["vol3"]},
		{"name": "full_moon_tilt_mf4", "player": true, "yaw": 0.0, "h": 1.7, "pitch": 0.0, "sky": "night", "moon": "full", "aim": "moon", "tilt": 18.0, "off": ["mf4"]},
		{"name": "full_moon_tilt_fa0", "player": true, "yaw": 0.0, "h": 1.7, "pitch": 0.0, "sky": "night", "moon": "full", "aim": "moon", "tilt": 18.0, "off": ["fa0"]},
		{"name": "full_moon_tilt_vol3mf4", "player": true, "yaw": 0.0, "h": 1.7, "pitch": 0.0, "sky": "night", "moon": "full", "aim": "moon", "tilt": 18.0, "off": ["vol3", "mf4"]},
		{"name": "full_high_fa0", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "night", "moon": "full", "aim": "away_moon", "off": ["fa0"]},
		{"name": "full_high", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "night", "moon": "full", "aim": "away_moon"},
		{"name": "new_ground", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "night", "moon": "new", "aim": "away"},
		{"name": "new_ground_na1", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "night", "moon": "new", "aim": "away", "off": ["na1"]},
		{"name": "new_ground_na2", "player": true, "yaw": 0.0, "h": 1.7, "pitch": -6.0, "sky": "night", "moon": "new", "aim": "away", "off": ["na2"]},
		{"name": "new_high", "player": true, "yaw": 0.0, "h": 145.0, "pitch": -14.0, "sky": "night", "moon": "new", "aim": "away"},
	],
	"ground": [
		{"name": "conifer_down", "biome": "conifer", "shift": [0.0, 0.0], "h": 1.7, "pitch": -30.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 6000},
		{"name": "conifer_eye", "biome": "conifer", "shift": [0.0, 0.0], "h": 1.7, "pitch": -5.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 6000},
		{"name": "conifer_sun", "biome": "conifer", "shift": [0.0, 0.0], "h": 1.7, "pitch": 2.0, "sky": "elev:50", "look": "sun", "probe": true, "wait_ms": 6000},
		{"name": "conifer_away", "biome": "conifer", "shift": [0.0, 0.0], "h": 1.7, "pitch": -5.0, "sky": "elev:50", "look": "away", "probe": true, "wait_ms": 6000},
		{"name": "conifer_b_down", "biome": "conifer", "shift": [31.0, -14.0], "h": 1.7, "pitch": -30.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 6000},
		{"name": "conifer_b_eye", "biome": "conifer", "shift": [31.0, -14.0], "h": 1.7, "pitch": -5.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 6000},
		{"name": "conifer_b_sun", "biome": "conifer", "shift": [31.0, -14.0], "h": 1.7, "pitch": 2.0, "sky": "elev:50", "look": "sun", "probe": true, "wait_ms": 6000},
		{"name": "conifer_b_away", "biome": "conifer", "shift": [31.0, -14.0], "h": 1.7, "pitch": -5.0, "sky": "elev:50", "look": "away", "probe": true, "wait_ms": 6000},
		{"name": "mixed_down", "biome": "mixed", "shift": [0.0, 0.0], "h": 1.7, "pitch": -30.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 6000},
		{"name": "mixed_eye", "biome": "mixed", "shift": [0.0, 0.0], "h": 1.7, "pitch": -5.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 6000},
		{"name": "mixed_sun", "biome": "mixed", "shift": [0.0, 0.0], "h": 1.7, "pitch": 2.0, "sky": "elev:50", "look": "sun", "probe": true, "wait_ms": 6000},
		{"name": "mixed_away", "biome": "mixed", "shift": [0.0, 0.0], "h": 1.7, "pitch": -5.0, "sky": "elev:50", "look": "away", "probe": true, "wait_ms": 6000},
		{"name": "mixed_b_down", "biome": "mixed", "shift": [31.0, -14.0], "h": 1.7, "pitch": -30.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 6000},
		{"name": "mixed_b_eye", "biome": "mixed", "shift": [31.0, -14.0], "h": 1.7, "pitch": -5.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 6000},
		{"name": "mixed_b_sun", "biome": "mixed", "shift": [31.0, -14.0], "h": 1.7, "pitch": 2.0, "sky": "elev:50", "look": "sun", "probe": true, "wait_ms": 6000},
		{"name": "mixed_b_away", "biome": "mixed", "shift": [31.0, -14.0], "h": 1.7, "pitch": -5.0, "sky": "elev:50", "look": "away", "probe": true, "wait_ms": 6000},
		{"name": "broadleaf_down", "biome": "broadleaf", "shift": [0.0, 0.0], "h": 1.7, "pitch": -30.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 6000},
		{"name": "broadleaf_eye", "biome": "broadleaf", "shift": [0.0, 0.0], "h": 1.7, "pitch": -5.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 6000},
		{"name": "broadleaf_sun", "biome": "broadleaf", "shift": [0.0, 0.0], "h": 1.7, "pitch": 2.0, "sky": "elev:50", "look": "sun", "probe": true, "wait_ms": 6000},
		{"name": "broadleaf_away", "biome": "broadleaf", "shift": [0.0, 0.0], "h": 1.7, "pitch": -5.0, "sky": "elev:50", "look": "away", "probe": true, "wait_ms": 6000},
		{"name": "broadleaf_b_down", "biome": "broadleaf", "shift": [31.0, -14.0], "h": 1.7, "pitch": -30.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 6000},
		{"name": "broadleaf_b_eye", "biome": "broadleaf", "shift": [31.0, -14.0], "h": 1.7, "pitch": -5.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 6000},
		{"name": "broadleaf_b_sun", "biome": "broadleaf", "shift": [31.0, -14.0], "h": 1.7, "pitch": 2.0, "sky": "elev:50", "look": "sun", "probe": true, "wait_ms": 6000},
		{"name": "broadleaf_b_away", "biome": "broadleaf", "shift": [31.0, -14.0], "h": 1.7, "pitch": -5.0, "sky": "elev:50", "look": "away", "probe": true, "wait_ms": 6000},
		{"name": "broadleaf_0_ns", "biome": "broadleaf", "shift": [0.0, 0.0], "h": 1.7, "pitch": -35.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 3500, "off": ["aefix", "shoff"]},
		{"name": "broadleaf_0_sh", "biome": "broadleaf", "shift": [0.0, 0.0], "h": 1.7, "pitch": -35.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 3500, "off": ["aefix"]},
		{"name": "broadleaf_1_ns", "biome": "broadleaf", "shift": [17.0, 6.0], "h": 1.7, "pitch": -35.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 3500, "off": ["aefix", "shoff"]},
		{"name": "broadleaf_1_sh", "biome": "broadleaf", "shift": [17.0, 6.0], "h": 1.7, "pitch": -35.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 3500, "off": ["aefix"]},
		{"name": "broadleaf_2_ns", "biome": "broadleaf", "shift": [-9.0, 21.0], "h": 1.7, "pitch": -35.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 3500, "off": ["aefix", "shoff"]},
		{"name": "broadleaf_2_sh", "biome": "broadleaf", "shift": [-9.0, 21.0], "h": 1.7, "pitch": -35.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 3500, "off": ["aefix"]},
		{"name": "broadleaf_3_ns", "biome": "broadleaf", "shift": [31.0, -14.0], "h": 1.7, "pitch": -35.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 3500, "off": ["aefix", "shoff"]},
		{"name": "broadleaf_3_sh", "biome": "broadleaf", "shift": [31.0, -14.0], "h": 1.7, "pitch": -35.0, "sky": "elev:50", "look": "sun_side", "probe": true, "wait_ms": 3500, "off": ["aefix"]},
	],
	"light_dbg": [
		# 14.11, DDGI: крона — рассеивающая среда (движок DG-M, raytracing_scattering): sc0 — оболочка, как было,
		# sc3 / sc5 / sc8 — доля света остановленного луча, идущая дальше (0.3 / 0.5 / 0.8). Экспозиция как есть.
		# локальная экспозиция (LocalExposureEffect): lx — сжатие теней 0.6, lx4 — 0.4, lxb — её основа (отладка)
		{"name": "conifer_lx", "biome": "conifer", "sky": "elev:35", "look": "away", "h": 1.7, "pitch": -4.0, "probe": true, "wait_ms": 6000, "off": ["lx"]},
		{"name": "meadow_base", "biome": "meadow", "sky": "elev:35", "look": "away", "h": 1.7, "pitch": -8.0, "probe": true, "wait_ms": 6000},
		{"name": "meadow_lx", "biome": "meadow", "sky": "elev:35", "look": "away", "h": 1.7, "pitch": -8.0, "probe": true, "wait_ms": 6000, "off": ["lx"]},
		# итог экспозиции: локальная + отброс 25 % + доля 0.8 — лес, ствол, луг, широколиственный
		{"name": "conifer_sc0", "biome": "conifer", "sky": "elev:35", "look": "away", "h": 1.7, "pitch": -4.0, "probe": true, "wait_ms": 15000, "off": ["sc0"]},
		{"name": "conifer_sc3", "biome": "conifer", "sky": "elev:35", "look": "away", "h": 1.7, "pitch": -4.0, "probe": true, "wait_ms": 15000, "off": ["sc3"]},
		{"name": "conifer_sc5", "biome": "conifer", "sky": "elev:35", "look": "away", "h": 1.7, "pitch": -4.0, "probe": true, "wait_ms": 15000, "off": ["sc5"]},
		{"name": "conifer_sc8", "biome": "conifer", "sky": "elev:35", "look": "away", "h": 1.7, "pitch": -4.0, "probe": true, "wait_ms": 15000, "off": ["sc8"]},
		{"name": "conifer_sc5_fin", "biome": "conifer", "sky": "elev:35", "look": "away", "h": 1.7, "pitch": -4.0, "probe": true, "wait_ms": 15000, "off": ["sc5", "lx", "lc25", "amt08"]},
		{"name": "bark_sc0", "tree": 0, "break": "", "aim": "trunk", "dist": 1.4, "h": 1.5, "sky": "elev:35", "probe": true, "wait_ms": 15000, "off": ["sc0"]},
		{"name": "bark_sc5", "tree": 0, "break": "", "aim": "trunk", "dist": 1.4, "h": 1.5, "sky": "elev:35", "probe": true, "wait_ms": 15000, "off": ["sc5"]},
		{"name": "meadow_sc0", "biome": "meadow", "sky": "elev:35", "look": "away", "h": 1.7, "pitch": -8.0, "probe": true, "wait_ms": 15000, "off": ["sc0"]},
		{"name": "meadow_sc5", "biome": "meadow", "sky": "elev:35", "look": "away", "h": 1.7, "pitch": -8.0, "probe": true, "wait_ms": 15000, "off": ["sc5"]},
		{"name": "meadow_fin", "biome": "meadow", "sky": "elev:35", "look": "away", "h": 1.7, "pitch": -8.0, "probe": true, "wait_ms": 6000, "off": ["lx", "lc25", "amt08"]},
		{"name": "bark_fin", "tree": 0, "break": "", "aim": "trunk", "dist": 1.4, "h": 1.5, "sky": "elev:35", "probe": true, "wait_ms": 6000, "off": ["lx", "lc25", "amt08"]},
		{"name": "broadleaf_base", "biome": "broadleaf", "sky": "elev:35", "look": "away", "h": 1.7, "pitch": -4.0, "probe": true, "wait_ms": 6000},
		{"name": "broadleaf_fin", "biome": "broadleaf", "sky": "elev:35", "look": "away", "h": 1.7, "pitch": -4.0, "probe": true, "wait_ms": 6000, "off": ["lx", "lc25", "amt08"]},
		{"name": "broadleaf_sun_fin", "biome": "broadleaf", "sky": "elev:35", "look": "sun", "h": 1.7, "pitch": -4.0, "probe": true, "wait_ms": 6000, "off": ["lx", "lc25", "amt08"]},
	],
	# 14.11: аналитический край альфы движка (AA1, render_mode alpha_fringe) на листве, цветах, плодах: aa — как есть
	# (со сборкой Mariner — край), aa_off — те же виды с прежним порогом (TerraEngine.override aa1 = false)
	"aa": [
		{"name": "summit", "player": true, "yaw": 0.0, "h": 1.65, "pitch": -2.0},
		{"name": "meadow_eye", "biome": "meadow", "h": 1.7, "pitch": -10.0, "look": "across"},
		{"name": "bog_eye", "biome": "bog", "h": 1.7, "pitch": -12.0, "look": "across"},
		{"name": "conifer_eye", "biome": "conifer", "h": 1.7, "pitch": -14.0, "look": "up"},
		{"name": "tree_crown", "tree": 0, "break": "", "aim": "trunk", "dist": 5.0, "h": 1.6, "pitch_up": 0.5},
	],
	# 14.11: тот же край AA1 с другим сглаживанием: FSR 3.1 (стенд движка: кайма + FSR 3.1 — лучшая связка) и DLAA
	# (DLSS при 100 %); динамическое разрешение на время набора выкл.
	"aa_fsr3": [
		{"name": "summit", "player": true, "yaw": 0.0, "h": 1.65, "pitch": -2.0},
		{"name": "meadow_eye", "biome": "meadow", "h": 1.7, "pitch": -10.0, "look": "across"},
		{"name": "bog_eye", "biome": "bog", "h": 1.7, "pitch": -12.0, "look": "across"},
		{"name": "conifer_eye", "biome": "conifer", "h": 1.7, "pitch": -14.0, "look": "up"},
		{"name": "tree_crown", "tree": 0, "break": "", "aim": "trunk", "dist": 5.0, "h": 1.6, "pitch_up": 0.5},
	],
	"aa_dlaa": [
		{"name": "summit", "player": true, "yaw": 0.0, "h": 1.65, "pitch": -2.0},
		{"name": "meadow_eye", "biome": "meadow", "h": 1.7, "pitch": -10.0, "look": "across"},
		{"name": "bog_eye", "biome": "bog", "h": 1.7, "pitch": -12.0, "look": "across"},
		{"name": "conifer_eye", "biome": "conifer", "h": 1.7, "pitch": -14.0, "look": "up"},
		{"name": "tree_crown", "tree": 0, "break": "", "aim": "trunk", "dist": 5.0, "h": 1.6, "pitch_up": 0.5},
	],
	"aa_off": [
		{"name": "summit", "player": true, "yaw": 0.0, "h": 1.65, "pitch": -2.0},
		{"name": "meadow_eye", "biome": "meadow", "h": 1.7, "pitch": -10.0, "look": "across"},
		{"name": "bog_eye", "biome": "bog", "h": 1.7, "pitch": -12.0, "look": "across"},
		{"name": "conifer_eye", "biome": "conifer", "h": 1.7, "pitch": -14.0, "look": "up"},
		{"name": "tree_crown", "tree": 0, "break": "", "aim": "trunk", "dist": 5.0, "h": 1.6, "pitch_up": 0.5},
	],
	# 13.11: излом ЛКМ (stand_tree_break.gd): дерево у игрока — до, ствол сломан (3 с физики), ветвь другого дерева
	"break": [
		{"name": "tree_before", "tree": 0, "break": "", "aim": "trunk", "dist": 3.0, "h": 1.5},
		{"name": "trunk_broken", "tree": 0, "break": "trunk", "aim": "trunk", "dist": 3.0, "h": 1.5},
		{"name": "trunk_fallen_wide", "tree": 0, "break": "", "aim": "trunk", "dist": 16.0, "h": 4.0},
		{"name": "limb_before", "tree": 1, "break": "", "aim": "limb"},
		{"name": "limb_broken", "tree": 1, "break": "limb", "aim": "limb"},
	],
	# 13.11: поджог СКМ (stand_tree_fire.gd): третье по близости дерево — поджог у ствола, огонь идёт вверх; ночью — то же
	"fire": [
		{"name": "fire_start", "tree": 2, "break": "fire", "aim": "trunk", "dist": 18.0, "h": 2.2, "pitch_up": 0.3, "open": true},
		{"name": "fire_crown", "tree": 2, "break": "", "aim": "trunk", "dist": 18.0, "h": 2.2, "pitch_up": 0.3, "open": true},
		{"name": "fire_late", "tree": 2, "break": "", "aim": "trunk", "dist": 18.0, "h": 2.2, "pitch_up": 0.3, "open": true},
		{"name": "night_fire_start", "tree": 3, "break": "fire", "aim": "trunk", "dist": 18.0, "h": 2.2, "pitch_up": 0.3, "open": true, "sky": "night", "moon": "new"},
		{"name": "night_fire_crown", "tree": 3, "break": "", "aim": "trunk", "dist": 18.0, "h": 2.2, "pitch_up": 0.3, "open": true, "sky": "night", "moon": "new"},
	],
}
const WAIT_MIN_MS := 6000          ## после переноса камеры — не раньше (стриминг рельефа, трава вокруг)
const WAIT_MAX_MS := 120000        ## не дольше (лес не достроился — пометка в index.txt)
const FOREST_WAIT_MS := 900000

var _set := "cover"
var _list: Array = []
var _g: StandGame
var _state := "load"
var _t0 := 0
var _i := -1
var _dir := ""
var _index := PackedStringArray()
var _frames: Array[float] = []
var _gpu_ms: Array[float] = []        ## 16.11: время отрисовки на GPU и CPU по замеру движка (кадр по часам упирается в vsync)
var _cpu_ms: Array[float] = []
var _measure_on := false
var _prof := {}                       ## 19.11: время GPU по проходам движка: имя метки → мс по кадрам (запуск с --gpu-profile)
var _prof_frames := 0
var _prof_bad := 0
var _prof_last := 0
var _prof_order := PackedStringArray()
var _skyq0 := -1
var _ab := {}                         ## 19.11: сравнение «А / Б» внутри одного вида: {"i": фаза, "t0": кадр, "acc": [{имя: [мс]}, {…}]}
var _ab_done := false
var _snd: RefCounted = null             ## 20.11: замер звука AU1 (test/stand_sound_probe.gd), ключ вида "snd"
var _snd_done := false
var _ab_note := ""
var _last_us := 0
var _n := 0
var _note := ""
var _burst: Array[Image] = []
var _burst_note := ""
var _spin_last: Image
var _burst_scale: Array[float] = []
var _slide_x0 := []
var _walk_x0 := []
var _tp_key := ""
var _cl0: Array = []
var _slide_log: Array[Vector2] = []
var _sky0 := {}
var _origin := Vector2.INF       ## место игрока на старте — от него ищутся места поясов (игрока двигаем за камерой)


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0 and a[0] != "":
		_set = a[0]
	if OS.get_environment("SHOTS") != "":
		_set = OS.get_environment("SHOTS")
	if not SETS.has(_set):
		push_error("stand_shots: нет набора «%s» (есть: %s)" % [_set, ", ".join(SETS.keys())])
		_set = "views"
	_list = SETS[_set]
	if _set == "aa_off":
		TerraEngine.override = {"aa1": false}     # до сборки растений: варианты шейдеров без TERRA_AA1
	_dir = "user://shots/%s_%s" % [_set, Time.get_datetime_string_from_system().replace(":", "-")]
	DirAccess.make_dir_recursive_absolute(_dir)
	_start.call_deferred()
	_t0 = Time.get_ticks_msec()


func _start() -> void:
	# проба 18.11: мелкая крошка в текстуре земли (вариант 3) — только в этом наборе; до сборки стенда
	if _set == "soil_crumb3":
		TerraMaterialLab.ground_crumb_r = 0.011
		TerraMaterialLab.ground_crumb_amp = 0.6
	# 17.11: память машины на старте — в лог (падения «Parameter mem is null» = системе нечего выделить)
	var mi := OS.get_memory_info()
	print("ОЗУ на старте: всего %d МБ, свободно %d МБ, доступно %d МБ; процесс %d МБ" % [int(mi.get("physical", 0)) >> 20,
		int(mi.get("free", 0)) >> 20, int(mi.get("available", 0)) >> 20, int(OS.get_static_memory_usage()) >> 20])
	StandSettings.load_and_apply()
	StandGame.no_pom_depth = _set.ends_with("_nz")      # 19.11: наборы *_nz — рельеф без записи глубины параллакса (цена TERRA_POMZ)
	StandGame.variant = "soil" if _set.begins_with("soil") else ""      # 14.11: наборы soil* — стенд «Фудзи 2» (одна земля)
	_g = load("res://stand/game.tscn").instantiate()
	get_root().add_child(_g)


func _process(_d: float) -> bool:
	_n += 1
	for i in _pin_met.size():           # метеоры снимка — застыли посреди пролёта (первый — уже пролетел, только след)
		var m: Dictionary = _pin_met[i]
		m["t"] = float(m["dur"]) * (1.3 if i == 0 else 0.45 + 0.1 * i)
	var now := Time.get_ticks_usec()
	if _last_us > 0:
		_frames.append(float(now - _last_us) / 1000.0)
	var vp_rid := get_root().get_viewport_rid()
	if not _measure_on:
		RenderingServer.viewport_set_measure_render_time(vp_rid, true)
		_measure_on = true
	else:
		_gpu_ms.append(RenderingServer.viewport_get_measured_render_time_gpu(vp_rid))
		_cpu_ms.append(RenderingServer.viewport_get_measured_render_time_cpu(vp_rid) + RenderingServer.get_frame_setup_time_cpu())
		_prof_step()
	_last_us = now
	match _state:
		"load":
			if _g == null or not _g.built:
				return Time.get_ticks_msec() - _t0 > 600000
			_state = "forest"
			_t0 = Time.get_ticks_msec()
		"forest":
			var left := _left()
			if left == "" or Time.get_ticks_msec() - _t0 > FOREST_WAIT_MS:
				_begin()
				return not _next()
		"wait":
			var waited := Time.get_ticks_msec() - _t0
			if waited >= int(_list[_i].get("wait_ms", WAIT_MIN_MS)) and (_left() == "" or waited > WAIT_MAX_MS):
				if waited > WAIT_MAX_MS:
					_note = "не достроилось за %.0f с: %s" % [waited / 1000.0, _left()]
				_frames.clear()
				_gpu_ms.clear()
				_cpu_ms.clear()
				_prof.clear()
				_prof_frames = 0
				_prof_bad = 0
				_regound()
				_aud_start()
				_state = "frames"
				_t0 = _n
		"frames":
			var vb: Dictionary = _list[_i]
			if str(vb.get("break", "")) != "" and not _clicked:
				_clicked = true
				var what: String = _g.player.ignite_at_view() if str(vb["break"]) == "fire" else _g.player.break_at_view()
				_note = "клик: " + (what if what != "" else "мимо")
				_t0 = _n
				if vb.has("pitch_up"):
					_g.free_cam.rotate_object_local(Vector3.RIGHT, float(vb["pitch_up"]))
				return false
			if _n - _t0 > (200 if _clicked else int(vb.get("settle", 20))):          # 20 кадров: TAA / DLSS устоялись; излом — 200 кадров физики
				if vb.has("ab") and not _ab_done:
					_state = "ab"
					return false
				if vb.has("snd") and not _snd_done:
					_snd = load("res://test/stand_sound_probe.gd").new(get_root(), _dir, _g.get("sound"), _g, str(vb["snd"]) if str(vb["snd"]) in ["path", "echo", "env", "echo_wall", "hearing", "forest", "echo_forest", "forest_real", "forest_winter", "echo_edge", "env_src", "env_real", "thunder"] else "air")
					_state = "snd"
					return false
				if int(vb.get("burst", 0)) > 1:
					_burst.clear()
					_state = "burst"
					return false
				_shot()
				return not _next()
		"ab":
			if _ab_step(_list[_i]):
				_ab_done = true
				_state = "frames"
		"snd":
			if _snd.call("step", _d):
				_snd_done = true
				for ln in _snd.call("lines"):
					_index.append("  " + str(ln))
				_note = str(_snd.get("summary"))
				print(_note)
				_snd = null
				_state = "frames"
		"burst":
			# 18.11: серия подряд идущих кадров — мерцание / дрожание картинки (камера стоит) и шлейф при повороте ("spin")
			var vq: Dictionary = _list[_i]
			_burst.append(get_root().get_texture().get_image())
			var vpb := get_root().get_viewport()
			# "steps": [кадр, масштаб, кадр, масштаб, …] — смена масштаба 3D посреди серии (то же, что делает регулятор
			# динамического разрешения): что происходит с картинкой сразу после шага
			var stp: Array = vq.get("steps", [])
			for si in range(0, stp.size() - 1, 2):
				if int(stp[si]) == _burst.size():
					vpb.scaling_3d_scale = float(stp[si + 1])
			_burst_scale.append(vpb.scaling_3d_scale if vq.has("steps") else (float(vpb.call("get_dynamic_resolution_scale")) if vpb.has_method("get_dynamic_resolution_scale") else vpb.scaling_3d_scale))
			if vq.has("slide"):
				# медленный сдвиг камеры вбок на "slide" мм за кадр: шаг float32 вдали от нуля мира — камера стоит, потом
				# прыгает; пишется положение камеры (как его хранит движок) и сдвиг картинки
				if _slide_x0.is_empty():
					_slide_x0 = [_g.free_cam.global_position, float(_g.free_cam.global_position.x), float(_g.free_cam.global_position.z)]
				var k := float(_burst.size())
				var right: Vector3 = _g.free_cam.global_transform.basis.x
				_g.free_cam.global_position = (_slide_x0[0] as Vector3) + right * (k * float(vq["slide"]) * 0.001)
				var gp: Vector3 = _g.free_cam.global_position
				_slide_log.append(Vector2((float(gp.x) - float(_slide_x0[1])) * 1000.0, (float(gp.z) - float(_slide_x0[2])) * 1000.0))
			if vq.has("walk"):
				# 18.11: ход вперёд на "walk" м за кадр на той же высоте над землёй, с поворотом "turn" град. за кадр —
				# как игрок идёт и осматривается: мерцание дальнего плана и линии в движении
				if _walk_x0.is_empty():
					var p0: Vector3 = _g.free_cam.global_position
					var g0: float = _g.terrain.height_local(p0.x, p0.z)
					_walk_x0 = [_g.free_cam.global_transform, p0.y - (g0 if not is_nan(g0) else p0.y)]
				var fw: Vector3 = -_g.free_cam.global_transform.basis.z
				fw.y = 0.0
				var np: Vector3 = _g.free_cam.global_position + fw.normalized() * float(vq["walk"])
				var gh: float = _g.terrain.height_local(np.x, np.z)
				if not is_nan(gh):
					np.y = gh + float(_walk_x0[1])
				_g.free_cam.global_position = np
				if vq.has("turn"):
					_g.free_cam.rotate_y(deg_to_rad(float(vq["turn"])))
			var own := int(vq.get("spin_cam", 0)) > 0      # поворот самой свободной камерой (её _process), как в игре
			if vq.has("spin"):
				if own:
					if not _g.free_cam.is_processing():
						_g.free_cam.process_priority = int(vq.get("cam_prio", -1000))
						_g.free_cam.yaw = _g.free_cam.rotation.y
						_g.free_cam.pitch = _g.free_cam.rotation.x
						_g.free_cam.set_process(true)
					_g.free_cam.yaw += deg_to_rad(float(vq["spin"]))
				else:
					_g.free_cam.rotate_y(deg_to_rad(float(vq["spin"])))
			if _burst.size() >= int(vq.get("burst", 0)):
				if vq.has("spin"):
					# эталон: камера остановилась в последнем положении серии — тот же вид, но устоявшийся
					if own:
						_g.free_cam.yaw -= deg_to_rad(float(vq["spin"]))
					else:
						_g.free_cam.rotate_y(-deg_to_rad(float(vq["spin"])))
					_spin_last = _burst[_burst.size() - 1]
					_state = "spin_ref"
					_t0 = _n
					return false
				_burst_stats(vq)
				_shot()
				return not _next()
		"spin_ref":
			if _n - _t0 > 40:
				var vr: Dictionary = _list[_i]
				var ref: Image = get_root().get_texture().get_image()
				_burst_stats(vr)
				_burst_note += "; " + _spin_compare(_spin_last, ref)
				if _g.free_cam.is_processing():
					_g.free_cam.set_process(false)
					_g.free_cam.process_priority = -1000
				ref.save_png("%s/%02d_%s_ref.png" % [_dir, _i + 1, str(vr["name"])])
				_shot()
				return not _next()
	return false


## Профиль яркости полосы кадра по столбцам без плавной составляющей (для поиска сдвига по горизонтали).
func _col_profile(im: Image, r: Rect2i) -> PackedFloat32Array:
	var c: Image = im.get_region(r)
	c.convert(Image.FORMAT_L8)
	var d := c.get_data()
	var pr := PackedFloat32Array()
	pr.resize(r.size.x)
	for x in r.size.x:
		var a := 0.0
		for y in r.size.y:
			a += float(d[y * r.size.x + x])
		pr[x] = a / float(r.size.y)
	var out := PackedFloat32Array()
	out.resize(r.size.x)
	var w := 40
	for x in r.size.x:
		var a := 0.0
		var n := 0
		for k in range(maxi(0, x - w), mini(r.size.x, x + w + 1)):
			a += pr[k]
			n += 1
		out[x] = pr[x] - a / float(n)
	return out


## Сдвиг (пикс.) профиля b относительно a с наибольшей корреляцией, в пределах ±lim; [сдвиг, корреляция].
func _profile_shift(a: PackedFloat32Array, b: PackedFloat32Array, lim: int) -> Array:
	var best := -2.0
	var bs := 0
	var n := a.size()
	for s in range(-lim, lim + 1):
		var sa := 0.0
		var sb := 0.0
		var saa := 0.0
		var sbb := 0.0
		var sab := 0.0
		var cnt := 0
		for x in range(lim + 40, n - lim - 40):
			var u := a[x]
			var v := b[x + s]
			sa += u; sb += v; saa += u * u; sbb += v * v; sab += u * v
			cnt += 1
		var cov := sab - sa * sb / float(cnt)
		var den := sqrt(maxf((saa - sa * sa / float(cnt)) * (sbb - sb * sb / float(cnt)), 1e-9))
		var c := cov / den
		if c > best:
			best = c
			bs = s
	return [bs, best]


## Поворот: последний кадр серии против устоявшегося кадра ТОГО ЖЕ вида. Небо и горизонт должны стоять на месте
## (сдвиг 0); сдвиг неба при нуле у горизонта — небо отстаёт от камеры в самих кадрах (не в генераторе кадров).
func _spin_compare(last: Image, ref: Image) -> String:
	var w := last.get_width()
	var h := last.get_height()
	var bands := {"небо верх": Rect2i(0, h / 40, w * 4 / 5, h / 9), "небо у горизонта": Rect2i(0, h / 7, w * 4 / 5, h / 9),
		"горизонт": Rect2i(0, h * 3 / 10, w * 4 / 5, h / 8)}
	var out := []
	for bn in bands:
		var r: Rect2i = bands[bn]
		var sh := _profile_shift(_col_profile(ref, r), _col_profile(last, r), 90)
		out.append("%s %d пикс. (корр. %.2f)" % [bn, int(sh[0]), float(sh[1])])
	return "поворот против стоящего кадра: " + ", ".join(out)


## Серия кадров: средняя разница соседних кадров (0..255) в окне земли и в окне неба, и на сколько пикселей картинка
## «съезжает» между кадрами (сдвиг с наименьшей разницей; 0,0 — стоит на месте). Кадры серии сохраняются рядом.
func _burst_stats(v: Dictionary) -> void:
	var w := _burst[0].get_width()
	var h := _burst[0].get_height()
	var wins := {"земля": Rect2i(w / 2 - 160, h * 2 / 3 - 90, 320, 180), "небо": Rect2i(w / 2 - 160, h / 12, 320, 120)}
	var out := []
	for wn in wins:
		var r: Rect2i = wins[wn]
		var ls := []
		for im in _burst:
			var c: Image = im.get_region(r)
			c.convert(Image.FORMAT_L8)
			ls.append(c.get_data())
		var md := 0.0
		var shifts := {}
		for i in range(1, ls.size()):
			var a: PackedByteArray = ls[i - 1]
			var b: PackedByteArray = ls[i]
			var best := 1e18
			var bs := Vector2i.ZERO
			var sad0 := 0.0
			for sh in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2), Vector2i(3, 0), Vector2i(-3, 0)]:
				var sad := 0.0
				var cnt := 0
				for y in range(4, r.size.y - 4, 3):
					for x in range(4, r.size.x - 4, 3):
						sad += absf(float(a[y * r.size.x + x]) - float(b[(y + sh.y) * r.size.x + x + sh.x]))
						cnt += 1
				sad /= float(cnt)
				if sh == Vector2i.ZERO:
					sad0 = sad
				if sad < best - 1e-6:
					best = sad
					bs = sh
			md += sad0
			var key := "%d,%d" % [bs.x, bs.y]
			shifts[key] = int(shifts.get(key, 0)) + 1
			if bs != Vector2i.ZERO and wn == "земля":
				shifts["кадры"] = str(shifts.get("кадры", "")) + " %d(%d,%d)" % [i, bs.x, bs.y]
			if wn == "земля" and sad0 > 1.0:
				shifts["скачки разницы"] = str(shifts.get("скачки разницы", "")) + " %d:%.1f" % [i, sad0]
		out.append("%s: разница кадров %.2f, сдвиги %s" % [wn, md / float(ls.size() - 1), str(shifts)])
	_burst_note = "серия %d: %s" % [_burst.size(), "; ".join(out)]
	# масштаб динамического разрешения по кадрам: шаги масштаба против сдвигов картинки
	var sc_txt := []
	for i in _burst_scale.size():
		if i == 0 or absf(_burst_scale[i] - _burst_scale[i - 1]) > 0.001:
			sc_txt.append("к%d: %.2f" % [i, _burst_scale[i]])
	_burst_note += "; масштаб кадра: " + ", ".join(sc_txt)
	_burst_scale.clear()
	if not _walk_x0.is_empty():
		_g.free_cam.global_transform = _walk_x0[0]
		_walk_x0 = []
	if not _slide_log.is_empty():
		# по кадрам: где камера на самом деле (мм от начала, x / z) и на сколько пикселей съехала картинка у земли
		var r2 := Rect2i(w / 2 - 200, h * 2 / 3 - 90, 400, 180)
		var prof := []
		for im in _burst:
			prof.append(_col_profile(im, r2))
		var parts := []
		for i in range(1, _burst.size()):
			var sh := _profile_shift(prof[i - 1], prof[i], 12)
			parts.append("%d: %.2f/%.2f мм, %d пикс." % [i, _slide_log[i - 1].x, _slide_log[i - 1].y, int(sh[0])])
		_burst_note += "; сдвиг камеры по кадрам: " + "; ".join(parts)
		_g.free_cam.global_position = _slide_x0[0]
		_slide_log.clear()
		_slide_x0 = []
	var nm := str(v["name"])
	var keep: int = _burst.size() if v.has("spin") else mini(int(v.get("keep", 3)), _burst.size())
	for i in keep:
		_burst[i].save_png("%s/%02d_%s_s%d.png" % [_dir, _i + 1, nm, i])
	_burst.clear()


var _adv0 := {}


## 19.11: время GPU по проходам. Движок ставит метки времени по ходу кадра, если запущен с --gpu-profile
## (shots.bat ставит ключ для наборов soil_perf*); время прохода = метка следующего − своя. Одноимённые метки
## кадра складываются. Кадр с мусором в метках (отрицательное или больше 10 с) не берётся и считается отдельно.
func _prof_step() -> void:
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		return
	var n := int(rd.get_captured_timestamps_count())
	var fr := int(rd.get_captured_timestamps_frame())
	if n < 2 or fr == _prof_last:
		return
	_prof_last = fr
	var seen := {}
	var order := PackedStringArray()
	for i in n - 1:
		var ms := (float(rd.get_captured_timestamp_gpu_time(i + 1)) - float(rd.get_captured_timestamp_gpu_time(i))) / 1.0e6
		if ms < 0.0 or ms > 10000.0:
			_prof_bad += 1
			return
		var nm := str(rd.get_captured_timestamp_name(i))
		if not seen.has(nm):
			order.append(nm)
		seen[nm] = float(seen.get(nm, 0.0)) + ms
	_prof_frames += 1
	if order.size() >= _prof_order.size():
		_prof_order = order
	for k in seen:
		if not _prof.has(k):
			_prof[k] = []
		(_prof[k] as Array).append(seen[k])
	if _state == "ab" and not _ab.is_empty() and _n - int(_ab["t0"]) > AB_SKIP:
		var acc: Dictionary = (_ab["acc"] as Array)[int(_ab["i"]) % 2]
		var tot := 0.0
		for k in seen:
			if not acc.has(k):
				acc[k] = []
			(acc[k] as Array).append(seen[k])
			tot += float(seen[k])
		if not acc.has("_сумма"):
			acc["_сумма"] = []
		(acc["_сумма"] as Array).append(tot)


const AB_SKIP := 12          ## кадров после переключения не считаются (метки времени отстают, история DLSS)
const AB_TAKE := 36          ## кадров замера на фазу
const AB_CYCLES := 6         ## пар «А, Б»


## 19.11: "ab": {ключи вида} — замер «А / Б» в одном виде: вид как есть (А) и с ключами "ab" поверх (Б) чередуются
## AB_CYCLES раз по AB_TAKE кадров; время между прогонами и между видами плавает на 3–5 мс, а чередование его делит
## поровну. Переключаются только лёгкие ключи: "nofar", "off", "adv", "probes", "pomz", "nostones", "skyq".
func _ab_apply(v: Dictionary, second: bool) -> void:
	var w := v.duplicate(true)
	if second:
		for k in (v["ab"] as Dictionary):
			w[k] = v["ab"][k]
	_apply_off(w)
	_set_far(w)
	_set_cost(w)
	# смена "adv" заново применяет качество и с ним регулятор разрешения — выключаем, как в начале вида (иначе масштаб
	# плывёт: 20.11 так были испорчены пары с трассировкой в soil_perf_ab2)
	var vpd := get_root().get_viewport()
	_g._dr_target_ms = 0.0
	if "dynamic_resolution_enabled" in vpd:
		vpd.set("dynamic_resolution_enabled", false)
	_set_flick(w)
	if _g.terrain != null and _g.terrain.renderer != null:
		_g.terrain.renderer.material.set_shader_parameter("perf_dbg", int(w.get("perf", 0)))
	if _g.sky != null and w.has("cshadow"):
		_g.sky.cloud_shadows = int(w["cshadow"]) > 0


func _ab_step(v: Dictionary) -> bool:
	if _ab.is_empty():
		_ab = {"i": 0, "t0": _n, "acc": [{}, {}]}
		_ab_apply(v, false)
		return false
	if _n - int(_ab["t0"]) < AB_SKIP + AB_TAKE:
		return false
	_ab["i"] = int(_ab["i"]) + 1
	_ab["t0"] = _n
	if int(_ab["i"]) < AB_CYCLES * 2:
		_ab_apply(v, int(_ab["i"]) % 2 == 1)
		return false
	_ab_apply(v, false)
	var a: Dictionary = (_ab["acc"] as Array)[0]
	var b: Dictionary = (_ab["acc"] as Array)[1]
	var rows: Array = []
	var names := {}
	for k in a:
		names[k] = true
	for k in b:
		names[k] = true
	var na := (a.get("_сумма", []) as Array).size()
	var nb := (b.get("_сумма", []) as Array).size()
	var path := _dir + "/perf_ab.csv"
	var f: FileAccess
	if FileAccess.file_exists(path):
		f = FileAccess.open(path, FileAccess.READ_WRITE)
		f.seek_end()
	else:
		f = FileAccess.open(path, FileAccess.WRITE)
		f.store_line("вид;проход;А_мс;Б_мс;Б−А;кадров_А;кадров_Б")
	for k in names:
		var ma := _med0(a.get(k, []), na)
		var mb := _med0(b.get(k, []), nb)
		rows.append([str(k).strip_edges(), ma, mb])
		f.store_line("%s;%s;%.3f;%.3f;%.3f;%d;%d" % [str(v["name"]), str(k).strip_edges(), ma, mb, mb - ma, na, nb])
	f.close()
	rows.sort_custom(func(x, y): return absf(float(x[2]) - float(x[1])) > absf(float(y[2]) - float(y[1])))
	var top := PackedStringArray()
	for i in mini(6, rows.size()):
		top.append("%s %.1f → %.1f (%+.1f)" % [rows[i][0], float(rows[i][1]), float(rows[i][2]), float(rows[i][2]) - float(rows[i][1])])
	_ab_note = "А / Б (%s), мс GPU, кадров %d / %d: %s" % [str(v["ab"]), na, nb, "; ".join(top)]
	_ab = {}
	return true


func _med0(arr: Array, n: int) -> float:
	var a := arr.duplicate()
	while a.size() < n:
		a.append(0.0)
	if a.is_empty():
		return 0.0
	a.sort()
	return float(a[a.size() / 2])


## Медианы по проходам за кадры вида (нет метки в кадре — ноль) → строки в perf.csv и сводка для index.txt.
func _prof_report(view: String, gpu_med: float) -> String:
	if _prof_frames < 3:
		return ""
	var rows: Array = []
	var total := 0.0
	var names: Array = Array(_prof_order)
	for k in _prof:
		if not (k in names):
			names.append(k)
	for k in names:
		if not _prof.has(k):
			continue
		var a: Array = (_prof[k] as Array).duplicate()
		while a.size() < _prof_frames:
			a.append(0.0)
		a.sort()
		var m := float(a[a.size() / 2])
		total += m
		rows.append([str(k), m])
	var vp := get_root().get_viewport()
	var sz := Vector2(get_root().size) * vp.scaling_3d_scale      # окно в пикселях (видимая область — в единицах интерфейса)
	var path := _dir + "/perf.csv"
	var f: FileAccess
	if FileAccess.file_exists(path):
		f = FileAccess.open(path, FileAccess.READ_WRITE)
		f.seek_end()
	else:
		f = FileAccess.open(path, FileAccess.WRITE)
		f.store_line("вид;проход;мс;кадров;внутри_Мп;gpu_замер_мс")
	for r in rows:
		f.store_line("%s;%s;%.3f;%d;%.3f;%.2f" % [view, r[0], r[1], _prof_frames, sz.x * sz.y / 1.0e6, gpu_med])
	f.store_line("%s;_сумма;%.3f;%d;%.3f;%.2f" % [view, total, _prof_frames, sz.x * sz.y / 1.0e6, gpu_med])
	f.close()
	rows.sort_custom(func(x, y): return float(x[1]) > float(y[1]))
	var top := PackedStringArray()
	for i in mini(10, rows.size()):
		top.append("%s %.1f" % [str(rows[i][0]).strip_edges(), float(rows[i][1])])
	return "проходы GPU, мс (сумма %.1f, кадров %d, брак %d; внутри %.2f Мп): %s" % [total, _prof_frames, _prof_bad, sz.x * sz.y / 1.0e6, "; ".join(top)]


## 18.11: цена настроек на кадр — "adv": {ключ: значение} поверх настроек стенда (не сохраняются; прочие ключи — как в
## настройках пользователя), "probes": 0 — без экранных зондов и отражений (L1 / L2) при включённом DDGI.
func _set_cost(v: Dictionary) -> void:
	if _adv0.is_empty():
		_adv0 = StandSettings.adv.duplicate(true)
	var want: Dictionary = _adv0.duplicate(true)
	for k in (v.get("adv", {}) as Dictionary):
		want[k] = v["adv"][k]
	var pr := int(v.get("probes", 1)) > 0
	var rf := pr and int(v.get("refl", 1)) > 0           # "refl": 0 — зонды есть, отражений по лучам (L2) нет
	if want != StandSettings.adv or TerraEngine.screen_probes != pr or TerraEngine.reflections != rf:
		StandSettings.adv = want
		TerraEngine.screen_probes = pr
		TerraEngine.reflections = rf
		_g.apply_quality()        # всё по настройкам заново (GTAO, рельеф, тени, трассировка)
	# "skyq": качество неба и облаков 0..3 на кадр (разрешение и шаги марша облаков); иначе — как на стенде
	if _g.get("sky") != null:
		if _skyq0 < 0:
			_skyq0 = _g.sky.quality
		var sq := int(v.get("skyq", _skyq0))
		if _g.sky.quality != sq:
			_g.sky.quality = sq
	# "pjit": 1 — зонды на случайном пикселе плитки каждый кадр (как до патча L1b), 0 — в центре плитки
	ProjectSettings.set_setting("rendering/global_illumination/ddgi/screen_probes_jitter", int(v.get("pjit", 0)) > 0)
	# "preuse": 0 — лучи экранных зондов не берут цвет прошлого кадра (патч L1d): каждое попадание освещается, как у сетки
	ProjectSettings.set_setting("rendering/global_illumination/ddgi/screen_probes_reuse_frame", int(v.get("preuse", 1)) > 0)
	# "palb": [r, g, b] — цвет заместителя рельефа для лучей на кадр (иначе — как ставит рельеф: средний цвет поверхностей)
	if _g.terrain != null and _g.terrain.proxy != null and _g.terrain.proxy.material != null:
		if v.has("palb"):
			var pa: Array = v["palb"]
			_g.terrain.proxy.material.albedo_color = Color(float(pa[0]), float(pa[1]), float(pa[2]))
		else:
			_g.terrain._proxy_albedo()
	# 19.11: каналы сетки DDGI на кадр: "gi_sky" — свет неба (и его отскоки), "gi_lights" — отскок света солнца и ламп
	if _g.get("env") != null and "ddgi_sky_energy" in _g.env:
		_g.env.set("ddgi_sky_energy", float(v.get("gi_sky", 1.0)))
		_g.env.set("ddgi_lights_energy", float(v.get("gi_lights", 1.0)))
	# "physt" / "psize": накопление экранных зондов во времени и их шаг в пикселях (значения движка: 0.9 и 16)
	if _g.get("env") != null and TerraEngine.has("l1"):
		_g.env.set("ddgi_screen_probes_hysteresis", float(v.get("physt", 0.9)))
		_g.env.set("ddgi_screen_probes_size", int(v.get("psize", 16)))


var _alt_sh := {}       ## варианты шейдера рельефа без части определений: "ключ" → Shader ("" — как собран)


## 19.11–20.11: рельеф на кадр без части возможностей движка — сравнение «до / после» в одном прогоне:
## "nofar": 1 — без раннего отсечения по глубине (TERRA_POMZ_FAR, патч E16b),
## "nomp": 1 — материал считается в обоих проходах, как раньше (без TERRA_MPREPASS, патч GB4).
func _set_far(v: Dictionary) -> void:
	if _g.terrain == null or _g.terrain.renderer == null:
		return
	var m: ShaderMaterial = _g.terrain.renderer.material
	m.set_shader_parameter("perf_dbg", int(v.get("perf", 0)))
	m.set_shader_parameter("rivulet_flow", float(v.get("rflow", 0.0)))
	m.set_shader_parameter("rivulet_style", int(v.get("rstyle", 1)))     # 20.11: 0 — тонкие нити, 1 — русла карты стока (по умолчанию)     # 20.11: "rflow": 1 — струйки бегут (как было)
	if not _alt_sh.has(""):
		_alt_sh[""] = m.shader
	var drop := PackedStringArray()
	if int(v.get("nofar", 0)) > 0:
		drop.append("TERRA_POMZ_FAR")
	if int(v.get("nomp", 0)) > 0:
		drop.append("TERRA_MPREPASS")
	var key := ",".join(drop)
	if not _alt_sh.has(key):
		var d2 := PackedStringArray()
		for x in TerraEngine.variant_defines():
			if not drop.has(x):
				d2.append(x)
		var alt := Shader.new()
		alt.code = TerraEngine.variant_code((load("res://addons/terra/shaders/terra_terrain.gdshader") as Shader).code, d2)
		_alt_sh[key] = alt
	var want: Shader = _alt_sh[key]
	if m.shader != want:
		m.shader = want


## 18.11: сглаживание на кадр ("ups": dlss / fsr2 / taa / off) и доля глубины рельефа в буфере глубины ("pomz": 0 / 1).
func _set_flick(v: Dictionary) -> void:
	if _g.terrain != null and _g.terrain.renderer != null:
		_g.terrain.renderer.material.set_shader_parameter("pom_depth_k", float(v.get("pomz", 1.0)))
	if _g.get("stones") != null and is_instance_valid(_g.stones):
		_g.stones.visible = not v.has("nostones")
		# "srange": дальность сеток камней, множитель к диаметру (TerraStones.range_k, по умолчанию 250)
		var srk := float(v.get("srange", 250.0))
		if not is_equal_approx(_g.stones.range_k, srk):
			_g.stones.range_k = srk
			_g.stones.reconfigure()
	# "clean": 1 — без зерна плёнки и резкости CAS на этот кадр (настройки стенда не сохраняются); иначе — как в настройках
	if _g.get("cam_attr") != null:
		var cl := int(v.get("clean", 0)) > 0
		var on_g := StandSettings.engine_pick("film_grain", ["off", "off", "off", "off"]) == "on"
		TerraEngine.set_film_grain(_g.cam_attr, 0.0 if cl or not on_g else StandSettings.FILM_GRAIN)
		TerraEngine.set_sharpening(_g.cam_attr, 0.0 if cl else float(StandSettings.adv.get("sharpen", 0.0)))
	if not v.has("ups"):
		return
	var vp := get_root().get_viewport()
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	match str(v["ups"]):
		"dlss":
			vp.scaling_3d_mode = 6 as Viewport.Scaling3DMode
			vp.scaling_3d_scale = 0.77
			vp.use_taa = false
		"fsr2":
			vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
			vp.scaling_3d_scale = 0.77
			vp.use_taa = false
		"taa":
			vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
			vp.scaling_3d_scale = 1.0
			vp.use_taa = true
		_:
			vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
			vp.scaling_3d_scale = 1.0
			vp.use_taa = false
	if v.has("scale"):
		vp.scaling_3d_scale = float(v["scale"])          # 19.11: свой масштаб 3D на кадр (как держит регулятор в игре)


func _left() -> String:
	var l: String = preload("res://test/veg_bench.gd").forest_left(_g.forest)
	if l == "" and _g.get("stones") != null and is_instance_valid(_g.stones) and not _g.stones.is_idle():
		l = "камни: блоки в очереди"
	return l


func _begin() -> void:
	_g.toggle_free_cam()
	_g.free_cam.set_process_unhandled_input(false)
	_g.free_cam.set_process(false)
	_g.set_process_unhandled_input(false)
	_aa_mode()
	StandWeather.path = "user://shots_weather.cfg"   # 13.11: съёмка меняет погоду — сохранение панели не в stand_weather.cfg
	_index.append("Снимки стенда «%s», набор «%s», %s" % ["Фудзи", _set, Time.get_datetime_string_from_system()])
	_index.append("видеокарта: %s · %s; окно %s; время года %s" % [RenderingServer.get_video_adapter_name(),
		RenderingServer.get_current_rendering_driver_name(), str(DisplayServer.window_get_size()),
		str(StandSettings.adv.get("season", "-"))])
	_index.append("варианты шейдеров: %s; сглаживание %s, масштаб 3D %s" % [",".join(TerraEngine.variant_defines()),
		str(get_root().get_viewport().screen_space_aa) + "/" + str(get_root().get_viewport().use_taa) + "/" + str(get_root().get_viewport().scaling_3d_mode),
		str(get_root().get_viewport().scaling_3d_scale)])
	if _g and _g.sun:
		var sn: DirectionalLight3D = _g.sun
		_index.append("качество %d; тени солнца: карта %d, дальность %.0f м, каскады %.3f / %.3f / %.3f, размытие %.1f, фильтр %d, контактные %s м; тени травы: %s (%s), GTAO: %s, трассированные тени: %s, DDGI: %s" % [
			StandSettings.quality, int(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/size", 0)),
			sn.directional_shadow_max_distance, sn.directional_shadow_split_1, sn.directional_shadow_split_2,
			sn.directional_shadow_split_3, sn.shadow_blur,
			int(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/soft_shadow_filter_quality", -1)),
			str(sn.get("contact_shadow_length")) if "contact_shadow_length" in sn else "-",
			str(_g.forest.grass.cast_shadows) if _g.forest and _g.forest.grass else "-", str(StandSettings.adv.get("grass_shadow", "-")),
			str(StandSettings.adv.get("gtao", "-")), str(StandSettings.adv.get("rt_shadows", "-")), str(StandSettings.adv.get("ddgi", "-"))])


## 14.11: наборы aa_fsr3 / aa_dlaa — сглаживание вьюпорта на время съёмки (настройки стенда не сохраняются).
func _aa_mode() -> void:
	var vp := get_root().get_viewport()
	if not _set in ["aa_fsr3", "aa_dlaa"]:
		return
	if "dynamic_resolution_enabled" in vp:
		vp.set("dynamic_resolution_enabled", false)
	if _set == "aa_fsr3":
		vp.scaling_3d_mode = TerraEngine.FSR3_MODE as Viewport.Scaling3DMode
		vp.scaling_3d_scale = 0.77
	else:
		vp.scaling_3d_mode = 6 as Viewport.Scaling3DMode       # DLSS (E2) при 100 % — DLAA
		vp.scaling_3d_scale = 1.0
	vp.use_taa = false
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED


## Следующий вид: найти место, поставить камеру; false — виды кончились.
func _next() -> bool:
	_i += 1
	if _i >= _list.size():
		_finish()
		return false
	var v: Dictionary = _list[_i]
	if v.has("rec"):
		v = _from_rec(v)
		_list[_i] = v
	var info := ""
	var eye: Vector3
	var target: Vector3
	if not v.has("tp") and v.get("player", false):
		# 21.11: вид без tp ставит игрока по своим (не сдвинутым) координатам — следующий вид с тем же tp должен
		# телепортироваться заново, иначе остаётся там же (в soil_rainfx 08–10 камера ушла под землю, y −399)
		_tp_key = ""
	if v.has("tp") and str(v["tp"]) != _tp_key:
		# 19.11: телепорт в точку мира [x, z], как с карты: игрок ставится далеко в локальных координатах, начало
		# координат сдвигается к нему (в игре — на следующем кадре), рельеф и остальное достраиваются на новом месте
		_tp_key = str(v["tp"])
		var tw: Array = v["tp"]
		var tl: Vector3 = _g.terrain.world_to_local(float(tw[0]), 0.0, float(tw[1]))
		_g.player.place_at(tl.x, tl.z)
		_g.free_cam.global_position = _g.player.global_position + Vector3(0, 1.7, 0)
		if _g.terrain.origin:
			_g.terrain.origin.check(_g.player.global_position)
		_origin = Vector2.INF
		_wet_spot = Vector2.INF
		_open = Vector2.INF
	var pp := _g.player.global_position
	if _origin == Vector2.INF:
		_origin = Vector2(pp.x, pp.z)
	else:
		pp = Vector3(_origin.x, pp.y, _origin.y)
	if v.has("wet") or bool(v.get("low", false)):
		# 14.11: мокрость — на открытом низком месте: ни деревьев ближе 16 м, ни высоких трав (выше 1 м) ближе 11 м от
		# камеры (навес — в 9 м перед ней); на поляне у игрока стояли лопухи в рост — ни земли, ни навеса в кадре
		if _wet_spot == Vector2.INF:
			_wet_spot = _low_spot(Vector2(pp.x, pp.z))
		pp = Vector3(_wet_spot.x, pp.y, _wet_spot.y)
	elif bool(v.get("open", false)):
		# 13.11: небо — с поляны (у игрока лес: кроны закрывали солнце, луну и облака, ночью лунный свет не доходил)
		if _open == Vector2.INF:
			_open = _open_spot(Vector2(pp.x, pp.z))
		pp = Vector3(_open.x, pp.y, _open.y)
	var summit := StandGame.SUMMIT
	var fwd := Vector3(summit.x - pp.x, 0, summit.z - pp.z).normalized()
	if v.has("gpudcam"):
		# 15.11: камера у лужи: ищем крупную лужу воды аддона вокруг, встаём в gpudcam м от неё, смотрим на неё
		if _pud_spot == Vector2.INF:
			_pud_spot = _find_puddle(Vector2(pp.x, pp.z))
		if _pud_spot != Vector2.INF:
			var ff := fwd.rotated(Vector3.UP, deg_to_rad(float(v.get("yaw", 0.0))))
			var dd := float(v["gpudcam"])
			pp = Vector3(_pud_spot.x - ff.x * dd, pp.y, _pud_spot.y - ff.z * dd)
	if bool(v.get("steep", false)):
		var sg: Array = v.get("steepg", [0.18, 0.36])
		if _steep_spot == Vector2.INF or _steep_key != sg:
			_steep_key = sg
			_steep_spot = _find_steep(Vector2(pp.x, pp.z), float(sg[0]), float(sg[1]))
		pp = Vector3(_steep_spot.x, pp.y, _steep_spot.y)
		var up := _uphill(pp.x, pp.z)
		fwd = up.rotated(Vector3.UP, deg_to_rad(90.0)) if up.length() > 0.01 else fwd       # сбоку к склону: струйки бегут поперёк кадра
	_clicked = false
	_ab_done = false
	_snd_done = false
	_ab_note = ""
	_eye_h = -1.0
	_apply_off(v)
	_set_ground_wet(v, pp)
	_set_rain_fx(v, pp)
	_set_stones(v, pp)
	_set_dg(v)
	_set_flick(v)
	if _set.begins_with("soil"):
		_set_far(v)
		_set_cost(v)
		_set_flick(v)         # _set_cost заново применяет качество (и зерно плёнки) — «clean» ставим после него
		# наборы «земля»: без динамического разрешения — иначе кадр рисуется в половину размера (цель 30 к/с не
		# выдерживается), детали грунта не видно, а время GPU несравнимо между кадрами
		var vpd := get_root().get_viewport()
		_g._dr_target_ms = 0.0          # свой регулятор масштаба стенда в наборах «земля» не работает (масштаб постоянный)
		if int(v.get("dyn", 0)) > 0:
			TerraEngine.set_dynamic_resolution(vpd, int(v["dyn"]), StandSettings.DYN_RES_MIN)     # "dyn": цель к/с — как в игре
		elif "dynamic_resolution_enabled" in vpd:
			vpd.set("dynamic_resolution_enabled", false)
	# 18.11: плотная сетка ближней зоны — "dpatch": шаг вершин, м (0 — выключена), "dhalf": половина стороны, м
	if _g.terrain != null and _g.terrain.renderer != null:
		var st := float(v.get("dpatch", 0.0))
		_g.terrain.renderer.detail_step = st if st > 0.0 else 0.02
		_g.terrain.renderer.detail_half = float(v.get("dhalf", 3.0)) if st > 0.0 else 0.0
	if v.has("tree"):
		var tfrom := Vector2(pp.x, pp.z)
		if bool(v.get("open", false)):
			# 13.11: пожар — с поляны (в лесу кадр закрывал подлесок): деревья — ближайшие к поляне, камера — со стороны поляны
			if _open == Vector2.INF:
				_open = _open_spot(tfrom)
			tfrom = _open
		var tv := _tree_view(v, tfrom)
		if tv.is_empty():
			_index.append("%s: дерева у игрока не найдено" % v["name"])
			return _next()
		var sky_info := ""
		if v.has("sky") and _g.sky:
			sky_info = ", " + _set_sky(v)
		var tgt: Vector3 = tv["target"]
		_g.free_cam.look_at_from_position(tv["eye"], tgt)
		if v.has("pitch_up") and str(v.get("break", "")) == "":
			_g.free_cam.rotate_object_local(Vector3.RIGHT, float(v["pitch_up"]))   # без клика — сразу вверх, на крону
		_g.player.place_at(tv["eye"].x, tv["eye"].z)
		_index.append("%s: камера (%.1f, %.1f, %.1f), %s%s" % [v["name"], tv["eye"].x, tv["eye"].y, tv["eye"].z, tv["info"], sky_info])
		_note = ""
		_state = "wait"
		_t0 = Time.get_ticks_msec()
		return true
	if bool(v.get("player", false)):
		var f := fwd.rotated(Vector3.UP, deg_to_rad(float(v.get("yaw", 0.0))))
		if v.has("wet") or bool(v.get("low", false)) or v.has("gpudcam") or bool(v.get("steep", false)):
			pp.y = _ground(pp.x, pp.z)          # поляна: своя земля (pp.y — земля у игрока)
			_eye_h = float(v.get("h", 1.65))
		eye = pp + Vector3(0, float(v.get("h", 1.65)), 0)
		target = eye + f * 100.0 + Vector3(0, tan(deg_to_rad(float(v.get("pitch", 0.0)))) * 100.0, 0)
		if v.has("pose"):
			# 19.11: точное положение камеры из записи F9: [x, y, z мира, наклон°, поворот°] (rotation_degrees камеры)
			var ps: Array = v["pose"]
			eye = _g.terrain.world_to_local(float(ps[0]), float(ps[1]), float(ps[2]))
			target = eye + Basis.from_euler(Vector3(deg_to_rad(float(ps[3])), deg_to_rad(float(ps[4])), 0.0)) * Vector3(0, 0, -100.0)
			_eye_h = -1.0
		info = "от игрока" + _gw_info + _stones_info
		if v.has("sky") and _g.sky:
			info += ", " + _set_sky(v)
			if v.has("scenario") and _g.weather:
				var w: TerraWeather = _g.weather
				# 13.11: в стенде облака заданы вручную (панель F2: clouds_manual) — погода слои не раздаёт; на время снимка
				# раздаёт (панель не сохраняется: её обработка в съёмке выключена, stand_weather.cfg не трогаем)
				w.drive_sky = true
				w.apply_scenario(str(v["scenario"]), w.now() - float(v.get("ago", 0.0)))
				w.update(0.0, true)
				var ls := []
				for l in _g.sky.get_cloud_layers():
					ls.append("%s %.0f м (покрытие %.2f)" % [l.get("genus", "?"), float(l.get("base", 0.0)), float(l.get("coverage", 0.0))])
				info += ", погода «%s» −%.0f ч: %s" % [v["scenario"], float(v.get("ago", 0.0)), ", ".join(ls) if not ls.is_empty() else "без облаков"]
				var st: Dictionary = w.state
				info += "; осадки %.1f мм/ч (%s), мокрость %.2f" % [float(st.get("precip", 0.0)), str(st.get("precip_kind", "")), float(st.get("wetness", 0.0))]
				if _g.terrain != null:
					info += ", рельеф: мокрость %.2f, лужи %.2f, дождь %.2f" % [_g.terrain.wetness, _g.terrain.puddle, _g.terrain.rain_rate]
			var sky: TerraSky = _g.sky
			var aim := str(v.get("aim", ""))
			var d := Vector3.ZERO
			match aim:
				"sun":
					d = sky.sun_direction()
				"moon":
					d = sky.moon_direction()
					if v.has("tilt"):
						# ниже луны на tilt градусов: луна вверху кадра, лучи — вниз по дымке
						var rt := d.cross(Vector3.UP).normalized()
						d = d.rotated(rt, -deg_to_rad(float(v["tilt"])))
				"radiant":
					var r := sky.radiant_direction(str(v.get("meteors", "perseids")))
					var pit := deg_to_rad(float(v.get("pitch", 35.0)))
					d = Vector3(r.x, 0, r.z).normalized() * cos(pit) + Vector3(0, sin(pit), 0)
				"away", "away_moon":
					var src := sky.sun_direction() if aim == "away" else sky.moon_direction()
					var hz := Vector3(-src.x, 0, -src.z)
					hz = hz.normalized() if hz.length() > 1e-3 else f
					var pit := deg_to_rad(float(v.get("pitch", 0.0)))
					d = hz * cos(pit) + Vector3(0, sin(pit), 0)
			if d != Vector3.ZERO:
				target = eye + d.normalized() * 100.0
			_pin_met = []
			if v.has("meteors"):
				info += ", " + _spawn_meteors(sky, str(v["meteors"]), (target - eye).normalized())
		if v.has("wet"):
			info += ", " + _set_wet(v, pp, f)
			if _i == 0 or not _index[-1].contains("рядом:"):
				info += "; рядом: " + _near_report(Vector2(pp.x, pp.z))
			if v.has("look_shelter"):
				target = _shelter_at + Vector3(0, float(v["look_shelter"]), 0)
				if float(v.get("h", 1.7)) > 3.0:
					eye = _shelter_at - f * 4.0 + Vector3(0, float(v["h"]), 0)     # над навесом: крыша сверху
					_eye_h = -1.0
	else:
		var r := _find_biome(str(v.get("biome", "")), Vector2(pp.x, pp.z), float(v.get("dist", 25000.0)), int(v.get("skip", 0)))
		if r.is_empty():
			_index.append("%s: пояс «%s» не найден" % [v["name"], v.get("biome", "")])
			return _next()
		var sh: Array = v.get("shift", [0.0, 0.0])      # 14.11: сдвиг от места пояса, м (несколько мест одного леса)
		var p: Vector2 = _clear_spot((r["p"] as Vector2) + Vector2(float(sh[0]), float(sh[1])))
		var sid := str(v.get("species", ""))
		if sid != "":
			var q := _find_species(sid, p, 30.0)
			if q == Vector2.INF:
				_index.append("%s: вид «%s» у места пояса не найден" % [v["name"], sid])
				return _next()
			var gq := _ground(q.x, q.y)
			var e2 := q - Vector2(1.5, 0)
			for k in 8:
				var dir := Vector2(1, 0).rotated(float(_i) * 1.7 + float(k) * TAU / 8.0)
				e2 = q - dir * 1.5
				if _trees_near(e2, 1.2) == 0:
					break
			eye = Vector3(e2.x, _ground(e2.x, e2.y) + float(v.get("h", 1.2)), e2.y)
			_eye_h = float(v.get("h", 1.2))
			target = Vector3(q.x, gq + 0.1, q.y)
			_g.free_cam.look_at_from_position(eye, target)
			_g.player.place_at(eye.x, eye.z)
			var sky_sp := (", " + _set_sky(v)) if v.has("sky") and _g.sky else ""
			_index.append("%s: камера (%.1f, %.1f, %.1f), у «%s» в поясе %s (%.0f м от игрока)%s" % [v["name"], eye.x, eye.y, eye.z,
				sid, v["biome"], q.distance_to(Vector2(pp.x, pp.z)), sky_sp])
			_note = ""
			_state = "wait"
			_t0 = Time.get_ticks_msec()
			return true
		var sky_info := ""
		if v.has("sky") and _g.sky:
			sky_info = ", " + _set_sky(v)
		if v.has("edge"):
			# 14.11: опушка — поляна у места пояса; "out" — из леса (25 м от края) на поляну, "in" — с поляны на лес
			var o := _open_spot(p)
			var into := Vector2(p - o).normalized() if p.distance_to(o) > 1.0 else Vector2(1, 0)
			if str(v["edge"]) == "out":
				var q := o + into * (24.0 + 25.0)
				sky_info += ", опушка: поляна (%.0f, %.0f), камера в лесу %.0f м от неё" % [o.x, o.y, q.distance_to(o)]
				v = v.duplicate()
				v["_look_at"] = Vector3(o.x, _ground(o.x, o.y) + 1.5, o.y)
				p = q
			else:
				v = v.duplicate()
				var q2 := o + into * float(v.get("aim_d", 40.0))
				v["_look_at"] = Vector3(q2.x, _ground(q2.x, q2.y) + float(v.get("aim_h", 6.0)), q2.y)
				sky_info += ", опушка: камера на поляне, взгляд на лес в %.0f м" % [o.distance_to(q2)]
				p = o
		if v.has("edge_echo"):
			# 21.11: эхо кромки настоящего леса — открытое место (нет деревьев в 30 м), ближняя кромка в 50–150 м
			# за спиной, щелчок (30 м впереди) — тоже на открытом
			var es := _edge_echo_spot(p)
			if es.is_empty():
				_index.append("%s: у места пояса %s (1 × 1 км) нет открытого места с кромкой леса в 50–150 м — вид пропущен; клеток 10 м с деревьями %d, открытых (30 м без деревьев, выше моря) %d, из них с кромкой в 50–150 м %d" % [
					v["name"], v["biome"], int(_edge_diag[2]), int(_edge_diag[0]), int(_edge_diag[1])])
				return _next()
			var q3: Vector2 = es[0]
			var aw: Vector2 = es[1]
			v = v.duplicate()
			var la := q3 + aw * 60.0
			v["_look_at"] = Vector3(la.x, _ground(la.x, la.y) + 1.7, la.y)
			sky_info += ", кромка леса: место (%.0f, %.0f) в %.0f м от места пояса, ближняя кромка за спиной в %.0f м, лучей с кромкой до 200 м %d из 36 (по деревьям флоры, клетка 10 м)" % [
				q3.x, q3.y, q3.distance_to(p), float(es[2]), int(es[3])]
			p = q3
		var g := _ground(p.x, p.y)
		var up := _uphill(p.x, p.y)
		var d: Vector3
		match str(v.get("look", "up")):
			"down":
				d = -up
			"across":
				d = Vector3(-up.z, 0, up.x)
			"sun", "sun_side", "away":
				# 14.11: по солнцу: против него, сбоку, спиной к нему (горизонтально, наклон — pitch)
				var sd := _g.sky.sun_direction() if _g.sky else Vector3(1, 0, 0)
				var hz := Vector3(sd.x, 0, sd.z)
				hz = hz.normalized() if hz.length() > 1e-3 else Vector3(1, 0, 0)
				d = hz if str(v["look"]) == "sun" else (-hz if str(v["look"]) == "away" else Vector3(-hz.z, 0, hz.x))
			_:
				d = up
		eye = Vector3(p.x, g + float(v.get("h", 1.7)), p.y)
		_eye_h = float(v.get("h", 1.7))
		var pit := deg_to_rad(float(v.get("pitch", -12.0)))
		target = eye + d * cos(pit) * 10.0 + Vector3(0, sin(pit) * 10.0, 0)
		if v.has("_look_at"):
			target = v["_look_at"]
		info = "пояс %s (доля %.2f), %.0f м от игрока, уклон %.0f°" % [v["biome"], float(r["prob"]), p.distance_to(Vector2(pp.x, pp.z)),
			float(r["slope"])] + sky_info
		info += "; рядом: " + _near_report(p)
	if str(v.get("biome", "")) == "conifer":
		var gw: float = _g.terrain.height_local(eye.x, eye.z) if _g.terrain and _g.terrain.world else NAN
		var smp := _sampler()
		var hf: Vector3 = smp.call(eye.x, eye.z) if smp.is_valid() else Vector3(NAN, 0, 0)
		info += "; земля: коллизия %.2f, мир %.2f, флора %.2f" % [_ground(eye.x, eye.z), gw, hf.x]
	if v.has("orbit"):
		# 13.11: то же место со стороны — камера в orbit[0] м назад и orbit[1] м выше, взгляд на точку у земли
		var ob: Array = v["orbit"]
		var back := Vector3(target.x - eye.x, 0, target.z - eye.z)
		back = back.normalized() if back.length() > 0.01 else Vector3(1, 0, 0)
		target = Vector3(eye.x, eye.y - float(v.get("h", 1.7)) + 0.5, eye.z)
		eye = target - back * float(ob[0]) + Vector3(0, float(ob[1]), 0)
		_eye_h = -1.0
	_g.free_cam.look_at_from_position(eye, target)
	_g.player.place_at(eye.x, eye.z)       # стриминг рельефа и леса — у игрока тоже (центр не у старого места)
	if v.has("player_away"):
		# 13.11: игрок (капсула раздвигает растения рядом) — в стороне, камера та же
		_g.player.place_at(eye.x + float(v["player_away"]), eye.z)
		info += "; игрок в %.0f м" % float(v["player_away"])
	if str(v.get("biome", "")) == "conifer":
		info += "; " + _sv_states(["spruce", "fir", "pine", "larch", "juniper_shrub"])
	_index.append("%s: камера (%.1f, %.1f, %.1f), %s" % [v["name"], eye.x, eye.y, eye.z, info])
	_note = ""
	_state = "wait"
	_t0 = Time.get_ticks_msec()
	return true


func _shot() -> void:
	var v: Dictionary = _list[_i]
	var img := get_root().get_texture().get_image()
	var path := "%s/%02d_%s.png" % [_dir, _i + 1, v["name"]]
	img.save_png(path)
	var aud := _aud_stop("%s/%02d_%s_audio.wav" % [_dir, _i + 1, v["name"]])
	if aud != "":
		_note += ("; " if _note != "" else "") + aud
	var fs := _frames.duplicate()
	fs.sort()
	var med: float = fs[fs.size() / 2] if not fs.is_empty() else 0.0
	if _g.get("stones") != null and is_instance_valid(_g.stones):
		var ss: Dictionary = _g.stones.stats()
		_note += ("; " if _note != "" else "") + "камни-сетки: %d шт. в %d блоках, программно пачек %d (V5 %s)" % [int(ss["instances"]), int(ss["blocks"]), int(ss.get("sw", 0)), "есть" if TerraEngine.has("v5") else "нет"]
	var gs := _gpu_ms.duplicate()
	gs.sort()
	var cs := _cpu_ms.duplicate()
	cs.sort()
	var gpu_med: float = gs[gs.size() / 2] if not gs.is_empty() else 0.0
	var cpu_med: float = cs[cs.size() / 2] if not cs.is_empty() else 0.0
	_index.append("  → %s, кадр %.1f мс (GPU %.1f, CPU %.1f; vsync %d), видеопамять %.0f МБ (текстуры %.0f, буферы %.0f)%s" % [path.get_file(), med, gpu_med, cpu_med, DisplayServer.window_get_vsync_mode(),
		Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
		Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0,
		Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0, ("; " + _note) if _note != "" else ""])
	_index[-1] += ", ОЗУ движка %.0f МБ" % (OS.get_static_memory_usage() / 1048576.0)
	if _ab_note != "":
		_index.append("  " + _ab_note)
	var pr := _prof_report(str(v["name"]), gpu_med)
	if pr != "":
		_index.append("  " + pr)
	elif _set.begins_with("soil_perf"):
		_index.append("  проходы GPU: меток нет (запуск без --gpu-profile?)")
	if bool(v.get("probe", false)):
		_index[-1] += "; " + _probe(img)
	if bool(v.get("shstat", false)) and _g.forest and _g.forest.trees:
		var dr: Dictionary = _g.forest.trees.debug_read(false)
		var by := {}
		for gq in dr.get("groups", []):
			var sl := int(gq["slot"])
			if sl >= 8:
				var key := "%s %s" % [str(gq["id"]), "сеткой" if sl == 8 else "вокселями"]
				by[key] = int(by.get(key, 0)) + int(gq["count"])
		_index[-1] += "; тень отбрасывают (всего %d): %s" % [int(dr.get("shadow_total", 0)), str(by)]
	if _burst_note != "":
		_index[-1] += "; " + _burst_note
		_burst_note = ""
	if _off_note != "":
		_index[-1] += "; " + _off_note
	_mem_scan()
	_save_index()          # 13.11: после каждого снимка — при падении (прогон cover упал на 3-м виде без памяти) индекс остаётся
	print("stand_shots: ", ProjectSettings.globalize_path(path))


func _save_index() -> void:
	var f := FileAccess.open(_dir + "/index.txt", FileAccess.WRITE)
	if f:
		f.store_string("\n".join(_index) + "\n")


func _finish() -> void:
	_save_index()
	print("\n".join(_index))
	print("stand_shots: готово — ", ProjectSettings.globalize_path(_dir))


## 13.11: высота камеры над землёй — заново, когда рельеф достроился: при постановке вдали (11–18 км) земля ещё
## грубая, и камера оказывалась у самой земли — в кадре одни травинки вплотную (виды хвойного пояса). Луч вниз по
## коллизии рельефа; камера сдвигается по высоте, взгляд — тот же.
var _eye_h := -1.0

func _regound() -> void:
	if _eye_h <= 0.0:
		return
	var cam: Camera3D = _g.free_cam
	var o := cam.global_position
	var q := PhysicsRayQueryParameters3D.create(o + Vector3(0, 60, 0), o - Vector3(0, 200, 0))
	var ex: Array[RID] = [_g.player.get_rid()]
	var r := {}
	for k in 6:                      # стволы (коллизия леса), куски — мимо: нужна земля
		q.exclude = ex
		r = cam.get_world_3d().direct_space_state.intersect_ray(q)
		if r.is_empty():
			return
		var col = r.get("collider")
		var par: Node = (col as Node).get_parent() if col is Node else null
		if col is StaticBody3D and par != null and (par is TerraFloraTrees or par.get_parent() is TerraFloraTrees or str(par.name) == "TreeBreak"):
			ex.append((col as CollisionObject3D).get_rid())
			continue
		if col is RigidBody3D:
			ex.append((col as CollisionObject3D).get_rid())
			continue
		break
	var want: float = (r["position"] as Vector3).y + _eye_h
	if absf(want - o.y) > 0.25:
		_note += ("; " if _note != "" else "") + "камера по земле %+.1f м" % (want - o.y)
		cam.global_position = Vector3(o.x, want, o.z)


func _ground(x: float, z: float) -> float:
	_g.player.place_at(x, z)
	return _g.player.global_position.y - 0.05


## Направление вверх по склону (горизонтальное, единичное) по высотам флоры; ровно — на вершину.
func _uphill(x: float, z: float) -> Vector3:
	var smp := _sampler()
	var hg: Vector3 = smp.call(x, z) if smp.is_valid() else Vector3(NAN, 0, 0)
	var g := Vector3(hg.y, 0, hg.z)
	if is_nan(hg.x) or g.length() < 0.02:
		g = Vector3(StandGame.SUMMIT.x - x, 0, StandGame.SUMMIT.z - z)
	return g.normalized()


func _sampler() -> Callable:
	var tr: TerraFloraTrees = _g.forest.trees if _g.forest else null
	if tr == null and _g.terrain and _g.terrain.world:
		# 14.11: без леса («Фудзи 2») — высоты прямо из мира: места поясов ищутся по тем же правилам флоры
		var lr := _loc_rules()
		var base: Callable = TerraFloraRules.world_sampler(_g.terrain.world, lr.bio_level) if lr else Callable()
		var org: TerraOrigin = _g.terrain.origin
		if not base.is_valid() or org == null or not org.enabled:
			return base
		return func(x: float, z: float) -> Vector3: return base.call(x + org.origin_x, z + org.origin_z)     # локальные → мир
	return tr._cpu_sampler() if tr else Callable()


var _loc_rules_cache: TerraFloraRules


## Правила флоры для поиска мест по поясам, когда леса нет («Фудзи 2»): пресет «island».
func _loc_rules() -> TerraFloraRules:
	if _loc_rules_cache == null:
		_loc_rules_cache = TerraFloraRules.load_preset("island")
	return _loc_rules_cache


## Небо для вида v: время, год (фаза луны) — часы неба стоят. → описание для index.txt.
func _set_sky(v: Dictionary) -> String:
	var sky: TerraSky = _g.sky
	sky.paused = true
	# 19.11: "ccov": покрытие всех слоёв облаков на кадр (1 — сплошной слой: камера на высоте слоя стоит в облаке)
	if _cl0.is_empty():
		_cl0 = sky.get_cloud_layers().duplicate(true)
	var cls: Array = _cl0.duplicate(true)
	if v.has("ccov"):
		for l in cls:
			l["coverage"] = float(v["ccov"])
	sky.set_cloud_layers(cls)
	if _sky0.is_empty():
		_sky0 = {"year": sky.year, "time": sky.time_of_day, "doy": sky.day_of_year}
	sky.year = int(_sky0["year"])
	sky.day_of_year = int(_sky0["doy"])
	var want := str(v.get("moon", ""))
	if want != "":
		# год с нужной фазой в этот же день года (время года леса — то же)
		var best := sky.year
		var bd := 9.0
		for y in range(2000, 2060):
			sky.year = y
			var ph := Celestial.moon_age(sky.julian(0.0))
			var d := absf(ph - 0.5) if want == "full" else minf(ph, 1.0 - ph)
			if d < bd:
				bd = d
				best = y
		sky.year = best
	if v.has("sky_year"):
		sky.year = int(v["sky_year"])
	var mode := str(v.get("sky", "noon"))
	var t := float(_sky0["time"])
	if mode == "noon":
		t = sky.solar_noon()
	elif mode.begins_with("elev:"):
		var tt := sky.time_for_elevation(float(mode.substr(5)), true)
		t = tt if tt >= 0.0 else t
	elif mode == "moon_day":
		var bt := -1.0
		var by := sky.year
		for y in range(2000, 2060):
			sky.year = y
			for i in 48:
				var h := 6.0 + i * 0.25
				if sky.sun_elevation(h) > 20.0 and sky.moon_direction(h).y > sin(deg_to_rad(20.0)):
					bt = h
					break
			if bt >= 0.0:
				by = y
				break
		sky.year = by
		t = bt if bt >= 0.0 else t
	elif mode.begins_with("date:"):
		sky.day_of_year = int(mode.get_slice(":", 1))
		t = float(mode.get_slice(":", 2))
	elif mode == "night":
		# луна выше всего между 21 и 03 ч (без луны — полночь)
		t = 24.0
		if want == "full":
			var be := -2.0
			for i in 25:
				var h := 21.0 + i * 0.25
				var e := sky.moon_direction(h).y
				if e > be:
					be = e
					t = h
	sky.time_of_day = fposmod(t, 24.0)
	if t >= 24.0:
		sky.time_of_day = 0.0
	sky.update_now()
	return "небо: %d г., день %d, %02d:%02d, солнце %.1f°, луна %.1f° (фаза %.2f)" % [sky.year, sky.day_of_year,
		int(sky.time_of_day), int(fposmod(sky.time_of_day * 60.0, 60.0)), sky.sun_elevation(),
		rad_to_deg(asin(clampf(sky.moon_direction().y, -1.0, 1.0))), sky.moon_phase()]


## Деревьев и кустов (стволов) ближе r к точке p (правила флоры на ЦП).
func _trees_near(p: Vector2, r: float) -> int:
	var tr: TerraFloraTrees = _g.forest.trees if _g.forest else null
	if tr == null:
		return 0
	var n := 0
	for t in tr.cpu_trees(Rect2(p - Vector2(r + 10.0, r + 10.0), Vector2(2.0 * r + 20.0, 2.0 * r + 20.0))):
		var tp: Vector2 = t["p"]
		# 13.11: и крона — ель с ветвями до земли: камера в 2.5 м от ствола была внутри кроны (одни лапы в кадре)
		var e := tr.variant(int(t["sv"]))
		var cr := _tree_r(e) * float(t.get("s", 1.0))
		if tp.distance_to(p) < maxf(r + 0.3 * float(t.get("s", 1.0)), cr + 0.6):
			n += 1
	return n


## 13.11: радиус дерева при размере 1 — наибольший из радиуса кроны правил и размаха сетки LOD 0 (у ели и пихты нижние
## лапы шире кроны правил: камера «вне кроны» стояла в лапах)
func _tree_r(e: Dictionary) -> float:
	if e.is_empty():
		return 0.0
	var r := float(e.get("crown_r", 0.0))
	var ms: Array = e.get("meshes", [])
	var m0: Mesh = ms[0] if not ms.is_empty() else null
	if m0 != null:
		var b := m0.get_aabb()
		r = maxf(r, maxf(maxf(absf(b.position.x), absf(b.end.x)), maxf(absf(b.position.z), absf(b.end.z))))
	return r


## Место рядом с p, где камера не внутри дерева или куста (стволы дальше 2.5 м): спираль до 40 м.
var _open := Vector2.INF


## Поляна у p: ни ствола ближе R м, суша; спираль до 1.5 км, иначе — самое пустое место.
## 21.11: место для эха кромки: сетка 10 м по деревьям флоры (cpu_trees кусками 100 м; без кустов, валежника и
## тоньше 2 см) в 1 × 1 км вокруг p; клетка открыта, если в 30 м нет деревьев и земля выше моря на 3 м; по 36
## азимутам — первая клетка с деревьями (до 200 м). Ближняя кромка 50–150 м, впереди (напротив неё) 35 м открыто.
## Возвращает [место, направление взгляда (от кромки), до кромки м, лучей с кромкой] или [] — ближайшее к p.
var _edge_diag := [0, 0, 0]       ## поиск места эха кромки: открытых клеток, с кромкой 50–150 м, деревьев-клеток


func _edge_echo_spot(p: Vector2) -> Array:
	var tr: TerraFloraTrees = _g.forest.trees if _g.forest else null
	if tr == null:
		return []
	var half := 500.0
	var cell := 10.0
	_edge_diag = [0, 0, 0]
	var nn := int(2.0 * half / cell)
	var o := p - Vector2(half, half)
	var grid := PackedByteArray()
	grid.resize(nn * nn)
	for cy in int(2.0 * half / 100.0):
		for cx in int(2.0 * half / 100.0):
			for t in tr.cpu_trees(Rect2(o + Vector2(cx * 100.0, cy * 100.0), Vector2(100.0, 100.0))):
				var e := tr.variant(int(t["sv"]))
				if e.is_empty() or int(e.get("kind", 0)) == 2 or str(e.get("debris", "")) != "":
					continue
				if float(e.get("trunk_r", 0.0)) * float(t.get("s", 1.0)) < 0.02:
					continue
				var tp: Vector2 = t["p"]
				var i := int((tp.x - o.x) / cell)
				var j := int((tp.y - o.y) / cell)
				if i >= 0 and j >= 0 and i < nn and j < nn:
					if grid[j * nn + i] == 0:
						_edge_diag[2] += 1
					grid[j * nn + i] = 1
	var w := tr._world()
	var sea := tr._water_level()
	var cand := []
	for j in range(4, nn - 4):
		for i in range(4, nn - 4):
			if grid[j * nn + i] == 0:
				cand.append([(o + Vector2((i + 0.5) * cell, (j + 0.5) * cell)).distance_to(p), i, j])
	cand.sort_custom(func(x, y): return float(x[0]) < float(y[0]))
	var best := []
	for cd in cand:
		var i: int = cd[1]
		var j: int = cd[2]
		var q := o + Vector2((i + 0.5) * cell, (j + 0.5) * cell)
		var open := true
		for dj in range(-3, 4):
			for di in range(-3, 4):
				if di * di + dj * dj <= 9 and grid[(j + dj) * nn + i + di] == 1:
					open = false
		if not open:
			continue
		_edge_diag[0] += 1
		var gq := float(w.height_at(q.x, q.y, 0, -1, false)) if w != null else 0.0
		if is_nan(gq) or (sea > -10000.0 and gq - sea < 3.0):
			continue
		var dmin := INF
		var amin := Vector2.ZERO
		var nhit := 0
		for k in 36:
			var dv := Vector2(sin(k * TAU / 36.0), cos(k * TAU / 36.0))
			var r := 30.0
			while r <= 200.0:
				var qi := int((q.x + dv.x * r - o.x) / cell)
				var qj := int((q.y + dv.y * r - o.y) / cell)
				if qi < 0 or qj < 0 or qi >= nn or qj >= nn:
					break
				if grid[qj * nn + qi] == 1:
					nhit += 1
					if r < dmin:
						dmin = r
						amin = dv
					break
				r += 5.0
		if dmin < 50.0 or dmin > 150.0:
			continue
		_edge_diag[1] += 1
		var ahead := true
		var r2 := 5.0
		while r2 <= 35.0:
			var ai := int((q.x - amin.x * r2 - o.x) / cell)
			var aj := int((q.y - amin.y * r2 - o.y) / cell)
			if ai >= 0 and aj >= 0 and ai < nn and aj < nn and grid[aj * nn + ai] == 1:
				ahead = false
			r2 += 5.0
		if not ahead:
			continue
		best = [q, -amin, dmin, nhit]
		break
	return best


func _open_spot(p: Vector2) -> Vector2:
	var best := p
	var best_n := 1 << 30
	for r in [24.0, 16.0]:
		for k in 900:
			var q := p + Vector2(sqrt(float(k)) * 50.0, 0).rotated(float(k) * 2.39996)
			if _ground(q.x, q.y) < 3.0:
				continue
			var n := _trees_near(q, r)
			if n == 0:
				return q
			if n < best_n:
				best_n = n
				best = q
	return best


var _pin_met: Array = []
var _mem0 := {}                 ## разбор памяти: первый снимок (ключ → размер)
var _mem_prev := {}


## 13.11: разбор роста памяти (набор cover падал без ОЗУ: +100–200 МБ на каждое новое место). Обход узлов игры:
## переменные скриптов — словари, массивы (число элементов), упакованные массивы (байт), плюс статические переменные
## скриптов; объекты движка. В index.txt — 12 самых выросших с прошлого снимка и с первого.
func _mem_scan() -> void:
	var cur := {}
	cur["объекты движка"] = Performance.get_monitor(Performance.OBJECT_COUNT)
	cur["ресурсы"] = Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)
	cur["узлы"] = Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	cur["узлы-сироты"] = Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	# 13.11: видеопамять — буферы растут с каждым новым местом: ёмкости групп экземпляров деревьев и трав (МБ по 64 Б)
	cur["видеопамять: буферы, МБ"] = Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0
	if _g.forest:
		for nm in ["trees", "grass"]:
			var o = _g.forest.get(nm)
			if o == null or not ("_groups" in o):
				continue
			var caps := 0
			var ng := 0
			for g in o._groups:
				if g is Dictionary and int((g as Dictionary).get("cap", 0)) > 0:
					caps += int(g["cap"])
					ng += 1
			cur["%s: групп" % nm] = ng
			cur["%s: ёмкость групп, МБ" % nm] = caps * 64.0 / 1048576.0
			if "_sv" in o:
				cur["%s: вариантов" % nm] = (o._sv as Array).size()
	var classes := {}
	var stack: Array = [_g]
	var seen_scripts := {}
	var visited := 0
	while not stack.is_empty() and visited < 60000:
		var nd: Node = stack.pop_back()
		visited += 1
		var cn := nd.get_class()
		classes[cn] = int(classes.get(cn, 0)) + 1
		var sc: Script = nd.get_script()
		if sc != null:
			var base := str(nd.name) if nd.get_parent() == _g else "%s/%s" % [nd.get_parent().name, nd.name]
			if nd.get_child_count() < 400 or nd.get_parent() == _g:
				_mem_vars(nd, base, cur)
			if not seen_scripts.has(sc):
				seen_scripts[sc] = true
				_mem_static(sc, cur)
		for c in nd.get_children():
			stack.append(c)
	for cn in classes:
		if int(classes[cn]) >= 50:
			cur["узлов " + cn] = classes[cn]
	var grow := []
	for k in cur:
		var d := float(cur[k]) - float(_mem_prev.get(k, 0))
		var d0 := float(cur[k]) - float(_mem0.get(k, 0))
		if absf(d) > 0.0 or absf(d0) > 0.0:
			grow.append([d, d0, k, cur[k]])
	if _mem0.is_empty():
		_mem0 = cur.duplicate()
	else:
		grow.sort_custom(func(a, b): return absf(a[0]) > absf(b[0]))
		var t := []
		for gq in grow.slice(0, 14):
			t.append("%s: %s (%+.0f, с начала %+.0f)" % [gq[2], _fmt(gq[3]), gq[0], gq[1]])
		_index.append("    рост с прошлого: " + "; ".join(t))
	var vk := []
	for k in cur:
		if str(k).begins_with("видеопамять") or str(k).begins_with("trees:") or str(k).begins_with("grass:"):
			vk.append("%s %.0f" % [k, float(cur[k])])
	_index.append("    видео: " + "; ".join(vk))
	_mem_prev = cur
	_save_index()


static func _fmt(v: Variant) -> String:
	return "%.0f" % float(v)


static func _size_of(v: Variant) -> float:
	match typeof(v):
		TYPE_DICTIONARY:
			return float((v as Dictionary).size())
		TYPE_ARRAY:
			return float((v as Array).size())
		TYPE_PACKED_BYTE_ARRAY:
			return float((v as PackedByteArray).size())
		TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_FLOAT32_ARRAY:
			return float(v.size() * 4)
		TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_VECTOR2_ARRAY:
			return float(v.size() * 8)
		TYPE_PACKED_VECTOR3_ARRAY:
			return float(v.size() * 12)
		TYPE_PACKED_COLOR_ARRAY, TYPE_PACKED_VECTOR4_ARRAY:
			return float(v.size() * 16)
	return -1.0


func _mem_vars(o: Object, base: String, cur: Dictionary) -> void:
	for p in o.get_property_list():
		if (int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0:
			continue
		var v = o.get(p["name"])
		var sz := _size_of(v)
		if sz > 0.0:
			cur["%s.%s" % [base, p["name"]]] = sz
		elif v is Object and v != null and not (v is Node) and is_instance_valid(v) and (v as Object).get_script() != null \
				and base.count(".") < 1:
			# вложенный объект скрипта (мир, правила, модели) — на уровень глубже
			_mem_vars(v, "%s.%s" % [base, p["name"]], cur)


func _mem_static(sc: Script, cur: Dictionary) -> void:
	var gs := sc as GDScript
	if gs == null:
		return
	var nm := gs.resource_path.get_file().get_basename()
	# статические переменные — через объект скрипта (get_property_list у GDScript отдаёт и static var)
	for p in gs.get_property_list():
		var v = gs.get(p["name"])
		var sz := _size_of(v)
		if sz > 0.0:
			cur["static %s.%s" % [nm, p["name"]]] = sz
var _clicked := false
var _dbg_tree := ""
var _trees_k: Array = []        ## деревья для наборов break и fire (ближайшие к точке _trees_from, по порядку)
var _trees_from := Vector2.INF


## Камера на дерево k-е по близости к игроку (ярус canopy, взрослые): с dist м со стороны игрока; aim — ствол на 1.4 м
## или крона (0.65 высоты, ближний к камере край).
func _tree_view(v: Dictionary, from: Vector2) -> Dictionary:
	var tr: TerraFloraTrees = _g.forest.trees if _g.forest else null
	if tr == null:
		return {}
	if _trees_from != from:
		_trees_from = from
		_trees_k = []
	if _trees_k.is_empty():
		# у поляны деревья могут быть дальше 45 м (поляна — без стволов в 24 м): радиус — до 120 м
		var all := []
		for rad in [45.0, 120.0]:
			all = tr.cpu_trees(Rect2(from - Vector2(rad, rad), Vector2(2.0 * rad, 2.0 * rad)), [TerraFloraRules.CANOPY])
			if all.size() >= 4:
				break
		all.sort_custom(func(a, b): return (a["p"] as Vector2).distance_to(from) < (b["p"] as Vector2).distance_to(from))
		for t in all:
			var e := tr.variant(int(t["sv"]))
			if not e.is_empty() and int(e.get("kind", 0)) == 0 and float(e.get("H", 0.0)) > 6.0:
				_trees_k.append(t)
			if _trees_k.size() >= 4:
				break
	_dbg_tree = ""
	var k := int(v.get("tree", 0))
	if k >= _trees_k.size():
		return {}
	var t: Dictionary = _trees_k[k]
	var e := tr.variant(int(t["sv"]))
	var xf := tr.tree_transform(t)
	var sc := xf.basis.get_scale().x
	var H := float(e["H"]) * sc
	var tp: Vector2 = t["p"]
	var dir := (from - tp).normalized() if from.distance_to(tp) > 1.0 else Vector2(1, 0)
	var dist := float(v.get("dist", 9.0))
	var ep := tp + dir * dist
	var base: Vector3 = xf.origin
	var eye := Vector3(ep.x, base.y + float(v.get("h", 1.7)), ep.y) + (xf.origin - Vector3(tp.x, xf.origin.y, tp.y))
	eye.y = _ground(ep.x, ep.y) + float(v.get("h", 1.7))
	var target := base + Vector3(0, 1.4, 0)
	if str(v.get("aim", "trunk")) == "trunk":
		# ствол на 1.4 м — по вершинам коры ствола (CUSTOM0.w = 0) сетки: стволы с наклоном и изгибом (клён) уходят
		# от оси на десятки сантиметров, и луч в ось проходил мимо
		var yl := 1.4 / sc
		var sum := Vector3.ZERO
		var cnt := 0
		var m: Mesh = e["meshes"][0]
		var arr := m.surface_get_arrays(0)
		var vv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var c0 = arr[Mesh.ARRAY_CUSTOM0]
		# 13.11: кольца коры ствола (CUSTOM0.w = 0) ниже и выше высоты yl — их середины, между ними — по высоте (у ствола
		# LOD 0 кольца через метр-два: вершин на самой высоте нет; ствол с наклоном уходит от оси)
		var rings := {}
		for i in vv.size():
			if c0 != null and (c0 as PackedFloat32Array)[i * 4 + 3] > 0.0:
				continue
			if absf(vv[i].y - yl) > 3.0:
				continue
			var key := int(roundf(vv[i].y * 20.0))
			var rr: Array = rings.get(key, [Vector3.ZERO, 0])
			rr[0] += vv[i]
			rr[1] += 1
			rings[key] = rr
		var lo := [INF, Vector3.ZERO]
		var hi := [INF, Vector3.ZERO]
		for key in rings:
			var rr: Array = rings[key]
			var c: Vector3 = rr[0] / float(rr[1])
			if c.y <= yl and yl - c.y < lo[0]:
				lo = [yl - c.y, c]
			elif c.y > yl and c.y - yl < hi[0]:
				hi = [c.y - yl, c]
		if lo[0] < INF and hi[0] < INF:
			var tt := (yl - (lo[1] as Vector3).y) / maxf((hi[1] as Vector3).y - (lo[1] as Vector3).y, 1e-3)
			sum = (lo[1] as Vector3).lerp(hi[1], tt)
			cnt = 1
		elif lo[0] < INF or hi[0] < INF:
			sum = lo[1] if lo[0] < INF else hi[1]
			cnt = 1
		if cnt > 0:
			target = xf * (sum / float(cnt))
		# разбор: луч глаз → середина ствола по сетке дерева (TriangleMesh), треугольников в ней и в сетке
		var tm := m.generate_triangle_mesh()
		var tris := 0
		for si in m.get_surface_count():
			var ix = m.surface_get_arrays(si)[Mesh.ARRAY_INDEX]
			tris += (ix as PackedInt32Array).size() / 3 if ix != null else 0
		var inv := xf.affine_inverse()
		var r := tm.intersect_ray(inv * eye, inv.basis * (target - eye).normalized()) if tm != null else {}
		var at_h := 0
		var at_tr := 0
		for i in vv.size():
			if absf(vv[i].y - yl) < 0.15:
				at_h += 1
				if c0 == null or (c0 as PackedFloat32Array)[i * 4 + 3] <= 0.0:
					at_tr += 1
		_dbg_tree = "поверхность 0 «%s», на 1.4 м вершин %d (ствола %d), масштаб %.2f, рамка сетки %s; " % [
			(m as ArrayMesh).surface_get_name(0) if m is ArrayMesh else "?", at_h, at_tr, sc, str(m.get_aabb())]
		_dbg_tree += "ствол на 1.4 м: вершин %d, точка (%.2f, %.2f) от оси; луч в неё: %s; поверхностей %d, треугольников %d, у TriangleMesh %d" % [
			cnt, (sum / maxf(cnt, 1)).x * sc, (sum / maxf(cnt, 1)).z * sc,
			("попал, %.2f м" % (xf * (r["position"] as Vector3)).distance_to(eye)) if not r.is_empty() else "мимо",
			m.get_surface_count(), tris, tm.get_faces().size() / 3 if tm != null else -1]
	if str(v.get("aim", "trunk")) == "limb":
		var cr := float(e.get("crown_r", 2.0)) * sc
		target = base + Vector3(0, 0.62 * H, 0) + Vector3(dir.x, 0, dir.y) * cr * 0.55
	return {"eye": eye, "target": target, "info": "дерево «%s» %.1f м, %.1f м от игрока%s" % [e.get("id", "?"), H,
		tp.distance_to(from), ("; " + _dbg_tree) if _dbg_tree != "" else ""]}


## Метеоры в кадре (направление взгляда look, поле зрения ±30°): 3 потока shower и спорадический; первый — яркий со следом.
func _spawn_meteors(sky: TerraSky, shower: String, look: Vector3) -> String:
	var tries := 0
	while _pin_met.size() < 4 and tries < 300:
		tries += 1
		var m := sky.spawn_meteor(shower if _pin_met.size() < 3 else "")
		if m.is_empty():
			continue
		var c: Vector3 = (m["a"] as Vector3).lerp(m["b"], 0.5).normalized()
		if c.angle_to(look) > deg_to_rad(30.0):
			sky._meteors.erase(m)
			continue
		if _pin_met.is_empty():
			m["flux"] = 2.5
			m["train"] = 2.0
		_pin_met.append(m)
	var r := sky.radiant_direction(shower)
	return "метеоров %d, радиант «%s»: высота %.1f°, азимут %.1f°" % [_pin_met.size(), shower, rad_to_deg(asin(r.y)),
		fposmod(rad_to_deg(atan2(r.x, -r.z)), 360.0)]


func _clear_spot(p: Vector2) -> Vector2:
	for k in 60:
		var q := p + Vector2(float(k) * 1.0, 0).rotated(float(k) * 2.4)
		if _trees_near(q, 2.5) == 0 and _tall_herbs_near(q, 1.6) == 0:
			return q
	for k in 40:
		var q := p + Vector2(float(k) * 1.0, 0).rotated(float(k) * 2.4)
		if _trees_near(q, 2.5) == 0:
			return q
	return p


## 13.11: что рядом с камерой (разбор кадров «одни листья»): деревья и кусты ближе 6 м (вид, расстояние, крона, рост),
## травы выше 0.6 м ближе 1.5 м.
func _near_report(p: Vector2) -> String:
	var tr: TerraFloraTrees = _g.forest.trees if _g.forest else null
	if tr == null:
		return "-"
	var out := []
	for t in tr.cpu_trees(Rect2(p - Vector2(12, 12), Vector2(24, 24))):
		var d := (t["p"] as Vector2).distance_to(p)
		if d > 10.0:
			continue
		var e := tr.variant(int(t["sv"]))
		var sc := float(t.get("s", 1.0))
		out.append([d, "%s %.1f м (крона %.1f, сетка %.1f, рост %.1f)" % [e.get("id", "?"), d, float(e.get("crown_r", 0.0)) * sc,
			_tree_r(e) * sc, float(e.get("H", 0.0)) * sc]])
	var smp := _sampler()
	if tr.rules != null and smp.is_valid():
		for pt in tr.rules.points_in_rect(TerraFloraRules.HERB, Rect2(p - Vector2(1.5, 1.5), Vector2(3, 3)), smp):
			var d := (pt["p"] as Vector2).distance_to(p)
			var sp := TerraPlantLab.spec(str(pt.get("id", "")))
			var h := float((sp.get("growth", {}) as Dictionary).get("height", 0.5)) * float(pt.get("s", 1.0))
			if d <= 1.5 and h > 0.6:
				out.append([d, "трава %s %.1f м (рост %.1f)" % [pt.get("id", "?"), d, h]])
	out.sort_custom(func(a, b): return a[0] < b[0])
	var t := []
	var herbs := 0
	for o in out:
		var herb := str(o[1]).begins_with("трава")
		if herb:
			herbs += 1
			if herbs > 3:
				continue
		t.append(o[1])
		if t.size() >= 12:
			break
	return ", ".join(t) if not t.is_empty() else "пусто"


## 13.11: высокие травы (выше 1 м: лопух, папоротник, белокопытник) ближе r к q — камера среди них видит одни листья.
var _shelter_at := Vector3.INF
var _wet_spot := Vector2.INF
var _steep_spot := Vector2.INF
var _steep_key: Array = []
var _stones: Node3D
var _stones_key := ""
var _stones_info := ""


var _dg_key := ""
var _dg_classes := []


## 17.11, камни и крошка TerraStones: "swr": 0 — мелкий ярус сетками (иначе программным растеризатором движка V5, если
## он есть); "crumbk": k — плотность крошки × k (замер запаса под растеризатор).
func _set_dg(v: Dictionary) -> void:
	if _g.get("stones") == null or not is_instance_valid(_g.stones):
		return
	var st: TerraStones = _g.stones
	var key := "%d|%.2f" % [int(v.get("swr", 0)), float(v.get("crumbk", 1.0))]
	if _dg_key == "":
		_dg_classes = st.classes.duplicate(true)
		_dg_key = "0|1.00"
	if key == _dg_key:
		return
	_dg_key = key
	st.software_raster = int(v.get("swr", 0)) > 0
	var cl: Array[Dictionary] = []
	for C in _dg_classes:
		var d: Dictionary = (C as Dictionary).duplicate(true)
		if str(d.get("kind", "")) == "clod":
			d["clusters"] = float(d.get("clusters", 1.0)) * float(v.get("crumbk", 1.0))
		cl.append(d)
	st.classes = cl
	st.reconfigure()


## DG0 (16.11, план detail_geometry_plan): замер цены камней-сеток поверх грунта. Ключ кадра "stones": k — вокруг точки
## рассыпается ~20 тыс. × k экземпляров скории пяти классов размера (3 см … 50 см), каждый — пока крупнее ~8 пикселей
## (3 … 50 м), три LOD по расстоянию (~600 / 150 / 40 треугольников); "stsh": 0 — без теней. Положения случайные
## (без привязки к текстуре материала): это только замер времени кадра.
func _set_stones(v: Dictionary, pp: Vector3) -> void:
	var k := float(v.get("stones", 0.0))
	var sh := int(v.get("stsh", 1))
	var key := "%.2f|%d|%d|%d" % [k, sh, int(pp.x), int(pp.z)]
	if key == _stones_key:
		return
	_stones_key = key
	_stones_info = ""
	if _stones != null and is_instance_valid(_stones):
		_stones.queue_free()
	_stones = null
	if k <= 0.0 or not TerraRockLab.available() or _g.terrain == null or _g.terrain.world == null:
		return
	var core := TerraNative.core()
	_stones = Node3D.new()
	_stones.name = "StonesDG0"
	_g.add_child(_stones)
	const BASE := 0.1
	const TARGET := [600, 150, 40]
	var variants := []          # [[mesh L0, L1, L2], bottom]
	for sd in [11, 23, 37, 51]:
		var q := TerraRockLab.params_of("scoria", sd, BASE, 2)
		q["res"] = 16.0
		var r: Dictionary = core.call("rock_generate", q)
		var idx: PackedInt32Array = r["idx"]
		if idx.is_empty():
			continue
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = r["pos"]
		arr[Mesh.ARRAY_NORMAL] = r["nrm"]
		arr[Mesh.ARRAY_COLOR] = r["col"]
		arr[Mesh.ARRAY_INDEX] = idx
		var full := ArrayMesh.new()
		full.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var mat := TerraRockLab.material("scoria", sd)
		var lods := []
		for t in TARGET:
			var st := SurfaceTool.new()
			st.create_from(full, 0)
			var li: PackedInt32Array = st.generate_lod(1.0e6, int(t) * 3) if idx.size() > int(t) * 3 else idx
			if li.size() < 12:
				li = idx
			# только использованные вершины
			var remap := {}
			var np := PackedVector3Array()
			var nn := PackedVector3Array()
			var nc := PackedColorArray()
			var ni := PackedInt32Array()
			var pos: PackedVector3Array = r["pos"]
			var nrm: PackedVector3Array = r["nrm"]
			var col: PackedColorArray = r["col"]
			for a in li:
				if not remap.has(a):
					remap[a] = np.size()
					np.append(pos[a])
					nn.append(nrm[a])
					nc.append(col[a])
				ni.append(remap[a])
			var la := []
			la.resize(Mesh.ARRAY_MAX)
			la[Mesh.ARRAY_VERTEX] = np
			la[Mesh.ARRAY_NORMAL] = nn
			la[Mesh.ARRAY_COLOR] = nc
			la[Mesh.ARRAY_INDEX] = ni
			var lm := ArrayMesh.new()
			lm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, la)
			lm.surface_set_material(0, mat)
			lods.append(lm)
		variants.append([lods, float((r["bmin"] as Vector3).y)])
	if variants.is_empty():
		return
	# классы: [радиус камня, м; дальность сетки, м; плотность на м²]
	var classes := [[0.015, 3.0, 150.0], [0.03, 6.0, 40.0], [0.06, 12.0, 10.0], [0.12, 25.0, 2.0], [0.25, 50.0, 0.4]]
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261116
	var buckets := {}           # "вариант|lod" → Array[Transform3D]
	var n_all := 0
	var tris := 0
	for c in classes:
		var rr := float(c[1])
		var n := int(float(c[2]) * PI * rr * rr * k)
		for i in n:
			var d := sqrt(rng.randf()) * rr
			var a := rng.randf() * TAU
			var x := pp.x + cos(a) * d
			var z := pp.z + sin(a) * d
			var h: float = _g.terrain.height_local(x, z)
			if is_nan(h):
				continue
			var lod := 0 if d < rr / 8.0 else (1 if d < rr / 3.0 else 2)
			var vi := rng.randi() % variants.size()
			var sc := float(c[0]) * rng.randf_range(0.7, 1.4) / BASE
			var b := Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3.RIGHT, rng.randf_range(-0.3, 0.3))
			b = b.scaled(Vector3(sc * rng.randf_range(0.8, 1.2), sc * rng.randf_range(0.6, 1.0), sc))
			var bottom: float = variants[vi][1] * sc
			var t3 := Transform3D(b, Vector3(x, h - bottom * 0.45, z))       # утоплен примерно на треть
			var bk := "%d|%d" % [vi, lod]
			if not buckets.has(bk):
				buckets[bk] = []
			(buckets[bk] as Array).append(t3)
			n_all += 1
	for bk in buckets:
		var parts: PackedStringArray = (bk as String).split("|")
		var mesh: ArrayMesh = variants[int(parts[0])][0][int(parts[1])]
		var list: Array = buckets[bk]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = list.size()
		for i in list.size():
			mm.set_instance_transform(i, list[i])
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if sh > 0 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_stones.add_child(mi)
		tris += list.size() * (mesh.surface_get_array_index_len(0) / 3)
	_stones_info = ", камни DG0: %d шт., %.2f млн треугольников, пачек %d%s" % [n_all, tris / 1.0e6, buckets.size(), "" if sh > 0 else ", без теней"]




## 15.11: склон 10–20° у игрока для струек: спиралью, градиент высоты 0.18–0.36; иначе самый близкий к 0.27.
func _find_steep(c0: Vector2, lo := 0.18, hi := 0.36) -> Vector2:
	var best := c0
	var best_d := 1e9
	for k in (140 if hi <= 0.36 else 900):
		var q := c0 + Vector2(sqrt(float(k)) * 45.0, 0).rotated(float(k) * 2.39996)
		var h0 := _ground(q.x, q.y)
		if h0 < 3.0:
			continue
		var gx := (_ground(q.x + 3.0, q.y) - h0) / 3.0
		var gz := (_ground(q.x, q.y + 3.0) - h0) / 3.0
		var gr := sqrt(gx * gx + gz * gz)
		if gr >= lo and gr <= hi:
			return q
		if absf(gr - (lo + hi) * 0.5) < best_d:
			best_d = absf(gr - (lo + hi) * 0.5)
			best = q
	return best


## Открытое низкое место у p: спираль до ~2 км, суша; иначе — где меньше всего высоких трав.
func _low_spot(p: Vector2) -> Vector2:
	var best := p
	var best_n := 1 << 30
	for k in 1600:
		var q := p + Vector2(sqrt(float(k)) * 50.0, 0).rotated(float(k) * 2.39996)
		if _ground(q.x, q.y) < 3.0 or _trees_near(q, 16.0) > 0:
			continue
		var n := _tall_herbs_near(q, 11.0)
		if n == 0:
			return q
		if n < best_n:
			best_n = n
			best = q
	return best
var _wet_note := false


## 13.11: мокрость и снег для набора wet — прямо в рельеф (погода их не раздаёт: drive_terrain выкл.), рельеф отдаёт их
## окружению (G4 / G4b); карта сверху (G1) — вкл., без затенения неба; навес и ящик — один раз, в 9 м перед камерой.
func _set_wet(v: Dictionary, pp: Vector3, f: Vector3) -> String:
	var tn: TerraTerrain = _g.terrain
	if _g.weather:
		_g.weather.drive_terrain = false
		_g.weather.drive_cover = false
	tn.wetness = float(v.get("wet", 0.0))
	tn.snow = float(v.get("snow", 0.0))
	tn._env_weather()
	var env: Environment = tn.get_world_3d().environment
	if env != null and "overhead_map_enabled" in env:
		env.set("overhead_map_sky_occlusion", 0.0)
		env.set("overhead_map_enabled", true)
	if _shelter_at == Vector3.INF:
		var c := pp + f * 9.0
		c.y = _ground(c.x, c.z)
		_g.player.place_at(pp.x, pp.z)
		_shelter_at = c
		_build_shelter(c, f)
	var out := "мокрость %.2f, снег %.2f" % [tn.wetness, tn.snow]
	if env != null:
		out += "; окружение: wetness %s, snow %s, карта сверху %s (размер %s м, высота %s м)" % [str(env.get("wetness")),
			str(env.get("snow")), str(env.get("overhead_map_enabled")), str(env.get("overhead_map_size")), str(env.get("overhead_map_height"))]
	if not _wet_note:
		_wet_note = true
		var sh: Shader = tn.renderer.material.shader if tn.renderer and tn.renderer.material else null
		out += "; движок: g1 %s, g4 %s, g4b %s; варианты шейдеров %s; рельеф — %s" % [str(TerraEngine.has("g1")),
			str(TerraEngine.has("g4")), str(TerraEngine.has("g4b")), ",".join(TerraEngine.variant_defines()),
			"вариант" if sh != null and sh.has_meta(&"terra_base") else "исходный шейдер"]
	return out


## 22.11: тело физики для звука (окклюзия X1, эхо X4, среда X2) у части стенда: коробка размера size, материал
## таблицы TerraSoundEnv.MATERIALS (у навесов стенда — «доски», допущение: материал реквизита не задан).
func _snd_body(mi: Node3D, size: Vector3, mat: String) -> void:
	var b := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = size
	cs.shape = bx
	b.add_child(cs)
	b.set_meta("terra_snd_material", mat)
	mi.add_child(b)


func _build_shelter(c: Vector3, f: Vector3) -> void:
	var root := Node3D.new()
	root.name = "WetShelter"
	_g.add_child(root)
	var basis := Basis.looking_at(f, Vector3.UP)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.55, 0.52, 0.48)
	mat.roughness = 0.85
	for k in ["wetness_enabled", "snow_enabled"]:
		if k in mat:
			mat.set(k, true)
	if "wetness_porosity" in mat:
		mat.set("wetness_porosity", 0.6)
	var parts := [[Vector3(0, 2.6, 0), Vector3(5.0, 0.2, 5.0)]]
	for sx in [-1, 1]:
		for sz in [-1, 1]:
			parts.append([Vector3(sx * 2.2, 1.25, sz * 2.2), Vector3(0.2, 2.5, 0.2)])
	parts.append([Vector3(4.0, 0.5, 0.0), Vector3(1.0, 1.0, 1.0)])         # ящик под открытым небом
	parts.append([Vector3(0.0, 0.4, 0.0), Vector3(0.8, 0.8, 0.8)])         # ящик под навесом
	for pt in parts:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = pt[1]
		mi.mesh = bm
		mi.material_override = mat
		root.add_child(mi)
		mi.global_transform = Transform3D(basis, c + basis * (pt[0] as Vector3))
		_snd_body(mi, pt[1], "wood")


const RT_FOREST := preload("res://addons/terra/runtime/terra_rt_forest.gd")
var _off0 := {}
var _off_note := ""


## 15.11: мокрость земли «Фудзи 2» — прямо в рельеф: gwet — плёнка, gpud — лужи, grain — сила дождя (0..1); погода их не
## раздаёт (drive_terrain выкл.), пока кадр их задаёт; без ключей — как раньше.
var _gw_prev := false
var _gw_info := ""
var _pud_spot := Vector2.INF


## 15.11: крупная лужа воды аддона вокруг точки (спиралью, шаг ~70 м): центр в мире (x, z) или INF.
func _find_puddle(c0: Vector2) -> Vector2:
	var pd: TerraPuddles = _g.puddles
	var tn: TerraTerrain = _g.terrain
	if pd == null or tn == null:
		return Vector2.INF
	if _g.weather:
		_g.weather.drive_terrain = false
	tn.puddle = 1.0
	tn.puddle_k = [Vector3(1, 0, 0), Vector3(1, 0, 0), Vector3(1, 0, 0)]
	var best := Vector2.INF
	var best_a := 0.0
	var off := pd.origin_offset()
	for k in 24:
		var q := c0 + Vector2(sqrt(float(k)) * 70.0, 0).rotated(float(k) * 2.39996)
		if _ground(q.x, q.y) < 3.0:
			continue
		pd.global_position = Vector3(q.x, 0.0, q.y)
		pd.rebuild_now()
		pd.wait()
		for d in pd.list:
			var a := float(d["area"])
			var c: Vector2 = d["center"]
			if a >= 6.0 and a > best_a and a < 700.0:
				best_a = a
				# 21.11: center + origin_offset — мировые координаты; после tp начало сдвинуто, а камера ставится в
				# локальных (иначе soil_rainfx 08: камера на (−7602, 20711), под землёй)
				var wl: Vector3 = tn.world_to_local(c.x + off.x, 0.0, c.y + off.z)
				best = Vector2(wl.x, wl.z)
		if best_a >= 40.0:
			break
	_gw_info = ", лужа найдена: %.0f м² в (%.0f, %.0f)" % [best_a, best.x, best.y]
	print("[shots] ", _gw_info)
	return best


## 19.11: вид из записи F9 ("rec": "last" — последняя папка shots/rec_*, иначе имя папки): место, поворот, время неба,
## влажность грунта и масштаб кадра берутся из строки «state:» её index.txt; ключи самого вида — поверх.
var _rec_state := {}


func _from_rec(v: Dictionary) -> Dictionary:
	if _rec_state.is_empty():
		var name := str(v["rec"])
		if name == "last":
			var best := ""
			for d in DirAccess.get_directories_at("user://shots"):
				if d.begins_with("rec_") and d > best and FileAccess.file_exists("user://shots/%s/index.txt" % d):
					best = d
			name = best
		var txt := FileAccess.get_file_as_string("user://shots/%s/index.txt" % name)
		for ln in txt.split("\n"):
			if ln.begins_with("state: "):
				var j = JSON.parse_string(ln.substr(7))
				if j is Dictionary:
					_rec_state = j
		_rec_state["dir"] = name
		_index.append("запись F9: %s — %s" % [name, "нет строки state (запись сделана до 19.11)" if not _rec_state.has("world") else JSON.stringify(_rec_state)])
	var st := _rec_state
	if not st.has("world"):
		return v
	var r := {"player": true, "yaw": 0.0, "h": 1.7}
	var w: Array = st["world"]
	var rot: Array = st["rot"]
	r["tp"] = [float(w[0]), float(w[2])]
	r["pose"] = [float(w[0]), float(w[1]), float(w[2]), float(rot[0]), float(rot[1])]
	if st.has("doy"):
		r["sky"] = "date:%d:%f" % [int(st["doy"]), float(st["time"])]
		r["sky_year"] = int(st["year"])
	if float(st.get("wet", 0.0)) > 0.0 or float(st.get("puddle", 0.0)) > 0.0 or float(st.get("rain", 0.0)) > 0.0:
		r["gwet"] = float(st.get("wet", 0.0))
		r["gpud"] = float(st.get("puddle", 0.0))
		r["grain"] = float(st.get("rain", 0.0))
	r["scale"] = float(st.get("scale", 0.77))
	for k in v:
		if k != "rec":
			r[k] = v[k]
	return r


var _shelter: Node3D = null


## 20.11: дождь у камеры (TerraRain). "wind": [м/с, откуда °, порывы до м/с] — ветер вручную; "shelter": 1 — навес
## 4 × 3 м перед камерой (крыша с уклоном назад, кромка стока по нижнему краю), "shelter_at": [вперёд м, вправо м].
func _set_rain_fx(v: Dictionary, pp: Vector3) -> void:
	var rf: Node3D = _g.rain_fx if "rain_fx" in _g else null
	if rf == null:
		return
	if v.has("wind"):
		var w: Array = v["wind"]
		rf.wind_override = Vector4(float(w[0]), float(w[1]), float(w[2]) if w.size() > 2 else float(w[0]), 0.0)
	else:
		rf.wind_override = Vector4(-1, 0, 0, 0)
	if _shelter != null and is_instance_valid(_shelter):
		_shelter.queue_free()
		_shelter = null
	if int(v.get("shelter", 0)) <= 0:
		return
	var cam := get_root().get_viewport().get_camera_3d()
	if cam == null or _g.terrain == null:
		return
	var fwd := -cam.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3(0, 0, -1)
	var right := fwd.cross(Vector3.UP).normalized()
	var at: Array = v.get("shelter_at", [4.0, 0.0])
	var c := cam.global_position + fwd * float(at[0]) + right * float(at[1])
	var gy: float = _g.terrain.height_local(c.x, c.z) + float(v.get("shelter_dy", 0.0))     # dy < 0 — навес ниже (крыша видна сверху)
	_shelter = Node3D.new()
	_shelter.name = "ShotShelter"
	get_root().add_child(_shelter)
	_shelter.global_position = Vector3(c.x, gy, c.z)
	_shelter.global_basis = Basis(right, Vector3.UP, -fwd)      # локальная −Z — от камеры
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.35, 0.36, 0.38)
	mat.roughness = 0.4
	# крыша 4 × 3 м: передний (к камере) край 2.5 м, задний 2.9 м — вода сходит к камере
	var roof := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(4.0, 0.06, 3.0)
	roof.mesh = bm
	roof.material_override = mat
	_shelter.add_child(roof)
	roof.position = Vector3(0.0, 2.7, 0.0)
	roof.rotation = Vector3(atan2(0.4, 3.0), 0.0, 0.0)
	_snd_body(roof, bm.size, "wood")
	# столкновения частиц со столбами и кромкой крыши сбоку (карта высот сверху видит только верх): струя с крыши
	# проходила сквозь столб (20.11)
	var rc := GPUParticlesCollisionBox3D.new()
	rc.size = Vector3(4.0, 0.08, 3.0)
	roof.add_child(rc)
	for sx in [-1.8, 1.8]:
		for sz in [-1.3, 1.3]:
			var post := MeshInstance3D.new()
			var pm := BoxMesh.new()
			pm.size = Vector3(0.1, 2.7, 0.1)
			post.mesh = pm
			post.material_override = mat
			_shelter.add_child(post)
			post.position = Vector3(sx, 1.35, sz)
			_snd_body(post, pm.size, "wood")
			var pc := GPUParticlesCollisionBox3D.new()
			pc.size = Vector3(0.12, 2.7, 0.12)
			post.add_child(pc)
	var edge: Node3D = (load("res://addons/terra_weather/runtime/terra_rain_edge.gd") as GDScript).new()
	edge.length = 3.9
	edge.catch_area = 12.0
	_shelter.add_child(edge)
	edge.position = Vector3(0.0, 2.7 - 0.22, 1.52)     # нижний край крыши, наружу — к камере (+Z)
	edge.flow = float(v.get("shelter_flow", 1.0)) * rf.rain       # поток сразу как после долгого дождя


func _set_ground_wet(v: Dictionary, pp: Vector3) -> void:
	var tn: TerraTerrain = _g.terrain
	if tn == null:
		return
	var on := v.has("gwet") or v.has("gpud") or v.has("grain")
	if not on:
		_gw_info = ""
		if _g.weather and v.has("scenario"):
			_g.weather.drive_terrain = true      # 20.11: без ручной мокрости — мокрость, лужи и дождь от погоды (soil_wetup)
	if on:
		if _g.weather:
			_g.weather.drive_terrain = false
		tn.wetness = float(v.get("gwet", 0.0))
		tn.puddle = float(v.get("gpud", 0.0))
		tn.rain_rate = float(v.get("grain", 0.0))
		# 15.11: возраст воды (gage, ч) и цветение (gbloom 0..1): во всех классах грунта одинаково
		var pkv := Vector3(tn.puddle, float(v.get("gage", 0.0)), float(v.get("gbloom", 0.0)))
		tn.puddle_k = [pkv, pkv, pkv]
		tn.renderer.dbg_wet = float(v.get("dbg", 0.0)) if tn.renderer else 0.0
		tn._env_weather()
		# 15.11: лужи — вода аддона: участок под камеру, сборка сразу (без ожидания потока)
		var pd: TerraPuddles = _g.puddles
		if pd != null and is_instance_valid(pd):
			pd.global_position = Vector3(pp.x, 0.0, pp.z)
			pd.rain = tn.rain_rate
			pd.rebuild_now()
			pd.wait()
			_gw_info = ", лужи: %d шт., %.0f м²" % [pd.list.size(), float(pd.stats.get("area", 0.0))]
	elif _gw_prev and not v.has("scenario"):
		tn.wetness = 0.0
		tn.puddle = 0.0
		tn.rain_rate = 0.0
		tn.puddle_k = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
		tn._env_weather()
	_gw_prev = on


## 14.11: вид без части света (light_dbg): "spom" / "pom" — самозатенение / параллакс коры, "fl1" — свет под пологом (TerraFloraTrees.canopy_light), "ddgi", "ao" —
## GTAO окружения; прошлые выключения — назад.
func _apply_off(v: Dictionary) -> void:
	var tr: TerraFloraTrees = _g.forest.trees if _g.forest else null
	var env: Environment = _g.get_viewport().world_3d.environment if _g.get_viewport().world_3d else null
	if env == null and _g.terrain:
		env = _g.terrain.get_world_3d().environment
	var cur := {"fl1": tr.canopy_light if tr else true, "pom": tr.bark_pom if tr else Vector4.ZERO,
		"bias": float(env.get("ddgi_bias")) if env and "ddgi_bias" in env else 0.3, "trunk_k": RT_FOREST.trunk_k,
		"alb": RT_FOREST.crown_albedo_k, "rtf": tr.rt_forest if tr else false, "op": RT_FOREST.opacity_k,
		"ts": RT_FOREST.crown_two_sided, "amt": _g.exposure.amount if _g.exposure else 0.6,
		"sc": RT_FOREST.crown_scatter, "blur": _g.sun.shadow_blur if _g.sun else 1.5,
		"contact": float(_g.sun.get("contact_shadow_length")) if _g.sun and "contact_shadow_length" in _g.sun else 0.0,
		"gsh": _g.forest.grass.cast_shadows if _g.forest and _g.forest.grass else false,
		"split1": _g.sun.directional_shadow_split_1 if _g.sun else 0.025, "matq": _g.terrain.material_quality,
		"tpom": _g.terrain.parallax_distance, "psh": _g.terrain.parallax_shadow, "pao": _g.terrain.parallax_ao, "micro": _g.terrain.renderer.get("micro_distance"),
		"tone": [_g.terrain.renderer.tone_scales, _g.terrain.renderer.tone_hue, _g.terrain.renderer.tone_rough],
		"grade": _g.terrain.renderer.ground_grade,
		"night": [_g.sky.night_ambient, _g.sky.moon_ground_gain, _g.sky.moon_sky_k, _g.sky.moon_vol_density, _g.sky.night_aerial, _g.sky.moon_fog_energy, _g.sky.night_fog_ambient] if _g.sky else [0.1, 4.0, 0.4, 0.0012, 0.1, 1.0, 0.2],
		"rills": _g.terrain.renderer.rills,
		"auto": _g.exposure.auto if _g.exposure else true, "hab": TerraPlantLab.herb_ao_base(),
		"gao": tr.herb_ground_ao if tr else 0.0, "trsh": tr.cast_shadows if tr else true, "keep": tr.shadow_mesh_keep if tr else 0.65,
		"sh": _g.sun.shadow_enabled if _g.sun else true, "fl2": tr.canopy_sun if tr else 1.0,
		"rtsh": bool(_g.sun.get("light_restir")) if _g.sun and "light_restir" in _g.sun else false,
		"lc": _g.exposure.low_cut if _g.exposure else 0.5,
		"lx": _g.local_exposure.enabled_fx if _g.local_exposure else false,
		"lxs": _g.local_exposure.shadows if _g.local_exposure else 0.6,
		"energy": float(env.get("ddgi_energy")) if env and "ddgi_energy" in env else 1.0,
		"ddgi": bool(env.get("ddgi_enabled")) if env and "ddgi_enabled" in env else false,
		"ao": env.ssao_enabled if env else false}
	if _off0.is_empty():
		_off0 = cur
	var off: Array = v.get("off", [])
	if tr:
		tr.canopy_light = bool(_off0["fl1"]) and not ("fl1" in off)
		# "spom" — параллакс коры без самозатенения (y = 0), "pom" — без параллакса (x = 0)
		var bp: Vector4 = _off0["pom"]
		if "spom" in off:
			bp.y = 0.0
		if "pom" in off:
			bp.x = 0.0
		tr.bark_pom = bp
		# "rt_trunks" — RT-лес без стволов-заместителей (пересборка: rt_forest заново)
		var tk: float = 0.0 if "rt_trunks" in off else float(_off0["trunk_k"])
		var want_rtf: bool = bool(_off0["rtf"]) and not ("rt_forest" in off)
		if tr.rt_forest != want_rtf:
			tr.rt_forest = want_rtf
		var ak: float = 1.0 if "alb1" in off else (6.0 if "alb6" in off else (3.0 if "alb3" in off else float(_off0["alb"])))
		var ok: float = 0.6 if "op06" in off else (0.4 if "op04" in off else float(_off0["op"]))
		var ts: bool = bool(_off0["ts"]) and not ("cull_back" in off)
		if tk != RT_FOREST.trunk_k or ak != RT_FOREST.crown_albedo_k or ok != RT_FOREST.opacity_k or ts != RT_FOREST.crown_two_sided:
			RT_FOREST.trunk_k = tk
			RT_FOREST.crown_albedo_k = ak
			RT_FOREST.opacity_k = ok
			RT_FOREST.crown_two_sided = ts
			if tr.rt_forest:
				tr.rt_forest = true
		# рассеяние крон для DDGI: "sc0" / "sc3" / "sc5" / "sc8" (без пересборки)
		RT_FOREST.crown_scatter = 0.0 if "sc0" in off else (0.3 if "sc3" in off else (0.5 if "sc5" in off else (0.8 if "sc8" in off else float(_off0["sc"]))))
		if tr.rt_forest_node:
			tr.rt_forest_node.apply_gi()
	if _g.exposure:
		_g.exposure.amount = 0.8 if "amt08" in off else (1.0 if "amt10" in off else float(_off0["amt"]))
		_g.exposure.low_cut = 0.25 if "lc25" in off else (0.1 if "lc10" in off else float(_off0["lc"]))
	if _g.sun:
		_g.sun.shadow_blur = 0.5 if "blur05" in off else (0.0 if "blur0" in off else float(_off0["blur"]))
		TerraEngine.set_contact_shadow(_g.sun, 0.0 if "contact0" in off else (1.0 if "contact" in off else float(_off0["contact"])))
		_g.sun.directional_shadow_split_1 = 0.08 if "split08" in off else float(_off0["split1"])
		_g.sun.shadow_enabled = bool(_off0["sh"]) and not ("shoff" in off)
		if bool(_off0["rtsh"]):
			TerraEngine.set_rt_sun_shadow(env, _g.sun, not ("rtsh" in off) and not ("shoff" in off))
	TerraPlantLab.set_herb_ao_base(0.62 if "ao62" in off else float(_off0["hab"]))
	if tr:
		tr.herb_ground_ao = 0.0 if "gao0" in off else float(_off0["gao"])
		var want_sh: bool = bool(_off0["trsh"]) and not ("trsh" in off)
		if tr.cast_shadows != want_sh:
			tr.cast_shadows = want_sh
		var kp: float = 0.45 if "keep45" in off else (0.3 if "keep30" in off else (0.15 if "keep15" in off else float(_off0["keep"])))
		if not is_equal_approx(tr.shadow_mesh_keep, kp):
			tr.shadow_mesh_keep = kp
		tr.canopy_sun = 0.0 if ("fl2" in off or "shoff" in off) else float(_off0["fl2"])
	if _g.forest and _g.forest.grass:
		_g.forest.grass.cast_shadows = bool(_off0["gsh"]) and not ("gsh" in off)
	var rn := _g.terrain.renderer
	_g.terrain.parallax_distance = 0.0 if "tpom" in off else (12.0 if "tpom12" in off else float(_off0["tpom"]))
	_g.terrain.parallax_shadow = 0.0 if "psh0" in off else float(_off0["psh"])
	_g.terrain.parallax_ao = 0.0 if ("ao0" in off or "pom0" in off) else float(_off0["pao"])
	_g.terrain.show_lod = "showlod" in off
	var tm: ShaderMaterial = _g.terrain.renderer.material
	if tm:
		tm.set_shader_parameter("dbg_view", 2 if "rilldbg" in off else (1 if "albedo" in off else 0))
		tm.set_shader_parameter("normal_k", 0.0 if "nrm0" in off else 1.0)
		if tm.get_shader_parameter("surf_woff") != null:
			tm.set_shader_parameter("pom_unstretch", 0.0 if "pus0" in off else 1.0)     # 16.11: сдвиги цвета на стенках камней
		tm.set_shader_parameter("pom_smooth", 8.0 if "phs8" in off else (4.0 if "phs4" in off else (2.0 if "phs2" in off else 1.0)))
		tm.set_shader_parameter("pom_dbg_steps", 4.0 if "pst4" in off else 1.0)
		tm.set_shader_parameter("pom_dbg_sharp", 0.0 if "shp0" in off else 1.0)
		tm.set_shader_parameter("pom_dbg_depth", 0.5 if "pdh" in off else 1.0)
		tm.set_shader_parameter("pom_mip", 0.0 if "pmb0" in off else 1.0)
		tm.set_shader_parameter("pom_dbg_grad", 4.0 if "pgr4" in off else (2.0 if "pgr2" in off else 1.0))
		if _off0.get("micro") != null:
			_g.terrain.renderer.set("micro_distance", 0.0 if "mic0" in off else _off0["micro"])
			tm.set_shader_parameter("micro_distance", 0.0 if "mic0" in off else _off0["micro"])
		tm.set_shader_parameter("bump_keep", 0.0 if "bk0" in off else 1.0)
	if _g.gtao:
		if not _off0.has("gtao_fx"):
			_off0["gtao_fx"] = _g.gtao.enabled
		_g.gtao.enabled = bool(_off0["gtao_fx"]) and not ("gtao0" in off)
	# 19.11, разбор базовой цены материала: matq0 — без текстур (цвет поверхностей), rag0 — без рваных переходов
	# (второй расчёт весов), s3 — третья поверхность смеси только при весе от 25 %
	var mq: int = 0 if "matq0" in off else (1 if "matq1" in off else int(_off0["matq"]))
	tm.set_shader_parameter("blend_ragged", _g.terrain.blend_ragged and not ("rag0" in off))
	tm.set_shader_parameter("surf3_distance", 0.0 if "s3" in off else 100000.0)
	if _g.terrain.material_quality != mq:
		_g.terrain.material_quality = mq
	rn.rills = Vector4(0.0, rn.rills.y, rn.rills.z, rn.rills.w) if "rill0" in off else _off0["rills"]
	if "tone0" in off:
		rn.tone_scales = Vector4(0.0, 0.0, 0.0, 0.0)
		rn.tone_hue = 0.0
		rn.tone_rough = 0.0
	else:
		rn.tone_scales = _off0["tone"][0]
		rn.tone_hue = float(_off0["tone"][1])
		rn.tone_rough = float(_off0["tone"][2])
	rn.ground_grade = _off0["grade"]
	if "g0" in off:
		rn.ground_grade = Vector4(1.0, 1.0, 0.0, 0.0)
	elif "gA" in off:
		rn.ground_grade = Vector4(0.75, 0.9, -0.02, 0.0)
	elif "gB" in off:
		rn.ground_grade = Vector4(0.55, 0.8, -0.05, 0.0)
	elif "gC" in off:
		rn.ground_grade = Vector4(0.4, 0.65, -0.07, 0.0)
	if _g.sky:
		# 15.11: ночь — освещение земли: na1/na2/na3 — night_ambient 0.05/0.2/0.5; mg1/mg2 — луна на землю x2/x8; ms10 — небо от луны как было
		var nt: Array = _off0["night"]
		var sk: TerraSky = _g.sky
		sk.night_ambient = 0.05 if "na1" in off else (0.2 if "na2" in off else (0.5 if "na3" in off else float(nt[0])))
		sk.moon_ground_gain = 2.0 if "mg1" in off else (8.0 if "mg2" in off else float(nt[1]))
		sk.moon_sky_k = 1.0 if "ms10" in off else float(nt[2])
		sk.moon_vol_density = 0.0 if "vol0" in off else (0.02 if "vol3" in off else float(nt[3]))
		sk.night_aerial = 1.0 if "ap1" in off else (0.0 if "ap0" in off else float(nt[4]))
		sk.moon_fog_energy = 0.0 if "mf0" in off else (1.0 if "mf1" in off else (4.0 if "mf4" in off else float(nt[5])))
		sk.night_fog_ambient = 1.0 if "fa1" in off else (0.0 if "fa0" in off else float(nt[6]))
	if _g.exposure:
		_g.exposure.auto = bool(_off0["auto"]) and not ("aefix" in off)
	if _g.local_exposure:
		_g.local_exposure.enabled_fx = (bool(_off0["lx"]) or "lx" in off or "lx4" in off) and not ("aefix" in off)
		_g.local_exposure.shadows = 0.4 if "lx4" in off else float(_off0["lxs"])
		_g.local_exposure.debug_base = "lxb" in off
	if env:
		if "ddgi_enabled" in env:
			env.set("ddgi_enabled", bool(_off0["ddgi"]) and not ("ddgi" in off))
		env.ssao_enabled = bool(_off0["ao"]) and not ("ao" in off) and not ("gtao0" in off)
		if not _off0.has("fogv"):
			_off0["fogv"] = [env.fog_enabled, env.volumetric_fog_enabled, bool(env.get("overhead_map_enabled")) if "overhead_map_enabled" in env else false]
		if not _off0.has("rls"):
			_off0["rls"] = env.reflected_light_source
		env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED if "rl0" in off else _off0["rls"]
		env.fog_enabled = bool(_off0["fogv"][0]) and not ("fog0" in off or "efog0" in off)
		env.volumetric_fog_enabled = bool(_off0["fogv"][1]) and not ("fog0" in off or "vfog0" in off)
		if "overhead_map_enabled" in env:
			env.set("overhead_map_enabled", bool(_off0["fogv"][2]) and not ("cover0" in off))
		if "ddgi_energy" in env:
			env.set("ddgi_energy", 3.0 if "energy3" in off else float(_off0["energy"]))
		if "ddgi_bias" in env:
			env.set("ddgi_bias", 0.8 if "bias" in off else float(_off0["bias"]))
	_off_note = ("выкл.: " + ", ".join(off)) if not off.is_empty() else ""
	if off.any(func(o): return str(o).begins_with("sc")) and not TerraEngine.has("dgm"):
		_off_note += " (в движке нет рассеяния крон — DG-M: вид как sc0)"


## 14.11: средняя яркость (sRGB 0–255) в центре кадра (ствол, 60×160) и внизу (земля) — для разбора света.
func _probe(img: Image) -> String:
	var w := img.get_width()
	var h := img.get_height()
	var acc := [Vector3.ZERO, Vector3.ZERO]
	var n := [0, 0]
	for k in 2:
		var x0 := w / 2 - 30 if k == 0 else w / 4
		var x1 := w / 2 + 30 if k == 0 else w * 3 / 4
		var y0 := h / 2 - 80 if k == 0 else h * 4 / 5
		var y1 := h / 2 + 80 if k == 0 else h - 10
		for y in range(y0, y1, 2):
			for x in range(x0, x1, 2):
				var c := img.get_pixel(x, y)
				acc[k] += Vector3(c.r, c.g, c.b)
				n[k] += 1
	var a: Vector3 = acc[0] / max(n[0], 1) * 255.0
	var b: Vector3 = acc[1] / max(n[1], 1) * 255.0
	return "яркость: центр (ствол) %.0f %.0f %.0f, низ (земля) %.0f %.0f %.0f" % [a.x, a.y, a.z, b.x, b.y, b.z]


## 13.11: состояния вариантов видов (cpu_trees и коллизия берут только «ready»)
func _sv_states(ids: Array) -> String:
	var tr: TerraFloraTrees = _g.forest.trees if _g.forest else null
	if tr == null:
		return "-"
	var cnt := {}
	for e in tr._sv:
		var id := str(e.get("id", "?"))
		if ids.has(id):
			var k := "%s %s" % [id, str(e.get("state", "?"))]
			cnt[k] = int(cnt.get(k, 0)) + 1
	var out := []
	for k in cnt:
		out.append("%s ×%d" % [k, cnt[k]])
	return "варианты: " + ", ".join(out)


func _tall_herbs_near(q: Vector2, r: float) -> int:
	var tr: TerraFloraTrees = _g.forest.trees if _g.forest else null
	var smp := _sampler()
	if tr == null or tr.rules == null or not smp.is_valid():
		return 0
	var n := 0
	for pt in tr.rules.points_in_rect(TerraFloraRules.HERB, Rect2(q - Vector2(r, r), Vector2(2 * r, 2 * r)), smp):
		if (pt["p"] as Vector2).distance_to(q) > r:
			continue
		var sp := TerraPlantLab.spec(str(pt.get("id", "")))
		var h := float((sp.get("growth", {}) as Dictionary).get("height", 0.5)) * float(pt.get("s", 1.0))
		if h > 1.0:
			n += 1
	return n


## Место вида sid яруса трав (правила флоры) ближе всего к c в радиусе r; нет — Vector2.INF.
func _find_species(sid: String, c: Vector2, r: float) -> Vector2:
	var tr: TerraFloraTrees = _g.forest.trees if _g.forest else null
	var smp := _sampler()
	if tr == null or tr.rules == null or not smp.is_valid():
		return Vector2.INF
	var cand := []
	for pt in tr.rules.points_in_rect(TerraFloraRules.HERB, Rect2(c - Vector2(r, r), Vector2(2 * r, 2 * r)), smp):
		if str(pt.get("id", "")) == sid:
			cand.append(pt["p"])
	cand.sort_custom(func(a, b): return (a as Vector2).distance_to(c) < (b as Vector2).distance_to(c))
	# 13.11: не под кроной (ель с ветвями до земли — в кадре одни лапы)
	for q in cand.slice(0, 12):
		if _trees_near(q, 0.3) == 0:
			return q
	return cand[0] if not cand.is_empty() else Vector2.INF


## Ближайшее к игроку место пояса biome (вероятность пояса ≥ 0.9, иначе — наибольшая), сетка dist/60 (≥ 60 м) до dist; skip —
## пропустить столько ближайших (места дальше друг от друга 150 м).
func _find_biome(biome: String, from: Vector2, dist: float, skip: int) -> Dictionary:
	var tr: TerraFloraTrees = _g.forest.trees if _g.forest else null
	var rules: TerraFloraRules = tr.rules if tr else _loc_rules()
	if rules == null:
		return {}
	var bi := -1
	for i in rules.biomes.size():
		if str(rules.biomes[i]["id"]) == biome:
			bi = i
	if bi < 0:
		return {}
	var smp := _sampler()
	if not smp.is_valid():
		return {}
	var good := []
	var best := {}
	var st := maxf(60.0, dist / 60.0)
	var n := int(dist / st)
	for iz in range(-n, n + 1):
		for ix in range(-n, n + 1):
			var p := from + Vector2(ix, iz) * st
			var dd := p.distance_to(from)
			if dd > dist:
				continue
			var hg: Vector3 = smp.call(p.x, p.y)
			if is_nan(hg.x) or hg.x < rules.sea_level + 0.5:
				continue
			var inp := rules.inputs_at(p.x, p.y, hg)
			var pr: float = rules.biome_probs(inp)[bi]
			var r := {"p": p, "prob": pr, "d": dd, "slope": inp[1]}
			if pr >= 0.9:
				good.append(r)
			elif best.is_empty() or pr > float(best["prob"]):
				best = r
	if good.is_empty():
		return best
	good.sort_custom(func(a, b): return float(a["d"]) < float(b["d"]))
	var picked := []
	for r in good:
		var far := true
		for q in picked:
			if (r["p"] as Vector2).distance_to(q["p"]) < 150.0:
				far = false
				break
		if far:
			picked.append(r)
			if picked.size() > skip:
				return r
	return picked[-1]


# --- 21.11: звук на выходе Godot (шина Master) за время вида: пик, щелчки, провалы ---
# Пишется то, что Godot отдаёт драйверу. Треск на слух при чистой записи — значит, звук рвётся после Godot (вывод
# Windows не успевает: буфер audio/driver/output_latency, по умолчанию 15 мс).
var _aud_rec: AudioEffectRecord = null
var _aud_t0 := 0


func _aud_start() -> void:
	if _aud_rec == null:
		_aud_rec = AudioEffectRecord.new()
		_aud_rec.format = AudioStreamWAV.FORMAT_16_BITS
		AudioServer.add_bus_effect(0, _aud_rec)
	_aud_rec.set_recording_active(false)
	_aud_rec.set_recording_active(true)
	_aud_t0 = Time.get_ticks_msec()


## Остановить запись вида и разобрать: строка для index.txt ("" — записи нет). Щелчок — вторая разность больше 0,2
## и больше 40 средних; провал — 32+ одинаковых отсчёта подряд посреди звука (RMS вокруг выше −50 дБ). Есть
## щелчки или провалы — wav рядом с кадром.
func _aud_stop(wav_path: String) -> String:
	if _aud_rec == null or not _aud_rec.is_recording_active():
		return ""
	_aud_rec.set_recording_active(false)
	var w: AudioStreamWAV = _aud_rec.get_recording()
	if w == null or w.data.size() < 8:
		return "звук: записи нет"
	var d := w.data
	var ch := 2 if w.stereo else 1
	var n := d.size() / (2 * ch)
	var peak := 0.0
	var sum2 := 0.0
	var sum_dd := 0.0
	var x := PackedFloat32Array()
	x.resize(n)
	for i in n:
		var v := float(d.decode_s16(i * 2 * ch)) / 32768.0
		x[i] = v
		peak = maxf(peak, absf(v))
		sum2 += v * v
		if i >= 2:
			sum_dd += absf(v - 2.0 * x[i - 1] + x[i - 2])
	var mean_dd := sum_dd / maxf(float(n - 2), 1.0)
	var clicks := 0
	var last_click := -100000
	for i in range(2, n):
		var dd := absf(x[i] - 2.0 * x[i - 1] + x[i - 2])
		if dd > 0.2 and dd > 40.0 * mean_dd and i - last_click > 480:
			clicks += 1
			last_click = i
	var drops := 0
	var run := 0
	for i in range(1, n):
		if x[i] == x[i - 1]:
			run += 1
		else:
			if run >= 32:
				var a := maxi(i - run - 480, 0)
				var e := 0.0
				for k in range(a, i - run):
					e += x[k] * x[k]
				if i - run - a > 0 and 10.0 * log(e / float(i - run - a) + 1e-20) / log(10.0) > -50.0:
					drops += 1
			run = 0
	var rms_db := 10.0 * log(sum2 / float(n) + 1e-20) / log(10.0)
	if clicks + drops > 0:
		w.save_to_wav(wav_path)
	return "звук на выходе (левый канал, %.1f с): пик %.1f дБFS, RMS %.1f дБFS, щелчков %d, провалов %d%s" % [
		float(n) / float(w.mix_rate), 20.0 * log(peak + 1e-9) / log(10.0), rms_db, clicks, drops,
		" → " + wav_path.get_file() if clicks + drops > 0 else ""]
