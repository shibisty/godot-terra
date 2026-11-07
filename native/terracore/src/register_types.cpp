// Регистрация классов terracore (GDExtension).
#include "terra_core.h"
#include "terra_erosion_gd.h"
#include "terra_uplift_gd.h"
#include "terra_dunes_gd.h"
#include "terra_glacier_gd.h"

#include <gdextension_interface.h>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>

using namespace godot;

static void initialize_terracore(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	GDREGISTER_CLASS(TerraCore);
	GDREGISTER_CLASS(TerraErosion);
	GDREGISTER_CLASS(TerraUplift);
	GDREGISTER_CLASS(TerraDunes);
	GDREGISTER_CLASS(TerraGlacier);
}

static void uninitialize_terracore(ModuleInitializationLevel p_level) {
}

extern "C" {
GDExtensionBool GDE_EXPORT terracore_library_init(GDExtensionInterfaceGetProcAddress p_get_proc_address,
		const GDExtensionClassLibraryPtr p_library, GDExtensionInitialization *r_initialization) {
	GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);
	init_obj.register_initializer(initialize_terracore);
	init_obj.register_terminator(uninitialize_terracore);
	init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}
}
