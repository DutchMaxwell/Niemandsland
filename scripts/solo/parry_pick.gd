class_name ParryPickCard
extends RefCounted
## The defender's Parry card: a fresh PromptCard per hit, reopening until all blocked hits are chosen.

static func ask(main: Node, attacker: String, parry: Dictionary, live: Dictionary) -> String:
	var groups: Array = parry.get("groups", [])
	var blocked := int(parry.get("blocked", 0))
	var rec: Array = parry.get("recommendation", [])
	var mark := str(parry.get("mark", ""))
	if groups.is_empty() or blocked <= 0 or rec.size() != groups.size() or mark.is_empty() or bool(live.get("over", false)):
		return ""
	var counts: Array = groups.map(func(_g: Variant) -> int: return 0)
	var left: Array = groups.map(func(g: Dictionary) -> int: return int(g.get("count", 0)))
	for done in blocked:
		var card := PromptCard.new("Parry blocks %d hit%s of %s" % [blocked, "" if blocked == 1 else "s", attacker],
			"Choose hit %d of %d\nClosing this card blocks the suggested hits." % [done + 1, blocked], "", "Block the suggested hits")
		card.name = "ParryPickCard"
		card.cancel_value = ""
		for i in groups.size():
			if int(left[i]) <= 0:
				continue
			var b := HouseStyle.button(_button_text(groups[i], int(left[i])), HouseStyle.BUTTON, HouseStyle.H_ACTION)
			b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			b.pressed.connect(func() -> void: card.resolve(i))
			card.rows.add_child(b)
		live["card"] = card
		main.add_child(card)
		var chosen: Variant = await card.answer("")
		if bool(live.get("over", false)) or not (chosen is int):
			return ""
		left[chosen] = int(left[chosen]) - 1
		counts[chosen] = int(counts[chosen]) + 1
		if not is_instance_valid(main) or not main.is_inside_tree():
			return ""
		live["card"] = null
		await PromptCard.next_frame(main)
		if not main.is_inside_tree() or bool(live.get("over", false)):
			return ""
	return "%s@%s" % [",".join(counts.map(func(n: Variant) -> String: return str(int(n)))), mark]


## The words of one group's button: sources, hits left and its rule facts.
static func _button_text(g: Dictionary, n: int) -> String:
	var facts: Array = []
	if int(g.get("ap", 0)) != 0:
		facts.append("AP %d" % int(g.get("ap", 0)))
	if int(g.get("deadly", 0)) > 0:
		facts.append("Deadly %d" % int(g.get("deadly", 0)))
	if bool(g.get("on6", false)):
		facts.append("on a 6")
	var label := "%s — %d hit%s left" % ["/".join(g.get("sources", [])), n, "" if n == 1 else "s"]
	if not facts.is_empty():
		label += " — " + ", ".join(facts)
	return label
