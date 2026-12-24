//! Attack rules a joined Hero carries itself, beside a unit that lives. GF and AoF Core Rules v3.6.1 p. 2, Hero.
use super::*;
use crate::acts::{EPOCH_198_GRANT_SCOPE, EPOCH_199_MARK_GRANTS};

/// "a" with its Hero "ah" and `act` against "b" at 12 inches (a charge starts in contact): what the activation said.
fn said(act: Action, epoch: u32, prep: impl Fn(&mut State, &mut [UnitStatic])) -> Vec<String> {
    let (mut st, mut statics) = buff_line();
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    (st.command_epoch, st.round) = (epoch, 2);
    st.ambush_arrived_round = vec![-1; 4];
    statics[1].shoot = vec![gun("Pistol", 1, 24)];
    statics[1].melee = vec![gun("Sword", 1, 0)];
    statics[1].ctx.quality = 4;
    if act.charge.is_some() {
        st.positions[2] = vec![[2.0 * IN2M, 0.0, 2.0 * IN2M], [2.1 * IN2M, 0.0, 2.0 * IN2M], [2.2 * IN2M, 0.0, 2.0 * IN2M]];
    }
    prep(&mut st, &mut statics);
    let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Seams::default() };
    let board = crate::terrain::Terrain::default();
    let mut tray = Tray::supplied(vec![]); // supplied dice: some lines are said to a step of the table only
    let mut log = resolve_stochastic_tray_on_board(&statics, &st, &act, &board, seams, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap().1.log;
    log.extend(tray.all_lines().into_iter().map(|l| l.text));
    log
}

/// GF Elven Jesters v3.6.1, Ambushing Piercing Shot and Infiltrating Precision Strike: the bonus of the round of arrival. A joined
/// Hero arrives with its unit, whose stamp is the only one the table writes, so it has its own rule's bonus in that round.
#[test]
fn a_joined_hero_has_its_bonus_in_the_round_its_unit_arrives() {
    let charge = Action { kind: CHARGE, charge: Some("b".into()), ..buff_action(None) };
    for (act, line) in [(buff_action(Some("b")), "Ambushing Piercing Shot: ah shoots with AP(+1) in its arrival round"),
        (charge, "Infiltrating Precision Strike: ah gets +1 to hit in melee this round")] {
        let has = |epoch, arrived: i64| said(act.clone(), epoch, |st, s| {
            st.ambush_arrived_round[0] = arrived;
            (s[1].ambush_family.deploy_round_ap, s[1].infiltrating_precision_strike) = (1, true);
        }).iter().filter(|l| *l == line).count();
        assert_eq!(has(EPOCH_199_MARK_GRANTS, 2), 1, "{line}");
        assert_eq!(has(EPOCH_199_MARK_GRANTS, 1), 0, "the round after: {line}");
        assert_eq!(has(EPOCH_199_MARK_GRANTS, -1), 0, "never in reserve: {line}");
        assert_eq!(has(EPOCH_198_GRANT_SCOPE, 2), 0, "an older record: {line}");
        // The unit without the rule does not gain it from its Hero.
        let host = line.replace("ah ", "a ");
        assert!(!said(act.clone(), EPOCH_199_MARK_GRANTS, |st, s| {
            st.ambush_arrived_round[0] = 2;
            (s[1].ambush_family.deploy_round_ap, s[1].infiltrating_precision_strike) = (1, true);
        }).contains(&host));
    }
}
