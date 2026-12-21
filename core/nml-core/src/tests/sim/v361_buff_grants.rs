//! `PENDING_EPOCH_V361_BUFF_GRANTS` (army books 3.6.1, no page): the live reads of three "<X> Buff" grants. The Utility
//! Buff stamp already records each grant on the picked unit's ledger; before 196 nothing asked for the granted name.
//! GF / GFF Voidspace Stalkers: Counter in Melee Buff (the unit gets Counter in Melee: strikes first when charged) and
//! Enhanced Shadowborn Buff (a Shadowborn unit's range cut holds always, not only while unmoved). GF / GFF Human Defense
//! Force: Bane in Melee Buff (Bane on the unit's melee weapons). RED on main: all three positive tests fail at 196.
use super::*;
use crate::acts::{CURRENT_RULES_EPOCH, PENDING_EPOCH_V361_BUFF_GRANTS as E196};

fn repo_root() -> String {
    format!("{}/../..", env!("CARGO_MANIFEST_DIR"))
}

/// One live, once-only grant on a unit's own net (the ledger record a cast or a Utility Buff leaves).
fn grant(rule: &str) -> crate::mods::LiveMod {
    crate::mods::LiveMod {
        hit_mod: 0,
        casting_mod: 0,
        morale_mod: 0,
        ap_mod: 0,
        def_mod: 0,
        defense_mod: 0,
        move_mod: 0,
        range_in: 0,
        grants_rule: Rc::from(rule),
        scope: Rc::from(""),
        attackers: false,
        once: true,
        game: false,
        name: Rc::from(rule),
    }
}

fn carrier(system: &str, faction: &str, rules: &[&str]) -> Profile {
    Profile {
        cost: 0, unit_id: "a".into(), name: "Carrier".into(), quality: 4, defense: 4, tough: 1, wounds_max: vec![1],
        model_count: 1, weapons: vec![], special_rules: rules.iter().map(|r| r.to_string()).collect(),
        command_picks: Vec::new(), caster_value: 0, base_radius: 0.0, base_shape: String::new(), base_w_mm: 0.0,
        base_d_mm: 0.0, game_system: system.into(), faction_folder: faction.into(), item_grants: vec![],
        attached_hero_rules: vec![], move_bands: MoveBands::default(), aura_picks: Default::default(),
    }
}

fn build(p: &Profile, epoch: u32) -> UnitStatic {
    UnitStatic::build_for(&mut crate::rules::Registries::new(&repo_root()), p, epoch)
}

struct Charge {
    log: Vec<String>,
}

/// One charge (the MEL-05 fixture): a one-model charger (unit 0) with ten plain melee attacks into a three-model Tough(9)
/// defender (unit 1). `charger_grant` / `defender_grant` put one live grant on that side's ledger.
fn charge(epoch: u32, seed: i64, charger_grant: Option<&str>, defender_grant: Option<&str>) -> Charge {
    charge_with(epoch, seed, charger_grant.map(grant), defender_grant.map(grant))
}

/// `charge` with the defender's ledger record handed in whole (scope and duration as the stamp made it).
fn charge_rec(epoch: u32, seed: i64, defender: crate::mods::LiveMod) -> Charge {
    charge_with(epoch, seed, None, Some(defender))
}

fn charge_with(epoch: u32, seed: i64, charger: Option<crate::mods::LiveMod>, defender: Option<crate::mods::LiveMod>) -> Charge {
    let profile: Profile = serde_json::from_str(r#"{"unit_id":"u","name":"u"}"#).unwrap();
    let unit = |name: &str, models: i64, attacks: i64| UnitStatic {
        ctx: Ctx { quality: 4, defense: 4, tough: 9, models, ..Default::default() },
        name: name.into(),
        melee: vec![ShootProfile { name: "Blade".into(), attacks, count: 1, range: 0, ..Default::default() }],
        model_count: models,
        wounds_max: vec![9; models as usize],
        ..Default::default()
    };
    let statics = vec![unit("Charger", 1, 10), unit("Defender", 3, 1)];
    let mut st = four_unit_line();
    st.roster = Rc::new(Roster { keys: vec!["a".into(), "b".into()], index: HashMap::new(), profile: vec![0, 1] });
    st.profiles = Rc::new(Profiles { list: vec![profile.clone(), profile], index: HashMap::new() });
    st.player = vec![0, 1];
    st.alive = vec![1, 3];
    st.attached = Rc::new(vec![vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None]);
    st.positions[0] = vec![[0.0, 0.0, 0.0]];
    (st.wounds[0], Rc::make_mut(&mut st.radii)[0]) = (vec![9], vec![IN2M]);
    (st.positions[1], st.wounds[1], Rc::make_mut(&mut st.radii)[1]) = (vec![[0.0, 0.0, 0.0]; 3], vec![9; 3], vec![IN2M; 3]);
    if let Some(r) = charger {
        st.buffs[0].push(r);
    }
    if let Some(r) = defender {
        st.buffs[1].push(r);
    }
    let seams = Seams { rules_epoch: epoch, ..Default::default() };
    let (mut tray, mut shot) = (Tray::seeded(seed), ShootResult::default());
    tray_charge(&statics, &mut st, 0, 1, seams, &mut tray, &mut shot, 0.0, Cover::Recorded(None));
    Charge { log: shot.log }
}

const STRIKES_FIRST: &str = "Counter: Defender strikes first";

/// A charge with the defender's live Counter in Melee grant: the Counter phase opens, and the grant names itself.
#[test]
fn a_granted_counter_in_melee_makes_the_charged_unit_strike_first_at_196() {
    let out = charge(E196, 27, None, Some("Counter in Melee"));
    assert!(out.log.iter().any(|l| l == STRIKES_FIRST), "{:?}", out.log);
    assert!(out.log.iter().any(|l| l == "Counter in Melee: Defender gets Counter on its melee weapons"), "{:?}", out.log);
}

/// CONTROLS: no grant, or the same grant below 196 (the recorded games), no Counter phase.
#[test]
fn without_the_grant_or_below_196_the_defender_does_not_strike_first() {
    for (epoch, g) in [(E196, None), (CURRENT_RULES_EPOCH, Some("Counter in Melee"))] {
        let out = charge(epoch, 27, None, g);
        assert!(!out.log.iter().any(|l| l == STRIKES_FIRST || l.starts_with("Counter in Melee:")), "{epoch} {g:?}: {:?}", out.log);
    }
}

/// Over 200 seeded charges: how many name a melee re-roll of unmodified Defense 6s.
fn melee_six_re_rolls(epoch: u32, charger_grant: Option<&str>) -> usize {
    (0..200)
        .filter(|&s| charge(epoch, s, charger_grant, None).log.iter().any(|l| l.starts_with("Bane in Melee:") && l.contains("re-rolls")))
        .count()
}

/// A charger with a live Bane in Melee grant strikes with Bane: the defender re-rolls its unmodified Defense 6s, and the
/// log line names the rule.
#[test]
fn a_granted_bane_in_melee_re_rolls_the_defenders_melee_sixes_at_196() {
    assert!(melee_six_re_rolls(E196, Some("Bane in Melee")) > 0);
}

/// CONTROLS: no grant, a granted rule that is no Bane, or the grant below 196: no Bane re-roll in melee.
#[test]
fn without_the_grant_or_below_196_no_melee_bane_re_roll() {
    assert_eq!(melee_six_re_rolls(E196, None), 0);
    assert_eq!(melee_six_re_rolls(E196, Some("Furious")), 0);
    assert_eq!(melee_six_re_rolls(CURRENT_RULES_EPOCH, Some("Bane in Melee")), 0);
}

/// The live ctx of a gf Voidspace Stalkers unit `rules` after it moved this round, with or without the grant.
fn moved_shadowborn(epoch: u32, rules: &[&str], granted: bool) -> Ctx {
    let (mut st, mut statics) = buff_line();
    statics[1] = build(&carrier("gf", "voidspace_stalkers", rules), epoch);
    st.act_moved_round[1] = st.round;
    if granted {
        st.buffs[1].push(grant("Enhanced Shadowborn"));
    }
    ctx_live(statics[1].ctx, &statics, &st, 1, false, epoch)
}

/// A moved Shadowborn unit loses its range cut; with a live Enhanced Shadowborn grant it keeps it (the printed Enhanced
/// form's always-on read), and the cut names the Enhanced rule.
#[test]
fn a_granted_enhanced_shadowborn_keeps_the_cut_after_moving_at_196() {
    assert!(!moved_shadowborn(E196, &["Shadowborn"], false).ranged_shrouding, "control: moved, plain Shadowborn is off");
    let live = moved_shadowborn(E196, &["Shadowborn"], true);
    let printed = moved_shadowborn(E196, &["Shadowborn", "Enhanced Shadowborn"], false);
    assert!(live.ranged_shrouding && printed.ranged_shrouding);
    assert_eq!(live.ranged_shroud_penalty_in, printed.ranged_shroud_penalty_in);
    assert_eq!(live.ranged_shroud_name, "Enhanced Shadowborn");
}

/// CONTROLS: below 196 the grant changes nothing, and a unit without Shadowborn gets no cut from it.
#[test]
fn below_196_or_without_shadowborn_the_grant_cuts_nothing() {
    assert!(!moved_shadowborn(CURRENT_RULES_EPOCH, &["Shadowborn"], true).ranged_shrouding);
    assert!(!moved_shadowborn(E196, &[], true).ranged_shrouding);
}

// ---- The rows (army books 3.6.1; the AoF: Regiments twins of the AoF rows were not checked against an AoFR book). ----

fn granted_names(us: &UnitStatic) -> Vec<&str> {
    us.utility_buffs.iter().map(|b| b.grants_rule.as_str()).collect()
}

/// Bane in Melee Buff (GF / GFF Human Defense Force) stamps a melee-scoped Utility Buff that grants "Bane in Melee",
/// with the skirmish book's three targets on GFF. Below 196 the row stays the recorded Bane label: no stamp.
#[test]
fn bane_in_melee_buff_stamps_a_melee_grant_at_196() {
    for (sys, targets) in [("gf", 1), ("gff", 3)] {
        let us = build(&carrier(sys, "human_defense_force", &["Bane in Melee Buff"]), E196);
        assert_eq!(granted_names(&us), ["Bane in Melee"], "{sys}");
        assert_eq!((us.utility_buffs[0].scope.as_str(), us.utility_buffs[0].max_targets), ("melee", targets), "{sys}");
        assert!(build(&carrier(sys, "human_defense_force", &["Bane in Melee Buff"]), CURRENT_RULES_EPOCH).utility_buffs.is_empty());
    }
}

/// Stealth Buff: the faction rows that carried a passive Stealth primitive grant Stealth from 196, and the carrier no
/// longer gets Stealth itself. Below 196 each keeps its recorded reading (the carrier's own Stealth, no grant).
#[test]
fn stealth_buff_faction_rows_grant_stealth_at_196() {
    for (sys, fac) in [("gf", "alien_hives"), ("gf", "dark_brothers"), ("gff", "alien_hives"), ("aof", "deep_sea_elves"),
                       ("aofr", "deep_sea_elves")] {
        let us = build(&carrier(sys, fac, &["Stealth Buff"]), E196);
        assert_eq!((us.ctx.stealth_alias_penalty, granted_names(&us)), (0, vec!["Stealth"]), "{sys}/{fac}");
        let old = build(&carrier(sys, fac, &["Stealth Buff"]), CURRENT_RULES_EPOCH);
        assert_eq!((old.ctx.stealth_alias_penalty, old.utility_buffs.len()), (1, 0), "{sys}/{fac} below 196");
    }
}

/// Regeneration Buff: the two faction rows that carried a passive Regeneration primitive grant Regeneration from 196;
/// the carrier no longer regenerates itself. Below 196 each keeps its recorded reading.
#[test]
fn regeneration_buff_faction_rows_grant_regeneration_at_196() {
    for (sys, fac) in [("aofr", "ossified_undead"), ("gff", "wormhole_daemons_of_plague")] {
        let us = build(&carrier(sys, fac, &["Regeneration Buff"]), E196);
        assert_eq!((us.ctx.regeneration, granted_names(&us)), (false, vec!["Regeneration"]), "{sys}/{fac}");
        let old = build(&carrier(sys, fac, &["Regeneration Buff"]), CURRENT_RULES_EPOCH);
        assert_eq!((old.ctx.regeneration, old.utility_buffs.len()), (true, 0), "{sys}/{fac} below 196");
    }
}

/// The Bane in Melee Buff carrier's activation at `epoch`: it casts the buff before attacking and shoots "b" with a
/// rifle. Returns the live "Bane in Melee" records left on the board after the volley.
fn bane_buff_then_volley(epoch: u32, scope_blind: bool) -> usize {
    let (st, mut statics) = buff_line();
    statics[0] = build(&carrier("gf", "human_defense_force", &["Bane in Melee Buff"]), epoch);
    statics[0].shoot = vec![gun("Rifle", 6, 24)];
    if scope_blind {
        statics[0].utility_buffs[0].scope = String::new();
    }
    let terrain = crate::terrain::Terrain::default();
    let (mut tray, mut rng) = (Tray::seeded(13), crate::rng::GodotRng::new(0));
    let seams = Seams { rules_epoch: epoch, ..Seams::default() };
    let (next, _) = resolve_stochastic_tray_on_board(&statics, &st, &buff_action(Some("b")), &terrain, seams, &mut rng, &mut tray).unwrap();
    next.buffs.iter().flatten().filter(|r| &*r.grants_rule == "Bane in Melee").count()
}

/// Bane in Melee is a once grant for MELEE: the buff is cast before the carrier's attack, and a shooting attack in the
/// same activation must not use it up (the record's melee scope keeps the shooting spend off it). CONTROL: the same
/// record without its scope IS spent by the volley - the scope is what carries the grant to the melee.
#[test]
fn a_shooting_attack_does_not_spend_the_bane_in_melee_grant() {
    assert_eq!(bane_buff_then_volley(E196, false), 1, "the melee grant survives the volley");
    assert_eq!(bane_buff_then_volley(E196, true), 0, "control: a scope-blind record is spent by the volley");
}

/// The Counter in Melee Buff carrier's activation at `epoch` (gf Voidspace Stalkers, the common row): it casts the buff
/// before attacking and shoots "b". Returns the unit holding the live "Counter in Melee" record and that record.
fn counter_buff_then_volley(epoch: u32) -> Option<(usize, State, Vec<UnitStatic>, crate::mods::LiveMod)> {
    let (st, mut statics) = buff_line();
    statics[0] = build(&carrier("gf", "voidspace_stalkers", &["Counter in Melee Buff"]), epoch);
    statics[0].shoot = vec![gun("Rifle", 6, 24)];
    let terrain = crate::terrain::Terrain::default();
    let (mut tray, mut rng) = (Tray::seeded(13), crate::rng::GodotRng::new(0));
    let seams = Seams { rules_epoch: epoch, ..Seams::default() };
    let (next, _) = resolve_stochastic_tray_on_board(&statics, &st, &buff_action(Some("b")), &terrain, seams, &mut rng, &mut tray).unwrap();
    let u = (0..next.units()).find(|&u| next.buffs[u].iter().any(|r| &*r.grants_rule == "Counter in Melee"))?;
    let rec = next.buffs[u].iter().find(|r| &*r.grants_rule == "Counter in Melee").cloned()?;
    Some((u, next, statics, rec))
}

/// Lead rulebook call (3.6.1 books: Counter in Melee Buff prints no "once"): the grant is a melee-scoped ROUND record.
/// The picked unit shoots (the carrier's own volley) and is shot at before it is charged, and still strikes first;
/// the next round's start takes the grant away.
#[test]
fn a_counter_in_melee_grant_outlasts_shooting_and_ends_with_the_round_at_196() {
    let (u, mut next, statics, rec) = counter_buff_then_volley(E196).expect("the grant survives the carrier's own volley");
    assert_eq!((&*rec.scope, rec.once, rec.game), ("melee", false, false), "a melee-scoped round record");
    spend_exchange(&mut next, 3, u, false); // "b" shoots the picked unit
    assert!(next.buffs[u].iter().any(|r| &*r.grants_rule == "Counter in Melee"), "being shot at does not spend it");
    let out = charge_rec(E196, 27, rec);
    assert!(out.log.iter().any(|l| l == STRIKES_FIRST), "{:?}", out.log);
    crate::round::begin_round(&statics, &mut next, Some(0)); // the next round begins
    assert!(!next.buffs[u].iter().any(|r| &*r.grants_rule == "Counter in Melee"), "the next round has no grant");
}
