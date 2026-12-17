extends GdUnitTestSuite
## The ruin town's street lamps glow slowly (maintainer 16.12.: they flickered too fast) while the embers in the heaps keep
## their quick flicker (BoardgenTownLife). Sampled at 60 frames a second over 10 s; the samples at whole seconds are printed.

const SECONDS := 10.0
const FPS := 60.0
const SOFT := 0.10   # a soft glow: never more than +-10 % of the lamp's base energy


## Light energies of one light (base energy 1.0, phase `ph`) at every frame over SECONDS.
func _samples(ember: bool, ph: float) -> PackedFloat32Array:
	var life: BoardgenTownLife = auto_free(BoardgenTownLife.new())
	var light: OmniLight3D = auto_free(OmniLight3D.new())
	light.name = "Ember0" if ember else "Lantern0"
	life.set("_lights", [[light, 1.0, ph, ember]])
	var out := PackedFloat32Array()
	for i in int(SECONDS * FPS) + 1:
		life.call("_set_lights", float(i) / FPS)
		out.append(light.light_energy)
	return out


## Turning points (local maxima and minima) of a sampled curve.
func _turns(s: PackedFloat32Array) -> int:
	var turns := 0
	for i in range(1, s.size() - 1):
		if (s[i] - s[i - 1]) * (s[i + 1] - s[i]) < 0.0:
			turns += 1
	return turns


func test_a_street_lamp_glows_slowly_and_an_ember_still_flickers() -> void:
	for ph: float in [0.0, 17.3, 63.9]:
		var lamp := _samples(false, ph)
		var per_second: Array[String] = []
		for sec in int(SECONDS) + 1:
			per_second.append("%.3f" % lamp[int(sec * FPS)])
		print("LAMP_ENERGY phase %.1f, t = 0..10 s: %s" % [ph, ", ".join(per_second)])
		var low := 1e9
		var high := -1e9
		for v: float in lamp:
			low = minf(low, v)
			high = maxf(high, v)
		var turns := _turns(lamp)
		# 0.5 Hz at most: a full swing up and down takes 2 s or longer, so 10 s hold at most 10 turning points.
		assert_int(turns).override_failure_message("the street lamp turns %d times in 10 s (phase %.1f): a flicker, not a slow glow" % [turns, ph]).is_less_equal(10)
		assert_float(high - low).override_failure_message("the street lamp stands still (phase %.1f)" % ph).is_greater(0.03)
		assert_float(high).is_less_equal(1.0 + SOFT)
		assert_float(low).is_greater_equal(1.0 - SOFT)
		assert_int(_turns(_samples(true, ph))).override_failure_message("the ember lost its flicker").is_greater(40)


func test_a_pinned_clock_shows_the_base_energy() -> void:
	for ember: bool in [false, true]:
		assert_float(_samples(ember, 17.3)[0]).is_equal(1.0)
