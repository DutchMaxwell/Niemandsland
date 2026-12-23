use super::*;
use super::feat_choice::volley;
use crate::activation::ActStep;

const HIT: &str = "feat:precision:shoot:a";
const AP: &str = "feat:piercing:shoot:a";

#[test]
fn first_shot_asks_the_host_and_keep_preserves_both_uses() {
    let (st, mut stats) = buff_line();
    stats[0].precision_feat_hit = 1;
    stats[0].piercing_feat_ap = 1;
    for id in [HIT, AP] {
        let step = volley(&st, &stats, 199, &[(id, "")]);
        let ActStep::NeedChoice { id: got, owner, options, .. } = step else { panic!("no choice for {id}") };
        assert_eq!((got.as_str(), owner.as_str()), (id, "a"));
        assert_eq!(options, ["use", "keep"]);
        assert!(matches!(volley(&st, &stats, 199, &[(id, "later")]), ActStep::Refused { .. }));
    }
    let step = volley(&st, &stats, 199, &[(HIT, "keep"), (AP, "keep")]);
    let ActStep::Done { state, lines, .. } = step else { panic!("keep refused") };
    assert!(state.feats_used[0].is_empty());
    assert_eq!(lines.iter().filter(|l| l.text.contains("keeps ")).count(), 2);
    let step = volley(&state, &stats, 199, &[(HIT, "use"), (AP, "keep")]);
    let ActStep::Done { state, .. } = step else { panic!("use refused") };
    assert_eq!(state.feats_used[0], ["Precision Feat"]);
    assert!(matches!(volley(&state, &stats, 199, &[(HIT, "")]), ActStep::Done { .. }));
}

fn targets(shot: &ShootResult, kind: &str) -> Vec<i64> {
    shot.rolls.iter().filter(|r| r.kind == kind).map(|r| r.target).collect()
}

#[test]
fn hero_alone_or_two_carriers_share_one_answer_but_only_bearers_get_the_bonus() {
    for both in [false, true] {
        for use_now in [false, true] {
            let (st, mut stats) = buff_line();
            stats[1].shoot = vec![gun("Sidearm", 1, 24)];
            stats[1].ctx.quality = 4;
            for u in &mut stats[usize::from(!both)..=1] {
                u.precision_feat_hit = 1;
                u.piercing_feat_ap = 1;
            }
            let mut tray = Tray::supplied(vec![vec![6]; 4]);
            for id in [HIT, AP] {
                tray.offer_free(id.into(), Some(if use_now { "use" } else { "keep" }.into()));
            }
            let seams = Seams { hero_attach: true, rules_epoch: 199, ..Default::default() };
            let (next, shot) = resolve_stochastic_tray_on_board(&stats, &st, &Action { kind: HOLD, ..rush_shoot("b") },
                &Terrain::default(), seams, &mut GodotRng::new(0), &mut tray).unwrap();
            let (host, hero) = (i64::from(use_now && both), i64::from(use_now));
            assert_eq!(targets(&shot, "attack"), [4 - host, 4 - hero]);
            assert_eq!(targets(&shot, "defense"), [4 + host, 4 + hero]);
            assert_eq!(next.feats_used[0].len(), if use_now && both { 2 } else { 0 });
            assert_eq!(next.feats_used[1].len(), if use_now { 2 } else { 0 });
            for name in ["Precision Feat", "Piercing Feat"] {
                let line = format!("a {} {name}", if use_now { "uses" } else { "keeps" });
                assert_eq!(tray.all_lines().iter().filter(|l| l.text == line).count(), 1);
            }
        }
    }
}

#[test]
fn strike_back_is_the_defenders_choice_and_kept_bonuses_stay_available() {
    for (epoch, answer, bonus) in [(198, "keep", 1), (199, "keep", 0), (199, "use", 1)] {
        let (mut st, mut stats) = buff_line();
        stats[2].melee = vec![gun("Claws", 1, 0)];
        stats[2].precision_feat_hit = 1;
        stats[2].piercing_feat_ap = 1;
        stats[0].ctx.defense = 4;
        st.positions[2] = vec![[1.5 * IN2M, 0.0, 0.0]; 3];
        let mut tray = Tray::supplied(vec![vec![6]; 2]);
        for feat in [Feat::Precision, Feat::Piercing] {
            tray.offer_free(feat.id("melee", "b"), Some(answer.into()));
        }
        let mut shot = ShootResult::default();
        strike_phase(&stats, &mut st, 2, 0, false, 0.0, Seams { rules_epoch: epoch, ..Default::default() },
            &mut tray, &mut shot, StrikeSet::All, Cover::Recorded(None));
        assert_eq!(targets(&shot, "attack"), [4 - bonus]);
        assert_eq!(targets(&shot, "defense"), [4 + bonus]);
        assert_eq!(st.feats_used[2].len(), (2 * bonus) as usize);
        for c in &tray.feed().unwrap().free_choices {
            assert_eq!(c.reached.clone(), (epoch == 199).then(|| (0, "b".into())));
        }
    }
}

#[test]
fn one_use_covers_both_split_targets_and_no_shot_asks_nothing() {
    use super::watchborn_latch::{watchborn_split_action, watchborn_volley_line};
    let (st, mut stats) = watchborn_volley_line();
    stats[0].precision_feat_hit = 1;
    for gun in &mut stats[0].shoot {
        gun.versatile_attack = false;
    }
    let mut tray = Tray::supplied(vec![vec![6; 8]; 4]);
    tray.offer_free(HIT.into(), Some("use".into()));
    let seams = Seams { rules_epoch: 199, ..Default::default() };
    let (next, shot) = resolve_stochastic_tray_on_board(&stats, &st, &watchborn_split_action(),
        &Terrain::default(), seams, &mut GodotRng::new(0), &mut tray).unwrap();
    assert_eq!(targets(&shot, "attack"), [3, 3]);
    assert_eq!(next.feats_used[0], ["Precision Feat"]);
    assert_eq!(tray.all_lines().iter().filter(|l| l.text.contains("uses Precision Feat")).count(), 1);

    let (st, mut stats) = buff_line();
    stats[0].precision_feat_hit = 1;
    stats[0].shoot.clear();
    assert!(matches!(volley(&st, &stats, 199, &[(HIT, "")]), ActStep::Done { .. }));
}
