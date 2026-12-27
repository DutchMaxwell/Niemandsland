extends GdUnitTestSuite
## FireProp: the flame and smoke dots are painted once for all fires.


func _fire(rng_seed: int) -> FireProp:
	var fire: FireProp = auto_free(FireProp.new())
	fire.setup(rng_seed, false, true)
	return fire


func _dots(fire: FireProp) -> Array[Texture2D]:
	var dots: Array[Texture2D] = []
	for child in fire.get_children():
		if child is GPUParticles3D:
			var quad: QuadMesh = child.draw_pass_1
			dots.append((quad.material as StandardMaterial3D).albedo_texture)
	return dots


func test_all_fires_share_their_dots() -> void:
	var first := _dots(_fire(1))
	var second := _dots(_fire(2))
	assert_int(first.size()).is_equal(2)
	for i in first.size():
		assert_object(second[i]).is_same(first[i])
	assert_object(first[0]).override_failure_message("flame and smoke wear the same dot").is_not_same(first[1])


## A dot is full in the middle and gone at the rim.
func test_a_dot_fades_to_its_rim() -> void:
	var img := _dots(_fire(1))[0].get_image()
	var middle := img.get_width() / 2
	assert_float(img.get_pixel(middle, middle).a).is_equal_approx(1.0, 0.01)
	assert_float(img.get_pixel(0, middle).a).is_equal_approx(0.0, 0.01)
