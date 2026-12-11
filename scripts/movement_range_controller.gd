class_name MovementRangeController
extends Node3D
## Per-model movement reach indicator: two flat, base-anchored rings showing how far a
## model may move this turn — the inner Advance band and the outer Rush/Charge band — so a
## player can eyeball reach without a ruler. Display-only (shows reach, decides/enforces
## NOTHING — it never moves the model) and LOCAL: not synced to other players and not
## written to the .nml save, exactly like the base-anchored range rings whose flat-annulus +
## base-radius + player-colour logic this reuses. Each indicator is WORLD-ANCHORED at the
## model's position when shown (NOT parented to the model), so it stays put while the player
## drags the mini toward a band edge to judge its reach — no per-frame tracking.
##
## OPR core movement (Grimdark Future / Age of Fantasy): Advance = 6", Rush/Charge = 12".
## Movement-modifying special rules adjust the bands: their +N"/-N" modifiers are read from the
## unit's imported OPR rule descriptions (props["rule_descriptions"]), so ANY such rule is picked
## up automatically — "Swift", army-specific rules, etc. — not just a hard-coded few (issue #79).
## "Fast" (+2"/+4") and "Slow" (-2"/-4") additionally fall back to constants when no description
## text is present (e.g. a rule list without the army book), so they always apply.

# === Constants ===

const INCHES_TO_METERS: float = 0.0254
const ROOT_NODE_NAME: String = "MovementRange"
## Custom minis without a player_id use this neutral colour.
const NEUTRAL_COLOR: Color = Color(0.6, 0.6, 0.65)
const DEFAULT_BASE_RADIUS_M: float = 0.016  # 32 mm base

## OPR core move distances (inches). See class doc for the OPR reference.
const OPR_ADVANCE_INCHES: int = 6
const OPR_RUSH_CHARGE_INCHES: int = 12
## OPR "Fast": +2" Advance, +4" Rush/Charge. "Slow": the same magnitudes, subtracted.
const FAST_ADVANCE_BONUS: int = 2
const FAST_RUSH_BONUS: int = 4
## OPR army-book "Rapid Rush": "+6" when using Rush actions" — Rush band only, Advance untouched.
const RAPID_RUSH_BONUS: int = 6
## OPR army-book "Quick": +2" on Advance AND Rush/Charge (the Scurry shape, unlike Fast's +2/+4).
const QUICK_BONUS: int = 2
## OPR army-book "Rapid Advance": "+4" when using Advance actions" — Advance band only.
const RAPID_ADVANCE_BONUS: int = 4

const RING_Y: float = 0.004
const RING_SEGMENTS: int = 48
const RING_BAND_M: float = 0.004  # 4 mm visible band
const ADVANCE_ALPHA: float = 0.85
const RUSH_ALPHA: float = 0.4     # outer band dimmer so the two read apart
const LABEL_FONT_SIZE: int = 20
const LABEL_PIXEL_SIZE: float = 0.001
const LABEL_OUTLINE: int = 6

# === Private variables ===

var _active: Dictionary = {}  # model_node (Node3D) -> true while its indicator is shown
var _terrain_at := Callable() # the live overlay's type-at-point query, found once by node name

# === Public: pure logic (unit-tested) ===

## Base edge radius (metres) for a unit's props — round bases use half the round size, oval
## bases the averaged radius (same approximation as the range rings); empty props → 32 mm.
## STATIC + pure (reads only `props`): the static band pass (`_grounded_in_terrain`) reads it
## for the board's per-model fallback radius.
static func base_radius_for_props(props: Dictionary) -> float:
	if props.get("base_is_oval", false) or props.get("base_is_square", false):
		var w: float = float(props.get("base_width_mm", 0))
		var d: float = float(props.get("base_depth_mm", 0))
		if w > 0.0 and d > 0.0:
			return ((w + d) / 4.0) * 0.001
	if props.has("base_size_round"):
		return (float(props["base_size_round"]) / 2.0) * 0.001
	return DEFAULT_BASE_RADIUS_M


## The Advance + Rush/Charge distances (inches) for a unit, applying every movement-modifying
## rule it effectively carries. NML-1115: the bands read the unit's rule NAMES and the mechanics
## REGISTRY only — never the imported rule TEXT. The description pass that used to run first was
## the project's whole prose-divergence engine: it out-ranked the registry wherever the two
## disagreed, it fired on rules the unit did not carry (the transitive
## `_effective_rule_descriptions` pull), it braked the CARRIER with an enemy's penalty
## (Melee Shrouding #441, Speed Debuff NML-1122), and neither the Godot-free trainer nor the Rust
## core has that text at all — so every reading it produced was a table/trainer split, and an
## upstream text edit could change what the table plays without a commit. Aura- and item-granted
## rules still reach the bands, through the STRUCTURED path (`OPRArmyManager.expand_auras_of`
## stamps the granted rule NAME into special_rules).
## Returns advance, rush and charge distances, each clamped at zero.
## STATIC + pure (reads only `props`): so callers WITHOUT a live controller instance — the Solo AI
## when no MovementRangeController is injected — resolve Fast/Slow through this ONE band source
## instead of a hardcoded 6"/12" fallback (field-test finding 1: a Slow unit moved the full 6").
## The Ethereal placement comparison below is a pure read of the stamp and the live serial; this
## function never mutates the unit.
## `applied` (DAT-16a): optional out-list that collects the carried rule names which WIDENED a band,
## in the same pass and order — callers write the rules-must-log line, never this pure function.
static func move_bands_for_props(props: Dictionary, applied: Array = []) -> Dictionary:
	var advance := OPR_ADVANCE_INCHES
	var rush := OPR_RUSH_CHARGE_INCHES
	var charge_extra := 0
	# counted tracks WHICH BAND a rule already contributed, not just the rule name, so the registry
	# pass fills exactly the band the name fallback left open (B10, test game 2).
	var counted: Dictionary = {}  # rule base name -> {"advance": bool, "rush": bool} already applied
	var reg_system := RulesRegistry.normalize_system(str(props.get("game_system", "")))
	var reg_faction := str(props.get("faction_folder", ""))
	# Swift cancels Slow by NAME ("This model may ignore the Slow rule"). The text-level negation
	# scan is gone with the description pass; the rule pair is the whole measured effect of it
	# (across both AI pools the "ignore ..." scan only ever named Regeneration, AP and Cover).
	var swift_by_name := false
	for r in props.get("special_rules", []):
		if _rule_base_name(str(r)) == "Swift":
			swift_by_name = true
			break
	for r in props.get("special_rules", []):
		var base := _rule_base_name(str(r))
		var done: Dictionary = counted.get(base, {})
		var adv_done := bool(done.get("advance", false))
		var rush_done := bool(done.get("rush", false))
		if adv_done and rush_done:
			continue
		if base == "Slow" and swift_by_name:
			counted[base] = {"advance": true, "rush": true}
			continue  # Swift cancels Slow (name-level fallback)
		if base == "Fast":
			if not adv_done:
				advance += FAST_ADVANCE_BONUS
			if not rush_done:
				rush += FAST_RUSH_BONUS
			_note_band_rule(applied, base)
			counted[base] = {"advance": true, "rush": true}
		elif base == "Slow":
			if not adv_done:
				advance -= FAST_ADVANCE_BONUS
			if not rush_done:
				rush -= FAST_RUSH_BONUS
			counted[base] = {"advance": true, "rush": true}
		elif base == "Rapid Rush":
			if not rush_done:
				rush += RAPID_RUSH_BONUS
				charge_extra -= RAPID_RUSH_BONUS
				_note_band_rule(applied, base)
			counted[base] = {"advance": true, "rush": true}
		elif base == "Quick":
			if not adv_done:
				advance += QUICK_BONUS
			if not rush_done:
				rush += QUICK_BONUS
			_note_band_rule(applied, base)
			counted[base] = {"advance": true, "rush": true}
		elif base == "Rapid Advance":
			if not adv_done:
				advance += RAPID_ADVANCE_BONUS
				_note_band_rule(applied, base)
			counted[base] = {"advance": true, "rush": true}
	# Coverage wave (2026-07-23): REGISTRY pass — data aliases of the move-band family (Scurry /
	# Highborn / Agile → Quick-style mods, Lustbound's charge half via Royal Legion, …) apply their
	# params to any band the name pass did not already cover. NML-1115: with the description pass
	# gone this and the name fallback are the ONLY band sources, so a new book rule with a band
	# modifier does nothing until the registry learns it — deliberately, and `tools/prose_gate.gd`
	# is what keeps that loss visible instead of silent.
	# NML-1121: "Teleport" joins the allowlist for Ethereal's own advance_mod/rush_mod (-6/-6, the
	# book text's "-6\" when using Advance ... -6\" when using Rush/Charge") — the real "Teleport"
	# rule's advance_bonus_in/rush_bonus_in params stay untouched (advance_mod/rush_mod default 0
	# for it, so it never rides this pass; it stays a per-activation ability bonus, solo_controller.gd).
	for r in props.get("special_rules", []):
		var base2 := _rule_base_name(str(r))
		# NML-1123: "X Aura" and the bare X the aura expansion stamps beside it are ONE rule — same-rule
		# effects don't stack (AoF/GF Advanced Rules v3.5.1 p.13) — so both share one `counted` key.
		var key2 := base2.trim_suffix(" Aura")
		var done2: Dictionary = counted.get(key2, {})
		if bool(done2.get("advance", false)) and bool(done2.get("rush", false)):
			continue
		var entry := RulesRegistry.lookup(reg_system, reg_faction, base2)
		var prim: Variant = entry.get("primitive")
		if not (prim is String) or not ["Fast", "Slow", "Quick", "Rapid Advance", "Rapid Rush", "Royal Legion", "Teleport"].has(str(prim)):
			continue
		var rp: Dictionary = entry.get("params", {})
		if int(rp.get("uses_per_game", 0)) > 0:
			continue   # once-per-game feats (Speed Feat) never ride the permanent bands
		# Rules 3.6 (MOR-19b): Ethereal's place-within-6" is optional, so the -6"/-6" band
		# penalty rides only in the activation that took the placement. The Teleport beat stamps
		# `teleport_activation` with the live activation serial; this PURE read prices the
		# penalty only while the stamp still equals that serial. Every read in the activation
		# (range preview, candidate scoring, the move) gets the same answer, and the next
		# activation's serial drops it. Nothing here mutates the unit. Below the epoch the
		# penalty stays permanently folded (today's 3.5 behaviour).
		if base2 == "Ethereal" and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
			var placed := int(props.get("teleport_activation", -1)) == AiActRecorder.activation_serial
			var trace_board: Dictionary = props.get("activation_board", {})
			if not trace_board.is_empty():
				var verdict := "not placed — no movement penalty this activation"
				if placed:
					verdict = "placed — -%d\"/-%d\" for this activation" % [
						abs(int(rp.get("advance_mod", 0))), abs(int(rp.get("rush_mod", 0)))]
				trace_board["band_trace"] = "%s: %s" % [base2, verdict]
			if not placed:
				continue
		# Grounded Speed (sweep F 2026-09-14): a terrain-gated entry (`terrain_within_in` > 0) adds
		# its mods ONLY while the unit is within that proximity of terrain AT ACTIVATION — the same
		# verdict the core answers (sim.rs grounded_speed_bonus_in) over the table's twin query
		# TerrainRules.base_in_terrain_id (named the twin at terrain.rs:597; the class "any cell
		# but NONE" is the core's terrain::is_any, answered directly — no Callable in this static
		# pass: both Callable shapes crashed Godot 4.6 at the gdUnit teardown). No board context
		# (headless callers, the recorder) reads FALSE: the condition honestly fails, printed bands.
		var in_terrain := true
		if float(rp.get("terrain_within_in", 0.0)) > 0.0:
			in_terrain = _grounded_in_terrain(props, rp, base2)
		var widened := false
		if not bool(done2.get("advance", false)) and in_terrain:
			var adv_mod := int(rp.get("advance_mod", 0))
			advance += adv_mod
			widened = widened or adv_mod > 0
		if not bool(done2.get("rush", false)) and in_terrain:
			var rush_mod := int(rp.get("rush_mod", 0))
			if bool(rp.get("charge_only", false)):
				# Rapid Charge (+ Aura), v3.5.3: "moves +4\" when using Charge actions" — the Charge band only.
				var charge_mod := int(rp.get("charge_mod", rush_mod))
				charge_extra += charge_mod
				widened = widened or charge_mod > 0
			else:
				rush += rush_mod
				charge_extra += int(rp.get("charge_mod", rush_mod)) - rush_mod
				widened = widened or rush_mod > 0 or int(rp.get("charge_mod", rush_mod)) > 0
		if widened:
			_note_band_rule(applied, base2)
		counted[key2] = {"advance": true, "rush": true}
	# NML-006: active spell tokens with movement modifiers ('+2" advance / +4" rush', once) are stamped
	# into props as "spell_move_mod" by the solo layer — read here so the AI's bands AND the human's
	# move rings shrink/grow through this ONE band source (stays pure: props in, bands out).
	var spell_mod: Dictionary = props.get("spell_move_mod", {})
	advance += int(spell_mod.get("advance", 0))
	rush += int(spell_mod.get("rush", 0))
	return {"advance": maxi(0, advance), "rush": maxi(0, rush), "charge": maxi(0, rush + charge_extra)}


## A rule's base name without its rating parenthetical: "Swift(3)" -> "Swift", "Fast" -> "Fast".
static func _rule_base_name(rule: String) -> String:
	return rule.split("(")[0].strip_edges()


## Rules-must-log (DAT-16a): the carried rule names that actually WIDENED this unit's bands —
## exactly the names the same pass used, so the log can never invent a rule or miss one.
static func move_band_rule_names_for_props(props: Dictionary) -> Array:
	var applied: Array = []
	move_bands_for_props(props, applied)
	return applied


static func _note_band_rule(applied: Array, rule_name: String) -> void:
	if not rule_name.is_empty() and not applied.has(rule_name):
		applied.append(rule_name)


## The terrain verdict for a registry entry gated on `terrain_within_in` (the Grounded Speed
## family): the MAJORITY of the unit's models — the board's activation positions, each base
## radius widened by the entry's own proximity — within ANY terrain at activation, over the
## table's own query TerrainRules.base_in_terrain_id (the twin the core mirrors, terrain.rs:597;
## the untyped class "any cell but NONE" is applied directly as TerrainRules.is_any through the
## id-rail — no Callable is constructed in this static pass: both a lambda and a static-method
## Callable here crashed Godot 4.6 with signal 11 at the gdUnit scanner teardown). A valid
## verdict is TRACED into the board dict ("band_trace": "<rule>: within 1\" of terrain ->
## +2\"/+4\"" / "…in the open -> no bonus") for the caller's rules-must-log; no board context
## reads false and stays untraced.
static func _grounded_in_terrain(props: Dictionary, rp: Dictionary, rule_name: String) -> bool:
	var board: Dictionary = props.get("activation_board", {})
	var sample_v: Variant = board.get("terrain_at")
	var sample: Callable = sample_v if sample_v is Callable else Callable()
	if not sample.is_valid():
		return false
	var positions: Array = board.get("positions", [])
	if positions.is_empty():
		return false
	var prox_m := float(rp.get("terrain_within_in", 0.0)) * INCHES_TO_METERS
	var near := 0
	var radii: Array = board.get("radii", [])
	for i in range(positions.size()):
		var radius := float(radii[i]) if i < radii.size() else base_radius_for_props(props)
		if TerrainRules.base_in_terrain_id(positions[i], radius + prox_m, sample, TerrainRules.TerrainClass.ANY):
			near += 1
	if near * 2 > positions.size():
		board["band_trace"] = "%s: within %d\" of terrain -> +%d\"/+%d\"" % [rule_name,
			int(rp.get("terrain_within_in", 0.0)), int(rp.get("advance_mod", 0)), int(rp.get("rush_mod", 0))]
		return true
	board["band_trace"] = "%s: in the open -> no bonus" % rule_name
	return false


## The Advance/Rush bands (inches) for a model NODE — resolves its effective props (base upgrade +
## movement rules + auras) then computes the bands. Public entry for callers like the movement cap.
## B10: an unresolvable node is NAMED loudly instead of silently moving at the bare 6"/12" bands.
func bands_for_model(model_node: Node3D) -> Dictionary:
	var props := _props_of(model_node)
	if props.is_empty():
		push_warning("bands_for_model: no GameUnit resolved for '%s' — bare 6\"/12\" OPR bands in effect" % model_node.name)
	return _activation_bands(model_node, props)


## E3 (EPOCH_76_MOVE_FIXES): the AI's bands for a whole unit — `nodes` are its alive models (activation start: the AI
## reads its bands before it moves), `radii` their bases. The terrain-gated verdict (Grounded Speed) then asks the
## majority of the unit, as the core does; the props come from the first node. The human's rings keep the one-node
## board of bands_for_model.
func bands_for_unit_board(nodes: Array, radii: Array) -> Dictionary:
	var props := _props_of(nodes[0])
	if props.is_empty():
		push_warning("bands_for_unit_board: no GameUnit resolved for '%s' — bare 6\"/12\" OPR bands in effect" % nodes[0].name)
	var sample := _terrain_sampler()
	if sample.is_valid():
		var positions: Array = []
		for n in nodes:
			positions.append((n as Node3D).global_position)
		props["activation_board"] = {"positions": positions, "radii": radii, "terrain_at": sample}
	var bands := move_bands_for_props(props)
	_flush_band_trace(props)
	return bands


## The bands the HUMAN sees and is capped to: bands_for_model plus Musician's +1" on every move band
## (army data 3.6 _common.json: the model and its unit move +1" on move actions) and the Bounding
## family's best D3 roll (Wolfborn: the unit may move up to D3" on activation). Kept out of
## bands_for_model itself because the AI adds the same inches on top of that call (musician_move_bonus_in,
## its own seeded Bounding roll in _act).
func ui_bands_for_model(model_node: Node3D) -> Dictionary:
	return _with_human_move_rules(bands_for_model(model_node), _game_unit_of(model_node))


static func _with_human_move_rules(bands: Dictionary, unit: GameUnit) -> Dictionary:
	return _with_bounding(_with_musician(bands, unit), unit)


## The Bounding family's best roll on every band: the player rolls the D3 by hand, so the ring and the
## strict cap show the largest reach (the AI's own reach gates price the same worst case).
static func _with_bounding(bands: Dictionary, unit: GameUnit) -> Dictionary:
	var reach := int(CoreActivation.bounding_worst_reach_in(unit))
	if reach <= 0:
		return bands
	var out := bands.duplicate()
	for k in ["advance", "rush", "charge"]:
		out[k] = int(bands.get(k, 0)) + reach
	return out


static func _with_musician(bands: Dictionary, unit: GameUnit) -> Dictionary:
	var bonus := int(SoloController.musician_move_bonus_in(unit))
	if bonus <= 0:
		return bands
	var out := bands.duplicate()
	for k in ["advance", "rush", "charge"]:
		out[k] = int(bands.get(k, 0)) + bonus
	return out


## Outer radius (metres) of a band = base edge radius + the band distance.
func band_radius_for_props(props: Dictionary, band_inches: int) -> float:
	return base_radius_for_props(props) + float(band_inches) * INCHES_TO_METERS


func color_for_props(props: Dictionary) -> Color:
	if props.has("player_id"):
		return OPRArmyManager.army_color(int(props["player_id"]), NEUTRAL_COLOR)
	return NEUTRAL_COLOR

# === Public: indicator management ===

## Toggle the movement indicator on each given model (shown ⇄ hidden), independently.
func toggle(model_nodes: Array) -> void:
	for node in model_nodes:
		if not (node is Node3D) or not is_instance_valid(node):
			continue
		if _active.has(node):
			clear(node)
		else:
			_build_indicator(node)


func is_active(model_node: Node3D) -> bool:
	return _active.has(model_node)


func clear(model_node: Node3D) -> void:
	if _active.has(model_node):
		var root = _active[model_node]
		if is_instance_valid(root):
			root.queue_free()
		_active.erase(model_node)


func clear_all() -> void:
	for node in _active.keys():
		var root = _active[node]
		if is_instance_valid(root):
			root.queue_free()
	_active.clear()


func active_count() -> int:
	return _active.size()

# === Private ===

## The band computation WITH the per-activation board context: the model's current spot
## (activation start — the rings are shown before the player drags) against the live overlay
## sampler, so a terrain-gated band rule (Grounded Speed) answers the verdict the core answers
## (sim.rs grounded_speed_bonus_in). No overlay -> no board -> the verdict honestly reads false.
func _activation_bands(model_node: Node3D, props: Dictionary) -> Dictionary:
	var sample := _terrain_sampler()
	if sample.is_valid():
		props["activation_board"] = {"positions": [model_node.global_position], "terrain_at": sample}
	var bands := move_bands_for_props(props)
	_flush_band_trace(props)
	return bands


## The verdict trace into the battle log (main's _log_rule_event — the radial-menu climb),
## then wiped so the next model's evaluation starts clean. Silent without the channel.
func _flush_band_trace(props: Dictionary) -> void:
	var board: Dictionary = props.get("activation_board", {})
	var trace := str(board.get("band_trace", ""))
	board.erase("band_trace")
	if trace.is_empty():
		return
	var unit := str(props.get("name", ""))
	var msg := trace if unit.is_empty() else "%s — %s" % [unit, trace]
	var n: Node = self
	while n != null and not n.has_method("_log_rule_event"):
		n = n.get_parent()
	if n != null:
		n._log_rule_event(BattleLog.Category.MOVEMENT, msg, false)


## The live overlay's type-at-point query, found once by node name (main owns the node; an
## injection would touch main.gd — this builder's brief leaves main.gd to its neighbours).
## Invalid without an overlay (headless/tests): the caller skips the board stamp.
func _terrain_sampler() -> Callable:
	if _terrain_at.is_valid():
		return _terrain_at
	if not is_inside_tree():
		return Callable()
	var overlay: Node = get_tree().root.find_child("TerrainOverlay", true, false)
	if overlay != null and overlay.has_method("get_terrain_at_world_position"):
		_terrain_at = Callable(overlay, "get_terrain_at_world_position")
	return _terrain_at


func _build_indicator(model_node: Node3D) -> void:
	var props := _props_of(model_node)
	var bands := _with_human_move_rules(_activation_bands(model_node, props), _game_unit_of(model_node))
	var base_color := color_for_props(props)

	var root := Node3D.new()
	root.name = ROOT_NODE_NAME
	# Draw the charge and rush bands before the advance band.
	var separate_charge := int(bands["charge"]) != int(bands["rush"])
	if separate_charge:
		_add_band(root, props, int(bands["charge"]), base_color, RUSH_ALPHA, "Charge")
	_add_band(root, props, int(bands["rush"]), base_color, RUSH_ALPHA, "Rush" if separate_charge else "Rush/Charge")
	_add_band(root, props, int(bands["advance"]), base_color, ADVANCE_ALPHA, "Advance")
	# World-anchor the rings at the model's CURRENT spot instead of parenting them to the model,
	# so they stay put while the player drags the mini toward a band edge to judge its reach.
	add_child(root)
	root.global_position = model_node.global_position
	_active[model_node] = root
	# Drop the orphaned indicator if its model is freed (e.g. table clear) while still shown.
	model_node.tree_exiting.connect(_on_model_gone.bind(model_node), CONNECT_ONE_SHOT)


func _add_band(root: Node3D, props: Dictionary, dist_inches: int, base_color: Color,
		alpha: float, tag: String) -> void:
	var outer := band_radius_for_props(props, dist_inches)
	var inner := maxf(0.001, outer - RING_BAND_M)
	var color := base_color.lightened(0.2)
	color.a = alpha

	var ring := MeshInstance3D.new()
	ring.name = "%sRing" % tag.replace("/", "")
	ring.mesh = make_flat_ring_mesh(inner, outer, RING_SEGMENTS)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.no_depth_test = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	ring.material_override = mat
	ring.position = Vector3(0, RING_Y, 0)
	root.add_child(ring)

	var label := Label3D.new()
	label.name = "%sLabel" % tag.replace("/", "")
	label.text = "%s %d\"" % [tag, dist_inches]
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.pixel_size = LABEL_PIXEL_SIZE
	label.font_size = LABEL_FONT_SIZE
	label.modulate = Color.WHITE
	label.outline_modulate = Color.BLACK
	label.outline_size = LABEL_OUTLINE
	label.position = Vector3(0, RING_Y + 0.02, outer)
	root.add_child(label)


## A shown model left the tree (e.g. table clear): drop its now-orphaned world-anchored indicator.
func _on_model_gone(model_node: Node3D) -> void:
	clear(model_node)


## A model node's unit_properties (game_unit meta, or via model_instance.unit), or {}.
func _props_of(model_node: Node3D) -> Dictionary:
	var game_unit := _game_unit_of(model_node)
	if game_unit == null or game_unit.unit_properties == null:
		return {}
	# Anchor the bands to the model's ACTUAL base: a per-model Tough upgrade enlarges it (the mesh
	# stays natural-sized, but the base — and so the measuring edge — grows).
	var effective := OPRArmyManager.effective_base_props(game_unit.unit_properties, model_tough_of(model_node))
	# Fold in aura-granted movement rules from the rest of the combined unit, so a hero's "Swift
	# Aura" (which grants Swift to the whole unit) affects every model's reach — not just the
	# hero's (#79 aura). effective_base_props already duplicated the dict, so this is non-mutating.
	effective["rule_descriptions"] = _combined_unit_rule_descriptions(
		game_unit, effective.get("rule_descriptions", {}))
	return effective


## The GameUnit a model node belongs to (via the game_unit meta, or model_instance.unit), or null.
## B10: walks UP the parents too — a nested pickable child (mount part, proxy mesh) otherwise
## resolved nothing and the caller silently fell back to the bare 6"/12" bands, losing Fast/Slow.
func _game_unit_of(model_node: Node3D) -> GameUnit:
	var n: Node = model_node
	while n != null:
		if n.has_meta("game_unit"):
			var gu = n.get_meta("game_unit")
			if gu is GameUnit:
				return gu
		if n.has_meta("model_instance"):
			var m = n.get_meta("model_instance")
			if m is ModelInstance and m.unit is GameUnit:
				return m.unit
		n = n.get_parent()
	return null


## `own` rule descriptions merged with the AURA-granted rules of the OTHER members of `game_unit`'s
## combined unit (host + attached heroes). So a hero's "Swift Aura" reaches the unit's models, and
## a unit aura reaches its hero. Non-aura members contribute nothing (a hero's personal Fast won't
## leak to the unit). Own descriptions win on a key clash.
func _combined_unit_rule_descriptions(game_unit: GameUnit, own: Dictionary) -> Dictionary:
	var host: GameUnit = game_unit
	var attached_to = game_unit.unit_properties.get("attached_to", null)
	if attached_to is GameUnit:
		host = attached_to
	var members: Array = []
	if host != game_unit:
		members.append(host)
	for hero in host.unit_properties.get("attached_heroes", []):
		if hero is GameUnit and hero != game_unit:
			members.append(hero)
	var member_data: Array = []
	for m: GameUnit in members:
		member_data.append({
			"rules": m.unit_properties.get("special_rules", []),
			"descriptions": m.unit_properties.get("rule_descriptions", {}),
		})
	return merge_aura_descriptions(own, member_data)


## Merge AURA-granted rule descriptions from combined-unit members into `own`. Each member is
## {"rules": Array, "descriptions": Dictionary}; a member contributes its descriptions only if it
## carries an aura rule. Own keys are never overwritten. Static + pure for unit testing.
static func merge_aura_descriptions(own: Dictionary, members: Array) -> Dictionary:
	var merged: Dictionary = own.duplicate()
	for m in members:
		if not _has_aura_rule(m.get("rules", [])):
			continue
		var descriptions: Dictionary = m.get("descriptions", {})
		for key in descriptions:
			if not merged.has(key):
				merged[key] = descriptions[key]
	return merged


## True if any rule name marks an aura (name contains "aura"), e.g. "Swift Aura".
static func _has_aura_rule(rules: Array) -> bool:
	for r in rules:
		if "aura" in str(r).to_lower():
			return true
	return false


## The per-model Tough value (drives the enlarged base), 0 if none.
static func model_tough_of(model_node: Node3D) -> int:
	if model_node and model_node.has_meta("model_instance"):
		var m = model_node.get_meta("model_instance")
		if m is ModelInstance and m.properties != null:
			return int(m.properties.get("tough", 0))
	return 0


## Flat ring (annulus) mesh in the XZ plane between inner and outer radius.
static func make_flat_ring_mesh(inner: float, outer: float, segments: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(segments):
		var a0 := TAU * i / segments
		var a1 := TAU * (i + 1) / segments
		var ci0 := Vector3(cos(a0) * inner, 0, sin(a0) * inner)
		var co0 := Vector3(cos(a0) * outer, 0, sin(a0) * outer)
		var ci1 := Vector3(cos(a1) * inner, 0, sin(a1) * inner)
		var co1 := Vector3(cos(a1) * outer, 0, sin(a1) * outer)
		for v in [co0, ci0, ci1, co0, ci1, co1]:
			st.set_normal(Vector3.UP)
			st.add_vertex(v)
	return st.commit()
