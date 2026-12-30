//! The live rule-GRANT family (rung D auras + rung E buffs/marks): every
//! granted base rule must reach the dice path through `mods::granted`, folded
//! by `sim::ctx_live` exactly where the static has-rule test already stamps
//! its flag — the same seam `a_furious_grant_reaches_this_rounds_melee_and_
//! is_spent_by_it` (sim.rs) pins for the spell grants. One test per grant
//! KIND: the melee attacker grant (Furious), the shooting-scoped aura grant
//! (Rending), the defender-side morale grant (No Retreat), and the rung E
//! Mark — a record on the BEARER with `attackers: true`, folded into the
//! ATTACKER's ctx by the bridge (`sim::ctx_live_vs`, main.gd:16676-16685).

use std::collections::HashMap;
use std::rc::Rc;

use nml_core::dice::{resolve_melee_with_tray, resolve_morale_with_tray, resolve_volley_with_tray, Shooter, Tray};
use nml_core::mods::LiveMod;
use nml_core::sim::{ctx_live, ctx_live_vs, ctx_of};
use nml_core::state::{Bands, Mods, MoveBands, Profile, Profiles, Roster};
use nml_core::unit::{Ctx, ShootProfile, UnitStatic};
use nml_core::IN2M;

/// Two plain single-model units: the striker (0) and its target (1), one
/// profile slot, no rules of their own — every flag under test must come from
/// the LiveMod alone.
fn two_units() -> (nml_core::State, Vec<UnitStatic>) {
    let profile = Profile {
        cost: 0,
        unit_id: "u".into(),
        name: "u".into(),
        quality: 4,
        defense: 4,
        tough: 1,
        wounds_max: vec![],
        model_count: 1,
        weapons: vec![],
        special_rules: vec![],
        command_picks: Vec::new(),
        aura_picks: Default::default(),
        caster_value: 0,
        base_radius: 0.0,
        base_shape: String::new(),
        base_w_mm: 0.0,
        base_d_mm: 0.0,
        game_system: String::new(),
        faction_folder: String::new(),
        item_grants: vec![],
        attached_hero_rules: vec![],
        move_bands: MoveBands::default(),
    };
    let st = nml_core::State {
        teleport_used: vec![false; 4],
        roster: Rc::new(Roster {
            keys: vec!["a".into(), "b".into()],
            index: HashMap::new(),
            profile: vec![0, 0],
        }),
        profiles: Rc::new(Profiles { list: vec![profile], index: HashMap::new() }),
        step_offered: vec![], lent_late: vec![],
        round: 0,
        rounds_total: 1,
        scoring: Rc::from(""),
        objectives: vec![],
        markers_meta: vec![],
        destroy_seq: vec![],
        attacker: 0,
        vp: None,
        vp_flavour: None,
        vp_memo: None,
        cast_events: vec![],
        player: vec![0, 1],
        owner: Vec::new(),
        alive: vec![1, 1],
        activated: vec![false; 2],
        shaken: vec![false; 2],
        fatigued: vec![false; 2],
        in_cover: vec![false; 2],
        near_terrain: Vec::new(),
        aircraft: vec![false; 2],
        dormant: vec![false; 2],
        dormant_models: vec![0; 2],
        dormant_wounds: vec![Vec::new(); 2],
        casts: vec![0; 2],
        lends: vec![0; 2],
        morale_bonus: vec![0; 2],
        ambush_arrived_round: vec![-1; 2],
        earliest_arrival_round: vec![-1; 2],
        wound_frac: vec![1.0; 2],
        positions: vec![vec![[0.0, 0.0, 0.0]], vec![[12.0 * IN2M, 0.0, 0.0]]],
        wounds: vec![vec![1]; 2],
        radii: Rc::new(vec![vec![IN2M]; 2]),
        base_turns: Rc::new(vec![Vec::new(); 2]),
        kits: Vec::new(),
        kit_names: Vec::new(),
        command_epoch: nml_core::acts::CURRENT_RULES_EPOCH,
        cmd_bearer: Vec::new(),
        cmd_musician: Vec::new(),
        caster_bearer: Vec::new(),
        caster_committed: Vec::new(),
        model_numbers: Vec::new(),
        speed_debuff: Vec::new(),
        bearers: Vec::new(),
        carried_rules: Vec::new(),
        outfits: Rc::default(),
        regiment: Vec::new(),
        mods: vec![Mods::default(); 2],
        mods_base: (0..2).map(|_| Rc::new(Mods::default())).collect(),
        attached: Rc::new(vec![vec![], vec![]]),
        attached_to: Rc::new(vec![None, None]),
        los: vec![None, None],
        sees_tab: None,
        los_pairs: None,
        bands: vec![Bands::default(); 2],
        shroud: vec![None; 2],
        charge_no_difficult: vec![false; 2],
        charge_probe_r: vec![0.0; 2],
        buffs: vec![Vec::new(), Vec::new()],
        cast_buffs: Vec::new(), beat_buffs: Vec::new(), beat_teleported: Vec::new(), casualty_f32: false,
        vs_mark_round: vec![-1; 2],
        hit_and_run_round: vec![-1; 2],
        fired_round: vec![-1; 2],
        dash_round: vec![-1; 2],
        moved_round: vec![-1; 2],
        act_moved_round: vec![-1; 2],
        delayed_action_round: vec![-1; 2],
        coordinate_via_round: vec![-1; 2],
        reckless_rolled_round: vec![-1; 2],
        reckless_ap_round: vec![-1; 2],
        reckless_backfire_round: vec![-1; 2],
        versatile_pick_round: vec![-1; 2],
        versatile_pick_mode: vec![0; 2],
        retreating_strike_round: vec![-1; 2],
        mind_control_moved_round: vec![-1; 2],
        growth_markers: vec![0; 2],
        growth_regenerative_strength: vec![0; 2],
        vengeance_markers: vec![0; 2],
        growth_round: vec![-1; 2],
        growth_strike_round: vec![-1; 2],
        second_wind_used: vec![false; 2],
        surprise_attack_used: vec![false; 2],
        reinforcement_used: vec![false; 2],
        second_wind_start: Default::default(),
        second_wind_round: -1,
        second_wind_uses: Default::default(),
        walk_ranks: None,
        walk_start: Default::default(),
        sidestep_budget: Default::default(),
        limited_used: Rc::new(vec![Vec::new(); 2]),
        piercing_tag_used: vec![false; 2],
        piercing_tag_markers: vec![0; 2],
        piercing_tag_persistent: vec![false; 2],
        piercing_spot_markers: vec![0; 2],
        piercing_spot_round: vec![-1; 2],
        spot_markers: vec![0; 2], tag_markers: vec![0; 2], spot_round: vec![-1; 2], precision_used: Rc::new(vec![Vec::new(); 2]),
        spells_tried: Rc::new(vec![Vec::new(); 2]),
        storm_used: Rc::new(vec![Vec::new(); 2]),
        feats_used: Rc::new(vec![Vec::new(); 2]),
    };
    (st, vec![UnitStatic::default(), UnitStatic::default()])
}

/// A single-model gf carrier with `rules` and no weapons of its own.
fn carrier(rules: &[&str]) -> Profile {
    Profile {
        cost: 0,
        unit_id: "u".into(), name: "u".into(), quality: 4, defense: 4, tough: 1,
        wounds_max: vec![], model_count: 1, weapons: vec![],
        special_rules: rules.iter().map(|s| s.to_string()).collect(),
        command_picks: Vec::new(),
        aura_picks: Default::default(),
        caster_value: 0, base_radius: 0.0, base_shape: String::new(),
        base_w_mm: 0.0, base_d_mm: 0.0, game_system: "gf".into(),
        faction_folder: "elven_jesters".into(),
        item_grants: vec![], attached_hero_rules: vec![], move_bands: MoveBands::default(),
    }
}

/// The wave-2 STAMP gate (`acts::rule_on`, `EPOCH_5_TABLE_RULES`): a "Utility
/// Buff" name this wave ports reaches `UnitStatic.utility_buffs` only from
/// epoch 5 — the real registry entry (gf elven_jesters fields "Slayer Mark")
/// proves the walk. Frozen at 5, NOT the naive 4: Gen-2b (41,997 records,
/// recorded at main `cf8831d1`) already stamped `rules_epoch: 4` before this
/// wave's rule code existed (`acts::EPOCH_5_TABLE_RULES`'s stamping-gap
/// note), so `rules_epoch: 4` must stay blind too, not just `3`.
#[test]
fn the_wave2_utility_buff_names_stamp_only_from_epoch_5() {
    let repo = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
    let mut reg = nml_core::Registries::new(&repo);
    let on = UnitStatic::build_for(&mut reg, &carrier(&["Slayer Mark"]), 5);
    let off = UnitStatic::build_for(&mut reg, &carrier(&["Slayer Mark"]), 4);
    assert_eq!(on.utility_buffs.len(), 1, "epoch 5: the wave-2 name stamps");
    assert!(
        off.utility_buffs.is_empty(),
        "the gate keeps rules_epoch 4 (Gen-2b's stamping-gap window) blind too, RED before the fix"
    );
    assert_eq!(&*on.utility_buffs[0].grants_rule, "Slayer", "the entry's grants_rule");
}

fn grant(rule: &str, scope: &str, once: bool) -> LiveMod {
    LiveMod {
        hit_mod: 0,
        casting_mod: 0,
        morale_mod: 0,
        ap_mod: 0,
        def_mod: 0,
        defense_mod: 0,
        move_mod: 0, range_in: 0,
        grants_rule: rule.into(),
        scope: scope.into(),
        model: false,
        attackers: false,
        once,
        game: false,
        name: std::rc::Rc::from(""),
    }
}

/// The Mark family's landing shape: `beneficiary == "attackers"` — the record
/// sits on the BEARER and belongs to whoever attacks it (main.gd:3652).
fn mark(rule: &str) -> LiveMod {
    LiveMod { attackers: true, once: true, ..grant(rule, "", true) }
}

fn live_ctx(st: &nml_core::State, statics: &[UnitStatic], i: usize, melee: bool) -> Ctx {
    ctx_live(ctx_of(&statics[st.roster.profile[i]], st, i), statics, st, i, melee, 4)
}

/// The brief's own example, on the real tray: a unit WITHOUT Furious plus a
/// `grants_rule: "Furious"` LiveMod (scope "melee") charges — the melee roll
/// gains the Furious extra attacks (one per unmodified 6, charge only); the
/// same state without the mod does not.
#[test]
fn a_live_furious_grant_gains_the_melee_extra_attacks() {
    let (st, statics) = two_units();
    let plain = live_ctx(&st, &statics, 0, true);
    assert!(!plain.furious, "the bare profile carries no Furious");

    let profile = [ShootProfile { range: 0, attacks: 6, ..Default::default() }];
    let def = Ctx { defense: 4, models: 1, tough: 1, ..Default::default() };
    let without = resolve_melee_with_tray(
        &[Shooter { profiles: &profile, keep: &[0], attacks: &[6], att: &plain, owner: "att" }],
        &def, "def", true, false, true, &mut Tray::seeded(7),
    );

    let mut buffed_state = st;
    buffed_state.buffs[0].push(grant("Furious", "melee", true));
    let buffed = live_ctx(&buffed_state, &statics, 0, true);
    assert!(buffed.furious, "the grant reaches THIS round's melee context");
    let with = resolve_melee_with_tray(
        &[Shooter { profiles: &profile, keep: &[0], attacks: &[6], att: &buffed, owner: "att" }],
        &def, "def", true, false, true, &mut Tray::seeded(7),
    );
    assert!(
        with.wounds > without.wounds,
        "the Furious grant adds the extra-6 attacks on this seed: {} -> {}",
        without.wounds, with.wounds
    );
}

/// The Rung D aura kind ("Rending when Shooting Aura"): a scope-"shooting"
/// passive grant of Rending must feed the tray's on-6 AP batch — the sixes
/// save one step worse — where the bare profile has no rending at all.
#[test]
fn a_live_rending_grant_shoots_with_the_on6_ap_bonus() {
    let (st, statics) = two_units();
    let plain = live_ctx(&st, &statics, 0, false);
    assert!(!plain.rending_grant, "the bare profile carries no Rending");

    let profile = [ShootProfile { range: 24, attacks: 6, ..Default::default() }];
    let def = Ctx { defense: 3, models: 1, tough: 1, ..Default::default() };
    let without = resolve_volley_with_tray(
        &[Shooter { profiles: &profile, keep: &[0], attacks: &[6], att: &plain, owner: "att" }],
        &def, "def", 12.0, 12.0, false, true, true, true, &mut Tray::seeded(12),
    );

    let mut buffed_state = st;
    buffed_state.buffs[0].push(grant("Rending", "shooting", false));
    let buffed = live_ctx(&buffed_state, &statics, 0, false);
    assert!(buffed.rending_grant, "the aura grant reaches the shooting context");
    let with = resolve_volley_with_tray(
        &[Shooter { profiles: &profile, keep: &[0], attacks: &[6], att: &buffed, owner: "att" }],
        &def, "def", 12.0, 12.0, false, true, true, true, &mut Tray::seeded(12),
    );
    assert!(
        with.wounds > without.wounds,
        "the granted sixes cut one step deeper on this seed: {} -> {}",
        without.wounds, with.wounds
    );
}

/// The morale kind ("No Retreat Buff"): a friendly-granted No Retreat must pay
/// a FAILED melee morale test in self-wounds and stand (Passed) where the bare
/// profile routes with no wounds at all.
#[test]
fn a_live_no_retreat_grant_pays_a_failed_test_in_self_wounds() {
    let (st, mut statics) = two_units();
    statics[0].ctx.quality = 5; // the morale target under test
    let plain = live_ctx(&st, &statics, 0, true);
    assert!(!plain.no_retreat, "the bare profile carries no No Retreat");
    let without = resolve_morale_with_tray(&plain, "u", None, true, true, false, 2, &mut Tray::seeded(3));
    assert_eq!(without.0, nml_core::dice::Morale::Routed, "quality 5 below half routes on this seed (face 1)");
    assert_eq!(without.1.wounds, 0, "no No Retreat, no self-wounds");

    let mut buffed_state = st;
    buffed_state.buffs[0].push(grant("No Retreat", "", true));
    let buffed = live_ctx(&buffed_state, &statics, 0, true);
    assert!(
        nml_core::mods::granted(&buffed_state, 0, "No Retreat"),
        "the grant is visible to the ledger read the morale seam folds"
    );
    let (result, out) =
        resolve_morale_with_tray(&buffed, "u", None, true, true, false, 2, &mut Tray::seeded(3));
    assert_eq!(result, nml_core::dice::Morale::Passed, "No Retreat stands instead");
    assert!(out.wounds > 0, "and pays for it in self-wounds on this seed");
}

/// The rung E Mark kind ("Rending Mark"): the record lands on the BEARER
/// (unit 1) with `attackers: true` — the attacker's volley gains Rending
/// through the bridge fold (`ctx_live_vs`), the same state without the mark
/// rolls plain, and the bearer itself gains NOTHING: `granted` skips its own
/// attackers-records (main.gd:3652) and its own ctx stays grant-blind.
#[test]
fn a_mark_on_the_bearer_hands_its_attacker_the_rending_grant() {
    let (st, statics) = two_units();
    let plain = live_ctx(&st, &statics, 0, false);
    assert!(!plain.rending_grant, "no mark, no grant");

    let profile = [ShootProfile { range: 24, attacks: 6, ..Default::default() }];
    let def = Ctx { defense: 3, models: 1, tough: 1, ..Default::default() };
    let without = resolve_volley_with_tray(
        &[Shooter { profiles: &profile, keep: &[0], attacks: &[6], att: &plain, owner: "att" }],
        &def, "def", 12.0, 12.0, false, true, true, true, &mut Tray::seeded(12),
    );

    let mut marked_state = st;
    marked_state.buffs[1].push(mark("Rending"));
    assert!(
        nml_core::mods::granted_vs(&marked_state, 1, "Rending"),
        "the attackers-side read answers for whoever attacks the bearer"
    );
    assert!(
        !nml_core::mods::granted(&marked_state, 1, "Rending"),
        "the bearer itself does NOT gain the rule (main.gd:3652)"
    );
    assert!(
        !live_ctx(&marked_state, &statics, 1, false).rending_grant,
        "the bearer attacking anyone else stays grant-blind"
    );
    let marked = ctx_live_vs(
        ctx_of(&statics[marked_state.roster.profile[0]], &marked_state, 0),
        &statics, &marked_state, 0, 1, false, 4,
    );
    assert!(marked.rending_grant, "the mark reaches the ATTACKER's shooting context");
    let with = resolve_volley_with_tray(
        &[Shooter { profiles: &profile, keep: &[0], attacks: &[6], att: &marked, owner: "att" }],
        &def, "def", 12.0, 12.0, false, true, true, true, &mut Tray::seeded(12),
    );
    assert!(
        with.wounds > without.wounds,
        "the granted sixes cut one step deeper on this seed: {} -> {}",
        without.wounds, with.wounds
    );
}

// ------------------------- Ranged Shrouding (wave 3, epoch 6) -------------------------

/// A single-model carrier of the Ranged-Shrouding DATA-ALIAS family, in the
/// faction block whose mechanics entry fields the name (the registry's own
/// per-faction blocks: Darkborn in gf's dark_brothers, the Shadowborn pair in
/// aof's shadow_stalkers, the Wild Veil pair in aof's wood_elves).
fn shroud_carrier(system: &str, faction: &str, rules: &[&str]) -> Profile {
    Profile {
        cost: 0,
        unit_id: "u".into(), name: "u".into(), quality: 4, defense: 4, tough: 1,
        wounds_max: vec![], model_count: 1, weapons: vec![],
        special_rules: rules.iter().map(|s| s.to_string()).collect(),
        command_picks: Vec::new(),
        aura_picks: Default::default(),
        caster_value: 0, base_radius: 0.0, base_shape: String::new(),
        base_w_mm: 0.0, base_d_mm: 0.0, game_system: system.into(),
        faction_folder: faction.into(),
        item_grants: vec![], attached_hero_rules: vec![], move_bands: MoveBands::default(),
    }
}

/// One per ported name: the clamp PRESENT at epoch 6 (the `Ctx.ranged_
/// shrouding` flag that drives dice.rs's volley clamp, combat.rs's shoot_ev
/// and sim.rs's sight_reach_in), ABSENT at epoch 5 — the Gen-3 recording
/// fleet stamps `rules_epoch: 5`, and none of wave 3 existed in that
/// recorder (`acts::EPOCH_6_TABLE_RULES`, the frozen gate).
fn shrouds_only_from_epoch_6(system: &str, faction: &str, rule: &str, pen: f64) {
    let repo = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
    let mut reg = nml_core::Registries::new(&repo);
    let on = UnitStatic::build_for(&mut reg, &shroud_carrier(system, faction, &[rule]), 6);
    let off = UnitStatic::build_for(&mut reg, &shroud_carrier(system, faction, &[rule]), 5);
    assert!(
        on.ctx.ranged_shrouding,
        "epoch 6: {rule} clamps enemy weapon ranges (RED before the fix)"
    );
    assert_eq!(
        on.ctx.ranged_shroud_penalty_in, pen,
        "epoch 6: the entry's own printed range penalty"
    );
    assert_eq!(on.ctx.ranged_shroud_floor_in, 6.0, "the family's min. 6\"");
    assert!(
        !off.ctx.ranged_shrouding,
        "epoch 5: pre-port records stay clamp-free — the alias walk never fires"
    );
    assert_eq!(
        off.ctx.ranged_shroud_penalty_in, 6.0,
        "epoch 5 keeps the pre-port constants — no alias params leak below the gate"
    );
}

#[test]
fn darkborn_shrouds_only_from_epoch_6() {
    shrouds_only_from_epoch_6("gf", "dark_brothers", "Darkborn", 4.0);
}

#[test]
fn shadowborn_shrouds_only_from_epoch_6() {
    shrouds_only_from_epoch_6("aof", "shadow_stalkers", "Shadowborn", 4.0);
}

#[test]
fn enhanced_shadowborn_shrouds_only_from_epoch_6() {
    shrouds_only_from_epoch_6("aof", "shadow_stalkers", "Enhanced Shadowborn", 8.0);
}

#[test]
fn wild_veil_shrouds_only_from_epoch_6() {
    shrouds_only_from_epoch_6("aof", "wood_elves", "Wild Veil", 4.0);
}

#[test]
fn enhanced_wild_veil_shrouds_only_from_epoch_6() {
    shrouds_only_from_epoch_6("aof", "wood_elves", "Enhanced Wild Veil", 8.0);
}

/// The effect end to end on the tray: an 8" rifle against a Darkborn
/// defender at 8" fires raw (reach 8 >= gate 8) and is SILENCED under the
/// alias's own -4" clamp (reach 6 < 8) — no attack die drawn, and the
/// clamp's one rules-must-log line. Epoch 5 replays the raw reach.
#[test]
fn a_darkborn_defender_silences_the_edge_of_range_volley_from_epoch_6() {
    let repo = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
    let mut reg = nml_core::Registries::new(&repo);
    let rifle = [ShootProfile { range: 8, attacks: 2, ..Default::default() }];
    let att = Ctx { quality: 4, models: 1, ..Default::default() };
    let volley = |def: &Ctx| {
        resolve_volley_with_tray(
            &[Shooter { profiles: &rifle, keep: &[0], attacks: &[2], att: &att, owner: "bow" }],
            def, "dark", 8.0, 8.0, false, true, true, true, &mut Tray::seeded(9),
        )
    };

    let shrouded = UnitStatic::build_for(&mut reg, &shroud_carrier("gf", "dark_brothers", &["Darkborn"]), 6);
    let clamped = volley(&shrouded.ctx);
    assert!(
        clamped.rolls.iter().all(|r| r.kind != "attack"),
        "the clamp takes the 8\" rifle under the gate: no attack die drawn (RED before the fix)"
    );
    assert!(
        clamped.log.iter().any(|l| l.contains("Ranged Shrouding")),
        "the clamp logs its one line: {:?}",
        clamped.log
    );

    let legacy = UnitStatic::build_for(&mut reg, &shroud_carrier("gf", "dark_brothers", &["Darkborn"]), 5);
    let free = volley(&legacy.ctx);
    assert!(
        free.rolls.iter().any(|r| r.kind == "attack"),
        "epoch 5: the raw 8\" reach fires — no rule of the family in that record"
    );
    assert!(
        free.log.iter().all(|l| !l.contains("Ranged Shrouding")),
        "no clamp, no log line"
    );
}

// ------------------------- Shielded family (wave 3, epoch 6) -------------------------

/// The Shielded-family aliases are per-faction registry entries ("+1 to
/// Defense" in gf's wormhole_daemons_of_war, "Sturdy Boost" in gf's
/// dwarf_guilds, "Grounded Reinforcement" in gf's soul_snatcher_cults —
/// primitive "Shielded", `defense_bonus: 1`).
fn alias_at_epoch(system: &str, faction: &str, rule: &str, epoch: u32) -> Ctx {
    let repo = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
    let mut reg = nml_core::Registries::new(&repo);
    UnitStatic::build_for(&mut reg, &shroud_carrier(system, faction, &[rule]), epoch).ctx
}

/// The live-grant shape: the spell ledger hands the WHOLE joined chain the
/// granted name (mods::granted), folded by sim::ctx_live exactly where the
/// static has-rule test stamps its flag.
fn granted_ctx(
    st: &nml_core::State,
    statics: &[UnitStatic],
    i: usize,
    melee: bool,
    epoch: u32,
) -> Ctx {
    ctx_live(ctx_of(&statics[st.roster.profile[i]], st, i), statics, st, i, melee, epoch)
}

/// One per ported name: the static alias PRESENT at epoch 6, ABSENT at
/// epoch 5 — the Gen-3 recording fleet stamps `rules_epoch: 5`, and none of
/// wave 3 existed in that recorder (`acts::EPOCH_6_TABLE_RULES`, the frozen
/// gate).
#[test]
fn a_static_plus_one_to_defense_raises_the_save_from_epoch_6() {
    let on = alias_at_epoch("gf", "daemons_of_war", "+1 to Defense", 6);
    let off = alias_at_epoch("gf", "daemons_of_war", "+1 to Defense", 5);
    assert!(
        on.shielded,
        "epoch 6: '+1 to Defense' is the Shielded wording (RED before the fix)"
    );
    assert!(
        !off.shielded,
        "epoch 5: pre-port records stay alias-free — the walk never fires"
    );
}

#[test]
fn a_static_enhanced_sturdy_raises_the_save_from_epoch_6() {
    let on = alias_at_epoch("gf", "dwarf_guilds", "Enhanced Sturdy", 6);
    let off = alias_at_epoch("gf", "dwarf_guilds", "Enhanced Sturdy", 5);
    assert!(
        on.shielded,
        "epoch 6: 'Enhanced Sturdy' is the Shielded wording (RED before the fix)"
    );
    assert!(
        !off.shielded,
        "epoch 5: pre-port records stay alias-free — the walk never fires"
    );
}

/// The granted kind — the live spell grant of an unconditional alias raises
/// the working Defense the round it lands, at epoch 6 only.
#[test]
fn a_live_plus_one_to_defense_grant_raises_the_save_from_epoch_6() {
    let (mut st, statics) = two_units();
    st.buffs[1].push(grant("+1 to Defense", "", true));
    let on = granted_ctx(&st, &statics, 1, false, 6);
    let off = granted_ctx(&st, &statics, 1, false, 5);
    assert!(
        on.shielded,
        "epoch 6: the '+1 to Defense' grant reaches the defender's ctx (RED before the fix)"
    );
    assert!(
        !off.shielded,
        "epoch 5: pre-port records stay grant-blind to the family"
    );
}

#[test]
fn a_live_enhanced_sturdy_grant_raises_the_save_from_epoch_6() {
    let (mut st, statics) = two_units();
    st.buffs[1].push(grant("Enhanced Sturdy", "", true));
    let on = granted_ctx(&st, &statics, 1, false, 6);
    let off = granted_ctx(&st, &statics, 1, false, 5);
    assert!(
        on.shielded,
        "epoch 6: the 'Enhanced Sturdy' grant reaches the defender's ctx (RED before the fix)"
    );
    assert!(
        !off.shielded,
        "epoch 5: pre-port records stay grant-blind to the family"
    );
}

/// Grounded Reinforcement's terrain clause: the +1 folds ONLY when the
/// majority-in-cover answer is yes (`terrain::majority_in_cover`, the live
/// `state.in_cover` here), and never below the epoch gate.
#[test]
fn a_live_grounded_reinforcement_grant_folds_only_in_cover_from_epoch_6() {
    let (mut st, statics) = two_units();
    st.buffs[1].push(grant("Grounded Defense", "", true));
    st.in_cover[1] = true;
    let covered = granted_ctx(&st, &statics, 1, false, 6);
    let bare = granted_ctx(&st, &statics, 1, false, 5);
    let mut exposed = st;
    exposed.in_cover[1] = false;
    let uncovered = granted_ctx(&exposed, &statics, 1, false, 6);
    assert!(
        covered.shielded,
        "epoch 6, majority in cover: the terrain-conditional alias applies (RED before the fix)"
    );
    assert!(
        !uncovered.shielded,
        "epoch 6, not in cover: the terrain clause withholds the +1"
    );
    assert!(
        !bare.shielded,
        "epoch 5: pre-port records stay grant-blind even in cover"
    );
}

/// A defense-4 defender profile carrying a live grant of `rule` on its chain
/// (the two_units state's own bare statics carry no Defense to read).
fn shielded_state(rule: &str) -> (nml_core::State, Vec<UnitStatic>) {
    let repo = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
    let mut reg = nml_core::Registries::new(&repo);
    let carrier = shroud_carrier("gf", "elven_jesters", &[]);
    let (mut st, _) = two_units();
    st.buffs[1].push(grant(rule, "", true));
    (
        st,
        vec![
            UnitStatic::build_for(&mut reg, &carrier, 6),
            UnitStatic::build_for(&mut reg, &carrier, 6),
        ],
    )
}

/// The effect end to end on the tray: a granted alias defender saves one
/// better (the `defense` roll's target drops 4 -> 3) and the rule logs its
/// one plain line; epoch 5 replays the raw target with no log line.
#[test]
fn a_volley_against_a_granted_alias_defender_saves_one_better_from_epoch_6() {
    let (st, statics) = shielded_state("+1 to Defense");
    let rifle = [ShootProfile { range: 12, attacks: 2, ..Default::default() }];
    let att = Ctx { quality: 4, models: 1, ..Default::default() };
    let volley = |def: &Ctx| {
        resolve_volley_with_tray(
            &[Shooter { profiles: &rifle, keep: &[0], attacks: &[2], att: &att, owner: "bow" }],
            def, "def", 8.0, 8.0, false, true, true, true, &mut Tray::seeded(9),
        )
    };

    let on = granted_ctx(&st, &statics, 1, false, 6);
    let raised = volley(&on);
    assert!(
        raised.rolls.iter().any(|r| r.kind == "defense" && r.target == 3),
        "epoch 6: the +1 lowers the save target 4 -> 3 on this defense-4 defender (RED before the fix)"
    );
    assert!(
        raised.log.iter().any(|l| l.contains("+1 to Defense")),
        "the alias logs its one rules-must-log line: {:?}",
        raised.log
    );

    let off = granted_ctx(&st, &statics, 1, false, 5);
    let legacy = volley(&off);
    assert!(
        legacy.rolls.iter().any(|r| r.kind == "defense" && r.target == 4),
        "epoch 5: the raw defense-4 save target — no rule of the family in that record"
    );
    assert!(
        legacy.log.iter().all(|l| !l.contains("Defense")),
        "no alias, no log line"
    );
}

/// The melee half of the same ladder (Shielded is the whole melee Defense
/// ladder, dice.rs): the granted alias lowers the strike-back save target
/// and logs, epoch 6 only.
#[test]
fn a_melee_exchange_against_a_granted_alias_defender_saves_one_better_from_epoch_6() {
    let (st, statics) = shielded_state("Enhanced Sturdy");
    let fists = [ShootProfile { range: 0, attacks: 6, ..Default::default() }];
    let melee = |def: &Ctx| {
        resolve_melee_with_tray(
            &[Shooter {
                profiles: &fists, keep: &[0], attacks: &[6],
                att: &Ctx { quality: 4, models: 1, ..Default::default() }, owner: "att",
            }],
            def, "def", true, false, true, &mut Tray::seeded(7),
        )
    };
    let raised = melee(&granted_ctx(&st, &statics, 1, true, 6));
    assert!(
        raised.rolls.iter().any(|r| r.kind == "defense" && r.target == 3),
        "epoch 6: the +1 lowers the melee save target too (RED before the fix)"
    );
    assert!(
        raised.log.iter().any(|l| l.contains("Enhanced Sturdy")),
        "the melee ladder logs the same one line: {:?}",
        raised.log
    );
    let legacy = melee(&granted_ctx(&st, &statics, 1, true, 5));
    assert!(
        legacy.rolls.iter().all(|r| r.kind != "defense" || r.target == 4),
        "epoch 5: the raw melee save target"
    );
}

/// The census rows 1-5 family (`mods::solo_move_grants`): the Slow/Fast/Swift/
/// Rapid Advance/Rapid Rush grant reads are EVIDENCE-ONLY and epoch-paired —
/// `EPOCH_11_SOLO_GRANT_READS` is on at 11, while a record stamped 10 (the
/// recording fleet's live epoch) reads nothing, exactly as it always replayed.
/// The read never folds: the recorded dynamic band already carries the grant.
#[test]
fn the_solo_move_grant_family_reads_only_from_epoch_11() {
    let (mut st, _statics) = two_units();
    st.buffs[0].push(grant("Slow", "", true));
    st.buffs[0].push(grant("Fast", "", true));
    assert!(
        nml_core::mods::solo_move_grants(&st, 0, 10).is_empty(),
        "epoch 10 must stay blind (the recording fleet stamps 10)"
    );
    assert_eq!(nml_core::mods::solo_move_grants(&st, 0, 11), vec!["Slow", "Fast"]);
}
