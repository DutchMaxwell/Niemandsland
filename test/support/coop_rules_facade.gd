extends RefCounted
## Test facade for Piece 3a (C6: rules by side in BattleSim, CoreActivation, SoloController).


static func engine_enemy(main: Node, attacker: GameUnit, target: GameUnit) -> bool:
	return main._engine_enemy(attacker, target)


static func finish_activation_via_radial(main: Node, unit: GameUnit) -> void:
	await main.radial_menu_controller._toggle_activation({"game_unit": unit})


static func set_game_finished(main: Node, finished: bool) -> void:
	main._solo_game_finished = finished


static func stamp_step_ledger(state: Dictionary, plain: Dictionary, sc: SoloController) -> void:
	CoreActivation._stamp_step_ledger(state, plain, sc)


static func blast_spill_probes(main: Node, attacker: GameUnit, target: GameUnit) -> Array:
	return CoreActivation._blast_spill_probes(main, attacker, target)


static func push_probes(main: Node, unit: GameUnit) -> Array:
	return CoreActivation._push_probes(main, unit)


static func aura_casters(sc: SoloController, slot: int, caster_unit: GameUnit, exclude: GameUnit) -> Array:
	return sc._aura_casters(slot, caster_unit, exclude)


static func human_sides(main: Node) -> Array:
	var s: Script = CoreActivation
	if s.get_script_method_list().any(func(m: Dictionary) -> bool: return str(m["name"]) == "_human_sides"):
		return s.call("_human_sides", main)
	return CoreActivation.human_seats(main)


static func units_controlling(sc: SoloController, pos: Vector3, slot: int) -> int:
	return sc._units_controlling(pos, slot, null)


static func plan_casts(sc: SoloController, unit: GameUnit) -> Array:
	return sc._plan_casts(unit)


static func after_activation(main: Node) -> void:
	await main._solo_after_activation()
