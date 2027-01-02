#include <gdextension_interface.h>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>

#include "bp_sph_native.h"
#include "bp_particle_native.h"
#include "bp_sound_native.h"
#include "terra/terra_core.h"
#include "terra/terra_dunes_gd.h"
#include "terra/terra_erosion_gd.h"
#include "terra/terra_flora_gd.h"
#include "terra/terra_glacier_gd.h"
#include "terra/terra_uplift_gd.h"

using namespace godot;

static void initialize(ModuleInitializationLevel level) {
	if (level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	GDREGISTER_CLASS(BpSphNative);
	GDREGISTER_CLASS(BpParticleNative);
	GDREGISTER_CLASS(BpSoundNative);
	GDREGISTER_CLASS(BpSoundPlayback);
	GDREGISTER_CLASS(BpSoundStream);
	GDREGISTER_CLASS(TerraCore);
	GDREGISTER_CLASS(TerraErosion);
	GDREGISTER_CLASS(TerraUplift);
	GDREGISTER_CLASS(TerraDunes);
	GDREGISTER_CLASS(TerraGlacier);
	GDREGISTER_CLASS(TerraFlora);
}

static void uninitialize(ModuleInitializationLevel level) {
}

extern "C" {
GDExtensionBool GDE_EXPORT terra_particles_init(GDExtensionInterfaceGetProcAddress get_proc_address, const GDExtensionClassLibraryPtr library, GDExtensionInitialization *init) {
	GDExtensionBinding::InitObject init_obj(get_proc_address, library, init);
	init_obj.register_initializer(initialize);
	init_obj.register_terminator(uninitialize);
	init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}
}
