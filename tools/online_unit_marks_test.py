"""Every rule mark read at the table needs a sender and a receiving property."""

from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "scripts"

# What a unit keeps for good (`KEPT_BY_A_SORT`) arrives with it, but for these: they are chosen when it is there.
CHOSEN_IN_DEPLOYMENT = {"aura_picks", "command_picks", "vanguard_from"}

OTHER_PATHS = {
    "ambush_reserve",  # reserve visibility message
    "cargo_unit_ids", "embark_return_spots", "embarked_in",  # unit_embark
    "coordinate_bearer",  # coordinate_activation, and the whole table at a rejoin
    "origin", "origin_round", "recycled",  # created with the replacement
    "spell_records", "spell_tokens",  # sync_spell_mods
    "aura_granted",  # derived from the aura picks
}
LOCAL = {
    "lesson_tag",  # tutorial unit
    "mission_reserve",  # guided setup is offline
    "reanimation_aura_ended",  # deduplicates a log line
    "teleport_to", "teleport_used_this_activation",  # local activation in progress
    "aura_picks_fixed",  # pre-deployment prompt state, separate from the picks
}

# Every mark that belongs to the battle. A new one goes in here, or into `KEPT_BY_A_SORT` when a sorted table must keep it.
GONE_WITH_A_SORT = set("""
act_moved_round activated_via_coordinate activation_started_round ambush_arrived_round
ambush_redeploy_used ambush_return_round aura_kept bounding_roll cargo_unit_ids caster_pick coordinate_bearer
dangerous_morale_pending dangerous_morale_taken dash_round delayed_action_round
disembarked_round embark_return_spots embarked_in exit_move_round fired_round fought_round
hand_wounds hero_tests_morale hit_and_run_round ignore_feat_used_protection_feat limited_used
mind_control_moved_round mission_arrival_round morale_owed moved_round piercing_spot_markers piercing_spot_round
piercing_tag_markers piercing_tag_source piercing_tag_used precision_tag_used
precision_target_used ravage_round reanimated_round reanimation_aura_ended reckless_ap_round
reckless_backfire_round reckless_rolled_round regenerative_strength_round regiment_wounds_taken
reinforcement_due_round reinforcement_spent retreating_strike_round second_wind_used
shot_feat_used_piercing_feat shot_feat_used_precision_feat shot_round spawn_offered_round
spawn_spent speed_debuff speed_feat_used_speed_feat speed_feat_used_speed_feat_aura
spell_move_mod spell_range_mod spell_records spell_tokens spot_markers spotted_round
start_landing strafe_round surprise_attack_used tag_markers teleport_activation teleport_to
teleport_used_this_activation utility_buff_round vengeance_markers versatile_pick
versatile_pick_round vs_mark_round
""".split())

# Army state outside the unit-property channel.
ARMY_LOCAL = {
    "pending_round_start", "open_arrivals",  # save checkpoints
    "rapid_round_one_done",  # round one setup
    "redeploy_done",  # deployment progress
    "second_wind_start",  # deterministic army size at setup
    "second_wind_declined",  # host offer
    "pending_replies", "replied_ids", "ai_took_last_activation",  # co-op turn scheduling
}


def resolve_keys(source):
    """Match literal keys and the same keys named by a string constant."""
    constants = dict(re.findall(r'const (\w+)(?:: String)?\s*:?=\s*"(\w+)"', source))
    def literal(match):
        name = match[1]
        return f'"{constants[name]}"' if name in constants else match[0]

    return re.sub(r'(?<=[(,\[ ])(?:\w+\.)?([A-Z][A-Z_0-9]+)\b', literal, source)


def reads(source, field):
    """Literal reads on a unit or on a local alias of its properties, excluding assignments."""
    for body in re.split(r"(?m)^(?:static )?func ", source):
        aliases = re.findall(rf"var (\w+)[^=\n]*=[^\n]*?\b{field}\s*\n", body)
        props = r"\b(?:" + "|".join([field, *aliases]) + r")"
        yield from re.findall(props + r'\s*(?:\.(?:get|has|get_or_add)\(\s*|\[\s*)["\'](\w+)["\'](?!\s*\]\s*=(?!=))', body)
        yield from re.findall(props + r"\.(\w+)\b(?!\s*(?:\(|=(?!=)))", body)


def writes(source, field):
    """Literal assignments to a unit or to a local alias of its properties."""
    for body in re.split(r"(?m)^(?:static )?func ", source):
        aliases = re.findall(rf"var (\w+)[^=\n]*=[^\n]*?\b{field}\s*\n", body)
        yield from re.findall(r"\b(?:" + "|".join([field, *aliases]) + r')\[\s*"(\w+)"\s*\]\s*=(?!=)', body)


def mapping(source, name):
    body = re.search(rf"const {name} := {{([^}}]+)}}", source)[1]
    return dict(re.findall(r'"([^"]+)":\s*"([^"]+)"', body))


def assert_rule_marks_travel():
    scripts = {p: re.sub(r"#.*", "", p.read_text()) for p in SCRIPTS.rglob("*.gd")}
    table = resolve_keys("\n".join(scripts.values()))
    kept = set(re.findall(r'"(\w+)"', re.search(r"const KEPT_BY_A_SORT[^=]*= \[(.*?)\n\]", scripts[SCRIPTS / "game_unit.gd"], re.S)[1]))
    named = set(reads(table, "unit_properties"))
    required = named - (kept - CHOSEN_IN_DEPLOYMENT) - OTHER_PATHS - LOCAL
    senders = set(re.findall(
        r'(?:_sync_unit_(?:latch|property)|broadcast_unit_property)\([^,]+,\s*"(\w+)"\s*,(?!\s*null\b)', table
    ))
    network = scripts[SCRIPTS / "network_manager.gd"]
    props = re.search(r"const SYNCABLE_UNIT_PROPERTIES[^=]*= \[(.*?)\n\]", network, re.S)[1]
    marks = re.search(r"const ROUND_MARKS[^=]*= \[(.*?)\n\]", scripts[SCRIPTS / "game_unit.gd"], re.S)[1]
    allowed = set(re.findall(r'"(\w+)"', props + marks))

    # An exit from a transport carries its marks in its own message.
    if "TransportExit.of(" in scripts[SCRIPTS / "radial_menu_controller.gd"]:
        marks = re.search(r"const MARKS := \[([^\]]+)\]", scripts[SCRIPTS / "transport_exit.gd"])[1]
        senders.update(re.findall(r'"(\w+)"', marks))

    # Core deltas use a variable key. Follow the actual names crossing the bindings.
    activation = scripts[SCRIPTS / "solo/core_activation.gd"]
    required.update(mapping(activation, "STEP_STAMPS").values())
    flags = mapping(activation, "PRECISION_FLAGS").values()
    required.update(flags)
    if "_sync_unit_property(gu, PRECISION_FLAGS[" in activation:
        senders.update(flags)
    rust = (ROOT / "core/nml-core/src/activation.rs").read_text()
    names = mapping(activation, "STAMP_KEYS")
    for group, key in [("stamps", "prop"), ("pools", "key")]:
        body = re.search(rf"fn {group}_of\(.*?\n}}", rust, re.S)[0]
        keys = {names.get(k, k) for k in re.findall(r'\("(\w+)",', body)}
        # A mark that only some units have is pushed beside the function and lands with the others.
        keys |= {names.get(k, k) for k in re.findall(rf'\b{group}\.push\(\("(\w+)",', rust)}
        assert keys
        required.update(keys)
        land = activation.split(f"func _land_{group}(", 1)[1].split("\nstatic func ", 1)[0]
        if f"_sync_unit_property(gu, {key}, value)" in land:
            senders.update(keys)
    # Own steps land first. A local write here suppresses the subsequent equal delta.
    own = activation.split("func _land_own_step(", 1)[1].split("\nstatic func ", 1)[0]
    if "_sync_unit_property(gu, key, round_no)" not in own:
        senders.difference_update({"hit_and_run_round", "dash_round"})

    army = set(reads(table, r"_?rule_state(?:\(\))?")) - ARMY_LOCAL
    # In a two-human game the host spends. In co-op either table can spend, including for the AI.
    if all('send_command("second_wind_spent"' in scripts[SCRIPTS / "solo" / filename]
           for filename in ("second_wind_prompt.gd", "solo_controller.gd")):
        army.discard("second_wind_round_uses")

    named |= required | allowed | senders | set(writes(table, "unit_properties"))
    assert not kept & GONE_WITH_A_SORT and named <= kept | GONE_WITH_A_SORT, {
        "Sort Table: nobody has said whether it stays": sorted(named - kept - GONE_WITH_A_SORT),
        "in both lists": sorted(kept & GONE_WITH_A_SORT)
    }
    assert not army and required <= (allowed & senders), {
        "no army sender": sorted(army),
        "no sender": sorted(required - senders), "receiver refuses": sorted(required - allowed)
    }
