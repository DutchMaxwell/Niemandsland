//! GF Core Rules v3.6.1 p. 1, Shaken: a Shaken unit spends its activation idle.
//! From EPOCH_199_MARK_GRANTS a joined Hero that is Shaken makes the whole
//! unit Shaken (host + living attached heroes), and the active rules the
//! book ties to activation are not used: Surprise Attack, Cast, Reckless
//! Piercing, Speed Feat and Coordinate. Below 199 and for a steady unit the
//! old answers stay byte-identical.
use super::*;
use crate::activation::{shaken_idle_refusal, step_activation, ActStep, CastInput, Input};
use crate::acts::EPOCH_199_MARK_GRANTS as GATE;
use crate::rules::Spell;
use crate::state::Roster;
use crate::terrain::Terrain;
use crate::unit::{RecklessPiercingSpec, SpeedFeatSpec, SurpriseAttackSpec};

fn joined_seams(epoch: u32) -> Seams {
    Seams { rules_epoch: epoch, hero_attach: true, cast_fold: true, ..Seams::default() }
}

fn indexed(mut st: State) -> State {
    let keys = st.roster.keys.clone();
    st.roster = Rc::new(Roster {
        index: keys.iter().cloned().zip(0..).collect(),
        keys,
        profile: vec![0, 1, 2, 3],
    });
    st
}

#[test]
fn whole_unit_shaken_reads_the_host_and_living_attached_heroes_from_199() {
    let mut st = four_unit_line();
    assert!(!whole_unit_shaken(&st, 0, GATE));
    assert!(!whole_unit_shaken(&st, 1, GATE));
    st.shaken[1] = true;
    assert!(whole_unit_shaken(&st, 0, GATE), "a Shaken joined hero idles its host");
    assert!(whole_unit_shaken(&st, 1, GATE), "the joined hero's own answer");
    assert!(!whole_unit_shaken(&st, 0, GATE - 1), "below 199 only the named unit's flag counts");
    st.alive[1] = 0;
    st.wounds[1].clear();
    st.positions[1].clear();
    assert!(!whole_unit_shaken(&st, 0, GATE), "a dead joined hero must not idle the living unit");
}

/// The same rule from the table's own flags: the unit's, then `(alive, Shaken)` per joined Hero.
#[test]
fn the_tables_flags_make_the_whole_unit_shaken_from_199() {
    let shaken = |own: bool, hero: (bool, bool)| [GATE - 1, GATE].map(|epoch| whole_unit_shaken_flags(true, own, &[hero], epoch));
    assert_eq!(shaken(false, (true, true)), [false, true], "its Hero is Shaken");
    assert_eq!(shaken(false, (false, true)), [false, false], "its Hero is dead");
    assert_eq!(shaken(true, (true, false)), [true, true], "its own flag");
    assert_eq!([GATE - 1, GATE].map(|epoch| whole_unit_shaken_flags(false, true, &[(true, false)], epoch)), [true, false], "the unit's own models are dead");
}

fn surprise_fixture(host_has: bool, hero_has: bool) -> (State, Vec<UnitStatic>) {
    let st = indexed(four_unit_line());
    let spec = SurpriseAttackSpec {
        dice: 2,
        range_in: 60.0,
        trigger: 2,
        ap: 1,
        needs_los: false,
    };
    let statics = vec![
        UnitStatic { name: "a".into(), surprise_attack: host_has.then_some(spec.clone()), ..Default::default() },
        UnitStatic { name: "ah".into(), surprise_attack: hero_has.then_some(spec.clone()), ..Default::default() },
        UnitStatic { name: "b".into(), ..Default::default() },
        UnitStatic { name: "bh".into(), ..Default::default() },
    ];
    (st, statics)
}

fn run_surprise(
    st: &State,
    statics: &[UnitStatic],
    si: usize,
    seams: Seams,
) -> (State, Vec<crate::dice::Roll>, Vec<String>, Vec<String>) {
    let mut next = st.clone();
    let mut tray = Tray::supplied((0..8).map(|_| vec![6u8; 2]).collect());
    let mut shot = ShootResult::default();
    tray_surprise_attack(statics, st, &mut next, si, seams, &mut tray, &mut shot, None);
    let tray_lines = tray.all_lines().into_iter().map(|l| l.text).collect();
    (next, shot.rolls, shot.log, tray_lines)
}

#[test]
fn surprise_attack_is_spent_with_a_line_when_the_whole_unit_is_shaken_from_199() {
    let (st, statics) = surprise_fixture(true, true);

    let (steady, steady_rolls, _, _) = run_surprise(&st, &statics, 0, joined_seams(GATE));
    assert!(!steady_rolls.is_empty(), "steady unit control fires");
    assert_eq!(steady.surprise_attack_used, [true, true, false, false]);

    let spent_line = |lines: &[String]| {
        lines.iter().any(|l| l.contains("Surprise Attack") && l.contains("first-activation burst is spent"))
    };

    for (label, shaken_idx) in [("host", 0usize), ("joined hero", 1usize)] {
        let mut shaken = st.clone();
        shaken.shaken[shaken_idx] = true;
        let (next, rolls, shot_log, tray_lines) = run_surprise(&shaken, &statics, 0, joined_seams(GATE));
        assert!(rolls.is_empty(), "{label} Shaken at 199 still drew the burst: {rolls:?}");
        assert_eq!(next.surprise_attack_used, [true, true, false, false], "{label}: the first-activation chance is spent");
        assert!(spent_line(&shot_log), "{label}: the spent line is in the shot log: {shot_log:?}");
        assert!(tray_lines.iter().any(|l| spent_line(std::slice::from_ref(l))), "{label}: the spent line is a rule log line: {tray_lines:?}");

        let (old, old_rolls, _, _) = run_surprise(&shaken, &statics, 0, joined_seams(GATE - 1));
        assert!(!old_rolls.is_empty(), "{label} Shaken at 198 keeps the old burst");
        assert_eq!(old.surprise_attack_used, [true, true, false, false]);
    }

    let mut dead_hero = st.clone();
    dead_hero.alive[1] = 0;
    dead_hero.wounds[1].clear();
    dead_hero.positions[1].clear();
    dead_hero.shaken[1] = true;
    let (_, dead_rolls, _, _) = run_surprise(&dead_hero, &statics, 0, joined_seams(GATE));
    assert!(!dead_rolls.is_empty(), "a dead Shaken hero must not spend the living host's burst");
}

#[test]
fn surprise_attack_of_a_joined_hero_is_spent_when_the_host_is_shaken() {
    let (st, statics) = surprise_fixture(false, true);
    let mut shaken = st.clone();
    shaken.shaken[0] = true;
    let (next, rolls, shot_log, _) = run_surprise(&shaken, &statics, 0, joined_seams(GATE));
    assert!(rolls.is_empty(), "the joined hero's burst drew dice while the host is Shaken: {rolls:?}");
    assert_eq!(next.surprise_attack_used, [false, true, false, false], "the joined hero's once-per-game chance is spent");
    assert!(shot_log.iter().any(|l| l.contains("first-activation burst is spent")), "{shot_log:?}");

    let (_, old_rolls, _, _) = run_surprise(&shaken, &statics, 0, joined_seams(GATE - 1));
    assert!(!old_rolls.is_empty(), "below 199 the joined hero's burst still fires");
}

fn reckless_fixture(has_rule: bool) -> (State, Vec<UnitStatic>) {
    let st = indexed(four_unit_line());
    let spec = RecklessPiercingSpec {
        name: "Reckless Piercing".into(),
        roll_target: 2,
        ap_bonus: 1,
        backfire_ap: 1,
    };
    let statics = vec![
        UnitStatic { name: "a".into(), reckless_piercing: if has_rule { vec![spec] } else { vec![] }, ..Default::default() },
        UnitStatic { name: "ah".into(), ..Default::default() },
        UnitStatic { name: "b".into(), ..Default::default() },
        UnitStatic { name: "bh".into(), ..Default::default() },
    ];
    (st, statics)
}

fn run_reckless(st: &State, statics: &[UnitStatic], seams: Seams) -> (State, Vec<crate::dice::Roll>) {
    let mut next = st.clone();
    let mut tray = Tray::supplied((0..8).map(|_| vec![6u8]).collect());
    let mut shot = ShootResult::default();
    tray_reckless_piercing(statics, &mut next, 0, seams, &mut tray, &mut shot);
    (next, shot.rolls)
}

#[test]
fn reckless_piercing_is_not_asked_or_rolled_when_the_whole_unit_is_shaken_from_199() {
    let (st, statics) = reckless_fixture(true);
    assert!(reckless_die_asked(&statics, &st, 0, joined_seams(GATE)), "steady unit is asked");

    for (label, shaken_idx) in [("host", 0usize), ("joined hero", 1usize)] {
        let mut shaken = st.clone();
        shaken.shaken[shaken_idx] = true;
        assert!(!reckless_die_asked(&statics, &shaken, 0, joined_seams(GATE)), "{label} Shaken: the owner is not asked");

        let (next, rolls) = run_reckless(&shaken, &statics, joined_seams(GATE));
        assert!(rolls.is_empty(), "{label} Shaken at 199 drew the Reckless die: {rolls:?}");
        assert_eq!(next.reckless_rolled_round[0], -1, "{label}: no die is marked as rolled");
        assert_eq!(next.reckless_ap_round, [-1; 4], "{label}: no AP stamp");
        assert_eq!(next.reckless_backfire_round, [-1; 4], "{label}: no backfire stamp");

        let (old, old_rolls) = run_reckless(&shaken, &statics, joined_seams(GATE - 1));
        assert!(!old_rolls.is_empty(), "{label} Shaken at 198 keeps the old die");
        assert_eq!(old.reckless_rolled_round[0], 0, "{label}: below 199 the die is rolled");
        assert_eq!(old.reckless_ap_round, [0, 0, -1, -1], "{label}: below 199 the chain gets the AP stamp");
    }

    let mut dead_hero = st.clone();
    dead_hero.alive[1] = 0;
    dead_hero.wounds[1].clear();
    dead_hero.positions[1].clear();
    dead_hero.shaken[1] = true;
    assert!(reckless_die_asked(&statics, &dead_hero, 0, joined_seams(GATE)), "a dead Shaken hero must not silence the living host");

    let (steady, steady_rolls) = run_reckless(&st, &statics, joined_seams(GATE));
    assert!(!steady_rolls.is_empty(), "the steady unit rolls its one die");
    assert_eq!(steady.reckless_rolled_round[0], 0);
    assert_eq!(steady.reckless_ap_round, [0, 0, -1, -1], "the joined chain gets the AP stamp");
}

fn speed_fixture() -> (State, Vec<UnitStatic>) {
    let mut st = indexed(four_unit_line());
    st.round = 3;
    st.rounds_total = 4;
    let spec = SpeedFeatSpec { name: "Speed Feat".into(), advance_mod: 2.0, rush_mod: 4.0 };
    let statics = vec![
        UnitStatic { name: "a".into(), speed_feat: Some(spec.clone()), ..Default::default() },
        UnitStatic { name: "ah".into(), ..Default::default() },
        UnitStatic { name: "b".into(), ..Default::default() },
        UnitStatic { name: "bh".into(), ..Default::default() },
    ];
    (st, statics)
}

fn advance_to(x_in: f64) -> Action {
    Action {
        kind: ADVANCE,
        unit: "a".into(),
        dest: Some([x_in * IN2M, 0.0, 0.0]),
        shoot: None,
        charge: None,
        patient: false,
        split: None,
        traced: None,
        teleport: None,
    }
}

fn run_move(st: &State, statics: &[UnitStatic], seams: Seams) -> State {
    let mut tray = Tray::supplied(vec![]);
    let mut rng = crate::rng::GodotRng::new(0);
    resolve_stochastic_tray_on_board(
        statics,
        st,
        &advance_to(9.0),
        &Terrain::default(),
        seams,
        &mut rng,
        &mut tray,
    )
    .expect("move resolves")
    .0
}

#[test]
fn speed_feat_is_not_offered_or_applied_when_the_whole_unit_is_shaken_from_199() {
    let (st, statics) = speed_fixture();
    assert!(speed_feat_open(&statics, &st, 0, GATE).is_some(), "steady control offers the feat");
    assert!(speed_feat_open(&statics, &st, 0, GATE - 1).is_some());

    for (label, shaken_idx) in [("host", 0usize), ("joined hero", 1usize)] {
        let mut shaken = st.clone();
        shaken.shaken[shaken_idx] = true;
        assert!(speed_feat_open(&statics, &shaken, 0, GATE).is_none(), "{label} Shaken at 199: the feat is refused");
        assert_eq!(speed_feat_band_in(&statics, &shaken, 0, ADVANCE, joined_seams(GATE)), 0.0,
            "{label} Shaken at 199: no Speed Feat band bonus");

        let moved = run_move(&shaken, &statics, joined_seams(GATE));
        let x = moved.positions[0][0][0];
        assert!((x - 6.0 * IN2M).abs() < 1e-6, "{label} Shaken at 199: the Advance clamps at the printed 6\" band: {x}");
        assert!(moved.feats_used[0].is_empty(), "{label} Shaken at 199: the feat stays unspent");
        assert!(moved.feats_used[1].is_empty(), "{label} Shaken at 199: the joined chain's latch stays open");

        assert!(speed_feat_open(&statics, &shaken, 0, GATE - 1).is_some(), "{label} Shaken at 198 keeps the old offer");
        assert_eq!(speed_feat_band_in(&statics, &shaken, 0, ADVANCE, joined_seams(GATE - 1)), 2.0,
            "{label} Shaken at 198 keeps the old +2\" band");
        let old = run_move(&shaken, &statics, joined_seams(GATE - 1));
        let old_x = old.positions[0][0][0];
        assert!((old_x - 8.0 * IN2M).abs() < 1e-6, "{label} Shaken at 198: the old endgame Advance rides +2\": {old_x}");
        assert_eq!(old.feats_used[0], vec!["Speed Feat".to_string()], "{label}: below 199 the feat is spent");
    }

    let mut dead_hero = st.clone();
    dead_hero.alive[1] = 0;
    dead_hero.wounds[1].clear();
    dead_hero.positions[1].clear();
    dead_hero.shaken[1] = true;
    assert!(speed_feat_open(&statics, &dead_hero, 0, GATE).is_some(), "a dead Shaken hero must not close the living host's feat");
}

fn bolt() -> Spell {
    Spell {
        needs_los: false,
        name: "bolt".into(),
        status: "modeled".into(),
        threshold: 0,
        range_in: 18.0,
        target_count: 1,
        effect_kind: "damage".into(),
        effect_hits: 1,
        weapon_rules: vec![],
        beneficiary: String::new(),
        modifier: Default::default(),
        grants_rule: String::new(),
        ..Default::default()
    }
}

fn cast_fixture() -> (State, Vec<UnitStatic>) {
    let mut st = indexed(four_unit_line());
    st.casts = vec![2, 0, 0, 0];
    st.wounds = vec![vec![1], vec![1], vec![9], vec![9]];
    let caster = UnitStatic {
        name: "a".into(),
        is_caster: true,
        spells: vec![bolt()],
        casts_per_round: 2,
        ..Default::default()
    };
    (st, vec![caster, UnitStatic::default(), UnitStatic::default(), UnitStatic::default()])
}

#[test]
fn cast_is_refused_and_inner_hero_shaken_makes_the_whole_unit_idle_from_199() {
    assert_eq!(shaken_idle_refusal(false, false, GATE), "");
    assert_eq!(shaken_idle_refusal(true, false, GATE), "Shaken units must stay idle for one activation to recover");
    assert_eq!(shaken_idle_refusal(false, true, GATE), "Shaken units must stay idle for one activation to recover");
    assert_eq!(shaken_idle_refusal(false, true, GATE - 1), "", "below 199 a joined Shaken hero alone does not refuse");
    assert_eq!(shaken_idle_refusal(true, false, GATE - 1), "Shaken units must stay idle for one activation to recover",
        "the unit's own Shaken flag refuses at every epoch");

    let (st, statics) = cast_fixture();
    let los = vec![true; st.units()];
    let mut steady = st.clone();
    cast_phase(&statics, &mut steady, 0, &los, joined_seams(GATE), None);
    assert!(!steady.cast_events.is_empty(), "steady control casts");

    let mut hero_shaken = st.clone();
    hero_shaken.shaken[1] = true;

    let mut at_199 = hero_shaken.clone();
    cast_phase(&statics, &mut at_199, 0, &los, joined_seams(GATE), None);
    assert!(at_199.cast_events.is_empty(), "joined hero Shaken at 199: cast_phase casts nothing: {:?}", at_199.cast_events);
    assert_eq!(at_199.casts, hero_shaken.casts, "joined hero Shaken at 199: no spell token is spent");

    let mut at_198 = hero_shaken.clone();
    cast_phase(&statics, &mut at_198, 0, &los, joined_seams(GATE - 1), None);
    assert!(!at_198.cast_events.is_empty(), "joined hero Shaken at 198 keeps the old cast");

    let cast = Input::Cast(CastInput {
        seq: 0,
        caster: "a".into(),
        spell: "bolt".into(),
        targets: vec!["b".into()],
        base: 4,
        threshold: 0,
        once: true,
        ..Default::default()
    });
    let t = [Input::Begin, Input::Casts, cast];
    let refused = step_activation(&statics, &hero_shaken, "a", &Terrain::default(), joined_seams(GATE), &t, true);
    match refused {
        ActStep::Refused { index, reason } => {
            assert_eq!(index, 2, "the refusal points at the cast input");
            assert_eq!(reason, "cast 0: Shaken units must stay idle for one activation to recover");
        }
        other => panic!("joined hero Shaken at 199 must be refused at the door: {other:?}"),
    }
    let old = step_activation(&statics, &hero_shaken, "a", &Terrain::default(), joined_seams(GATE - 1), &t, true);
    assert!(!matches!(old, ActStep::Refused { .. }), "joined hero Shaken at 198 is not refused at the door: {old:?}");
}

#[test]
fn coordinate_is_not_offered_for_a_shaken_bearer_from_199() {
    let gate = GATE;
    assert_eq!(crate::round::coordinate_refusal(true, false, 3, true, gate), "shaken");
    assert_eq!(crate::round::coordinate_refusal(true, false, 0, true, gate), "shaken", "Shaken outranks no candidates");
    assert_eq!(crate::round::coordinate_refusal(true, true, 3, true, gate), "chain", "the chain refusal keeps its precedence");
    assert_eq!(crate::round::coordinate_refusal(false, false, 3, true, gate), "dead", "death keeps its precedence");
    assert_eq!(crate::round::coordinate_refusal(true, false, 3, true, gate - 1), "", "below 199 a Shaken bearer keeps the old answer");
    assert_eq!(crate::round::coordinate_refusal(true, false, 3, false, gate), "");
}
