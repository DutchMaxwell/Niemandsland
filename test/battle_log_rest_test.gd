extends GdUnitTestSuite
## The battle log's lines wrap, and the log must come to rest whatever its lines: a bar that takes its space only while it shows can come and
## go within one frame without end, until the engine's message queue is full and the game ends. Real panels are filled line by line, as a
## fight does.

## So many layout passes within one step are no settling any more.
const SWINGS := 300
const PANELS := 30
const FIGHTS := 6
const LINES := 16
const NAMES := ["Battle Brothers", "Assault Sisters", "Gunners", "Havoc Warriors", "Grunts", "Snipers", "Heavy Walker", "Shield Guards"]


func _line(rng: RandomNumberGenerator) -> String:
	var a: String = NAMES[rng.randi() % NAMES.size()]
	var b: String = NAMES[rng.randi() % NAMES.size()]
	match rng.randi() % 6:
		0: return "%s moved %d\"" % [a, rng.randi_range(1, 12)]
		1: return "%s activated by P%d" % [a, rng.randi_range(1, 2)]
		2: return "%s shoots %s with Heavy Rifle: %d of %d hit (4+)" % [a, b, rng.randi_range(0, 9), rng.randi_range(9, 20)]
		3: return "%s lost %d model(s), %d of %d left" % [b, rng.randi_range(1, 4), rng.randi_range(1, 6), rng.randi_range(6, 10)]
		4: return "Morale: %s passes its test on %d+ with a %d" % [b, rng.randi_range(2, 5), rng.randi_range(2, 6)]
	return "%s holds its ground: the closest enemy is %s in %d\", an objective is in reach" % [a, b, rng.randi_range(4, 30)]


func _panel(logs: Array[BattleLog], lists: Array[ScrollContainer]) -> void:
	var log_node: BattleLog = auto_free(BattleLog.new())
	add_child(log_node)
	var panel: BattleLogPanel = auto_free(BattleLogPanel.new())
	add_child(panel)
	panel.bind(log_node)
	panel.set_open(true)
	logs.append(log_node)
	# The filter's drop-down has a scrolling list of its own, with no child to be seen from here.
	var found := panel.find_children("*", "ScrollContainer", true, false).filter(func(n: Node) -> bool: return n.get_child_count() > 0)
	assert_array(found).override_failure_message("fixture: the panel's own list").has_size(1)
	lists.append(found[0] as ScrollContainer)


## The reason of the rest first: the lines are as wide beside the bar as without it. Without that the case ends here; going on would end
## the test run itself with "Message queue out of memory".
func test_the_battle_log_comes_to_rest_whatever_its_lines() -> void:
	var logs: Array[BattleLog] = []
	var lists: Array[ScrollContainer] = []
	_panel(logs, lists)
	var width := []
	for lines: int in [1, 40]:
		for n in lines:
			logs[0].log_event(BattleLog.Category.COMBAT, "Grunts hold")
		await get_tree().process_frame
		await get_tree().process_frame
		width.append((lists[0].get_child(0) as Control).size.x)
		assert_bool(lists[0].get_v_scroll_bar().visible).override_failure_message("fixture: the bar with %d lines" % lines).is_equal(lines > 1)
	assert_float(width[1]).override_failure_message("the lines are %s wide without the bar and %s beside it" % width).is_equal(width[0])
	if is_failure():
		return
	logs[0].clear()
	while logs.size() < PANELS:
		_panel(logs, lists)
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var sorts: Array[int] = []
	for i in PANELS:
		sorts.append(0)
		lists[i].sort_children.connect(func() -> void: sorts[i] += 1)
	for step in FIGHTS * LINES:
		sorts.fill(0)
		for log_node in logs:
			if step % LINES == 0:
				log_node.clear()
			for n in rng.randi_range(1, 2):
				log_node.log_event(BattleLog.Category.COMBAT, _line(rng), rng.randi() % 2 == 0, "why" if rng.randi() % 4 == 0 else "")
		await get_tree().process_frame
		await get_tree().process_frame
		assert_int(sorts.max()).override_failure_message("line %d of fight %d: a battle log never comes to rest" % [step % LINES + 1, step / LINES + 1]) \
			.is_less(SWINGS)
