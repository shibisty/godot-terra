extends "res://tests/terra/framework/test_case.gd"
## Вода как среда и связь с погодой: TerraWater.medium_at (воздух или вода в точке, плотность, температура, видимость),
## ветер, воздух и туман моря - от узла погоды в группе terra_weather (здесь подставной узел с тем же state).

var _o: TerraOcean
var _w: Node


func before_each() -> void:
	_o = TerraOcean.new()
	add_child(_o)


func after_each() -> void:
	if is_instance_valid(_w):
		_w.free()
	if is_instance_valid(_o):
		_o.free()


func _weather(state: Dictionary, more := "") -> void:
	var s := GDScript.new()
	s.source_code = "extends Node\nvar state := {}\n" + more
	assert_eq(s.reload(), OK, "stub weather script")
	_w = Node.new()
	_w.set_script(s)
	_w.set("state", state)
	_w.add_to_group(&"terra_weather")
	add_child(_w)


func test_medium_air_and_water() -> void:
	var h := _o.get_height(10.0, 20.0)
	var up := TerraWater.medium_at(Vector3(10.0, h + 0.5, 20.0))
	assert_eq(up["kind"], "air", "above the wave")
	assert_near(up["density"], 1.225, 1e-6)
	assert_true(is_inf(up["visibility"]), "the water does not limit the view in the air")
	var dn := TerraWater.medium_at(Vector3(10.0, h - 2.0, 20.0))
	assert_eq(dn["kind"], "water", "below the wave")
	assert_near(dn["depth"], 2.0, 0.05, "depth under the wave surface")
	assert_between(dn["density"], 990.0, 1300.0, "water is ~800 times denser than air")
	assert_between(dn["visibility"], 0.1, 200.0)
	assert_eq(dn["body"], _o)


func test_medium_without_sea() -> void:
	_o.free()
	assert_eq(TerraWater.medium_at(Vector3(0.0, -100.0, 0.0))["kind"], "air", "no ocean - no water")


func test_wind_from_weather() -> void:
	_weather({"wind": 12.0, "wind_dir": 90.0})
	_o._weather_tick()
	assert_near(_o.wind_speed(), 12.0, 0.3, "the sea takes the wind of the weather")
	assert_near(_o.wind_from, 90.0, 1e-3, "FROM the east")
	_w.set("state", {"wind": 3.0, "beaufort": 7.0, "wind_dir": 180.0})
	_o._weather_tick()
	assert_near(_o.beaufort, 7.0, 1e-4, "beaufort wins over m/s")
	_o.wind_from_weather = false
	_w.set("state", {"beaufort": 1.0, "wind_dir": 0.0})
	_o._weather_tick()
	assert_near(_o.beaufort, 7.0, 1e-4, "switched off: own wind")


func test_no_weather_keeps_own_wind() -> void:
	_o.set_beaufort(3.0)
	_o._weather_tick()
	assert_near(_o.beaufort, 3.0, 1e-6)
	assert_eq(_o.weather_state().size(), 0)
	assert_eq(_o.weather_forcing().size(), 0)


func test_air_and_heat_from_weather() -> void:
	_weather({"temp": -5.0, "rh": 0.6, "sun_elev": 30.0, "cover": 0.4})
	assert_eq(_o.air(), [-5.0, 0.6])
	assert_near(TerraWater.medium_at(Vector3(0.0, 100.0, 0.0))["temp"], -5.0, 1e-6, "air temperature of the weather")
	var f := _o.weather_forcing()
	assert_near(f["sun"], 0.5, 1e-4, "sine of the sun elevation")
	assert_near(f["cloud"], 0.4, 1e-6)
	assert_near(f["time_scale"], 1.0, 1e-6)


func test_fog_owner() -> void:
	_weather({"wind": 5.0})
	assert_false(_o._weather_blends_fog(), "no method: the ocean drives the fog")
	_w.free()
	_weather({"wind": 5.0}, "func blends_sea_fog() -> bool:\n\treturn true\n")
	assert_true(_o._weather_blends_fog(), "the weather blends it")
