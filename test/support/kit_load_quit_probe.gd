extends Node
## A game quit while step 05 loads main.gd on a thread for its kit door (setup_layout_step_quit_test): opens step 05
## (gff, 4 x 4 ft), asks the kit once, quits after QUIT_FRAMES frames (default 10, long before the ~6 s load ends).
func _ready() -> void:
	var layout := SetupLayout.new()
	add_child(layout)
	layout.set_table(Vector2(4, 4), "gff")
	var step := SetupLayoutStep.new()
	step.size = Vector2(1920, 1080)
	add_child(step)
	step.setup(layout, ["a", "b", "c", "d"])
	step.poll_kit()
	for i in int(OS.get_environment("QUIT_FRAMES") if OS.get_environment("QUIT_FRAMES") != "" else "10"):
		await get_tree().process_frame
	print("QUIT_PROBE quitting")
	get_tree().quit()
