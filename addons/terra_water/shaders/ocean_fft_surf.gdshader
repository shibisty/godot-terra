// SB3m: густая полоса прибоя (runtime/surf_strip.gd) - тот же шейдер моря (ocean_fft.gdshaderinc), вершины - вдоль
// линии прибоя (strip_place), непрозрачный вариант (как ocean_fft.gdshader).
shader_type spatial;
#include "res://addons/terra_water/shaders/engine_features.gdshaderinc"
render_mode cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;
#define WATER_SURF_STRIP
#include "res://addons/terra_water/shaders/ocean_fft.gdshaderinc"
