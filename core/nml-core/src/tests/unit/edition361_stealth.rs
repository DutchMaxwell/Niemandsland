//! `PENDING_EPOCH_EDITION_361` (army books 3.6.1): the Stealth aliases (Screened, Changebound, Machine-Fog, Empyrean Spirit)
//! give -1 to be hit while the unit has not activated and moved this round, at any range, on a shot or a charge - no longer
//! "from over 9"/6"". Read through the REAL gf / aof catalogues (`next` rows with `unmoved`). RED: the rows removed -> the 110
//! stamp reads false; `fold_stealth_alias_unmoved` a no-op -> the near-shot leg keeps no -1.
use super::*;
use crate::acts::{EPOCH_109_SKIRMISH_SHOT_MODS, PENDING_EPOCH_EDITION_361};
use crate::combat::melee_hit_modifier;
use crate::dice::{resolve_shooting_with_tray, Tray};

const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
    "defense":4,"tough":1,"wounds_max":[1,1,1,1,1],"model_count":5,"caster_value":0,
    "base_radius":0.016,"game_system":"SYS","faction_folder":"FAC",
    "special_rules":["RULE"],"item_grants":[],
    "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]}]}}}"#;

fn carrier(system: &str, faction: &str, rule: &str, epoch: u32) -> UnitStatic {
    let tpl = HEADER.replace("SYS", system).replace("FAC", faction).replace("RULE", rule);
    let header = read_act_header(&tpl).expect("HEADER parses");
    UnitStatic::build_for(&mut Registries::new(&repo_root()), header.profiles.get("carrier").expect("carrier"), epoch)
}

const CARRIERS: [(&str, &str, &str); 4] = [
    ("gf", "change_disciples", "Screened"), ("gf", "machine_cults", "Machine-Fog"),
    ("aof", "daemons_of_change", "Changebound"), ("aof", "ghostly_undead", "Empyrean Spirit"),
];

#[test]
fn from_361_the_aliases_stamp_the_unmoved_gate_and_not_below() {
    for (sys, fac, rule) in CARRIERS {
        let new = carrier(sys, fac, rule, PENDING_EPOCH_EDITION_361).ctx;
        assert!(new.stealth_alias_unmoved && new.stealth_alias_penalty == 1, "{sys}/{fac} {rule} at 110");
        assert!(!carrier(sys, fac, rule, EPOCH_109_SKIRMISH_SHOT_MODS).ctx.stealth_alias_unmoved, "{sys}/{fac} {rule} at 109");
    }
}

/// The shooter's to-hit target against the folded defender at `dist_in`.
fn to_hit(def: &Ctx, dist_in: f64) -> i64 {
    let att = Ctx { quality: 4, ..Default::default() };
    let rifle = [ShootProfile { name: "Rifle".into(), range: 24, attacks: 10, count: 1, ..Default::default() }];
    let r = resolve_shooting_with_tray(&rifle, &[0], &[10], &att, def, dist_in, &mut Tray::seeded(3));
    r.rolls.iter().find(|x| x.kind == "attack").map(|x| x.target).unwrap_or(-1)
}

#[test]
fn from_361_screened_holds_while_unmoved_at_any_range_on_a_shot_and_a_charge() {
    let st = carrier("gf", "change_disciples", "Screened", PENDING_EPOCH_EDITION_361).ctx;
    let at = |moved_round: i64| {
        let mut c = Ctx { moved_round, act_moved_round: moved_round, round: 2, ..st };
        c.fold_stealth_alias_unmoved();
        c
    };
    let (unmoved, moved) = (at(1), at(2));
    assert_eq!((to_hit(&unmoved, 3.0), to_hit(&unmoved, 12.0)), (5, 5), "unmoved: -1 near and far");
    assert_eq!((to_hit(&moved, 3.0), to_hit(&moved, 12.0)), (4, 4), "moved this round: no -1");
    let charge = |c: &Ctx| melee_hit_modifier(false, false, c.stealth_alias_penalty, c.stealth_alias_over_in, c.stealth_alias_applies_charged, 2.0);
    assert_eq!((charge(&unmoved), charge(&moved)), (-1, 0), "a 2\" charge: -1 only while unmoved");
}

#[test]
fn below_361_screened_keeps_the_over_9_gap() {
    let mut old = carrier("gf", "change_disciples", "Screened", EPOCH_109_SKIRMISH_SHOT_MODS).ctx;
    (old.moved_round, old.round) = (2, 2);
    old.fold_stealth_alias_unmoved();
    assert_eq!((to_hit(&old, 3.0), to_hit(&old, 12.0)), (4, 5), "109: the 9\" gap decides, moved or not");
}
