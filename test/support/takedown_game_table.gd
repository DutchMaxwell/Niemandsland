extends RefCounted
## Shared setup of the Takedown game suites: lists from the private probe manifest (NML_PROBE_MANIFEST, army books from
## NML_ARMY_BOOKS_DIR) imported through the game's own list import, two units stood apart on the open table, every
## dice stream seeded, and one attack driven through CoreActivation with a bounded wait for the pick prompt.
## The suites own every assertion; these helpers only build and drive.
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const MANIFEST_ENV := "NML_PROBE_MANIFEST"
const NO_INPUT := "integration input NML_PROBE_MANIFEST not set (dedicated private run only)"
const PROMPT_BUDGET_MS := 20000   # the prompt waits on real-time pacing, not on frames


static func has_input() -> bool:
	return not OS.get_environment(MANIFEST_ENV).is_empty()


## Every dice stream the attack reads, whatever earlier suites left behind: the tray RNG (it feeds the core's bound
## dice stream) and the global RNG.
static func reseed(main: Node, seed_value: int) -> void:
	main.seed_tray_rng(seed_value)
	seed(seed_value)


## The manifest's carrier entry of `system` with absolute paths: {carrier_list, carrier, rule, opponent_list,
## control_list, control_shooter (""= the control list's first gunner or fighter)}; {} when none.
static func entry(system: String) -> Dictionary:
	var path := OS.get_environment(MANIFEST_ENV)
	var lists: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))["lists"]
	var dir := path.get_base_dir()
	for key: String in lists:
		var e: Dictionary = lists[key]
		if str(e.get("system", "")) == system and e.get("carrier") != null:
			return {"carrier_list": dir.path_join(key), "carrier": str(e["carrier"]), "rule": str(e["rule"]),
				"opponent_list": dir.path_join(str(e["opponent"])), "control_list": dir.path_join(str(e["control"])),
				"control_shooter": ""}
	return {}


## Imports one list file for `pid` exactly as the import button does, spawns it, and returns that side's units
## ([] when the list did not import).
static func import_list(main: Node, list_path: String, pid: int) -> Array:
	var am: OPRArmyManager = main.opr_army_manager
	var army = await am.api_client._parse_tts_api_response(FileAccess.get_file_as_string(list_path))
	if army == null:
		return []
	army.player_id = pid
	am.armies[pid] = army
	await am.spawn_army(army)
	am.settle_spawn_drop()
	return am.get_game_units_for_player(pid)


## The named unit, or with an empty name the first one-model unit with a weapon of at least `min_range_in` inches
## (0 = a melee weapon counts).
static func pick_unit(units: Array, unit_name: String, min_range_in: float) -> GameUnit:
	for u: GameUnit in units:
		if not unit_name.is_empty():
			if u.get_name() == unit_name:
				return u
			continue
		var guns: Array = (u.source_data as OPRApiClient.OPRUnit).weapons if u.source_data is OPRApiClient.OPRUnit else []
		if u.models.size() == 1 and guns.any(func(w: OPRApiClient.OPRWeapon) -> bool: return w.range_value >= min_range_in):
			return u
	return null


## The first unit of at least `n` models: a pick among several models.
static func multi_model(units: Array, n: int) -> GameUnit:
	for u: GameUnit in units:
		if u.models.size() >= n:
			return u
	return null


## Stands `a` and `b` `gap_in` inches apart on open table (b's models in a row).
static func stand(a: GameUnit, b: GameUnit, gap_in: float) -> void:
	E2EBoot.place_unit_at(a, Vector3(-0.1, 0.0, -0.15))
	E2EBoot.place_unit_at(b, Vector3(-0.13, 0.0, -0.15 + gap_in * 0.0254))


static func wounds(u: GameUnit) -> Array:
	return u.models.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0)


## Drives `intent` for `unit`; a human answers the bonus card before clicking model `pick`. `lines` is the
## suite's battle-log tap. {prompted, finished, lines (this attack's), wounds (target's), open_after, stale, steps}.
static func drive(tree: SceneTree, main: Node, unit: GameUnit, target: GameUnit, intent: Array, ai: bool, pick: int,
		lines: Array, choice_key: String, use_now := true) -> Dictionary:
	var first := lines.size()
	SoloHarness.instant(main, ai)   # a human pick waits for the click; the dice ride the seeded batch after it
	var h := CoreActivation.capture(main)
	var done := [null]
	var on_throw := func(_kind: String, _index: int) -> void:
		SoloHarness.instant(main, true)
	var go := func() -> void:
		done[0] = await CoreActivation.drive(main, h, unit, intent, ai, on_throw)
	go.call()
	var prompted := false
	var steps := []
	var until := Time.get_ticks_msec() + PROMPT_BUDGET_MS
	while Time.get_ticks_msec() < until and done[0] == null:
		if not ai:
			for card in main.get_children():
				if card is PromptCard and not card.is_queued_for_deletion() and (
						card.title.ends_with("Takedown Shot") or card.title.ends_with("Takedown Strike")):
					steps.append("card")
					card.animate = false
					card.resolve(use_now)
		if SoloHarness.model_pick_open(main):
			prompted = true
			if not ai and "pick" not in steps and SoloHarness.click_model_pick(main, target, pick):
				steps.append("pick")
		await tree.process_frame
	return {"steps": steps, "prompted": prompted, "finished": done[0] != null, "lines": lines.slice(first), "wounds": wounds(target),
		"open_after": SoloHarness.model_pick_open(main),
		"stale": not choice_key.is_empty() and CoreActivation.pending_choices(main, unit, intent).has(choice_key)}


## The lines a Takedown attack names itself in ("Takedown (<rule>): ...").
static func takedown_lines(lines: Array) -> Array:
	return lines.filter(func(l: String) -> bool: return l.begins_with("Takedown ("))
