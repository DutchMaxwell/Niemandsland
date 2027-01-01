extends GdUnitTestSuite
## The battle log's lines wrap, and the log must come to rest whatever its lines: a bar that takes its space only while it shows can come and
## go within one frame without end, until the engine's message queue is full and the game ends. Real panels are filled line by line, as a
## fight does.

## So many layout passes within one step are no settling any more: the case holds the bar fast there and fails. The panel whose bar came and
## went was faster than that, it ended the test run with "Message queue out of memory".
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


func test_the_battle_log_comes_to_rest_whatever_its_lines() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var logs: Array[BattleLog] = []
	var sorts: Array[int] = []
	for i in PANELS:
		var log_node: BattleLog = auto_free(BattleLog.new())
		add_child(log_node)
		var panel: BattleLogPanel = auto_free(BattleLogPanel.new())
		add_child(panel)
		panel.bind(log_node)
		panel.set_open(true)
		var list := panel.find_children("*", "ScrollContainer", true, false)[0] as ScrollContainer
		logs.append(log_node)
		sorts.append(0)
		list.sort_children.connect(func() -> void:
			sorts[i] += 1
			if sorts[i] >= SWINGS:
				list.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_ALWAYS)
	for step in FIGHTS * LINES:
		sorts.fill(0)
		for log_node in logs:
			if step % LINES == 0:
				log_node.clear()
			for n in rng.randi_range(1, 2):
				log_node.log_event(BattleLog.Category.COMBAT, _line(rng), rng.randi() % 2 == 0, "why" if rng.randi() % 4 == 0 else "")
		await get_tree().process_frame
		await get_tree().process_frame
		if sorts.max() >= SWINGS:
			fail("line %d of fight %d: a battle log never comes to rest" % [step % LINES + 1, step / LINES + 1])
			return
