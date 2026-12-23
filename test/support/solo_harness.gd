class_name SoloHarness
## Test facade for a solo game on a loaded main.tscn: slots, pacing and dice modes.
##
## WHY THIS LAYER EXISTS. Suites set up a solo game by writing main.gd's private members directly
## (`solo_ai_slots`, `_ensure_solo_controller()`, `solo_controller.ai_slot`,
## `solo_controller.human_slot`, `_solo_batch`, `_solo_fast`, `_solo_auto_saves`). Every extraction
## from main.gd then breaks those tests although no behaviour changes. With this one facade, moving
## that code touches one file.
##
## These six functions are the whole interface: `controller` builds the controller without touching
## the table's seats, `start` builds it on given seats, `instant`/`fast` pick the pacing,
## `auto_saves` skips the save dialog, `auto_verb` runs a player's Auto verb. A test that needs more
## keeps that one line after `start`.


## Build the solo controller for the current table and touch nothing else: no slot set, no seat.
## Use this instead of `start` on hotseat tables (and agreed online rooms / geometry-only fixtures)
## that keep their own seats and would lose them to `start`'s slot and seat writes. Returns the
## controller `_ensure_solo_controller()` left behind — null when the table has no AI seat and is
## not engine-Automatic.
static func controller(main: Node) -> SoloController:
	main._ensure_solo_controller()
	return main.solo_controller


## Start a solo game on a loaded main scene: AI slots, the human slot, the controller ready.
## `ai_slots` are the player ids the Solo AI controls; the controller's active seat is the first AI
## slot that is not `human_slot` (the shape the suites use: `solo_ai_slots = {1: true, 2: true}`,
## `ai_slot = 2`).
static func start(main: Node, ai_slots: Array[int] = [2], human_slot := 1) -> SoloController:
	var slots: Dictionary = {}
	for slot in ai_slots:
		slots[slot] = true
	main.solo_ai_slots = slots
	main._ensure_solo_controller()
	var controller: SoloController = main.solo_controller
	if controller == null:
		return null
	var ai_slot: int = human_slot
	for slot in ai_slots:
		if slot != human_slot:
			ai_slot = slot
			break
	controller.ai_slot = ai_slot
	controller.human_slot = human_slot
	return controller


## Pin an explicit difficulty grade for `slot` across `start_game()` / `_solo_apply_difficulty()`.
static func pin_grade(main: Node, slot: int, grade: String) -> void:
	main._solo_difficulty_grades[slot] = grade
	if main.solo_controller != null:
		main.solo_controller.set_difficulty(slot, SoloDifficulty.for_grade(grade))


## Instant dice and no pacing holds (headless sweeps).
static func instant(main: Node, on := true) -> void:
	main._solo_batch = on


## Show an action explanation through the same status label as a combat outcome.
static func show_explanation(main: Node, text: String) -> void:
	main._solo_show_explain(text)


## A temporary table message in the same lane as an action explanation.
static func show_notice(main: Node, text: String) -> void:
	main._show_toast(text)


## The label of the newest plain notice (null when none was shown or it faded and freed itself).
static func notice_label(main: Node) -> Label:
	return main._plain_toast as Label if is_instance_valid(main._plain_toast) else null


static func modeled_rules_for(main: Node, unit: GameUnit) -> Array:
	return main._solo_modeled_rules_for(unit)


static func log_unmodeled_rules(main: Node, unit: GameUnit) -> void:
	main._solo_log_unmodeled_rules(unit)


## Forget which rules the once-per-session note already named, so the next call speaks again.
static func clear_unmodeled_notes(main: Node) -> void:
	main._solo_unmodeled_logged = {}


static func consume_once_mods(
	main: Node, attacker: GameUnit, defender: GameUnit, melee := false
) -> void:
	main._solo_consume_once_mods(attacker, defender, melee)


## Shorter pacing holds and no move animation.
static func fast(main: Node, on := true) -> void:
	main._solo_fast = on


## Saves roll straight to the tray without the save dialog.
static func auto_saves(main: Node, on := true) -> void:
	main._solo_auto_saves = on


## A player's Auto verb (Charge / Advance & Shoot / Rush, AiDecision.Action) of `unit` at
## `target`, as the lit click runs it.
static func auto_verb(main: Node, unit: GameUnit, verb: int, target: GameUnit) -> void:
	await main._run_player_intent(unit, verb, target)


## Click a point (metres) through the player's current Advance or Rush mode.
static func click_auto_point(main: Node, goal: Vector3) -> void:
	if main._solo_target_mode.has("auto_point"):
		await main._solo_auto_point_click(goal)


## The melee hover's terrain sight between the current unit centres.
static func centre_sight(main: Node, observer: GameUnit, target: GameUnit) -> bool:
	return main._solo_has_los(observer, target)


## The shooting target check as the player's pick asks it (shoot-target door): the rules
## core answers from the attacker's open activation, so this opens one on the CURRENT board
## (closing a stale one first: a fixture may have moved units since), asks
## main._solo_validate_target and closes it again. "" = a legal target, else the refusal.
static func target_check(main: Node, attacker: GameUnit, target: GameUnit) -> String:
	main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	var unit: GameUnit = main._solo_combat_unit(attacker)
	CoreActivation.close_session(main, unit.unit_id)
	if not CoreActivation.open_session(main, unit):
		return "fixture: no core session for %s" % unit.get_name()
	var why: String = main._solo_validate_target(unit, target, false)
	CoreActivation.close_session(main, unit.unit_id)
	return why


## The player's targeting window (shoot-target door suites): the unit it is open for
## (null = closed), and the left click a player makes on `target` through the
## handler the mouse feeds, at a canvas point the REAL pick ray resolves to `target`
## (false when no such point: a fixture failure for the caller to assert).
static func targeting_unit(main: Node) -> GameUnit:
	return main._solo_target_mode.get("unit")


## Send a pick or a cancellation through the same handler as a click on a unit.
static func targeting_input(main: Node, event: InputEvent) -> void:
	await main._solo_targeting_input(event)


static func click_target(main: Node, target: GameUnit) -> bool:
	var cam: Camera3D = main.get_viewport().get_camera_3d()
	if cam == null:
		return false
	for m in target.models:
		var node: Node3D = (m as ModelInstance).node
		if node == null or not is_instance_valid(node):
			continue
		for dy in [0.016, 0.03, 0.0]:
			var pt: Vector2 = cam.unproject_position(node.global_position + Vector3(0.0, dy, 0.0))
			if main._solo_pick_unit_at(pt) == target:
				var ev := InputEventMouseButton.new()
				ev.button_index = MOUSE_BUTTON_LEFT
				ev.pressed = true
				ev.position = pt
				ev.global_position = pt
				await main._solo_targeting_input(ev)
				return true
	return false


## A two-human table (hot-seat or an agreed online room): the turn token on `slot`, and
## whether the table is a local hot-seat Automatic one.
static func turn_to(main: Node, slot: int) -> void:
	main._apply_turn_token(slot)


static func hotseat_automatic(main: Node) -> bool:
	return main._solo_hotseat_automatic()


## No autosave writes while a suite plays (the lesson pause the scenario runs use).
static func no_autosave(main: Node) -> void:
	main._autosave_controller.set_lesson_paused(true)


## Drive a WHOLE both-AI match unattended (the arena/self-play driver) from the round-1 opener.
static func both_ai_game(main: Node, opener: int = 1) -> void:
	await main._solo_run_both_ai_game(opener)


## Whether `begin_activation` ran for `unit` (it takes the activation's wound snapshot first).
static func activation_snapshot_taken(main: Node, unit: GameUnit) -> bool:
	return main._solo_activation_wounds_start.has(main._solo_combat_unit(unit).get_instance_id())


## Announce a resolved spell into the battle log (the solo cast's own announcement).
static func announce_spell_effect(
	main: Node,
	caster: GameUnit,
	spell_name: String,
	effect: Dictionary,
	targets: Array,
	core_resolved := false
) -> void:
	main._solo_announce_spell_effect(caster, spell_name, effect, targets, core_resolved)


## Resolve a human unit's spell through the table's own cast path (it marks the core session).
static func cast(
	main: Node, caster: GameUnit, entry: Dictionary, targets: Array, member: GameUnit = null
) -> void:
	await main._run_human_cast(caster, member if member != null else caster, entry, targets)


## The player's answer to the weapon dialog, then the Fire button after the second pick.
static func choose_split(
	main: Node, att: GameUnit, first: GameUnit, names: Array, rest: Array
) -> void:
	await main._solo_attack_after_split_choice(
		att, first, false, {"split": true, "names": names, "rest": rest}
	)


static func confirm_split(main: Node) -> void:
	await main._solo_split_commit()


## A player's declared split, as the Fire! button of the split prompt runs it: `att` fires
## the `b_names` weapons at `b` and the rest at `a`.
static func split_fire(main: Node, att: GameUnit, a: GameUnit, b: GameUnit, b_names: Array) -> void:
	main._solo_target_mode = {
		"unit": att, "split_first": a, "split_second": b, "split_b_names": b_names
	}
	await main._solo_split_commit()


## A hotseat table with no turn state: the next activation of either side opens a fresh alternation.
static func fresh_hotseat_turn(main: Node) -> void:
	main._hotseat_turn = null


## The turn token as an online host's broadcast hands it over: `slot` is on turn.
static func turn_token(main: Node, slot: int) -> void:
	main._apply_turn_token(slot)


## A player's Fire! at `target`, as the target pick runs it once the target is clicked.
static func fire(main: Node, att: GameUnit, target: GameUnit) -> void:
	await main._run_human_attack(att, target, false)


static func dice_panel_rect(main: Node) -> Rect2:
	return main._dice_panel.get_global_rect()


## Show a fixed die on the same tray and leg as a core spell roll.
static func show_spell_die(main: Node, kind: String, owner: String, face: int, target: int) -> void:
	var mapping: Array = CoreActivation.CAST_KINDS[kind]
	var previous: String = main._solo_leg
	main._solo_leg = mapping[1]
	await main._solo_tray_show([face], target, owner, mapping[0])
	main._solo_leg = previous


## The tray's current roll as "count@target" (read in a `roll_finnished` handler:
## the roll's own dice and threshold).
static func tray_roll(main: Node) -> String:
	return "%d@%d" % [int(main._dice_count), int(main._success_target)]


## Close an open target pick (the Shoot / Auto verb window) without resolving it.
static func end_targeting(main: Node) -> void:
	main._solo_end_targeting()


## The autosave's lesson pause (no save prompt mid-test).
static func lesson_paused(main: Node, on := true) -> void:
	main._autosave_controller.set_lesson_paused(on)


## The table's AutosaveController, for suites that drive its gate directly.
static func autosave(main: Node) -> AutosaveController:
	return main._autosave_controller


## The guided tutorial flag; `false` keeps the deferred tutorial director from starting.
static func tutorial_mode(main: Node, on: bool) -> void:
	main._tutorial_mode = on


## The guided tutorial's end, as the director's `tutorial_finished` signal runs it.
static func tutorial_finished(main: Node, completed := true) -> void:
	main._on_tutorial_finished(completed)


## A file picked in the in-game Load dialog, as its `file_selected` signal runs it.
static func load_file(main: Node, path: String) -> void:
	await main._on_load_file_selected(path)


## The load-completed hand-off after a suite restored a saved state directly.
static func finish_load(main: Node, object_count := 0) -> void:
	main._on_load_completed(object_count)


## One AI activation, as the solo loop runs it.
static func activate_one_ai(main: Node) -> GameUnit:
	return await main._solo_activate_one_ai()


## The glide of an executed move (`last_move_paths` entries). It also stamps the round its
## units moved in.
static func glide(main: Node, move_paths: Array) -> void:
	await main._solo_animate_move(move_paths)


## One AI charge through the core's charge door, as the AI body hands it over (one-core-melee M1:
## the table's AI melee is gone): a fresh core header at the current rules epoch (a test may switch
## the epoch between charges) and the door's own board capture, released after.
static func ai_charge(main: Node, unit: GameUnit, report: Dictionary) -> bool:
	CoreActivation.reset_all(main)
	var charge_report := report.merged({"unit": unit, "action": AiDecision.Action.CHARGE}, true)
	var took: bool = await CoreActivation.run_ai_charge(main, unit, charge_report)
	CoreActivation.reset_all(main)
	return took


## one-core-cast K1: the AI body's cast slot and its one core call for an activation
## without a volley, as `_solo_activate_one_ai_body` runs them on the body's board `h`:
## the door's predicate, `_solo_ai_casts` (the probe, the casts-alone call or the table)
## and `_solo_ai_core_call`. The board is released after (a recapture's too).
## Returns {"takes", "marked", "r"}.
static func ai_cast_slot(main: Node, unit: GameUnit, report: Dictionary, h: int) -> Dictionary:
	main._solo_core_ai_h = h
	var takes: bool = CoreActivation.takes_ai_activation(main, unit, report)
	await main._solo_ai_casts(unit, report, takes)
	var out := {"takes": takes, "marked": report.has("cast_door")}
	out["r"] = await main._solo_ai_core_call(unit, report, null, [])
	release_ai_board(main, h)
	return out


## Ask on a fresh snapshot so a previous step's round stamp is visible.
static func hit_and_run_proposal(main: Node, unit: GameUnit, inches: float) -> Dictionary:
	var core: Object = main.solo_controller._core_node_ready()
	if not core.has_method("hit_and_run_proposal"):
		return {}
	var h := CoreActivation.capture(main)
	var shot: int = unit.unit_properties.get("shot_round", -1)
	var replacing := CoreActivation.replacing(unit)
	var answer: Dictionary = core.hit_and_run_proposal(h, unit.unit_id, inches, shot, replacing)
	core.release(h)
	return answer


## one-core-cast K1: releases the AI body's board `h` and, when the volley recaptured it
## (`table_paid`), the board that replaced it.
static func release_ai_board(main: Node, h: int) -> void:
	var core: Object = (main.solo_controller as SoloController)._core_node_ready()
	if main._solo_core_ai_h != h and main._solo_core_ai_h != 0:
		core.release(main._solo_core_ai_h)
	main._solo_core_ai_h = 0
	core.release(h)


## Current moving chain, in the same base format as the table coherency report.
static func regroup_start(sc: SoloController, unit: GameUnit) -> Variant:
	var core: Object = sc._core_node_ready()
	if not core.has_method("regroup_required"):
		return null
	var bases := []
	for model in sc._moving_models(unit):
		bases.append(CoherencyChecker._base_row(model))
	var query := JSON.stringify({"bases": bases}, "", false, true)
	var system := str(unit.unit_properties.get("game_system", ""))
	return core.regroup_required(query, system, AiActRecorder.rules_epoch, sc._is_regiment(unit))


## Runs `CoreActivation.probe_casts` against board `h` without tests touching `_solo_core_ai_h`.
static func probe_casts(main: Node, unit: GameUnit, report: Dictionary, h: int) -> bool:
	var prev: int = int(main._solo_core_ai_h)
	main._solo_core_ai_h = h
	var ok: bool = CoreActivation.probe_casts(main, unit, report)
	main._solo_core_ai_h = prev
	return ok


## A remote owner's answer to the owner-roll request `req` (the network's roll result).
static func owner_roll_result(main: Node, req: int, faces: Array) -> void:
	main._rpc_roll_result(req, faces)


## Release pending owner requests for a departed peer (`peer = 0` releases all).
static func release_owner_waiters(main: Node, peer: int = 0) -> void:
	main._solo_release_owner_waiters(peer)


## The AI body's own seams for one activation whose move the test made (`last_move_paths`):
## `h` (the board captured before the move) is the body's board, then the activation start
## (`_solo_ai_activation_start`: whether the core takes it, and the Surprise Attack burst) and,
## with `call`, the core's one call at `target` (null = no volley); the board is released.
## The models stand where the body puts them: on their route start at the activation start
## (`_solo_present_move_start`), on their route end (the glide) for the call.
## Returns `takes` and the report as the start left it (`start`), before the call spends keys.
static func ai_core_activation(
	main: Node,
	unit: GameUnit,
	report: Dictionary,
	h: int,
	target: GameUnit,
	shots: Array,
	call := true
) -> Dictionary:
	main._solo_core_ai_h = h
	var paths: Array = main.solo_controller.last_move_paths
	main._solo_present_move_start(paths)
	var takes: bool = await main._solo_ai_activation_start(unit, report)
	var start := report.duplicate()
	for p in paths:
		var node: Node3D = (p["model"] as ModelInstance).node
		var end: Vector3 = (p["path"] as Array)[-1]
		node.global_position = Vector3(end.x, node.global_position.y, end.z)
	if call:
		await main._solo_ai_core_call(unit, report, target, shots)
	if int(main._solo_core_ai_h) != 0:
		main.solo_controller._core_node_ready().release(int(main._solo_core_ai_h))
	main._solo_core_ai_h = 0
	return {"takes": takes, "start": start}


## The record a vs-target Mark leaves on the marked enemy, written through the living record seam
## (`_solo_record_spell_mod`) from the bearer's own registry entries: beneficiary "attackers",
## once, no live overlay. For tests of what READS a mark; where a mark may land is the core's.
static func land_vs_mark(main: Node, bearer: GameUnit, target: GameUnit) -> void:
	for e in RulesRegistry.unit_rules_of_primitive(bearer, "Utility Buff"):
		var params: Dictionary = (e as Dictionary).get("params", {})
		if not bool(params.get("vs_target", false)):
			continue
		var mark := str((e as Dictionary)["name"])
		var grant := str(params.get("grants_rule", mark.trim_suffix(" Mark")))
		var effect := {
			"grants_rule": grant if not grant.is_empty() else mark.trim_suffix(" Mark"),
			"scope": str(params.get("scope", "")),
			"beneficiary": "attackers",
			"duration": "once",
			"no_live_grant": true,
		}
		main._solo_record_spell_mod(target, mark, effect)


## The live spell records of `member` and of the host it joined (a joined hero shares its unit's
## tokens), in store order: the chain read the tests used to take from main.gd's deleted
## `_solo_mods_of_chain`.
static func chain_spell_records(main: Node, member: GameUnit) -> Array:
	var out: Array = []
	for u in [member, member.get_attached_to() if member != null else null]:
		if u != null:
			out.append_array(main._solo_spell_mods.get((u as GameUnit).get_instance_id(), []))
	return out


## The unit whose #172 wound prompt waits for a click, or null.
static func wound_prompt_unit(main: Node) -> GameUnit:
	var pick: Dictionary = main._solo_model_pick
	var waiting: bool = not pick.is_empty() and (pick["outcome"] as Array).is_empty()
	return pick["unit"] if waiting else null


## The owner's #172 wound prompt (`_solo_prompt_wound_allocation`) waiting for a click:
## click `target`'s model `index` (-1 = right-click, which ends the list).
## False when no click is waiting.
static func wound_pick(main: Node, target: GameUnit, index: int) -> bool:
	if main._solo_model_pick.is_empty():
		return false
	var outcome: Array = main._solo_model_pick["outcome"]
	if not outcome.is_empty():
		return false
	outcome.append({} if index < 0 else {"unit": target, "index": index})
	return true


## Opens the #172 wound-allocation prompt (`_solo_prompt_wound_allocation`) via the harness.
static func prompt_wound_allocation(
	main: Node, target: GameUnit, wounds: int, collect: Array
) -> int:
	return await main._solo_prompt_wound_allocation(target, wounds, collect)


## Presses the first visible Button with `label` inside the active solo deploy/prompt banner.
static func press_deploy_ui_button(main: Node, label: String) -> bool:
	if main._solo_deploy_ui == null or not is_instance_valid(main._solo_deploy_ui):
		return false
	var stack: Array = [main._solo_deploy_ui]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is Button and (node as Button).text == label:
			(node as Button).pressed.emit()
			return true
		for child in node.get_children():
			stack.append(child)
	return false


## Models that died through the seam every landing ends in (`_solo_remove_dead_models`:
## parking, Split before the last model leaves, MP sync), as `CoreActivation.land_step`
## parks the core's dead.
static func remove_dead(main: Node, unit: GameUnit, died: Array[ModelInstance], pid: int) -> void:
	await main._solo_remove_dead_models(unit, died, pid)


## The Split placement every landing ends in, from `anchor` (the last model's place).
static func split_from_last(main: Node, unit: GameUnit, anchor: ModelInstance, damage: int) -> void:
	await main._solo_split_from_last_model(unit, anchor, damage >= main._solo_unit_wounds_now(unit))


## The door's morale snapshot of a unit: its alive models with the joined heroes, and its
## wounds left.
static func morale_snapshot(main: Node, unit: GameUnit) -> Array:
	return [main._solo_combined_alive(unit), main._solo_unit_wounds_now(unit)]


## A regiment takes `wounds` more on its pool (`apply_regiment_wounds`, the seam every pooled
## edit goes through), the back row first.
static func pooled_wounds(main: Node, unit: GameUnit, wounds: int) -> void:
	var reg: Regiment = main.opr_army_manager.regiments[unit.unit_id]
	main.opr_army_manager.apply_regiment_wounds(reg, int(reg.wounds_taken) + wounds)


## One AI volley through the core, as the solo loop runs it: capture the AI activation's core
## handle, run the AI shooting body for `report`, then release the handle.
static func ai_shoot_through_core(main: Node, report: Dictionary, capture_board := true) -> void:
	main._solo_core_ai_h = CoreActivation.capture(main, true) if capture_board else 0
	await main._run_ai_shooting(report)
	if int(main._solo_core_ai_h) != 0:
		main.solo_controller._core_node_ready().release(int(main._solo_core_ai_h))
	main._solo_core_ai_h = 0


## Fire once with a fixed tray seed. The solo loop only captures a board for an eligible shooter.
static func seeded_volley(main: Node, att: GameUnit, foe: GameUnit, human: bool) -> Dictionary:
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	main.battle_log.entry_added.connect(tap)
	main.seed_tray_rng(1)
	var before := tray_rng_state(main)
	var started := true
	if human:
		started = await main.core_activation_start(att)
		if started:
			await fire(main, att, foe)
	else:
		var report := {"unit": att, "moved": false, "action": AiDecision.Action.HOLD}
		await ai_shoot_through_core(main, report, CoreActivation.is_plain(att))
	main.battle_log.entry_added.disconnect(tap)
	return {
		"started": started,
		"before": before,
		"after": tray_rng_state(main),
		"text": "\n".join(lines)
	}


## Press a movement-cap row button (ObjectManager.MovementCap) as the player's click runs it.
static func movement_cap(main: Node, mode: int) -> void:
	await main._on_movement_cap_pressed(mode)


## A player's drop of `moves` as the drop signal hands it to main
## (`ObjectManager.selection_dropped`).
static func drop(main: Node, moves: Array) -> void:
	await main._on_units_dropped(moves)


static func drop_carried(main: Node, unit: GameUnit) -> void:
	main._solo_drop_carried(unit, "shaken")


static func skip_relic_drop(main: Node) -> void:
	main._solo_relic_drop_timeout(main._solo_relic_drop_gen)


## The game's own table-size path: the table, the layout editor and the terrain
## overlay (the core's board frame) all take the size. It clears the table: call
## it before any unit.
static func table_size(main: Node, feet: Vector2) -> void:
	main._on_table_size_chosen(feet)


## Plan step 27-pre P3 / GEN-7: a drawn generated board of `seed_value` / `theme` on a 4 x 4 ft
## table, through the player's door (main.apply_generated_board): lay it before any model.
static func generated_board(main: Node, seed_value: int, theme: String) -> void:
	main.table.setup_table(Vector2(4, 4))
	var id := "ruined_town" if theme.to_lower() == "ruintown" else "tiefwerk"
	main.apply_generated_board(GeneratedBoard.resolve(id, seed_value))


## GEN-9: NACHTMAHR's guided deployment as main runs it - the core's 12" strip, the AI on
## the negative edge (it won the roll-off) - with the human side out, so the AI places every
## unit it has.
static func ai_deploys_all(main: Node, seed_value := 5) -> void:
	var feet: Vector2 = main.table.table_size
	main._solo_deploy_fsm = {
		"phase": "side",
		"winner_is_ai": true,
		"human_turn": false,
		"human_out": false,
		"objectives": [],
		"seed": seed_value,
		"w": feet.x * 0.3048,
		"d": feet.y * 0.3048,
		"human_placed": {},
		"outcome": [],
	}
	await main._solo_deploy_begin_side(true)
	await main._solo_deploy_human_out()


## GEN-1: a player's Shoot at `target` through the radial's targeting door and a left click
## from straight above its first live model (on a generated board a camera ray from the side
## meets a raised block first). Pick bodies as SkirmishTable.aim gives spawned models.
static func shoot_from_above(main: Node, att: GameUnit, target: GameUnit) -> void:
	await main.solo_begin_targeting(att, false)
	for m in target.get_alive_models():
		var n: Node3D = (m as ModelInstance).node
		if n.get_node_or_null("FtPick") == null:
			var body := StaticBody3D.new()
			body.name = "FtPick"
			body.set_meta("game_unit", target)
			var shape := CollisionShape3D.new()
			var ball := SphereShape3D.new()
			ball.radius = 0.016
			shape.shape = ball
			body.add_child(shape)
			n.add_child(body)
			body.position = Vector3(0, 0.03, 0)
	var at: Vector3 = (
		(target.get_alive_models()[0] as ModelInstance).node.global_position + Vector3(0, 0.03, 0)
	)
	var cam := main.get_viewport().get_camera_3d()
	var above := Transform3D(Basis.looking_at(Vector3.DOWN, Vector3.FORWARD), at + Vector3(0, 1, 0))
	for i in 3:  # the camera's own view tween may still run: set it again until it holds
		cam.global_transform = above
		await main.get_tree().physics_frame
	cam.global_transform = above
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = cam.unproject_position(at)
	await main._solo_targeting_input(click)


## The cast leg's before/after record (`_solo_unit_flags`): what the activation takes
## before its Dangerous test.
static func unit_flags(main: Node) -> Dictionary:
	return main._solo_unit_flags()


## The activation's hand-over of `flags` to the cast leg (`_solo_act_flags`);
## `flags_handed_over` = entries still waiting.
static func hand_over_flags(main: Node, flags: Dictionary) -> void:
	main._solo_act_flags = flags


static func flags_handed_over(main: Node) -> int:
	return main._solo_act_flags.size()


## The `pre` writer of a cast leg that started from `before` (`_solo_record_pre_leg`).
static func record_pre_leg(main: Node, before: Dictionary) -> void:
	main._solo_record_pre_leg(before)


## A spell's token on `targets`, placed as a landed cast places it.
static func place_spell_tokens(
	main: Node, spell: String, targets: Array, effect: Dictionary
) -> void:
	main._solo_place_spell_tokens(spell, targets, effect)


## A live spell record that grants `unit` `inches` of shooting reach, stamped the way
## every volley reads it.
static func grant_reach(main: Node, unit: GameUnit, inches: int) -> void:
	main._solo_spell_mods[unit.get_instance_id()] = [{"spell": "Range Buff", "range_in": inches}]
	main._solo_refresh_spell_stamps(unit)


## The AI body's own question after a Dangerous test: is the activating unit gone
## (host and joined heroes from epoch 73)?
static func unit_gone(main: Node, unit: GameUnit) -> bool:
	return main._solo_activation_unit_gone(unit)


## The AI body's cast slot alone for an activation the one call does not take (no board):
## `_solo_ai_casts`.
static func ai_casts_untaken(main: Node, unit: GameUnit, report: Dictionary) -> void:
	main._solo_core_ai_h = 0
	await main._solo_ai_casts(unit, report, false)


## Live spell / beat buff records held by `unit` on the table (`_solo_spell_mods`).
static func spell_mods_of(main: Node, unit: GameUnit) -> Array:
	return (main._solo_spell_mods.get(unit.get_instance_id(), []) as Array).duplicate(true)


## Read the reserved receiver after the same validity check the reply pump performs.
static func coordinate_hold(main: Node) -> int:
	main._solo_coordinate_hold_active()
	return main._solo_coordinate_hold_id


static func human_activation(main: Node, unit: GameUnit) -> void:
	unit.activate(main.opr_army_manager.current_round)
	await main._on_solo_human_activated(unit)


## Apply a chosen pass without pumping the next reply.
static func settle_pass(main: Node, slot: int, unit: GameUnit) -> int:
	main._solo_pass_turn(slot, unit)
	return main._solo_pending_replies


## Offer the AI a pass in the human reply loop or the arena's own alternation.
static func offer_ai_pass(main: Node, pending: int, advance: bool) -> int:
	main._solo_pending_replies = pending
	return main._solo_pending_replies if main._solo_ai_delayed_action_pass(advance) else -1


## Holds the AI seat's reply to a player's activation back, or (off) drops what is owed.
static func hold_ai_reply(main: Node, on := true) -> void:
	main._solo_ai_busy = on
	if not on:
		main._solo_pending_replies = 0


static func spell_record(main: Node, spell: String, effect: Dictionary) -> Dictionary:
	return main._solo_spell_rec(spell, effect)


## Puts a live spell record on `unit`, as a resolved cast does (`effect` = its effect dict).
static func record_spell_mod(main: Node, unit: GameUnit, spell: String, effect: Dictionary) -> void:
	main._solo_record_spell_mod(unit, spell, effect)


## Spends `unit`'s first live record of `spell`, as the core's landing does; false when there is
## none.
static func spend_spell_record(main: Node, unit: GameUnit, spell: String) -> bool:
	for rd: Dictionary in main._solo_spell_mods.get(unit.get_instance_id(), []):
		if str(rd.get("spell", "")) == spell:
			main._solo_spend_records(unit, [rd])
			return true
	return false


## The durable half of the record bookkeeping, written to the units' properties (what a save holds).
static func mirror_spell_state(main: Node) -> void:
	main._solo_mirror_spell_state()


## The other table's record list for `unit` arrives.
static func receive_spell_records(main: Node, unit: GameUnit, records: Array) -> void:
	main._on_remote_spell_mods_updated(unit, records)


## How many spell tokens the table holds on `unit`.
static func spell_token_count(main: Node, unit: GameUnit) -> int:
	var held: Array = main._solo_spell_tokens_active
	return held.filter(func(e: Dictionary) -> bool: return e["unit"] == unit).size()


static func spend_records(main: Node, unit: GameUnit, spent: Array) -> void:
	main._solo_spend_records(unit, spent)


## `unit`'s live records themselves, not a copy: for a fixture that builds a second record of one
## spell.
static func live_spell_records(main: Node, unit: GameUnit) -> Array:
	return main._solo_spell_mods.get(unit.get_instance_id(), [])


static func expire_spell_tokens(main: Node) -> void:
	main._solo_expire_spell_tokens()


## Sets `unit`'s live spell records to `records` as given (none erases them), without the
## placement seam's log.
static func set_spell_mods(main: Node, unit: GameUnit, records: Array) -> void:
	if records.is_empty():
		main._solo_spell_mods.erase(unit.get_instance_id())
	else:
		main._solo_spell_mods[unit.get_instance_id()] = records


## The weapons of `unit` and its joined heroes (`_solo_all_weapons`).
static func all_weapons(main: Node, unit: GameUnit) -> Array:
	return main._solo_all_weapons(unit)


## Whether `unit`'s action this round counts as Hold (`_solo_unit_held`).
static func unit_held(main: Node, unit: GameUnit) -> bool:
	return main._solo_unit_held(unit)


## Read one animation row through the same eligibility query as the shot recorder.
static func shot_eligibility(main: Node, shot: Dictionary, target: GameUnit) -> Dictionary:
	return main._solo_shot_eligibility(shot.member, shot.profile, shot, target, false)


## The drag lines' Indirect waiver of `attacker` against `target` (`_solo_volley_indirect`).
static func volley_indirect(
	main: Node, attacker: GameUnit, target: GameUnit, declared := -1
) -> bool:
	return main._solo_volley_indirect(attacker, target, declared)


## Clears all live spell / beat buff records on the table between isolated probes.
static func clear_spell_mods(main: Node) -> void:
	main._solo_spell_mods.clear()


## A player's melee charge at `target` through the human attack door (`auto` = engine Auto charge).
static func human_charge(main: Node, att: GameUnit, target: GameUnit, auto := false) -> void:
	await main._run_human_attack(att, target, true, auto)


## Delivers a `request_roll` RPC from `from_peer` to `main` (FakeNet online tests).
static func owner_request_roll(main: Node, rq: Dictionary, from_peer: int) -> void:
	await main._rpc_request_roll(rq, from_peer)


## Sets the remote owner request timeout in seconds (shortened in timeout tests).
static func set_owner_timeout(main: Node, seconds: float) -> void:
	main._owner_roll_timeout_s = seconds
	if main._owner_requests != null:
		main._owner_requests.timeout_s = seconds


## Re-sends pending owner requests to a rejoining peer (`peer_id`).
static func resend_owner_requests(main: Node, peer_id: int) -> void:
	main._resend_pending_owner_requests(peer_id)


## Whether a model-pick prompt (`_solo_model_pick`) is currently open on `main`.
static func model_pick_open(main: Node) -> bool:
	return not main._solo_model_pick.is_empty()


## Runs the AI body's activation-start, cast probe, beats guard, and single core call
## for a shotless casting unit on board `h` (released after): `{takes, start, marked, ran}`.
static func ai_cast_and_beats(
	main: Node,
	unit: GameUnit,
	report: Dictionary,
	h: int,
	with_beats := true,
	target: GameUnit = null,
	shots: Array = []
) -> Dictionary:
	main._solo_core_ai_h = h
	var takes: bool = await main._solo_ai_activation_start(unit, report)
	var start := report.duplicate()
	var after_casts: bool = await main._solo_ai_casts(unit, report, takes)
	if after_casts and with_beats:
		report["core_beats"] = true
	var marked := report.has("cast_door")
	var ran: bool = await main._solo_ai_core_call(unit, report, target, shots)
	release_ai_board(main, h)
	return {
		"takes": takes, "start": start, "marked": marked, "ran": ran, "after_casts": after_casts
	}


## Ask the owner with the attack context provided by the activation.
static func owner_choice(
	main: Node, unit: GameUnit, id: String, options: Array, ctx: Dictionary
) -> String:
	return await main._owner_choice(unit, id, options, CoreActivation.choice_purpose(id), 0, ctx)


## The local prompt of one owner choice (`_solo_choice_local`): "" when nobody answers.
static func choice_local(main: Node, unit: GameUnit, id: String, options: Array) -> String:
	return await main._solo_choice_local(unit, id, options)


## The model click of an open Takedown pick prompt (`_solo_model_pick_input`'s outcome).
## False while no prompt waits.
static func click_model_pick(main: Node, unit: GameUnit, index: int) -> bool:
	var pick: Dictionary = main._solo_model_pick
	if not pick.has("outcome"):
		return false
	(pick["outcome"] as Array).append({"unit": unit, "index": index})
	return true


## Representative sight height (`_solo_unit_los_height_m`) without tests touching main privates.
static func unit_los_height_m(main: Node, unit: GameUnit) -> float:
	return float(main._solo_unit_los_height_m(unit))


## Replay the completion callback without rolling another attack.
static func complete_human_attack(main: Node, unit: GameUnit) -> void:
	await main._solo_complete_human_attack(unit)


static func engine_enemy(main: Node, attacker: GameUnit, target: GameUnit) -> bool:
	return main._engine_enemy(attacker, target)


static func attack_wedges(main: Node, unit: GameUnit) -> Array:
	var controller = main.radial_menu_controller
	controller.open_menu(Vector2(400, 300), [unit.models[0].node])
	var attacks: Array = controller.radial_menu._items.filter(
		func(w): return w.id in ["solo_shoot", "solo_fight"]
	)
	controller.close_menu()
	return attacks


static func tray_rng_state(main: Node) -> int:
	return main._tray_rng.state


static func mark_regen_grant_used(main: Node, unit: GameUnit) -> void:
	main._solo_mark_regen_grant_used(unit)


## Ask the AI volley's actual per-weapon target picker with the movement report it receives.
static func volley_target(
	main: Node, unit: GameUnit, profile: Dictionary, moved: bool, declared := -1
) -> GameUnit:
	var overlay := AiTargeting.weapon_overlay(profile.get("rules", []))
	return main._solo_pick_overlay_target(
		unit,
		overlay,
		profile.range_in,
		profile,
		not moved,
		CoreActivation.indirect_hold(declared, not moved)
	)


static func spend_once_mods(
	main: Node,
	unit: GameUnit,
	roles: Array,
	melee: bool,
	keep_spell := "",
	attacking := false,
	only: Array = []
) -> void:
	main._solo_spend_once_mods(unit, roles, melee, keep_spell, attacking, only)


static func spend_once_kind(main: Node, member: GameUnit, roles: Array, keep_spell := "") -> void:
	main._solo_spend_once_kind(member, roles, keep_spell)


## Rebuild the side menu's Solo section (NACHTMAHR switches, Mission picker) from the table's seats.
static func refresh_panel(main: Node) -> void:
	main._refresh_solo_panel()


## NACHTMAHR owes the player one reply and plays it: the alternation pump runs once,
## as after a human activation.
static func ai_reply(main: Node) -> void:
	main._solo_pending_replies = 1
	await main._solo_pump()


## The open action confirmation (Next Round, End Battle …); null when none is open.
static func action_confirm(main: Node) -> PromptCard:
	var card: Variant = main._action_confirm_card
	return card as PromptCard if is_instance_valid(card) else null


## Open the online room's one-time "Play with rules automation?" prompt (layout tests).
static func ask_rules_start_question(main: Node) -> void:
	main._ask_rules_start_question()


## Deployment begins on an engine-resolved table: the skirmish auras pick before the
## first unit deploys (epoch 197).
static func aura_picks_before_deployment(main: Node) -> void:
	main._aura_picks_before_deployment()


## The roll-off result is applied on this table: `side` deploys first, and the auras pick.
static func roll_off_decided(main: Node, side: int) -> void:
	main._roll_off_decided(side)


## The other machine's answer to a roll or choice request, as the wire delivers it.
static func roll_result(main: Node, req: int, faces: Array) -> void:
	main._rpc_roll_result(req, faces)


## The HUD menu's Clear Table, confirmed.
static func clear_table(main: Node) -> void:
	main._do_clear_all()


## The board this table proposed and the other one has not answered yet.
static func new_board_asked(main: Node) -> Dictionary:
	return main._new_board_asked


static func set_new_board_asked(main: Node, record: Dictionary) -> void:
	main._new_board_asked = record


## This table proposed Automatic and waits for the other one.
static func rules_proposal_pending(main: Node) -> bool:
	return main._rules_proposal_pending


## The link is lost for good, the table stays: the failed rejoin, or leaving the online session.
static func lose_the_link(main: Node, how: String) -> void:
	if how == "rejoin fails":
		main._on_relay_reconnect_failed("room gone")
	else:
		main._end_online_session(false)
