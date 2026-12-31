extends RefCounted
## What a player does to open an online room at a running table, without a relay.

const ArmyChoice := preload("res://scripts/hud/army_choice.gd")


## The relay is not asked: it only notes that the room was to be opened.
class QuietLobby extends InternetLobby:
	var opened: Array = []
	func host_internet_game(url: String = "", public: bool = false) -> Error:
		opened.append([url, public])
		return OK


## The host window with its first answer: Start Hosting.
static func start_hosting(main: Node) -> QuietLobby:
	var lobby := QuietLobby.new()
	main.add_child(lobby)
	main.internet_lobby = lobby
	main._on_host_pressed()
	main._net_host_popup.get_ok_button().pressed.emit()
	return lobby


static func room_opens(main: Node) -> void:
	main._on_internet_room_ready("ABCDEF")


## The question on the table, null when none is asked.
static func question(main: Node) -> PromptCard:
	for node: Node in main.get_children():
		if node is PromptCard and node.title == "Which army do you play?" and not node.is_queued_for_deletion():
			return node
	return null


## An answer of a setup question arrives at this table.
static func receive(main: Node, type: String, payload: Dictionary, from_peer: int) -> void:
	main._on_network_command(type, payload, from_peer)


static func seat_of_a_new_player(net: Node, peer: int, token: String) -> int:
	return net._resolve_slot_for_token(token, peer)


static func is_sent_away(net: Node, peer: int) -> void:
	net._on_peer_disconnected(peer)


## The host lets a player in whose game has the same version.
static func has_joined(main: Node, peer: int) -> void:
	main._on_peer_version_validated(peer)


static func is_on_the_way_back(main: Node, away: bool) -> void:
	main._is_reconnecting = away


static func votes_ready(net: Node, slot: int) -> void:
	net._host_record_ready(slot, true)


## The start has waited `since_s` seconds for the player of `slot`.
static func wait_for(net: Node, slot: int, since_s: float) -> void:
	net.seats_away[slot] = Time.get_ticks_msec() - int(since_s * 1000.0)


## What stands over the player `peer` at the table edge.
static func name_over(main: Node, peer: int) -> String:
	if not main._player_avatars.has(peer):
		main._spawn_player_avatar(peer)
	return main._player_avatars[peer]._name_label.text


## How a player who gave no name is called at `main`.
static func unnamed(peer: int, main: Node) -> String:
	main.network_manager.player_names.erase(peer)
	return main._peer_display_name(peer)


## A file picked in the Load dialog. A host who is asked which army they play takes the first one, without a frame of waiting:
## for the suites that load a game for another reason than that question.
static func load_file(main: Node, path: String) -> void:
	var takes_the_first := func(card: Node) -> void:
		if card is PromptCard and card.title == ArmyChoice.TITLE:
			card.animate = false
			card.resolve(card.ok_value)
	main.child_entered_tree.connect(takes_the_first)
	await main._on_load_file_selected(path)
	if is_instance_valid(main):
		main.child_entered_tree.disconnect(takes_the_first)


## A third person's army beside the computer at the first or second seat, from the import list `list`. Older files hold such tables; a
## new game offers the third seat to the computer only, so it does not come through the import.
static func third_army(t: SkirmishTable, list: Dictionary) -> void:
	var client := OPRApiClient.new()
	var army := client.build_army_offline(list)
	client.free()
	army.player_id = 3
	t.main.opr_army_manager.armies[3] = army
	await t.main.opr_army_manager.spawn_army(army)
	t.main.opr_army_manager.settle_spawn_drop()
	await t.runner.simulate_frames(5)
