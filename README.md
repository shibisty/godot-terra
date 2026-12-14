# Terra — Terrain Studio for Godot

## Status: experimental

Terra is a family of Godot 4.7 editor and runtime plugins for large outdoor worlds: a streamed multi-level terrain
up to the horizon, rule-based surfaces and biomes, a material lab, a plant lab with procedural trees and forests,
sky with volumetric clouds, an FFT ocean with surf, rivers and lakes, and a weather model that drives all of them.

It targets the Forward+ renderer of stock Godot 4.7.2. A custom engine build (Mariner) unlocks optional extras
(ray-traced shadows, engine GTAO with thickness, color grading, FSR 3.1, …); without it every feature falls back to
stock behavior — see [Optional engine features](#optional-engine-features).

Documentation: **English** (this file) · [Русский](docs/README.ru.md) · [Українська](docs/README.ua.md)

### Related projects

* [Game Model Viewer](https://chromewebstore.google.com/detail/game-model-viewer/fekpkhcdiimdfjhiamaadhpmfiikknof?authuser=0&hl=en)
  — browser extension for viewing game resources (models, textures).
* [shibisty/godot](https://github.com/shibisty/godot) — fork of the Godot engine.
* **Particle editor** – [shibisty/particles-editor](https://github.com/shibisty/particles-editor)
* **Material editor** – [shibisty/material-editor](https://github.com/shibisty/material-editor)
* **Shader editor** – [shibisty/shader-editor](https://github.com/shibisty/shader-editor)
* **Sound generator** – [shibisty/sound-generator](https://github.com/shibisty/sound-generator)

[![Patreon](https://c5.patreon.com/external/logo/become_a_patron_button.png)](https://www.patreon.com/cw/shibisty)

## Project status

Active development (v0.1.0, all addons). Implemented and in use: streamed terrain with brushes, erosion, zones and
surfaces; material, plant and rock labs; procedural forests with a full LOD chain (mesh → branch cards → impostors →
voxels) and smooth LOD blending; sky, ocean, rivers, lakes and puddles; weather with rain; physically based
outdoor sound. Recent work (November–December 2026):

* **Vegetation LOD**: impostors (IM1) and branch cards (IM2) for far trees, smooth dithered LOD transitions,
  consistent trunk shape across LODs, grass cards (`TerraGrassCards`) and a near-camera herb carpet with clover.
* **Editor performance**: async erosion and river brushes, voxel chunks built on worker threads (terracore block
  meshing), a light "simple view" for the editor viewport, no idle redraw of static scenes (`TerraTime`).
* **New tools**: river along the mouse path, custom brushes from images, rock lab, tree breaking, DDS image plugin.
* **Sound** (`terra_sound`): weather soundscape, terrain/forest sound propagation, echoes, reverb, synthesized
  thunder.

| Addon | What it is |
|---|---|
| `addons/terra` | **Terrain Studio**: world data, LOD pyramid, streaming, CDLOD rendering, brushes, areas, fields, zones and layers, surfaces, roads, plant lab, forests (`TerraForest`), flora rules, canopy light |
| `addons/terra_map` | Main screen **Terra**: whole-map view (**Map**) and the **Materials** lab |
| `addons/terra_sky` | **Sky** (`TerraSky`): sun and moon by date, place and time, stars, volumetric clouds in layers by the 10 WMO genera, cloud shadows, Hi-Z pyramid |
| `addons/terra_water` | **Water** (`TerraOcean`, `TerraRiver`, `TerraLake`, puddles): FFT waves, foam, shallow water over Terra relief, surf zone and breaking waves, spray, underwater view |
| `addons/terra_weather` | **Weather** (`TerraWeather`): pressure, temperature, humidity, wind, precipitation, visibility and cloud genera over time; fronts, storms, fog; ground water; rain particles and drips (`TerraRain`, `TerraRainEdge`); local fog and forest haze, forest god rays, environment color grading |
| `addons/terra_sound` | **Sound** (`TerraSoundscape`, `TerraSoundBank`): weather soundscape; sound over terrain and through forest, slope echoes, environment reverb, hearing threshold shift, synthesized thunder |

## Requirements

* Godot **4.7.2** (Forward+). Vulkan is recommended (some optional features are Vulkan-only).
* `terracore` and `shipcore` GDExtensions are shipped prebuilt in `addons/terra/bin` and `addons/terra_water/bin`
  (Windows x86_64, Linux x86_64). Without `terracore` everything still works in GDScript, only slower
  (see [Building terracore](#building-terracore)).
* Global shader uniforms used by the shaders are declared in `project.godot` (`[shader_globals]`) — keep them when
  copying the addons into another project.

## Quick start

1. Open the project in Godot 4.7.2 and enable the plugins (Project Settings → Plugins): Terra, Terra map,
   Terra sky, Terra water, Terra weather, Terra sound.
2. Run `scenes/demo_streaming.tscn`: a synthetic world (12 levels: level-0 tile 256 m, top level 524 km) streamed
   around the camera.
   * RMB — look, WASD, Q/E — down/up, Shift — ×4, wheel — speed; **1–5** — walk / car / helicopter / plane / jet
     (1.5 … 3000 m/s); **F** — autopilot along the heading (hundreds of km); **G** — hold height above ground;
     **V** — relief / tile debug view; **L** — LOD level colors; **T** / **Y** — drop a ball / a box "car" (collision).
   * The top line shows world coordinates (float64), local coordinates, origin shifts, tiles per level, memory and
     streamer time (p99 / max).
   * Arguments after `--`: `--world=<folder>` (your world, e.g. with DEM), `--start=x,z` (km), `--alt=m`,
     `--look=pitch,heading`, `--shot=file.png` (capture a frame after loading and quit), `--island=<seed>`,
     `--overlay=<field>`, `--curv=<× Earth>`.
3. In your own scene: add a **TerraTerrain** node, set `world_path` (a folder; a synthetic world is created if it is
   missing) and select it — the **Terra** dock and the 3D viewport toolbar appear.

## Worlds

* **A world is a folder**: `world.json` (spacing, levels, generator, georeference) + `L0/`, `L1/` … with `.tpk` tile
  pages. Only edited data is written to disk (brushes, paint, erosion, imports); everything else comes from the
  generator on the fly.
* Default location is inside the project, `res://worlds/<name>`; `user://worlds/<name>` or any folder also works.
  `worlds/synthetic` is the default world used by `TerraTerrain` and the dock.
* **Terra dock → World**: list of worlds from `res://worlds` and `user://worlds`, *Open in terrain*, *Show in file
  manager*; generator form (synthetic / island T1, seed, island parameters, spacing and levels) → *Create new world*
  or *Regenerate current* (edits on disk stay on top; with *reset edits* tiles are removed).
* Save with Ctrl+S (scene) or *Save world*.

### Data layout (TS1)

```
addons/terra/
  core/     TerraWorld (tile pyramid, cache, height at a point, build_pyramid), TerraTile (257² heights + control map
            + tone), TerraPageStore (16×16 tiles per file), TerraCodec / TerraNative (1 mm quantization, prediction,
            byte planes + zstd; C++ or GDScript), TerraGenerator, TerraIO (Image, raw R16/R32, EXR, DEM)
  runtime/  TerraStreamer (rings of tiles per level, worker threads, main-thread budget), TerraOrigin (floating
            origin), TerraRenderer (TerraCDLOD + TerraGpuHeights + MultiMesh), TerraCollider (HeightMapShape3D)
  shaders/  terra_height.gdshaderinc (height sampling across levels), terra_terrain.gdshader (mesh, morphing, material)
  debug/    TerraDebugView, TerraFlyCamera, TerraHUD
  bin/      terracore (GDExtension)
native/terracore/        C++: codec, pyramid, generator (FastNoiseLite), plant voxelizer, volume bake
tools/terrain/dem_to_raw.py   DEM (GeoTIFF, HGT, anything GDAL reads) → .r32 + .json for TerraIO.import_dem
```

* **Sparse world**: a tile may exist on any level; height comes from the most detailed level with data (30 m DEM on
  level 5, a detailed patch on level 0). No tile on disk — the world generator.
* **Coordinates**: meters, float64 in GDScript; scene coordinates are float32 around `TerraOrigin`, the origin
  shifts every 4 km (a multiple of 1024 m — exact). World nodes are in the `terra_origin_shift` group.
* **Tile key**: int64 — level 5 bits, x and z 29 bits each, signed.
* **On disk**: `world.json` + `L<level>/p_<px>_<pz>.tpk` (header, 256-entry index, blobs; rewrites append, `compact`
  cleans up). Heights are quantized to 1 mm (~7× compression on smooth relief); control map and tone — zstd.

## Editor tools

The **Terra** dock has tabs (each with its own scroll): **World**, **Brushes**, **Areas**, **Zones** (landscape,
surfaces, zones and layers), **Erosion**, **Fields**. Above the tabs — which terrain is being edited; below — the
inspector under the cursor. Above the 3D viewport (when the scene has a TerraTerrain) there is a **Terra** toolbar:
Cursor, Relief, Channels, Scree, Zone, Select zone, Road and brush radius — synchronized with the tabs.

### Relief brushes (TS3)

* Types: raise / smooth / flatten / noise / stamp / set height; radius, strength, hardness, target height, noise
  frequency, stamp from an image.
* **LMB** — stroke; **Ctrl** — inverse; **Shift** — smooth; **Ctrl+wheel** — radius, **Shift+wheel** — strength;
  **Alt+LMB** — pick height for Flatten / Set height. A stroke is one **Ctrl+Z / Ctrl+Y** step (bitwise, together with
  coarse levels).
* **Presets** (`addons/terra/presets/brushes.json`): hill, peak, cone, dome, ridge, basin, plateau, soft flatten,
  smooth, noise, terraces, crater, mesa, erosion channels / deep channels / gully network / scree. *Save brush*
  writes `res://presets/my_brushes.json`.
* **Falloff**: smooth, linear, sphere, flat, needle (with sharpness), gaussian. **Terraces** with step and short
  riser. **Erosion brushes**: channels along the flow (incision by catchment and slope, deposits on flats) and
  scree (slumping steeper than the angle of repose).
* **Direction** (extrude / dent, Ctrl inverts) for raise, noise, stamp and spectral brushes.
* **Own brush from an image**: height map or bump, normalized to −1…1 (up to 512 px); the image is copied to
  `res://presets/brush_images` when the preset is saved (`res://presets/my_brushes.json`). Images load through the
  plugin registry, so DDS works too (see [Plugins](#plugins)).
* **River along the mouse path**: the channel follows the whole stroke (source at the higher end, bed never rises
  downstream, smooth cross-section to the banks), computed on a worker thread from per-tile snapshots (terracore
  `river_path`). The flow-based river brush (with undercuts) stays in the list.
* Erosion dabs are queued and computed one at a time on `WorkerThreadPool`; the queue is capped so the terrain does
  not lag behind the cursor.

### Areas: pen, rules by mask, relief operations

* *New area (pen)*: click — point, drag — Bézier handles, click the first point or Enter — close, Backspace — remove
  last, Esc — finish. The area is a **TerraArea** child node (saved with the scene); points and handles are edited
  directly on the relief, Alt — break handle symmetry; W / E / R — move / rotate / scale the whole area.
* **Rules**: *Zone* (pull a zone inside; *exclusive* suppresses others), *Wetness* / *Rockiness* (−1…+1), soft edge.
  Recomputed only for touched tiles.
* **Relief inside**: raise / lower, flatten, smooth, noise, erosion inside the mask.
* **Piece**: *Capture* → move / rotate / scale the area (Y scale — heights) → *Move here* (smooth patch at the old
  place) or *Paste copy* (replace / add / only above / only below). *Split* by a line or into N Voronoi cells.

### Feature fields (TS5)

Slope, aspect, curvatures, flow accumulation, TWI, depressions, distance to water, insolation, temperature,
sediment. *Fields* tab: field to color by, level, range, latitude / water level / temperature; values of all fields
under the cursor. Computed in the background in 3×3-tile blocks and reset by brush edits.
Reference check: `godot --headless --path . -s test/export_fields.gd -- /tmp/fr` and
`python3 tools/terrain/fields_ref.py /tmp/fr` (needs pysheds — GPL, used only as a reference, not shipped).

### Zones and layers (TS6a)

* The relief paints itself: fields → **zones** (meadow, forest, bog, rocks and scree, highlands, shore, dry slope —
  response curves over slope, TWI, temperature, insolation, height above water, distance to water) → per zone a
  **layer stack** with thicknesses (bedrock → scree → soil → alluvium → cover → snow) → visible surfaces. Manual paint
  goes on top; *auto* (eraser) returns to the rules.
* `TerraTerrain` inspector → `use_zones`, `zone_set` (`TerraZoneSet` with `TerraZone`, `TerraLayer`,
  `TerraFieldCurve` trapezoids). Dock: *Show zones*, sharpness, raggedness, sinuosity, min patch, soil wetness.
* Brush hints for rules (not paint): *Wetter* / *Drier* (TWI ± 6), *Rockier* / *Softer*, *push zone*, *clear*.

### Surfaces (TS6)

* `TerraSurfaceLibrary` (built-in or your own resource): `TerraSurfaceType` with own albedo (A — height) and normal
  textures or procedural ones (terracore); tiling, tint, normal strength, roughness, height contrast, porosity,
  large-scale variation.
* Paint with a surface (LMB; Ctrl+LMB erases to *auto*; ragged edge), wetness and puddles, water level, material
  quality. Control map — 24 bits per sample (two surfaces + blend), part of the LOD pyramid.
* Height-based blending, biplanar mapping on slopes, anti-tiling. Transition width per surface pair.

### Landscape presets (TS6b)

Three preset levels in JSON with inheritance (`extends`, only differences are stored): **surfaces**
(`addons/terra/presets/surfaces.json`, 25), **zones** (`zones.json`, 18), **landscapes** (`landscapes.json`: layer
stack + zones + transitions + climate — Temperate, Taiga by a lake, Autumn tundra by the mountains, Mongolian steppe,
Raised bog, Polesie in spring). *Apply* / *Save as* (`res://presets/my_landscapes.json`); your own preset files in
`res://presets/` override built-ins by id.

### Generators and erosion (TS4)

* **Island T1** generator — the same island as the original generator for the same seed (verified by
  `tests/unit/test_island.gd`), sea depth outside the map, detail below 10 m. `water_level` on TerraTerrain.
* **Erosion** (*Erosion* tab): hydraulic erosion with the pipe model (Mei et al. 2007) + thermal erosion; level, area
  size, iterations, rain, capacity, erosion, deposition, limits, angle of repose; runs in the background, Ctrl+Z
  undoes. The eroded level becomes the base for finer levels.
* Sediment / erosion is a tile layer seen by zones (pebbles in channels, washed soil in gullies).
* Headless export: `godot --headless --path . -s test/export_island.gd -- out.png 42 3 8192 300`.

### Materials lab (TS6c) — main screen **Terra** → **Materials**

* Recipes (`addons/terra/presets/materials.json`; yours — `res://presets/my_materials.json`): tile size, resolution,
  seed, color gradient by height and a stack of layers — noise bumps, scatter (pebbles, clods, leaves, needles,
  twigs), grain, tracks (boot, hoof, paw), cracks, ripples, slumping, puddles, loose soil; natural stage order
  (base → consistency → color patches → large → medium → small → roughness → rounding → tracks → water → micro).
* Output: **16 corner Wang tiles** — seamless by construction, hash-based placement without repetition; micro level
  (0.1 m tiles) up close; POM with shadows. Atlases are compressed (DXT5) and cached in `user://terra_cache`.
* 3D preview (POM / mesh displacement / flat), channel views, *Fit to sample…* (searches recipe parameters to match
  a photo or a PBR set — the sample texture itself is never used), color picker, export to `res://materials/<id>/`.
* Every surface preset has its own lab material; baking runs on a background thread.
* Detail layers on top of the relief (leaves, needles, cones, stones, twigs) and on objects (`TerraDetailDrape`).
* Headless fitting: `godot --headless --path . -s test/fit_material.gd -- --image=photo.png --width=1.8
  --from=mud_tracks --out=folder`.

### Whole map — main screen **Terra** → **Map**

The whole relief of the selected TerraTerrain from above: hypsometry + hillshade + contours, hillshade, zones,
surfaces, sediment. Wheel — zoom at cursor, MMB / RMB / Space+LMB — pan, F — fit, *To 3D camera*. Select / move /
scale / rotate areas, pen, brush — all with Ctrl+Z.

### Rock lab (RK1) — main screen **Terra** → **Rocks**

`TerraRockLab` builds a rock from a rock type (`addons/terra/presets/rocks.json`), seed and size with one formula
for all sizes (terracore `rock_generate`), triplanar rock shaders. **TerraStones** (DG1/DG2) draws scatter / crumble
layers of a material as real rock meshes sunk into the ground, built in the background nearest-first.

### Editor performance

* **Simple view** (EditorSetting `terra/editor/simple_view`, on by default): material atlases capped in the editor,
  3D view scale capped to ~Full HD, half-resolution light terrain material while a Terra stroke is active, flat
  ocean plane (`TerraOcean.editor_flat`), sky recompute skipped while nothing changes.
* Plant and rain shaders use the global `terra_time` (`TerraTime`) instead of `TIME`, so a static scene does not
  redraw every frame in the editor.
* Voxel chunks (overhangs, river undercuts) are meshed in 16³ blocks by terracore and rebuilt on worker threads only
  for touched blocks; the top face that matches the heightmap is skipped.
* Background work (brushes, erosion, zones, fields, water map) is drained before the plugin unloads — no exit-time
  crashes.

### Roads (TS11)

**TerraRoad** — a Path3D curve inside TerraTerrain (*Roads* tab → *New road*, or the *Road* tool: click adds points).
Types (`addons/terra/presets/roads.json`): asphalt (6 m, crowned) and dirt (3.4 m, ruts). One **aging** slider
(cracks, patches, potholes, fading, ragged edges, deeper ruts, puddles) and **overgrowth** by the surface the road
crosses. *Fit relief*: flat cross-section, shoulders, smooth embankment, ruts — one undo step. Example:
`scenes/zaton_roads.tscn`.

### Planet curvature

*World* tab → *Terrain view* → **Planet curvature** (× Earth: 0 — flat, 1 — Earth, 10, 100, 1000). View only: data,
collision and brushes stay flat (as in flight sims). For your own materials:
`#include "res://addons/terra/shaders/terra_curvature.gdshaderinc"` and `VERTEX = terra_curve(VERTEX, NORMAL);` in
`vertex()`, parameters from `TerraRenderer.curve_params()` every frame.

## Plants and forests

### Plant lab — main screen **Terra** → **Plants**

A plant is built from species traits (`addons/terra/presets/plants.json`; yours — `res://presets/my_plants.json`;
a cultivar inherits a species and stores only differences):

| Traits | Contents |
|---|---|
| Growth | adult height, spread, growth curve by age |
| Trunk | radius, taper, root flare, lean, tortuosity, multiple stems |
| Crown | shape (cone, sphere, dome, cylinder, flame, umbrella…) for adult and young, crown base, fork, self-pruning |
| Branches, levels 1–3 | whorls or spiral, angles, length, bend, weeping, stiffness |
| Foliage / needles | leaf cards (elongation, pointedness, serration, lobes, palmate) or needle sprays, density, colors; **custom leaf images** |
| Seasons | evergreen or deciduous; leaf-out, autumn color and leaf-fall dates, colors |
| Flowering | petals (apple), candle (chestnut), catkin (oak, birch, willow); sizes, timing; **custom flower images** |
| Fruit | apple, acorn, spiny capsule, cone or a custom image; size, ripening, falling |
| Bark | material-lab recipe, tints by height, thin shoots |
| Old age | knots, dead branches, broken top, **hollows** |
| Roots | buttresses, surface roots, diving / emerging, exposed roots on eroded banks |
| Wind | trunk, branch and leaf compliance |

* Species: Scots pine, bog pine, Norway spruce, silver birch, downy birch, white willow, weeping willow, apple, oak,
  horse chestnut.
* State: age 0…1 and vitality 1…0; death type — dry, burnt, rotten; rare mutations (triple top, twisted trunk,
  witch's broom, burl, dwarf, leaf color).
* Season slider (`TerraPlant.season`, no rebuild): bare branches, leaf-out, flowering, fruit, autumn color,
  leaf-fall, fallen fruit.
* Wind animation without rebuild (trunk → branch → leaf), growth, bending, pressure, trunk breaking.
* Growing around static bodies (`TerraPlant.grow_around`): large obstacles are bypassed, thin ones are engulfed.
* Physics: capsules for trunk, thick branches and exposed roots; interactive pushing of branches and leaves
  (`scenes/plant_physics.tscn`).
* Bark: triplanar along a fiber field, seamless trunk-branch junctions, bark → bast → wood layers; moss, lichen,
  resin, damage.
* **LOD 0–2** with triangle budgets per LOD, chosen by on-screen height (`TerraPlant.lod_pixels`); far trees can be
  rendered as **voxels** (`TerraPlantVoxels`, terracore `plant_voxelize`).
* *Bake* writes `res://plants/<species>/<state>/` (LODs, materials, textures, `plant.tscn`).

### Tree LOD chain

* **LOD 0** — full mesh; **LOD 1** (140–400 px) — `TerraPlantCards` (IM2): cards of main branches with the trunk as
  real triangles; **LOD 2** (45–140 px) — `TerraPlantImpostor` (IM1): hemisphere view atlas baked on the GPU (albedo,
  normal, AO) per season and cached on disk; farthest — voxels.
* **Smooth transitions**: near LOD thresholds an instance is emitted in both representations — leaves and branches
  drop one by one, cards and impostors dither out (`TerraFloraTrees.lod_band`, `lod_focus` for finer LOD in the view
  cone). The trunk axis is grown once and thinned per LOD, so trunk shape does not jump.
* **Grass**: `TerraGrassCards` — tufts from crossed cards with blades drawn in the shader (incl. umbellifers);
  near-camera herb carpet with clover patches in the terrain shader; plants grow in at LOD / shadow borders.
* **Interaction**: tree breaking (`TerraPlantBreak`, felled trees persist in `TerraFloraRules.cuts`), grass and
  shrubs pushed by the player, trampled trails, fire front, wet plants.

### Forests by zones: `TerraForest`

`TerraForest` inside the terrain; each zone is a child **`TerraPlantZone`** node: composition (species and
probabilities, the rest — clearings), spacing, age and vitality ranges, share of dead trees, variants per species,
road clearance, collision, roots following the relief. *Zone brush* (LMB paint, Ctrl+LMB erase), *Select zone*,
move / rotate / scale with the regular gizmo — trees follow and are re-laid out. The lower zone in the scene tree
wins on overlaps. Layout is deterministic, built in 64 m chunks within ~6 ms per frame.

### Flora rules and canopy light (FL)

* `TerraFloraRules` / `TerraFloraTrees` — rule-based forest over the whole world (canopy, pole, understory, herbs)
  generated on the GPU, mirrored on the CPU (`terra_flora.glsl.inc`); canopy gaps (`layers.canopy.gaps`).
* **Canopy map (FL1)**: 1 km around the camera, 1 m texels with mips — leaf area index (LAI), crown bottom and top.
  Terrain, plants, roads, details and local fog dim sky light under the canopy:
  `V = exp(−k · LAI) + (1 − exp(−k · LAI)) · s`.
* **Sun through the canopy (FL2)** beyond shadow maps (from 0.8 of their distance) — a ray toward the sun through the
  crown layer.
* Shared code — `shaders/terra_canopy.gdshaderinc`, global uniforms `terra_canopy_map / _rect / _k / _sun`. Works on
  stock Godot (Forward+).
* `TerraFloraTrees` settings: `canopy_light`, `canopy_sky_k`, `canopy_scatter`, `canopy_sun`, `canopy_spread`,
  `canopy_lai_k`, `canopy_size` / `canopy_texel`.
* **Forest for rays (FL5, Mariner engine)**: `TerraFloraTrees.rt_forest` builds ray-only stand-ins (`TerraRtForest`,
  E12 `raytracing_mode = Only`, layer `TerraRtProxy.LAYER`) from the canopy map: crown ellipsoids with opacity from LAI
  (`1 − exp(−k/2 · LAI)` per surface, `k` = `canopy_sky_k`) and the species colour, opaque trunks; trees and pole
  wood, no shrubs. For DDGI
  and ray-traced sun shadows beyond the shadow cascades. `rt_covers` turns off FL2 (sun) / FL1 (sky) where rays already
  cover them. Check: `test/rt_forest_shot.gd`.

## Sky, water and weather

* **TerraSky**: sun and moon from date, latitude / longitude and time; stars; volumetric clouds in layers by WMO
  genera; cloud shadow map (`terra_cloud_shadow`, also exposed to RenderingDevice passes as
  `TerraSky.cloud_shadow_gpu`); `HiZEffect` depth pyramid for occlusion culling of flora.
* **TerraOcean**: FFT waves, foam map, look presets, shallow water and sea floor over Terra relief, surf zone with
  breaking waves and spray (wave sets after the idea of ShoreBreak — no code taken), rogue waves; `TerraRiver`,
  `TerraLake`, puddles; **Underwater** view (its compositor effect goes to the `WorldEnvironment` compositor if the
  camera has none — a camera compositor would replace the environment one entirely).
* **TerraWeather**: weather state over time (fronts, storms, fog arrival, forecast ±48 h) feeding clouds, water,
  terrain, plants and fog; weather panel. **TerraLocalFog** — valley fog, steam over water and forest haze under the
  canopy (Godot volumetric fog via FogVolume). **ForestRaysEffect** — sun shafts in forest haze: a ray march through
  the canopy map with cloud shadows and temporal accumulation (compositor effect, `drive(sun, local_fog, trees, …)`
  every frame). **TerraGrading** — environment color grading blended by weights (open / forest / underwater) on
  engines with color grading.
* **Rain**: `TerraRain` — GPU rain around the camera with wind gusts, no rain under roofs (height-field shelter),
  splashes by surface; `TerraRainEdge` — drips and streams from roof edges. The weather model tracks ground water in
  three soil classes; `TerraPuddles` fills depressions by catchment volume (turbid / green puddles by age).
* **Night sky**: meteors — sporadic and calendar showers (Perseids, Geminids, Quadrantids), moonlight sky tint,
  moon halo.

## Sound

`addons/terra_sound` (plugin **Terra sound**):

* **Soundscape** (`TerraSoundscape` + `TerraSoundBank`, `terra_sound_bank.tres`): rules per weather event (rain,
  wind, snow, hail, drips) with strength-range layers and equal-power crossfades; dock panel for editing and preview.
* **Sound paths** (`terra_sound_paths.gd`): for `AudioStreamPlayer3D` in the `terra_sound_path` group — terrain
  screening (ISO 9613-2), ground effect, foliage attenuation, upwind shadow zone.
* **Echo** (`terra_sound_echo.gd`): reflections from slopes (Lambert + specular, Delany–Bazley absorption) played as
  delayed copies of loud sounds.
* **Environment** (`terra_sound_env.gd`): probe rays → reverb time (Eyring with air absorption) on a reverb bus;
  forest reverb uses impulse responses from `sounds/ir`.
* **Hearing** (`terra_sound_hearing.gd`): temporary threshold shift after loud impulses, with recovery.
* **Thunder** (`terra_sound_thunder.gd`): synthesized from N-waves of a tortuous lightning channel — no recordings.
* Air absorption from weather temperature, humidity and pressure needs the engine patch AU1
  (`AudioServer.set_air_conditions`); without it this step is skipped.

## Plugins

`TerraPlugins` scans `res://addons/terra/plugins` and `res://terra_plugins` for `plugin.gd` (`TerraPlugin`
subclasses). Extension point **image**: brush images and material photos load through `TerraPlugins.load_image`.
Bundled: **DDS** reader (legacy and DX10 headers, BC1–BC7, R16 / R32F / L8 / BGRA / 565; mip 0, first face/layer).
Project plugins override bundled ones for the same file extension.

## Optional engine features

`TerraEngine` (`addons/terra/core/terra_engine.gd`) detects features of the custom engine build by engine
properties and enables them; on stock Godot they are simply off. Examples: shadow cache and contact shadows,
engine Hi-Z, per-cascade shadows, motion blur, lens flare, SPOM relief, ray-traced sun shadows beyond cascades and
DDGI (Vulkan + ray query; the terrain enters the RT scene through `TerraRtProxy`), engine GTAO with bent normals
and thickness (`f1`), color grading (`f3`), CoD WWII material overrides (`m1`), dynamic resolution, CAS and film
grain, AMD FSR 3.1 and frame generation, DLSS. Shaders get `#define MARINER_ENGINE` through
`addons/terra_water/shaders/engine_features.gdshaderinc` when the engine is detected.

## Command-line utilities

Scripts in `test/` run without the editor UI, e.g.:

* `test/export_landscape.gd -- out.png taiga_lake island:42 3 -3 -3 6 0` — a landscape preset rendered to an image.
* `test/export_island.gd`, `test/export_surfaces.gd`, `test/export_zones.gd`, `test/export_materials.gd`,
  `test/export_map2d.gd` — exports of relief, surfaces, zones, materials and the map.
* `test/fit_material.gd` — material fitting to a photo.
* `test/pom_shot.gd`, `test/sdf_tree_shot.gd`, `test/plant_*_shot.gd`, `test/water_*_shot.gd`, `test/sky_shot.gd`
  — reference renders.
* `test/rays_probe.gd` — forest rays effect on a synthetic canopy (works under `xvfb-run`).

Typical form: `godot --headless --path . -s test/<script>.gd -- <args>` (scripts that render need a display or
`xvfb-run`).

## DEM

```
pip install rasterio
python tools/terrain/dem_to_raw.py N44E033.hgt dem/crimea --world-spacing 1
godot --headless --path . -s tools/terrain/import_dem.gd -- --world=res://worlds/crimea --dem=res://dem/crimea.json
godot --path . -- --world=res://worlds/crimea --start=20,20
```

From code: `TerraIO.import_dem`, `world.build_pyramid(<DEM level>)`, `world.save()`. The first DEM sets the world
georeference (UTM at the center, origin at the top-left corner).

## X-Ray levels

`tools/xray/` converts X-Ray engine levels (terrain, surface mask, trees) into Terra worlds — see
`tools/xray/README.md`. Example scenes: `scenes/zaton.tscn`, `scenes/zaton_roads.tscn` (their worlds are not
included in the repository; convert your own copy of the level).

## Tests

* GDScript: `tools\tests\run_all.bat` or `GODOT=<godot binary> sh tools/tests/run_all.sh [--filter <text>]`
  (runs `tests/run_tests.tscn`). The 200 km flight test (`streamer.test_flight_200km`) takes ~60 s of real time.
* C++ (without Godot): `sh tools/tests/run_native.sh` (g++ + ASan/UBSan).

## Building terracore

```
cd native/terracore
git clone https://github.com/godotengine/godot-cpp.git
scons platform=windows target=template_release api_version=4.7                 # MSVC
scons platform=windows use_mingw=yes target=template_release api_version=4.7   # MinGW
scons platform=linux target=template_release api_version=4.7
```

Without the library everything runs in GDScript (slower; the generator uses float32 coordinates).

## Third-party code and references

* [FastNoiseLite](https://github.com/Auburn/FastNoiseLite) (MIT) — `native/terracore/thirdparty/FastNoiseLite.h`.
* [godot-cpp](https://github.com/godotengine/godot-cpp) (MIT) — cloned at build time, not included.
* Surf wave sets and foam layering follow ideas from **ShoreBreak** by Christopher Canavan (MIT); no code was copied.
* Published methods implemented from papers: hydraulic erosion (Mei et al. 2007), alpha mip coverage (Castaño 2010),
  GTAO, Henyey–Greenstein phase, Wang tiles, image quilting / hex-tiling, among others — cited in the source.
* pysheds (GPL) is used only by the optional reference script `tools/terrain/fields_ref.py` and is not shipped.
* Star / constellation data after [d3-celestial](https://github.com/ofrohn/d3-celestial) by Olaf Frohn (BSD-3-Clause) —
  `addons/terra_sky/data/sky/LICENSE-d3-celestial.txt`.
* Roboto Condensed font (SIL Open Font License 1.1) — `addons/terra_weather/ui/fonts/OFL.txt`.
* Forest impulse responses (Koli National Park, summer / winter) — `sounds/ir/koli-national-park-*/Read Me.txt`.
* Acoustics and thunder models follow published work (ISO 9613-2, Delany–Bazley, Eyring, Ribner & Roy, Few) —
  cited in the source.

## Support

[![Patreon](https://c5.patreon.com/external/logo/become_a_patron_button.png)](https://www.patreon.com/cw/shibisty)

If this project helps you, consider supporting its development on Patreon ❤️
