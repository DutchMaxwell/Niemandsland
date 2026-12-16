extends GdUnitTestSuite
## A board that must not stand in the table's landscape (a generated Tiefwerk board:
## an undercity has no meadow round it) joins HIDES_LANDSCAPE_GROUP: the table's biome
## landscape is not dressed while one lies on the table and comes back when it leaves.
## Which boards join the group is pinned on the board side (boardgen_surround_test).

const TableScript := preload("res://scripts/table.gd")


func _presenter(table: Node3D) -> TableBiomePresenter:
	var presenter: TableBiomePresenter = auto_free(TableBiomePresenter.new())
	presenter.allow_headless = true  # gdUnit runs headless; the rule is under test
	presenter.set("_table", table)
	return presenter


func test_a_board_that_hides_the_landscape_undresses_the_table_until_it_leaves() -> void:
	var table: Node3D = auto_free(TableScript.new())  # never in the tree
	var presenter := _presenter(table)
	assert_bool(presenter.should_dress()).is_true()
	var board := Node3D.new()
	board.add_to_group(TableBiomePresenter.HIDES_LANDSCAPE_GROUP)
	table.add_child(board)
	var msg := "a meadow is dressed round the undercity"
	assert_bool(presenter.should_dress()).override_failure_message(msg).is_false()
	table.remove_child(board)
	board.free()
	msg = "the landscape did not come back when the board left"
	assert_bool(presenter.should_dress()).override_failure_message(msg).is_true()


func test_any_other_child_of_the_table_keeps_the_landscape() -> void:
	var table: Node3D = auto_free(TableScript.new())
	var presenter := _presenter(table)
	var board := Node3D.new()
	table.add_child(board)
	assert_bool(presenter.should_dress()).is_true()
	table.remove_child(board)
	board.free()


class FakeMain extends Node:
	var atmospheric_clouds := Node3D.new()


## LOOKGEN: the game's white ground mist (atmospheric_clouds, 4-6 mm over the table) floated over a generated board's floors as
## cloud puffs (Tiefwerk: the table is not dressed, so nothing hid it). It is off while a board of either kind lies on the table,
## dressed or not, and comes back when the board leaves.
func test_the_table_ground_mist_is_off_while_a_generated_board_lies_on_the_table() -> void:
	for group: String in [TableBiomePresenter.HIDES_LANDSCAPE_GROUP, TableBiomePresenter.HIDES_WORLD_GROUP]:
		var table: Node3D = auto_free(TableScript.new())
		var presenter := _presenter(table)
		presenter.enabled = false   # an undressed table (Tiefwerk at every preset, the town at Low)
		var main: FakeMain = auto_free(FakeMain.new())
		auto_free(main.atmospheric_clouds)
		presenter.set("_main", main)
		var board := Node3D.new()
		board.add_to_group(group)
		table.add_child(board)
		await presenter.rebuild()
		assert_bool(main.atmospheric_clouds.visible).override_failure_message("the white ground mist floats over the board (%s)" % group).is_false()
		table.remove_child(board)
		board.free()
		await presenter.rebuild()
		assert_bool(main.atmospheric_clouds.visible).override_failure_message("the ground mist did not come back after the board left (%s)" % group).is_true()


## A town board (HIDES_WORLD_GROUP) moves the table's scatter keepout: a dressing built before it arrived stood on its floor
## (grass tufts and puddles of the biome on the town square). Its arrival and its leaving rebuild the dressing, as a Tiefwerk board's do.
func test_a_town_board_arriving_or_leaving_rebuilds_the_dressing() -> void:
	for group: String in [TableBiomePresenter.HIDES_LANDSCAPE_GROUP, TableBiomePresenter.HIDES_WORLD_GROUP]:
		var table: Node3D = auto_free(TableScript.new())
		var presenter := _presenter(table)
		presenter.enabled = false   # the queued rebuild then builds nothing (no Main here)
		add_child(presenter)
		var board: Node3D = auto_free(Node3D.new())
		board.add_to_group(group)
		presenter._on_table_child(board)
		assert_bool(presenter.get("_rebuild_queued")).override_failure_message("a board of %s arrived and the dressing stayed as it was" % group).is_true()
		await await_millis(int(TableBiomePresenter.REBUILD_DELAY_S * 1000.0) + 150)
		assert_bool(presenter.get("_rebuild_queued")).is_false()
		remove_child(presenter)
