use super::*;

/// #2613 — Protection Feat is once per game. A Protection Feat unit (real aof/saurians entry: Regeneration
/// primitive, 5+, `uses_per_game` 1) takes two volleys in one game; from `EPOCH_75_TABLE_FIXES` the second one
/// draws no Feat dice, at 74 both roll. The asserts read the roll record, never the faces.
pub(super) fn pf_unit(epoch: u32) -> (UnitStatic, crate::state::Profile) {
    let profile = crate::state::Profile {
        cost: 0,
        unit_id: "pf".into(), name: "Warriors".into(), quality: 3, defense: 3, tough: 1,
        wounds_max: vec![1], model_count: 1, weapons: vec![],
        special_rules: vec!["Protection Feat".into()], caster_value: 0, base_radius: 0.0,
        command_picks: Vec::new(),
        aura_picks: Default::default(),
        base_shape: String::new(), base_w_mm: 0.0, base_d_mm: 0.0,
        game_system: "aof".into(), faction_folder: "saurians".into(),
        item_grants: vec![], attached_hero_rules: vec![], move_bands: Default::default(),
    };
    let mut reg = Registries::new(&repo_root());
    (UnitStatic::build_for(&mut reg, &profile, epoch), profile)
}

pub(super) fn pf_state(profile: crate::state::Profile) -> crate::state::State {
    let plain = r#"{"round":0,"rounds_total":1,"units":{"pf":{"player":1,"alive":1,"activated":false,"shaken":false,"fatigued":false,"in_cover":false,"aircraft":false,"dormant":false,"dormant_models":0,"dormant_wounds":[],"casts":0,"morale_bonus":0,"ambush_arrived_round":-1,"earliest_arrival_round":-1,"wound_frac":1.0,"positions":[[0.0,0.0,0.0]],"wounds":[1],"radii":[0.0254],"mods":{},"mods_base":{},"attached":[],"attached_to":""}}}"#;
    let mut index = std::collections::HashMap::new();
    index.insert("pf".to_string(), 0);
    let mut pc = crate::state::ProfileCache::new(std::rc::Rc::new(crate::state::Profiles {
        list: vec![profile], index,
    }));
    let mut rc = None;
    crate::io::state_from_json(plain, &mut pc, &mut rc).unwrap()
}

/// One 24-die volley at the unit; the exchange then spends the latch like the volley seams do.
fn volley(us: &UnitStatic, st: &mut crate::state::State, epoch: u32) -> crate::dice::ShootResult {
    let att = Ctx { quality: 2, models: 1, ..Default::default() };
    let def = crate::sim::ctx_live(
        crate::sim::ctx_of(us, st, 0), std::slice::from_ref(us), st, 0, false, epoch,
    );
    let mut tray = crate::dice::Tray::seeded(27);
    let shooter = UnitStatic::build_for(
        &mut Registries::new(&repo_root()),
        &crate::state::Profile {
            cost: 0, unit_id: "sh".into(), name: "Shooter".into(), quality: 2, defense: 4, tough: 1,
            wounds_max: vec![1], model_count: 1, caster_value: 0, base_radius: 0.0,
            base_shape: String::new(), base_w_mm: 0.0, base_d_mm: 0.0,
            game_system: "gf".into(), faction_folder: "knight_brothers".into(),
            special_rules: vec![], item_grants: vec![], attached_hero_rules: vec![], move_bands: Default::default(),
            command_picks: Vec::new(),
            aura_picks: Default::default(),
            weapons: vec![crate::state::Weapon { name: "Rifle".into(), range: 24.0, attacks: 24, count: 1, ap: 0, rules: vec![] }],
        },
        epoch,
    );
    let out = crate::dice::resolve_shooting_with_tray(&shooter.shoot, &[0], &[24], &att, &def, 12.0, &mut tray);
    crate::sim::spend_protection_feat(std::slice::from_ref(us), st, 0, out.caused > 0, epoch);
    out
}

fn feat_rolls(out: &crate::dice::ShootResult) -> usize {
    out.rolls.iter().filter(|r| r.target == 5).count()
}

#[test]
fn the_second_volley_rolls_no_feat_dice_from_epoch_75() {
    let e = crate::acts::EPOCH_75_TABLE_FIXES;
    let (us, profile) = pf_unit(e);
    let mut st = pf_state(profile);
    let first = volley(&us, &mut st, e);
    assert!(first.caused > 0, "fixture seed no longer wounds");
    assert_eq!(feat_rolls(&first), 1, "the first volley rolls the Feat: {:?}", first.rolls);
    let second = volley(&us, &mut st, e);
    assert_eq!(feat_rolls(&second), 0, "the Feat is spent, no second roll: {:?}", second.rolls);
    assert_eq!(second.wounds, second.caused, "every wound lands once the Feat is spent");
}

#[test]
fn at_epoch_74_the_feat_rolls_both_times() {
    let e = crate::acts::EPOCH_75_TABLE_FIXES - 1;
    let (us, profile) = pf_unit(e);
    let mut st = pf_state(profile);
    assert_eq!(feat_rolls(&volley(&us, &mut st, e)), 1);
    assert_eq!(feat_rolls(&volley(&us, &mut st, e)), 1, "epoch 74 replays the unlimited roll");
}

/// One volley of a Deadly(3) launcher (resolved first), a 24-die rifle and a 12-die pistol at the unit, the per-model Deadly landing on.
fn three_weapon_volley(us: &UnitStatic, st: &crate::state::State, epoch: u32) -> crate::dice::ShootResult {
    let def = crate::sim::ctx_live(crate::sim::ctx_of(us, st, 0), std::slice::from_ref(us), st, 0, false, epoch);
    let weapon = |name: &str, attacks: i64, rules: Vec<String>| crate::state::Weapon { name: name.into(), range: 24.0, attacks, count: 1, ap: 0, rules };
    let shooter = UnitStatic::build_for(
        &mut Registries::new(&repo_root()),
        &crate::state::Profile {
            cost: 0, unit_id: "sh".into(), name: "Shooter".into(), quality: 2, defense: 4, tough: 1,
            wounds_max: vec![1], model_count: 1, caster_value: 0, base_radius: 0.0,
            base_shape: String::new(), base_w_mm: 0.0, base_d_mm: 0.0,
            game_system: "gf".into(), faction_folder: "knight_brothers".into(),
            special_rules: vec![], item_grants: vec![], attached_hero_rules: vec![], move_bands: Default::default(),
            command_picks: Vec::new(),
            aura_picks: Default::default(),
            weapons: vec![weapon("Launcher", 12, vec!["Deadly(3)".into()]), weapon("Rifle", 24, vec![]), weapon("Pistol", 12, vec![])],
        },
        epoch,
    );
    let att = Ctx { quality: 2, models: 1, rules_epoch: epoch, ..Default::default() };
    let strikers = [crate::dice::Shooter { profiles: &shooter.shoot, keep: &[0, 1, 2], attacks: &[12, 24, 12], att: &att, owner: "Shooter" }];
    let mut tray = crate::dice::Tray::seeded(27);
    crate::dice::resolve_volley_leg(&strikers, &def, "Warriors", 12.0, 12.0, false, false, false, false, true, false, &|_| false, &|_, _| None, &mut tray)
}

/// COV-D1, lead ruling 22.11. (3.6 army books: "Once per game, when this unit takes wounds ... roll one die per wound, and on a 5+ it is
/// ignored"; GF 3.6 Shooting: all weapons fire simultaneously): the Feat covers the wounds of the WHOLE volley - every Deadly wound's
/// group and the other weapons' pool each roll their Feat dice - at 95 and 96 alike. The table's first-group-only roll is ruled wrong.
#[test]
fn one_volley_rolls_the_feat_for_every_wound_group_at_95_and_96() {
    for e in [crate::acts::CURRENT_RULES_EPOCH, crate::acts::CURRENT_RULES_EPOCH + 1] {
        let (us, profile) = pf_unit(e);
        let out = three_weapon_volley(&us, &pf_state(profile), e);
        let deadly = out.deadly_groups.len();
        assert!(deadly >= 3, "{e}: fixture: the launcher lands at least 3 Deadly wounds: {:?}", out.rolls);
        assert!(out.caused > out.deadly_tally, "{e}: fixture: the rifle and pistol wound too");
        assert_eq!(feat_rolls(&out), deadly + 1, "{e}: one Feat roll per Deadly wound plus the pool: {:?}", out.rolls);
    }
}

/// 29a: once the real aof/saurians Protection Feat is spent, the save moment's context names it as spent (`regen_feat_spent`), so the
/// ignore step can say "already used it this game"; while the latch is open it names nothing. RED before 29a: the field did not exist.
#[test]
fn a_spent_feat_is_named_on_the_next_save_moment() {
    let e = crate::acts::EPOCH_75_TABLE_FIXES;
    let (us, profile) = pf_unit(e);
    let mut st = pf_state(profile);
    let live = |st: &crate::state::State| crate::sim::ctx_live(crate::sim::ctx_of(&us, st, 0), std::slice::from_ref(&us), st, 0, false, e);
    assert_eq!(live(&st).regen_feat_spent, "", "open latch: nothing spent yet");
    assert!(volley(&us, &mut st, e).caused > 0, "fixture seed no longer wounds");
    assert_eq!(live(&st).regen_feat_spent, "Protection Feat");
}

#[test]
fn the_next_attack_estimate_gives_no_save_for_a_spent_feat() {
    let epoch = crate::acts::CURRENT_RULES_EPOCH;
    let (us, profile) = pf_unit(epoch);
    let mut st = pf_state(profile);
    assert!(volley(&us, &mut st, epoch).caused > 0);
    let def = crate::sim::ctx_live(crate::sim::ctx_of(&us, &st, 0), std::slice::from_ref(&us), &st, 0, false, epoch);
    let att = Ctx { quality: 4, models: 1, rules_epoch: epoch, ..Default::default() };
    let rifle = [ShootProfile { range: 24, ..Default::default() }];
    let wounds = crate::combat::shoot_ev(&rifle, &[0], &[8], &att, &def, 12.0);
    assert!((wounds - 4.0 / 3.0).abs() < 1e-9, "eight shots at Defense 3+ after the Feat: {wounds}");
}

fn paired_wounds(epoch: u32, sys: &str, robot: bool, active: bool, boost: bool) -> Ctx {
    let (_, mut p) = pf_unit(epoch);
    let (book, name, rules) = if robot {
        ("robot_legions", "Oath-U7X1", ["Self-Repair", "Protection Feat"])
    } else {
        ("volcanic_dwarves", "Berserker Guards", ["Regeneration", "Grounded Protection Aura"])
    };
    p.name = name.into();
    p.faction_folder = book.into();
    p.game_system = sys.into();
    p.special_rules = rules.map(String::from).to_vec();
    let us = UnitStatic::build_for(&mut Registries::new(&repo_root()), &p, epoch);
    let mut st = pf_state(p);
    let statics = std::slice::from_ref(&us);
    if robot && !active { crate::sim::spend_protection_feat(statics, &mut st, 0, true, epoch); }
    st.in_cover[0] = !robot && active;
    if boost {
        st.buffs[0].push(crate::mods::LiveMod {
            grants_rule: "Enhanced Self-Repair".into(), name: "Enhanced Self-Repair".into(), scope: "".into(),
            model: false, attackers: false, once: true, game: false, hit_mod: 0, casting_mod: 0, morale_mod: 0,
            ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0, range_in: 0,
        });
    }
    crate::sim::ctx_live(crate::sim::ctx_of(&us, &st, 0), statics, &st, 0, false, epoch)
}

fn check_pair(sys: &str, robot: bool) {
    for e in [198, 199] {
        for active in [false, true] {
            let def = paired_wounds(e, sys, robot, active, false);
            let mut tray = crate::dice::Tray::supplied(vec![vec![1], vec![6]]);
            let mut rolls = vec![];
            let wounds = crate::dice::ignore_batch(1, 0, 0, &def, "Unit", &mut tray, &mut rolls);
            let both = e == 199 && active;
            let single = if robot && !active { 6 } else { 5 };
            let targets = if both { vec![5, if robot { 6 } else { 5 }] } else { vec![single] };
            assert_eq!(rolls.iter().map(|r| r.target).collect::<Vec<_>>(), targets,
                "{sys} {e} {active} {:?} {:?} {:?}", def.regen_groups, def.regen_names, tray.all_lines());
            assert_eq!(wounds, i64::from(!both));
            if e == 199 && robot && !active {
                assert!(!def.bypass_skips_ignore());
                let p = ShootProfile { bypass_regen: true, ..Default::default() };
                let plain = Ctx { regeneration: false, ..def };
                let expected = crate::combat::hit_ev(&p, false, &plain) * (5.0 / 6.0);
                assert!((crate::combat::hit_ev(&p, false, &def) - expected).abs() < 1e-9);
            }
            if both {
                let mut partial = crate::dice::Tray::supplied(vec![vec![6, 1], vec![6]]);
                rolls.clear();
                assert_eq!(crate::dice::ignore_batch(2, 0, 0, &def, "Unit", &mut partial, &mut rolls), 0);
                assert_eq!(rolls[0].faces, [6, 1]);
                assert_eq!(rolls[1].faces, [6]);
                for bypass in [false, true] {
                    let keep = if robot { 5.0 / 9.0 } else if bypass { 2.0 / 3.0 } else { 4.0 / 9.0 };
                    let p = ShootProfile { bypass_regen: bypass, ..Default::default() };
                    let plain = Ctx { regeneration: false, ..def };
                    let expected = crate::combat::hit_ev(&p, false, &plain) * keep;
                    assert!((crate::combat::hit_ev(&p, false, &def) - expected).abs() < 1e-9);
                    let f = crate::spell::Facets { ignores_regen: bypass, ..Default::default() };
                    let expected = crate::spell::spell_damage_ev(1, &plain, &f) * keep;
                    assert!((crate::spell::spell_damage_ev(1, &def, &f) - expected).abs() < 1e-9);
                }
                let names = if robot { ["Protection Feat", "self-repair"] } else { ["regeneration", "Grounded Protection"] };
                for n in names {
                    assert!(tray.all_lines().iter().any(|l| l.text.contains(&format!("rolls 1 {n} die"))));
                }
            }
        }
    }
}

#[test]
fn distinct_rolls_protection_feat_and_self_repair() {
    for sys in ["gf", "gff"] {
        check_pair(sys, true);
        let boosted = paired_wounds(199, sys, true, true, true);
        let mut tray = crate::dice::Tray::supplied(vec![vec![1], vec![5]]);
        let mut rolls = vec![];
        assert_eq!(crate::dice::ignore_batch(1, 0, 0, &boosted, "Unit", &mut tray, &mut rolls), 0);
        assert_eq!(rolls.iter().map(|r| r.target).collect::<Vec<_>>(), [5, 5]);
    }
}

#[test]
fn distinct_rolls_grounded_protection_and_regeneration() {
    for sys in ["aof", "aofs"] { check_pair(sys, false); }
}
