class_name CitedHints
## Hints that name a rules book. The table's game system can change after a hint is built (table setup, a pick at the
## table, a load, the first imported list, the host's table), so each control keeps its text, with a %s where the
## citation belongs, and is filled again on a change.

const GROUP := &"cited_hint"
const TEXT_META := &"cited_text"


static func bind(control: Control, text: String, cite: String) -> void:
	control.set_meta(TEXT_META, text)
	control.add_to_group(GROUP)
	control.tooltip_text = text % cite


static func refresh(tree: SceneTree, cite: String) -> void:
	for control: Control in tree.get_nodes_in_group(GROUP):
		control.tooltip_text = str(control.get_meta(TEXT_META)) % cite
