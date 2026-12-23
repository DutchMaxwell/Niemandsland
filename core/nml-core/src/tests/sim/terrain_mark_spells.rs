//! Cursed Stride / Summoned Vipers (Dangerous Terrain) and Aura of Pestilence / Desert Storm (Difficult Terrain), GF, GF:
//! Firefight, AoF, AoF: Skirmish v3.6.1: one enemy unit in sight within 18" counts as being in that terrain once (next time the
//! effect would apply). From `EPOCH_184_TRAY_TERRAIN_MARK` the table's cast leaves that once-mark, the move that applies it
//! spends it (named), and no attack on either side spends it; below the gate the cast lands nothing and the attack spend stays.
use super::*;
use crate::acts::EPOCH_184_TRAY_TERRAIN_MARK as E;
use crate::activation::CastInput;
use crate::dice::ShootResult;
use crate::rules::Spell;

fn utility(name: &str) -> Spell {
    Spell { name: name.into(), status: "castable".into(), threshold: 1, range_in: 18.0, needs_los: true, target_count: 1,
        effect_kind: "utility".into(), ..Default::default() }
}

/// `four_unit_line` without joins: "Target" (unit 2, key "b") stands at 12" and advances 6".
fn line() -> (State, Vec<UnitStatic>) {
    let mut st = four_unit_line();
    st.attached = Rc::new(vec![vec![], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None, None, None]);
    st.wounds = vec![vec![1], vec![1], vec![1], vec![1]];
    let r = &*st.roster;
    let index = r.keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect();
    st.roster = Rc::new(crate::state::Roster { keys: r.keys.clone(), index, profile: vec![0, 1, 2, 3] });
    st.bands[2] = Bands { advance: 6.0, rush: 12.0, charge: Some(12.0) };
    let unit = |name: &str| UnitStatic { name: name.into(), ..UnitStatic::default() };
    (st, vec![unit("Mystic"), unit("Mystic Guard"), unit("Target"), unit("Target Guard")])
}

fn mark(st: &mut State, name: &str, e: u32) {
    tray_spell_effect(st, &[2], &CastInput::default(), &utility(name), e);
}

fn act(st: &State, statics: &[UnitStatic], kind: i64, dest: Option<[f64; 3]>) -> (State, Vec<String>) {
    let action = Action { kind, unit: "b".into(), dest, shoot: None, charge: None, patient: false, split: None, traced: None, teleport: None };
    let (mut tray, mut shot) = (Tray::supplied(vec![]), ShootResult::default());
    let seams = Seams { rules_epoch: E, hero_attach: true, ..Seams::default() };
    let next = resolve_with(statics, st, &action, Cover::Recorded(None), seams, None, None, None, Some((&mut tray, &mut shot))).expect("resolves");
    (next, tray.all_lines().into_iter().map(|l| l.text).collect())
}

fn names(st: &State, u: usize) -> Vec<String> {
    st.buffs[u].iter().map(|r| r.name.to_string()).collect()
}

#[test]
fn the_terrain_spells_mark_once_and_the_move_that_applies_it_spends_it() {
    for (name, rule) in [("Cursed Stride", "Dangerous Terrain"), ("Summoned Vipers", "Dangerous Terrain"),
        ("Aura of Pestilence", "Difficult Terrain"), ("Desert Storm", "Difficult Terrain")] {
        let (mut st, _) = line();
        mark(&mut st, name, E);
        mark(&mut st, name, E);
        assert_eq!(st.buffs[2].len(), 1, "{name}: one once-mark, a recast refreshes it");
        let r = &st.buffs[2][0];
        assert!(&*r.grants_rule == rule && r.once && !r.attackers, "{name}: {r:?}");
        assert!(mods::granted_terrain_debuff(&st, 2, rule, E), "{name}: the move path reads it");
        let json = format!(r#"{{"spell":"{name}","grants_rule":"{rule}","duration":"once"}}"#);
        let captured: crate::io::PlainBuff = serde_json::from_str(&json).unwrap();
        assert_eq!(&captured.to_live_mod(E), r, "{name}: the table's record captures to the core's");
        let (mut below, _) = line();
        mark(&mut below, name, E - 1);
        assert!(below.buffs[2].is_empty(), "{name}: below {E} nothing lands");
    }
    let (mut st, statics) = line();
    mark(&mut st, "Cursed Stride", E);
    mark(&mut st, "Aura of Pestilence", E);
    let (held, lines) = act(&st, &statics, HOLD, None);
    assert_eq!(names(&held, 2), ["Aura of Pestilence"], "a Hold runs the Dangerous test (it activates in it), it does not move");
    let said = |lines: &[String], l: &str| lines.iter().filter(|x| *x == l).count();
    assert_eq!(said(&lines, "Cursed Stride: Target counted as being in Dangerous Terrain (once, spent)"), 1, "{lines:?}");
    let (moved, lines) = act(&held, &statics, ADVANCE, Some([15.0 * IN2M, 0.0, 0.0]));
    assert!(moved.buffs[2].is_empty(), "the move spends the Difficult mark: {:?}", moved.buffs[2]);
    assert_eq!(said(&lines, "Aura of Pestilence: Target counted as being in Difficult Terrain (once, spent)"), 1, "{lines:?}");
    let (mut st, _) = line();
    mark(&mut st, "Cursed Stride", E);
    spend_exchange_wounded(&mut st, 2, 0, false, false, false, E);
    spend_exchange_wounded(&mut st, 0, 2, true, false, false, E);
    assert_eq!(st.buffs[2].len(), 1, "neither its own attack nor an attack on it spends the mark");
    spend_exchange_wounded(&mut st, 2, 0, false, false, false, E - 1);
    assert!(st.buffs[2].is_empty(), "below {E} the old attack spend stays");
}

/// The player's test before a cast (`step_dangerous` counting its own dice) spends the Dangerous once-mark and names it for the
/// table; a test the table orders with its own dice leaves the mark. RED: no spend, the next activation is tested again.
#[test]
fn the_test_the_activation_owes_spends_the_dangerous_mark() {
    use crate::dangerous::{step_dangerous, DangerousArgs, DangerousStep};
    let (mut st, statics) = line();
    mark(&mut st, "Cursed Stride", E);
    mark(&mut st, "Aura of Pestilence", E);
    let seams = Seams { rules_epoch: E, tray_exact: true, ..Seams::default() };
    let n = st.wounds[2].iter().sum::<i64>() as usize;
    for (dice, left, named) in [(0, vec!["Aura of Pestilence"], vec![(2, 0)]), (n as i64, vec!["Cursed Stride", "Aura of Pestilence"], vec![])] {
        let args = DangerousArgs { dice, ..Default::default() };
        let DangerousStep::Done { state, regen_spent, lines, .. } =
            step_dangerous(&statics, &st, "b", &dangerous_bar_board(), &args, seams, &[vec![6; n]], "") else { panic!("{dice} dice: not done") };
        assert_eq!((names(&state, 2), regen_spent), (left.iter().map(|s| s.to_string()).collect(), Some(named.clone())), "{dice} dice");
        let said = lines.iter().filter(|l| l.text == "Cursed Stride: Target counted as being in Dangerous Terrain (once, spent)").count();
        assert_eq!(said, named.len(), "{lines:?}");
    }
}
