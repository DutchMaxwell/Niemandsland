extends GdUnitTestSuite
## The waiting of `TableLeaving` outlives the scene it waits for: a torn-down table is not touched again.


class Table extends Node:
	var _solo_leaving := false


func test_a_glide_ends_quietly_when_its_table_is_freed() -> void:
	var table: Node = Table.new()
	add_child(table)
	await assert_error(func() -> void:
		TableLeaving.glide(table, 0.5)
		table.free()
		for _i in 4:
			await get_tree().process_frame
	).is_success()
