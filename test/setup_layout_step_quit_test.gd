extends GdUnitTestSuite
## GEN-13 follow-up: quitting the game while step 05's kit door still loads main.gd on a thread printed ~28 SCRIPT
## ERRORs ("Could not preload resource file res://shaders/...": the quit cut the load). A child game opens step 05,
## quits 10 frames later and must say nothing worse than its own line. Red before the fix: 28 SCRIPT ERRORs.

const PROBE := "res://test/support/kit_load_quit_probe.tscn"


func test_a_quit_while_the_kit_door_loads_main_is_quiet() -> void:
	var output := []
	var code := OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"), PROBE],
		output, true)
	var text := "\n".join(output)
	assert_str(text).override_failure_message("the probe never quit (exit %d)" % code).contains("QUIT_PROBE quitting")
	var errors := Array(text.split("\n")).filter(func(line: String) -> bool:
		return line.contains("SCRIPT ERROR") or line.contains("SKRIPTFEHLER"))
	assert_int(errors.size()).override_failure_message("%d SCRIPT ERRORs at the quit, the first: %s" % [errors.size(),
		errors[0] if not errors.is_empty() else ""]).is_equal(0)
