# Точки подключения судна

Чем ship-simulator (или другая игра с судном) подключается к морю аддона. Сам аддон о судне не знает: без этих
подключений всё работает как в Terra.

| Что нужно игре | Как подключить |
| --- | --- |
| Кильватер | Узел в группе `wave_emitters`, метод `wave_emitter_state() -> Dictionary`: `pos`, `vel` или `speed` + `fwd`, `length`, `beam`, `draft`, `foam`. По `length` и `beam` считается и конус пены за кормой (`FoamModel.wake_width`) |
| Волны от тел у борта | Группа `wave_sources`, метод `wave_source_record()`; много тел сразу: группа `wave_source_providers`, метод `wave_sources(rect)` |
| Сухие помещения | Узел в группе `water_dry`, метод `dry_at(p: Vector3) -> bool`: внутри нет подводного вида, и среда там воздух (`TerraWater.medium_at`) |
| Вырез моря внутри корпуса | `WATER_SHIP` в `ocean_fft.gdshaderinc` и `ocean.gdshader` плюс свои обводы `hl_inside`, `hl_half_beam`. `ship_skin` делает вырез шире обводов, когда камера в помещении |
| Воксельные брызги удара | Свой узел `DenseSpray`: `follow` (окно идёт за ним), `launch(pos, vel, r, rate, life, grow, drag)` из своих событий (удар носом, вода на палубе), `wind` каждый кадр, `shift_origin(d)` по сигналу `TerraOcean.origin_shifted` |
| Препятствия для брызг | `DenseSpray.ship`: узел с методом `spray_boxes() -> Array[Vector3]` (пары min, max в его осях) |
| Обводы корпуса для брызг | `DenseSpray.step_compiler`: `func(rd, path) -> RID`, собирает `step.glsl` со вставленными обводами и `#define WATER_SHIP_HULL` |
| Показать эти брызги | `DenseSprayEffect` (`spray`, `sun_dir`, `sun_col`, `sky_top`, `sky_bottom`, `sea_level`, `water_glow`; пример: `CrestSpray._update_fx`) через `TerraCompositorLink.new(effect, true).attach(camera)` |
| Стена воды при ударе носом | `SpraySheets.spawn_line(..., wall)`, узел `TerraOcean.sheets` |
| Всплеск от удара о воду | `TerraSpray.ocean_splash(pos, radius, energy)`, узел `TerraOcean.spray_fx` |

Остаётся в игре: `BowSlam`, `ShipSpray`, `HullSpray`, `CrestImpact` (жидкость MPM), вода на стёклах, `HullShader`.

Не перенесено, потому что не закончено и в самом ship-simulator: профиль прибойной волны `surf_rig.bin`
(`docs/surf_rig_plan.md`), вход тел в воду (`water_entry_plan`, только план).
