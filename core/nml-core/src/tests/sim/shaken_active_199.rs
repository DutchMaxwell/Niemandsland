//! GF Core Rules v3.6.1 p. 1, Shaken: a Shaken unit spends its activation idle —
//! no actions and no active special rules. From EPOCH_199_MARK_GRANTS the core
//! gates the whole pre-attack beat block on `was_shaken`, which covers every
//! living part of a joined unit. Below 199 and for a steady unit the beats stay.
use super::*;
use crate::activation::{step_activation, ActStep, Input};
use crate::acts::EPOCH_199_MARK_GRANTS as GATE;
use crate::terrain::Terrain;

type Family = (&'static str, (State, Vec<UnitStatic>, Action));

fn seams(epoch: u32) -> Seams {
    Seams { rules_epoch: epoch, ..Seams::default() }
}

fn tray_run(
    statics: &[UnitStatic],
    st: &State,
    action: &Action,
    terrain: &Terrain,
    epoch: u32,
) -> (State, ShootResult, Vec<String>) {
    let mut tray = Tray::supplied((0..32).map(|_| vec![6u8; 16]).collect());
    let mut rng = crate::rng::GodotRng::new(0);
    let (next, shot) = resolve_stochastic_tray_on_board(
        statics, st, action, terrain, seams(epoch), &mut rng, &mut tray,
    )
    .expect("resolve");
    let mut lines: Vec<String> = shot.log.clone();
    lines.extend(tray.all_lines().into_iter().map(|l| l.text));
    (next, shot, lines)
}

fn step_done(
    statics: &[UnitStatic],
    st: &State,
    action_kind: i64,
    dest: Option<[f64; 3]>,
    terrain: &Terrain,
    epoch: u32,
) -> (State, Vec<String>) {
    let mut t = vec![
        Input::Begin,
        Input::Intent {
            kind: action_kind,
            shoot: None,
            split: None,
            charge: None,
            no_step: false,
            no_defender_step: false,
            teleport: None,
        },
    ];
    if let Some(dest) = dest {
        t.push(Input::Placed { at: vec![dest], trails: vec![], pose: None, free: false });
    }
    loop {
        match step_activation(statics, st, "a", terrain, seams(epoch), &t, true) {
            ActStep::NeedRoll { count, .. } => t.push(Input::Faces(vec![6; count.max(0) as usize])),
            ActStep::Done { state, lines, .. } => {
                return (state, lines.into_iter().map(|l| l.text).collect());
            }
            other => panic!("unexpected activation step at epoch {epoch}: {other:?}"),
        }
    }
}

fn fired(lines: &[String], rule: &str) -> bool {
    lines.iter().any(|l| l.contains(rule))
}

fn assert_same_outcome(rule: &str, control: &State, steady: &State) {
    assert_eq!(control.alive, steady.alive, "{rule}: alive differs from the steady control");
    assert_eq!(control.wounds, steady.wounds, "{rule}: wounds differ from the steady control");
    assert_eq!(control.positions, steady.positions, "{rule}: positions differ from the steady control");
    assert_eq!(control.buffs, steady.buffs, "{rule}: buffs differ from the steady control");
    assert_eq!(control.fatigued, steady.fatigued, "{rule}: fatigue differs from the steady control");
    assert_eq!(control.piercing_tag_markers, steady.piercing_tag_markers, "{rule}: tag markers differ from the steady control");
    assert_eq!(control.piercing_tag_used, steady.piercing_tag_used, "{rule}: tag used differs from the steady control");
    assert_eq!(control.activated, steady.activated, "{rule}: activation differs from the steady control");
}

fn mend_fixture() -> (State, Vec<UnitStatic>, Action) {
    let (st, statics) = mend_line();
    (st, statics, mend_action())
}

fn breath_fixture() -> (State, Vec<UnitStatic>, Action) {
    let (st, statics) = breath_line();
    (st, statics, breath_action())
}

fn buff_fixture() -> (State, Vec<UnitStatic>, Action) {
    let (st, mut statics) = buff_line();
    statics[0].utility_buffs = vec![UtilityBuff { move_mod: 1, ..ub("Rapid Rush Buff") }];
    (st, statics, buff_action(None))
}

fn debuff_fixture() -> (State, Vec<UnitStatic>, Action) {
    let (st, mut statics) = buff_line();
    statics[0].utility_buffs = vec![UtilityBuff {
        hit_mod: -1,
        range_in: 18.0,
        target: "enemy".into(),
        needs_los: true,
        ..ub("Precision Debuff")
    }];
    (st, statics, buff_action(None))
}

fn tag_fixture() -> (State, Vec<UnitStatic>, Action) {
    let (st, statics) = tag_line("Piercing Tag", 2, 24.0);
    (st, statics, buff_action(None))
}

fn mind_control_fixture(epoch: u32) -> (State, Vec<UnitStatic>, Action) {
    let (st, statics) = storm_line("Mind Control", "jackals", epoch);
    (st, statics, storm_action())
}

fn fatigue_fixture(epoch: u32) -> (State, Vec<UnitStatic>, Action) {
    let (st, statics) = storm_line("Fatigue Debuff", "daemons_of_war", epoch);
    (st, statics, storm_action())
}

#[test]
fn the_gate_stops_every_beat_family_for_a_shaken_unit_from_199() {
    let families: Vec<Family> = vec![
        ("Mend", mend_fixture()),
        ("Breath Attack", breath_fixture()),
        ("Rapid Rush Buff", buff_fixture()),
        ("Precision Debuff", debuff_fixture()),
        ("Piercing Tag", tag_fixture()),
        ("Mind Control", mind_control_fixture(GATE)),
        ("Fatigue Debuff", fatigue_fixture(GATE)),
    ];
    for (rule, (st, statics, action)) in families {
        let terrain = Terrain::default();
        let mut shaken = st.clone();
        shaken.shaken[0] = true;

        let (next_199, shot_199, lines_199) = tray_run(&statics, &shaken, &action, &terrain, GATE);
        assert!(!fired(&shot_199.log, rule) && !fired(&lines_199, rule), "{rule}: fired at 199: {lines_199:?}");
        assert!(shot_199.rolls.is_empty(), "{rule}: drew dice at 199: {:?}", shot_199.rolls);
        assert!(next_199.buffs.iter().all(Vec::is_empty), "{rule}: a buff landed at 199");

        let (next_198, shot_198, lines_198) = tray_run(&statics, &shaken, &action, &terrain, GATE - 1);
        assert!(fired(&shot_198.log, rule) || fired(&lines_198, rule), "{rule}: 198 control did not fire: {lines_198:?}");

        let (next_steady, shot_steady, lines_steady) = tray_run(&statics, &st, &action, &terrain, GATE);
        assert!(fired(&shot_steady.log, rule) || fired(&lines_steady, rule), "{rule}: steady control did not fire: {lines_steady:?}");
        assert_same_outcome(rule, &next_198, &next_steady);
    }
}

#[test]
fn the_human_step_path_also_stops_every_beat_family_for_a_shaken_unit_from_199() {
    let families: Vec<Family> = vec![
        ("Mend", mend_fixture()),
        ("Breath Attack", breath_fixture()),
        ("Rapid Rush Buff", buff_fixture()),
        ("Precision Debuff", debuff_fixture()),
        ("Piercing Tag", tag_fixture()),
        ("Mind Control", mind_control_fixture(GATE)),
        ("Fatigue Debuff", fatigue_fixture(GATE)),
    ];
    for (rule, (st, statics, _)) in families {
        let terrain = Terrain::default();
        let mut shaken = st.clone();
        shaken.shaken[0] = true;

        let (next_199, lines_199) = step_done(&statics, &shaken, HOLD, None, &terrain, GATE);
        assert!(!fired(&lines_199, rule), "{rule}: human step fired at 199: {lines_199:?}");
        assert!(next_199.buffs.iter().all(Vec::is_empty), "{rule}: human buff landed at 199");

        let (next_198, lines_198) = step_done(&statics, &shaken, HOLD, None, &terrain, GATE - 1);
        assert!(fired(&lines_198, rule), "{rule}: human 198 control did not fire: {lines_198:?}");

        let (next_steady, lines_steady) = step_done(&statics, &st, HOLD, None, &terrain, GATE);
        assert!(fired(&lines_steady, rule), "{rule}: human steady control did not fire: {lines_steady:?}");
        assert_same_outcome(rule, &next_198, &next_steady);
    }
}

#[test]
fn a_shaken_part_of_a_joined_unit_is_its_whole_units_idle_activation() {
    let (st, statics, action) = mend_fixture();
    let terrain = Terrain::default();

    let run = |shaken: &State, epoch: u32| -> (State, Vec<String>) {
        let mut tray = Tray::supplied((0..32).map(|_| vec![6u8; 16]).collect());
        let mut rng = crate::rng::GodotRng::new(0);
        let (next, shot) = resolve_stochastic_tray_on_board(
            &statics, shaken, &action, &terrain,
            Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() },
            &mut rng, &mut tray,
        )
        .expect("resolve");
        let mut lines: Vec<String> = shot.log.clone();
        lines.extend(tray.all_lines().into_iter().map(|l| l.text));
        (next, lines)
    };

    let mut host_shaken = st.clone();
    host_shaken.shaken[0] = true;
    let (_, host_lines_199) = run(&host_shaken, GATE);
    assert!(!fired(&host_lines_199, "Mend"), "host Shaken fired at 199: {host_lines_199:?}");
    let (_, host_lines_198) = run(&host_shaken, GATE - 1);
    assert!(fired(&host_lines_198, "Mend"), "host Shaken 198 control did not fire: {host_lines_198:?}");

    let mut hero_shaken = st.clone();
    hero_shaken.shaken[1] = true;
    let (_, hero_lines_199) = run(&hero_shaken, GATE);
    assert!(!fired(&hero_lines_199, "Mend"), "joined hero Shaken fired at 199: {hero_lines_199:?}");
    let (_, hero_lines_198) = run(&hero_shaken, GATE - 1);
    assert!(fired(&hero_lines_198, "Mend"), "joined hero Shaken 198 control did not fire: {hero_lines_198:?}");

    let mut dead_part = st.clone();
    dead_part.alive[1] = 0;
    dead_part.wounds[1].clear();
    dead_part.positions[1].clear();
    dead_part.shaken[1] = true;
    let (_, dead_lines) = run(&dead_part, GATE);
    assert!(fired(&dead_lines, "Mend"), "a dead Shaken part must not idle the living unit: {dead_lines:?}");
}

#[test]
fn a_shaken_unit_on_dangerous_ground_still_takes_the_terrain_test_but_no_beat() {
    let (mut st, mut statics) = buff_line();
    st.positions[0] = vec![[4.0 * IN2M, 0.0, 0.0], [4.02 * IN2M, 0.0, 0.0]];
    st.shaken[0] = true;
    statics[0].utility_buffs = vec![UtilityBuff { hit_mod: 1, ..ub("Precision Attacks Buff") }];
    let board = dangerous_bar_board();
    let action = buff_action(None);

    for (epoch, should_buff) in [(GATE, false), (GATE - 1, true)] {
        let mut tray = Tray::supplied(vec![vec![1, 6]]);
        let mut rng = crate::rng::GodotRng::new(0);
        let (next, shot) = resolve_stochastic_tray_on_board(
            &statics, &st, &action, &board, seams(epoch), &mut rng, &mut tray,
        )
        .expect("dangerous resolve");
        assert_eq!(shot.rolls.iter().filter(|r| r.target == DANGEROUS_TARGET).count(), 1, "epoch {epoch}: the Dangerous test still runs");
        let buffed = next.buffs.iter().flatten().any(|b| &*b.name == "Precision Attacks Buff");
        assert_eq!(buffed, should_buff, "epoch {epoch}: buff landed={buffed}");
    }
}

#[test]
fn a_shaken_aircraft_flies_but_uses_no_beat_from_199() {
    let (st, statics) = breath_line();
    let mut shaken = st.clone();
    shaken.shaken[0] = true;
    shaken.aircraft[0] = true;
    let action = Action {
        kind: ADVANCE,
        unit: "a".into(),
        dest: Some([1.0 * IN2M, 0.0, 0.0]),
        ..breath_action()
    };
    let terrain = Terrain::default();

    let (next_199, shot_199, _) = tray_run(&statics, &shaken, &action, &terrain, GATE);
    assert_ne!(next_199.positions[0], st.positions[0], "the Aircraft still flies when Shaken");
    assert!(shot_199.rolls.is_empty(), "a Shaken Aircraft used a beat at 199: {:?}", shot_199.rolls);

    let (next_198, shot_198, _) = tray_run(&statics, &shaken, &action, &terrain, GATE - 1);
    assert_ne!(next_198.positions[0], st.positions[0], "the 198 Aircraft flies too");
    assert!(!shot_198.rolls.is_empty(), "the 198 control did not breathe");
}

#[test]
fn a_shaken_defender_still_strikes_back_from_199() {
    let profile: Profile = serde_json::from_str(r#"{"unit_id":"u","name":"u"}"#).unwrap();
    let blade = |n: &str| ShootProfile { name: n.into(), attacks: 1, count: 1, range: 0, ..Default::default() };
    let statics = vec![
        UnitStatic {
            ctx: Ctx { quality: 4, defense: 4, tough: 1, models: 1, ..Default::default() },
            name: "Charger".into(),
            melee: vec![blade("Blade")],
            model_count: 1,
            wounds_max: vec![1],
            ..Default::default()
        },
        UnitStatic {
            ctx: Ctx { quality: 4, defense: 4, tough: 1, models: 3, ..Default::default() },
            name: "Defender".into(),
            melee: vec![blade("Club")],
            model_count: 3,
            wounds_max: vec![1; 3],
            ..Default::default()
        },
    ];
    let mut st = four_unit_line();
    st.roster = Rc::new(Roster { keys: vec!["a".into(), "b".into()], index: HashMap::new(), profile: vec![0, 1] });
    st.profiles = Rc::new(Profiles { list: vec![profile.clone(), profile], index: HashMap::new() });
    st.player = vec![0, 1];
    st.alive = vec![1, 3];
    st.shaken = vec![false, true];
    st.attached = Rc::new(vec![vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None]);
    st.positions[0] = vec![[IN2M, 0.0, 0.0]];
    st.wounds[0] = vec![1];
    Rc::make_mut(&mut st.radii)[0] = vec![IN2M];
    st.positions[1] = vec![[0.0, 0.0, 0.0]; 3];
    st.wounds[1] = vec![1; 3];
    Rc::make_mut(&mut st.radii)[1] = vec![IN2M; 3];

    let mut tray = Tray::seeded(27);
    let mut shot = ShootResult::default();
    tray_charge(&statics, &mut st, 0, 1, seams(GATE), &mut tray, &mut shot, 0.0, Cover::Recorded(None));
    assert!(shot.rolls.iter().any(|r| r.kind == "attack" && r.owner == "Defender"), "a Shaken defender must still strike back: {:?}", shot.rolls);
}

fn joined_run(
    statics: &[UnitStatic],
    state: &State,
    action: &Action,
    terrain: &Terrain,
    epoch: u32,
) -> State {
    let mut tray = Tray::supplied((0..32).map(|_| vec![6u8; 16]).collect());
    let mut rng = crate::rng::GodotRng::new(0);
    let (next, _) = resolve_stochastic_tray_on_board(
        statics, state, action, terrain,
        Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() },
        &mut rng, &mut tray,
    )
    .expect("resolve");
    next
}

#[test]
fn a_shaken_joined_hero_blocks_the_hosts_growth_marker_from_199() {
    let (st, mut statics, action) = mend_fixture();
    statics[0].growth = vec![GrowthRule {
        name: "Test Growth".into(),
        per_round: true,
        max_markers: 2,
        ..Default::default()
    }];
    let terrain = Terrain::default();
    let mut hero_shaken = st.clone();
    hero_shaken.shaken[1] = true;

    let at_199 = joined_run(&statics, &hero_shaken, &action, &terrain, GATE);
    assert_eq!(at_199.growth_markers[0], 0, "the Shaken joined hero must block the host's Growth marker at 199");
    let at_198 = joined_run(&statics, &hero_shaken, &action, &terrain, GATE - 1);
    assert_eq!(at_198.growth_markers[0], 1, "the 198 control keeps today's marker");
}

#[test]
fn a_shaken_joined_hero_recovers_host_and_hero_after_idle_from_199() {
    let (st, statics, action) = mend_fixture();
    let terrain = Terrain::default();
    let mut hero_shaken = st.clone();
    hero_shaken.shaken[1] = true;

    let at_199 = joined_run(&statics, &hero_shaken, &action, &terrain, GATE);
    assert!(!at_199.shaken[0], "the steady host stays steady at 199");
    assert!(!at_199.shaken[1], "the Shaken joined hero is steady after the idle activation at 199");
    let at_198 = joined_run(&statics, &hero_shaken, &action, &terrain, GATE - 1);
    assert!(!at_198.shaken[0], "the steady host stays steady at 198");
    assert!(at_198.shaken[1], "the 198 control keeps the joined hero Shaken");
}
