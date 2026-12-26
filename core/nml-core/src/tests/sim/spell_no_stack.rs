use super::*;
use crate::acts::EPOCH_95_PARITY_BATCH as GATE;
use crate::activation::CastInput;
use crate::rules::Spell;

    /// `EPOCH_95_PARITY_BATCH` (lead ruling 20.11., GF 3.6 "Rules priority & stacking effects"): the same spell does not stack. Three casts of an
    /// Indirect mark on one target leave ONE record from the pending epoch (the later casts refresh it), three below it (the old stacking replays). RED before
    /// the fix: the first assert (three records). Controls: a different target gets its own record, a different spell stacks beside it, an effect-less
    /// spell still names its landing.
    #[test]
    fn a_second_identical_spell_record_refreshes_the_first_from_the_pending_epoch() {
        let mark = |name: &str| Spell { name: name.into(), effect_kind: "debuff".into(), threshold: 1, target_count: 1, beneficiary: "attackers".into(),
            grants_rule: "Indirect".into(), ..Default::default() };
        let cast = |spell: &Spell| CastInput { spell: spell.name.clone(), once: true, base: 2, threshold: 1, ..Default::default() };
        let run = |epoch: u32| -> State {
            let (mut st, _) = buff_line();
            let (tri, other) = (mark("Triangulation Bots"), mark("Other Mark"));
            for _ in 0..3 {
                tray_spell_effect(&mut st, &[2], &cast(&tri), &tri, epoch);
            }
            tray_spell_effect(&mut st, &[3], &cast(&tri), &tri, epoch);
            tray_spell_effect(&mut st, &[2], &cast(&other), &other, epoch);
            st
        };
        let at = run(GATE);
        assert_eq!(at.buffs[2].len(), 2, "three casts of one spell = one record, the other spell stacks beside it: {:?}", at.buffs[2]);
        assert_eq!(at.buffs[3].len(), 1, "a different target gets its own record");
        assert_eq!(at.cast_buffs.iter().filter(|(t, _, _)| *t == 2).count(), 2, "the delta names the two records that were placed, not the refreshed casts");
        let below = run(GATE - 1);
        assert_eq!(below.buffs[2].len(), 4, "below the pending epoch the old stacking replays byte-exact");
    }

    /// A lent rule that only waits for its offered move (`State::step_offered`) is as good as used: the same spell cast again stands
    /// beside it, once, and the delta names it.
    #[test]
    fn the_same_spell_stands_beside_a_record_whose_move_is_offered() {
        let spell = Spell { name: "Cyborg Assault".into(), effect_kind: "buff".into(), threshold: 1, target_count: 1,
            grants_rule: "Hit & Run Shooter".into(), ..Default::default() };
        let cast = CastInput { spell: spell.name.clone(), once: true, base: 1, threshold: 1, ..Default::default() };
        let (mut st, _) = buff_line();
        tray_spell_effect(&mut st, &[2], &cast, &spell, crate::acts::EPOCH_199_MARK_GRANTS);
        st.step_offered.push((2, st.buffs[2][0].clone(), false));
        for _ in 0..2 {
            tray_spell_effect(&mut st, &[2], &cast, &spell, crate::acts::EPOCH_199_MARK_GRANTS);
        }
        assert_eq!((st.buffs[2].len(), st.cast_buffs.len()), (2, 2), "the offered one and one new one: {:?}", st.buffs[2]);
    }

    /// The table's cast (`tray_spell_effect`, the live path): from `EPOCH_170_MARKED_TARGET_SPELLS` a landed Coordinated Aggression /
    /// Ancestral Guidance leaves on each picked enemy unit the same attackers-side once-record the sim's cast leaves, and the delta names it; one
    /// below, the utility spell lands as before (announced, nothing on the board).
    #[test]
    fn the_tables_cast_of_a_marked_target_spell_lands_the_mark_from_the_pending_epoch() {
        let e = crate::acts::EPOCH_170_MARKED_TARGET_SPELLS;
        let live = crate::acts::CURRENT_RULES_EPOCH;
        for (name, grant) in [("Coordinated Aggression", crate::spell::MARK_AP_SHOOTING),
                ("Ancestral Guidance", crate::spell::MARK_INDIRECT_WEAPONS)] {
            let spell = Spell { name: name.into(), effect_kind: "utility".into(), threshold: 2, target_count: 2, ..Default::default() };
            let cast = CastInput { spell: spell.name.clone(), once: true, base: 2, threshold: 2, ..Default::default() };
            let (mut st, _) = buff_line();
            tray_spell_effect(&mut st, &[2, 3], &cast, &spell, live);
            for t in [2, 3] {
                assert!(st.buffs[t].iter().any(|r| r.attackers && r.once && &*r.grants_rule == grant && &*r.scope == "shooting"), "{name}: {:?}", st.buffs[t]);
            }
            assert_eq!(st.cast_buffs.len(), 2, "{name}: the delta names both marks");
            let (mut st, _) = buff_line();
            tray_spell_effect(&mut st, &[2, 3], &cast, &spell, e - 1);
            assert!(st.buffs[2].is_empty() && st.buffs[3].is_empty(), "{name} below {e}: nothing on the board");
        }
    }

    /// The table's record of a marked-target spell (`NmlCore.marked_target_grant` + the table's `spell_record` + the capture's
    /// `PlainBuff`) is the record the core's tray cast places, so the next volley the core resolves from the table reads the mark.
    #[test]
    fn the_tables_record_of_a_marked_target_spell_is_the_cores_record() {
        let e = crate::acts::EPOCH_170_MARKED_TARGET_SPELLS;
        let live = crate::acts::CURRENT_RULES_EPOCH;
        assert_eq!(crate::spell::marked_target_grant("Coordinated Aggression", e - 1), "");
        assert_eq!(crate::spell::marked_target_grant("Psy-Empowerment", live), "");
        for name in ["Coordinated Aggression", "Ancestral Guidance"] {
            let grant = crate::spell::marked_target_grant(name, live);
            let table = crate::io::PlainBuff { offered: false, model: false, spell: name.into(), hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0,
                defense_mod: 0, range_in: 0, grants_rule: grant.into(), scope: "shooting".into(), beneficiary: "attackers".into(),
                duration: "once".into() }.to_live_mod(live);
            let spell = Spell { name: name.into(), effect_kind: "utility".into(), threshold: 2, target_count: 1, ..Default::default() };
            let cast = CastInput { spell: spell.name.clone(), once: true, base: 2, threshold: 2, ..Default::default() };
            let (mut st, _) = buff_line();
            tray_spell_effect(&mut st, &[2], &cast, &spell, live);
            assert_eq!(st.buffs[2], vec![table], "{name}");
        }
    }

    /// The AoF Regiments map carries Ancestral Guidance as a debuff granting "Indirect when Shooting", a name no mark reader
    /// matches. From `EPOCH_170_MARKED_TARGET_SPELLS` the tray cast places the marked-target record instead (as the table's record does);
    /// below it, the old inert record replays.
    #[test]
    fn the_regiments_ancestral_guidance_entry_lands_the_same_mark_from_the_pending_epoch() {
        let e = crate::acts::EPOCH_170_MARKED_TARGET_SPELLS;
        let live = crate::acts::CURRENT_RULES_EPOCH;
        let spell = Spell { name: "Ancestral Guidance".into(), effect_kind: "debuff".into(), threshold: 3, target_count: 3,
            beneficiary: "attackers".into(), grants_rule: "Indirect when Shooting".into(), ..Default::default() };
        let cast = CastInput { spell: spell.name.clone(), once: true, base: 3, threshold: 3, ..Default::default() };
        let grant_at = |epoch: u32| {
            let (mut st, _) = buff_line();
            tray_spell_effect(&mut st, &[2], &cast, &spell, epoch);
            st.buffs[2].iter().map(|r| r.grants_rule.to_string()).collect::<Vec<_>>()
        };
        assert_eq!(grant_at(live), vec![crate::spell::MARK_INDIRECT_WEAPONS.to_string()]);
        assert_eq!(grant_at(e - 1), vec!["Indirect when Shooting".to_string()]);
    }
