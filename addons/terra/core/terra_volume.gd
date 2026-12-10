@tool
class_name TerraVolume
extends RefCounted
## V0: объём материала (кора) → карты для POM (claude/voxel_detail_plan.md). Считает terracore (volume_bake):
## пластины коры вдоль волокон, трещины с нависающей губой, слои кора → луб → древесина; бейк — высоты трёх
## слоёв, нормаль, AO лучами по объёму, карта горизонтов в 8 направлениях (тень щелей под нависаниями), полость,
## цвет, шероховатость, номер слоя. Карты бесшовны по x (окружность ствола) и y (вдоль волокон).
##   var maps := TerraVolume.bake(TerraVolume.preset("juniper_old"))   # → {"textures": {...}, "info": {...}}

const PRESETS := {
	# старый можжевельник: длинные гребни-ленты вдоль волокон, глубокие узкие щели, волокнистая серо-бурая кора
	"juniper_old": {"name": "Можжевельник старый", "size_x": 0.48, "size_y": 1.2, "depth": 0.045, "plate": 0.013,
		"ridge": 3.5, "sec_depth": 0.25, "sec_w": 1.0, "fragment": 0.1, "aspect": 6.5, "jitter": 0.75,
		"plate_hvar": 0.003, "dome": 0.005, "plate_noise": 0.0006, "flake": 0.0, "flake_step": 0.0012,
		"strands": 0.0013, "fissure_depth": 0.016, "fissure_w": 0.0018, "undercut": 0.0025, "lip": 0.0025,
		"shoulder": 0.0015, "branch": 0.9, "bark_t": 0.022, "inner_t": 0.003, "fibre": 0.0008, "fibre_scale": 0.0025,
		"ribbons": 0.45, "ribbon_w": 0.007, "ribbon_len": 0.22, "ribbon_t": 0.0012, "ribbon_lift": 0.005,
		"c_top": Color(0.56, 0.50, 0.43), "c_fissure": Color(0.22, 0.16, 0.12), "c_inner": Color(0.55, 0.30, 0.18),
		"c_wood": Color(0.72, 0.68, 0.62), "color_var": 0.12, "weather": 0.75, "streaks": 0.3, "rough_top": 0.8,
		"fibre_contrast": 0.5, "streak_mix": 0.5, "c_streak": Color(0.36, 0.28, 0.22),
		"rough_fissure": 0.95},
	# сосна (низ ствола): крупные пластины-чешуи, слоистые, щели до красноватого луба
	"pine": {"name": "Сосна (низ ствола)", "size_x": 0.3, "size_y": 0.5, "depth": 0.045, "plate": 0.06,
		"aspect": 1.8, "jitter": 0.85, "plate_hvar": 0.005, "dome": 0.003, "plate_noise": 0.001, "flake": 0.8,
		"flake_step": 0.002, "fissure_depth": 0.02, "fissure_w": 0.003, "undercut": 0.004, "lip": 0.004,
		"shoulder": 0.002, "branch": 0.2, "ridge": 2.2, "sec_depth": 0.45, "fragment": 0.5, "block_h": 0.003,
		"scales": 0.3, "scale_t": 0.0015, "c_scale": Color(0.78, 0.42, 0.22), "bark_t": 0.022, "inner_t": 0.004, "fibre": 0.0007, "fibre_scale": 0.004,
		"c_top": Color(0.40, 0.30, 0.24), "c_fissure": Color(0.36, 0.17, 0.09), "c_inner": Color(0.66, 0.34, 0.20),
		"c_wood": Color(0.80, 0.68, 0.50), "color_var": 0.14},
	# дуб по росту и разрывам (Lefebvre & Neyret): борозды — из симуляции, а не из ячеек
	"oak_grown": {"name": "Дуб (рост и разрывы)", "size_x": 0.36, "size_y": 0.72, "depth": 0.07, "plate": 0.012,
		"aspect": 2.5, "ridge": 1.0, "sec_depth": 0.0, "sec_w": 1.2, "fragment": 0.3, "jitter": 0.9, "warp": 0.25,
		"fracture": 1.0, "f_g0": 0.75, "f_strain": 0.08, "f_kf": -0.6, "f_gap": 0.005, "f_ke": 0.12, "f_speed": 8, "f_inglis": 3.0, "f_join": 0.9, "f_flow": 0.6, "f_flow_scale": 0.018, "f_open_aspect": 0.1, "f_smooth": 16, "micro_cracks": 0.8, "micro_cell": 0.009, "micro_w": 0.0007, "micro_d": 0.003, "cross": 0.45, "cross_sp": 0.03, "cross_h": 0.002, "cross_tilt": 0.08, "cross_depth": 0.3, "cross_w": 1.2, "f_jitter": 0.7,
		"f_follow": 0.6, "f_weakness": 0.5, "plate_hvar": 0.004, "dome": 0.03, "dome_r": 0.012, "edge_jag": 0.0025, "plate_noise": 0.004,
		"rough_oct": 7, "rough_gain": 0.6, "block_h": 0.0, "fissure_depth": 0.025, "fissure_w": 0.006, "v_shape": 0.9, "undercut": 0.0,
		"lip": 0.004, "shoulder": 0.006, "bark_t": 0.038, "inner_t": 0.004, "strands": 0.0004, "flakes": 0.35, "flake_size": 0.009, "flake_aspect": 1.8, "flake_t": 0.0016,
		"flake_gap": 0.0006, "flake_tilt": 0.1, "flake_curl": 0.0016, "lamellae": 0.0, "lamella_step": 0.0028,
		"pits": 0.0, "pit_r": 0.0008, "micro_contrast": 0.7, "speckle": 0.35, "lichen": 0.05, "c_lichen": Color(0.62, 0.64, 0.55), "crumble": 0.0035, "crumble_reach": 0.9, "crumble_scale": 0.012, "crumble_aspect": 2.0,
		"c_top": Color(0.50, 0.45, 0.39), "c_fissure": Color(0.16, 0.13, 0.10), "c_inner": Color(0.60, 0.36, 0.22),
		"c_wood": Color(0.76, 0.64, 0.46), "color_var": 0.18, "weather": 0.12, "streaks": 0.15},
	# берёза: белая береста с чечевичками, тёмные пятна старой коры с трещинами
	# 28.11: пятен 0.2 → 0.06 (ствол выходил «леопардом» по всей высоте; доля — на глаз, допущение), трещины 0.08 → 0.145
	# (значение подгонки по снимку, presets/bark/volume_fit.json bark_birch c_fissure 252424)
	"birch": {"name": "Берёза", "size_x": 0.3, "size_y": 0.4, "depth": 0.03, "plate": 0.02, "ridge": 1.5,
		"aspect": 1.5, "jitter": 0.85, "plate_hvar": 0.002, "dome": 0.002, "plate_noise": 0.0004, "flake": 0.0,
		"fissure_depth": 0.008, "fissure_w": 0.0018, "undercut": 0.0015, "lip": 0.002, "shoulder": 0.001,
		"branch": 0.2, "bark_t": 0.012, "inner_t": 0.002, "patches": 0.06, "lenticels": 0.6, "lenticel_len": 0.012,
		"lenticel_gap": 0.01, "c_top": Color(0.9, 0.89, 0.86), "c_fissure": Color(0.145, 0.14, 0.14),
		"c_inner": Color(0.62, 0.45, 0.3), "c_wood": Color(0.82, 0.74, 0.6), "color_var": 0.05, "weather": 0.0,
		"streaks": 0.0, "c_streak": Color(0.22, 0.16, 0.13)},
	# тополь / ива / ольха — от дуба: блоки, наклонные верхи
	"poplar": {"name": "Тополь", "size_x": 0.36, "size_y": 0.72, "depth": 0.055, "plate": 0.011, "aspect": 5.0,
		"ridge": 2.6, "sec_depth": 0.45, "sec_w": 1.5, "fragment": 0.5, "jitter": 0.95, "warp": 0.65, "plate_hvar": 0.004,
		"dome": 0.005, "plate_noise": 0.002, "block_h": 0.003, "tilt": 0.05, "fissure_depth": 0.026,
		"fissure_w": 0.006, "v_shape": 0.8, "undercut": 0.0, "lip": 0.004, "shoulder": 0.003, "branch": 0.92, "bark_t": 0.03, "inner_t": 0.004, "c_top": Color(0.52, 0.5, 0.46),
		"c_fissure": Color(0.14, 0.13, 0.12), "c_inner": Color(0.6, 0.4, 0.25), "c_wood": Color(0.78, 0.7, 0.55)},
	# тополь, ива, ольха — тем же ростом и разрывами, что дуб (base — от чего отличаются)
	"poplar_grown": {"base": "oak_grown", "name": "Тополь (рост и разрывы)", "f_strain": 0.05, "dome": 0.015, "dome_r": 0.006,
		"cross": 0.6, "cross_sp": 0.02, "cross_h": 0.003, "micro_cracks": 0.5, "fissure_depth": 0.03, "v_shape": 0.6,
		"c_top": Color(0.56, 0.55, 0.51), "c_fissure": Color(0.12, 0.11, 0.10), "c_streak": Color(0.42, 0.40, 0.36),
		"weather": 0.5, "lichen": 0.1},
	"willow_grown": {"base": "oak_grown", "name": "Ива (рост и разрывы)", "f_strain": 0.035, "f_inglis": 2.0, "f_jitter": 0.5,
		"dome": 0.02, "dome_r": 0.006, "cross": 0.2, "fissure_depth": 0.025, "moss": 0.45,
		"f_slant": -0.18, "f_follow": 0.9,
		"c_top": Color(0.47, 0.44, 0.36), "c_fissure": Color(0.14, 0.12, 0.08), "c_moss": Color(0.30, 0.33, 0.10)},
	# сосна (низ ствола) тем же ростом: редкие борозды + глубокие поперечные надломы → пластины; пластины слоистые
	# (уступы чешуй), местами чешуя сошла — оранжевый нижний слой
	"pine_grown": {"base": "oak_grown", "name": "Сосна (рост и разрывы)", "size_x": 0.3, "size_y": 0.5, "f_strain": 0.11,
		"f_jitter": 0.9, "cross": 0.9, "cross_sp": 0.05, "cross_len": 0.06, "plate": 0.05, "lichen": 0.02, "cross_depth": 1.0, "cross_w": 2.0, "cross_h": 0.004, "cross_tilt": 0.05,
		"fissure_depth": 0.02, "fissure_w": 0.004, "v_shape": 0.4, "dome": 0.008, "dome_r": 0.01, "flake": 0.8, "flake_step": 0.002,
		"scales": 0.2, "scale_t": 0.0025, "c_scale": Color(0.70, 0.45, 0.30), "micro_cracks": 0.2, "f_open_aspect": 0.06, "flakes": 0.0, "crumble": 0.002,
		"c_top": Color(0.40, 0.30, 0.24), "c_fissure": Color(0.30, 0.15, 0.08), "c_inner": Color(0.66, 0.34, 0.20),
		"c_streak": Color(0.45, 0.33, 0.25), "bark_t": 0.022},
	# можжевельник тем же ростом: длинные узкие трещины с наклоном волокон, ленты волокон отходят
	"juniper_grown": {"base": "oak_grown", "name": "Можжевельник (рост и разрывы)", "size_x": 0.48, "size_y": 1.2, "depth": 0.045,
		"plate": 0.013, "aspect": 6.5, "f_strain": 0.03, "f_inglis": 1.2, "f_open_aspect": 0.03, "f_jitter": 0.4, "f_slant": 0.12,
		"f_follow": 0.9, "f_gap": 0.002, "fissure_depth": 0.012, "fissure_w": 0.0015, "v_shape": 0.3, "shoulder": 0.0015,
		"dome": 0.004, "dome_r": 0.004, "cross": 0.0, "micro_cracks": 0.0, "crumble": 0.001, "flakes": 0.0, "edge_jag": 0.001,
		"strands": 0.0015, "fibre": 0.002, "fibre_scale": 0.007, "ribbons": 0.5, "ribbon_w": 0.006, "ribbon_len": 0.22,
		"ribbon_t": 0.0012, "ribbon_lift": 0.005, "plate_noise": 0.0008, "plate_hvar": 0.002, "bark_t": 0.022, "inner_t": 0.003,
		"c_top": Color(0.56, 0.50, 0.43), "c_fissure": Color(0.22, 0.16, 0.12), "c_inner": Color(0.55, 0.30, 0.18),
		"c_wood": Color(0.72, 0.68, 0.62), "weather": 0.75, "streaks": 0.3, "fibre_contrast": 0.6, "streak_mix": 0.5,
		"c_streak": Color(0.36, 0.28, 0.22), "lichen": 0.0, "speckle": 0.1},
	"alder_grown": {"base": "oak_grown", "name": "Ольха чёрная (рост и разрывы)", "depth": 0.035, "f_g0": 0.88, "f_strain": 0.1,
		"fissure_depth": 0.008, "fissure_w": 0.003, "dome": 0.006, "dome_r": 0.006, "cross": 0.3, "cross_h": 0.0015,
		"micro_cracks": 0.3, "bark_t": 0.012, "c_top": Color(0.32, 0.31, 0.30), "c_fissure": Color(0.13, 0.12, 0.11),
		"c_inner": Color(0.70, 0.38, 0.18), "weather": 0.05, "streak_mix": 0.0, "speckle": 0.12, "lichen": 0.02, "micro_contrast": 0.4},
	# ель: тонкая кора мелкими округлыми чешуйками, серо-бурая, под чешуёй — рыжеватая
	"spruce_grown": {"base": "pine_grown", "name": "Ель (чешуйки)", "size_x": 0.24, "size_y": 0.36, "depth": 0.03,
		"plate": 0.018, "f_strain": 0.035, "cross_sp": 0.018, "cross_len": 0.02, "cross_h": 0.0015, "fissure_depth": 0.003,
		"fissure_w": 0.0015, "v_shape": 0.2, "dome": 0.004, "dome_r": 0.006, "flake": 0.9, "flake_step": 0.0012, "scales": 0.45,
		"scale_t": 0.0012, "bark_t": 0.012, "c_top": Color(0.42, 0.35, 0.31), "c_fissure": Color(0.28, 0.19, 0.14),
		"c_scale": Color(0.50, 0.37, 0.29), "c_streak": Color(0.40, 0.33, 0.29), "lichen": 0.08, "speckle": 0.25},
	# яблоня: серо-бурая, неровные отслаивающиеся пластинки, под ними светлее
	"apple_grown": {"base": "pine_grown", "name": "Яблоня (отслаивающиеся пластинки)", "size_x": 0.24, "size_y": 0.4,
		"depth": 0.035, "plate": 0.03, "f_strain": 0.08, "f_jitter": 1.0, "cross_sp": 0.035, "cross_len": 0.04,
		"fissure_depth": 0.01, "fissure_w": 0.003, "dome": 0.005, "scales": 0.35, "scale_t": 0.0015, "bark_t": 0.016,
		"c_top": Color(0.43, 0.40, 0.36), "c_fissure": Color(0.17, 0.14, 0.11), "c_scale": Color(0.60, 0.48, 0.36),
		"c_inner": Color(0.62, 0.42, 0.26), "c_streak": Color(0.40, 0.37, 0.33), "lichen": 0.12, "speckle": 0.3},
	# конский каштан: тёмно-серые тонкие пластины, у старых — по спирали (наклон волокон)
	"chestnut_grown": {"base": "pine_grown", "name": "Конский каштан (пластины по спирали)", "size_x": 0.3, "size_y": 0.5,
		"plate": 0.04, "f_strain": 0.09, "f_slant": 0.14, "f_follow": 0.8, "cross_sp": 0.045, "fissure_depth": 0.014,
		"scales": 0.25, "scale_t": 0.0015, "c_top": Color(0.37, 0.33, 0.30), "c_fissure": Color(0.14, 0.11, 0.09),
		"c_scale": Color(0.52, 0.40, 0.30), "c_inner": Color(0.58, 0.36, 0.22), "c_streak": Color(0.34, 0.31, 0.28),
		"lichen": 0.06},
	# вишня / сакура: гладкая блестящая красно-бурая кора с поперечными полосами чечевичек, местами отходит лентами
	"cherry": {"base": "birch", "name": "Вишня, сакура (поперечные чечевички)", "size_x": 0.24, "size_y": 0.3,
		"lenticels": 0.85, "lenticel_len": 0.022, "lenticel_gap": 0.009, "patches": 0.001, "fissure_depth": 0.004,
		"c_top": Color(0.36, 0.22, 0.19), "c_fissure": Color(0.12, 0.08, 0.07), "c_inner": Color(0.62, 0.38, 0.26),
		"color_var": 0.08, "weather": 0.15, "c_streak": Color(0.30, 0.20, 0.18)},
	# пальма: кольца рубцов от опавших листьев (поперечные надломы), волокнистая серо-бурая поверхность
	"palm": {"base": "juniper_grown", "name": "Пальма (кольца рубцов, волокна)", "size_x": 0.4, "size_y": 0.6,
		"f_slant": 0.0, "f_strain": 0.02, "cross": 1.0, "cross_sp": 0.07, "cross_len": 0.5, "cross_h": 0.006, "cross_depth": 1.0,
		"cross_w": 2.5, "cross_tilt": 0.0, "ribbons": 0.15, "fissure_depth": 0.006, "c_top": Color(0.48, 0.44, 0.38),
		"c_fissure": Color(0.20, 0.17, 0.14), "c_streak": Color(0.40, 0.35, 0.29), "weather": 0.5},
	# бамбук: гладкий восковой стебель, тонкие продольные волокна, без трещин (узлы — геометрией)
	"bamboo": {"base": "birch", "name": "Бамбук (гладкий стебель)", "size_x": 0.12, "size_y": 0.3, "depth": 0.01,
		"lenticels": 0.0, "patches": 0.0, "fissure_depth": 0.0003, "fissure_w": 0.0006, "plate": 0.004, "aspect": 12.0,
		"plate_hvar": 0.0001, "dome": 0.0002, "plate_noise": 0.0001, "undercut": 0.0, "lip": 0.0, "shoulder": 0.0,
		"bark_t": 0.004, "c_top": Color(0.46, 0.55, 0.24), "c_fissure": Color(0.41, 0.50, 0.21), "c_inner": Color(0.70, 0.72, 0.45),
		"c_wood": Color(0.80, 0.76, 0.55), "color_var": 0.06, "weather": 0.0},
	"bamboo_old": {"base": "bamboo", "name": "Бамбук старый (жёлто-бурый)", "c_top": Color(0.62, 0.55, 0.32),
		"c_fissure": Color(0.55, 0.48, 0.27), "color_var": 0.12, "weather": 0.3},
	# дуб: широкие продольные гребни с грубой поверхностью, глубокие V-образные борозды, поперечные надломы
	"oak": {"name": "Дуб", "size_x": 0.36, "size_y": 0.72, "depth": 0.06, "plate": 0.012, "aspect": 4.5,
		"ridge": 2.8, "sec_depth": 0.45, "sec_w": 1.6, "fragment": 0.4, "jitter": 0.95, "warp": 0.6,
		"plate_hvar": 0.004, "dome": 0.006, "plate_noise": 0.0025, "flake": 0.0, "block_h": 0.003, "tilt": 0.06,
		"fissure_depth": 0.03, "fissure_w": 0.007, "v_shape": 0.85, "undercut": 0.0, "lip": 0.004,
		"shoulder": 0.003, "branch": 0.92, "bark_t": 0.038, "inner_t": 0.004, "strands": 0.0004,
		"c_top": Color(0.50, 0.45, 0.39), "c_fissure": Color(0.16, 0.13, 0.10), "c_inner": Color(0.60, 0.36, 0.22),
		"c_wood": Color(0.76, 0.64, 0.46), "color_var": 0.12, "weather": 0.4, "streaks": 0.15},
}

static var _cache := {}


static func available() -> bool:
	return TerraNative.core() != null and TerraNative.core().has_method("volume_bake")


const USER_PRESETS := "res://presets/bark/volume_presets.json"


## Пресет: свой (сохранён во вкладке «Кора», res://presets/bark/volume_presets.json) или встроенный.
static func preset(id: String) -> Dictionary:
	var u := user_presets()
	if u.has(id):
		return (u[id] as Dictionary).duplicate()
	var e: Dictionary = PRESETS.get(id, PRESETS["oak"])
	if e.has("base"):
		var r := preset(str(e["base"]))
		r.merge(e, true)
		r.erase("base")
		return r
	return e.duplicate()


## Все пресеты: id → имя (встроенные и свои).
static func preset_list() -> Array:
	var out := []
	for k in PRESETS:
		out.append([k, str(PRESETS[k].get("name", k))])
	var u := user_presets()
	for k in u:
		if not PRESETS.has(k):
			out.append([k, str(u[k].get("name", k)) + " (свой)"])
		else:
			out[PRESETS.keys().find(k)][1] = str(u[k].get("name", k)) + " (изменён)"
	return out


static func user_presets() -> Dictionary:
	if not FileAccess.file_exists(USER_PRESETS):
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(USER_PRESETS))
	if not (d is Dictionary):
		return {}
	var out := {}
	for k in d:
		var e: Dictionary = d[k]
		var r := {}
		for kk in e:
			var v = e[kk]
			r[kk] = Color(v) if (v is String and str(kk).begins_with("c_")) else v
		out[k] = r
	return out


static func save_user_preset(id: String, params: Dictionary) -> Error:
	var all := {}
	if FileAccess.file_exists(USER_PRESETS):
		var d = JSON.parse_string(FileAccess.get_file_as_string(USER_PRESETS))
		if d is Dictionary:
			all = d
	var js := {}
	for k in params:
		var v = params[k]
		js[k] = "#" + (v as Color).to_html(false) if v is Color else v
	all[id] = js
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(USER_PRESETS.get_base_dir()))
	var f := FileAccess.open(USER_PRESETS, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(all, "\t"))
	f.close()
	return OK


## Сырой бейк (словарь terracore) — без текстур, можно в потоке.
static func bake_raw(params: Dictionary) -> Dictionary:
	if not available():
		return {}
	return TerraNative.core().call("volume_bake", params)


## Бейк → текстуры (главный поток): height / h_inner / h_wood (RF), normal (RGB8), albedo (RGB8 sRGB),
## orm (R — AO, G — шероховатость, B — полость), horizon0 / horizon1 (RGBA8: направления 0–3 и 4–7), layer (R8).
static func bake(params: Dictionary, use_cache := true) -> Dictionary:
	var key := var_to_str(params).md5_text()
	if use_cache and _cache.has(key):
		return _cache[key]
	var r := bake_raw(params)
	if r.is_empty():
		return {}
	var out := {"info": {"w": r["w"], "h": r["h"], "d": r["d"], "texel": r["texel"], "ms_volume": r["ms_volume"],
		"ms_bake": r["ms_bake"], "size": Vector2(float(params.get("size_x", 0.3)), float(params.get("size_y", 0.6))),
		"depth": float(params.get("depth", 0.045))}, "textures": {}, "images": {}}
	var w: int = r["w"]
	var h: int = r["h"]
	var hh: PackedFloat32Array = r["height"]
	var hmin := 1e9
	var hmax := -1e9
	for v in hh:
		hmin = minf(hmin, v)
		hmax = maxf(hmax, v)
	out["info"]["hmin"] = hmin
	out["info"]["hmax"] = hmax
	out["info"]["c_wood"] = params.get("c_wood", Color(0.78, 0.66, 0.48))
	out["info"]["c_inner"] = params.get("c_inner", Color(0.62, 0.32, 0.18))
	var imgs := {}
	for k in ["height", "h_inner", "h_wood"]:
		imgs[k] = Image.create_from_data(w, h, false, Image.FORMAT_RF, (r[k] as PackedFloat32Array).to_byte_array())
	imgs["normal"] = Image.create_from_data(w, h, false, Image.FORMAT_RGB8, r["normal"])
	imgs["albedo"] = Image.create_from_data(w, h, false, Image.FORMAT_RGB8, r["albedo"])
	imgs["layer"] = Image.create_from_data(w, h, false, Image.FORMAT_R8, r["layer"])
	var ao: PackedByteArray = r["ao"]
	var rg: PackedByteArray = r["rough"]
	var cv: PackedByteArray = r["cavity"]
	var hz: PackedByteArray = r["horizon"]
	var orm := PackedByteArray()
	orm.resize(w * h * 3)
	var h0 := PackedByteArray()
	var h1 := PackedByteArray()
	h0.resize(w * h * 4)
	h1.resize(w * h * 4)
	for i in w * h:
		orm[i * 3] = ao[i]
		orm[i * 3 + 1] = rg[i]
		orm[i * 3 + 2] = cv[i]
		for c in 4:
			h0[i * 4 + c] = hz[i * 8 + c]
			h1[i * 4 + c] = hz[i * 8 + 4 + c]
	imgs["orm"] = Image.create_from_data(w, h, false, Image.FORMAT_RGB8, orm)
	imgs["horizon0"] = Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, h0)
	imgs["horizon1"] = Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, h1)
	for k in imgs:
		var im: Image = imgs[k]
		if k in ["normal", "albedo", "orm"]:
			im.generate_mipmaps()
		out["textures"][k] = ImageTexture.create_from_image(im)
	out["images"] = imgs
	_cache[key] = out
	return out


## Материал POM на плоскость / ствол (shaders/terra_pom_preview.gdshader) из бейка.
static func material(maps: Dictionary, shader: Shader = null) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader if shader != null else load("res://addons/terra/shaders/terra_pom_preview.gdshader")
	var tx: Dictionary = maps["textures"]
	for k in tx:
		m.set_shader_parameter("v_" + k, tx[k])
	var info: Dictionary = maps["info"]
	m.set_shader_parameter("v_tile", info["size"])
	m.set_shader_parameter("v_depth", info["depth"])
	m.set_shader_parameter("v_hmax", info["hmax"])
	m.set_shader_parameter("v_hmin", info["hmin"])
	m.set_shader_parameter("v_c_wood", info["c_wood"])
	m.set_shader_parameter("v_c_inner", info["c_inner"])
	return m
