extends GdUnitTestSuite
## Broken-cloud sunlight (light islands): High and Ultra, Day and the tuned Sunset. A spot along the sun projects a
## cloud mask and the sun dims under the clouds; every other mood, Medium and below stay as they were.

const Settings := preload("res://scripts/graphics_settings.gd")
const LightingScript := preload("res://scripts/lighting_controller.gd")
const WorldScript := preload("res://scripts/visual/table_world.gd")


func test_islands_only_on_high_and_ultra_in_the_day_or_the_tuned_sunset() -> void:
	for tier in 5:
		for mood in ["Day", "Sunset", "Night", "Overcast", "Rain"]:
			assert_bool(Settings.cloud_light_enabled(tier, mood)) \
				.override_failure_message("tier %d %s" % [tier, mood]) \
				.is_equal(tier >= Settings.QualityPreset.HIGH and mood in ["Day", "Sunset"])


func test_sunset_uses_the_milder_no_fog_parameters() -> void:
	var day: Dictionary = WorldScript.cloud_params("Day")
	var sunset: Dictionary = WorldScript.cloud_params("Sunset")
	assert_float(sunset["energy"]).is_less(day["energy"])           # milder spot: the low sun must not wash the ruins
	assert_float(sunset["fog"]).is_equal(0.0)                        # no spot volumetric fog: kills the milky haze
	assert_float(day["fog"]).is_greater(0.0)
	assert_float(sunset["sun_scale"]).is_greater(day["sun_scale"])   # keep more of the low sun than at Day


func test_the_sun_scale_dims_every_mood_value_and_restores_it() -> void:
	var lighting: Node = auto_free(LightingScript.new())
	var sun: DirectionalLight3D = auto_free(DirectionalLight3D.new())
	lighting.set("_directional_light", sun)
	lighting.set_sun_energy(1.8)
	lighting.set_sun_scale(0.4)
	assert_float(sun.light_energy).is_equal_approx(0.72, 0.0001)
	lighting.set_sun_energy(1.5)   # a mood blend keeps writing the unscaled value
	assert_float(sun.light_energy).is_equal_approx(0.6, 0.0001)
	assert_float(float(lighting.current_preset.sun_energy)).is_equal_approx(1.5, 0.0001)
	lighting.set_sun_scale(1.0)
	assert_float(sun.light_energy).is_equal_approx(1.5, 0.0001)


func test_the_cloud_light_projects_a_soft_mask_through_its_shadow_pass() -> void:
	var spot: SpotLight3D = auto_free(WorldScript.make_cloud_light())
	assert_bool(spot.shadow_enabled).is_true()   # without its shadow pass the projector shows nothing
	assert_int(spot.shadow_caster_mask).is_equal(0)   # no caster in it: the projector alone carries the islands
	assert_object(spot.light_projector).is_not_null()
	var mask: Image = spot.light_projector.get_image()
	var lit := 0
	for y in range(0, mask.get_height(), 8):
		for x in range(0, mask.get_width(), 8):
			lit += 1 if mask.get_pixel(x, y).r > 0.5 else 0
	var samples := (mask.get_height() / 8) * (mask.get_width() / 8)
	assert_float(float(lit) / samples).is_between(0.25, 0.75)   # sun gaps and cloud shadow, neither dominates


class SchoolTable extends Node:
	var _scenario_mode := false


func test_only_game_school_sunset_removes_the_projector_and_restores_it_on_exit() -> void:
	var table: SchoolTable = auto_free(SchoolTable.new())
	var world: Node = auto_free(WorldScript.new())
	add_child(world)
	var spot: SpotLight3D = auto_free(WorldScript.make_cloud_light())
	var mask := spot.light_projector
	world.set("_main", table)
	world.set("_clouds", spot)
	world._update_clouds("Sunset")
	assert_object(spot.light_projector).is_same(mask)
	table._scenario_mode = true
	world._update_clouds("Sunset")
	assert_object(spot.light_projector).is_null()
	world._update_clouds("Day")
	assert_object(spot.light_projector).is_same(mask)
	world._update_clouds("Sunset")
	assert_object(spot.light_projector).is_null()
	table._scenario_mode = false
	world._update_clouds("Sunset")
	assert_object(spot.light_projector).is_same(mask)
