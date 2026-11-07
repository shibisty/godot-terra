// Океан по FFT, непрозрачный вариант: с мостика (смотрим сквозь стёкла - им нужен кадр с морем)
// и для отражений SSR. Тело - ocean_fft.gdshaderinc.
shader_type spatial;
#include "res://addons/terra_water/shaders/engine_features.gdshaderinc"
render_mode cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;
#include "res://addons/terra_water/shaders/ocean_fft.gdshaderinc"
