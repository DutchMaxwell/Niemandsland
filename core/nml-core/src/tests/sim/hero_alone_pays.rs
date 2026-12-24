//! What a joined Hero suffers when it is all that is left of its unit. GF and AoF Core Rules v3.6.1 p. 2, Hero: it is the unit then.
use super::hero_alone::{alone_and_slow, bare_board};
use super::*;
use crate::acts::{EPOCH_198_GRANT_SCOPE as OLD, EPOCH_199_MARK_GRANTS as NEW};

/// The Hero "ah" (9 wounds, Defense 2+, its dead unit 6+) activates alone: its wounds afterwards and the lines.
fn alone(epoch: u32, act: &Action, faces: Vec<Vec<u8>>, prep: impl Fn(&mut State, &mut [UnitStatic])) -> (i64, Vec<String>) {
    let (mut st, mut statics) = alone_and_slow();
    (st.command_epoch, st.round, st.wounds[1]) = (epoch, 1, vec![9]);
    (statics[1].wounds_max, statics[1].ctx.tough, statics[1].quality) = (vec![9], 9, 4);
    (statics[0].ctx.defense, statics[1].ctx.defense) = (6, 2);
    statics[1].melee = vec![gun("Sword", 2, 0)];
    prep(&mut st, &mut statics);
    let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, hero_counts_in_size: true, dangerous_end_morale: true, movement: true, ..Seams::default() };
    let mut tray = Tray::supplied(faces);
    let (after, _) = resolve_stochastic_tray_on_board(&statics, &st, act, &bare_board(), seams, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
    (after.wounds[1].first().copied().unwrap_or(0), tray.all_lines().into_iter().map(|l| l.text).collect())
}

/// The Hero in base contact with the first of three enemies.
fn touching(st: &mut State) {
    st.positions[1] = vec![[0.0; 3]];
    st.positions[2] = (0..3).map(|i| [(2.0 + 2.0 * f64::from(i)) * IN2M, 0.0, 0.0]).collect();
}

fn at_b() -> Action {
    Action { kind: CHARGE, charge: Some("b".into()), ..buff_action(None) }
}

fn said(lines: &[String], line: &str) -> usize {
    lines.iter().filter(|l| *l == line).count()
}

fn result(lines: &[String]) -> String {
    lines.iter().find(|l| l.starts_with("Melee result")).cloned().unwrap_or_default()
}

/// Retaliate and Deathstrike answer the Hero that strikes, on its own Defense. An older record lands nothing.
#[test]
fn the_enemys_answer_lands_on_a_hero_alone() {
    for (retaliate, deathstrike, hits) in [(1, 0, 2i64), (0, 2, 4), (0, 0, 0)] {
        for (epoch, lost) in [(NEW, hits), (OLD, 0)] {
            let (left, lines) = alone(epoch, &at_b(), vec![vec![6, 6], vec![1, 1], vec![1; hits.max(1) as usize]], |st, s| {
                touching(st);
                (s[2].ctx.retaliate_hits_per_wound, s[2].ctx.death_hits_per_kill) = (retaliate, deathstrike);
            });
            assert_eq!(left, 9 - lost, "Retaliate {retaliate}, Deathstrike {deathstrike}, epoch {epoch}: {lines:?}");
            assert_eq!(said(&lines, "ah saves on 2+"), usize::from(lost > 0), "its own Defense: {lines:?}");
        }
    }
}

/// The enemy strikes back at the Hero, not at its dead unit: the Hero saves on its own Defense.
#[test]
fn a_hero_alone_saves_on_its_own_defense() {
    for (epoch, line, left) in [(NEW, "ah saves on 2+", 9), (OLD, "a saves on 6+", 0)] {
        let (stands, lines) = alone(epoch, &at_b(), vec![vec![1, 1], vec![6, 6], vec![3, 3]], |st, s| {
            touching(st);
            s[2].melee = vec![gun("Claw", 2, 0)];
        });
        assert_eq!((stands, said(&lines, line)), (left, 1), "epoch {epoch}: {lines:?}");
    }
}

/// Impact kills the last model beside the Hero: the Heavy Impact and the strikes of the same charge go on against the Hero.
#[test]
fn a_charge_goes_on_against_the_hero_impact_left() {
    let charge = Action { unit: "b".into(), charge: Some("a".into()), ..at_b() };
    for (epoch, times) in [(NEW, 1), (OLD, 0)] {
        let (_, lines) = alone(epoch, &charge, vec![vec![6, 1, 1], vec![1], vec![6, 6, 6], vec![3, 3, 3], vec![6, 6], vec![1, 1]], |st, s| {
            touching(st);
            (st.alive[0], st.wounds[0], st.positions[0]) = (1, vec![1], vec![[0.0, 0.0, 2.2 * IN2M]]);
            Rc::make_mut(&mut st.radii)[0] = vec![IN2M];
            st.bands[2] = st.bands[1];
            (s[2].ctx.impact, s[2].ctx.heavy_impact, s[2].melee) = (1, 1, vec![gun("Claw", 2, 0)]);
        });
        assert_eq!(said(&lines, "a loses a model (1/3)"), 1, "Impact: {lines:?}");
        for line in ["b: Heavy Impact(1) rolls 3 dice \u{2192} 3 hits", "ah saves on 3+ (Def 2+, AP 1)", "b strikes with Claw at ah \u{2014} 2 hits", "ah takes 2 wounds (7/9 wounds)"] {
            assert_eq!(said(&lines, line), times, "epoch {epoch}, {line}: {lines:?}");
        }
        assert_eq!(result(&lines).contains("b took 0, a took 3"), epoch == NEW, "one by Impact, two by the strikes: {lines:?}");
    }
}

/// AoF Dark Elves v3.6.1, Regenerative Strength: the token goes to the model that ignores the wound. The Heavy Impact
/// after the unit's last model is ignored by the Hero, so only the Hero's own rule banks; the dead unit's gives nothing.
#[test]
fn the_token_for_an_ignored_impact_goes_to_the_hero_that_is_left() {
    let charge = Action { unit: "b".into(), charge: Some("a".into()), ..at_b() };
    for (epoch, on_unit, on_hero, tokens) in [(NEW, false, true, 1), (NEW, true, true, 1), (NEW, true, false, 0), (OLD, true, true, 0)] {
        let faces = vec![vec![6, 1, 1], vec![1], vec![6, 6, 6], vec![1, 1, 1], vec![5, 5, 1], vec![1, 1]];
        let (_, lines) = alone(epoch, &charge, faces, |st, s| {
            touching(st);
            (st.alive[0], st.wounds[0], st.positions[0]) = (1, vec![1], vec![[0.0, 0.0, 2.2 * IN2M]]);
            Rc::make_mut(&mut st.radii)[0] = vec![IN2M];
            st.bands[2] = st.bands[1];
            (s[2].ctx.impact, s[2].ctx.heavy_impact, s[2].melee) = (1, 1, vec![gun("Claw", 2, 0)]);
            s[1].ctx = Ctx { regeneration: true, regen_named: true, regen_target: 5, regen_target_spell: 5, ..s[1].ctx };
            for (i, carries) in [(0, on_unit), (1, on_hero)] {
                if carries { s[i].growth = super::growth_markers::mixed_growth(); }
            }
        });
        assert_eq!(said(&lines, "Regenerative Strength: ah banks 2 marker(s) for ignoring wounds"), tokens, "epoch {epoch}: {lines:?}");
        assert_eq!(lines.iter().filter(|l| l.contains(" banks ")).count(), tokens, "epoch {epoch}: {lines:?}");
    }
}

/// One strike phase kills the last model and goes on to the Hero: both count as wounds of the unit in the melee result.
#[test]
fn the_unit_and_its_hero_lose_the_melee_together() {
    let charge = Action { unit: "b".into(), charge: Some("a".into()), ..at_b() };
    for epoch in [NEW, OLD] {
        let (left, lines) = alone(epoch, &charge, vec![vec![6, 6, 6], vec![1, 1, 1], vec![1, 1], vec![6]], |st, s| {
            touching(st);
            (st.alive[0], st.wounds[0], st.positions[0]) = (1, vec![1], vec![[0.0, 0.0, 2.2 * IN2M]]);
            Rc::make_mut(&mut st.radii)[0] = vec![IN2M];
            st.bands[2] = st.bands[1];
            s[2].melee = vec![gun("Claw", 3, 0)];
        });
        assert_eq!(left, 7, "epoch {epoch}: {lines:?}");
        assert!(result(&lines).contains("b took 0, a took 3"), "epoch {epoch}: {lines:?}");
    }
}

/// The survivors of a Self-Destruct unit hit the Hero that fought them.
#[test]
fn self_destruct_hits_a_hero_alone() {
    for (epoch, left) in [(NEW, 6), (OLD, 9)] {
        let (stands, lines) = alone(epoch, &at_b(), vec![vec![1, 1], vec![1; 3]], |st, s| {
            touching(st);
            s[2].ctx.self_destruct_rating = 1;
        });
        assert_eq!(stands, left, "epoch {epoch}: {lines:?}");
    }
}

/// Fear counts for models that fight: the dead unit's no more, the Hero's own still.
#[test]
fn the_fear_of_a_dead_unit_counts_no_more() {
    for (epoch, own, fear) in [(NEW, 0, 0), (NEW, 2, 2), (OLD, 0, 3)] {
        let (_, lines) = alone(epoch, &at_b(), vec![vec![1, 1]], |st, s| {
            touching(st);
            (s[0].ctx.fear, s[1].ctx.fear) = (3, own);
        });
        let result = result(&lines);
        assert_eq!(result.contains("Fear"), fear > 0, "epoch {epoch}: {result}");
        assert!(fear == 0 || result.contains(&format!("b took {fear} (Fear: {fear})")), "epoch {epoch}: {result}");
    }
}

/// A wound of Dangerous Terrain calls the morale test of a unit at half its size or less, so of a Hero left alone too.
#[test]
fn dangerous_wounds_test_the_morale_of_a_hero_alone() {
    let rush = Action { kind: RUSH, dest: Some([-22.0 * IN2M, 0.0, 2.2 * IN2M]), ..buff_action(None) };
    for (epoch, wounds, tests) in [(NEW, 1, 1), (NEW, 0, 0), (OLD, 1, 0)] {
        let mut dice = vec![6; 9];
        dice[..wounds].fill(1);
        let (left, lines) = alone(epoch, &rush, vec![dice, vec![1]], |st, _| {
            st.positions[1] = vec![[0.0, 0.0, 2.2 * IN2M]];
            st.positions[2] = (0..3).map(|i| [20.0 * IN2M, 0.0, (10.0 + 2.2 * f64::from(i)) * IN2M]).collect();
            st.buffs[1] = vec![crate::mods::LiveMod { hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0, range_in: 0,
                grants_rule: crate::mods::DANGEROUS_TERRAIN_GRANT.into(), scope: "".into(), attackers: false, model: false, once: true, game: false, name: "Curse".into() }];
        });
        assert_eq!(left, 9 - wounds as i64, "epoch {epoch}: {lines:?}");
        assert_eq!(lines.iter().filter(|l| *l == "a fails morale — Shaken").count(), tests, "epoch {epoch}, {wounds} wounds: {lines:?}");
    }
}

/// The same test when the table rolls the Dangerous Terrain by itself, as for a Shaken unit that stays idle.
#[test]
fn the_tables_dangerous_step_tests_a_hero_alone() {
    use crate::dangerous::{step_dangerous, DangerousArgs, DangerousStep};
    for (epoch, asks) in [(NEW, true), (OLD, false)] {
        let (mut st, mut statics) = alone_and_slow();
        (st.command_epoch, st.wounds[1], statics[1].wounds_max) = (epoch, vec![9], vec![9]);
        let args = DangerousArgs { dice: 1, check_morale: true, ..Default::default() };
        let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, hero_counts_in_size: true, ..Seams::default() };
        let step = step_dangerous(&statics, &st, "a", &crate::terrain::Terrain::absent(), &args, seams, &[vec![1]], "");
        assert_eq!(matches!(&step, DangerousStep::NeedRoll { kind, .. } if *kind == "morale"), asks, "epoch {epoch}: {step:?}");
    }
}

/// GF and AoF Core Rules v3.6.1 p. 2, Hero: unit and Hero are one unit, so hits of a reaction past the unit's last model
/// go on to the Hero, as wounds of strikes do. Before 199 they were dropped.
#[test]
fn surplus_wounds_of_a_reaction_go_on_to_the_joined_hero() {
    let charged = Action { unit: "b".into(), charge: Some("a".into()), ..at_b() };
    let last_model = |st: &mut State| {
        touching(st);
        (st.alive[0], st.wounds[0], st.positions[0]) = (1, vec![1], vec![[0.0, 0.0, 2.2 * IN2M]]);
        Rc::make_mut(&mut st.radii)[0] = vec![IN2M];
        st.bands[2] = st.bands[1];
    };
    // (rule, the Hero's wounds left): one hit kills the unit's last model, every further one is the Hero's
    let (mut got, mut want) = (Vec::new(), Vec::new());
    for (rule, left) in [("Impact", 7), ("Deathstrike", 6), ("Retaliate", 6), ("Self-Destruct", 7)] {
        for (epoch, expected) in [(NEW, left), (OLD, 9)] {
            let (action, faces) = match rule {
                // below 199 the enemy rolls no strikes at the Hero, so the morale test comes one roll earlier
                "Impact" if epoch == OLD => (&charged, vec![vec![6, 6, 6], vec![1, 1, 1], vec![1, 1], vec![6]]),
                "Impact" => (&charged, vec![vec![6, 6, 6], vec![1, 1, 1], vec![1, 1], vec![1, 1], vec![6]]),
                "Self-Destruct" => (&at_b(), vec![vec![1, 1], vec![1; 3], vec![6]]),
                _ => (&at_b(), vec![vec![6, 6], vec![1, 1], vec![1; 4], vec![6]]),
            };
            let (stands, _) = alone(epoch, action, faces, |st, s| {
                last_model(st);
                s[0].melee = vec![];
                match rule {
                    "Impact" => (s[2].ctx.impact, s[2].melee) = (1, vec![gun("Claw", 2, 0)]),
                    "Deathstrike" => s[2].ctx.death_hits_per_kill = 2,
                    "Retaliate" => s[2].ctx.retaliate_hits_per_wound = 2,
                    _ => s[2].ctx.self_destruct_rating = 1,
                }
            });
            got.push((rule, epoch, stands));
            want.push((rule, epoch, expected));
        }
    }
    assert_eq!(got, want);
}
