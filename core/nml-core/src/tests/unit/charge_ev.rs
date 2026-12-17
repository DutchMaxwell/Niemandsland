use crate::charge_ev::{charge_score, classify, HYBRID, MELEE, SHOOTING};
use crate::state::Weapon;
use crate::unit::{Ctx, ShootProfile};

fn ctx(epoch: u32, tough: i64, models: i64, quality: i64, furious: bool, impact: i64) -> Ctx {
    let mut c = Ctx { quality, defense: 4, tough, models, regen_target: 5, regen_target_spell: 5,
        held: true, act_moved_round: -1, round: 0, rules_epoch: epoch, furious, impact, ..Ctx::default() };
    c.v36_rules = crate::acts::rule_on(epoch, crate::acts::EPOCH_73_V36);
    c.modifier_sum = crate::acts::rule_on(epoch, crate::acts::EPOCH_68_MODIFIER_SUM);
    c.playtest_rules = crate::acts::rule_on(epoch, crate::acts::EPOCH_72_PLAYTEST_RULES);
    c
}

fn side(epoch: u32) -> Ctx { ctx(epoch, 3, 2, 4, false, 0) }

fn blades(attacks: i64) -> ShootProfile {
    ShootProfile {
        name: "Blades".into(),
        range: 0,
        attacks,
        count: 1,
        ..ShootProfile::default()
    }
}

fn close(got: f64, want: f64, label: &str) {
    assert!((got - want).abs() < 1e-9, "{label}: got {got}, want {want}");
}

fn score(epoch: u32, gap: f64, us: Ctx, them: Ctx, their_counter: bool, policy: bool) -> f64 {
    let mut their = blades(4);
    their.counter = their_counter;
    charge_score(&[blades(8)], &[8], &us, &[their], &[4], &them, gap, epoch, policy)
}

#[test]
fn charge_score_matches_the_frozen_script_rows() {
    close(score(148, 5.0, side(148), side(148), false, false), 1.0, "C1 plain");
    close(score(148, 5.0, side(148), side(148), true, false), 1.0, "C2 counter policy false");
    close(score(148, 5.0, side(148), side(148), true, true), 2.0 / 3.0, "C3 counter policy true");
    close(score(72, 5.0, side(72), side(72), true, false), 2.0 / 3.0, "C4 counter unconditional 72");

    let mut fearless = side(148);
    fearless.fearless = true;
    close(score(148, 5.0, fearless, side(148), false, false), 1.5, "C6 fearless");

    let mut banner = side(148);
    banner.morale_bonus = 1;
    close(score(148, 5.0, banner, side(148), false, false), 7.0 / 6.0, "C7 banner");

    let mut valiant = side(148);
    valiant.morale_bonus = 1;
    valiant.valiant_bonus = 1;
    close(score(148, 5.0, valiant, side(148), false, false), 1.0, "C8 valiant near");
    close(score(148, 10.0, valiant, side(148), false, false), 7.0 / 6.0, "C9 valiant far");
    close(score(148, -1.0, valiant, side(148), false, false), 7.0 / 6.0, "C10 valiant unknown");
    close(score(148, 6.0, valiant, side(148), false, false), 1.0, "C12 valiant edge");
    close(score(148, 6.0001, valiant, side(148), false, false), 7.0 / 6.0, "C13 valiant over");
    close(score(72, 5.0, valiant, side(72), false, false), 7.0 / 6.0, "C11 valiant epoch 72");

    let mut us = side(148);
    us.furious = true;
    us.impact = 2;
    let mut them = side(148);
    them.brace_models = 1;
    them.brace_impact_per_model = Some(3);
    let mut thrust = blades(8);
    thrust.thrust = true;
    let c14 = charge_score(&[thrust], &[8], &us, &[blades(4)], &[4], &them, 5.0, 148, false);
    close(c14, 2.75, "C14 furious impact brace");
}

fn weapon(name: &str, range: f64, attacks: i64, count: i64, rules: &[&str]) -> Weapon {
    Weapon {
        name: name.into(),
        range,
        attacks,
        count,
        ap: 0,
        rules: rules.iter().map(|r| (*r).to_string()).collect(),
    }
}

fn ai_ctx(epoch: u32, quality: i64, furious: bool, impact: i64) -> Ctx {
    ctx(epoch, 1, 5, quality, furious, impact)
}

#[test]
fn classify_matches_the_frozen_script_rows() {
    let ccw = weapon("CCW", 0.0, 2, 5, &[]);
    let rifle = weapon("Rifle", 24.0, 1, 10, &[]);
    let pistol = weapon("Pistol", 12.0, 1, 1, &[]);
    let axes = weapon("Great Axes", 0.0, 4, 5, &["AP(2)"]);
    let assault = weapon("Assault Gun", 12.0, 1, 5, &["Assault"]);
    let base = ai_ctx(148, 4, false, 0);
    assert_eq!(classify(std::slice::from_ref(&ccw), &base, 148), MELEE, "K1 melee only");
    assert_eq!(classify(std::slice::from_ref(&rifle), &base, 148), SHOOTING, "K2 shooting only");
    assert_eq!(classify(&[rifle.clone(), weapon("Fists", 0.0, 1, 2, &[])], &base, 148), SHOOTING, "K3");
    assert_eq!(classify(&[pistol.clone(), axes.clone()], &base, 148), HYBRID, "K4 hybrid");
    let tie_r = weapon("Rifle", 12.0, 1, 5, &[]);
    let tie_m = weapon("Blade", 0.0, 1, 5, &[]);
    assert_eq!(classify(&[tie_r, tie_m], &base, 148), SHOOTING, "K5 tie shooting");
    assert_eq!(classify(std::slice::from_ref(&assault), &base, 148), SHOOTING, "K6 assault 148");
    assert_eq!(classify(&[assault], &base, 72), SHOOTING, "K7 assault 72");
    let furious = ai_ctx(148, 3, true, 0);
    assert_eq!(classify(&[pistol.clone(), axes.clone()], &furious, 148), HYBRID, "K8 furious quality");
    let impact = ai_ctx(148, 4, false, 2);
    assert_eq!(
        classify(&[weapon("Gun", 12.0, 1, 5, &[]), weapon("Club", 0.0, 1, 5, &[])], &impact, 148),
        HYBRID,
        "K9 impact hybrid"
    );
    assert_eq!(classify(&[], &base, 148), MELEE, "K10 empty");
    let apex = ai_ctx(148, 2, false, 0);
    assert_eq!(classify(&[pistol, axes], &apex, 148), HYBRID, "K11 apex hybrid");
}
