use super::*;

fn carrier(sys: &str, faction: &str, rule: &str) -> (State, Vec<UnitStatic>) {
    let (mut st, mut stats) = buff_line();
    let mut list = st.profiles.list.clone();
    let b = &mut list[2];
    b.game_system = sys.into();
    b.faction_folder = faction.into();
    b.name = "Guard".into();
    b.model_count = 3;
    b.wounds_max = vec![1; 3];
    b.special_rules = vec![rule.into()];
    stats[2] = UnitStatic::build_for(&mut crate::rules::Registries::new(&repo_root()), b, 199);
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    st.in_cover[2] = true;
    st.round = 2;
    st.act_moved_round[2] = 0;
    st.kits = (0..4).map(|_| Rc::default()).collect();
    st.kit_names = (0..4).map(|_| Rc::default()).collect();
    st.kits[2] = Rc::new((0..3).map(|i| crate::state::Kit {
        weapons: vec![i], equipment: 0, wounds_max: 1,
    }).collect());
    st.kit_names[2] = Rc::new(vec!["Gun".into(), "Sword".into(), "Sword".into()]);
    (st, stats)
}

fn seams() -> Seams { Seams { rules_epoch: 199, hero_attach: true, ..Default::default() } }

fn check_wound(sys: &str, faction: &str, rule: &str, moved: bool, expected: i64, spell_target: i64) {
    let (mut st, stats) = carrier(sys, faction, rule);
    if moved { st.act_moved_round[2] = st.round; }
    for source in ["terrain", "gun", "spell"] {
        let target = if source == "spell" { spell_target } else { expected };
        let face = target.max(1) as u8;
        let mut s = st.clone();
        let mut tray = Tray::supplied(vec![vec![face]]);
        let mut shot = ShootResult::default();
        let left = match source {
            "spell" => {
                let spell = Spell { name: "Bolt".into(), effect_hits: 1, weapon_rules: vec!["Hazardous".into()], ..Default::default() };
                tray = Tray::supplied(vec![vec![1], vec![6], vec![face]]);
                tray_spell_damage(&stats, &mut s, 2, 2, 2, 0, 0, &spell, None, Cover::Recorded(None), seams(), &mut tray, &mut shot);
                st.alive[2] - s.alive[2]
            }
            "terrain" => dangerous_regeneration(&stats, &mut s, 2, 1, Cover::Recorded(None), seams(), &mut tray, &mut shot).0,
            _ => hazardous_self_wounds(&stats, &mut s, 2, "Gun", 1, 1, Cover::Recorded(None), seams(), &mut tray, &mut shot, &mut None),
        };
        let expected_rolls = if source == "spell" { 2 } else { 0 };
        assert_eq!(shot.rolls.len(), expected_rolls + usize::from(target > 0), "{sys} {source} {rule}");
        assert_eq!(left, i64::from(target == 0), "{sys} {source} {rule}");
        if target > 0 {
            let roll = shot.rolls.last().unwrap();
            assert_eq!((roll.target, roll.faces.as_slice()), (target, &[face][..]), "{source} {rule}");
            assert!(tray.all_lines().iter().any(|l| l.text.to_lowercase().contains(&rule.to_lowercase())), "{source} {rule}");
        }
    }
}

#[test]
fn only_a_hazardous_spell_gets_the_spell_ignore_target() {
    check_wound("gf", "alien_hives", "Spell Resistance", true, 6, 2);
}

#[test]
fn unmoved_carriers_protect_against_all_three_sources() {
    for (sys, faction, rule) in UNMOVED {
        check_wound(sys, faction, rule, false, 6, 2);
    }
}

const UNMOVED: [(&str, &str, &str); 3] = [
    ("gf", "knight_brothers", "Knightborn"),
    ("gff", "knight_brothers", "Warding"),
    ("aofs", "kingdom_of_angels", "Angelic Blessing"),
];

#[test]
fn moving_during_this_activation_closes_the_unmoved_rules() {
    for (sys, faction, rule) in UNMOVED {
        check_wound(sys, faction, rule, true, 0, 2);
    }
}

#[test]
fn ordinary_ignore_rules_keep_their_own_target() {
    for (sys, faction, rule, target) in [
        ("gf", "alien_hives", "Regeneration", 5),
        ("gff", "robot_legions", "Self-Repair", 6),
        ("aof", "wood_elves", "Grounded Protection", 5),
        ("aofs", "daemons_of_plague", "Plaguebound", 6),
        ("aof", "duchies_of_vinci", "Protected", 6),
        ("aof", "vampiric_undead", "Cursed Undead", 6),
    ] {
        check_wound(sys, faction, rule, false, target, target);
    }
}

fn fire(st: &mut State, stats: &[UnitStatic], epoch: u32, ones: i64, x: i64, faces: Vec<u8>) -> (i64, ShootResult, Tray) {
    let mut shot = ShootResult::default();
    let mut tray = Tray::supplied(vec![faces]);
    let tally = hazardous_self_wounds(stats, st, 2, "Gun", ones, x, Cover::Recorded(None),
        Seams { rules_epoch: epoch, ..seams() }, &mut tray, &mut shot, &mut None);
    (tally, shot, tray)
}

#[test]
fn a_second_one_without_a_living_bearer_never_hits_a_swordsman() {
    let (mut st, stats) = carrier("gf", "alien_hives", "Regeneration");
    let (tally, shot, tray) = fire(&mut st, &stats, 199, 2, 1, vec![1]);
    assert_eq!(st.alive[2], 2);
    assert_eq!(tally, 1);
    assert_eq!(shot.rolls.len(), 1);
    assert!(tray.all_lines().iter().any(|l| l.text.contains("no living bearer")));
}

#[test]
fn roll_before_capping_at_the_bearer_and_count_only_unignored_wounds_in_melee() {
    let (mut st, stats) = carrier("gf", "alien_hives", "Regeneration");
    let (tally, shot, _) = fire(&mut st, &stats, 199, 1, 3, vec![5, 1, 2]);
    assert_eq!(tally, 2);
    assert_eq!(shot.rolls[0].faces, [5, 1, 2]);
    assert_eq!(st.alive[2], 2);
}

#[test]
fn no_kits_falls_back_to_the_unit_after_ignoring() {
    let (mut st, stats) = carrier("gf", "alien_hives", "Regeneration");
    st.kits[2] = Rc::default();
    let (tally, _, _) = fire(&mut st, &stats, 199, 1, 3, vec![5, 1, 2]);
    assert_eq!((tally, st.alive[2]), (2, 1));
}

#[test]
fn a_minority_cannot_ignore_its_own_wounds() {
    for (sys, faction, rule) in [
        ("gf", "alien_hives", "Spell Resistance"),
        ("aof", "wood_elves", "Grounded Protection"),
    ] {
        let (mut st, stats) = carrier(sys, faction, rule);
        Rc::make_mut(&mut st.attached)[2] = vec![3];
        Rc::make_mut(&mut st.attached_to)[3] = Some(2);
        st.alive[3] = 1;
        st.alive[2] = 1;
        st.wounds[2].truncate(1);
        st.positions[2].truncate(1);
        Rc::make_mut(&mut st.kits[2]).truncate(1);
        let (tally, shot, _) = fire(&mut st, &stats, 199, 1, 1, vec![6]);
        assert_eq!((tally, st.alive[2]), (1, 0), "{rule}");
        assert!(shot.rolls.is_empty());
    }
}

#[test]
fn old_games_keep_the_original_rolls_and_fallback() {
    let (mut st, stats) = carrier("gf", "alien_hives", "Spell Resistance");
    let mut tray = Tray::supplied(vec![vec![6]]);
    let mut shot = ShootResult::default();
    assert_eq!(dangerous_regeneration(&stats, &mut st, 2, 1, Cover::Recorded(None), Seams { rules_epoch: 198, ..seams() }, &mut tray, &mut shot).0, 1);
    assert!(shot.rolls.is_empty());
    let (tally, shot, _) = fire(&mut st, &stats, 198, 2, 1, vec![6]);
    assert_eq!((tally, st.alive[2]), (2, 1));
    assert!(shot.rolls.is_empty());
}
