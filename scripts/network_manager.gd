extends Node
## Network Manager for Niemandsland Multiplayer
## Handles hosting, joining, and basic state synchronization

signal connected_to_server
signal connection_failed
signal server_disconnected
signal player_connected(peer_id: int)
signal player_disconnected(peer_id: int)
## A decoded application command arrived over the hand-rolled command protocol (below @rpc, survives
## reconnects). Phase 1 of the netcode replatform; handlers subscribe and dispatch by `type`.
signal command_received(type: String, payload: Variant, from_peer: int)

## Emitted on the host once a joining peer has announced a matching game version.
## main.gd gates the full-state sync on this so mismatched peers never receive state.
signal peer_version_validated(peer_id: int)
## Emitted on the host when a joining peer is refused for a game or rules version mismatch.
signal guest_refused(reason: String, guest_version: String, host_version: String)
## Emitted on a client when the host rejected us for a version mismatch.
signal version_rejected(host_version: String, my_version: String)
## Emitted on every peer when a returning identity token rebinds its canonical slot
## to a NEW transport peer_id. Consumers re-key their peer_id-keyed state old->new and
## evict-both the stale + eager presence BEFORE respawning (see main._on_peer_remapped).
signal peer_remapped(old_peer_id: int, new_peer_id: int, slot: int)
## Emitted on a guest when the host assigns/confirms our canonical slot.
signal slot_assigned(slot: int)
## Emitted on a guest after it adopts the host's full peer→slot table (bus 036 — 3+-player colour agreement).
signal slot_table_synced

# Signals for remote state updates (emitted when RPCs arrive)
signal remote_wounds_updated(model: ModelInstance)
signal remote_regiment_wounds_updated(game_unit: GameUnit)
signal remote_activation_updated(game_unit: GameUnit)
## Plan 3.3a — the online turn token arrived from the host (the side that now owns the turn).
signal turn_state_received(slot: int)
signal remote_unit_marker_updated(game_unit: GameUnit, marker_name: String, add: bool, color: Color, value: int)
signal remote_model_marker_updated(model: ModelInstance, marker_name: String, add: bool, color: Color, value: int)
signal remote_unit_marker_value_updated(game_unit: GameUnit, marker_name: String, value: int)
signal remote_model_marker_value_updated(model: ModelInstance, marker_name: String, value: int)
## NML-945 — a whole unit LEFT the table (Ambush Re-Deployment) or came back from reserve. Carries
## the reserve flag alongside the visibility: on this side the two are separate state (the model
## nodes vs. unit_properties) that nothing keeps in lockstep, so a peer deriving one from the other
## would invent an invariant the local game does not enforce.
signal remote_unit_visibility_updated(game_unit: GameUnit, is_visible: bool, in_reserve: bool)
signal remote_objective_owner_updated(index: int, owner: int)
signal remote_token_defined(token_name: String, color: Color, is_counter: bool, effect: String)
signal remote_token_edited(old_name: String, new_name: String, color: Color, effect: String)
signal remote_casts_updated(game_unit: GameUnit)
## NML-929 — a unit's full active spell/buff modifier record list changed on a peer. `records` is
## raw wire data: the receiver normalises it before installing anything.
signal remote_spell_mods_updated(game_unit: GameUnit, records: Array)
signal remote_sort_table_received(asked_by: int, sorted: bool, nr: int)
signal remote_unit_deleted(game_unit: GameUnit)
signal remote_round_advanced()
var remote_round_start_state: Dictionary = {}
var remote_turn_pending_replies: int = -1
var remote_turn_ai_took_last_activation: Variant = null

## Emitted when a player's display name becomes known/changes (peer_id -> name).
signal remote_player_name_updated(peer_id: int, player_name: String)
## Emitted on a guest when the host sends its chat message (peer_id -> text).
signal remote_chat_message(peer_id: int, text: String)

## Emitted whenever the "is any REMOTE peer currently busy (loading)?" answer flips. While
## true, the local player's object move/edit input is gated and a banner is shown. Toggling
## is local-aggregate: it fires only on the first peer to go busy and the last to go idle.
signal session_busy_changed(busy: bool)


## How often (seconds) to poll connection health
const CONNECTION_POLL_INTERVAL: float = 2.0

## ProjectSettings key holding the release version (e.g. "0.3.0-alpha").
## Both ends must match exactly or the host refuses the join.
const VERSION_SETTING: String = "application/config/version"
## Grace period (seconds) for a joining peer to announce its version before the
## host kicks it. Covers a pre-handshake (old) client that never announces.
const VERSION_HANDSHAKE_TIMEOUT: float = 8.0

## 29(b), 27.10.2026: a peer that comes back on a REUSED transport id is MID-REJOIN, not a new
## player — the relay flushed its stale RPC cache and re-added it, but the guest's own socket may
## still be connecting, so the 8 s new-player grace kicked live guests. It gets the same window its
## own reconnect loop allows before it gives up (relay_multiplayer_peer.gd RECONNECT_TIMEOUT).
const REJOIN_HANDSHAKE_TIMEOUT: float = 25.0

## Host: the version-handshake grace a peer gets. Returning (a known/reused transport id) -> the
## long rejoin window; a genuinely new peer -> the 8 s one.
static func handshake_grace(returning: bool) -> float:
	return REJOIN_HANDSHAKE_TIMEOUT if returning else VERSION_HANDSHAKE_TIMEOUT

## Sentinel for slot_to_peer: the slot is RESERVED to its token but currently has no
## live peer (the occupant dropped; a rejoin with the same token reclaims it).
const SLOT_RESERVED_PEER: int = 0

## NML-927 — the unit_properties keys that broadcast_unit_property / sync_unit_property may carry.
## unit_properties is the game's general-purpose bag: it also holds ownership (player_id), the army
## list entry, the model spec and the faction folder. A peer must never be able to write an
## ARBITRARY key into it from the wire, so both directions are gated on this list. Adding a key here
## is a deliberate act — it says "this number is rules-relevant, invisible, and both tables need it".
const SYNCABLE_UNIT_PROPERTIES: PackedStringArray = [
	"speed_debuff",  # Pending live slots and card numbers. Null clears the entire row.
	"spot_markers",     # Precision Spotter marks (int). The token on the table is a plain boolean.
	"ambush_arrived_round",  # the round a unit arrived from Ambush / Reinforcement (int): the seize lock and the arrival bonuses read it
	"mission_reserve",       # D8a mission reserve hold (bool / erased on arrival): cleared on the arriving owner's table too
	"tag_markers",      # Precision Tag marks (int) — the Spotter pool's once-per-game sister.
	"piercing_spot_markers",  # Piercing Spotter marks (int), apart from the Tag pool: an attack removes any number of them.
	"piercing_tag_markers",  # Piercing Tag / Target pool (int) — the AI answers each human on that human's machine (co-op).
	"piercing_tag_source",   # which rule placed it (String): Piercing Target's pool stands, every other tag spends.
	# Latch sweep F3: stamps a rule on one table writes and an attack resolved on the OTHER table reads (the AI answers each
	# human on that human's machine, so a unit is attacked and defended on either).
	"moved_round",                  # the round the unit last moved (int): Entrenched / Artillery read the TARGET's stamp
	"act_moved_round",              # the round the unit last moved in its OWN activation (int): the 3.6.1 not-moved rules read it
	"ravage_round",                 # the round Ravage last rolled (int; once per round)
	"regenerative_strength_round",  # the round its token dice last rolled (int; once per round)
	"reckless_ap_round",            # Reckless Piercing: the round the bearer's weapons carry AP(+1) (int)
	"retreating_strike_round",     # The round this unit spent Retreating Strike (int)
	"reckless_backfire_round",      # Reckless Piercing: the round enemies carry AP(+1) against it (int)
	"mind_control_moved_round",     # the round Mind Control last moved this unit (int; once per round)
	"hit_and_run_round", "strafe_round", "shot_round", "fought_round",
	"fired_round",                  # the round in which this member of a joined unit fired (int): his own step after a shot
	"activated_via_coordinate", "disembarked_round", "exit_move_round", "reanimated_round", "activation_started_round",
	"morale_owed",   # [round, models, wounds, seat] before the first wounds of `seat`'s open action (CoreActivation.settle_cut)
	"spawn_offered_round", "spawn_spent",   # per model and rule
	"hero_tests_morale", "versatile_pick", "versatile_pick_round",
	"spotted_round", "vs_mark_round", "piercing_spot_round", "reckless_rolled_round",
	"dash_round",                   # the round Dash last moved this unit (int; once per round)
	"start_landing",                # an Ethereal landing as the activation began, {round, from: [x, z], to: [x, z], who: [unit id]}: the two ends of its jump, in metres; who = which of a joined unit
	"bounding_roll",                # {round, in, rule}: the inches rolled at the unit's activation start this round (in: a number, or {unit id: inches})
	"dangerous_morale_pending",     # M16: {round, before: [alive, wounds], own} for the deferred Dangerous-wound morale
	"dangerous_morale_taken",       # M16: the round the activation's final Dangerous-wound morale was taken (int)
	"vengeance_markers",            # Vengeance markers on the destroyer (int): +1 to hit per marker for whoever attacks it
	"spell_move_mod",   # {advance, rush} — the NET spell movement delta the move bands read.
	"spell_range_mod",  # int — the NET spell shooting-range delta every volley/plan site reads.
	# Latch sweep F2b: the table that runs the NEXT answer / the next round start may not be the one that wrote these.
	"delayed_action_round",     # the round a Delayed Action carrier passed in (int; once per round)
	"reinforcement_due_round",  # the round a sacrificed unit's copy is due (int; null = kept)
	"reinforcement_spent",      # Reinforcement used, once per game (bool)
	"speed_feat_used_speed_feat",       # D22 (NML-984): a spent once-per-game Speed Feat (bool) —
	"speed_feat_used_speed_feat_aura",  # the other table's wheel must not offer it again.
	# MP1: the other once-per-game latches (bool), one exact key per registry rule that carries
	# `uses_per_game` - SoloController.shot_feat_flag / main._solo_ignore_feat_flag build them from
	# the rule name, so a NEW once-per-game rule of these primitives needs its key added here.
	"shot_feat_used_precision_feat",     # Shot Modifier (AoF: Ghostly / Ossified Undead)
	"shot_feat_used_piercing_feat",      # Piercing Assault (AoF: Ogres)
	"ignore_feat_used_protection_feat",  # Regeneration family (Saurians, Robot Legions, ...)
	# The AI's once-per-game door latches (bool): the AI answers each human on that human's machine (online co-op),
	# so the machine that answers the NEXT activation must see them spent.
	"piercing_tag_used",
	"precision_tag_used",
	"precision_target_used",
	"surprise_attack_used",
	# The AI's controller-side latches: the AI answers each human on that human's machine (online co-op), so the
	# machine that answers an AI unit's NEXT activation / the next round start must see what was spent.
	"second_wind_used",     # Second Wind, once per game (bool)
	"limited_used",         # names of the Limited weapons already fired (Array of String)
	"ambush_redeploy_used", # Ambush Re-Deployment, once per game (bool)
	"ambush_return_round",  # the round a re-deployed unit is due back in (int; null = spent)
	"command_picks",        # AoF: Skirmish command group: the unit ids its Banner / Musician reaches (Array of String, #3878)
	"aura_picks",           # skirmish auras: per aura rule the unit ids it reaches besides its own (Dictionary rule -> Array)
	"aura_kept",            # skirmish auras, from rules epoch 194: per fallen aura the picks that keep its grant (Dictionary rule -> Array)
	"vanguard_from",        # deployment: each model's [x, z] (metres) where a Vanguard unit was deployed; the host keeps it for a rejoin
	"mission_arrival_round",  # a roles mission reserve's winning roll (int; 0 = none): the online host rolls, the owner places
	"hand_wounds",          # [models, wounds] while a computer unit is open for removal by hand: either human may remove
	"caster_pick",          # Caster Group: [durable bearer model index, first cast attempt locked it]
]

## Latches whose key is BUILT from a rule name (one per rule), so no fixed list can name them all. Only these
## name families; anything else still has to be listed above.
const SYNCABLE_UNIT_PROPERTY_PREFIXES: PackedStringArray = [
	"storm_used_",           # Storm Attack family: storm_used_<snake_case rule>
	"takedown_bonus_used_",  # Takedown Shot / Strike bonus group: takedown_bonus_used_<rule name>
	"growth_",               # Growth Markers: growth_<snake_case rule>, the on-kill accrual (the round tick runs on both tables)
]


## Whether `key` may cross the wire as a hidden unit property (both directions are gated on this).
static func is_syncable_unit_property(key: String) -> bool:
	if SYNCABLE_UNIT_PROPERTIES.has(key):
		return true
	for prefix in SYNCABLE_UNIT_PROPERTY_PREFIXES:
		if key.begins_with(prefix):
			return true
	return false

var peer: ENetMultiplayerPeer = null
var is_host: bool = false
var connected_peers: Array[int] = []
var table_number := TableNumber.new()   # which table this room plays on; the host counts, a guest follows

## What changes the table, or asks about a unit on it. A guest that is rebuilding its table from the host's state holds
## these back, in the order they arrived: they were sent after that state was written, and what they name is not there yet.
const HELD_WHILE_REBUILDING: Array[String] = [
	"sync_model_wounds", "sync_reanimation", "sync_regiment_wounds", "sync_unit_casts", "sync_unit_activation", "sync_round_advance",
	"sync_model_marker", "sync_unit_marker", "sync_model_marker_value", "sync_unit_marker_value", "sync_spell_mods",
	"sync_token_define", "sync_token_edit", "sync_objective_owner", "_rpc_set_game_phase", "_rpc_ready_withdrawn", "_rpc_ready_taken_back",
	"sync_turn_state", "objective_edit", "objective_capture",
	"sync_table_settings", "sync_unit_property", "sync_unit_visible", "sync_unit_embark", "sync_unit_created",
	"sync_unit_delete", "clear_objects_networked", "sync_army_header", "sync_army_unit", "sync_army_complete",
	"move_object_networked", "move_objects_batch_networked", "rotate_object_networked", "rotate_objects_batch_networked",
	"sync_regiment_pose", "sync_regiment_frontage", "sync_object_visibility", "sync_object_lock", "spawn_object_networked", "sync_sort_table",
	"spawn_object_data_networked", "spawn_sandbox_terrain_networked",
	# Commands of their own, not "rpc": a question waits behind the casualties sent before it.
	"request_roll", "request_cancelled", "request_ambush_turn", "second_wind_request", "second_wind_close",
	"second_wind_spent", "activation_check", "activation_mismatch", "correct_unit_activated", "correct_joins", "sync_ai_slots",
	"redeploy_step", "ambush_placing", "aura_ready", "aura_picks", "aura_grants", "attack_finished", "attack_open",
	"coop_room_state",
	"ask_new_board", "settle_new_board",
	"rules_state",
	"_rpc_report_ready", "request_game_state"]   # only a host gets these: they wait until the army that is on its way stands
## What places a unit or parks a figure of it, and nothing that a Sort Table does not undo as well. Together with the moves and turns, which can
## also mean terrain (`_overtaken`), and with the places of a Reanimation and of an exit, whose marks of the round stay
## (`sync_reanimation`, `sync_unit_embark`).
const PLACES_A_UNIT: Array[String] = [
	"sync_regiment_pose",      # nothing else
	"sync_regiment_frontage",  # the width: the sort gives the block its width of the import
	"sync_regiment_wounds",    # wounds and picks: the sort heals
	"sync_model_wounds",       # wounds: the sort heals; the cargo of a wreck gets out: the sort empties every transport; a stain: only a picture
	"sync_move_trails"]        # nothing else: the sort clears them
const READY_VOTE := "_rpc_report_ready"
const HOSTS_CLEAR := "clear_objects_networked"
const PICKS_READY := "aura_ready"
## What names no table: presence, names and versions, who sits where, the end of a session. A full table and a clear bring
## their own number, and the report that one stands names its attempt.
const WITHOUT_A_TABLE: PackedStringArray = [
	"_rpc_announce_version", "_rpc_announce_rules_version", "_rpc_reject_version", "_rpc_reject_rules_version",
	"_rpc_assign_slot", "_rpc_remap_peer", "sync_slot_table", "sync_player_roster", "sync_player_name",
	"sync_peer_busy", "sync_peer_busy_proxy", "sync_cursor_position", "sync_camera_direction", "sync_camera_position",
	"sync_chat_message", "session_ended", "cmd_ping", "cmd_pong",
	"sync_game_state", "request_game_state", "table_stands", "clear_objects_networked", "rules_wish", "rules_state"]
var table_rebuilding := Callable()   # set by main: true while a restore of this table is in flight
var seat_held_by_ai := Callable()   # set by main: true when a seat (co-op P3) is reserved for NACHTMAHR
var seat_is_watcher := Callable()   # set by main: true when a seat watches (co-op seats > 3)
var guided_running := Callable()    # set by main: true while guided deployment owns the start transition
var file_is_loading := Callable()   # set by main: true from the start of a file's load to its end
var _newcomers := {}   # host only: peer -> token of the new players who came while a file was loading, in the order they came
var newcomer_watches := Callable()   # set by main: true once a game against the computer has begun; who comes new then takes no side
const FIRST_WATCHER_SEAT := 4
var _held_frames: Array = []   # [from_peer, envelope]
## Lists on their way to this table: seat -> the peer that sends it, from its first message until the army stands here (main
## erases it, however it ends). What that peer sends meanwhile names units nobody has built yet, so it waits, the host's
## table included.
var armies_on_their_way := {}
## Each import has its own number, given by its sender: header, units, end and the Ready of its player name it. No number: the
## army of the full table that came from the host.
var army_numbers := {}   # seat -> the import that is on its way to this table, or was the last one
var armies_here := {}    # the host's: seat -> the import that stands on its table
var _armies_out := {}    # seat -> the newest import this table has sent
var _my_army := 0        # the import this player plays with
var _table_is_owed := false   # a guest lacks an army of the host's table and has asked for the whole of it

## Peers (by id) that announced a matching version. Host-only.
var validated_peers: Dictionary = {}
var _rejoined_peers: Dictionary = {}   # peer id -> true when its token already held a seat (a rejoin, not a new player)
var _peer_rules_versions: Dictionary = {}   # peer id -> rules version it sent just before its version announce

## Remote peers (by id) that announced themselves BUSY (loading — e.g. importing an army).
## While non-empty the local player's object move/edit input is gated and a banner shows.
## Backward-tolerant: an old client never sends sync_peer_busy, so this just stays empty.
var busy_remote_peers: Dictionary = {}  # Dictionary[int, bool]
## Whether WE are currently busy (loading). The host forwards this to late joiners so a
## player who joins mid-import still sees the gate + banner.
var _local_busy: bool = false

## Display names by peer id. Host-authoritative: guests announce their own name to
## the host, the host owns the map and pushes the full roster to everyone.
var player_names: Dictionary = {}  # Dictionary[int, String]

# ===== Stable player identity (token -> slot) =====
# A SLOT is the durable identity (color, model ownership, network_id namespace all
# key off the slot, NOT the transport peer_id, which the relay re-issues on every
# guest rejoin). The host owns the authoritative maps; guests cache only their own
# assigned slot. Slots are monotonic and never recycled within a session, so an
# import-time opr_player_id stamp stays valid across a reconnect. A token's slot is
# RESERVED for the whole session (kept on disconnect) and cleared only on a genuine
# session end (disconnect_game), never on the auto-reconnect path.

## This client's stable identity token (cached from PlayerIdentity at _ready).
var _my_client_token: String = ""
## Monotonic sequence number stamped on every outgoing command (for future ack/replay).
var _command_seq: int = 0
## During a command-channel dispatch, the peer that sent it — so handlers read _get_sender()
## instead of multiplayer.get_remote_sender_id() (which only knows about @rpc traffic). 0 = not in
## a command dispatch (fall back to the @rpc sender).
var _command_sender: int = 0
var _command_slot := 0
const NO_COMMAND := 1 << 30
var _command_sorts := NO_COMMAND   # the sorts its sender had seen
## The lobby's host_paused signal is wired once, as soon as Main has it (Main builds the lobby in _ready).
var _host_pause_bound := false
## Guest side: the slot the host assigned us (0 = not yet assigned).
var _my_assigned_slot: int = 0
## Host-only: token -> canonical slot (1..N). The stable identity.
var token_to_slot: Dictionary = {}   # Dictionary[String, int]
## Host-only: slot -> the peer_id that currently occupies it (SLOT_RESERVED_PEER = vacant).
var slot_to_peer: Dictionary = {}    # Dictionary[int, int]
## peer_id -> slot (host authoritative; mirrored on guests via remap). Reverse lookup
## for disconnect handling + ownership/colour resolution.
var peer_to_slot: Dictionary = {}    # Dictionary[int, int]
## Host-only: next slot for a never-before-seen token. Monotonic; never recycled.
var host_seat := 1                   # host only: the seat of the player who hosts (see take_seat)
var armies_of_people := Callable()   # set by main: the seats whose armies on this table a person plays, in order

## Connection health tracking
var _last_connection_status: int = -1
var _poll_timer: float = 0.0
var _rpc_error_count: int = 0
var _peer_connections: Dictionary = {}   # peer_id -> attempt serial; a timer keeps its own
var _next_connection: int = 0


func _ready() -> void:
	# Connect multiplayer signals
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	# Stable identity token, generated once per install and persisted (see PlayerIdentity).
	_my_client_token = PlayerIdentity.get_or_create_client_token()


func _process(delta: float) -> void:
	_bind_host_pause()
	_hand_out_held()
	var mp = multiplayer.multiplayer_peer
	if not mp or not mp is MultiplayerPeer or mp is OfflineMultiplayerPeer:
		return   # the engine's default offline peer reports CONNECTED — nothing to watch in singleplayer

	_poll_timer += delta
	if _poll_timer < CONNECTION_POLL_INTERVAL:
		return
	_poll_timer = 0.0

	var status = mp.get_connection_status()
	if status != _last_connection_status:
		var status_name = _connection_status_name(status)
		var old_name = _connection_status_name(_last_connection_status)
		push_warning("[Network] Connection status changed: %s -> %s" % [old_name, status_name])
		_last_connection_status = status

		if status == MultiplayerPeer.CONNECTION_DISCONNECTED:
			push_warning("[Network] Peer reports DISCONNECTED (rpc_errors=%d, peers=%s)" % [_rpc_error_count, str(connected_peers)])
			_notify_link_lost()


func _connection_status_name(status: int) -> String:
	match status:
		MultiplayerPeer.CONNECTION_DISCONNECTED: return "DISCONNECTED"
		MultiplayerPeer.CONNECTION_CONNECTING: return "CONNECTING"
		MultiplayerPeer.CONNECTION_CONNECTED: return "CONNECTED"
		_: return "UNKNOWN(%d)" % status


## Disconnect from the current game
func disconnect_game() -> void:
	print("[Network] disconnect_game() called (rpc_errors=%d)" % _rpc_error_count)
	drop_held_frames()
	var was_guest: bool = not is_host and table_number.known()
	if peer:
		peer.close()
		peer = null

	multiplayer.multiplayer_peer = null
	is_host = false
	connected_peers.clear()
	validated_peers.clear()
	_peer_connections.clear()
	_clear_all_busy_peers()
	reset_ready_state()  # deployment-ready flags belong to the session that just ended
	seats_away.clear()
	player_names.clear()
	# Genuine session end (NOT the auto-reconnect path, which goes through
	# internet_lobby.reconnect_to_room and never calls this): drop all identity maps so
	# a brand-new session starts clean and the host is Player 1 again.
	token_to_slot.clear()
	slot_to_peer.clear()
	peer_to_slot.clear()
	host_seat = 1
	_my_assigned_slot = 0
	table_number.leave_room()
	_last_connection_status = -1
	# A mid-game creation whose build was abandoned by the drop would otherwise keep its unit_id
	# flagged forever and refuse the same unit after a re-sync (same reason save_manager has
	# reset_restore_lock).
	_units_created_in_flight.clear()
	print("[Network] === DISCONNECTED ===")
	if was_guest:
		left_as_guest.emit()
	_notify_link_lost()


## Validate that the peer is still connected before sending an RPC.
## Returns false and logs a warning if the connection is no longer usable.
## Uses multiplayer.multiplayer_peer (not the local `peer` var) so it works
## for both ENet (LAN) and RelayMultiplayerPeer (internet) connections.
func _validate_rpc_ready(context: String = "") -> bool:
	var mp = multiplayer.multiplayer_peer
	if not mp or not mp is MultiplayerPeer:
		_rpc_error_count += 1
		if _rpc_error_count <= 5 or _rpc_error_count % 50 == 0:
			push_warning("[Network] RPC blocked (%s): no multiplayer peer (error #%d)" % [context, _rpc_error_count])
		return false

	var status = mp.get_connection_status()
	if status != MultiplayerPeer.CONNECTION_CONNECTED:
		_rpc_error_count += 1
		if _rpc_error_count <= 5 or _rpc_error_count % 50 == 0:
			push_warning("[Network] RPC blocked (%s): status=%s (error #%d)" % [context, _connection_status_name(status), _rpc_error_count])
		return false

	return true


## Check if we're currently in a multiplayer session (works for ENet and Relay).
## NOT the engine's default OfflineMultiplayerPeer: it reports CONNECTED, so pure singleplayer counted
## as an active MP session — the ownership guard then locked "foreign" armies (a second local army could
## not be moved, and the Solo field test could not move the AI's player-2 units) and is_server() granted
## a phantom host slot.
func is_multiplayer_active() -> bool:
	if not is_inside_tree() or multiplayer == null:   # outside the tree (a quit frees the children before main's _exit_tree): no session
		return false
	var mp = multiplayer.multiplayer_peer
	if mp == null or mp is OfflineMultiplayerPeer:
		return false
	return mp is MultiplayerPeer and mp.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


## Whether the table here is the host's: true at a guest, also while its link is down and it is on the way back.
func follows_a_host() -> bool:
	return not is_host and (is_multiplayer_active() or table_number.known())


## Get our peer ID
func get_my_peer_id() -> int:
	if not is_inside_tree() or multiplayer == null:
		return 0
	if multiplayer.multiplayer_peer:
		return multiplayer.get_unique_id()
	return 0


## The stable player slot/identity for THIS client — color, model ownership and the
## army-import default key off THIS, not the raw transport peer_id (the relay re-issues
## a fresh peer id on every guest rejoin). The host returns its own seat; a guest returns
## its host-assigned slot. In an ACTIVE session before the slot is assigned it returns
## 0 (NOT the raw peer id) so callers can detect "pending" — the ownership gate fails
## open on 0, and slot-dependent user actions (army import) await assignment. Outside
## multiplayer (single-player) it falls back to the peer id, preserving prior behaviour.
func get_my_player_slot() -> int:
	if multiplayer == null or not multiplayer.has_multiplayer_peer():
		return 0
	if multiplayer.is_server():
		return host_seat
	if _my_assigned_slot > 0:
		return _my_assigned_slot
	if is_multiplayer_active():
		return 0  # slot assignment pending
	return get_my_peer_id()


## The canonical slot a given transport peer currently occupies (falls back to the
## peer id when unmapped, e.g. single-player or a pre-handshake peer).
func slot_for_peer(peer_id: int) -> int:
	return int(peer_to_slot.get(peer_id, peer_id))


## Host: the stable token reserved for `slot`, or "" when the seat has no token (anonymous).
func token_for_slot(slot: int) -> String:
	for token: Variant in token_to_slot:
		if int(token_to_slot[token]) == slot:
			return str(token)
	return ""


## Host: claim our seat (idempotent — also called on a rehost to restore our binding).
func seed_host_identity() -> void:
	if not _is_session_host():
		return
	var host_peer := get_my_peer_id()  # 1
	token_to_slot[_my_client_token] = host_seat
	slot_to_peer[host_seat] = host_peer
	peer_to_slot[host_peer] = host_seat
	table_number.open_room()


## Host only: sits down at `seat`, the army the host plays on a table that holds the armies of several players. Whoever has
## that seat, at the table or away, gets the one the host leaves; then everybody whose seat has no army of a person gets one
## that is free.
func take_seat(seat: int) -> void:
	var before := peer_to_slot.duplicate()
	_swap_seats(host_seat, seat)
	host_seat = seat
	for other: int in slot_to_peer.keys():   # in the order they came
		if other != host_seat and _free_army() > 0 and not armies_of_people.call().has(other):
			_swap_seats(other, _free_army())
	seed_host_identity()
	for away: int in seats_away:   # the start waits for the same player, also at another seat
		_wait_for_seat(away)
	reset_ready_state()
	for peer: int in peer_to_slot:
		if peer != get_my_peer_id() and peer_to_slot[peer] != before.get(peer):
			_remote_call("_rpc_assign_slot", [peer_to_slot[peer]], peer)
	_remote_call("sync_slot_table", [peer_to_slot], 0)
	slot_table_synced.emit()


func _swap_seats(one: int, two: int) -> void:
	var swapped := {one: two, two: one}
	for seat_of: Dictionary in [token_to_slot, peer_to_slot]:
		for player: Variant in seat_of:
			seat_of[player] = swapped.get(seat_of[player], seat_of[player])
	for by_seat: Dictionary in [slot_to_peer, seats_away]:
		var old := by_seat.duplicate()
		by_seat.clear()
		for seat: int in old:
			by_seat[swapped.get(seat, seat)] = old[seat]


## The first army of a person that nobody plays, 0 = none.
func _free_army() -> int:
	for army: int in armies_of_people.call() if armies_of_people.is_valid() else []:
		if army != host_seat and not slot_to_peer.has(army):
			return army
	return 0


## Signal handlers
func _on_peer_connected(id: int) -> void:
	# Dedup: a relay host-rehost replay re-emits peer_connected for guests that
	# never left. Appending twice would put a phantom duplicate in connected_peers
	# (and the roster) — keep it a set (RC2).
	_bind_command_channel()  # host: bind the command stream when a peer appears
	var already := connected_peers.has(id)
	print("[Network] Player connected: Peer ID %d (total peers: %d, dup=%s)" % [id, connected_peers.size() + (0 if already else 1), already])
	if not already:
		connected_peers.append(id)
		player_names.erase(id)
	_peer_connections.erase(id)
	_newcomers.erase(id)   # a new connection has announced nothing yet
	_next_connection += 1
	_peer_connections[id] = _next_connection
	player_connected.emit(id)
	# State sync is handled by main.gd via the player_connected signal — but only
	# after the version handshake. Arm the grace-period kick for a connect of an
	# unvalidated peer: a validated guest gets no timer, so a rehost replay cannot
	# kick it (RC6). 29(b): a REUSED transport id is a returning player whose
	# socket is still mid-rejoin — it gets the long window.
	if multiplayer.is_server() and not is_peer_validated(id):
		var mp: MultiplayerPeer = multiplayer.multiplayer_peer
		var returning: bool = mp != null and mp.has_method("is_known_peer") \
			and bool(mp.call("is_known_peer", id))
		get_tree().create_timer(handshake_grace(returning)).timeout.connect(
			enforce_version_handshake_timeout.bind(id, _connection_guard(id)))


func _on_peer_disconnected(id: int) -> void:
	if id == HOST_PEER_ID:
		cancel_army_replacement()
	connected_peers.erase(id)   # first: an unknown id once logged "remaining peers: -1"
	push_warning("[Network] Player disconnected: Peer ID %d (remaining peers: %d, rpc_errors=%d)" % [id, connected_peers.size(), _rpc_error_count])
	validated_peers.erase(id)
	_newcomers.erase(id)
	_peer_connections.erase(id)
	table_number.lost(id)
	player_names.erase(id)   # a name belongs to this peer number, and the number is gone
	# Release the live transport binding and mark the seat away BEFORE clearing busy, so a
	# synchronous session_busy_changed(false) listener sees seats_away already populated.
	if peer_to_slot.has(id):
		var slot: int = peer_to_slot[id]
		if int(slot_to_peer.get(slot, SLOT_RESERVED_PEER)) == id:
			slot_to_peer[slot] = SLOT_RESERVED_PEER  # vacant, still reserved to its token
			peer_to_slot.erase(id)
			_wait_for_seat(slot)
			if _is_session_host():
				_remote_call("sync_slot_table", [peer_to_slot], 0)
	# What they held in the hand goes back, and what still waits here of it is not shown any more: no release follows. Their drops stay.
	_held_frames = _held_frames.filter(func(f: Array) -> bool: return f[0] != id or not _is_preview(f[1]))
	# Failsafe: a peer that crashed/dropped mid-load must not freeze the table forever.
	# Clear its busy flag (fires session_busy_changed if it was the last busy peer).
	_set_remote_peer_busy(id, false)
	var om := _object_manager()
	if om != null and om.has_method("restore_remote_previews"):
		om.restore_remote_previews(id)
	player_disconnected.emit(id)


func _on_connected_to_server() -> void:
	_last_connection_status = MultiplayerPeer.CONNECTION_CONNECTED
	_bind_command_channel()  # guest: command stream is live as soon as the transport is
	print("[Network] === CONNECTED TO SERVER ===")
	print("[Network] My Peer ID: %d" % multiplayer.get_unique_id())
	connected_to_server.emit()


func _on_connection_failed() -> void:
	push_warning("[Network] === CONNECTION FAILED === (rpc_errors=%d)" % _rpc_error_count)
	peer = null
	multiplayer.multiplayer_peer = null
	_last_connection_status = -1
	_peer_connections.clear()
	_notify_link_lost()
	connection_failed.emit()


func _on_server_disconnected() -> void:
	cancel_army_replacement()
	push_warning("[Network] === SERVER DISCONNECTED === (rpc_errors=%d, was_host=%s)" % [_rpc_error_count, is_host])
	var was_guest: bool = not is_host and table_number.known()
	peer = null
	multiplayer.multiplayer_peer = null
	is_host = false
	connected_peers.clear()
	_peer_connections.clear()
	_clear_all_busy_peers()
	_last_connection_status = -1
	table_number.leave_room()
	if was_guest:
		left_as_guest.emit()
	_notify_link_lost()
	server_disconnected.emit()


## The ObjectManager of this table, also when this manager is a bare test instance outside the tree.
func _object_manager() -> Node:
	if is_inside_tree():
		var om := get_node_or_null("/root/Main/ObjectManager")
		if om != null:
			return om
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null("Main/ObjectManager") if tree != null else null


## A paused host or a lost link: held figures go back, no drag stays in the air.
func _notify_link_lost() -> void:
	var om := _object_manager()
	if om != null and om.has_method("on_link_lost"):
		om.on_link_lost()


func _bind_host_pause() -> void:
	if _host_pause_bound or not is_inside_tree():
		return
	var main := get_node_or_null("/root/Main")
	if main == null:
		return
	var lobby = main.get("internet_lobby")
	if lobby != null and lobby.has_signal("host_paused"):
		lobby.host_paused.connect(_on_host_paused)
		_host_pause_bound = true


func _on_host_paused() -> void:
	_notify_link_lost()


# =============================================================================
# Version handshake
# =============================================================================
# Both ends must run the same release. On join the client announces its version
# to the host; the host rejects a mismatch (and a silent/old client after a
# timeout) so a 0.3.0 player can never share a table with a 0.3.1 player.

## The release string both ends compare (from project.godot config/version).
func get_game_version() -> String:
	return str(ProjectSettings.get_setting(VERSION_SETTING, "unknown"))


## The rules version this build plays (the gf rule map's core_version). Both ends must agree on
## major.minor; the patch digit may differ.
func get_rules_version() -> String:
	return OPRApiClient.rules_core_version("gf")


## Whether a joining peer has passed the version handshake. Host-only.
func is_peer_validated(id: int) -> bool:
	return validated_peers.get(id, false)


# === Command protocol (Phase 1 — below @rpc, reconnect-safe) ===

## Idempotently connect to the relay peer's channel-1 command stream. Called from the connect
## handlers (both roles) + send_command, so the channel is live whenever a session is.
func _bind_command_channel() -> void:
	if not is_inside_tree() or multiplayer == null:
		return
	var mp: MultiplayerPeer = multiplayer.multiplayer_peer
	if mp and mp.has_signal("command_received") and not mp.command_received.is_connected(_on_raw_command):
		mp.command_received.connect(_on_raw_command)


## Send an application command to `target_peer` (0 = broadcast to all other peers in the room).
## Routes over the relay's channel-1 frames, entirely below @rpc — no path-cache, survives a
## reconnect. Returns false if no relay transport is active. Payload must be plain Variant data.
func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
	if not is_inside_tree() or multiplayer == null:
		return false
	var mp: MultiplayerPeer = multiplayer.multiplayer_peer
	if mp == null or not mp.has_method("send_command"):
		return false
	_bind_command_channel()
	_command_seq += 1
	return mp.send_command(target_peer, MPCommand.encode(type, _command_seq, payload, number_for(type, payload))) == OK


## The number a command carries: the table it is written for, or [] for what names none.
func number_for(type: String, payload: Variant) -> Array:
	return [] if WITHOUT_A_TABLE.has(_name_of({"t": type, "p": payload})) else table_number.stamp()


## Send a former-@rpc call over the command channel: `method` invoked remotely with `args`.
## target_peer 0 = broadcast to all other peers (== @rpc call_remote); a peer id == @rpc rpc_id.
## This is how Phase 2 moves game messaging below the path-cache without rewriting each handler body.
func _remote_call(method: String, args: Array, target_peer: int = 0) -> void:
	send_command("rpc", {"m": method, "a": args}, target_peer if target_peer != 0 else _only_to)


var _only_to := 0

## Everything `sends` tells the room goes to the table of `peer` alone.
func to_one(peer: int, sends: Callable) -> void:
	_only_to = peer
	sends.call()
	_only_to = 0


## The @rpc-equivalent sender for a handler: the command sender during a command dispatch, else the
## @rpc remote sender (so handlers work whether invoked via the command channel or legacy @rpc).
func _get_sender() -> int:
	if _command_sender != 0:
		return _command_sender
	if not is_inside_tree() or multiplayer == null:
		return 0
	return multiplayer.get_remote_sender_id()


## The host's transport peer id. The relay stamps the true sender on every frame, so a guest
## cannot claim it.
const HOST_PEER_ID: int = 1

## Command-channel allow-list: the ONLY handler names a "rpc" frame may invoke, split by who may
## send them. The @rpc annotations are never enforced on this channel (nothing calls .rpc()), so
## this table is the one statement of authority. Host-only = the former @rpc("authority")
## handlers. Any name outside both lists, inherited engine methods included, is dropped.
## Keep in step with every _remote_call("...") in this file; test/network_command_channel_test.gd
## checks the table against the sends.
const HOST_ONLY_HANDLERS: PackedStringArray = [
	"_rpc_reject_version",
	"_rpc_reject_rules_version",
	"_rpc_assign_slot",
	"_rpc_remap_peer",
	"sync_peer_busy_proxy",
	"sync_player_roster",
	"sync_slot_table",
	"_rpc_set_game_phase",
	"_rpc_ready_withdrawn",
	"_rpc_ready_taken_back",
	"clear_objects_networked",
	"spawn_sandbox_terrain_networked",
]
const ANY_PEER_HANDLERS: PackedStringArray = [
	"_rpc_announce_version",
	"_rpc_announce_rules_version",
	"spawn_object_networked",
	"pin_ruler_networked",
	"clear_ruler_networked",
	"clear_rulers_by_owner_networked",
	"clear_all_rulers_networked",
	"sync_move_trails",
	"sync_move_trails_undo",
	"move_object_networked",
	"move_objects_batch_networked",
	"sync_move_log",
	"sync_log_event",
	"sync_sort_table",
	"sync_round_advance",
	"sync_turn_state",
	"sync_unit_activation",
	"sync_model_wounds",
	"sync_reanimation",
	"sync_regiment_frontage",
	"sync_regiment_wounds",
	"sync_regiment_pose",
	"sync_model_marker",
	"sync_unit_marker",
	"sync_model_marker_value",
	"sync_unit_marker_value",
	"sync_unit_visible",
	"sync_unit_property",
	"sync_spell_mods",
	"sync_objective_owner",
	"sync_token_define",
	"sync_token_edit",
	"sync_unit_casts",
	"sync_unit_delete",
	"rotate_object_networked",
	"rotate_objects_batch_networked",
	"sync_cursor_position",
	"sync_camera_direction",
	"sync_dice_roll",
	"sync_dice_composition",
	"sync_dice_color_tag",
	"sync_peer_busy",
	"sync_player_name",
	"sync_chat_message",
	"sync_table_settings",
	"_rpc_report_ready",
	"spawn_object_data_networked",
	"sync_object_visibility",
	"sync_object_lock",
	"sync_army_header",
	"sync_army_unit",
	"sync_army_complete",
	"sync_unit_created",
	"sync_camera_position",
	"sync_unit_embark",
]
## Main-owned command types (forwarded via command_received) that only the host may send:
## main._rpc_sync_game_state is @rpc("authority") and rebuilds the receiver's whole table.
const HOST_ONLY_COMMAND_TYPES: PackedStringArray = ["sync_game_state", "roll_off_result", "roll_off_die", "rules_state"]


## Validate one "rpc" frame: the handler must be allow-listed, and host-only handlers must come
## from the host. Every dropped frame logs one line.
func _command_allowed(method: String, from_peer: int) -> bool:
	if HOST_ONLY_HANDLERS.has(method):
		if from_peer != HOST_PEER_ID:
			push_warning("[Network] Dropped host-only command '%s' from peer %d" % [method, from_peer])
			return false
		return true
	if ANY_PEER_HANDLERS.has(method):
		return true
	push_warning("[Network] Dropped command from peer %d: '%s' is not a command handler" % [from_peer, method])
	return false


func _table_is_rebuilding() -> bool:
	return table_rebuilding.is_valid() and bool(table_rebuilding.call())


## A newer state, or a link drop that frees the restore lock on a half-built table: what was held is not run any more.
## `keep_armies`: another guest's army still on its way is in no state of the host yet, so a newer state keeps it, and what
## another guest sent from a table that is only now arriving here. Who waited for the end of a load announces themselves again when the
## room stands again.
func drop_held_frames(keep_armies := false, drop_armies := false, refused: Dictionary = {}) -> void:
	cancel_army_replacement()
	_newcomers.clear()
	_my_army = 0   # the host's table comes, or has come
	_set_table_is_owed(false)
	_held_frames = _held_frames.filter(func(f: Array) -> bool: return keep_armies and f[0] != HOST_PEER_ID and (_place_of(f[1]) == 1 or _is_army_frame(f[1])) and not _army_frame_dropped(f[1], drop_armies, refused))


func _army_frame_dropped(env: Dictionary, drop_armies: bool, refused: Dictionary) -> bool:
	if not _is_army_frame(env):
		return false
	if drop_armies or refused.is_empty():
		return drop_armies
	var a: Array = env.get("p", {}).get("a", [])
	var seat := int(a[2] if _name_of(env) == "sync_army_unit" else a[0]) if a.size() > 2 else (int(a[0]) if a.size() > 0 else 0)
	return refused.has(seat) and (int(a[3]) if a.size() > 3 else 0) <= int(refused[seat])


func _new_clear(env: Dictionary) -> bool:
	return env["t"] == "rpc" and _name_of(env) == HOSTS_CLEAR and table_number.place_of(env["p"]["a"][0]) > 0


func clear_waiting() -> bool:
	return _held_frames.any(func(f: Array) -> bool: return _new_clear(f[1]))


## Commands of the kind `what` that wait here for the table are not handed out any more.
func drop_held_commands(what: String) -> void:
	_held_frames = _held_frames.filter(func(f: Array) -> bool: return _name_of(f[1]) != what)


## The host is away. What it sent before and still waits here is not handed out: its next full table holds it, and what it has
## to ask or to say it asks and says again after that.
func drop_held_of_host() -> void:
	for f: Array in _held_frames.filter(func(f: Array) -> bool: return f[0] == HOST_PEER_ID and _name_of(f[1]) == "_rpc_ready_taken_back"):
		_deliver(f[0], f[1])   # at once: a Ready that is refused must not be told again on the way back
	_held_frames = _held_frames.filter(func(f: Array) -> bool: return f[0] != HOST_PEER_ID)


## True for a message that does not run now: one for a table that is gone does nothing, one for a table that is still on its
## way to this guest waits for it, and so does what a rebuild holds back.
func _hold(from_peer: int, what: String, env: Dictionary) -> bool:
	var place := _place_of(env)
	if place < 0 or (place > 0 and is_host):
		print("[Network] '%s' from peer %d is for another table, dropped" % [what, from_peer])
		return true
	if place == 0 and not HELD_WHILE_REBUILDING.has(what):
		return false
	# The host's clear ends its own army that was still going out: nobody sends the rest, so nothing may wait for it.
	if _new_clear(env):
		army_clear_queued.emit()
		_held_frames = _held_frames.filter(func(f: Array) -> bool: return f[0] != from_peer or not _is_army_frame(f[1]))
		army_cut.emit(false, from_peer)
	# A vote taken back counts at once and takes a vote that still waits here along; its answer passes too. Its player waits
	# for that answer before their next army, however long the last one takes to stand here.
	if place == 0 and what == READY_VOTE and _takes_a_vote_back(env):
		_held_frames = _held_frames.filter(func(f: Array) -> bool: return f[0] != from_peer or _name_of(f[1]) != what)
		return false
	if place == 0 and what == "_rpc_ready_withdrawn" and not _table_is_rebuilding():
		return false
	# An army passes what waits for it; behind another held army frame it keeps its place.
	var before := _held_frames.filter(func(f: Array) -> bool: return _is_army_frame(f[1]) if _is_army_frame(env) \
			else not is_host or f[0] == from_peer)
	if place == 0 and before.is_empty() and (is_host or not _table_is_rebuilding()) \
			and (_is_army_frame(env) or not _army_blocks(from_peer, what)):
		return false
	_held_frames.append([from_peer, env, _preview_now()])
	return true


func _preview_now() -> float:
	var om := _object_manager()
	return float(om.get("preview_clock")) if om != null and om.get("preview_clock") != null else 0.0


func _takes_a_vote_back(env: Dictionary) -> bool:
	var args: Variant = env["p"].get("a")
	return args is Array and not args.is_empty() and is_same(args[0], false)


func _is_preview(env: Dictionary) -> bool:
	var args: Variant = env["p"].get("a") if env["t"] == "rpc" else null
	return _name_of(env) in ["move_objects_batch_networked", "rotate_objects_batch_networked"] and args is Array and args.size() > 1 and is_same(args[1], true)


## Whether `peer_id` is currently connected in this session (0 = direct local test call).
func is_peer_here(peer_id: int) -> bool:
	if peer_id <= 0:
		return true
	if is_host:
		return connected_peers.has(peer_id) or peer_to_slot.has(peer_id)
	return is_multiplayer_active() and (peer_id == HOST_PEER_ID or peer_to_slot.is_empty() or peer_to_slot.has(peer_id))


func _is_army_frame(env: Dictionary) -> bool:
	return _name_of(env).begins_with("sync_army_")


func _army_is_coming(from_peer: int) -> bool:
	return _table_is_owed or armies_on_their_way.values().has(from_peer)


func _army_blocks(from_peer: int, what: String) -> bool:
	return _army_is_coming(from_peer) or (is_host and what == "request_game_state" and not armies_on_their_way.is_empty())


## A guest whose role has just landed and which does not know a table number yet is owed the host's first table.
func await_first_table() -> void:
	if not is_host and not table_number.known():
		_set_table_is_owed(true)


## An army did not come through at this guest, so it plays on another table than the host: it asks for the whole table. Until
## that is here, what the others send waits for it and goes with it, the start of the battle included, and input is blocked as
## while another player loads.
func ask_for_the_table() -> void:
	if _table_is_owed:
		return
	_set_table_is_owed(not is_host and send_command("request_game_state", {}, HOST_PEER_ID))


## A reason of its own to block input: the host's word that it has finished loading does not end this one.
func _set_table_is_owed(owed: bool) -> void:
	var was_busy := is_any_remote_peer_busy()
	_table_is_owed = owed
	if is_any_remote_peer_busy() != was_busy:
		session_busy_changed.emit(owed)


## The army for `slot` is no longer on its way: what its owner did meanwhile is played now. When it never came, their Ready
## finds another import here and is taken back, the aura picks go. What names a unit or a figure of that army does nothing.
func army_is_over(slot: int, came: bool) -> void:
	var sent_by: int = armies_on_their_way.get(slot, 0)
	armies_on_their_way.erase(slot)
	if came:
		armies_here[slot] = army_numbers.get(slot, 0)
	else:
		_held_frames = _held_frames.filter(func(f: Array) -> bool: return f[0] != sent_by or _name_of(f[1]) != PICKS_READY)


## The handler of a former @rpc, else the command's own type.
func _name_of(env: Dictionary) -> String:
	return str(env.get("p", {}).get("m", "")) if env["t"] == "rpc" else str(env["t"])


func _place_of(env: Dictionary) -> int:
	return 0 if WITHOUT_A_TABLE.has(_name_of(env)) else table_number.place_of(env.get("n", []).slice(0, 2))


## Once this table stands: what was held for it runs in its order, one at a time (one of them may start a rebuild), what was
## written for an older one does nothing, and what names a table that is still on its way goes on waiting.
func _hand_out_held() -> void:
	while not _table_is_rebuilding():
		var next := _held_frames.find_custom(func(f: Array) -> bool:
			return _place_of(f[1]) < 1 and (_is_army_frame(f[1]) or not _army_blocks(f[0], _name_of(f[1]))))
		if next < 0:
			return
		var held: Array = _held_frames.pop_at(next)
		if _place_of(held[1]) == 0 and not (_is_preview(held[1]) and _preview_now() - float(held[2]) >= 3.0):
			_deliver(held[0], held[1])


## The sender of the message that runs now had not seen a Sort Table that this table has. The room has one order, so the sort comes after the
## message at the sender's table too, and takes `piece` home there: it is not moved past the sort here either.
func _overtaken(piece: Node3D) -> bool:
	return _command_sorts < table_number.sorts and UnitUtils.get_game_unit(piece) != null


func _deliver(from_peer: int, env: Dictionary) -> void:
	if str(env.get("t", "")) != "rpc":
		command_received.emit(str(env.get("t", "")), env.get("p", null), from_peer)
		return
	var payload: Dictionary = env.get("p", {})
	_command_sender = from_peer
	_command_slot = int(env.get("sender_slot", 0))
	var number: Array = env.get("n", [])
	_command_sorts = int(number[2]) if number.size() > 2 else 0
	if _command_sorts < table_number.sorts and PLACES_A_UNIT.has(_name_of(env)):
		print("[Network] '%s' from peer %d was sent before Sort Table, dropped" % [_name_of(env), from_peer])
	else:
		callv(str(payload.get("m", "")), payload.get("a", []))
	_command_sorts = NO_COMMAND
	_command_sender = 0
	_command_slot = 0


func _on_raw_command(from_peer: int, data: PackedByteArray) -> void:
	var env: Dictionary = MPCommand.decode(data)
	if env.is_empty():
		return
	var type: String = str(env.get("t", ""))
	# Generic former-@rpc dispatch: run the named handler locally with the command sender set.
	if type == "rpc":
		var payload: Dictionary = env.get("p", {})
		var method: String = str(payload.get("m", ""))
		if not _command_allowed(method, from_peer):
			return
		# Always stamp locally. The sender may leave while the table is being rebuilt.
		env["sender_slot"] = int(peer_to_slot.get(from_peer, 0))
		if method != "" and has_method(method) and not _hold(from_peer, method, env):
			_deliver(from_peer, env)
		return
	# Built-in connectivity self-test (Phase 1 proof that the channel round-trips alongside @rpc;
	# harmless in production — a ping just gets a pong).
	if type == "cmd_ping":
		print("[CMD] ping from %d -> pong" % from_peer)
		send_command("cmd_pong", {}, from_peer)
		return
	if type == "cmd_pong":
		print("[CMD] pong from %d (command channel verified)" % from_peer)
		return
	if HOST_ONLY_COMMAND_TYPES.has(type) and from_peer != HOST_PEER_ID:
		push_warning("[Network] Dropped host-only command '%s' from peer %d" % [type, from_peer])
		return
	if type == "sync_game_state":
		var state: Dictionary = env["p"]["state"]
		var number: Array = state.get("table_number", [])
		if number.is_empty():
			push_warning("[Network] The host's table names no number, it is asked for again")
			send_command("request_game_state", {}, HOST_PEER_ID)
		if not table_number.arrives(number, int(state.get("attempt", 0))):
			return
		drop_held_frames(true, bool(state.get("armies_locked", false)), state.get("army_refused", {}) if state.get("army_refused") is Dictionary else {})
	if not _hold(from_peer, type, env):
		_deliver(from_peer, env)


func announce_version_to_host() -> void:
	if multiplayer.is_server():
		return
	if not _validate_rpc_ready("announce_version"):
		return
	# The rules version travels in its own message, BEFORE the announce, so the announce keeps the
	# two arguments a pre-0.3.15 host accepts (it drops the unknown message and still refuses a
	# game-version mismatch with today's message). The channel is ordered: the host has it first.
	_remote_call("_rpc_announce_rules_version", [get_rules_version()], 1)
	_remote_call("_rpc_announce_version", [get_game_version(), _my_client_token], 1)


## Host: kick a peer that never announced a (matching) version within the grace
## period. A pre-handshake client simply never calls _rpc_announce_version.
func enforce_version_handshake_timeout(peer_id: int, guard: Array = []) -> void:
	if not _same_connection(peer_id, guard):
		return
	if not multiplayer.is_server():
		return
	if is_peer_validated(peer_id) or _newcomers.has(peer_id):
		return
	if not connected_peers.has(peer_id):
		return  # already gone
	# Slot-aware guard: never kick a SUPERSEDED transport id. If the same player rebound to a new id
	# (a reconnect) and this id's slot now points elsewhere, this is a stale id mid-churn — kicking it
	# was the reconnect-storm cascade that booted live players. (Belt-and-suspenders with the remap,
	# which also erases the old id from connected_peers, in case the timer raced the remap.)
	if peer_to_slot.has(peer_id) and int(slot_to_peer.get(peer_to_slot[peer_id], peer_id)) != peer_id:
		return
	push_warning("[Network] Peer %d failed version handshake (no announce in %.0fs) — kicking" % [peer_id, VERSION_HANDSHAKE_TIMEOUT])
	_disconnect_peer_safe(peer_id, guard)


func _connection_guard(peer_id: int) -> Array:
	if not _peer_connections.has(peer_id):
		_next_connection += 1
		_peer_connections[peer_id] = _next_connection
	return [multiplayer.multiplayer_peer, int(_peer_connections[peer_id])]


func _same_connection(peer_id: int, guard: Array) -> bool:
	if guard.is_empty():
		return true
	if multiplayer == null or guard[0] == null or multiplayer.multiplayer_peer != guard[0]:
		return false
	var current := int(_peer_connections.get(peer_id, 0))
	return current != 0 and current == int(guard[1])


## Disconnect a single peer if the active multiplayer peer supports it
## (ENet does; a relay peer may not — the client also self-disconnects on reject).
func _disconnect_peer_safe(id: int, guard: Array = []) -> void:
	if not _same_connection(id, guard):
		return
	if is_peer_validated(id):
		return
	var mp = guard[0] if not guard.is_empty() else multiplayer.multiplayer_peer
	if mp and mp.has_method("disconnect_peer"):
		mp.disconnect_peer(id)


## RPC (client → host), sent right before _rpc_announce_version: the joining peer's rules version.
## A host from before 0.3.15 does not list this message and drops it.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_announce_rules_version(client_rules: String) -> void:
	if not multiplayer.is_server():
		return
	_peer_rules_versions[_get_sender()] = client_rules


## RPC (client → host): the joining peer announces its game version + stable identity
## token. The version check (and reject path) is unchanged and runs FIRST; only after
## validation do we resolve the token to a canonical slot. The client_token arg is
## optional so a pre-token (older) client still handshakes — it gets a fresh slot and
## is never eligible to reclaim/evict an existing one.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_announce_version(client_version: String, client_token: String = "") -> void:
	if not multiplayer.is_server():
		return
	var sender := _get_sender()
	var client_rules := str(_peer_rules_versions.get(sender, ""))
	_peer_rules_versions.erase(sender)   # one rules message per announce
	var host_version := get_game_version()
	if client_version != host_version:
		push_warning("[Network] Version mismatch: host=%s, peer %d=%s — rejecting" % [host_version, sender, client_version])
		var guard := _connection_guard(sender)
		guest_refused.emit("game", client_version, host_version)
		_remote_call("_rpc_reject_version", [host_version], sender)
		# Let the reject RPC flush, then drop the peer host-side.
		get_tree().create_timer(0.5).timeout.connect(_disconnect_peer_safe.bind(sender, guard))
		return
	# Same game version: the rules must match too (major.minor). No rules message = a build from
	# before 0.3.15 = refused. Only a peer that passed the game check gets here, so it is new enough
	# to understand the rules refusal.
	var host_rules := get_rules_version()
	if OPRApiClient._major_minor(client_rules) != OPRApiClient._major_minor(host_rules):
		push_warning("[Network] Rules mismatch: host=%s, peer %d=%s — rejecting" % [
			host_rules, sender, client_rules if not client_rules.is_empty() else "none"])
		var guard := _connection_guard(sender)
		guest_refused.emit("rules", client_rules, host_rules)
		_remote_call("_rpc_reject_rules_version", [host_version, host_rules, client_rules], sender)
		get_tree().create_timer(0.5).timeout.connect(_disconnect_peer_safe.bind(sender, guard))
		return
	# One join = one handshake: a repeat announce from a peer already validated in its unchanged slot
	# re-ran the whole state sync + biome push. A rejoin clears the validation first, so it re-syncs.
	if is_peer_validated(sender) and int(slot_to_peer.get(int(token_to_slot.get(client_token, 0)), -1)) == sender:
		print("[Network] Peer %d re-announced, already validated in slot %d — ignored" % [sender, slot_for_peer(sender)])
		return
	# While a file is loading nobody knows whose armies it holds: a new player has no seat until it is over.
	if file_is_loading.is_valid() and bool(file_is_loading.call()) and not token_to_slot.has(client_token):
		_newcomers[sender] = client_token
		return
	_let_in(sender, client_token)


## Host: the load of a file is over. Who came meanwhile is let in as if they came now, in the order they came.
func let_newcomers_in() -> void:
	var came := _newcomers
	_newcomers = {}
	for peer: int in came:
		_let_in(peer, came[peer])


## Host: `sender` has passed the version check and gets a seat, then the table.
func _let_in(sender: int, client_token: String) -> void:
	validated_peers[sender] = true
	# Resolve the stable slot SYNCHRONOUSLY (no await) so concurrent rejoins bind
	# atomically, BEFORE the state-sync that main.gd runs on peer_version_validated.
	_rejoined_peers[sender] = not client_token.is_empty() and token_to_slot.has(client_token) \
		and int(token_to_slot[client_token]) != host_seat
	var slot := _resolve_slot_for_token(client_token, sender)
	# Existing guests also need the new sender before the first army frame.
	_remote_call("sync_slot_table", [peer_to_slot], 0)
	_remote_call("_rpc_assign_slot", [slot], sender)  # guest caches it for get_my_player_slot()
	print("[Network] Peer %d passed handshake (%s) -> slot %d" % [sender, get_game_version(), slot])
	peer_version_validated.emit(sender)


## Host: did this validated peer come back on a token that already held a seat (not a new player)?
func is_rejoin(peer_id: int) -> bool:
	return bool(_rejoined_peers.get(peer_id, false))


## RPC (host → client): the host refuses us because our versions differ.
@rpc("authority", "call_remote", "reliable")
func _rpc_reject_version(host_version: String) -> void:
	push_warning("[Network] Host rejected us: host=%s, we=%s" % [host_version, get_game_version()])
	version_rejected.emit(host_version, get_game_version())


## RPC (host → client): same game version, other rules. Both texts name the rules version, so the
## version-mismatch status line shows them; `my_rules` is what the host received from us.
@rpc("authority", "call_remote", "reliable")
func _rpc_reject_rules_version(host_version: String, host_rules: String, my_rules: String) -> void:
	var host_text := "%s (rules %s)" % [host_version, host_rules]
	var my_text := "%s (rules %s)" % [get_game_version(), my_rules if not my_rules.is_empty() else "none"]
	push_warning("[Network] Host rejected us: host=%s, we=%s" % [host_text, my_text])
	version_rejected.emit(host_text, my_text)


func _seat_is_the_computers(slot: int) -> bool:
	return seat_held_by_ai.is_valid() and bool(seat_held_by_ai.call(slot))


## Host: map a client token to its canonical slot, (re)binding the transport peer_id.
## STRICTLY SYNCHRONOUS (no await) so each announce binds atomically even when two
## guests rejoin in the same burst. A KNOWN token REBINDS its slot to the new peer and
## broadcasts a remap (applied on every peer incl. the host) so all peer_id-keyed
## presence is re-keyed + evicted before the new avatar spawns. An empty/unknown token
## gets the lowest seat nobody has had yet and can never rebind/evict an existing one. A guest
## token (sender != 1) that resolves to the host's seat gets a fresh one.
func _resolve_slot_for_token(token: String, new_peer: int) -> int:
	if token.is_empty():
		return _allocate_fresh_slot(new_peer)  # legacy/anonymous: no reconnect identity
	if token_to_slot.has(token):
		var slot: int = token_to_slot[token]
		if (slot == host_seat or _seat_is_the_computers(slot)) and new_peer != 1:
			# Never hand the host slot or a co-op AI seat to a guest; RE-HOME this token to a fresh slot so it
			# stays stable across THIS guest's future rejoins (not refused each time).
			token_to_slot.erase(token)
			return _allocate_fresh_slot(new_peer, token)
		var old_peer: int = int(slot_to_peer.get(slot, SLOT_RESERVED_PEER))
		_ready_by_slot.erase(slot)   # it may be withdrawn meanwhile; a player who is still ready says so again
		slot_to_peer[slot] = new_peer
		if old_peer != SLOT_RESERVED_PEER:
			peer_to_slot.erase(old_peer)
		peer_to_slot[new_peer] = slot
		# Fire the remap whenever the transport id actually changed — INCLUDING a reclaim of
		# a reserved-vacant slot (old_peer == SLOT_RESERVED_PEER), the primary clean-
		# disconnect-then-rejoin path. _on_peer_remapped is the ONLY path that re-colours the
		# avatar off the slot on every observer, so suppressing it there left the reconnected
		# guest in its raw-peer_id colour. The handler tolerates a reserved/absent old peer;
		# the local self-spawn is guarded in main (avatars are remote-only).
		if old_peer != new_peer:
			if is_multiplayer_active():
				_remote_call("_rpc_remap_peer", [old_peer, new_peer, slot], 0)
			_rpc_remap_peer(old_peer, new_peer, slot)  # apply locally (host)
		return slot
	return _allocate_fresh_slot(new_peer, token)


## Host: hand a never-seen (or anonymous) peer the first army of a person that nobody plays yet, else the lowest seat nobody
## has had, or one to watch from once a game against the computer has begun: that seat's army is placed and played by then.
## A non-empty token reserves the slot for the whole session; an empty token does not (anonymous).
func _allocate_fresh_slot(new_peer: int, token: String = "") -> int:
	var slot := _free_army()
	if slot == 0:
		slot = FIRST_WATCHER_SEAT if newcomer_watches.is_valid() and bool(newcomer_watches.call()) else 1
	while slot == host_seat or slot_to_peer.has(slot) or _seat_is_the_computers(slot):
		slot += 1
	if not token.is_empty():
		token_to_slot[token] = slot
	slot_to_peer[slot] = new_peer
	peer_to_slot[new_peer] = slot
	return slot


## RPC (host → one guest): the canonical slot the host assigned this token, cached so
## get_my_player_slot() answers locally.
@rpc("authority", "call_remote", "reliable")
func _rpc_assign_slot(slot: int) -> void:
	_my_assigned_slot = slot
	_my_army = 0   # the host's whole table follows
	peer_to_slot[get_my_peer_id()] = slot
	slot_assigned.emit(slot)
	# A ready flag reported into a dying socket was lost and nothing re-sent it: the handshake that just
	# passed is a live link, so report it again (the host files it under this slot).
	if _local_ready and not is_host and (army_manager == null or army_manager.is_deployment_phase()):
		print("[Network] Handshake passed while ready — re-reporting ready to the host (slot %d)" % slot)
		_remote_call("_rpc_report_ready", [true, _my_vote], 1)


## RPC (host → all): a returning token rebound its slot from old_peer to new_peer.
## Total + idempotent + self-healing: re-keys every peer_id-keyed dict old->new,
## tolerates old absent (late third-guest) and new unknown (records the binding only),
## and emits peer_remapped so main.gd evicts-both + respawns one presence.
@rpc("authority", "call_remote", "reliable")
func _rpc_remap_peer(old_peer: int, new_peer: int, slot: int) -> void:
	if old_peer == new_peer:
		return
	# Authoritative binding, regardless of prior local knowledge.
	peer_to_slot.erase(old_peer)
	peer_to_slot[new_peer] = slot
	slot_to_peer[slot] = new_peer
	if player_names.has(old_peer):
		player_names[new_peer] = player_names[old_peer]
		player_names.erase(old_peer)
	if validated_peers.has(old_peer):
		validated_peers[new_peer] = true
		validated_peers.erase(old_peer)
	connected_peers.erase(old_peer)
	_set_remote_peer_busy(old_peer, false)
	# On the RETURNING guest new_peer == self, and connected_peers must exclude self —
	# only record the new id as a connected peer on observers (host + other guests).
	if new_peer != get_my_peer_id() and not connected_peers.has(new_peer):
		connected_peers.append(new_peer)
	peer_remapped.emit(old_peer, new_peer, slot)


## RPC: Spawn object on remote clients only (local already spawned)
@rpc("any_peer", "call_remote", "reliable")
func spawn_object_networked(object_type: String, pos_x: float, pos_y: float, pos_z: float, object_id: int) -> void:
	if object_type in ["terrain", "sandbox_terrain"] and _get_sender() > HOST_PEER_ID:
		return
	var pos = Vector3(pos_x, pos_y, pos_z)
	var object_manager = get_node_or_null("/root/Main/ObjectManager")
	if object_manager:
		match object_type:
			"miniature":
				# Pass broadcast=false to prevent re-broadcasting
				var obj = object_manager.spawn_miniature(pos, false, object_id)
				if obj:
					obj.set_meta("network_id", object_id)
			"terrain":
				# Pass broadcast=false to prevent re-broadcasting
				var obj = object_manager.spawn_terrain(pos, false, object_id)
				if obj:
					obj.set_meta("network_id", object_id)


## RPC: Move object on remote clients only (local already moved)
@rpc("any_peer", "call_remote", "unreliable_ordered")
func move_object_networked(object_id: int, pos_x: float, pos_y: float, pos_z: float) -> void:
	move_objects_batch_networked([object_id, pos_x, pos_y, pos_z])


## The host replaces the table: before the units go. After they went, when none follow (Clear Table, not a load).
signal remote_table_clearing
signal army_clear_queued   # before the host's clear cuts any streams, even if delivery has to wait
signal army_cut(say: bool, peer: int)   # what `peer` was still sending will not be finished
signal remote_table_cleared


## RPC: Clear all objects on remote clients only (local already cleared). `number` is the host's table number after the clear.
@rpc("authority", "call_remote", "reliable")
func clear_objects_networked(number: Array = [], stays_empty: bool = false) -> void:
	if not table_number.arrives(number):
		return
	table_number.take_over(number)   # a clear seen live: a return to this number is the same table
	remote_table_clearing.emit()   # play ends here while the units still stand
	var object_manager = get_node_or_null("/root/Main/ObjectManager")
	if object_manager:
		# Pass broadcast=false to prevent re-broadcasting
		object_manager.clear_all_objects(false)
	if stays_empty:
		remote_table_cleared.emit()


## Helper to broadcast spawn to all peers (local spawn already happened)
func broadcast_spawn(object_type: String, pos: Vector3, object_id: int) -> void:
	if not is_multiplayer_active():
		return
	if not _validate_rpc_ready("broadcast_spawn"):
		return
	_remote_call("spawn_object_networked", [object_type, pos.x, pos.y, pos.z, object_id], 0)


## RPC: Spawn a free-placed sandbox terrain piece on remote clients (local already spawned).
## The object_id doubles as the cluster scatter seed, so forests/minefields build identically
## on every peer; move/rotate then reuse the generic network-id paths.
@rpc("authority", "call_remote", "reliable")
func spawn_sandbox_terrain_networked(prop_id: String, kind: int, pos_x: float, pos_y: float, pos_z: float, object_id: int) -> void:
	if _get_sender() > HOST_PEER_ID:
		return
	var object_manager = get_node_or_null("/root/Main/ObjectManager")
	if object_manager:
		object_manager.spawn_sandbox_terrain(prop_id, kind, Vector3(pos_x, pos_y, pos_z), false, object_id)


## Helper to broadcast a sandbox terrain spawn to all peers (local spawn already happened).
func broadcast_sandbox_terrain_spawn(prop_id: String, kind: int, pos: Vector3, object_id: int) -> void:
	if not is_multiplayer_active():
		return
	if not _validate_rpc_ready("broadcast_sandbox_terrain_spawn"):
		return
	_remote_call("spawn_sandbox_terrain_networked", [prop_id, kind, pos.x, pos.y, pos.z, object_id], 0)


# === Persistent shared rulers (pinned measurements) ===
# Mirrors the spawn/clear pattern above: each RPC is reliable and resolved on
# /root/Main/PinnedRulers; the ruler is coloured by its OWNER on every client, so the
# opponent sees whose it is. Session-only (never written to the .nml save).

## Broadcast a pinned ruler to all peers (the owner already added it locally).
func broadcast_ruler_pin(id: int, owner_peer: int, from_pos: Vector3, to_pos: Vector3,
		distance_inches: float, blocked: bool) -> void:
	if not is_multiplayer_active() or not _validate_rpc_ready("broadcast_ruler_pin"):
		return
	_remote_call("pin_ruler_networked", [id, owner_peer, from_pos.x, from_pos.y, from_pos.z, to_pos.x, to_pos.y, to_pos.z, distance_inches, blocked], 0)


@rpc("any_peer", "call_remote", "reliable")
func pin_ruler_networked(id: int, owner_peer: int, fx: float, fy: float, fz: float,
		tx: float, ty: float, tz: float, distance_inches: float, blocked: bool) -> void:
	var pr := get_node_or_null("/root/Main/PinnedRulers")
	if pr:
		pr.add_ruler(id, owner_peer, Vector3(fx, fy, fz), Vector3(tx, ty, tz),
				distance_inches, blocked)


func broadcast_ruler_clear(id: int) -> void:
	if not is_multiplayer_active() or not _validate_rpc_ready("broadcast_ruler_clear"):
		return
	_remote_call("clear_ruler_networked", [id], 0)


@rpc("any_peer", "call_remote", "reliable")
func clear_ruler_networked(id: int) -> void:
	var pr := get_node_or_null("/root/Main/PinnedRulers")
	if pr:
		pr.remove_ruler(id)


func broadcast_ruler_clear_owner(owner_peer: int) -> void:
	if not is_multiplayer_active() or not _validate_rpc_ready("broadcast_ruler_clear_owner"):
		return
	_remote_call("clear_rulers_by_owner_networked", [owner_peer], 0)


@rpc("any_peer", "call_remote", "reliable")
func clear_rulers_by_owner_networked(owner_peer: int) -> void:
	var pr := get_node_or_null("/root/Main/PinnedRulers")
	if pr:
		pr.clear_owner(owner_peer)


func broadcast_ruler_clear_all() -> void:
	if not is_multiplayer_active() or not _validate_rpc_ready("broadcast_ruler_clear_all"):
		return
	_remote_call("clear_all_rulers_networked", [], 0)


@rpc("any_peer", "call_remote", "reliable")
func clear_all_rulers_networked() -> void:
	var pr := get_node_or_null("/root/Main/PinnedRulers")
	if pr:
		pr.clear_all()


## Replay the host's current rulers to one freshly-joined peer (late-joiner sync).
func sync_rulers_to_peer(peer_id: int) -> void:
	if not is_multiplayer_active():
		return
	var pr := get_node_or_null("/root/Main/PinnedRulers")
	if pr == null:
		return
	for d in pr.serialize():
		_remote_call("pin_ruler_networked", [int(d["id"]), int(d["owner"]), float(d["fx"]), float(d["fy"]), float(d["fz"]), float(d["tx"]), float(d["ty"]), float(d["tz"]), float(d["dist"]), bool(d["blocked"])], peer_id)


# === Path painting: committed move trails (proof-of-movement, cosmetic-additive) ===

## Broadcast ONE unit's committed trails from a single drop, so the OPPONENT sees the
## painted proof too. `batch` is flat plain data, per moved model:
## [model_id, radius_m, n_points, x0, z0, x1, z1, ..., climb_in] — a handful of floats per move
## (simplified polylines), strictly additive display data: the host-authoritative move
## path (broadcast_move/_batch) is untouched. drop_id groups the messages of one drop
## so the receiver's per-owner activation fade matches the sender's exactly.
func broadcast_move_trails(owner_slot: int, unit_id: String, unit_name: String,
		round_num: int, drop_id: int, batch: Array) -> void:
	if not is_multiplayer_active() or batch.is_empty():
		return
	if not _validate_rpc_ready("broadcast_move_trails"):
		return
	_remote_call("sync_move_trails", [owner_slot, unit_id, unit_name, round_num, drop_id, batch], 0)


## RPC: a peer committed move trails — paint the same chalk on our table. Purely
## cosmetic: the trail renders from the message alone (unit identity is the id string,
## no node lookup needed), and a missing MoveTrails node just drops the message.
@rpc("any_peer", "call_remote", "reliable")
func sync_move_trails(owner_slot: int, unit_id: String, unit_name: String,
		round_num: int, drop_id: int, batch: Array) -> void:
	var trails := get_node_or_null("/root/Main/MoveTrails")
	if trails == null or not trails.has_method("commit_trail"):
		return
	var i := 0
	while i + 2 < batch.size():
		var model_id := int(batch[i])
		var radius := float(batch[i + 1])
		var n := int(batch[i + 2])
		i += 3
		var pts := PackedVector2Array()
		var j := 0
		while j < n and i + 1 < batch.size():
			pts.append(Vector2(float(batch[i]), float(batch[i + 1])))
			i += 2
			j += 1
		var climb_in := float(batch[i]) if i < batch.size() else 0.0
		i += 1
		if pts.size() >= 2 and radius > 0.0:
			trails.commit_trail(owner_slot, unit_id, unit_name, model_id, pts,
					radius, round_num, drop_id, climb_in)


## #162 — a peer TOOK BACK a move: mirror the take-back so the drop's chalk + inch
## stamp + ledger proof vanish here too. The models' snap-back rides the ordinary
## broadcast_move/broadcast_rotation messages the take-back action already sends.
func broadcast_move_trails_undo(owner_slot: int, unit_id: String, drop_id: int) -> void:
	if not is_multiplayer_active():
		return
	if not _validate_rpc_ready("broadcast_move_trails_undo"):
		return
	_remote_call("sync_move_trails_undo", [owner_slot, unit_id, drop_id], 0)


## RPC: remove ONE drop's trail visuals + ledger entries (#162). Same keying as
## sync_move_trails (owner_slot + unit_id + drop_id travel verbatim both ways).
@rpc("any_peer", "call_remote", "reliable")
func sync_move_trails_undo(owner_slot: int, unit_id: String, drop_id: int) -> void:
	var trails := get_node_or_null("/root/Main/MoveTrails")
	if trails == null or not trails.has_method("undo_drop"):
		return
	trails.undo_drop(owner_slot, unit_id, drop_id)


## Helper to broadcast movement to all peers
func broadcast_move(object_id: int, pos: Vector3) -> void:
	if not is_multiplayer_active():
		return
	if not _validate_rpc_ready("broadcast_move"):
		return
	var om := _object_manager()
	if om != null:
		om.note_accepted_pose(object_id, null, pos, null, -1)
	_remote_call("move_object_networked", [object_id, pos.x, pos.y, pos.z], 0)


## Helper to broadcast multiple object movements in a single RPC
func broadcast_move_batch(batch: Array) -> void:
	if not is_multiplayer_active():
		return
	if not _validate_rpc_ready("broadcast_move_batch"):
		return
	var om := _object_manager()
	if om != null:
		for i in range(0, batch.size() - 3, 4):
			om.note_accepted_pose(int(batch[i]), null, Vector3(float(batch[i + 1]), float(batch[i + 2]), float(batch[i + 3])), null, -1)
	_remote_call("move_objects_batch_networked", [batch], 0)


## A held drag's 20 Hz preview: the other table may drop it if the dragger's link goes before the release.
func broadcast_move_preview_batch(batch: Array) -> void:
	if not is_multiplayer_active():
		return
	if not _validate_rpc_ready("broadcast_move_preview_batch"):
		return
	_remote_call("move_objects_batch_networked", [batch, true], 0)


## A finished (dropped) move as per-unit log summaries — RELIABLE, unlike the drag stream above,
## so every peer's battle log records the same movement lines (release-test C3).
signal remote_move_log_received(summaries: Array)


func broadcast_move_log(summaries: Array) -> void:
	if not is_multiplayer_active():
		return
	if not _validate_rpc_ready("broadcast_move_log"):
		return
	_remote_call("sync_move_log", [summaries], 0)


@rpc("any_peer", "call_remote", "reliable")
func sync_move_log(summaries: Array) -> void:
	remote_move_log_received.emit(summaries)


## NML-946 — one finished battle-log line that the other peers cannot derive for themselves.
signal remote_log_event_received(category: int, text: String, ai: bool, detail: String)


## Broadcast a rules line (see main._log_rule_event for WHICH lines travel and why).
##
## Deliberately a SECOND pair beside broadcast_move_log rather than a generalisation of it. The move
## pair ships per-unit movement DATA that each receiver renders into its own line; this one ships a
## line that is already written. And renaming the move pair would have silently dropped every
## movement line on any peer that predates the rename — the has_method() dispatch in _on_raw_command
## is what makes an unknown handler harmless, and that cuts both ways.
func broadcast_log_event(category: int, text: String, ai: bool = false, detail: String = "") -> void:
	if not is_multiplayer_active() or text.is_empty():
		return
	if not _validate_rpc_ready("broadcast_log_event"):
		return
	_remote_call("sync_log_event", [category, text, ai, detail], 0)


@rpc("any_peer", "call_remote", "reliable")
func sync_log_event(category: int, text: String, ai: bool = false, detail: String = "") -> void:
	remote_log_event_received.emit(int(category), str(text), bool(ai), str(detail))


## RPC: Move multiple objects in one message. Format: [id, x, y, z, id, x, y, z, ...]
## `preview`: the held drag stream (20 Hz), not an accepted move; a later authoritative move decides.
@rpc("any_peer", "call_remote", "unreliable_ordered")
func move_objects_batch_networked(batch: Array, preview := false) -> void:
	var om := _object_manager()
	if not om:
		return
	var id_to_node: Dictionary = om.pieces_by_number()   # once for the whole batch
	var sender := _get_sender()
	if preview and not is_peer_here(sender):
		return
	var from_guest := sender > HOST_PEER_ID
	# Apply positions: batch = [id, x, y, z, id, x, y, z, ...]
	var i := 0
	while i + 3 < batch.size():
		var obj_id := int(batch[i])
		var node: Node3D = id_to_node.get(obj_id)
		if node and not (from_guest and UnitUtils.is_terrain(node)) and not _overtaken(node):
			var at := Vector3(float(batch[i + 1]), float(batch[i + 2]), float(batch[i + 3]))
			if preview:
				om.note_move_preview(obj_id, node, sender)
			else:
				om.note_accepted_pose(obj_id, node, at, null, sender)
			node.global_position = at
		i += 4


## Helper to broadcast the host's clear to all peers. `stays_empty`: Clear Table; before a load's table it is false.
func broadcast_clear(stays_empty: bool = false) -> void:
	if is_host and is_multiplayer_active():
		_remote_call("clear_objects_networked", [table_number.wire(), stays_empty], 0)


# ===== GameUnit State Synchronization =====

## Reference to army manager (set by main.gd)
var army_manager: OPRArmyManager = null


func _sender_owns(sender: int, unit: GameUnit) -> bool:
	var seat := _command_slot if _command_sender != 0 else int(peer_to_slot.get(sender, 0))
	return seat > 0 and seat == int(unit.unit_properties.get("player_id", 0))


## RPC: Sync unit activation state. `told_in`: the round of the table that tells it (-1: it does not say).
@rpc("any_peer", "call_remote", "reliable")
func sync_unit_activation(unit_id: String, activated: bool, activation_round: int, told_in: int = -1) -> void:
	if not army_manager:
		return
	if told_in >= 0 and told_in < army_manager.current_round:
		return   # the next round has begun meanwhile, and with it every unit is fresh, at the table that told it too

	var game_unit = army_manager.get_game_unit_by_id(unit_id)
	if is_host and game_unit and activated and game_unit.is_activated and game_unit.activation_round == activation_round:
		return   # an End told again after a lost connection: it has passed the turn on already
	if is_host and game_unit and activated and table_number.given_up(_get_sender()):
		broadcast_unit_activation(game_unit)   # an End told again too late: this activation is settled, the mark stays as it is
		return
	if game_unit:
		var sender := _get_sender()
		if activated and sender != 0 and sender != HOST_PEER_ID:
			if not _sender_owns(sender, game_unit):
				return
		game_unit.take_activation(activated, activation_round)
		remote_activation_updated.emit(game_unit)


## Plan 3.3a — the host's turn token reached this machine. Emitted only; main mirrors it. The host
## may also send the owed-reply count and the opener's last-activation flag on the same frame;
## older peers call this with one argument.
@rpc("any_peer", "call_remote", "reliable")
func sync_turn_state(slot: int, pending_replies: int = -1, ai_took_last_activation: Variant = null) -> void:
	remote_turn_pending_replies = pending_replies
	remote_turn_ai_took_last_activation = ai_took_last_activation
	turn_state_received.emit(int(slot))


func take_remote_turn_pending_replies() -> int:
	var value := remote_turn_pending_replies
	remote_turn_pending_replies = -1
	return value


func take_remote_turn_ai_took_last_activation() -> Variant:
	var value: Variant = remote_turn_ai_took_last_activation
	remote_turn_ai_took_last_activation = null
	return value


## RPC: Sync round advancement (resets activations + adds caster points on this peer). The host
## may add the last-activation opener state; older peers call this with no arguments.
@rpc("any_peer", "call_remote", "reliable")
func sync_round_advance(ai_took_last_activation: Variant = null) -> void:
	remote_round_start_state = {}
	if ai_took_last_activation != null:
		remote_round_start_state["ai_took_last_activation"] = bool(ai_took_last_activation)
	if army_manager:
		army_manager.advance_round()
		remote_round_advanced.emit()


func take_remote_round_start_state() -> Dictionary:
	var state := remote_round_start_state
	remote_round_start_state = {}
	return state


## RPC: "Sort Table" (reset every unit to its import state + positions). It counts for the whole table, so the HOST gives its
## place in the order: from a guest it is a wish (`ask_for_sort`), and only the host's own word sorts a guest's table. What fell
## before that word is back at every table, what falls after it is off. The receiver re-runs the reset LOCALLY: each model's
## import_position is part of the synced game-unit state, and the status/wound/marker reset mirrors too.
## The host's word says `asked_by` whom (a peer, 0: by nobody), whether it has `sorted` or refused, and the number `nr` that wish came with.
@rpc("any_peer", "call_remote", "reliable")
func sync_sort_table(asked_by: int = 0, sorted: bool = true, nr: int = 0) -> void:
	if is_host or _get_sender() == HOST_PEER_ID:
		remote_sort_table_received.emit(asked_by, sorted, nr)   # what the hand gives back in there is from before the sort
		table_number.sorts += int(sorted and not is_host)   # the host counts in its answer


## A guest's Sort Table. False when it does not go out: the link is down.
func ask_for_sort(nr: int) -> bool:
	return send_command("rpc", {"m": "sync_sort_table", "a": [0, true, nr]}, HOST_PEER_ID)


## The host's word to all peers: it has sorted its table, or not. While it handles a guest's wish, that guest is the sender.
func broadcast_sort_table(sorted := true, nr := 0) -> void:
	if is_multiplayer_active():
		_remote_call("sync_sort_table", [_get_sender(), sorted, nr], 0)
		table_number.sorts += int(sorted)


func _reanimation_refusal(unit_id: String, restored: Array) -> String:
	if not army_manager: return "the table has no army manager"
	var unit: GameUnit = army_manager.get_game_unit_by_id(unit_id)
	if unit == null: return "unknown unit"
	if unit.is_attached(): return "a joined Hero cannot start alone"
	var sender := _get_sender()
	if sender > HOST_PEER_ID and not _sender_owns(sender, unit):
		return "the sender does not own the unit"
	for row in restored:
		if not row is Array or row.size() != 4 or not row[0] is String or not row[1] is int or not row[2] is int:
			return "invalid model row"
		var owner: GameUnit = army_manager.get_game_unit_by_id(row[0])
		if owner == null: return "unknown unit %s" % row[0]
		if CoreActivation.acting(owner) != unit:
			return "%s belongs to a different unit" % row[0]
		var model := owner.get_model(row[1])
		if model == null: return "unknown model %s[%d]" % [row[0], row[1]]
		if row[2] < 1 or row[2] > model.wounds_max:
			return "invalid wounds for %s[%d]" % [row[0], row[1]]
		if row[3] != null and (not row[3] is Vector3 or not row[3].is_finite() or not is_instance_valid(model.node)):
			return "invalid landing for %s[%d]" % [row[0], row[1]]
	return ""


## Accept the whole start before changing the first model. A row is the owning unit,
## model index, final wounds and (only for a loose model coming back) landing point.
@rpc("any_peer", "call_remote", "reliable")
func sync_reanimation(unit_id: String, round_no: int, restored: Array) -> void:
	var reason := _reanimation_refusal(unit_id, restored)
	if not reason.is_empty():
		push_warning("[Network] Reanimation for %s refused: %s" % [unit_id, reason])
		return
	var sender := _get_sender()
	var om := _object_manager()
	# A sort its sender had not seen yet has healed and placed everybody; the marks of the round are not the sort's.
	for row in restored if _command_sorts >= table_number.sorts else []:
		sync_model_wounds(row[0], row[1], row[2], true)
		if row[3] != null:
			# A fallen model may have just rejoined the ranks.
			var node: Node3D = army_manager.get_game_unit_by_id(row[0]).get_model(row[1]).node
			if not node.has_meta(RegimentTray.MEMBER_META):
				if om != null and node.has_meta("network_id"):
					om.note_accepted_pose(int(node.get_meta("network_id")), node, row[3], null, sender)
				node.global_position = row[3]
	sync_unit_property(unit_id, "reanimated_round", round_no)
	sync_unit_property(unit_id, "activation_started_round", round_no)


## RPC: Sync model wounds
@rpc("any_peer", "call_remote", "reliable")
func sync_model_wounds(unit_id: String, model_index: int, wounds: int, is_alive: bool, dead_slot: int = -1) -> void:
	if not army_manager:
		return

	var game_unit = army_manager.get_game_unit_by_id(unit_id)
	if game_unit:
		var model = game_unit.get_model(model_index)
		if model:
			# Read BEFORE the overwrite below: was this model dead (flag) or parked on the tray (meta)?
			var was_dead: bool = not model.is_alive \
					or (model.node != null and is_instance_valid(model.node) and bool(model.node.get_meta("deleted", false)))
			model.wounds_current = wounds
			model.is_alive = is_alive

			if model.node and is_instance_valid(model.node):
				var tray := RegimentTray.host_tray(model.node)
				if tray != null:
					# Regiments (AoF:R): hide + close/re-open ranks to match the host.
					OPRArmyManager.set_model_alive_state(model.node, is_alive)
					tray.reform_from_unit(game_unit)
					army_manager.refresh_regiment_pool(unit_id)
				else:
					# Loose model: park on / return from the army tray, matching the host's slot so
					# both sides show the identical desaturated casualty (T2 MP sync).
					var pid: int = int(game_unit.unit_properties.get("player_id", 1))
					# unit_id groups the peer's dead block; dead_slot pins the exact host slot (G2).
					# An alive -> alive frame is a plain wound change (a Tough model losing a wound): there is
					# nothing to park or return, and set_loose_model_dead(false) would make the battle log
					# announce "returns to the battle" for a model that never left.
					if not is_alive or was_dead:
						army_manager.set_loose_model_dead(model.node, pid, not is_alive, unit_id, dead_slot)

			remote_wounds_updated.emit(model)


## RPC: Sync a regiment frontage change (AoF:R). The peer re-ranks the block at the
## new frontage; tray transform (position/facing) is preserved. Mirrors the casualty
## reform path but with an explicit new frontage from the owning player.
@rpc("any_peer", "call_remote", "reliable")
func sync_regiment_frontage(unit_id: String, new_frontage: int) -> void:
	if not army_manager:
		return
	var regiment = army_manager.regiments.get(unit_id)
	if regiment == null or not is_instance_valid(regiment.tray):
		return
	var gu = regiment.game_unit
	if gu == null:
		return
	var members := RegimentTray.collect_members(gu)
	if members.nodes.is_empty():
		return
	regiment.tray.reform(members.nodes, members.footprints, new_frontage)
	regiment.frontage = new_frontage
	gu.unit_properties["frontage"] = new_frontage


## RPC: Sync a regiment's pose after the rules core moved it (AoF:R): the tray to `tray_pos` / `tray_yaw`, then each
## member to its tray-local x/z (`RegimentTray.place_members`). No re-form on this side: the core's picture stands.
@rpc("any_peer", "call_remote", "reliable")
func sync_regiment_pose(unit_id: String, tray_pos: Vector3, tray_yaw: float, members: Array) -> void:
	if not army_manager:
		return
	var regiment = army_manager.regiments.get(unit_id)
	if regiment == null or not is_instance_valid(regiment.tray):
		return
	if RegimentTray.walking_charge == regiment.tray:
		RegimentTray.walking_charge = null
	regiment.tray.global_position = tray_pos
	regiment.tray.rotation.y = tray_yaw
	regiment.tray.place_members(members)
	regiment.tray.path_preview = {}
	var sender := _get_sender()
	var om := _object_manager()
	if om != null:
		if regiment.tray.has_meta("network_id"):
			om.note_accepted_pose(int(regiment.tray.get_meta("network_id")), regiment.tray, tray_pos, tray_yaw, sender)
		for child in regiment.tray.get_children():
			if child is Node3D and child.has_meta(RegimentTray.MEMBER_META) and child.has_meta("network_id"):
				om.note_accepted_pose(int(child.get_meta("network_id")), child, child.global_position, null, sender)


## RPC: Sync a regiment's pooled-wound counter (AoF:R). The peer recomputes each
## model's alive/wounds state from the counter (back rank dies first), re-ranks the
## block, and refreshes the counter label. Mirrors the frontage sync path. `picked`
## (`Regiment.picked`) travels in the same message, so counter and mask stay one.
@rpc("any_peer", "call_remote", "reliable")
func sync_regiment_wounds(unit_id: String, wounds_taken: int, picked := {}, said := false) -> void:
	if not army_manager:
		return
	var regiment = army_manager.regiments.get(unit_id)
	if regiment == null or not is_instance_valid(regiment.tray):
		return
	army_manager.apply_regiment_wounds(regiment, wounds_taken, picked, false, said)
	remote_regiment_wounds_updated.emit(regiment.game_unit)


## RPC: Sync model marker (add or remove). value >= 0 marks a counter and seeds it.
@rpc("any_peer", "call_remote", "reliable")
func sync_model_marker(unit_id: String, model_index: int, marker_name: String, add: bool, color: Color, value: int) -> void:
	if not army_manager:
		return

	var game_unit = army_manager.get_game_unit_by_id(unit_id)
	if game_unit:
		var model = game_unit.get_model(model_index)
		if model:
			if add:
				model.add_marker(marker_name)
			else:
				model.remove_marker(marker_name)
			remote_model_marker_updated.emit(model, marker_name, add, color, value)


## RPC: Sync unit marker (add or remove from all models). value >= 0 = counter.
@rpc("any_peer", "call_remote", "reliable")
func sync_unit_marker(unit_id: String, marker_name: String, add: bool, color: Color, value: int) -> void:
	if not army_manager:
		return

	var game_unit = army_manager.get_game_unit_by_id(unit_id)
	if game_unit:
		if add:
			game_unit.add_marker_to_all(marker_name)
		else:
			game_unit.remove_marker_from_all(marker_name)
		remote_unit_marker_updated.emit(game_unit, marker_name, add, color, value)


## RPC: Sync a counter marker's value change on a single model.
@rpc("any_peer", "call_remote", "reliable")
func sync_model_marker_value(unit_id: String, model_index: int, marker_name: String, value: int) -> void:
	if not army_manager:
		return

	var game_unit = army_manager.get_game_unit_by_id(unit_id)
	if game_unit:
		var model = game_unit.get_model(model_index)
		if model:
			remote_model_marker_value_updated.emit(model, marker_name, value)


## RPC: Sync a counter marker's value change on all models of a unit.
@rpc("any_peer", "call_remote", "reliable")
func sync_unit_marker_value(unit_id: String, marker_name: String, value: int) -> void:
	if not army_manager:
		return

	var game_unit = army_manager.get_game_unit_by_id(unit_id)
	if game_unit:
		remote_unit_marker_value_updated.emit(game_unit, marker_name, value)


## RPC: Mirror a whole unit's presence on the table — every model node of the unit and of the heroes
## joined to it, plus the Ambush reserve flag that goes with it.
##
## NML-945 — deliberately NOT sync_object_visibility: that one addresses ONE node by network_id among
## ObjectManager's DIRECT children (a regiment member lives under its tray and is unreachable there)
## and stamps the "deleted" meta, which is the delete/undo semantics for terrain and TTS props. A
## unit withdrawn into reserve is not deleted, and it is a unit, not a node.
@rpc("any_peer", "call_remote", "reliable")
func sync_unit_visible(unit_id: String, is_visible: bool, in_reserve: bool) -> void:
	if not army_manager:
		return
	var game_unit = army_manager.get_game_unit_by_id(unit_id)
	if game_unit:
		remote_unit_visibility_updated.emit(game_unit, is_visible, in_reserve)


## Host: the player of `peer` says this unit has been deployed where it stands.
signal guest_deployed_unit(game_unit: GameUnit, peer: int)


## RPC: apply a HIDDEN per-unit state delta (see broadcast_unit_property). `value == null` erases
## the key. Deliberately emits NO signal: every reader of these keys is a PURE reader that asks
## unit_properties at the moment it needs the number (move_bands_for_props, shooting_range_bonus,
## the spotter's to-hit seam), so there is nothing to refresh when one arrives — and the visible
## halves that DO need a refresh (the "Spotted" token) travel on the marker channel already.
@rpc("any_peer", "call_remote", "reliable")
func sync_unit_property(unit_id: String, key: String, value: Variant) -> void:
	if not army_manager or not is_syncable_unit_property(key):
		return

	var game_unit = army_manager.get_game_unit_by_id(unit_id)
	if game_unit:
		# Where a unit was deployed comes from the host alone. A guest's message only says that it was: its spots are not read.
		if key == VanguardPlacement.FROM and _get_sender() > HOST_PEER_ID:
			if is_host:
				guest_deployed_unit.emit(game_unit, _get_sender())
			return
		if value == null:
			game_unit.unit_properties.erase(key)
		else:
			game_unit.unit_properties[key] = value
		if key == "caster_pick":
			remote_casts_updated.emit(game_unit)


## RPC: adopt a unit's full active spell/buff modifier record list (see broadcast_spell_mods).
## Unlike sync_unit_property this DOES emit: the records drive side effects main owns (the granted
## rule overlay on special_rules, the props stamps), so main has to be told rather than polled.
## The payload is untrusted — main normalises it before installing anything.
@rpc("any_peer", "call_remote", "reliable")
func sync_spell_mods(unit_id: String, records: Array) -> void:
	if not army_manager:
		return

	var game_unit = army_manager.get_game_unit_by_id(unit_id)
	if game_unit:
		remote_spell_mods_updated.emit(game_unit, records)


## RPC: Sync a mission objective's owner (any peer can capture objectives).
@rpc("any_peer", "call_remote", "reliable")
func sync_objective_owner(index: int, owner_id: int) -> void:
	remote_objective_owner_updated.emit(index, owner_id)


## RPC: Sync a custom-token library definition (created or color/effect change).
@rpc("any_peer", "call_remote", "reliable")
func sync_token_define(token_name: String, color: Color, is_counter: bool, effect: String) -> void:
	remote_token_defined.emit(token_name, color, is_counter, effect)


## RPC: Sync a custom-token edit (rename and/or color/effect change).
@rpc("any_peer", "call_remote", "reliable")
func sync_token_edit(old_name: String, new_name: String, color: Color, effect: String) -> void:
	remote_token_edited.emit(old_name, new_name, color, effect)


## RPC: Sync unit casts
@rpc("any_peer", "call_remote", "reliable")
func sync_unit_casts(unit_id: String, casts_current: int) -> void:
	if not army_manager:
		return

	var game_unit = army_manager.get_game_unit_by_id(unit_id)
	if game_unit:
		game_unit.casts_current = casts_current
		remote_casts_updated.emit(game_unit)


## RPC: Sync unit deletion (mark all models dead)
@rpc("any_peer", "call_remote", "reliable")
func sync_unit_delete(unit_id: String) -> void:
	if not army_manager:
		return

	var game_unit = army_manager.get_game_unit_by_id(unit_id)
	if game_unit:
		if is_multiplayer_active():
			var slot := slot_for_peer(_get_sender())
			if slot <= 0 or slot != int(game_unit.unit_properties.get("player_id", 0)):
				return
		for model in game_unit.models:
			model.is_alive = false
			model.wounds_current = 0
			if model.node and is_instance_valid(model.node):
				if army_manager.object_manager != null:
					army_manager.object_manager.deselect_object(model.node)
				model.node.queue_free()
		remote_unit_deleted.emit(game_unit)
		army_manager.retire_regiment(game_unit)


## RPC: Sync object rotation (unreliable for performance)
@rpc("any_peer", "call_remote", "unreliable_ordered")
func rotate_object_networked(object_id: int, rot_y: float) -> void:
	rotate_objects_batch_networked([object_id, rot_y])


## RPC: Rotate multiple objects in one message. Format: [id, rot_y, id, rot_y, ...]
## `preview`: held turn while R or a drag is still active (default false: older peers send accepted turns).
@rpc("any_peer", "call_remote", "unreliable_ordered")
func rotate_objects_batch_networked(batch: Array, preview := false) -> void:
	var om := _object_manager()
	if not om:
		return
	var id_to_node: Dictionary = om.pieces_by_number()
	var sender := _get_sender()
	if preview and not is_peer_here(sender):
		return
	var from_guest := sender > HOST_PEER_ID
	var i := 0
	while i + 1 < batch.size():
		var obj_id := int(batch[i])
		var node: Node3D = id_to_node.get(obj_id)
		var late := _overtaken(node)
		# A sort that leaves the facing alone leaves it alone at the sender's table too: there this turn stands.
		if node and not (from_guest and UnitUtils.is_terrain(node)) and not (late and (preview or om.sort_turns(node))):
			var rot := float(batch[i + 1])
			if preview:
				om.note_move_preview(obj_id, node, sender)
			else:
				if not late and om.has_method("end_glide"):
					om.end_glide(node)
				om.note_accepted_pose(obj_id, node, null, rot, sender)
			node.rotation.y = rot
		i += 2


# ===== Broadcast Helpers for GameUnit State =====

## Broadcast unit activation change
## Broadcast a round advancement so every peer shares the same round. The host's last-activation
## opener state rides the same frame; without it the frame stays the old zero-argument call.
func broadcast_round_advance(ai_took_last_activation: Variant = null) -> void:
	if is_multiplayer_active():
		var args: Array = []
		if ai_took_last_activation != null:
			args = [ai_took_last_activation]
		_remote_call("sync_round_advance", args, 0)


## Plan 3.3a — the host's turn token. Broadcast after a completed activation; the receiver mirrors it
## (main._on_turn_state_received) and never advances its own. The owed-reply count and the opener's
## last-activation flag may ride the same frame; without them the frame stays the old one-argument call.
func broadcast_turn_state(slot: int, pending_replies: int = -1, ai_took_last_activation: Variant = null) -> void:
	if not is_multiplayer_active():
		return
	if not _validate_rpc_ready("broadcast_turn_state"):
		return
	var args: Array = [int(slot)]
	if pending_replies >= 0:
		args.append(pending_replies)
	if ai_took_last_activation != null:
		if args.size() == 1:
			args.append(-1)
		args.append(ai_took_last_activation)
	_remote_call("sync_turn_state", args, 0)


func broadcast_unit_activation(game_unit: GameUnit) -> void:
	if is_multiplayer_active() and game_unit:
		_remote_call("sync_unit_activation", [game_unit.unit_id, game_unit.is_activated, game_unit.activation_round,
			army_manager.current_round if army_manager else -1], 0)


func broadcast_reanimation(unit_id: String, round_no: int, restored: Array) -> void:
	if is_multiplayer_active():
		_remote_call("sync_reanimation", [unit_id, round_no, restored], 0)


## Broadcast model wounds change
func broadcast_model_wounds(model: ModelInstance) -> void:
	if is_multiplayer_active() and model and model.unit:
		var game_unit = model.unit as GameUnit
		if game_unit:
			# Loose casualties park on the army tray; send the parking slot so the peer parks on the
			# SAME slot (regiments carry -1 — they re-rank in the block, they don't tray-park).
			var dead_slot: int = -1
			if army_manager != null and model.node != null and is_instance_valid(model.node) \
					and not model.node.has_meta("regiment_tray"):
				dead_slot = army_manager.dead_slot_of(model.node)
			_remote_call("sync_model_wounds", [game_unit.unit_id, model.model_index, model.wounds_current, model.is_alive, dead_slot], 0)


## Broadcast a regiment frontage (models-per-rank) change so the peer re-ranks the
## block to the same width. AoF:R v3.5.1 p.6 "Unit Formations" — a player may reform
## to any width 1..N; the receiver re-lays the block out at the new frontage.
func broadcast_regiment_frontage(unit_id: String, new_frontage: int) -> void:
	if is_multiplayer_active() and not unit_id.is_empty():
		_remote_call("sync_regiment_frontage", [unit_id, new_frontage], 0)


## Broadcast where the rules core put a regiment (AoF:R): the tray's pose and the members' tray-local x/z. Reliable: the
## unreliable move batch names member ids the peer's ObjectManager lookup cannot reach (members are tray children).
func broadcast_regiment_pose(unit_id: String, tray_pos: Vector3, tray_yaw: float, members: Array) -> void:
	if is_multiplayer_active() and not unit_id.is_empty():
		var om := _object_manager()
		if om != null and army_manager != null:
			var regiment = army_manager.regiments.get(unit_id)
			if regiment != null and is_instance_valid(regiment.tray):
				var tray: RegimentTray = regiment.tray
				var by_id := {}
				for child in tray.get_children():
					if child is Node3D and child.has_meta("network_id"):
						by_id[int(child.get_meta("network_id"))] = child
				var place := Transform3D(Basis(Vector3.UP, tray_yaw), tray_pos)
				if tray.has_meta("network_id"):
					om.note_accepted_pose(int(tray.get_meta("network_id")), tray, tray_pos, tray_yaw, -1)
				for i in range(0, members.size() - 2, 3):
					var id := int(members[i])
					var child: Node3D = by_id.get(id)
					if child != null:
						var at: Vector3 = place * Vector3(float(members[i + 1]), child.position.y, float(members[i + 2]))
						om.note_accepted_pose(id, child, at, null, -1)
		_remote_call("sync_regiment_pose", [unit_id, tray_pos, tray_yaw, members], 0)


## Broadcast a regiment pooled-wound counter change so the peer recomputes the
## model states (back rank dies first, AoF:R v3.5.1 p.9) and re-ranks the block.
func broadcast_regiment_wounds(unit_id: String, wounds_taken: int, picked := {}, said := false) -> void:
	if is_multiplayer_active() and not unit_id.is_empty():
		_remote_call("sync_regiment_wounds", [unit_id, wounds_taken, picked, said], 0)


## Broadcast model marker change. color carries custom-marker colors so remote
## peers render them correctly (ignored for built-in/state markers). value >= 0
## marks a counter marker and seeds its starting number on add.
func broadcast_model_marker(model: ModelInstance, marker_name: String, add: bool, color: Color = Color.WHITE, value: int = -1) -> void:
	if is_multiplayer_active() and model and model.unit:
		var game_unit = model.unit as GameUnit
		if game_unit:
			_remote_call("sync_model_marker", [game_unit.unit_id, model.model_index, marker_name, add, color, value], 0)


## Broadcast unit marker change (all models). color carries custom-marker colors.
func broadcast_unit_marker(game_unit: GameUnit, marker_name: String, add: bool, color: Color = Color.WHITE, value: int = -1) -> void:
	if is_multiplayer_active() and game_unit:
		_remote_call("sync_unit_marker", [game_unit.unit_id, marker_name, add, color, value], 0)


## Broadcast a counter marker's value change on a single model.
func broadcast_model_marker_value(model: ModelInstance, marker_name: String, value: int) -> void:
	if is_multiplayer_active() and model and model.unit:
		var game_unit = model.unit as GameUnit
		if game_unit:
			_remote_call("sync_model_marker_value", [game_unit.unit_id, model.model_index, marker_name, value], 0)


## Broadcast a counter marker's value change on all models of a unit.
func broadcast_unit_marker_value(game_unit: GameUnit, marker_name: String, value: int) -> void:
	if is_multiplayer_active() and game_unit:
		_remote_call("sync_unit_marker_value", [game_unit.unit_id, marker_name, value], 0)


## Broadcast a unit's presence on the table (NML-945). The reserve flag is read HERE, at send time,
## so callers keep the plain two-argument shape while the wire still states both facts outright.
func broadcast_unit_visible(game_unit: GameUnit, is_visible: bool) -> void:
	if not is_multiplayer_active() or game_unit == null:
		return
	if not _validate_rpc_ready("broadcast_unit_visible"):
		return
	var in_reserve: bool = bool(game_unit.unit_properties.get("ambush_reserve", false))
	_remote_call("sync_unit_visible", [game_unit.unit_id, is_visible, in_reserve], 0)


## NML-927 — broadcast a HIDDEN per-unit state delta: a unit_properties key that carries a NUMBER
## the rules read, but has no counter token of its own to ride the marker channel. `value == null`
## means "erase the key".
##
## WHY IT IS ITS OWN CALL AND NOT broadcast_unit_marker_value. The marker channel addresses a
## RENDERED counter token by name and only ever carries an int; these keys are invisible state and
## one of them is a Dictionary. Squeezing them through the marker call would either put a phantom
## counter on the peer's table or lose the payload.
##
## WIRE FORMAT: unchanged. Like every other sync_* call this goes through _remote_call, i.e. one
## more handler NAME inside the existing {"m": …, "a": […]} command envelope — no new protocol and
## no new channel. A peer that predates the handler fails the has_method() test in _on_raw_command
## and ignores the frame instead of erroring.
func broadcast_unit_property(game_unit: GameUnit, key: String, value: Variant) -> void:
	if not is_multiplayer_active() or game_unit == null:
		return
	if not is_syncable_unit_property(key):
		push_warning("[Net] refusing to broadcast unlisted unit property '%s'" % key)
		return
	_remote_call("sync_unit_property", [game_unit.unit_id, key, value], 0)


## NML-929 — broadcast a unit's FULL list of active spell/buff modifier records (the F4/NML-006
## machinery: hit/defense/casting/morale modifiers, the "+X″ range/advance/rush" deltas and granted
## rules). Same channel and the same shape as broadcast_unit_property above — one more handler name
## in the existing command envelope, wire format unchanged.
##
## FULL REPLACE, not add/remove deltas. The lists are tiny (a unit carries one or two records), a
## single exchange can spend several at once, and a replace is IDEMPOTENT: a duplicated or reordered
## frame cannot leave the two tables holding different modifiers, which is the entire point.
func broadcast_spell_mods(game_unit: GameUnit, records: Array) -> void:
	if not is_multiplayer_active() or game_unit == null:
		return
	_remote_call("sync_spell_mods", [game_unit.unit_id, records], 0)


## Broadcast a mission objective owner change (any peer may capture).
func broadcast_objective_owner(index: int, owner_id: int) -> void:
	if is_multiplayer_active():
		_remote_call("sync_objective_owner", [index, owner_id], 0)


## Broadcast a custom-token library definition (create / color / effect).
func broadcast_token_define(token_name: String, color: Color, is_counter: bool, effect: String) -> void:
	if is_multiplayer_active():
		_remote_call("sync_token_define", [token_name, color, is_counter, effect], 0)


## Broadcast a custom-token edit (rename and/or color/effect change).
func broadcast_token_edit(old_name: String, new_name: String, color: Color, effect: String) -> void:
	if is_multiplayer_active():
		_remote_call("sync_token_edit", [old_name, new_name, color, effect], 0)


## Broadcast unit casts change
func broadcast_unit_casts(game_unit: GameUnit) -> void:
	if is_multiplayer_active() and game_unit:
		_remote_call("sync_unit_casts", [game_unit.unit_id, game_unit.casts_current], 0)


## Broadcast unit deletion
func broadcast_unit_delete(game_unit: GameUnit) -> void:
	if is_multiplayer_active() and game_unit:
		_remote_call("sync_unit_delete", [game_unit.unit_id], 0)


## Broadcast object rotation
func broadcast_rotation(object_id: int, rot_y: float) -> void:
	if not is_multiplayer_active():
		return
	if not _validate_rpc_ready("broadcast_rotation"):
		return
	var om := _object_manager()
	if om != null and om.is_holding_piece(object_id):
		_remote_call("rotate_objects_batch_networked", [[object_id, rot_y], true], 0)
		return
	if om != null:
		om.note_accepted_pose(object_id, null, null, rot_y, -1)
	_remote_call("rotate_object_networked", [object_id, rot_y], 0)


## Broadcast multiple object rotations in a single RPC. Pieces currently held in a drag or live
## turn on this table go out as preview turns; all others go out as accepted turns.
func broadcast_rotation_batch(batch: Array) -> void:
	if not is_multiplayer_active():
		return
	if not _validate_rpc_ready("broadcast_rotation_batch"):
		return
	var om := _object_manager()
	var parts: Array = [[], []]   # accepted, preview
	for i in range(0, batch.size() - 1, 2):
		var id := int(batch[i])
		parts[int(om != null and om.is_holding_piece(id))].append_array([id, float(batch[i + 1])])
	if not (parts[0] as Array).is_empty():
		if om != null:
			for i in range(0, (parts[0] as Array).size() - 1, 2):
				om.note_accepted_pose(int(parts[0][i]), null, null, float(parts[0][i + 1]), -1)
		_remote_call("rotate_objects_batch_networked", [parts[0]], 0)
	if not (parts[1] as Array).is_empty():
		_remote_call("rotate_objects_batch_networked", [parts[1], true], 0)


# ===== Player Presence Synchronization =====

## Signal emitted when a remote player's cursor position is received
signal remote_cursor_updated(peer_id: int, pos_x: float, pos_z: float)

## Signal emitted when a remote player's camera direction is received. `zoom` is the camera's
## distance from the table (metres); other clients fade that player's avatar as they zoom in.
signal remote_camera_updated(peer_id: int, yaw: float, pitch: float, zoom: float)

## Signal emitted when a remote player rolls dice. `results` carries one face
## value per die; `context` is the roll-context Dictionary (DiceRules.CTX_*:
## success target, modifier, reroll mode/count) so every client renders the
## same success evaluation and log entry.
signal remote_dice_rolled(peer_id: int, results: Array, context: Dictionary, tags: Array)
## A peer changed its cup composition (how many / which dice are in the tray). `tags` is the
## per-die colour tag in die order, so the mirrored tray shows the same dice + colours live.
signal remote_dice_composition(peer_id: int, count: int, tags: Array)
## A peer cycled one die's colour tag. `index` is the die's position in the tray, `tag` the new
## colour (0 = untagged, 1..4). Mirrored live so the opponent sees the colour before the roll.
signal remote_dice_color_tag(peer_id: int, index: int, tag: int)


## RPC: Sync cursor position on table surface (high frequency, unreliable)
@rpc("any_peer", "call_remote", "unreliable")
func sync_cursor_position(pos_x: float, pos_z: float) -> void:
	var sender = _get_sender()
	remote_cursor_updated.emit(sender, pos_x, pos_z)


## RPC: Sync camera look direction (low frequency, unreliable)
@rpc("any_peer", "call_remote", "unreliable")
func sync_camera_direction(yaw: float, pitch: float, zoom: float) -> void:
	var sender = _get_sender()
	remote_camera_updated.emit(sender, yaw, pitch, zoom)


## RPC: Sync dice roll event (reliable — everyone must see the result). `tags` carries the
## per-die colour tag so the mirrored result keeps the sender's colours; `context` carries the
## sender's evaluation and roll kind, consumed by the receiver from its own copy.
## Same-version-only (the handshake partitions cross-release play), so the extra arg needs no back-compat shim.
@rpc("any_peer", "call_remote", "reliable")
func sync_dice_roll(results: Array, context: Dictionary, tags: Array) -> void:
	var sender = _get_sender()
	remote_dice_rolled.emit(sender, results, context.duplicate(true), tags)


## RPC: Sync cup composition — the number of dice + their per-die colour tags (die order).
@rpc("any_peer", "call_remote", "reliable")
func sync_dice_composition(count: int, tags: Array) -> void:
	remote_dice_composition.emit(_get_sender(), count, tags)


## RPC: Sync one die's colour tag change (live, before/through the roll).
@rpc("any_peer", "call_remote", "reliable")
func sync_dice_color_tag(index: int, tag: int) -> void:
	remote_dice_color_tag.emit(_get_sender(), index, tag)


## Broadcast cursor position to all peers
func broadcast_cursor_position(pos: Vector3) -> void:
	if is_multiplayer_active():
		_remote_call("sync_cursor_position", [pos.x, pos.z], 0)


## Broadcast camera direction to all peers
func broadcast_camera_direction(yaw: float, pitch: float, zoom: float) -> void:
	if is_multiplayer_active():
		_remote_call("sync_camera_direction", [yaw, pitch, zoom], 0)


## Broadcast dice roll to all peers (`tags` = per-die colour tags so the result keeps colours).
func broadcast_dice_roll(results: Array, context: Dictionary, tags: Array) -> void:
	if is_multiplayer_active():
		_remote_call("sync_dice_roll", [results, context, tags], 0)


## Broadcast the cup composition (dice count + per-die colour tags) so peers mirror the tray live.
func broadcast_dice_composition(count: int, tags: Array) -> void:
	if is_multiplayer_active():
		_remote_call("sync_dice_composition", [count, tags], 0)


## Broadcast a single die's colour-tag change so peers recolour the same die live.
func broadcast_dice_color_tag(index: int, tag: int) -> void:
	if is_multiplayer_active():
		_remote_call("sync_dice_color_tag", [index, tag], 0)


# ===== Peer busy/loading gate =====
# While one player is loading (e.g. importing an army), the OTHER player's object
# move/edit input is blocked (camera/pan/zoom/chat stay free). A peer announces its
# busy state over the command channel; everyone tracks the set of busy remote peers.

## True while any REMOTE peer announced itself busy (loading), or the host's whole table is on its way to this one. Drives the
## input gate + banner.
func is_any_remote_peer_busy() -> bool:
	return _table_is_owed or not busy_remote_peers.is_empty()


## Announce that WE entered (true) or left (false) a heavy load. Broadcast to every peer.
## No-op outside an active session (single-player imports never gate anything). The local
## flag is recorded regardless so the host can forward it to a late joiner.
func broadcast_peer_busy(busy: bool) -> void:
	_local_busy = busy
	if is_multiplayer_active():
		_remote_call("sync_peer_busy", [busy], 0)


## Host: tell a freshly validated peer who is CURRENTLY busy, so a player joining mid-import
## still gates + shows the banner. Sends our own busy flag plus every remote peer the host
## already knows is busy. Called from main.gd alongside push_roster_to_peer.
func push_busy_state_to_peer(peer_id: int) -> void:
	if not multiplayer.is_server() or not is_multiplayer_active():
		return
	if _local_busy:
		_remote_call("sync_peer_busy", [true], peer_id)
	for busy_id: int in busy_remote_peers:
		# Don't echo the joiner's own id back to it, and skip the joiner itself.
		if busy_id != peer_id:
			_remote_call("sync_peer_busy_proxy", [busy_id, true], peer_id)


## RPC: a remote peer announced its busy (loading) state. Track it per sender and emit the
## aggregate signal only when the "any peer busy?" answer flips, so consumers toggle once.
@rpc("any_peer", "call_remote", "reliable")
func sync_peer_busy(busy: bool) -> void:
	var sender: int = _get_sender()
	if sender == 0:
		return
	_set_remote_peer_busy(sender, busy)


## RPC (host -> late joiner): the busy state of a THIRD peer (busy_id), forwarded by the host
## so a player joining mid-import learns who is already loading. Host-authoritative: accept it
## only when the sender is the host (peer id 1), so a guest cannot spoof another peer's state.
@rpc("authority", "call_remote", "reliable")
func sync_peer_busy_proxy(busy_id: int, busy: bool) -> void:
	if _get_sender() != 1:
		return
	if busy_id == get_my_peer_id():
		return
	_set_remote_peer_busy(busy_id, busy)


## Update one peer's busy flag and fire session_busy_changed if the aggregate state flipped.
func _set_remote_peer_busy(peer_id: int, busy: bool) -> void:
	if busy and is_multiplayer_active() and peer_id != HOST_PEER_ID and not connected_peers.has(peer_id):
		return
	var was_busy: bool = is_any_remote_peer_busy()
	if busy:
		busy_remote_peers[peer_id] = true
	else:
		busy_remote_peers.erase(peer_id)
	var now_busy: bool = is_any_remote_peer_busy()
	if now_busy != was_busy:
		session_busy_changed.emit(now_busy)


## Drop all busy flags on a full session end / drop. Emits one "idle" signal if any were set.
func _clear_all_busy_peers() -> void:
	var was_busy: bool = is_any_remote_peer_busy()
	_table_is_owed = false
	busy_remote_peers.clear()
	if was_busy:
		session_busy_changed.emit(false)


# ===== Player names (host-authoritative roster) =====

## RPC (guest → host): a peer announces its own display name. The host sanitizes
## it at the trust boundary (a guest sends a raw string), records it and
## re-publishes the full roster so every peer learns it.
@rpc("any_peer", "call_remote", "reliable")
func sync_player_name(player_name: String) -> void:
	if not multiplayer.is_server():
		return
	var sender := _get_sender()
	var clean := PlayerIdentity.sanitize(player_name)
	player_names[sender] = clean
	remote_player_name_updated.emit(sender, clean)
	_publish_roster()


## RPC (host → guest, authority): the host pushes the whole name roster. The guest
## adopts it and emits one update per entry so the UI refreshes.
@rpc("authority", "call_remote", "reliable")
func sync_player_roster(roster: Dictionary) -> void:
	for id: int in roster:
		player_names[id] = roster[id]
		remote_player_name_updated.emit(id, roster[id])


## Guest → host: announce our own name (no-op as host; the host seeds its own name
## locally). Sent right after the version handshake is ANNOUNCED (not yet confirmed):
## a version-mismatched peer's name is tolerated on the host and dropped with it on
## disconnect (player_names.erase in _on_peer_disconnected), so no cleanup is missed.
func broadcast_player_name(player_name: String) -> void:
	if multiplayer.is_server() or not is_multiplayer_active():
		return
	_remote_call("sync_player_name", [player_name], 1)


## Host: record our own name and (if peers are present) publish the roster.
func set_host_name(player_name: String) -> void:
	if not multiplayer.is_server():
		return
	player_names[get_my_peer_id()] = player_name
	remote_player_name_updated.emit(get_my_peer_id(), player_name)
	_publish_roster()


## Host: send the full roster to one freshly validated peer (called from main.gd
## on peer_version_validated, alongside the state sync).
func push_roster_to_peer(peer_id: int) -> void:
	if not multiplayer.is_server() or not is_multiplayer_active():
		return
	_remote_call("sync_player_roster", [player_names], peer_id)


## Host: re-publish the whole roster to every connected peer.
func _publish_roster() -> void:
	if not multiplayer.is_server() or not is_multiplayer_active():
		return
	_remote_call("sync_player_roster", [player_names], 0)


## RPC (host → guest, authority): adopt the host's authoritative peer→slot map, then signal so presence
## visuals recolour. Keys survive the transport as ints but are coerced defensively.
@rpc("authority", "call_remote", "reliable")
func sync_slot_table(table: Dictionary) -> void:
	peer_to_slot.clear()
	for k in table:
		peer_to_slot[int(k)] = int(table[k])
	slot_table_synced.emit()


# ===== In-game chat =====

## Longest chat message kept; the rest is clipped. Guards the log + relay frame.
const MAX_CHAT_LEN: int = 200


## Strips control chars (keeps chat one-line) and clamps the length. Applied on
## both send and receive so a crafted peer can't overflow the log.
static func _clean_chat(text: String) -> String:
	var cleaned := ""
	for c: String in text:
		if c.unicode_at(0) >= 32:
			cleaned += c
	cleaned = cleaned.strip_edges()
	return cleaned.substr(0, MAX_CHAT_LEN)


## RPC: a player's chat message reaches every other peer (broadcast, reliable).
@rpc("any_peer", "call_remote", "reliable")
func sync_chat_message(text: String) -> void:
	var sender = _get_sender()
	var cleaned := _clean_chat(text)
	if not cleaned.is_empty():
		remote_chat_message.emit(sender, cleaned)


## Broadcast a chat message to all peers and return the cleaned text, so the
## sender's local echo is identical to what every other peer receives.
func broadcast_chat_message(text: String) -> String:
	var cleaned := _clean_chat(text)
	if not cleaned.is_empty() and is_multiplayer_active():
		_remote_call("sync_chat_message", [cleaned], 0)
	return cleaned


# ===== Table Settings Synchronization =====

## Signal emitted when remote table settings change
signal remote_table_settings_changed(settings: Dictionary)


## RPC: Sync table settings (deployment type, visibility, biome, terrain layout,
## objectives, etc.). Accepted from any peer so guest table changes propagate, except the
## host-owned keys: "game_system" (the table's game system), "terrain_layout" (only
## the host edits the map) and "objectives" (a guest sends objective_edit edits instead),
## dropped here at the one door every peer's settings come through.
@rpc("any_peer", "call_remote", "reliable")
func sync_table_settings(settings: Dictionary) -> void:
	if settings.has("game_system") and _get_sender() != HOST_PEER_ID:
		print("[Network] Ignored game_system from peer %d: the game system is host-owned" % _get_sender())
		settings = settings.duplicate()
		settings.erase("game_system")
	if settings.has("terrain_layout") and _get_sender() != HOST_PEER_ID:
		print("[Network] Ignored terrain_layout from peer %d: only the host edits the map" % _get_sender())
		settings = settings.duplicate()
		settings.erase("terrain_layout")
	if settings.has("objectives") and _get_sender() != HOST_PEER_ID:
		print("[Network] Ignored objectives from peer %d: the host is the only writer" % _get_sender())
		settings = settings.duplicate()
		settings.erase("objectives")
	print("[Network] Received table settings: %s" % str(settings))
	remote_table_settings_changed.emit(settings)


## Broadcast table settings to all peers. Any participant may push table changes
## (matches the plain-broadcast pattern used by every other object sync).
func broadcast_table_settings(settings: Dictionary, target_peer: int = 0) -> void:
	if is_multiplayer_active():
		_remote_call("sync_table_settings", [settings], target_peer)


# ===== Deployment Ready-Sync (host-authoritative game-phase gate) =====
#
# Additive messaging over the SAME command channel every other host-authoritative sync uses (NOT
# @rpc/SceneMultiplayer, which does not work over our relay). Flow:
#   1. Each player clicks "Ready / Fertig aufgestellt" -> set_local_ready(true).
#        - GUEST sends its flag to the host:  _remote_call("_rpc_report_ready", [ready], 1)
#        - HOST records its own flag directly (it IS the authority).
#   2. The HOST tracks a ready-flag per seated slot (_ready_by_slot) and, when EVERY seated player is
#      ready, fires the authoritative deployment->playing transition to ALL peers
#      (_rpc_set_game_phase, broadcast) and applies it locally. A player can un-ready (ready=false)
#      any time before the start fires — that clears the gate.
#   3. Guests never decide the transition; they only report and obey. Core host-authoritative flow is
#      untouched — this is purely additive.

## This client's own ready flag (mirrored to the host). Kept so the UI can toggle it.
var _local_ready: bool = false
var _my_vote := 0            # counts the presses of this player's Ready button: the newest one is the vote
var _votes: Dictionary = {}  # host only: seat -> the number of the vote it holds
## HOST-side roster of ready flags: slot(int) -> bool. Meaningless on a guest.
var _ready_by_slot: Dictionary = {}
var seats_away: Dictionary = {}   # host only: seat -> msec at which its connection was lost; the start waits for them

## UI seam: emitted on the host AND on every peer? No — emitted host-side when the ready tally changes
## (both-ready is `all`), so the host UI can show "waiting for other player (n/total)". Guests drive
## their own local label from is_local_ready() + the phase transition they receive.
signal ready_state_changed(all_ready: bool, ready_count: int, total: int)
## The authoritative game phase arrived (host applied it locally too). main.gd applies it to the army
## manager. Carries an OPRArmyManager.GamePhase value.
signal remote_game_phase_changed(phase: int)
## This player's Ready does not count any more, although they have not withdrawn it.
signal ready_taken_back(no_army: bool)   # true: the army they play with never reached the host
## Host-only: a departed seat's return grace expired (or its table stood again) and seats_away cleared.
signal seat_settled(slot: int)
## This table followed a host and does not any more, whoever ended it.
signal left_as_guest
## Set by main, asked at the host: the seats with a unit that must be on the table and is not.
var undeployed_seats := Callable()
## Set by main: this table's own link is broken and comes back.
var on_the_way_back := Callable()


## This client's current ready flag.
func is_local_ready() -> bool:
	return _local_ready


## Whoever sits in this seat only watches: the game neither waits for them nor asks them.
func watches(seat: int) -> bool:
	return seat_is_watcher.is_valid() and bool(seat_is_watcher.call(seat))


## The player slots currently seated at the table: the host plus every VALIDATED
## connected guest's canonical slot. This is the set that must all be ready before play begins.
## Host-side (a guest has no roster) — deterministic (sorted).
func seated_slots() -> Array:
	var slots: Array = [host_seat]
	for p in connected_peers:
		if validated_peers.get(p, false):
			var s: int = slot_for_peer(p)
			if watches(s):
				continue
			if not slots.has(s):
				slots.append(s)
	slots.sort()
	return slots


## #196 — whether a CONNECTED human occupies this player slot right now. The solo automation
## must never act for such a slot, whatever a (stale) AI designation claims. Works on host
## AND guest: peer_to_slot is host-authoritative and mirrored to guests via the slot-table
## pushes; entries are erased on disconnect, so a vacated slot honestly reads unoccupied.
func slot_has_human_peer(slot: int) -> bool:
	if slot <= 0 or not is_multiplayer_active():
		return false
	for p in peer_to_slot:
		if int(peer_to_slot[p]) == slot:
			return true
	return false


## Host-side: are ALL seated players ready? True only when every seated slot's flag is set.
func all_players_ready() -> bool:
	if not seats_away.is_empty():
		return false
	for s in seated_slots():
		if not bool(_ready_by_slot.get(s, false)):
			return false
	return true


## The battle does not start without a player whose connection is lost until their table stands again (`seat_is_settled`) or
## the time is over and nobody is there. Lost once more before that: the time counts on. Who only watches is no absence.
func _wait_for_seat(slot: int) -> void:
	if not is_host or not is_inside_tree() or watches(slot):
		return
	var since: int = seats_away.get_or_add(slot, Time.get_ticks_msec())
	ready_state_changed.emit(false, ready_count(), seated_slots().size())
	await get_tree().create_timer(maxf(0.0, CoreActivation.CUT_WAIT_S - (Time.get_ticks_msec() - since) / 1000.0)).timeout
	if seats_away.get(slot) == since and slot not in peer_to_slot.values():
		seat_is_settled(slot)


## The start does not wait for `slot` any longer: the votes, armies and trays of the players who are there count.
func seat_is_settled(slot: int) -> void:
	if seats_away.erase(slot):
		ready_state_changed.emit(all_players_ready(), ready_count(), seated_slots().size())
		seat_settled.emit(slot)
		if not (guided_running.is_valid() and bool(guided_running.call())) and all_players_ready():
			start_game_networked()


## Host-only: drop every open Ready vote when guided deployment takes over the start transition.
func clear_ready_votes() -> void:
	if not is_host:
		return
	var voted := _ready_by_slot.keys().filter(func(s: int) -> bool: return s == host_seat or int(slot_to_peer.get(s, 0)) > 0)
	if not voted.is_empty():
		_take_back_ready(voted)
	_ready_by_slot.clear()
	forget_local_ready()


## Clear this table's local Ready flag when guided deployment takes over (keeps army sync state intact).
func forget_local_ready() -> void:
	if not _local_ready:
		return
	_local_ready = false
	ready_state_changed.emit(all_players_ready(), ready_count(), seated_slots().size())


## The host's link stands again, and a start that came due meanwhile is made now. The players who were there when it broke are
## named or missed by the relay right after this, and the start waits for each of them as after any lost connection.
func start_if_nobody_is_named() -> void:
	if connected_peers.is_empty() and all_players_ready():
		start_game_networked()


## Host-side: one seat's ready flag (the invite card's tag per player). A guest has no roster: false.
func is_slot_ready(slot: int) -> bool:
	return bool(_ready_by_slot.get(slot, false))


## Number of seated slots whose ready flag is set (host-side; for the "n/total" readout).
func ready_count() -> int:
	var n := 0
	for s in seated_slots():
		if bool(_ready_by_slot.get(s, false)):
			n += 1
	return n


## Set THIS client's ready flag and propagate it. Single-player is a no-op on the wire (the caller
## starts the game directly). Host records into its own roster and re-checks the gate; a guest reports
## the flag to the host.
func set_local_ready(ready: bool) -> void:
	if ready and awaiting_army_withdrawal():
		return
	_local_ready = ready
	_my_vote += 1
	if not is_multiplayer_active():
		return
	if is_host:
		_host_record_ready(host_seat, ready)
	else:
		_remote_call("_rpc_report_ready", [ready, _my_vote if ready else 0, _my_army], 1)  # to host only


## A start and a replacement can cross. Keep the occupied seat until the host
## has withdrawn our vote during deployment. A late reply belongs to one request.
signal _withdrawal_answer(accepted: bool)
var _withdrawal_ticket := 0


func awaiting_army_withdrawal() -> bool:
	return _withdrawal_ticket != 0


func withdraw_before_replacing_army() -> bool:
	if awaiting_army_withdrawal():
		return false
	_local_ready = false
	_my_vote += 1
	_withdrawal_ticket = Time.get_ticks_usec()
	get_tree().create_timer(VERSION_HANDSHAKE_TIMEOUT).timeout.connect(cancel_army_replacement.bind(_withdrawal_ticket))
	_remote_call("_rpc_report_ready", [false, _withdrawal_ticket], HOST_PEER_ID)
	var accepted: bool = await _withdrawal_answer
	_withdrawal_ticket = 0
	return accepted


func cancel_army_replacement(ticket := 0) -> void:
	if _withdrawal_ticket != 0 and (ticket == 0 or ticket == _withdrawal_ticket):
		_withdrawal_answer.emit(false)


@rpc("authority", "call_remote", "reliable")
func _rpc_ready_withdrawn(ticket: int) -> void:
	if ticket != 0 and ticket == _withdrawal_ticket:
		_withdrawal_answer.emit(true)


## RPC (guest -> host): a guest reports its ready flag; `ticket` is the number of the vote, or of the request that waits for
## the withdrawal. Host-only; ignored elsewhere. A Ready counts only for the import (`army`) that stands here: its player may
## play with one that never came through, and is told so.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_report_ready(ready: bool, ticket := 0, army := 0) -> void:
	if not is_host:
		return
	var sender := _get_sender()
	if not peer_to_slot.has(sender):
		return   # they have left
	var seat := slot_for_peer(sender)
	if ready and guided_running.is_valid() and bool(guided_running.call()):
		_votes[seat] = ticket
		_take_back_ready([seat])
		return
	var stands: bool = army == armies_here.get(seat, 0)
	_votes[seat] = ticket
	_host_record_ready(seat, ready and stands)
	if ready and not stands:
		_take_back_ready([seat], true)
	if not ready and ticket > 0 and army_manager != null and army_manager.is_deployment_phase():
		_remote_call("_rpc_ready_withdrawn", [ticket], sender)


## Host-only: record a slot's ready flag, notify the local UI, and — when every seated player is
## ready — fire the authoritative deployment->playing transition.
func _host_record_ready(slot: int, ready: bool) -> void:
	if not is_host:
		return
	_ready_by_slot[slot] = ready
	var slots := seated_slots()
	ready_state_changed.emit(all_players_ready(), ready_count(), slots.size())
	if all_players_ready():
		start_game_networked()


## Host-only: broadcast the authoritative deployment->playing transition to all peers and apply it
## locally (via remote_game_phase_changed). Clears the ready roster so a later re-deploy re-arms it.
func start_game_networked(from_guide := false) -> bool:
	if not is_host or (on_the_way_back.is_valid() and on_the_way_back.call()) or _table_is_rebuilding():   # the votes wait for the link and the build
		return false
	if not from_guide and guided_running.is_valid() and bool(guided_running.call()):
		return false
	if from_guide and not seats_away.is_empty():
		return false
	# Check the host's phase gate before spending any votes or telling the guests to play.
	if army_manager != null and not army_manager.settle_regiment_drops():
		if not from_guide and not army_manager.army_spawned.is_connected(_retry_ready_start):
			army_manager.army_spawned.connect(_retry_ready_start, CONNECT_ONE_SHOT | CONNECT_DEFERRED)
		return false
	var waiting: Array = undeployed_seats.call() if undeployed_seats.is_valid() else []
	waiting = seated_slots().filter(func(slot: int) -> bool: return waiting.has(slot))
	if not waiting.is_empty():
		if not from_guide:
			_take_back_ready(waiting)
		return false
	_ready_by_slot.clear()
	_local_ready = false
	_remote_call("_rpc_set_game_phase", [OPRArmyManager.GamePhase.PLAYING], 0)  # to guests
	remote_game_phase_changed.emit(OPRArmyManager.GamePhase.PLAYING)  # host applies locally
	return true


## Host-only: its own table speaks against the votes of `slots`. Their players are asked for Ready again.
func _take_back_ready(slots: Array, no_army := false) -> void:
	for slot: int in slots:
		_ready_by_slot.erase(slot)
		if slot == host_seat:
			_rpc_ready_taken_back(_my_vote)
		else:
			_remote_call("_rpc_ready_taken_back", [int(_votes.get(slot, 0)), no_army], int(slot_to_peer[slot]))
	ready_state_changed.emit(false, ready_count(), seated_slots().size())


## RPC (host -> one guest): your Ready number `vote` does not count any more. A newer press has overtaken it: nothing to do.
@rpc("authority", "call_remote", "reliable")
func _rpc_ready_taken_back(vote: int, no_army := false) -> void:
	if vote != _my_vote:
		return
	forget_local_ready()
	ready_taken_back.emit(no_army)


## Recheck the current roster after the importer returns, or after a table/army build ends. A player may have withdrawn Ready.
func _retry_ready_start(_army: OPRApiClient.OPRArmy = null, _models: Array[Node3D] = []) -> void:
	if is_host and all_players_ready():
		start_game_networked()


## Host-only, at the deployment->playing flip of a relay game: hand the relay its one anonymous
## game_meta (system id, faction ids, seated players, version). A LAN game has no relay and sends none.
func send_game_meta(system: String, factions: Array) -> void:
	var mp: MultiplayerPeer = multiplayer.multiplayer_peer if multiplayer != null else null
	if is_host and mp is RelayMultiplayerPeer:
		(mp as RelayMultiplayerPeer).send_game_meta(system, factions, seated_slots().size(), get_game_version())


## RPC (host -> guests): apply the authoritative game phase. Guests obey; they never originate it.
@rpc("authority", "call_remote", "reliable")
func _rpc_set_game_phase(phase: int) -> void:
	# The host may have spent both votes before the guest's withdrawal reached it.
	# Keep that start until this table's last block can form. A newer phase replaces it.
	reset_ready_state()
	if phase == OPRArmyManager.GamePhase.PLAYING and is_instance_valid(army_manager) and not army_manager.settle_regiment_drops():
		army_manager.army_spawned.connect(_retry_remote_start, CONNECT_ONE_SHOT)
		return
	remote_game_phase_changed.emit(phase)


func _retry_remote_start(_army: OPRApiClient.OPRArmy, _models: Array[Node3D]) -> void:
	_rpc_set_game_phase(OPRArmyManager.GamePhase.PLAYING)


## Votes and a deferred start belong to this table. A clear, a load or teardown ends both.
func reset_ready_state() -> void:
	cancel_army_replacement()
	if is_instance_valid(army_manager):
		for retry in [_retry_ready_start, _retry_remote_start]:
			if army_manager.army_spawned.is_connected(retry):
				army_manager.army_spawned.disconnect(retry)
	_ready_by_slot.clear()
	armies_here.clear()
	_armies_out.clear()   # what is still going out was for the old table: it stops
	_my_army = 0
	if _local_ready:
		_rpc_ready_taken_back(_my_vote)


# ===== Generic Object Spawn / Visibility Synchronization =====

## RPC: Reconstruct a copied/pasted object on remote peers from its serialized
## form. Reuses SaveManager._deserialize_object so every supported object type
## (terrain, custom model, miniature, generated terrain, TTS) round-trips with
## the same network_id, keeping later move/delete syncs aligned.
@rpc("any_peer", "call_remote", "reliable")
func spawn_object_data_networked(obj_data: Dictionary) -> void:
	if str(obj_data.get("type", "")) in ["terrain", "sandbox_terrain"] and _get_sender() > HOST_PEER_ID:
		return
	var main = get_node_or_null("/root/Main")
	if main == null or main.save_manager == null:
		return
	await main.save_manager._deserialize_object(obj_data)


## Broadcast a freshly created (pasted/duplicated) object to all peers.
func broadcast_object_data_spawn(obj_data: Dictionary) -> void:
	if not is_multiplayer_active():
		return
	if not _validate_rpc_ready("broadcast_object_data_spawn"):
		return
	_remote_call("spawn_object_data_networked", [obj_data], 0)


## RPC: Mirror a generic object's visibility (delete = hide, undo = show) by
## network_id. OPR unit models keep using sync_model_wounds; this covers the
## plain nodes (terrain, custom minis, TTS) that the wounds path does not.
@rpc("any_peer", "call_remote", "reliable")
func sync_object_visibility(object_id: int, is_visible: bool) -> void:
	var object_manager = get_node_or_null("/root/Main/ObjectManager")
	if object_manager == null:
		return
	var from_guest := _get_sender() > HOST_PEER_ID
	for child in object_manager.get_children():
		if child.has_meta("network_id") and int(child.get_meta("network_id")) == object_id:
			if not (from_guest and UnitUtils.is_terrain(child)):
				DeletedState.apply(child, not is_visible)
			break


@rpc("any_peer", "call_remote", "reliable")
func sync_object_lock(object_id: int, locked: bool) -> void:
	var manager = get_node_or_null("/root/Main/ObjectManager")
	var piece = manager.find_by_network_id(object_id) if manager else null
	if piece:
		manager.set_object_locked(piece, locked)
	elif manager and manager.pending_imports.has(object_id):
		manager.pending_imports[object_id]["locked"] = locked


func broadcast_object_lock(object_id: int, locked: bool) -> void:
	if is_multiplayer_active() and _validate_rpc_ready("broadcast_object_lock"):
		_remote_call("sync_object_lock", [object_id, locked], 0)


## Broadcast a generic object's visibility change to all peers.
func broadcast_object_visibility(object_id: int, is_visible: bool) -> void:
	if not is_multiplayer_active():
		return
	if not _validate_rpc_ready("broadcast_object_visibility"):
		return
	_remote_call("sync_object_visibility", [object_id, is_visible], 0)


# ===== Army Import Synchronization (Batched) =====

## Signals for batched army sync
signal remote_army_header_received(player_id: int, army_name: String, unit_count: int)
signal remote_army_unit_received(unit_data: Dictionary, objects_data: Array, player_id: int)
signal remote_army_complete_received(player_id: int, rule_descriptions: Dictionary, spells: Array)

## Delay between unit batch RPCs to pace large armies gracefully (the relay limit is
## 2000 msg/s, so this is comfort-pacing, not a hard requirement). The sender pauses
## presence broadcasts during sync.
const ARMY_BATCH_DELAY_MS: int = 250


## Never use slot_for_peer's offline fallback for an incoming army. An unmapped
## transport id can happen to equal a real slot. Log locally, without echoing.
func _accept_army_frame(peer: int, slot: int, valid_unit: bool = true) -> bool:
	var mapped := int(peer_to_slot.get(peer, 0))
	if valid_unit and slot > 0 and mapped > 0 and (mapped == slot or (
			peer == HOST_PEER_ID and not peer_to_slot.values().has(slot))):
		return true
	push_warning("[Network] Refused army from peer %d for seat %d" % [peer, slot])
	return false


## A serialized model binds by unit id and by slot-banded network id. Neither
## may resolve to another player's live object, including a regiment tray.
func _army_unit_matches(slot: int, data: Dictionary, objects: Array) -> bool:
	var props = data.get("unit_properties")
	var uid := str(data.get("unit_id", ""))
	if not props is Dictionary or props.get("player_id") != slot or uid.is_empty():
		return false
	if data.get("player_id", slot) != slot or not data.get("models", []) is Array:
		return false
	if army_manager != null:
		var existing := army_manager.get_game_unit_by_id(uid)
		if existing != null and existing.unit_properties.get("player_id") != slot:
			return false
	for model in data.get("models", []):
		if not model is Dictionary or model.get("player_id", slot) != slot:
			return false
		var fields = model.get("properties", {})
		if not fields is Dictionary or fields.get("player_id", slot) != slot:
			return false
	for obj in objects:
		if not obj is Dictionary or obj.get("type") != "opr_unit" or obj.get("game_unit_id") != uid:
			return false
		if not _army_object_matches(slot, obj):
			return false
	return not data.has("regiment") or _army_object_matches(slot, data.regiment)


func _army_object_matches(slot: int, obj: Variant) -> bool:
	if not obj is Dictionary or obj.get("player_id", slot) != slot:
		return false
	var id = obj.get("network_id")
	return id is int and id >= slot * OPRArmyManager.OPR_NET_ID_SLOT_STRIDE \
		and id < (slot + 1) * OPRArmyManager.OPR_NET_ID_SLOT_STRIDE


## RPC: Army sync header — announces incoming army import
@rpc("any_peer", "call_remote", "reliable")
func sync_army_header(player_id: int, army_name: String, unit_count: int, number := 0) -> void:
	var sender := _get_sender()
	if not _accept_army_frame(sender, player_id):
		return
	print("[Network] Army header from peer %d: '%s' (%d units, player_id=%d)" % [sender, army_name, unit_count, player_id])
	armies_on_their_way[player_id] = sender
	army_numbers[player_id] = number
	remote_army_header_received.emit(player_id, army_name, unit_count)


## RPC: Army sync unit — one unit + its model objects
@rpc("any_peer", "call_remote", "reliable")
func sync_army_unit(unit_data: Dictionary, objects_data: Array, player_id: int, number := 0) -> void:
	if number != army_numbers.get(player_id, 0):
		return   # a newer import has taken its place
	var sender := _get_sender()
	if not _accept_army_frame(sender, player_id, _army_unit_matches(player_id, unit_data, objects_data)):
		return
	var unit_name: String = unit_data.get("unit_properties", {}).get("name", "?")
	print("[Network] Army unit from peer %d: '%s' (%d objects)" % [sender, unit_name, objects_data.size()])
	remote_army_unit_received.emit(unit_data, objects_data, player_id)


## RPC: Army sync complete — all units sent
@rpc("any_peer", "call_remote", "reliable")
func sync_army_complete(player_id: int, rule_descriptions: Dictionary, spells: Array = [], number := 0) -> void:
	var sender := _get_sender()
	if not _accept_army_frame(sender, player_id):
		return
	if number != army_numbers.get(player_id, 0):
		if not is_host and sender != HOST_PEER_ID and not _table_is_owed and number > int(army_numbers.get(player_id, 0)):
			ask_for_the_table()
		return
	print("[Network] Army complete from peer %d (player_id=%d, %d rule descriptions, %d spells)" % [sender, player_id, rule_descriptions.size(), spells.size()])
	remote_army_complete_received.emit(player_id, rule_descriptions, spells)


## Broadcast army import in batches to all peers
func broadcast_army_batched(
	units_data: Array[Dictionary],
	objects_per_unit: Array[Array],
	player_id: int,
	army_name: String,
	rule_descriptions: Dictionary
) -> void:
	if not is_multiplayer_active():
		return
	var number := Time.get_ticks_usec()
	_armies_out[player_id] = number   # an older import of this seat that is still going out stops
	if player_id == get_my_player_slot():
		_my_army = number
	if not may_create_units_for_slot(player_id):
		push_warning("[Network] Refused outgoing army for seat %d: this peer cannot import there" % player_id)
		return
	if units_data.size() != objects_per_unit.size():
		push_warning("[Network] Refused outgoing army for seat %d: unit and object batch counts differ" % player_id)
		return
	for i in units_data.size():
		if not _army_unit_matches(player_id, units_data[i], objects_per_unit[i]):
			push_warning("[Network] Refused outgoing army unit for seat %d" % player_id)
			return
	if not _validate_rpc_ready("broadcast_army_header"):
		return

	# 1. Header
	_remote_call("sync_army_header", [player_id, army_name, units_data.size(), number], 0)

	# 2. Units with delay between each
	for i in range(units_data.size()):
		await get_tree().create_timer(ARMY_BATCH_DELAY_MS / 1000.0).timeout
		if _armies_out.get(player_id, 0) != number or not _validate_rpc_ready("broadcast_army_unit_%d" % i):
			return
		var objs: Array = objects_per_unit[i] if i < objects_per_unit.size() else []
		_remote_call("sync_army_unit", [units_data[i], objs, player_id, number], 0)

	# 3. Complete — carries the army's rule descriptions so remote tooltips resolve, and its spell list: only the
	# importing table read the army book, and the other table's state and save must have it too.
	await get_tree().create_timer(ARMY_BATCH_DELAY_MS / 1000.0).timeout
	if _armies_out.get(player_id, 0) == number and _validate_rpc_ready("broadcast_army_complete"):
		var spells: Array = army_manager.get_all_player_spells().get(player_id, []) if army_manager != null else []
		_remote_call("sync_army_complete", [player_id, rule_descriptions, spells, number], 0)


# ===== Runtime Unit Creation (Reinforcement / Split / Spawn) =====
#
# The army batch above only ever runs at IMPORT time: a whole roster, announced by a header and
# closed by a complete. The unit-creating rules make a single unit in the MIDDLE of a game, with
# no roster around it, so they get their own one-shot message instead of a one-unit batch (a
# header/complete pair would drag the loading overlay and the presence pause across a Split).
#
# ---------------------------------------------------------------------------------------------
# WHO MINTS THE network_id — the decision this channel rests on.
#
# An OPR-owned network_id is `slot * OPR_NET_ID_SLOT_STRIDE + counter` (opr_army_manager.gd:406).
# The SLOT is the durable, host-assigned identity: monotonic, never recycled within a session,
# and occupied by at most one peer at a time. The stride therefore already partitions the id
# space into per-slot bands that no two slots can ever share — network_id_namespace_test.gd
# pins exactly that. The low counter is client-local, but it is only ever the LOW half of an id.
#
# So the collision the restore-lock warns about (main.gd:12712-12715) is a LOCAL one: two builds
# on ONE client mutating the shared _object_counter and _loaded_game_units at the same time. It
# is not a distributed allocation race, and it is not cured by routing allocation through the
# host.
#
# Hence: authority is per BAND, not per session. A peer may mint ids in a band it owns —
# a guest in its own slot, the host additionally in every slot no live peer occupies (AI players,
# seats nobody joined). A guest whose Split fires resolves it immediately in its own band; no
# request/grant round trip, so no correlation ids, no pending-creation state to reconcile after a
# reconnect, and no failure mode where the rule stalls because the host is busy rebuilding an
# army. The host round trip would buy nothing the stride does not already give us, and it would
# put a network wait inside a rules resolution.
#
# What the round trip WOULD have caught is a peer creating in someone else's band, so that is
# checked directly and refused loudly (may_create_units_for_slot below) instead of being made
# structurally impossible at the cost of a latency hop.
#
# The receiver additionally water-marks its bare low counter from every unit it takes in, exactly
# as the army batch does (main.gd:12920-12935), so a band stays monotone even when its ownership
# moved (host imported for slot 2 before the guest holding slot 2 joined).
# ---------------------------------------------------------------------------------------------

## A unit was created mid-game on a remote peer and is now built here. `origin` is the rule that
## made it ("reinforcement" / "split" / "spawn" / "" when unstated) so the log can name it.
signal remote_unit_created(game_unit: GameUnit, origin: String)

## Wire-format version of a unit-created payload. Bumped when the envelope's meaning changes; the
## receiver refuses a version it does not know rather than half-building a unit.
const UNIT_CREATED_WIRE_VERSION: int = 1

## unit_ids whose creation is being built right now. Model spawning awaits (GLB downloads, frame
## yields), so the units_dict registration that _deserialize_object performs lands only at the END
## of a build; a duplicate delivery arriving inside that window would sail past a plain
## game_units.has() check and build the unit twice. This is the guard for that window; the
## game_units check covers everything after it.
var _units_created_in_flight: Dictionary = {}   # Dictionary[String, bool]


## Are we the session host? A seam over multiplayer.is_server() so the band rule below can be
## driven from BOTH roles in a test — a real guest needs a real socket pair, which no unit-level
## suite can stand up, and the guest branch is the half that must not be taken on trust.
func _is_session_host() -> bool:
	return multiplayer.is_server()


## Whether THIS peer may mint OPR network_ids in `slot`'s band — see the block comment above.
## Outside a session everything is ours. In a session: our own slot always; for the host also
## every slot no live peer occupies. A guest cannot see slot_to_peer (host-only), and does not
## need to: it owns exactly one band.
func may_create_units_for_slot(slot: int) -> bool:
	if slot <= 0:
		return false
	if not is_multiplayer_active():
		return true
	if slot == get_my_player_slot():
		return true
	if _is_session_host():
		return not slot_has_human_peer(slot)
	return false


## Serialize a mid-game unit for the wire: the unit itself (same shape the army batch and the save
## file use — to_dict plus model_positions plus the AoF:R tray) and one serialized object per live
## model, so the receiver can rebuild the models through the ordinary load path.
##
## Public because the SENDER side has to be assertable without a socket: a test builds the payload,
## feeds it to sync_unit_created and compares the rebuilt unit against the original.
func build_unit_created_payload(unit: GameUnit, origin: String = "") -> Dictionary:
	if unit == null:
		return {}
	var main := get_node_or_null("/root/Main")
	var sm = main.save_manager if main != null else null

	var unit_dict: Dictionary = unit.to_dict()
	var model_positions: Array = []
	var objects: Array = []
	for model in unit.models:
		if model.node != null and is_instance_valid(model.node):
			model_positions.append({
				"position": [model.node.global_position.x, 0.0, model.node.global_position.z],
				"rotation": [model.node.rotation_degrees.x, model.node.rotation_degrees.y, model.node.rotation_degrees.z],
				"visible": model.node.visible
			})
			if sm != null:
				var obj_data: Dictionary = sm._serialize_object(model.node)
				if not obj_data.is_empty():
					objects.append(obj_data)
		else:
			model_positions.append(null)
	unit_dict["model_positions"] = model_positions

	# AoF:R — a unit that was formed into a movement tray ships the block too, exactly as the army
	# broadcast does (game_unit.to_dict() omits it).
	if army_manager != null and army_manager.regiments.has(unit.unit_id):
		var reg = army_manager.regiments[unit.unit_id]
		if reg != null and is_instance_valid(reg.tray):
			unit_dict["regiment"] = reg.to_dict()

	return {
		"v": UNIT_CREATED_WIRE_VERSION,
		"unit": unit_dict,
		"objects": objects,
		"player_id": int(unit.unit_properties.get("player_id", 0)),
		"origin": origin,
	}


## Broadcast a unit a rule just created mid-game to every peer. Called by the local factory
## (OPRArmyManager.create_runtime_unit) AFTER the unit stands on the table, so the payload carries
## the real model positions and the ids this peer minted.
##
## Silent outside a session. Refuses — loudly — when this peer is not the authority for the unit's
## band, because the ids in that payload would then be somebody else's to hand out.
func broadcast_unit_created(unit: GameUnit, origin: String = "") -> void:
	if unit == null:
		return
	if not is_multiplayer_active():
		return
	var slot: int = int(unit.unit_properties.get("player_id", 0))
	if not may_create_units_for_slot(slot):
		push_warning("[Network] Refusing to broadcast a unit created for slot %d — this peer is not that band's id authority (unit '%s')" % [slot, unit.unit_id])
		return
	if not _validate_rpc_ready("broadcast_unit_created"):
		return
	var payload: Dictionary = build_unit_created_payload(unit, origin)
	if payload.is_empty():
		return
	print("[Network] Unit created mid-game -> wire: '%s' (slot %d, %d models, origin='%s')" % [
		str(unit.unit_properties.get("name", "?")), slot, payload.get("objects", []).size(), origin])
	_remote_call("sync_unit_created", [payload], 0)


## RPC: build a unit another peer created mid-game.
##
## IDEMPOTENT on unit_id (which is `unix_time + "_" + randi()`, game_unit.gd:557 — unique across
## peers without coordination): an already-known or currently-building unit is dropped. The model
## layer has its own second net underneath, find_by_network_id in save_manager._deserialize_object,
## which rebinds a duplicate model instead of doubling it.
##
## Takes the RESTORE LOCK for the whole build. A creation that lands in the middle of an army batch
## therefore queues behind it instead of racing it: both paths mutate _loaded_game_units and
## _object_counter, and that is precisely the interleave the lock exists for.
@rpc("any_peer", "call_remote", "reliable")
func sync_unit_created(payload: Dictionary) -> void:
	var sender := _get_sender()
	if int(payload.get("v", 0)) != UNIT_CREATED_WIRE_VERSION:
		push_warning("[Network] Ignoring unit-created from peer %d: wire version %s, expected %d" % [
			sender, str(payload.get("v", "?")), UNIT_CREATED_WIRE_VERSION])
		return
	var unit_dict: Dictionary = payload.get("unit", {})
	var unit_id: String = str(unit_dict.get("unit_id", ""))
	if unit_id.is_empty():
		return
	if _units_created_in_flight.has(unit_id):
		print("[Network] Unit-created '%s' from peer %d ignored — already building it" % [unit_id, sender])
		return
	if army_manager != null and army_manager.game_units.has(unit_id):
		print("[Network] Unit-created '%s' from peer %d ignored — already here" % [unit_id, sender])
		return

	var main := get_node_or_null("/root/Main")
	if main == null or army_manager == null or main.save_manager == null:
		return
	_units_created_in_flight[unit_id] = true
	await _build_created_unit(unit_dict, payload.get("objects", []), str(payload.get("origin", "")), main)
	_units_created_in_flight.erase(unit_id)


## The build itself, split out so the in-flight guard is released on every exit path.
func _build_created_unit(unit_dict: Dictionary, objects: Array, origin: String, main: Node) -> void:
	var sm = main.save_manager
	var om = main.object_manager
	var unit_id: String = str(unit_dict.get("unit_id", ""))

	# Serialize against a concurrent army build / join state-sync — same mutex, same reason. The
	# generation keeps a build superseded by a connection drop from freeing the re-sync's lock.
	var restore_gen: int = await sm.begin_restore()

	# Water-mark the BARE low counter (strip the slot band) before anything allocates, so an id we
	# mint later can never land on one this payload already carries.
	if om != null:
		var max_counter: int = om._object_counter
		for obj_data in objects:
			if obj_data is Dictionary:
				var nid := int((obj_data as Dictionary).get("network_id", 0))
				var c := (nid % OPRArmyManager.OPR_NET_ID_SLOT_STRIDE) if nid >= OPRArmyManager.OPR_NET_ID_SLOT_STRIDE else nid
				if c > max_counter:
					max_counter = c
		om._object_counter = max_counter

	var built: GameUnit = null
	# Prefer the local factory when this build has it, so both peers construct the unit through the
	# very same code. The WIRE stays authoritative for identity — the factory mints its own unit_id
	# and network_ids, which would leave the two tables unable to address each other's models — so
	# the factory's output is re-stamped with the transmitted ids, and any factory that does not
	# hand back a usable unit falls through to the load path below.
	if army_manager.has_method("create_runtime_unit"):
		built = _build_via_runtime_factory(unit_dict, objects, origin)

	if built == null:
		# The proven load path: GameUnit.from_dict into save_manager's staging dict, then the ordinary
		# object deserializer builds every model through create_model_from_properties, stamps the
		# transmitted network_id and wires node <-> model <-> unit (restore_game_unit_state also
		# registers the unit in army_manager.game_units).
		var game_unit := GameUnit.from_dict(unit_dict)
		if game_unit == null:
			sm.end_restore(restore_gen)
			return
		# ADDITIVE on purpose: _deserialize_game_units() clears the staging dict, which would drop an
		# army build that is queued behind us.
		sm._loaded_game_units[unit_id] = {
			"game_unit": game_unit,
			"model_positions": unit_dict.get("model_positions", []),
			"regiment": unit_dict.get("regiment", null)
		}
		# The models of a mid-game unit are usually already cached (a reinforcement is the same
		# profile as its source), but a spawned creature may be a first sighting.
		await _ensure_models_for_created_unit(unit_dict, objects)
		await sm._deserialize_objects(objects)
		built = army_manager.get_game_unit_by_id(unit_id)
		# A unit whose models all failed to build must not linger half-registered.
		if built == null:
			army_manager.game_units[unit_id] = game_unit
			built = game_unit
		var reg_data = unit_dict.get("regiment", null)
		if reg_data != null and army_manager.has_method("restore_regiment"):
			army_manager.restore_regiment(
				built,
				int(reg_data.get("frontage", 5)),
				sm._array_to_vector3(reg_data.get("tray_pos", [0, 0, 0])),
				float(reg_data.get("tray_rot_y", 0.0)),
				int(reg_data.get("wounds_taken", 0)),
				int(reg_data.get("network_id", -1)),
				reg_data.get("picked", {})
			)

	sm.end_restore(restore_gen)
	if built == null:
		return
	print("[Network] Built mid-game unit '%s' (%d models, origin='%s')" % [
		str(unit_dict.get("unit_properties", {}).get("name", "?")), objects.size(), origin])
	remote_unit_created.emit(built, origin)


## Run the local runtime factory and re-stamp the wire's identity onto what it produced. Returns
## null when the factory is absent or gave back something unusable, so the caller falls back.
func _build_via_runtime_factory(unit_dict: Dictionary, objects: Array, origin: String) -> GameUnit:
	var props: Dictionary = unit_dict.get("unit_properties", {})
	var player_id: int = int(props.get("player_id", 1))
	var positions: Array = []
	for entry in unit_dict.get("model_positions", []):
		if entry is Dictionary:
			# A payload is remote input: read it defensively rather than indexing it. A short or
			# malformed position array must not take the receiver down.
			var raw = (entry as Dictionary).get("position", [])
			if raw is Array and (raw as Array).size() >= 3:
				positions.append(Vector3(float(raw[0]), 0.0, float(raw[2])))
			else:
				positions.append(Vector3.ZERO)
	var made = army_manager.create_runtime_unit(props, player_id, positions, origin)
	var unit := made as GameUnit
	if unit == null or unit.models.is_empty():
		return null
	# Identity from the wire, not from this peer's counters.
	var minted_id: String = unit.unit_id
	var wire_id: String = str(unit_dict.get("unit_id", ""))
	if minted_id != wire_id:
		army_manager.game_units.erase(minted_id)
		unit.unit_id = wire_id
		unit.initialize_caster_points()   # its second pool is named after the unit
	army_manager.game_units[wire_id] = unit
	# Each model takes the network_id its counterpart carries, matched by model_index.
	var id_by_index: Dictionary = {}
	for obj_data in objects:
		if obj_data is Dictionary:
			id_by_index[int((obj_data as Dictionary).get("model_index", 0))] = int((obj_data as Dictionary).get("network_id", 0))
	for i in unit.models.size():
		var node = unit.models[i].node
		if node != null and is_instance_valid(node) and id_by_index.has(i):
			node.set_meta("network_id", int(id_by_index[i]))
	return unit


## Download the GLBs a created unit needs before its models are spawned, so they come up as real
## models rather than placeholders. Mirrors the army batch's single ensure_models call.
func _ensure_models_for_created_unit(unit_dict: Dictionary, objects: Array) -> void:
	if army_manager == null or army_manager.model_library == null:
		return
	var props: Dictionary = unit_dict.get("unit_properties", {})
	var faction: String = str(props.get("faction_folder", ""))
	if faction.is_empty():
		return
	var specs: Array = []
	var seen: Dictionary = {}
	var unit_name: String = str(props.get("name", ""))
	if not unit_name.is_empty():
		seen[unit_name] = true
		specs.append({"faction": faction, "unit_name": unit_name})
	# Variant-reworked factions key on the RESOLVED per-model glb_name, not the unit name.
	for obj_data in objects:
		if obj_data is Dictionary:
			var key: String = str((obj_data as Dictionary).get("glb_name", ""))
			if not key.is_empty() and not seen.has(key):
				seen[key] = true
				specs.append({"faction": faction, "unit_name": key})
	if not specs.is_empty():
		await army_manager.model_library.ensure_models(specs)


# ===== Camera Position Synchronization =====

## Signal emitted when a remote player's camera position is received
signal remote_camera_position_updated(peer_id: int, pos_x: float, pos_y: float, pos_z: float)


## RPC: Sync camera position (unreliable for performance)
@rpc("any_peer", "call_remote", "unreliable")
func sync_camera_position(pos_x: float, pos_y: float, pos_z: float) -> void:
	var sender = _get_sender()
	remote_camera_position_updated.emit(sender, pos_x, pos_y, pos_z)


## Broadcast camera position to all peers
func broadcast_camera_position(pos: Vector3) -> void:
	if is_multiplayer_active():
		_remote_call("sync_camera_position", [pos.x, pos.y, pos.z], 0)


# === Transport(X) embark sync (NML-105) =====================================================

## Embark/disembark state flip, id-addressed like sync_model_wounds. The destroyed-transport
## cargo SPILL needs no RPC of its own: the killing wound already syncs, and each peer's
## dead-parking choke point derives the identical spill deterministically. Tray slot order may
## differ per peer (cosmetic only — disembark addresses the UNIT, never a slot).
## `exit`: all that getting out has changed (`TransportExit.of`), in this one message.
func broadcast_unit_embark(unit_id: String, transport_id: String, embarked: bool, exit := {}) -> void:
	if not is_multiplayer_active():
		return
	if not _validate_rpc_ready("broadcast_unit_embark"):
		return
	_remote_call("sync_unit_embark", [unit_id, transport_id, embarked, exit], 0)


## Who is outside here already only takes the places and the marks: the same message twice changes nothing. A guest's new start belongs
## to the places: where a sort has overtaken them, the host does not hear of it.
func sync_unit_embark(unit_id: String, transport_id: String, embarked: bool, exit := {}) -> void:
	if army_manager == null:
		return
	var unit := army_manager.get_game_unit_by_id(unit_id)
	if unit == null:
		return
	var sorted := _command_sorts < table_number.sorts   # a sort its sender had not seen yet has emptied every transport
	if embarked:
		var tr := army_manager.get_game_unit_by_id(transport_id)
		if tr != null and not sorted:
			army_manager.set_unit_embarked(unit, tr, true)   # gate re-runs peer-side (idempotent)
		return
	if not sorted:
		army_manager.set_unit_embarked(unit, null, false, Vector3.INF, [] if exit.is_empty() else TransportExit.boarding_spots(unit))
		move_objects_batch_networked(exit.get("at", []))
		for pose: Array in exit.get("poses", []):
			sync_regiment_pose.callv(pose)
		if not exit.get("start", {}).is_empty():
			command_received.emit("activation_start", exit["start"], _get_sender())
	var marks: Dictionary = exit.get("marks", {})   # the marks of the round are not the sort's
	for id: String in marks:
		for key: String in marks[id]:
			sync_unit_property(id, key, marks[id][key])
