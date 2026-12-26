//! `EPOCH_199_MARK_GRANTS`: one volley is one attack — when a unit splits its fire
//! across multiple target groups, shooter-side once-records (hit, AP, range, lent rules; bonuses
//! and penalties) hold across every target group and spend once after the last group. Target-scoped
//! marks stay on their own target, and records below 199 stay byte-identical.
use super::*;
use crate::io::{Action, Seams, SplitShot};
use crate::mods::LiveMod;
use crate::rules::Registries;
use crate::state::{Profile, Profiles, Roster};
use crate::terrain::Terrain;
use crate::unit::UnitStatic;

const NEW: u32 = crate::acts::EPOCH_199_MARK_GRANTS;
const OLD: u32 = NEW - 1;

fn once_mod(
    name: &str,
    hit_mod: i64,
    ap_mod: i64,
    range_in: i64,
    grants_rule: &str,
    scope: &str,
    attackers: bool,
) -> LiveMod {
    LiveMod {
        hit_mod,
        casting_mod: 0,
        morale_mod: 0,
        ap_mod,
        def_mod: 0,
        defense_mod: 0,
        move_mod: 0,
        range_in,
        grants_rule: Rc::from(grants_rule),
        scope: Rc::from(scope),
        model: false, attackers,
        once: true,
        game: false,
        name: Rc::from(name),
    }
}

fn split_board(
    epoch: u32,
    (sys, fac): (&str, &str),
    a_rules: &[&str],
    hero: bool,
    w_range: f64,
    dist_in: f64,
    target_tough: i64,
) -> (Vec<UnitStatic>, State) {
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    reg.set_rules_epoch(epoch);
    let make = |id: &str, n: usize, tough: i64, rules: &[&str], weapons: serde_json::Value| -> Profile {
        serde_json::from_value(serde_json::json!({
            "unit_id": id, "name": id, "quality": 4, "defense": 4, "tough": tough,
            "wounds_max": vec![tough; n], "model_count": n,
            "weapons": weapons,
            "game_system": sys, "faction_folder": fac,
            "special_rules": rules, "caster_value": 0, "item_grants": [], "attached_hero_rules": [],
        }))
        .unwrap()
    };
    let a_weapons = serde_json::json!([
        {"name": "Gun1", "range": w_range, "attacks": 2, "count": 1, "ap": 0, "rules": []},
        {"name": "Gun2", "range": w_range, "attacks": 2, "count": 1, "ap": 0, "rules": []},
    ]);
    let ah_weapons = if hero {
        serde_json::json!([
            {"name": "HeroGun", "range": w_range, "attacks": 2, "count": 1, "ap": 0, "rules": []},
        ])
    } else {
        serde_json::json!([])
    };
    let target_rules: Vec<String> = if target_tough > 1 { vec![format!("Tough({target_tough})")] } else { vec![] };
    let target_refs: Vec<&str> = target_rules.iter().map(String::as_str).collect();
    let list = vec![
        make("a", 2, 1, a_rules, a_weapons),
        make("ah", 1, 3, if hero { &["Hero", "Tough(3)"] } else { &[] }, ah_weapons),
        make("b", 3, target_tough, &target_refs, serde_json::json!([])),
        make("c", 3, target_tough, &target_refs, serde_json::json!([])),
    ];
    let statics: Vec<UnitStatic> = list.iter().map(|p| UnitStatic::build_for(&mut reg, p, epoch)).collect();
    let mut st = four_unit_line();
    let keys: Vec<String> = ["a", "ah", "b", "c"].iter().map(|k| k.to_string()).collect();
    let index = keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect();
    st.roster = Rc::new(Roster { keys, index, profile: vec![0, 1, 2, 3] });
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    (st.round, st.rounds_total, st.player) = (2, 4, vec![1, 1, 2, 2]);
    st.attached = Rc::new(vec![if hero { vec![1] } else { vec![] }, vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, hero.then_some(0), None, None]);
    st.alive = vec![2, if hero { 1 } else { 0 }, 3, 3];
    st.wounds = vec![
        vec![1; 2],
        if hero { vec![3] } else { vec![] },
        vec![target_tough; 3],
        vec![target_tough; 3],
    ];
    let d = (dist_in + 1.0) * IN2M;
    st.positions = vec![
        vec![[0.0, 0.0, 0.0], [0.0, 0.0, 1.1 * IN2M]],
        if hero { vec![[0.0, 0.0, -1.1 * IN2M]] } else { vec![] },
        vec![[d, 0.0, 0.0], [d + 1.1 * IN2M, 0.0, 0.0], [d + 2.2 * IN2M, 0.0, 0.0]],
        vec![[-d, 0.0, 0.0], [-d - 1.1 * IN2M, 0.0, 0.0], [-d - 2.2 * IN2M, 0.0, 0.0]],
    ];
    st.radii = Rc::new(st.positions.iter().map(|p| vec![0.5 * IN2M; p.len()]).collect());
    (statics, st)
}

fn split_action(shots: Vec<SplitShot>) -> Action {
    Action {
        kind: HOLD,
        unit: "a".into(),
        dest: None,
        shoot: Some("b".into()),
        charge: None,
        patient: false,
        split: Some(shots),
        traced: None,
        teleport: None,
    }
}

fn two_gun_split() -> Action {
    split_action(vec![
        SplitShot { member: "a".into(), weapon: "Gun1".into(), target: "b".into() },
        SplitShot { member: "a".into(), weapon: "Gun2".into(), target: "c".into() },
    ])
}

fn run_action(epoch: u32, statics: &[UnitStatic], st: &State, action: &Action, tray: &mut Tray) -> (State, ShootResult) {
    let seams = Seams {
        rules_epoch: epoch,
        tray_exact: true,
        hero_attach: true,
        sighting: true,
        range_by_base_edge: true,
        ..Seams::default()
    };
    resolve_stochastic_tray_on_board(
        statics, st, action, &Terrain::default(), seams, &mut crate::rng::GodotRng::new(0), tray,
    )
    .unwrap()
}

fn hit_targets(shot: &ShootResult) -> Vec<i64> {
    shot.rolls.iter().filter(|r| r.kind == "attack").map(|r| r.target).collect()
}

fn save_targets(shot: &ShootResult) -> Vec<(&str, i64)> {
    shot.rolls.iter().filter(|r| r.kind == "defense").map(|r| (r.owner.as_str(), r.target)).collect()
}

#[test]
fn split_fire_keeps_shooter_hit_ap_range_and_lent_rules_for_group_two_at_199_not_198() {
    for (sys, fac) in [
        ("gf", "battle_brothers"),
        ("aof", "saurians"),
        ("gff", "battle_brothers"),
        ("aofs", "saurians"),
    ] {
        // 1a. Role::AttackerOwn (+1 to hit bonus): [3, 3] at 199, [3, 4] at 198; spent after volley.
        for (epoch, want) in [(OLD, [3, 4]), (NEW, [3, 3])] {
            let (statics, mut st) = split_board(epoch, (sys, fac), &[], false, 24.0, 10.0, 1);
            st.buffs[0].push(once_mod("Precision Shooter Buff", 1, 0, 0, "", "shooting", false));
            let mut tray = Tray::supplied(vec![vec![4, 4], vec![6, 6], vec![4, 4], vec![6, 6]]);
            let (st1, shot) = run_action(epoch, &statics, &st, &two_gun_split(), &mut tray);
            assert_eq!(hit_targets(&shot), want, "{sys} epoch {epoch}: +1 hit once");
            assert!(st1.buffs[0].is_empty(), "{sys} epoch {epoch}: +1 hit spent after volley");
        }

        // 1b. Role::AttackerOwn (-1 to hit penalty): [5, 5] at 199, [5, 4] at 198; spent after volley.
        for (epoch, want) in [(OLD, [5, 4]), (NEW, [5, 5])] {
            let (statics, mut st) = split_board(epoch, (sys, fac), &[], false, 24.0, 10.0, 1);
            st.buffs[0].push(once_mod("Precision Debuff", -1, 0, 0, "", "", false));
            let mut tray = Tray::supplied(vec![vec![5, 5], vec![6, 6], vec![5, 5], vec![6, 6]]);
            let (st1, shot) = run_action(epoch, &statics, &st, &two_gun_split(), &mut tray);
            assert_eq!(hit_targets(&shot), want, "{sys} epoch {epoch}: -1 hit penalty once");
            assert!(st1.buffs[0].is_empty(), "{sys} epoch {epoch}: -1 hit penalty spent after volley");
        }

        // 2a. Role::Ap (AP(+1) bonus): [5, 5] at 199, [5, 4] at 198; spent after volley.
        for (epoch, want) in [(OLD, [("b", 5), ("c", 4)]), (NEW, [("b", 5), ("c", 5)])] {
            let (statics, mut st) = split_board(epoch, (sys, fac), &[], false, 24.0, 10.0, 1);
            st.buffs[0].push(once_mod("Psy-Emowerment", 0, 1, 0, "", "", false));
            let mut tray = Tray::supplied(vec![vec![4, 4], vec![6, 6], vec![4, 4], vec![6, 6]]);
            let (st1, shot) = run_action(epoch, &statics, &st, &two_gun_split(), &mut tray);
            assert_eq!(save_targets(&shot), want, "{sys} epoch {epoch}: AP(+1) once");
            assert!(st1.buffs[0].is_empty(), "{sys} epoch {epoch}: AP(+1) spent after volley");
        }

        // 2b. Role::Ap (AP(-1) penalty on AP(1) weapons): [4, 4] at 199, [4, 5] at 198.
        for (epoch, want) in [(OLD, [("b", 4), ("c", 5)]), (NEW, [("b", 4), ("c", 4)])] {
            let (mut statics, mut st) = split_board(epoch, (sys, fac), &[], false, 24.0, 10.0, 1);
            for w in &mut statics[0].shoot { w.ap = 1; }
            st.buffs[0].push(once_mod("Piercing Debuff", 0, -1, 0, "", "", false));
            let mut tray = Tray::supplied(vec![vec![4, 4], vec![6, 6], vec![4, 4], vec![6, 6]]);
            let (st1, shot) = run_action(epoch, &statics, &st, &two_gun_split(), &mut tray);
            assert_eq!(save_targets(&shot), want, "{sys} epoch {epoch}: AP(-1) penalty once");
            assert!(st1.buffs[0].is_empty(), "{sys} epoch {epoch}: AP(-1) penalty spent after volley");
        }

        // 3. Role::Range (+6" shooting range): both targets at 15" reached at 199, only b at 198.
        for (epoch, want) in [(OLD, vec!["b"]), (NEW, vec!["b", "c"])] {
            let (statics, mut st) = split_board(epoch, (sys, fac), &[], false, 12.0, 15.0, 1);
            st.buffs[0].push(once_mod("Battle Rune", 0, 0, 6, "", "shooting", false));
            let mut tray = Tray::supplied(vec![vec![4, 4], vec![6, 6], vec![4, 4], vec![6, 6]]);
            let (st1, shot) = run_action(epoch, &statics, &st, &two_gun_split(), &mut tray);
            let fired: Vec<&str> = save_targets(&shot).into_iter().map(|(o, _)| o).collect();
            assert_eq!(fired, want, "{sys} epoch {epoch}: +6in range once");
            assert!(st1.buffs[0].is_empty(), "{sys} epoch {epoch}: +6in range spent after volley");
        }

        // 4. Role::Grant (lent shooting rules: Slayer vs Tough(3), Surge, AP(+1) when shooting).
        for (epoch, want) in [(OLD, [("b", 6), ("c", 4)]), (NEW, [("b", 6), ("c", 6)])] {
            let (statics, mut st) = split_board(epoch, (sys, fac), &[], false, 24.0, 10.0, 3);
            st.buffs[0].push(once_mod("Slayer Grant", 0, 0, 0, "Slayer", "", false));
            let mut tray = Tray::supplied(vec![vec![4, 4], vec![6, 6], vec![4, 4], vec![6, 6]]);
            let (st1, shot) = run_action(epoch, &statics, &st, &two_gun_split(), &mut tray);
            assert_eq!(save_targets(&shot), want, "{sys} epoch {epoch}: lent Slayer once");
            assert!(st1.buffs[0].is_empty(), "{sys} epoch {epoch}: lent Slayer spent after volley");
        }
        for (epoch, want) in [(OLD, [2, 1]), (NEW, [2, 2])] {
            let (statics, mut st) = split_board(epoch, (sys, fac), &[], false, 24.0, 10.0, 1);
            st.buffs[0].push(once_mod("Surge Grant", 0, 0, 0, "Surge", "", false));
            let mut tray = Tray::supplied(vec![vec![6, 1], vec![6, 6], vec![6, 1], vec![6, 6]]);
            let (st1, shot) = run_action(epoch, &statics, &st, &two_gun_split(), &mut tray);
            let counts: Vec<i64> = shot.rolls.iter().filter(|r| r.kind == "defense").map(|r| r.count).collect();
            assert_eq!(counts, want, "{sys} epoch {epoch}: lent Surge once");
            assert!(st1.buffs[0].is_empty(), "{sys} epoch {epoch}: lent Surge spent after volley");
        }
        for (epoch, want) in [(OLD, [("b", 5), ("c", 4)]), (NEW, [("b", 5), ("c", 5)])] {
            let (statics, mut st) = split_board(epoch, (sys, fac), &[], false, 24.0, 10.0, 1);
            st.buffs[0].push(once_mod("Piercing Shooting", 0, 0, 0, "AP(+1) when shooting", "shooting", false));
            let mut tray = Tray::supplied(vec![vec![4, 4], vec![6, 6], vec![4, 4], vec![6, 6]]);
            let (st1, shot) = run_action(epoch, &statics, &st, &two_gun_split(), &mut tray);
            assert_eq!(save_targets(&shot), want, "{sys} epoch {epoch}: lent AP(+1) when shooting once");
            assert!(st1.buffs[0].is_empty(), "{sys} epoch {epoch}: lent AP(+1) spent after volley");
        }
    }
}

#[test]
fn split_fire_keeps_target_marks_on_their_target_only_while_keeping_shooter_buffs() {
    // A shooter's hit bonus carries across the split. Only marked enemies pay the AP.
    // Skirmish can mark both groups if both are in range.
    for (sys, fac, mark, c_in, want_b_save, want_c_save) in [
        ("gf", "dao_union", "Piercing Shooting Mark", 10., 5, 4),
        ("aof", "kingdom_of_angels", "Slayer Mark", 10., 6, 4),
        ("gff", "worker_unions", "Slayer Mark", 20., 6, 4),
        ("aofs", "hidden_syndicates", "Slayer Mark", 20., 6, 4),
        ("gff", "worker_unions", "Slayer Mark", 10., 6, 6),
        ("aofs", "hidden_syndicates", "Slayer Mark", 10., 6, 6),
    ] {
        let (statics, mut st) = split_board(NEW, (sys, fac), &[mark], false, 24.0, 10.0, 3);
        for pos in &mut st.positions[3] {
            pos[0] -= (c_in - 10.) * IN2M;
        }
        st.buffs[0].push(once_mod("Precision Shooter Buff", 1, 0, 0, "", "shooting", false));
        let mut tray = Tray::supplied(vec![vec![4, 4], vec![6, 6], vec![4, 4], vec![6, 6]]);
        let (st1, shot) = run_action(NEW, &statics, &st, &two_gun_split(), &mut tray);
        assert_eq!(hit_targets(&shot), [3, 3], "{sys}/{mark}: shooter +1 hit covers both groups");
        assert_eq!(save_targets(&shot), [("b", want_b_save), ("c", want_c_save)],
            "{sys}/{mark}: second enemy at {c_in} inches");
        assert!(st1.buffs.iter().all(Vec::is_empty), "{sys}/{mark}: Marks and shooter buff spent after volley");
    }

    // Target-side hex (attackers: true) and Precision Tag marker on b stay on b only.
    let (statics, mut st) = split_board(NEW, ("gf", "battle_brothers"), &[], false, 24.0, 10.0, 1);
    st.buffs[2].push(once_mod("Target Hex", 1, 0, 0, "", "shooting", true));
    st.tag_markers[2] = 1;
    let mut tray = Tray::supplied(vec![vec![4, 4], vec![6, 6], vec![4, 4], vec![6, 6]]);
    let (st1, shot) = run_action(NEW, &statics, &st, &two_gun_split(), &mut tray);
    assert_eq!(hit_targets(&shot), [2, 4], "target hex + tag on b stay on b only");
    assert!(st1.buffs[2].is_empty() && st1.tag_markers[2] == 0, "b's target mark/tag spent");
}

#[test]
fn single_group_volley_and_second_activation_spend_once_records_unchanged() {
    let single = Action {
        kind: HOLD,
        unit: "a".into(),
        dest: None,
        shoot: Some("b".into()),
        charge: None,
        patient: false,
        split: None,
        traced: None,
        teleport: None,
    };
    let (statics, mut st) = split_board(NEW, ("gf", "battle_brothers"), &[], false, 24.0, 10.0, 1);
    st.buffs[0].push(once_mod("Precision Shooter Buff", 1, 0, 0, "", "shooting", false));
    st.buffs[0].push(once_mod("Psy-Emowerment", 0, 1, 0, "", "", false));

    // Activation 1 (single group): gets both +1 hit (3+) and AP(+1) (5+) and spends both.
    let mut tray1 = Tray::supplied(vec![vec![4, 4], vec![6, 6], vec![4, 4], vec![6, 6]]);
    let (st1, shot1) = run_action(NEW, &statics, &st, &single, &mut tray1);
    assert_eq!(hit_targets(&shot1), [3, 3]);
    assert_eq!(save_targets(&shot1), [("b", 5), ("b", 5)]);
    assert!(st1.buffs[0].is_empty(), "single-group volley spends all shooter once records");

    // Second activation (e.g. Second Wind): neither record survives into the second activation.
    let mut tray2 = Tray::supplied(vec![vec![4, 4], vec![6, 6], vec![4, 4], vec![6, 6]]);
    let (_, shot2) = run_action(NEW, &statics, &st1, &single, &mut tray2);
    assert_eq!(hit_targets(&shot2), [4, 4], "second activation gets no spent +1 hit");
    assert_eq!(save_targets(&shot2), [("b", 4), ("b", 4)], "second activation gets no spent AP(+1)");
}

#[test]
fn split_fire_with_joined_hero_keeps_unit_buff_across_host_and_hero_groups_at_199() {
    // Host shoots b (group 0), joined Hero shoots c (group 1).
    let hero_split = split_action(vec![
        SplitShot { member: "a".into(), weapon: "Gun1".into(), target: "b".into() },
        SplitShot { member: "ah".into(), weapon: "HeroGun".into(), target: "c".into() },
    ]);
    // Buff on host: at 199 BOTH host (group 0) and joined Hero (group 1) get +1 hit and AP(+1), spent once after volley.
    for (epoch, want_hits, want_saves) in [
        (OLD, [3, 4], [("b", 5), ("c", 4)]),
        (NEW, [3, 3], [("b", 5), ("c", 5)]),
    ] {
        let (statics, mut st) = split_board(epoch, ("gf", "battle_brothers"), &[], true, 24.0, 10.0, 1);
        st.buffs[0].push(once_mod("Precision Shooter Buff", 1, 0, 0, "", "shooting", false));
        st.buffs[0].push(once_mod("Psy-Emowerment", 0, 1, 0, "", "", false));
        let mut tray = Tray::supplied(vec![vec![4, 4], vec![6, 6], vec![4, 4], vec![6, 6]]);
        let (st1, shot) = run_action(epoch, &statics, &st, &hero_split, &mut tray);
        assert_eq!(hit_targets(&shot), want_hits, "epoch {epoch}: host+hero split hits");
        assert_eq!(save_targets(&shot), want_saves, "epoch {epoch}: host+hero split saves");
        assert!(st1.buffs[0].is_empty(), "epoch {epoch}: host buffs spent after split volley");
    }

    // Buff on the joined Hero itself: spent after the split volley when the Hero fired.
    let (statics, mut st) = split_board(NEW, ("gf", "battle_brothers"), &[], true, 24.0, 10.0, 1);
    st.buffs[1].push(once_mod("Precision Shooter Buff", 1, 0, 0, "", "shooting", false));
    let mut tray = Tray::supplied(vec![vec![4, 4], vec![6, 6], vec![4, 4], vec![6, 6]]);
    let (st1, shot) = run_action(NEW, &statics, &st, &hero_split, &mut tray);
    assert_eq!(hit_targets(&shot), [4, 3], "hero's own buff applies to hero's group");
    assert!(st1.buffs[1].is_empty(), "joined Hero's once buff spent after Hero fired");

    // Hero with his own once-record, no gun in range, single target: the record MUST stay.
    let (mut statics, mut st) = split_board(NEW, ("gf", "battle_brothers"), &[], true, 24.0, 10.0, 1);
    statics[1].shoot[0].range = 6; // HeroGun (6") is out of range of target b (10" away); host Gun1/Gun2 (24") fire.
    st.buffs[1].push(once_mod("Precision Shooter Buff", 1, 0, 0, "", "shooting", false));
    let single = Action {
        kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None,
        patient: false, split: None, traced: None, teleport: None,
    };
    let mut tray = Tray::supplied(vec![vec![4, 4], vec![6, 6], vec![4, 4], vec![6, 6]]);
    let (st_kept, shot_kept) = run_action(NEW, &statics, &st, &single, &mut tray);
    assert_eq!(hit_targets(&shot_kept), [4, 4], "only host fired at 4+");
    assert_eq!(st_kept.buffs[1].len(), 1, "Hero with no gun in range keeps his own once-record");
}

#[test]
fn computer_volley_estimate_prices_both_split_targets_with_shooter_once_buffs() {
    // The estimate (`volley_ev`) prices both target b and target c with the shooter's live once-buffs intact,
    // matching the split-fire execution at epoch 199.
    let (statics, st_plain) = split_board(NEW, ("gf", "battle_brothers"), &[], false, 24.0, 10.0, 1);
    let mut st_buff = st_plain.clone();
    st_buff.buffs[0].push(once_mod("Precision Shooter Buff", 1, 0, 0, "", "shooting", false));
    st_buff.buffs[0].push(once_mod("Psy-Emowerment", 0, 1, 0, "", "", false));

    let mut sc = Scratch::default();
    let mut cache_plain = ReplyCtxCache::new(true);
    let mut cache_buff = ReplyCtxCache::new(true);
    let ev_b_plain = volley_ev(&statics, &st_plain, 0, 2, 10.0, &mut sc, NEW, None, &mut cache_plain).0;
    let ev_c_plain = volley_ev(&statics, &st_plain, 0, 3, 10.0, &mut sc, NEW, None, &mut cache_plain).0;
    let ev_b_buff = volley_ev(&statics, &st_buff, 0, 2, 10.0, &mut sc, NEW, None, &mut cache_buff).0;
    let ev_c_buff = volley_ev(&statics, &st_buff, 0, 3, 10.0, &mut sc, NEW, None, &mut cache_buff).0;
    assert!((ev_b_plain - ev_c_plain).abs() < 1e-9, "symmetric plain targets");
    assert!((ev_b_buff - ev_c_buff).abs() < 1e-9, "estimate prices both split targets with the same once-buffs");
    assert!((ev_c_buff - 4.0 / 3.0).abs() < 1e-9, "buffed second target EV ({ev_c_buff}) reflects +1 hit over plain ({ev_c_plain})");

    // And the tray execution applies both buffs to BOTH target groups.
    let mut tray = Tray::supplied(vec![vec![4, 4], vec![6, 6], vec![4, 4], vec![6, 6]]);
    let (_, shot) = run_action(NEW, &statics, &st_buff, &two_gun_split(), &mut tray);
    assert_eq!(hit_targets(&shot), [3, 3]);
    assert_eq!(save_targets(&shot), [("b", 5), ("c", 5)]);
}
