//! `EPOCH_109_SKIRMISH_SHOT_MODS` (the skirmish catalogue, first rows): Precision Charge and the unit-borne Imprecise read through the
//! REAL catalogues (`ctx_for` / `UnitStatic::build_for` on assets/solo) in the skirmish books as in their mass-battle
//! siblings from 109, and not below it. RED: the rows removed from the skirmish maps -> the 109 leg reads false / 0; the
//! `since_epoch` gate removed from `RulesMap::lookup` -> the 108 leg reads true / -1.
use super::*;
use crate::acts::{EPOCH_108_BLAST_EVEN, EPOCH_109_SKIRMISH_SHOT_MODS, EPOCH_110_EDITION_361};

fn prof(system: &str, faction: &str, rules: &[&str], weapons: &str) -> Profile {
    let mut p: Profile = serde_json::from_str(&format!(r#"{{"unit_id":"u","name":"U","weapons":{weapons}}}"#)).unwrap();
    (p.game_system, p.faction_folder, p.model_count) = (system.into(), faction.into(), 5);
    p.special_rules = rules.iter().map(|r| r.to_string()).collect();
    p
}

fn reg() -> Registries { Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR"))) }

const RIFLE: &str = r#"[{"name":"Rifle","range":24,"attacks":1,"count":1,"rules":[]}]"#;
const BLADE: &str = r#"[{"name":"Blade","range":0,"attacks":1,"count":1,"rules":[]}]"#;

/// (Precision Charge read, the Imprecise unit's rifle to-hit bonus) for a system's carrier faction at `epoch`.
fn reads(system: &str, charger: &str, imprecise: &str, epoch: u32) -> (bool, i64) {
    let pc = ctx_for(&mut reg(), &prof(system, charger, &["Precision Charge"], BLADE), epoch).precision_charge_base;
    let st = UnitStatic::build_for(&mut reg(), &prof(system, imprecise, &["Imprecise"], RIFLE), epoch);
    (pc, st.shoot[0].hit_bonus)
}

const CARRIERS: [(&str, &str, &str); 4] =
    [("gf", "orc_marauders", "robot_legions"), ("gff", "orc_marauders", "robot_legions"),
     ("aof", "dwarves", "shadow_stalkers"), ("aofs", "dwarves", "shadow_stalkers")];

#[test]
fn from_109_the_skirmish_books_read_precision_charge_and_imprecise_as_their_siblings() {
    for (sys, charger, imprecise) in CARRIERS {
        assert_eq!(reads(sys, charger, imprecise, EPOCH_109_SKIRMISH_SHOT_MODS), (true, -1), "{sys} at 109");
    }
}

#[test]
fn below_109_the_skirmish_books_stay_as_recorded() {
    for (sys, charger, imprecise) in CARRIERS {
        let want = if sys.ends_with('s') || sys == "gff" { (false, 0) } else { (true, -1) };
        assert_eq!(reads(sys, charger, imprecise, EPOCH_108_BLAST_EVEN), want, "{sys} at 108");
    }
}

/// Every Imprecise faction the 109 rows name reads -1 from 109 (gff: the four Firefight books that carry it).
#[test]
fn every_skirmish_imprecise_faction_reads_its_minus_one() {
    for f in ["alien_hives", "eternal_dynasty", "goblin_reclaimers", "robot_legions"] {
        assert_eq!(reads("gff", "orc_marauders", f, EPOCH_109_SKIRMISH_SHOT_MODS).1, -1, "gff {f}");
    }
}

/// A catalogue row's `since_epoch` is always a named epoch gate: 109, the 3.6.1 `next` rows (EPOCH_110_EDITION_361) or the
/// skirmish catalogue batch (111), Human Empire Good Fighter (EPOCH_167_HUMAN_EMPIRE_GOOD_FIGHTER), or the Firefight /
/// AoF: Skirmish 3.6.1 editions (EPOCH_174_SPINOFF_361),
/// or the spin-off rows (EPOCH_176_SPINOFF_ROWS) and Reliable when Shooting (EPOCH_177_RELIABLE_WHEN_SHOOTING), or a
/// lookup-only row that reads from the generic-aura gate (EPOCH_138_GENERIC_AURA: AoF Human Empire Versatile Warrior Aura).
/// Or the 3.6.1 buff-grant rows (EPOCH_196_V361_BUFF_GRANTS: Bane in Melee / Stealth / Regeneration Buff `next`).
/// Or the skirmish auras that pick their units (EPOCH_189_SKIRMISH_AURA_RECIPIENTS: the picking `next` editions).
/// Or the phase-scoped skirmish buff / mark / Mind Control rows (EPOCH_198_GRANT_SCOPE).
/// Or the 199-batch rows: Enhanced Angelic Blessing's 3.6.1 next edition (EPOCH_199_MARK_GRANTS).
/// Or the Regiments front-arc Brace and Parry rows (PENDING_EPOCH_AOFR_BRACE_FRONT / PENDING_EPOCH_AOFR_PARRY_FRONT).
/// Or the Regiments Defense row read as Armor (PENDING_EPOCH_AOFR_DEFENSE_ALIAS).
/// Or the Regiments Infiltrate rows that arrive in the edge band (PENDING_EPOCH_AOFR_INFILTRATE_EDGE).
#[test]
fn every_since_epoch_in_the_catalogues_is_a_named_gate() {
    let root = format!("{}/../../assets/solo", env!("CARGO_MANIFEST_DIR"));
    for s in ["gf", "gff", "aof", "aofs", "aofr"] {
        let text = std::fs::read_to_string(format!("{root}/rules_mechanics_{s}.json")).unwrap();
        for (i, _) in text.match_indices("\"since_epoch\"") {
            let tail = &text[i + 14..];
            let n: u32 = tail.trim_start_matches([':', ' ']).split(|c: char| !c.is_ascii_digit()).next().unwrap().parse().unwrap();
            assert!([EPOCH_109_SKIRMISH_SHOT_MODS, EPOCH_110_EDITION_361, crate::acts::EPOCH_111_SKIRMISH_CATALOGUE, crate::acts::EPOCH_112_SKIRMISH_TEXTS, crate::acts::EPOCH_114_SKIRMISH_AURA_GRANTS, crate::acts::EPOCH_138_GENERIC_AURA, crate::acts::EPOCH_167_HUMAN_EMPIRE_GOOD_FIGHTER, crate::acts::EPOCH_174_SPINOFF_361, crate::acts::EPOCH_176_SPINOFF_ROWS, crate::acts::EPOCH_177_RELIABLE_WHEN_SHOOTING, crate::acts::PENDING_EPOCH_AOFR_BRACE_FRONT, crate::acts::PENDING_EPOCH_AOFR_PARRY_FRONT, crate::acts::PENDING_EPOCH_AOFR_EDITION_361, crate::acts::EPOCH_196_V361_BUFF_GRANTS, crate::acts::EPOCH_189_SKIRMISH_AURA_RECIPIENTS, crate::acts::EPOCH_198_GRANT_SCOPE, crate::acts::EPOCH_197_AURA_PICKS_BEFORE_DEPLOYMENT, crate::acts::PENDING_EPOCH_AOFR_DEFENSE_ALIAS, crate::acts::PENDING_EPOCH_AOFR_INFILTRATE_EDGE, crate::acts::EPOCH_199_MARK_GRANTS].contains(&n), "{s}: since_epoch {n} is no named gate");
        }
    }
}

/// A skirmish "<X> Aura" reaches picked units only from the skirmish catalogue epoch, only in the skirmish books, and only
/// when its catalogue row says it picks (`aura_expand` + `max_picks` above 1; a temp catalogue keeps the test independent of
/// the committed rows). An aura row without those keys never picks.
/// RED: `Book::auras_pick_from` set for gf -> the gf leg reads the aura; the epoch gate dropped -> the 110 leg reads it.
#[test]
fn a_skirmish_aura_reaches_picked_units_only_from_its_epoch() {
    use crate::acts::EPOCH_111_SKIRMISH_CATALOGUE as E;
    let dir = std::env::temp_dir().join(format!("nml_aura_picks_{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(dir.join("assets/solo")).unwrap();
    let row = r#"{"primitive":"Aura Channel","rated":false,"book_version":"3.6.1","params":{"grants":"Relentless","aura_expand":true,"max_picks":3,"lost_if_bearer_killed":true}}"#;
    let plain = r#"{"primitive":"Aura Channel","rated":false,"book_version":"3.6.1","params":{"grants":"Stealth"}}"#;
    for s in ["gf", "gff"] {
        std::fs::write(dir.join(format!("assets/solo/rules_mechanics_{s}.json")),
            format!(r#"{{"common":{{"Relentless Aura":{row},"Stealth Aura":{plain},"Fearless":{{"primitive":"Fearless","rated":false}}}},"factions":{{}}}}"#)).unwrap();
    }
    let root = dir.to_string_lossy().into_owned();
    let mut p = prof("gff", "", &["Relentless Aura", "Stealth Aura", "Fearless", "Hero"], BLADE);
    let picks = |p: &Profile, e: u32| crate::rules::picked_auras(&mut Registries::new(&root), p, e);
    assert_eq!(picks(&p, E), vec!["Relentless Aura".to_string()], "gff from the skirmish catalogue epoch");
    assert!(picks(&p, E - 1).is_empty(), "gff below it: the bearer's unit only, as recorded");
    p.game_system = "gf".into();
    assert!(picks(&p, E).is_empty(), "the mass-battle book: an aura never picks");
}


/// Battle-Hardened (gff / aofs Mercenaries, 3.6.1 text = Valiant's): from the skirmish catalogue epoch it counts in the
/// Valiant family (so the 3.6.1 not-moved gate takes its +1 after a move); below it, it is not in the family (its plain
/// Banner bonus, as recorded). RED: the name left out of the family -> the 111 leg reads 0.
#[test]
fn battle_hardened_joins_the_valiant_family_from_the_skirmish_catalogue_epoch() {
    use crate::acts::EPOCH_111_SKIRMISH_CATALOGUE as E;
    for sys in ["gff", "aofs"] {
        let p = prof(sys, "mercenaries", &["Battle-Hardened"], BLADE);
        assert_eq!(ctx_for(&mut reg(), &p, E).valiant_bonus, 1, "{sys} at {E}");
        assert_eq!(ctx_for(&mut reg(), &p, E - 1).valiant_bonus, 0, "{sys} below {E}");
    }
}

/// The committed skirmish aura rows pick from the skirmish catalogue epoch: aofs Beastmen "Piercing Charge Aura" (a batch row,
/// the aof sibling's entry plus aura_expand / max_picks 3 / lost_if_bearer_killed) is named at 111, not at 110.
/// RED: the row removed from rules_mechanics_aofs.json, or its overlay dropped -> nothing picks at 111.
#[test]
fn a_committed_skirmish_aura_row_picks_from_its_epoch() {
    use crate::acts::EPOCH_111_SKIRMISH_CATALOGUE as E;
    let p = prof("aofs", "beastmen", &["Piercing Charge Aura", "Hero"], BLADE);
    assert_eq!(crate::rules::picked_auras(&mut reg(), &p, E), vec!["Piercing Charge Aura".to_string()], "aofs at {E}");
    assert!(crate::rules::picked_auras(&mut reg(), &p, E - 1).is_empty(), "aofs below {E}");
}

/// Battle-Hardened's "if most models in this unit have this rule" (3.6.1 skirmish text): a Battle-Hardened hero joined to a
/// three-model squad without it is a minority - from the skirmish texts epoch it lends no +1; the squad that carries it
/// itself keeps it. RED: the majority gate dropped -> the 112 minority leg reads 1.
#[test]
fn battle_hardened_needs_most_models_from_the_skirmish_texts_epoch() {
    use crate::acts::EPOCH_112_SKIRMISH_TEXTS as E;
    let mut minority = prof("gff", "mercenaries", &[], BLADE);
    minority.model_count = 3;
    minority.attached_hero_rules = vec![vec!["Battle-Hardened".into(), "Hero".into()]];
    let read = |p: &Profile, e: u32| { let c = ctx_for(&mut reg(), p, e); (c.valiant_bonus, c.morale_bonus) };
    assert_eq!(read(&minority, E - 1), (1, 1), "below {E}: as recorded, the hero's rule counts");
    assert_eq!(read(&minority, E), (0, 0), "from {E}: one of four models is no majority");
    let mut majority = prof("gff", "mercenaries", &["Battle-Hardened"], BLADE);
    majority.model_count = 3;
    assert_eq!(read(&majority, E).0, 1, "the squad itself carries it: the majority holds");
}

/// The skirmish army books (3.6.1) put Disintegrate / Melee Slayer / Obliterate's threshold at Tough(9) where the
/// mass-battle books say Tough(3) (`EPOCH_112_SKIRMISH_TEXTS`, the rows' `threshold` 9). Disintegrate's conditional AP
/// in the built unit reads 9 in Firefight and 3 in Grimdark Future; Obliterate's row, whose sibling carries a later
/// edition (`next`), answers 9 at the lookup too. RED: the overlay dropped -> 3; the overlay kept out of `next` -> Obliterate 3.
#[test]
fn a_skirmish_tough_threshold_reads_the_skirmish_book() {
    use crate::acts::EPOCH_112_SKIRMISH_TEXTS as E;
    const DIS: &str = r#"[{"name":"Rifle","range":24,"attacks":1,"count":1,"rules":["Disintegrate"]}]"#;
    let thresholds = |system: &str, epoch: u32| -> Vec<i64> {
        let st = UnitStatic::build_for(&mut reg(), &prof(system, "jackals", &[], DIS), epoch);
        st.shoot.iter().flat_map(|s| s.cond_ap.iter().map(|c| c.threshold)).collect()
    };
    assert!(thresholds("gff", E).contains(&9), "Firefight at {E}: {:?}", thresholds("gff", E));
    assert!(thresholds("gf", E).contains(&3) && !thresholds("gf", E).contains(&9), "Grimdark Future: {:?}", thresholds("gf", E));
    assert!(!thresholds("gff", E - 1).contains(&9), "below {E}: the skirmish row is not in play");
    let mut r = reg();
    r.set_rules_epoch(E);
    let obliterate = r.rules_for("gff").lookup("wormhole_daemons_of_lust", "Obliterate").map(|e| e.param_i("threshold", 0));
    assert_eq!(obliterate, Some(9), "Obliterate (a row with a later edition) at {E}");
}
