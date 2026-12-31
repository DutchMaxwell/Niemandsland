extends SoloController
## A computer seat whose plan the test gives: its unit holds and fires at `at`, or only holds. The shot, the dice and all that follows in the
## activation run as in play.

var at: GameUnit


## Takes over seat 2 of the table `t`.
static func take_seat(t: SkirmishTable, foe: GameUnit) -> void:
	var main = t.main
	var objectives: Callable = main.solo_controller.objectives_provider
	var sc := new()
	main.add_child(sc)
	sc.setup(main.opr_army_manager, main.network_manager, main.movement_range_controller)
	main.solo_controller.queue_free()
	main.solo_controller = sc
	SoloHarness.start(main, [2], 1)
	sc.round_provider = func() -> int: return main.opr_army_manager.current_round
	sc.objectives_provider = objectives
	sc.at = foe


func _act(unit: GameUnit, _start: Dictionary = {}) -> Dictionary:
	return ActIntent.blank_report(unit).merged({"target": at, "shoot": at != null, "can_shoot": at != null, "dist_in": 12.0}, true)
