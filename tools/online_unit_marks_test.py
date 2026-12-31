"""Every rule mark read at the table needs a sender and a receiving property."""

from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "scripts"

# Roster, base and model data arrive with the unit.
ROSTER = set("""
attached_heroes attached_to base_depth_mm base_is_oval base_is_square base_size_round
base_width_mm cost custom_name defense display_suffix faction_folder game_system
item_grants name player_id quality regiment_mode rule_descriptions size special_rules
""".split())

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


def mapping(source, name):
    body = re.search(rf"const {name} := {{([^}}]+)}}", source)[1]
    return dict(re.findall(r'"([^"]+)":\s*"([^"]+)"', body))


def assert_rule_marks_travel():
    scripts = {p: re.sub(r"#.*", "", p.read_text()) for p in SCRIPTS.rglob("*.gd")}
    table = resolve_keys("\n".join(scripts.values()))
    required = set(reads(table, "unit_properties")) - ROSTER - OTHER_PATHS - LOCAL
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

    assert not army and required <= (allowed & senders), {
        "no army sender": sorted(army),
        "no sender": sorted(required - senders), "receiver refuses": sorted(required - allowed)
    }
