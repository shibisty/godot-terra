// Океан по FFT с толщей воды (E1): корпус и предметы видны под поверхностью, глубже - синяя толща.
// Читает кадр и глубину за водой. Стоковый Godot / сборка без E4: рисуется в прозрачном проходе (без SSR, без
// записи нормалей; глубину пишет depth_draw_always) и включается, когда игрок не за стёклами мостика (стёкла читают
// снимок кадра перед прозрачными - в нём не было бы моря).
// Своя сборка с E4 (render_mode opaque_late): поздний непрозрачный проход - после всей непрозрачной геометрии,
// экран/глубина - сцена без воды; вода пишет глубину, нормали-шероховатость (GTAO у ватерлинии) и векторы движения,
// есть в снимке кадра для стёкол - один вариант воды везде (ocean_surface.gd).
shader_type spatial;
#include "res://addons/terra_water/shaders/engine_features.gdshaderinc"
#ifdef MARINER_OPAQUE_LATE
render_mode cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx, opaque_late;
#else
#ifdef MARINER_ENGINE
// своя сборка (E1): прозрачная вода пишет векторы движения - TAA/FSR2/DLSS не смазывают волны
render_mode cull_disabled, depth_draw_always, diffuse_burley, specular_schlick_ggx, motion_vectors_transparent;
#else
render_mode cull_disabled, depth_draw_always, diffuse_burley, specular_schlick_ggx;
#endif
#endif
#define WATER_CLEAR
#include "res://addons/terra_water/shaders/ocean_fft.gdshaderinc"
