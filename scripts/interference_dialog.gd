class_name InterferenceDialog
extends CanvasLayer
## ONE modal tableau for spending spell tokens against an enemy cast (maintainer 2026-07-22: the
## old per-token Yes/No ConfirmationDialog loop). +/- selects the token count, a live line shows
## how the spend shifts the AI's cast roll BEFORE confirming; Confirm/No resolve the await.
## Code-built (no scene), awaitable via ask(); the preview line is a pure static for tests.

var _count := 0
var _pool := 0
var _base_target := 4
var _boost := 0
var _count_label: Label = null
var _preview_label: Label = null
var _mode := "interfere"   # "interfere" (against an enemy cast) | "boost" (the player's own cast) | "spot" (markers)
var _gain := "+%d to hit"   # what the removed markers give: Precision Spotter's hits, or Piercing Spotter's AP ("spot_ap")
var _card: PromptCard = null


## PURE: the live preview line — target before/after the interference, with success odds.
static func format_preview(base_target: int, boost: int, interference: int) -> String:
	var before := AiSpell.cast_target(boost, 0, base_target)
	var after := AiSpell.cast_target(boost, interference, base_target)
	return "Cast roll: %d+ → %d+   (success %d%% → %d%%)" % [before, after,
		roundi(AiSpell.cast_success_chance(boost, 0, base_target) * 100.0),
		roundi(AiSpell.cast_success_chance(boost, interference, base_target) * 100.0)]


## PURE: the spot-marker preview (Spotter UX, maintainer 31.07.) — markers removed = +X to hit.
static func format_preview_spot(count: int, gain: String = "+%d to hit") -> String:
	return (gain + " on this volley") % count if count > 0 else "no bonus — markers stay on the target"


## PURE: the boost-side preview (spell wave F2) — the player's own cast improving with tokens.
static func format_preview_boost(base_target: int, interference: int, boost: int) -> String:
	var before := AiSpell.cast_target(0, interference, base_target)
	var after := AiSpell.cast_target(boost, interference, base_target)
	return "Cast roll: %d+ → %d+   (success %d%% → %d%%)" % [before, after,
		roundi(AiSpell.cast_success_chance(0, interference, base_target) * 100.0),
		roundi(AiSpell.cast_success_chance(boost, interference, base_target) * 100.0)]


## Modal ask: returns the number of tokens the player commits (0 = no interference).
## `spell_effect` carries the spell's exact army-book text when available; empty falls back to the name only.
func ask(caster_name: String, spell_name: String, target_label: String,
		base_target: int, boost: int, pool: int, mode: String = "interfere",
		spell_effect: String = "") -> int:
	_mode = "spot" if mode == "spot_ap" else mode
	_gain = "AP(+%d)" if mode == "spot_ap" else "+%d to hit"
	_pool = maxi(0, pool)
	_base_target = base_target
	_boost = boost
	_count = 0
	var info := ""
	var desc := spell_effect.strip_edges()
	# Rules 3.6 (EPOCH_73_V36, lead ruling D-SPELL-LOS, MOR-13): casters within 18" boost or resist whether
	# they see the caster or not; rules 3.5 asked for a line of sight and keeps its words.
	var reach := "of casters within 18\" (no sight needed)" \
		if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36 else "in 18\" line of sight"
	if _mode == "interfere":
		var head := "%s is casting %s at %s." % [caster_name, spell_name, target_label]
		if not desc.is_empty():
			head += "\n%s" % desc
		info = "%s\nSpell tokens %s: %d — each spent token gives -1 to the cast roll." % [
			head, reach, _pool]
	elif _mode == "spot":
		# Spotter UX (maintainer 31.07.): removing the target's spot markers is the ATTACKER's
		# choice, caster-points style — each removed marker is +1 to hit (or AP(+1)) this volley.
		info = "%s attacks %s.\nSpot markers on the target: %d — each removed marker gives %s this volley." % [
			caster_name, target_label, _pool, _gain % 1]
	else:
		var head := "%s casts %s at %s." % [caster_name, spell_name, target_label]
		if not desc.is_empty():
			head += "\n%s" % desc
		info = "%s\nFriendly spell tokens %s: %d — each spent token gives +1 to the cast roll." % [
			head, reach, _pool]
	# On the house card (PromptCard, maintainer D98 = a): the stepper, then the live preview line.
	var card := PromptCard.new("Enemy spell!" if _mode == "interfere" \
		else ("Spotted target!" if _mode == "spot" else "Boost your cast?"), info, "OK",
		"No interference" if _mode == "interfere" else ("Leave markers" if _mode == "spot" else "No boost"))
	card.cancel_value = 0
	_count_label = HouseStyle.label("", HouseStyle.VALUE)
	_count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	card.rows.add_child(HouseStyle.stepper([-1, 1], _count_label,
		func(delta: int) -> void: _set_count(_count + delta, card), "Count", true))
	_preview_label = HouseStyle.label("", HouseStyle.NOTE)
	_preview_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	card.rows.add_child(_preview_label)
	_set_count(mini(1, _pool), card)   # sensible default: 1 token pre-selected when available
	_card = card
	add_child(card)
	var result: int = await card.answer(0)
	_card = null
	queue_free()
	return result


## #1886: close the open dialog when the resolver cancels the pending request.
func cancel() -> void:
	if is_instance_valid(_card):
		_card.resolve(0)


func _set_count(v: int, card: PromptCard) -> void:
	_count = clampi(v, 0, _pool)
	card.ok_value = _count
	if _count_label != null:
		_count_label.text = "%d %s" % [_count, ("marker" if _count == 1 else "markers") if _mode == "spot" \
			else ("token" if _count == 1 else "tokens")]
	if _preview_label != null:
		if _mode == "interfere":
			_preview_label.text = format_preview(_base_target, _boost, _count)
		elif _mode == "spot":
			_preview_label.text = format_preview_spot(_count, _gain)
		else:
			_preview_label.text = format_preview_boost(_base_target, _boost, _count)
	var ok := card.ok_button
	if ok != null:
		if _mode == "interfere":
			ok.text = "Interfere (-%d)" % _count if _count > 0 else "Confirm (no tokens)"
		elif _mode == "spot":
			ok.text = "Remove %d (%s)" % [_count, _gain % _count] if _count > 0 else "Attack without markers"
		else:
			ok.text = "Boost (+%d)" % _count if _count > 0 else "Cast without boost"
