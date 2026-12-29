extends RefCounted
## One volley of a computer unit that moves first, as the solo loop runs it: capture the activation's board, run `move`
## (the move and whatever it changes on the table), run the AI shooting body for `report`, release the board.


static func shoot(main: Node, report: Dictionary, move: Callable) -> void:
	main._solo_core_ai_h = CoreActivation.capture(main, true)
	await move.call()
	await main._run_ai_shooting(report)
	if int(main._solo_core_ai_h) != 0:
		main.solo_controller._core_node_ready().release(int(main._solo_core_ai_h))
	main._solo_core_ai_h = 0
