// Сетка земли и значки эмиттеров (оси, ящики, сферы). Порт LINE_VS / LINE_FS веб-редактора частиц.
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, fog_disabled;

void fragment() {
	ALBEDO = COLOR.rgb * COLOR.a;
	ALPHA = COLOR.a;
}
