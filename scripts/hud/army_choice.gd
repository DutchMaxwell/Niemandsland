extends RefCounted
## "Which army do you play?": asked of the player who hosts a table with the armies of several players, before the other
## players get their seats. The first army is preselected. What the computer plays is no choice.

const TITLE := "Which army do you play?"


## The seat the host takes with `state`, a saved or running table: the chosen army's, the only army's that a person plays, or
## Player 1's when there is none.
static func ask(main: Node, state: Dictionary) -> int:
	var armies := armies_of_people(state)
	if armies.size() < 2:
		return 1 if armies.is_empty() else armies.keys()[0]
	var card := card_for(armies)
	main.add_child(card)
	return await card.answer(1)


## The seats of the people's armies on the table of `main`.
static func seats_of_people(main: Node) -> Array:
	return armies_of_people({"solo_ai_slots": main.solo_ai_slots.keys(), "game_units": main.opr_army_manager.get_all_game_units()
			.map(func(unit: GameUnit) -> Dictionary: return {"unit_properties": unit.unit_properties})}).keys()


## Seat -> army name, "" for an army a file does not name.
static func armies_of_people(state: Dictionary) -> Dictionary:
	var names: Dictionary = state.get("army_names", {})
	var armies := {}
	for seat: Variant in names:
		armies[int(seat)] = AiLists.display_army_name(str(names[seat]))
	for unit: Dictionary in state.get("game_units", []):
		armies.get_or_add(int((unit.get("unit_properties", {}) as Dictionary).get("player_id", 0)), "")
	for seat: Variant in state.get("solo_ai_slots", []):
		armies.erase(int(seat))
	armies.erase(0)   # units nobody plays
	armies.sort()
	return armies


static func card_for(armies: Dictionary) -> PromptCard:
	var others := "The other player gets the other army." if armies.size() == 2 \
			else "The other players get the other armies in the order they join."
	var card := PromptCard.new(TITLE, others, "Play this army", "")
	var choices := {}
	var choose := func(chosen: int) -> void:
		card.ok_value = chosen
		card.cancel_value = chosen   # Esc: nothing else is on offer here
		for seat: int in choices:
			HouseStyle.set_selected(choices[seat], seat == chosen)
	for seat: int in armies:
		var text := "Player %d" % seat if str(armies[seat]).is_empty() else "Player %d: %s" % [seat, armies[seat]]
		var choice := HouseStyle.button(text, HouseStyle.SEGMENT)
		choice.clip_text = true   # a long name does not widen the card
		choice.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		choice.tooltip_text = text
		choice.pressed.connect(choose.bind(seat))
		choices[seat] = choice
		card.rows.add_child(choice)
	choose.call(armies.keys()[0])
	return card
