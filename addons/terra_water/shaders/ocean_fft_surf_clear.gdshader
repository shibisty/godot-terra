// SB3m: густая полоса прибоя - вариант с толщей воды (как ocean_fft_clear.gdshader).
shader_type spatial;
#include "res://addons/terra_water/shaders/engine_features.gdshaderinc"
#ifdef MARINER_OPAQUE_LATE
render_mode cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx, opaque_late;
#else
#ifdef MARINER_ENGINE
render_mode cull_disabled, depth_draw_always, diffuse_burley, specular_schlick_ggx, motion_vectors_transparent;
#else
render_mode cull_disabled, depth_draw_always, diffuse_burley, specular_schlick_ggx;
#endif
#endif
#define WATER_CLEAR
#define WATER_SURF_STRIP
#include "res://addons/terra_water/shaders/ocean_fft.gdshaderinc"
