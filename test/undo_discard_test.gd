extends GdUnitTestSuite
## Lead D15 (b): an action dropped for good — from the redo branch when a new action starts a branch, or off the end
## of the 100-step history — gets discard().


class CountingAction extends UndoManager.UndoableAction:
	var discarded := 0

	func discard() -> void:
		discarded += 1


func test_actions_dropped_from_the_redo_branch_or_the_history_are_discarded() -> void:
	var um: UndoManager = auto_free(UndoManager.new())
	add_child(um)
	var first := CountingAction.new()
	um.push(first)
	for i in UndoManager.MAX_HISTORY:
		um.push(CountingAction.new())
	assert_int(first.discarded).is_equal(1)   # pushed off the end of the history
	var undone := CountingAction.new()
	um.push(undone)
	um.undo()
	um.push(CountingAction.new())   # a new branch
	assert_int(undone.discarded).is_equal(1)
