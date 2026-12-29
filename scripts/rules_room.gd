class_name RulesRoom
extends RefCounted
## Host-owned rules room of one online room: the people who want Automatic, by client token. A
## computer seat keeps the stored level; otherwise Automatic means everybody in the room wants it.

const AUTOMATIC: int = RulesAutomation.Level.AUTOMATIC
const MANUAL: int = RulesAutomation.Level.MANUAL

var yes: Dictionary = {}   # client token -> true


func open_room(host_token: String, host_wants: bool) -> void:
	yes.clear()
	if host_wants and not host_token.is_empty():
		yes[host_token] = true


func wants(token: String) -> bool:
	return yes.has(token)


## The level the room plays: a computer seat keeps the stored one, else Automatic only when every
## person of the room is in `yes`. A host alone who wants it plays Automatic.
func decide(room_tokens: Array, computer_in_play: bool, stored_level: int) -> int:
	if computer_in_play:
		return stored_level
	if room_tokens.is_empty():
		return MANUAL
	for token: Variant in room_tokens:
		if str(token).is_empty() or not yes.has(token):
			return MANUAL
	return AUTOMATIC
