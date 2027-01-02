@tool
class_name TerraFloraMaterials
extends RefCounted
## Материалы дерева, куста и травы: кора и листва — потребители проектов из редактора материалов (TerraFloraMap), цветы и плоды —
## признаки породы. Порода задаёт проект, размер плитки и оттенки; когда карты запеклись или проект изменился, материал
## обновляется сам.

const BARK := preload("res://addons/terra_flora/shaders/flora_bark.gdshader")
const LEAF := preload("res://addons/terra_flora/shaders/flora_leaf.gdshader")
const FLOWER := preload("res://addons/terra_flora/shaders/flora_flower.gdshader")
const FRUIT := preload("res://addons/terra_flora/shaders/flora_fruit.gdshader")

## Разброс цвета листвы — признаки foliage по умолчанию.
const LEAF_LOOK := {"hue_var": 0.03, "val_var": 0.15, "branch_var": 0.5, "sun_shade": 0.5, "under_light": 0.25, "translucency": 0.45}


## [кора, листва, цветы или null, плоды или null]. st — итоги генератора (stats) и ключи: age, vitality, death (номер),
## moss (множитель), lod, leaf_k, flower_k, bark, leaf (проекты вместо породных, пусто — породные).
static func make(sp: Dictionary, st: Dictionary) -> Array:
	var bk: Dictionary = sp.get("bark", {})
	var fo: Dictionary = sp.get("foliage", {})
	var se: Dictionary = sp.get("season", {})
	var wd: Dictionary = sp.get("wind", {})
	var death := int(st.get("death", 0))
	var kill := 1.0 - smoothstep(0.0, 0.7, float(st.get("vitality", 1.0)))
	var burnt := kill if death == 1 else 0.0
	var evergreen := bool(se.get("evergreen", true)) or str(fo.get("type", "leaf")) == "none"

	var is_herb := TerraFloraLab.is_herb(sp)
	var bm := ShaderMaterial.new()
	bm.shader = BARK
	bm.set_shader_parameter("prop_tile", _tile(bk.get("tile", 0.5)))
	bm.set_shader_parameter("trunk_r", float(st.get("trunk_radius", 0.3)))
	bm.set_shader_parameter("tree_age", float(st.get("age", 0.7)))
	bm.set_shader_parameter("old_k", float(bk.get("old", 1.0)))
	bm.set_shader_parameter("dead", kill if death != 1 else kill * 0.5)
	bm.set_shader_parameter("burnt", burnt)
	bm.set_shader_parameter("burnt_h", 0.2 + 0.6 * kill)
	bm.set_shader_parameter("moss", clampf(float(bk.get("moss", 0.15)) * float(st.get("moss", 1.0)) + (0.35 * kill if death == 2 else 0.0) - 0.3 * burnt, 0.0, 2.0))
	bm.set_shader_parameter("young_r", TerraFloraLab._v2(bk.get("young_radius"), Vector2(0.012, 0.05)))
	bm.set_shader_parameter("tint_top", TerraFloraLab._c(bk.get("tint_top", "#ffffff")))
	bm.set_shader_parameter("top_from", float(bk.get("top_from", 0.5)))
	bm.set_shader_parameter("top_blend", float(bk.get("top_blend", 0.25)))
	bm.set_shader_parameter("young_color", TerraFloraLab._c(bk.get("young_color", "#6b5444")))
	bm.set_shader_parameter("moss_color", TerraFloraLab._c(bk.get("moss_color", "#566f2c")))
	bm.set_shader_parameter("wood_color", TerraFloraLab._c(bk.get("wood_color", "#8c7354")))
	_follow(bm, _project(st.get("bark"), bk.get("material"), "Furrowed bark" if not is_herb else "Grass blade"), {
		"": bk.get("color", ""), &"young": bk.get("young_color", ""),
		&"old": bk.get("color_old", "#" + TerraFloraLab._c(bk.get("color", "#6e5b4d")).darkened(0.2).to_html(false)), &"dead": bk.get("color_dead", "#837b70" if not is_herb else fo.get("color_dry", "#a89058"))})

	var lm := ShaderMaterial.new()
	lm.shader = LEAF
	var leaf_k := float(st.get("leaf_k", 1.0))
	var atlas := TerraFloraLab.leaf_atlas(sp, TerraFloraLab.LEAF_CELL, leaf_k)
	lm.set_shader_parameter("leaf_tex", atlas)
	if atlas != null and atlas.has_meta(&"normal"):
		lm.set_shader_parameter("leaf_nrm", atlas.get_meta(&"normal"))
	lm.set_shader_parameter("leaf_bump", float(fo.get("leaf_bump", 0.7)))
	for q: String in LEAF_LOOK:
		lm.set_shader_parameter(q, float(fo.get(q, LEAF_LOOK[q])))
	var needle := str(fo.get("type", "leaf")) == "needle"
	if needle:
		lm.set_shader_parameter("hue_var", float(fo.get("hue_var", 0.015)))
	lm.set_shader_parameter("prop_tile", _tile(fo.get("tile", 0.3)))
	var hb: Dictionary = sp.get("herb", {})
	lm.set_shader_parameter("leaf_card", Vector2(float(hb.get("width", 0.02)), float(hb.get("len", 0.2))) if is_herb and int(hb.get("blades", 0)) > 0 else Vector2.ONE * float(st.get("card", 0.2)))
	lm.set_shader_parameter("burnt", burnt)
	lm.set_shader_parameter("herb_dry", 1.0 if str(fo.get("type", "leaf")) == "blade" or float(st.get("vitality", 1.0)) < 0.9 else 0.0)
	var live: Variant = fo.get("color", "#5f8031")
	if int(st.get("mutation", 0)) == 7:
		# мутация цвета: пурпурная или золотистая листва (по зерну)
		live = "#73294f" if int(st.get("seed", 0)) % 2 == 0 else "#b8ad38"
	var dry: Variant = fo.get("color_dry", "#c49a2f")
	var gold: Variant = se.get("color_autumn", "#c78c2a")
	var spring: Variant = se.get("color_spring", "#8cb33f")
	lm.set_shader_parameter("color_live", TerraFloraLab._c(live))
	lm.set_shader_parameter("color_dry", TerraFloraLab._c(dry))
	lm.set_shader_parameter("color_autumn", TerraFloraLab._c(gold))
	lm.set_shader_parameter("color_spring", TerraFloraLab._c(spring))
	if not evergreen and float(st.get("ghost_area", 0.0)) > 0.0:
		# зимой часть карточек — голые веточки (вместо тонких побегов, которых в сетке нет)
		var tw := TerraFloraLab.leaf_atlas(sp, TerraFloraLab.LEAF_CELL, leaf_k, true)
		lm.set_shader_parameter("winter_twigs", tw != null)
		lm.set_shader_parameter("twig_tex", tw)
		lm.set_shader_parameter("twig_cover", tw.get_meta(&"cover"))
		lm.set_shader_parameter("twig_keep", TerraFloraLab.twig_keep(tw, int(st.get("lod", 0)), float(st.get("ghost_area", 0.0)), float(st.get("card_area", 0.0))))
		lm.set_shader_parameter("twig_color", TerraFloraLab._c(bk.get("young_color", "#6b5444")).darkened(0.2))
	_follow(lm, _project(st.get("leaf"), fo.get("material"), "Leaf"), {"": live, &"young": spring, &"dead": dry, &"autumn": gold})

	var out: Array = [bm, lm, null, null]
	var fl: Dictionary = sp.get("flowers", {})
	if TerraFloraLab.FLOWER_TYPES.find(str(fl.get("type", "none"))) > 0:
		var fm := ShaderMaterial.new()
		fm.shader = FLOWER
		fm.set_shader_parameter("flower_tex", TerraFloraLab.flower_atlas(sp, 128, float(st.get("flower_k", 1.0))))
		fm.set_shader_parameter("bloom", TerraFloraLab._v4(fl.get("window"), Vector4(0.3, 0.34, 0.37, 0.4)))
		fm.set_shader_parameter("spread", float(fl.get("spread", 0.02)))
		fm.set_shader_parameter("color_faded", TerraFloraLab._c(fl.get("color_faded", "#8c7350")))
		out[2] = fm
	var fr: Dictionary = sp.get("fruits", {})
	var frt := TerraFloraLab.fruit_type(fr)
	if frt > 0:
		var rm := ShaderMaterial.new()
		rm.shader = FRUIT
		rm.set_shader_parameter("fruit_type", frt)
		rm.set_shader_parameter("fruit", TerraFloraLab._v4(fr.get("window"), Vector4(-1, 0, 0, 0)))
		rm.set_shader_parameter("spread", float(fr.get("spread", 0.03)))
		rm.set_shader_parameter("color_unripe", TerraFloraLab._c(fr.get("color_unripe", "#7f9e3a")))
		rm.set_shader_parameter("color_ripe", TerraFloraLab._c(fr.get("color_ripe", "#b8352a")))
		rm.set_shader_parameter("color_cup", TerraFloraLab._c(fr.get("color_cup", "#c79a3a")))
		rm.set_shader_parameter("blush", float(fr.get("blush", 0.6)))
		rm.set_shader_parameter("fruit_drop_y", float(fr.get("hang", 0.03)) + float(fr.get("size", 0.07)) * float(fr.get("aspect", 1.0)))
		out[3] = rm
	for m: ShaderMaterial in out:
		if m == null:
			continue
		m.set_shader_parameter("plant_height", float(st.get("height", 10.0)))
		m.set_shader_parameter("wind_trunk", float(wd.get("trunk", 0.4)))
		m.set_shader_parameter("wind_branch", float(wd.get("branch", 0.6)))
		m.set_shader_parameter("wind_leaf", float(wd.get("leaf", 0.6)))
		m.set_shader_parameter("wind_resp", float(st.get("wind_resp", 1.0)))
		m.set_shader_parameter("evergreen", evergreen)
		m.set_shader_parameter("leaf_out", TerraFloraLab._v2(se.get("leaf_out"), Vector2(0.28, 0.36)))
		m.set_shader_parameter("leaf_fall", TerraFloraLab._v2(se.get("leaf_fall"), Vector2(0.8, 0.9)))
		m.set_shader_parameter("autumn", TerraFloraLab._v2(se.get("autumn"), Vector2(0.74, 0.82)))
		m.set_shader_parameter("herb", is_herb)
		m.set_shader_parameter("herb_far", is_herb and int(st.get("lod", 0)) == 2)
		m.set_shader_parameter("winter_keep", float(se.get("winter", 0.0)))
		m.set_shader_parameter("plant_lod", -1 if is_herb else int(st.get("lod", 0)))
		TerraFloraHub.shared().bind(m)
	return out


## Материал m следует за проектом id: карты и оттенки (роль → цвет породы, "" — основной) — сейчас и после каждой
## перепечки.
static func _follow(m: ShaderMaterial, id: String, colors: Dictionary) -> void:
	m.set_meta(&"flora_project", id)
	TerraFloraHub.shared().map(id).follow(m, colors)


static func _v3(c: Color) -> Vector3:
	return Vector3(c.r, c.g, c.b)


static func _tile(v: Variant) -> Vector2:
	if v is Array and v.size() >= 2:
		return Vector2(maxf(0.02, float(v[0])), maxf(0.02, float(v[1])))
	return Vector2.ONE * maxf(0.02, float(v))


## Проект: выбранный в узле, иначе породный.
static func _project(own: Variant, of_species: Variant, def: String) -> String:
	if own != null and str(own) != "":
		return str(own)
	return str(of_species) if of_species != null and str(of_species) != "" else def
