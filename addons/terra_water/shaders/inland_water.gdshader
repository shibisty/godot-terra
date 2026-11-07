// WT3-WT5: водоёмы (озеро, река, лужи - TerraLake / TerraRiver / TerraPuddles): тот же шейдер моря с толщей
// (ocean_fft.gdshaderinc, WATER_CLEAR) в режиме WATER_INLAND - меш водоёма вместо сетки до горизонта, свой уровень,
// веса каскадов FFT по разгону и глубине (inland_casc), перенос ряби и пены течением (река), рябь дождя (лужи),
// мягкий урез по толщине воды (ALPHA). Без FFT (нет GPU-источника) - бегущие карты нормалей.
shader_type spatial;
#include "res://addons/terra_water/shaders/engine_features.gdshaderinc"
render_mode cull_disabled, depth_draw_always, diffuse_burley, specular_schlick_ggx;
#define WATER_CLEAR
#define WATER_INLAND
#include "res://addons/terra_water/shaders/ocean_fft.gdshaderinc"
