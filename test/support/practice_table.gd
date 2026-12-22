extends RefCounted
## Serve the exported exercise to the real deployment panel, runner and round-end bookkeeper.

const INCH := 0.0254
var table: SkirmishTable
var facts: LessonFacts
var units := {}
var steps: Array[String] = []
var lesson := LessonRunner.new()
var progress: SpielschuleProgress
var chapter: String
var path: String


func open(suite: Node, id: String, ai_first := false) -> void:
	chapter = id
	path = "user://practice_runner_%s_%d.cfg" % [id, OS.get_process_id()]
	table = await SkirmishTable.boot(suite, "S")
	var main := table.main
	var scenario: String = Spielschule.chapter(id).scenario
	var err: int = await main.save_manager.load_game(scenario)
	assert(err == OK, "Could not load " + scenario)
	await table.runner.simulate_frames(6)
	SoloHarness.start(main, [2], 1)
	SoloHarness.instant(main, false)
	for unit: GameUnit in main.opr_army_manager.get_all_game_units():
		units[unit.unit_properties.lesson_tag] = unit
	facts = table.placement_lesson(id, true)
	progress = SpielschuleProgress.new(path)
	main.add_child(lesson)
	lesson.setup(id, facts, progress)
	lesson.step_changed.connect(func(_i: int, _n: int, step: Dictionary): steps.append(step.id))
	lesson.begin()
	# Fix only the roll-off and side choice. The core assigns both deployment queues and turns.
	main._on_solo_deploy_pressed()
	main._solo_deploy_fsm.merge({"seed": 5, "winner_is_ai": ai_first}, true)
	main._solo_deploy_begin_side("pos_z")
	await settle()
	print("%s deployment prompt for slot %d, unit %s" % [chapter, facts.snapshot().placement_turn.slot,
		units.special.get_name()])


func close() -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	table.teardown()


func settle() -> void:
	await table.runner.simulate_frames(8)


func press(label: String) -> bool:
	var found := table.press_button(label)
	await settle()
	return found


## Keep the save's spacing, putting the first base at (x, z) in table inches.
func place(tag: String, x: float, z: float) -> void:
	var unit: GameUnit = units[tag]
	var offset: Vector3 = Vector3(x, 0, z) * INCH - unit.models[0].node.global_position
	for model: ModelInstance in unit.models:
		model.node.global_position += offset


func score(number: int, index: int) -> int:
	table.main.opr_army_manager.current_round = number
	RoundHarness.book_round_end(table.main)
	await settle()
	var owner: int = table.main.terrain_overlay.get_objective_owner(index)
	print("%s round %d marker %d owner %d, steps %s" % [chapter, number, index + 1, owner, steps])
	return owner
