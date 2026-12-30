//! Firefight and Skirmish command groups lend a Banner or Musician bonus to chosen friends.
use super::*;

/// Unit "a" (player 0, `sys`, with `rules`) at the origin; its side's "ah" 5 in east and the enemy "b" 2 in west, the
/// enemy "bh" far off. `extra` adds a second friendly unit by moving "bh" onto player 0 at (x, z) in inches.
fn picks_line(sys: &str, rules: &[&str], extra: Option<(f64, f64)>) -> State {
    let mut st = four_unit_line();
    let keys = st.roster.keys.clone();
    st.roster = Rc::new(Roster { index: keys.iter().cloned().zip(0..).collect(), keys, profile: vec![0, 1, 2, 3] });
    let mut list = Vec::new();
    for i in 0..4 {
        let mut p = st.profiles.list[0].clone();
        p.game_system = sys.into();
        p.special_rules = if i == 0 { rules.iter().map(|r| r.to_string()).collect() } else { Vec::new() };
        list.push(p);
    }
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    let at = |x: f64, z: f64| [x * IN2M, 0.0, z * IN2M];
    st.positions = vec![vec![at(0.0, 0.0)], vec![at(5.0, 0.0)], vec![at(-2.0, 0.0)], vec![at(30.0, 30.0)]];
    st.player = vec![0, 0, 1, 1];
    st.alive = vec![1, 1, 1, 1];
    if let Some((x, z)) = extra {
        st.positions[3] = vec![at(x, z)];
        st.player[3] = 0;
    }
    st
}

/// The default picks: the two nearest LIVING FRIENDLY units by unit-centre distance, ties by unit key; never the enemy,
/// never the unit itself; nothing for a unit without a command group or outside Firefight and Skirmish.
#[test]
fn default_command_picks_are_the_two_nearest_friends() {
    assert_eq!(picks_line("aofs", &["Banner"], None).default_command_picks(0), vec!["ah".to_string()], "one friend, the enemy at 2 in is no pick");
    assert_eq!(picks_line("aofs", &["Musician"], Some((3.0, 0.0))).default_command_picks(0), vec!["bh".to_string(), "ah".to_string()], "nearest first");
    assert_eq!(picks_line("aofs", &["Banner"], Some((-5.0, 0.0))).default_command_picks(0), vec!["ah".to_string(), "bh".to_string()], "a tie goes by key");
    let mut three = picks_line("aofs", &["Banner"], Some((3.0, 0.0)));
    three.player[2] = 0;
    assert_eq!(three.default_command_picks(0), vec!["b".to_string(), "bh".to_string()], "three friends: only the two nearest");
    let mut dead = picks_line("aofs", &["Banner"], Some((3.0, 0.0)));
    dead.alive[3] = 0;
    assert_eq!(dead.default_command_picks(0), vec!["ah".to_string()], "a dead unit is no pick");
    assert!(picks_line("aofs", &[], Some((3.0, 0.0))).default_command_picks(0).is_empty(), "no command group");
    assert!(picks_line("aof", &["Banner"], Some((3.0, 0.0))).default_command_picks(0).is_empty(), "aof has no picks");
}

/// The picks ride the header profile: `command_picks` reads as written, and a header without the key reads none.
#[test]
fn command_picks_read_off_the_header_profile() {
    let with: crate::state::Profile = serde_json::from_str(r#"{"unit_id":"a","name":"A","quality":4,"defense":4,"tough":1,
        "wounds_max":[1],"model_count":1,"base_radius":0.016,"game_system":"aofs","faction_folder":"x","special_rules":["Banner"],
        "command_picks":["ah","bh"],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[]}"#).expect("profile");
    assert_eq!(with.command_picks, vec!["ah".to_string(), "bh".to_string()]);
    let without: crate::state::Profile = serde_json::from_str(r#"{"unit_id":"a","name":"A","quality":4,"defense":4,"tough":1,
        "wounds_max":[1],"model_count":1,"base_radius":0.016,"game_system":"aofs","faction_folder":"x","special_rules":["Banner"],
        "move_bands":{"advance":6.0,"rush":12.0},"weapons":[]}"#).expect("profile");
    assert!(without.command_picks.is_empty());
}

/// `att_def`'s Def (unit 2, player 1, Quality 4, five models) tests morale once on one die; `own` gives Def its own
/// Banner (stamped +1) with the bearer alive or killed, `pick` lets unit 3 "Ban" (Def's side, or the enemy's) carry a
/// Banner that picked Def with its bearer alive or killed. `None` = not there. The lines said before the die.
fn banner_test(epoch: u32, own: Option<bool>, pick: Option<(bool, bool)>, cause: Option<&str>) -> Vec<String> {
    banner_roll("aofs", epoch, own, pick, cause).1
}

fn banner_roll(system: &str, epoch: u32, own: Option<bool>, pick: Option<(bool, bool)>, cause: Option<&str>) -> (i64, Vec<String>) {
    let seams = Seams { rules_epoch: epoch, tray_exact: true, ..Seams::default() };
    let (mut st, mut statics) = super::save_lines::att_def(5, 1);
    (statics[2].model_count, statics[2].ctx.quality, statics[2].quality, statics[3].name) = (10, 4, 4, "Ban".into());
    let keys = st.roster.keys.clone();
    st.roster = Rc::new(Roster { index: keys.iter().cloned().zip(0..).collect(), keys: keys.clone(), profile: vec![0, 1, 2, 3] });
    let mut list = Vec::new();
    for _ in 0..4 {
        let mut p = st.profiles.list[0].clone();
        p.game_system = system.into();
        p.special_rules = Vec::new();
        list.push(p);
    }
    st.cmd_bearer = vec![None; 4];
    if let Some(alive) = own {
        list[2].special_rules = vec!["Banner".into()];
        st.morale_bonus[2] = 1;
        st.cmd_bearer[2] = alive.then_some(4);
    }
    if let Some((friend, alive)) = pick {
        list[3].special_rules = vec!["Banner".into()];
        list[3].command_picks = vec![keys[2].clone()];
        st.player[3] = if friend { 1 } else { 0 };
        (st.alive[3], st.cmd_bearer[3]) = (1, Some(0));
        if !alive {
            st.kit_remove(3, 0); // the bearer's slot leaves the table, as the attack that kills him removes it
        }
    }
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    let mut tray = Tray::supplied(vec![vec![6]]);
    let mut shot = ShootResult::default();
    tray_morale_for(&mut st, &statics, 2, false, true, cause, seams, &mut tray, &mut shot, None, None);
    (shot.rolls[0].target, tray.lines_upto(0).into_iter().map(|l| l.text).collect())
}

const S4A: u32 = crate::acts::EPOCH_103_COMMAND_BANNER;

/// Epoch 103: the command-group gate is closed for a record at 102 (no record carries it; 101 is the last live one) and open
/// for a fresh record.
#[test]
fn epoch_103_command_gate_is_closed_at_102_and_open_from_103() {
    assert_eq!(S4A, 103);
    assert!(!crate::acts::rule_on(crate::acts::EPOCH_102_CASUALTY_CHAIN, S4A), "a record at 102 replays without the bearer");
    assert!(!crate::acts::rule_on(crate::acts::EPOCH_101_SKIRMISH_PUSH, S4A), "a record at 101 replays as recorded");
    assert!(crate::acts::rule_on(crate::acts::CURRENT_RULES_EPOCH, S4A), "a fresh play_game() stamps the command gate on");
}

/// Ruling D17, the own half (E15-04): a command group's own Banner counts while its bearer lives; once he is killed the unit
/// loses the +1 and says so. Below the placeholder the stamped +1 stays, as every record before it.
#[test]
fn the_own_banner_goes_with_its_bearer() {
    assert_eq!(banner_test(S4A, Some(true), None, None), ["Banner: Def gets +1 to morale test rolls (passes on 3+)"]);
    assert_eq!(banner_test(S4A, Some(false), None, None),
        ["Banner: Def's bearer (the last model carries it - no per-model data) is dead - no +1"]);
    assert_eq!(banner_test(S4A - 1, Some(false), None, None), ["Banner: Def gets +1 to morale test rolls (passes on 3+)"], "old leg");
}

/// Ruling D17, the picked half (E15-02, E15-04): a friendly Banner unit's pick gets +1 on a shooting or melee test while the
/// bearer lives and loses it with him; never on a test another rule forced, never from the enemy's Banner, never below the
/// placeholder.
#[test]
fn a_picked_unit_gets_the_banner_while_its_bearer_lives() {
    assert_eq!(banner_test(S4A, None, Some((true, true)), None),
        ["Banner (from Ban, the last model carries it - no per-model data): Def gets +1 to its morale test roll (passes on 3+)"]);
    assert_eq!(banner_test(S4A, None, Some((true, false)), None),
        ["Banner (from Ban): its bearer is dead - Def's morale test gets no +1"]);
    assert!(banner_test(S4A, None, Some((true, true)), Some("Dangerous terrain")).is_empty(), "only shooting or melee");
    assert!(banner_test(S4A, None, Some((false, true)), None).is_empty(), "the enemy's Banner lends nothing");
    assert!(banner_test(S4A - 1, None, Some((true, true)), None).is_empty(), "old leg: no picks");
}

/// `picks_line`'s "a" (unit 0) carries a Musician that picked "ah" (unit 1); `bearer` alive or killed. Advance and Rush
/// allowance of every unit at `epoch`, and the names that widened them.
fn musician_allowance(epoch: u32, bearer: bool) -> Vec<(f64, f64, Vec<String>)> {
    let mut st = picks_line("aofs", &["Musician"], None);
    let mut list = st.profiles.list.clone();
    list[0].command_picks = vec!["ah".into(), "b".into()]; // "b" is the enemy: no pick
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    st.cmd_bearer = vec![Some(0), None, None, None];
    if !bearer {
        st.kit_remove(0, 0);
    }
    st.bands = vec![Bands { advance: 6.0, rush: 12.0, charge: None }; 4];
    let statics: Vec<UnitStatic> = ["A", "Ah", "B", "Bh"].iter().map(|n| UnitStatic { name: (*n).into(), ..Default::default() }).collect();
    let seams = Seams { rules_epoch: epoch, ..Seams::default() };
    (0..3).map(|u| {
        let a = crate::activation::allowance(&statics, &st, u, seams, &crate::terrain::Terrain::default());
        (a.advance, a.rush, a.widened_by)
    }).collect()
}

/// Ruling D17 for the Musician (E15-03): the pick moves +1 in on move actions while the bearer lives and the allowance
/// names it; a killed bearer takes the own unit's recorded inch back and lends the pick nothing; the enemy is never a pick;
/// below the placeholder every band is the recorded one.
#[test]
fn the_musician_inch_lives_with_its_bearer() {
    let m = vec!["Musician".to_string()];
    assert_eq!(musician_allowance(S4A, true), [(6.0, 12.0, vec![]), (7.0, 13.0, m.clone()), (6.0, 12.0, vec![])]);
    assert_eq!(musician_allowance(S4A, false), [(5.0, 11.0, vec![]), (6.0, 12.0, vec![]), (6.0, 12.0, vec![])]);
    assert_eq!(musician_allowance(S4A - 1, false), [(6.0, 12.0, vec![]), (6.0, 12.0, vec![]), (6.0, 12.0, vec![])], "old leg");
}

/// Each change says so on the move: the inch given to the pick, the one a killed bearer takes back, and the pick's loss.
#[test]
fn the_musician_says_what_it_gives_and_takes() {
    let mut st = picks_line("aofs", &["Musician"], None);
    let mut list = st.profiles.list.clone();
    list[0].command_picks = vec!["ah".into()];
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    st.cmd_bearer = vec![Some(0), None, None, None];
    let statics: Vec<UnitStatic> = ["A", "Ah", "B", "Bh"].iter().map(|n| UnitStatic { name: (*n).into(), ..Default::default() }).collect();
    assert_eq!(crate::sim::command_musician_in(&statics, &st, 1, ADVANCE, S4A),
        (1.0, Some("Musician (from A, the last model carries it - no per-model data): Ah moves +1\"".into())));
    assert_eq!(crate::sim::command_musician_in(&statics, &st, 0, RUSH, S4A), (0.0, None), "the own inch is already in the bands");
    assert_eq!(crate::sim::command_musician_in(&statics, &st, 1, HOLD, S4A), (0.0, None), "Hold is no move action");
    st.kit_remove(0, 0);
    assert_eq!(crate::sim::command_musician_in(&statics, &st, 0, CHARGE, S4A),
        (-1.0, Some("Musician: A's bearer (the last model carries it - no per-model data) is dead - no +1\" move".into())));
    assert_eq!(crate::sim::command_musician_in(&statics, &st, 1, ADVANCE, S4A),
        (0.0, Some("Musician (from A): its bearer is dead - Ah gets no +1\" move".into())));
}

/// From the new epoch a unit without a Hero that gets its own Musician's inch says so on every move action.
#[test]
fn the_plain_own_musician_inch_is_said_from_265() {
    let mut st = picks_line("aofs", &["Musician"], None);
    st.cmd_bearer = vec![Some(0), None, None, None];
    let statics: Vec<UnitStatic> = ["A", "Ah", "B", "Bh"].iter().map(|n| UnitStatic { name: (*n).into(), ..Default::default() }).collect();
    assert_eq!(crate::sim::command_musician_in(&statics, &st, 0, RUSH, 264), (0.0, None), "old epoch stays silent");
    assert_eq!(crate::sim::command_musician_in(&statics, &st, 0, RUSH, 265),
        (0.0, Some("Musician: A moves +1\"".into())), "the plain own inch is named from the new epoch");
    assert_eq!(crate::sim::command_musician_in(&statics, &st, 0, ADVANCE, 265),
        (0.0, Some("Musician: A moves +1\"".into())));
    assert_eq!(crate::sim::command_musician_in(&statics, &st, 0, CHARGE, 265),
        (0.0, Some("Musician: A moves +1\"".into())));
    assert_eq!(crate::sim::command_musician_in(&statics, &st, 0, HOLD, 265), (0.0, None), "Hold is no move action");
}

/// The real charge spends the same band: a Musician whose bearer is dead falls 1 in short of a charge the recorded band
/// reaches (no melee is fought), and the move log says why.
#[test]
fn a_dead_musician_bearer_shortens_the_charge() {
    let (mut st, statics) = vr_charge_line(11.5);
    let mut list = st.profiles.list.clone();
    for p in &mut list {
        p.game_system = "aofs".into();
    }
    list[0].special_rules = vec!["Musician".into()];
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    st.cmd_bearer = vec![None, None];
    let charge = vr_charge();
    let run = |epoch| {
        let mut tray = Tray::seeded(11);
        let mut rng = crate::rng::GodotRng::new(0);
        resolve_stochastic_tray_on_board(&statics, &st, &charge, &small_board(),
            Seams { rules_epoch: epoch, movement: true, ..Seams::default() }, &mut rng, &mut tray).unwrap()
    };
    let fought = |log: &[String]| log.iter().any(|l| l.starts_with("[Melee result]"));
    let (_, old_log) = run(S4A - 1);
    assert!(fought(&old_log.log), "the recorded 12 in band reaches 11.5 in: {:?}", old_log.log);
    assert!(old_log.log.iter().all(|l| !l.starts_with("Musician")));
    let (_, new_log) = run(S4A);
    assert!(!fought(&new_log.log), "11 in falls short: {:?}", new_log.log);
    assert!(new_log.log.iter().any(|l| l == "Musician: Charger's bearer (the last model carries it - no per-model data) is dead - no +1\" move"),
        "{:?}", new_log.log);
}

const TWO: u32 = crate::acts::EPOCH_104_TWO_BEARERS;

/// KIT-BEARER-NAME (lead ruling 26.11.): the Banner and the Musician sit on two models. Killing the Banner's model keeps the
/// Musician's inch; killing the Musician's own model takes it back. One epoch below, the Musician rides with the one bearer.
#[test]
fn the_musician_lives_with_its_own_model() {
    assert_eq!(TWO, 104);
    assert!(crate::acts::rule_on(crate::acts::CURRENT_RULES_EPOCH, TWO), "a fresh play_game() stamps it on");
    assert!(!crate::acts::rule_on(crate::acts::EPOCH_103_COMMAND_BANNER, TWO), "a record at 103 replays as recorded");
    let mut st = picks_line("aofs", &["Banner", "Musician"], None);
    st.cmd_bearer = vec![Some(0), None, None, None];
    st.cmd_musician = vec![Some(1), None, None, None];
    let statics: Vec<UnitStatic> = ["A", "Ah", "B", "Bh"].iter().map(|n| UnitStatic { name: (*n).into(), ..Default::default() }).collect();
    st.kit_remove(0, 0);
    assert_eq!((st.cmd_bearer[0], st.cmd_musician[0]), (None, Some(0)), "the Banner's model fell, the Musician moved up");
    assert_eq!(crate::sim::command_musician_in(&statics, &st, 0, RUSH, TWO), (0.0, None), "the Musician's model lives");
    assert_eq!(crate::sim::command_musician_in(&statics, &st, 0, RUSH, crate::acts::EPOCH_103_COMMAND_BANNER).0, -1.0,
        "old leg: a record at 103 - it rode with the Banner");
    st.kit_remove(0, 0);
    assert_eq!(crate::sim::command_musician_in(&statics, &st, 0, RUSH, TWO),
        (-1.0, Some("Musician: A's bearer (the last model carries it - no per-model data) is dead - no +1\" move".into())));
    let mut one = picks_line("aofs", &["Musician"], None);
    one.cmd_bearer = vec![Some(0), None, None, None];
    one.kit_remove(0, 0);
    assert_eq!(crate::sim::command_musician_in(&statics, &one, 0, RUSH, TWO).0, -1.0, "no own slot kept: it rides with the one bearer");
}


/// A picking skirmish aura's grant ("<X> (aura)" on a picked unit) ends with its bearer: while a living member of the
/// bearer's chain (the unit, or its joined hero) carries the aura nothing changes and the profile table stays the same one;
/// once none does, the picked unit loses the grant - one line, once - and the bearer's own rules stay as they are.
#[test]
fn a_picked_aura_grant_ends_when_its_bearer_falls() {
    let mut st = picks_line("aofs", &["Relentless Aura", "Relentless"], Some((3.0, 0.0)));
    let mut list = st.profiles.list.clone();
    for (p, n) in list.iter_mut().zip(["A", "Ah", "B", "Bh"]) {
        p.name = n.into();
    }
    list[3].special_rules = vec!["Relentless (aura)".into()];
    list[2].attached_hero_rules = vec![vec!["Relentless (aura)".into()]]; // "bh" is joined to "b"
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    let picks: crate::rules::AuraPicksOf = [("a".to_string(), [("Relentless Aura".to_string(), vec!["bh".to_string()])].into())].into();
    let table = Rc::clone(&st.profiles);
    assert!(crate::rules::drop_fallen_aura_grants(&mut st, &picks).is_empty(), "the bearer lives");
    assert!(Rc::ptr_eq(&table, &st.profiles), "nothing lost: the same table");
    st.alive[0] = 0;
    let mut hero_carries = st.clone();
    let mut list = hero_carries.profiles.list.clone();
    list[1].special_rules = vec!["Relentless Aura".into()];
    hero_carries.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    assert!(crate::rules::drop_fallen_aura_grants(&mut hero_carries, &picks).is_empty(), "a living joined hero still carries it");
    assert_eq!(crate::rules::drop_fallen_aura_grants(&mut st, &picks), vec![crate::rules::LostAuraGrant {
        unit: "bh".into(), grant: "Relentless (aura)".into(), line: "Bh loses Relentless - the aura's bearer has fallen".into() }]);
    assert!(st.profiles.list[3].special_rules.is_empty(), "the picked unit lost the grant");
    assert_eq!(st.profiles.list[2].attached_hero_rules, vec![Vec::<String>::new()], "and its host's list of its rules");
    assert_eq!(st.profiles.list[0].special_rules, vec!["Relentless Aura".to_string(), "Relentless".to_string()], "the bearer's rules stay");
    assert!(crate::rules::drop_fallen_aura_grants(&mut st, &picks).is_empty(), "lost once");
}

/// GF: Firefight / AoF: Skirmish 3.6.1, picking auras: "If this model is killed, picked models that are deployed lose the
/// rule". The bearer falls while one pick stands on the table and the other waits in reserve: at 193 both lose the grant
/// (the recorded reading); from 194 the reserve pick keeps it - one line naming the kept rule - and still has it after it
/// arrives, while the deployed pick loses it as before. The picks are decided once: a later look changes nothing.
#[test]
fn a_pick_in_reserve_keeps_a_fallen_auras_grant_from_194() {
    let line = || {
        let mut st = picks_line("aofs", &["Relentless Aura", "Relentless"], None);
        let mut list = st.profiles.list.clone();
        for (p, n) in list.iter_mut().zip(["A", "Ah", "B", "Bh"]) {
            p.name = n.into();
        }
        list[1].special_rules = vec!["Relentless (aura)".into()];
        list[2].special_rules = vec!["Relentless (aura)".into()];
        st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
        st.dormant = vec![false, false, true, false]; // "b" waits in reserve
        st.alive[0] = 0;
        st
    };
    let picks: crate::rules::AuraPicksOf =
        [("a".to_string(), [("Relentless Aura".to_string(), vec!["ah".to_string(), "b".to_string()])].into())].into();
    let grant = |st: &State, i: usize| st.profiles.list[i].special_rules.contains(&"Relentless (aura)".to_string());
    let keep = crate::acts::EPOCH_194_AURA_RESERVE_PICKS_KEEP;

    let mut old = line();
    let (lost, kept) = crate::rules::drop_fallen_aura_grants_at(&mut old, &picks, &mut crate::rules::AuraFallen::new(), keep - 1);
    assert_eq!(lost.iter().map(|g| g.unit.as_str()).collect::<Vec<_>>(), ["ah", "b"], "193: every pick loses it");
    assert!(kept.is_empty());
    let mut legacy = line();
    assert_eq!(crate::rules::drop_fallen_aura_grants(&mut legacy, &picks), lost, "the old door plays 193");

    let mut st = line();
    let mut fallen = crate::rules::AuraFallen::new();
    let (lost, kept) = crate::rules::drop_fallen_aura_grants_at(&mut st, &picks, &mut fallen, keep);
    assert_eq!(lost.iter().map(|g| g.unit.as_str()).collect::<Vec<_>>(), ["ah"], "194: only the deployed pick loses it");
    assert_eq!(kept, vec!["B keeps Relentless - it was not on the table when the aura's bearer fell".to_string()]);
    assert!(!grant(&st, 1) && grant(&st, 2));
    st.dormant[2] = false; // "b" arrives
    let (lost, kept) = crate::rules::drop_fallen_aura_grants_at(&mut st, &picks, &mut fallen, keep);
    assert!(lost.is_empty() && kept.is_empty(), "decided once: arriving does not take it");
    assert!(grant(&st, 2), "the arrived pick still has it");
    assert!(crate::rules::aura_pick_keeps(keep, false), "194: a pick off the table keeps it");
    assert!(!crate::rules::aura_pick_keeps(keep, true), "a deployed pick never keeps it");
    assert!(!crate::rules::aura_pick_keeps(keep - 1, false) && !crate::rules::aura_pick_keeps(keep - 1, true), "nor any below 194");
}

fn daemon_command(upgrade: &str) -> (State, Vec<UnitStatic>) {
    let mut st = picks_line("gff", &[upgrade], Some((3.0, 0.0)));
    Rc::make_mut(&mut st.attached_to).fill(None);
    let mut list = st.profiles.list.clone();
    let mut statics = Vec::new();
    for (p, name) in list.iter_mut().zip(["Blood Warrior", "Blood Whipper", "Enemy", "War Furies"]) {
        p.faction_folder = "daemons_of_war".into();
        p.name = name.into();
        statics.push(UnitStatic { name: name.into(), ..Default::default() });
    }
    list[0].command_picks = vec!["ah".into(), "bh".into()];
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    st.cmd_bearer = vec![Some(0), None, None, None];
    st.bands = vec![Bands { advance: 6.0, rush: 12.0, charge: None }; 4];
    (st, statics)
}

#[test]
fn firefight_picks_without_the_skirmish_army_limit() {
    for rule in ["Banner", "Musician"] {
        let (st, _) = daemon_command(rule);
        assert_eq!(st.default_command_picks(0), ["bh", "ah"]);
        let pair = [("Warrior".into(), vec![rule.into()]), ("Whipper".into(), vec![rule.into()])];
        assert!(crate::rules::command_limit("gff", &pair).is_ok());
        assert!(crate::rules::command_limit("aofs", &pair).is_err());
        for sys in ["gf", "aof"] {
            let control = picks_line(sys, &[rule], Some((3.0, 0.0)));
            assert!(control.default_command_picks(0).is_empty());
            assert_eq!(control.initial_cmd_bearer(0), None);
        }
    }
}

#[test]
fn firefight_musician_lends_an_inch_until_killed() {
    let (mut st, statics) = daemon_command("Musician");
    let movement = |st: &State, i, rules_epoch| {
        let seams = Seams { rules_epoch, ..Seams::default() };
        let a = crate::activation::allowance(&statics, st, i, seams, &crate::terrain::Terrain::default());
        let (_, line) = command_musician_in(&statics, st, i, ADVANCE, rules_epoch);
        (a.advance, a.rush, line)
    };
    for i in [1, 3] {
        assert_eq!(movement(&st, i, 198), (6.0, 12.0, None));
        let name = &statics[i].name;
        assert_eq!(movement(&st, i, 199), (7.0, 13.0, Some(format!(
            "Musician (from Blood Warrior, the last model carries it - no per-model data): {name} moves +1\""))));
    }
    st.kit_remove(0, 0);
    assert_eq!(movement(&st, 1, 199), (6.0, 12.0, Some(
        "Musician (from Blood Warrior): its bearer is dead - Blood Whipper gets no +1\" move".into())));
}

#[test]
fn firefight_banner_lends_morale_until_killed_only_for_shooting_or_melee() {
    let (mut st, statics) = daemon_command("Banner");
    let bonus = |st: &State, i, rules_epoch, cause| {
        let seams = Seams { rules_epoch, ..Seams::default() };
        let mut ctx = Ctx { quality: 4, ..Default::default() };
        let mut shot = ShootResult::default();
        command_banner(&statics, st, i, cause, false, seams, &mut ctx, &mut shot, &mut Tray::supplied(vec![]));
        (ctx.morale_bonus, shot.log)
    };
    for i in [1, 3] {
        assert_eq!(bonus(&st, i, 198, None), (0, vec![]));
        assert_eq!(bonus(&st, i, 199, Some("Dangerous terrain")), (0, vec![]));
        let name = &statics[i].name;
        assert_eq!(bonus(&st, i, 199, None), (1, vec![format!(
            "Banner (from Blood Warrior, the last model carries it - no per-model data): {name} gets +1 to its morale test roll (passes on 3+)")]));
    }
    st.kit_remove(0, 0);
    assert_eq!(bonus(&st, 1, 199, None), (0, vec![
        "Banner (from Blood Warrior): its bearer is dead - Blood Whipper's morale test gets no +1".into()]));
}

#[test]
fn a_dead_firefight_bearer_does_not_hide_a_second_living_one() {
    for rule in ["Banner", "Musician"] {
        let (mut st, _) = daemon_command(rule);
        let mut list = st.profiles.list.clone();
        list[3].special_rules = vec![rule.into()];
        list[3].command_picks = vec!["ah".into()];
        st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
        st.cmd_bearer[3] = Some(0);
        assert_eq!(command_lender(&st, 1, rule, 199), Some(0));
        st.kit_remove(0, 0);
        assert_eq!(command_lender(&st, 1, rule, 199), Some(3), "{rule}");
    }
}

// The own bonus is already in the movement bands or morale stamp. Only one source can count.
#[test]
fn firefight_own_and_picked_banners_do_not_stack() {
    assert_eq!(banner_roll("gff", 199, Some(true), Some((true, true)), None),
        (3, vec!["Banner: Def gets +1 to morale test rolls (passes on 3+)".into()]));
}

#[test]
fn firefight_after_the_own_banner_falls_only_a_living_lender_counts() {
    let roll = |lender| banner_roll("gff", 199, Some(false), Some((true, lender)), None);
    assert_eq!(roll(true), (3, vec![
        "Banner (from Ban, the last model carries it - no per-model data): Def gets +1 to its morale test roll (passes on 3+)".into()]));
    assert_eq!(roll(false), (4, vec![
        "Banner: Def's bearer (the last model carries it - no per-model data) is dead - no +1".into()]));
}

fn firefight_two_musicians(own: bool, lender: bool) -> (f64, f64, Option<String>) {
    let (mut st, statics) = daemon_command("Musician");
    let mut list = st.profiles.list.clone();
    list[1].special_rules = vec!["Musician".into()];
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    st.cmd_bearer[1] = own.then_some(0);
    st.cmd_bearer[0] = lender.then_some(0);
    st.bands[1] = Bands { advance: 7.0, rush: 13.0, charge: None };
    let seams = Seams { rules_epoch: 199, ..Seams::default() };
    let a = crate::activation::allowance(&statics, &st, 1, seams, &crate::terrain::Terrain::default());
    (a.advance, a.rush, command_musician_in(&statics, &st, 1, ADVANCE, 199).1)
}

#[test]
fn firefight_own_and_picked_musicians_do_not_stack() {
    assert_eq!(firefight_two_musicians(true, true), (7.0, 13.0, Some("Musician: Blood Whipper moves +1\"".into())));
}

#[test]
fn firefight_after_the_own_musician_falls_only_a_living_lender_counts() {
    assert_eq!(firefight_two_musicians(false, true), (7.0, 13.0, Some(
        "Musician (from Blood Warrior, the last model carries it - no per-model data): Blood Whipper moves +1\"".into())));
    assert_eq!(firefight_two_musicians(false, false), (6.0, 12.0, Some(
        "Musician: Blood Whipper's bearer (the last model carries it - no per-model data) is dead - no +1\" move".into())));
}
