use super::*;

use crate::rules::{Registries, Spell, SpellModifier};
use crate::spell::cast_success_chance;

    // ---- D-MAGIC step 3 (BRIEF_castingmod) — the spell-side
    //      `effect.modifier.casting_mod` family finally lands: 18 catalogue
    //      rows (gf/aof/aofr/aofs/gff, kind "debuff", e.g. "Sky Blaze")
    //      priced at EV 0 were STILL PICKED (best_spell_target accepts
    //      ev 0 > -1) but the stamp wrote nothing a cast roll could read.
    //      From EPOCH_62_CASTING_MOD the debuff lands in the target's
    //      `Mods.casting` snapshot slot and `casting_net_of` folds the
    //      ROUNDED reading into the cast target — the unit-rule ledger's
    //      EPOCH_6 twin, round-at-read per the table (ai_spell.gd:105-130).
    //      -------

    /// The debuff entry the catalogue's 18 rows carry, scaled down to the
    /// printed -1 shape for a hand-checkable number.
    fn casting_debuff(mod_s: f64) -> Spell {
        Spell {
            needs_los: false,
            name: "Hex".into(),
            status: "modeled".into(),
            threshold: 1,
            range_in: 18.0,
            target_count: 1,
            effect_kind: "debuff".into(),
            effect_hits: 0,
            weapon_rules: vec![],
            beneficiary: "target".into(),
            modifier: SpellModifier { present: true, casting_mod: mod_s, ..Default::default() },
            grants_rule: String::new(),
            ..Default::default()
        }
    }

    fn epoch(e: u32) -> Seams {
        Seams { rules_epoch: e, ..Seams::default() }
    }

    /// THE NUMBER: a landed `casting_mod: -1` debuff shifts the enemy
    /// caster's target 4+ -> 5+ (1/2 -> 1/3, the printed drop of 1/6,
    /// ai_spell.gd:105-130) and the snapshot slot carries the scaled write.
    #[test]
    fn a_landed_casting_debuff_lowers_the_targets_cast_net() {
        let statics: Vec<_> = (0..4).map(|_| UnitStatic::default()).collect();
        let mut st = four_unit_line();

        apply_cast_effect(&statics, &mut st, 2, &casting_debuff(-1.0), 1.0, epoch(crate::acts::CURRENT_RULES_EPOCH), None);
        assert_eq!(st.mods[2].casting, -1.0, "the scaled debuff lands in the snapshot slot");

        let seams = epoch(crate::acts::CURRENT_RULES_EPOCH);
        assert_eq!(casting_net_of(&statics, &st, 2, seams), -1, "the snapshot folds into the enemy's cast net");
        assert_eq!(
            (cast_success_chance(0, 0), cast_success_chance(-1, 0)),
            (0.5, 1.0 / 3.0),
            "target 4+ -> 5+: the printed 1/6 drop"
        );
    }

    /// Below the gate NOTHING is written and the net reads flat zero — the
    /// recorded corpus (io.rs exports `mods` into every record) replays
    /// byte-exact.
    #[test]
    fn below_epoch_62_the_snapshot_stays_zero() {
        let statics: Vec<_> = (0..4).map(|_| UnitStatic::default()).collect();
        let mut st = four_unit_line();
        let old = epoch(crate::acts::EPOCH_61_PRECISION_MARKERS);

        apply_cast_effect(&statics, &mut st, 2, &casting_debuff(-1.0), 1.0, old, None);
        assert_eq!(st.mods[2].casting, 0.0, "the gated write never touches the slot");
        assert_eq!(casting_net_of(&statics, &st, 2, old), 0, "below the gate the net is the flat zero");
    }

    /// The half-landed cast rounds AWAY from the caster — the table's
    /// round-at-read: scale 0.5 on a -1 debuff stamps -0.5 in the slot and
    /// folds as -1 (5+), the same shape a D3-weight face of a 1/3 cast
    /// produces in `cast_phase`.
    #[test]
    fn the_snapshot_rounds_at_read_like_the_table() {
        let statics: Vec<_> = (0..4).map(|_| UnitStatic::default()).collect();
        let mut st = four_unit_line();

        apply_cast_effect(&statics, &mut st, 2, &casting_debuff(-1.0), 0.5, epoch(crate::acts::CURRENT_RULES_EPOCH), None);
        assert_eq!(st.mods[2].casting, -0.5, "the scaled expectation rides the slot as a float");
        assert_eq!(
            casting_net_of(&statics, &st, 2, epoch(crate::acts::CURRENT_RULES_EPOCH)),
            -1,
            "round-at-read: -0.5 folds as -1, target 5+"
        );
    }

    /// The catalogue side: the four 3.6.1 maps carry no casting_mod row, while the
    /// untouched aofr 3.5 export still lists change_disciples' "Shifting Form" at -3.
    /// It parses its `casting_mod: -3` — until now `modifier_of` dropped the field on the floor.
    #[test]
    fn shifting_form_parses_its_casting_mod() {
        let root = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
        let mut reg = Registries::new(&root);
        let spells = reg.spells_for("aofr", "change_disciples");
        let hex = spells
            .iter()
            .find(|s| s.name == "Shifting Form")
            .expect("Shifting Form is in the aofr change_disciples book");
        assert!(hex.modifier.present, "the debuff's modifier dict is non-empty");
        assert_eq!(hex.modifier.casting_mod, -3.0, "the printed -3 finally parses");
        assert_eq!(hex.beneficiary, "target", "the stamp belongs to the bearer of the debuff");
    }

    /// PENDING_EPOCH_AOFR_SPELLS (217): on a single warm Registries instance, aofr
    /// change_disciples' Shifting Form switches to the 3.6.1 utility spell at 217 and
    /// switches back to the 3.5.3 -3 casting_mod debuff below 217 (no warm-cache leak).
    #[test]
    fn shifting_form_switches_to_361_at_aofr_spells_epoch_without_cache_leak() {
        let ep = crate::acts::PENDING_EPOCH_AOFR_SPELLS;
        let root = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
        let mut reg = Registries::new(&root);

        reg.set_rules_epoch(ep);
        let new_hex = reg.spells_for("aofr", "change_disciples")
            .iter().find(|s| s.name == "Shifting Form").expect("Shifting Form at 217").clone();
        assert_eq!(new_hex.effect_kind, "utility", "3.6.1 Shifting Form is a utility spell");
        assert!(!new_hex.modifier.present, "3.6.1 Shifting Form carries no casting_mod");
        assert!(new_hex.needs_los, "3.6.1 Shifting Form requires line of sight");

        // Warm-cache check: lowering the epoch on the SAME registry must not leak 3.6.1.
        reg.set_rules_epoch(ep - 1);
        let old_hex = reg.spells_for("aofr", "change_disciples")
            .iter().find(|s| s.name == "Shifting Form").expect("Shifting Form at 216").clone();
        assert_eq!(old_hex.effect_kind, "debuff", "below 217 keeps 3.5.3 debuff");
        assert!(old_hex.modifier.present && old_hex.modifier.casting_mod == -3.0);

        let mut p = four_unit_line().profiles.list[0].clone();
        p.game_system = "aofr".into();
        p.faction_folder = "change_disciples".into();
        p.special_rules = vec!["Caster(2)".into()];
        let us_new = UnitStatic::build_for(&mut reg, &p, ep);
        let us_old = UnitStatic::build_for(&mut reg, &p, ep - 1);
        assert_eq!(us_new.spells.iter().find(|s| s.name == "Shifting Form").unwrap().effect_kind, "utility");
        assert_eq!(us_old.spells.iter().find(|s| s.name == "Shifting Form").unwrap().effect_kind, "debuff");
    }
