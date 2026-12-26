//! AP modifiers (`Piercing Debuff`, `Reckless Piercing`, melee `Piercing Feat`, `Piercing Fighting Mark`,
//! and `Piercing Assault` / `Piercing Charge Buff`) name themselves from `EPOCH_199_MARK_GRANTS` only,
//! keep dice/hits/saves identical, and stay silent when ignored or below 199.
use super::melee_landing_gaps::{exact_seams, two_unit_melee};
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as NEW;

const OLD: u32 = NEW - 1;

fn live_mod(name: &str, ap_mod: i64, grant: &str, scope: &str, attackers: bool) -> crate::mods::LiveMod {
    crate::mods::LiveMod {
        hit_mod: 0,
        casting_mod: 0,
        morale_mod: 0,
        ap_mod,
        def_mod: 0,
        defense_mod: 0,
        move_mod: 0,
        range_in: 0,
        grants_rule: Rc::from(grant),
        scope: Rc::from(scope),
        model: false,
        attackers,
        once: true,
        game: false,
        name: Rc::from(name),
    }
}

/// Run one melee strike phase on both a seeded tray (no log) and a supplied tray (logs on) to assert roll/wound parity.
fn run_melee(
    epoch: u32,
    charging: bool,
    build: impl Fn(&mut [UnitStatic], &mut State),
) -> (Vec<String>, Vec<String>) {
    let make = || {
        let (mut statics, mut st) = two_unit_melee(3, 5, 1);
        (statics[0].ctx.quality, statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (2, epoch, true);
        (statics[1].ctx.defense, statics[1].ctx.rules_epoch, statics[1].ctx.v36_rules) = (4, epoch, true);
        statics[0].melee[0].name = "Blade".into();
        statics[0].melee[0].ap = 1;
        build(&mut statics, &mut st);
        (statics, st)
    };
    let (statics_s, mut st_s) = make();
    let mut shot_s = ShootResult::default();
    let mut seeded = Tray::seeded(19);
    let seams = Seams { rules_epoch: epoch, ..exact_seams() };
    let cc = ChargeClosest::uniform(charging);
    strike_phase_closest(&statics_s, &mut st_s, 0, 1, charging, 7.0, &cc, seams, &mut seeded, &mut shot_s, StrikeSet::All, Cover::Recorded(None));

    let (statics_t, mut st_t) = make();
    let mut shot_t = ShootResult::default();
    let mut tray = Tray::supplied(shot_s.rolls.iter().map(|r| r.faces.clone()).collect());
    strike_phase_closest(&statics_t, &mut st_t, 0, 1, charging, 7.0, &cc, seams, &mut tray, &mut shot_t, StrikeSet::All, Cover::Recorded(None));
    assert_eq!(shot_t.rolls, shot_s.rolls, "rolls must not change when logging");
    assert_eq!(shot_t.wounds, shot_s.wounds, "wounds must not change when logging");
    (tray.all_lines().into_iter().map(|l| l.text).collect(), shot_t.log)
}

/// Run one shooting volley on both a seeded tray and a supplied tray (roll/wound parity).
fn run_shoot(
    epoch: u32,
    build: impl Fn(&mut [UnitStatic], &mut State),
) -> (Vec<String>, Vec<String>) {
    let make = || {
        let (mut st, mut statics) = buff_line();
        (statics[0].ctx.quality, statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (2, epoch, true);
        (statics[2].ctx.defense, statics[2].ctx.rules_epoch, statics[2].ctx.v36_rules) = (4, epoch, true);
        statics[0].shoot[0].attacks = 4;
        statics[0].shoot[0].ap = 1;
        build(&mut statics, &mut st);
        (statics, st)
    };
    let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: Some("b".into()), charge: None, patient: false, split: None, traced: None, teleport: None };
    let seams = Seams { rules_epoch: epoch, ..exact_seams() };
    let board = crate::terrain::Terrain::default();
    let (statics_s, st_s) = make();
    let shot_s = resolve_stochastic_tray_on_board(&statics_s, &st_s, &action, &board, seams, &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(19)).unwrap().1;

    let (statics_t, st_t) = make();
    let mut tray = Tray::supplied(shot_s.rolls.iter().map(|r| r.faces.clone()).collect());
    let shot_t = resolve_stochastic_tray_on_board(&statics_t, &st_t, &action, &board, seams, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap().1;
    assert_eq!(shot_t.rolls, shot_s.rolls, "rolls must not change when logging");
    assert_eq!(shot_t.wounds, shot_s.wounds, "wounds must not change when logging");
    (tray.all_lines().into_iter().map(|l| l.text).collect(), shot_t.log)
}

/// Non-spell `ap_mod` (Piercing Debuff), Reckless Piercing (self + backfire), Piercing Feat in melee,
/// Piercing Fighting Mark, and Piercing Assault / Piercing Charge Buff name themselves from 199 only.
#[test]
fn ap_rules_name_themselves_from_199_only() {
    type Setup = Box<dyn Fn(&mut [UnitStatic], &mut State)>;
    let melee_cases: Vec<(&str, bool, Setup, &str)> = vec![
        (
            "Piercing Debuff melee", true,
            Box::new(|_, st| st.buffs[0].push(live_mod("Piercing Debuff", -1, "", "", false))),
            "Piercing Debuff: Att attacks with AP(-1) (once)",
        ),
        (
            "Reckless Piercing self melee", false,
            Box::new(|_, st| st.reckless_ap_round[0] = st.round),
            "Reckless Piercing: Att attacks with AP(+1)",
        ),
        (
            "Reckless Piercing backfire melee", false,
            Box::new(|_, st| st.reckless_backfire_round[1] = st.round),
            "Reckless Piercing: attacks against Def get AP(+1)",
        ),
        (
            "Piercing Feat melee", false,
            Box::new(|s, _| s[0].piercing_feat_ap = 1),
            "Piercing Feat: AP(+1) against Def",
        ),
        (
            "Piercing Fighting Mark on marked target", true,
            Box::new(|_, st| st.buffs[1].push(live_mod("Piercing Fighting Mark", 0, "AP(+1) in melee", "melee", true))),
            "Piercing Fighting Mark: friendly attackers get AP(+1) against Def (once)",
        ),
        (
            "Piercing Assault grant on charge", true,
            Box::new(|_, st| st.buffs[0].push(live_mod("Piercing Assault", 0, "Piercing Assault", "melee", false))),
            "Piercing Assault: AP(+1) against Def on the charge",
        ),
        (
            "Piercing Charge Buff grant on charge", true,
            Box::new(|_, st| st.buffs[0].push(live_mod("Piercing Charge Buff", 0, "Piercing Charge", "melee", false))),
            "Piercing Charge Buff: AP(+1) against Def on the charge",
        ),
    ];

    for (label, charging, setup, want) in &melee_cases {
        let (lines_new, _) = run_melee(NEW, *charging, |s, st| setup(s, st));
        assert!(lines_new.iter().any(|l| l == want), "{label} @199 missing {want:?} in {lines_new:?}");
        let (lines_old, _) = run_melee(OLD, *charging, |s, st| setup(s, st));
        assert!(lines_old.iter().all(|l| l != want), "{label} @198 must stay silent: {lines_old:?}");
    }

    // Piercing Assault stays silent on a strike-back.
    let (sb_lines, _) = run_melee(NEW, false, |_, st| st.buffs[0].push(live_mod("Piercing Assault", 0, "Piercing Assault", "melee", false)));
    assert!(sb_lines.iter().all(|l| !l.starts_with("Piercing Assault:")), "strike-back must stay silent: {sb_lines:?}");

    // Unstoppable ignores Piercing Debuff -> Piercing Debuff must stay silent.
    let (unstop_lines, _) = run_melee(NEW, true, |s, st| {
        s[0].melee[0].unstoppable = true;
        st.buffs[0].push(live_mod("Piercing Debuff", -1, "", "", false));
    });
    assert!(unstop_lines.iter().all(|l| !l.starts_with("Piercing Debuff:")), "ignored debuff must stay silent: {unstop_lines:?}");

    // Shooting: Piercing Debuff, Reckless Piercing self, and Reckless Piercing backfire.
    let shoot_cases: Vec<(&str, Setup, &str)> = vec![
        (
            "Piercing Debuff shoot",
            Box::new(|_, st| st.buffs[0].push(live_mod("Piercing Debuff", -1, "", "", false))),
            "Piercing Debuff: a attacks with AP(-1) (once)",
        ),
        (
            "Reckless Piercing self shoot",
            Box::new(|_, st| st.reckless_ap_round[0] = st.round),
            "Reckless Piercing: a attacks with AP(+1)",
        ),
        (
            "Reckless Piercing backfire shoot",
            Box::new(|_, st| st.reckless_backfire_round[2] = st.round),
            "Reckless Piercing: attacks against b get AP(+1)",
        ),
    ];
    for (label, setup, want) in &shoot_cases {
        let (lines_new, _) = run_shoot(NEW, |s, st| setup(s, st));
        assert!(lines_new.iter().any(|l| l == want), "{label} @199 missing {want:?} in {lines_new:?}");
        let (lines_old, _) = run_shoot(OLD, |s, st| setup(s, st));
        assert!(lines_old.iter().all(|l| l != want), "{label} @198 must stay silent: {lines_old:?}");
    }

    // Two weapons in both orders with Piercing Debuff (-1): Unstoppable weapon ignores AP(-1), plain weapon names Piercing Debuff.
    for unstop_first in [true, false] {
        let (lines, _) = run_melee(NEW, true, |s, st| {
            let mut w1 = s[0].melee[0].clone();
            let mut w2 = s[0].melee[0].clone();
            w1.name = "Axe".into();
            w2.name = "Sword".into();
            w1.unstoppable = unstop_first;
            w2.unstoppable = !unstop_first;
            s[0].melee = vec![w1, w2];
            st.buffs[0].push(live_mod("Piercing Debuff", -1, "", "", false));
        });
        let unstop_w = if unstop_first { "Axe" } else { "Sword" };
        assert!(lines.iter().any(|l| l == &format!("Unstoppable: {unstop_w} ignores AP(-1)")), "unstop_first={unstop_first}: {lines:?}");
        assert!(lines.iter().any(|l| l == "Piercing Debuff: Att attacks with AP(-1) (once)"), "unstop_first={unstop_first}: {lines:?}");
    }

    // Multiple lenders: Elemental Form (+1) spell alongside Piercing Debuff (-1), plus custom lender for Piercing Assault.
    let (both_lines, _) = run_melee(NEW, true, |_, st| {
        st.buffs[0].push(live_mod("Elemental Form", 1, "", "", false));
        st.buffs[0].push(live_mod("Piercing Debuff", -1, "", "", false));
    });
    assert!(both_lines.iter().any(|l| l == "Elemental Form: Att attacks with AP(+1) (once)"), "{both_lines:?}");
    assert!(both_lines.iter().any(|l| l == "Piercing Debuff: Att attacks with AP(-1) (once)"), "{both_lines:?}");

    let (spell_pa, _) = run_melee(NEW, true, |_, st| {
        st.buffs[0].push(live_mod("Battle Cry", 0, "Piercing Assault", "melee", false));
    });
    assert!(spell_pa.iter().any(|l| l == "Battle Cry: AP(+1) against Def on the charge"), "{spell_pa:?}");

    // Model-only Piercing Assault record on the host must be skipped when naming a joined hero's grant.
    let (mut st, mut statics) = buff_line();
    (statics[0].ctx.quality, statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (2, NEW, true);
    (statics[1].ctx.quality, statics[1].ctx.rules_epoch, statics[1].ctx.v36_rules) = (2, NEW, true);
    (statics[2].ctx.defense, statics[2].ctx.rules_epoch, statics[2].ctx.v36_rules) = (4, NEW, true);
    statics[1].melee = statics[0].melee.clone();
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.positions[2] = vec![[1.0 * IN2M, 0.0, 0.0]; 3];
    let mut host_only = live_mod("Host Only Grant", 0, "Piercing Assault", "melee", false);
    host_only.model = true;
    st.buffs[0].push(host_only);
    st.buffs[0].push(live_mod("Piercing Charge Buff", 0, "Piercing Charge", "melee", false));
    st.alive[0] = 0; // only the joined hero strikes, reading the host's buff vec
    let mut tray = Tray::supplied(vec![vec![6], vec![1]]);
    let mut shot = ShootResult::default();
    let cc = ChargeClosest::uniform(true);
    strike_phase_closest(&statics, &mut st, 0, 2, true, 7.0, &cc, Seams { rules_epoch: NEW, ..exact_seams() }, &mut tray, &mut shot, StrikeSet::All, Cover::Recorded(None));
    let chain_lines: Vec<String> = tray.all_lines().into_iter().map(|l| l.text).collect();
    assert!(chain_lines.iter().any(|l| l == "Piercing Charge Buff: AP(+1) against b on the charge"), "{chain_lines:?}");
    assert!(chain_lines.iter().all(|l| !l.starts_with("Host Only Grant:")), "host model-only grant must not name hero: {chain_lines:?}");
}

/// Melee `To-hit` prints the target after a latched Versatile Attack +1 pick from 199 only,
/// and fatigued `Thrust` / `Thrust in Melee` name `AP(+1)` without claiming `+1 to hit` from 199 only.
#[test]
fn melee_versatile_target_and_fatigued_thrust_from_199_only() {
    // Versatile Attack +1 hit pick folded before `To-hit` target from 199; old target below 199.
    let run_va = |epoch: u32| {
        let (mut statics, mut st) = two_unit_melee(3, 5, 1);
        (statics[0].ctx.quality, statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (4, epoch, true);
        (statics[1].ctx.defense, statics[1].ctx.rules_epoch, statics[1].ctx.v36_rules) = (6, epoch, true);
        statics[0].melee[0].versatile_attack = true;
        statics[0].melee[0].reliable = true;
        statics[0].ctx.versatile_no_gate = true;
        st.versatile_pick_round[0] = st.round;
        st.versatile_pick_mode[0] = 1;
        statics[1].ctx.evasive = true;
        let mut tray = Tray::supplied(vec![vec![4, 4, 4, 4, 4, 4], vec![6, 6, 6, 6, 6, 6]]);
        let mut shot = ShootResult::default();
        let cc = ChargeClosest::uniform(true);
        strike_phase_closest(&statics, &mut st, 0, 1, true, 7.0, &cc, Seams { rules_epoch: epoch, ..exact_seams() }, &mut tray, &mut shot, StrikeSet::All, Cover::Recorded(None));
        tray.all_lines().into_iter().map(|l| l.text).collect::<Vec<_>>()
    };
    let va_new = run_va(NEW);
    assert!(va_new.iter().any(|l| l == "To-hit vs Def: Evasive -1 → hits on 2+"), "{va_new:?}");
    assert!(va_new.iter().any(|l| l == "Reliable: Att strikes at Quality 2+"), "{va_new:?}");
    let va_old = run_va(OLD);
    assert!(va_old.iter().any(|l| l == "To-hit vs Def: Evasive -1 → hits on 3+"), "{va_old:?}");

    // Fatigued weapon Thrust and Thrust in Melee omit `+1 to hit` from 199 only.
    for (alias, want_new, want_old) in [
        (false, "Thrust: AP(+1) on the charge", "Thrust: +1 to hit, AP(+1) on the charge"),
        (true, "Thrust in Melee: Att gets AP(+1) with Blade on the charge", "Thrust in Melee: Att gets +1 to hit and AP(+1) with Blade on the charge"),
    ] {
        let run_th = |epoch: u32| {
            let (mut statics, mut st) = two_unit_melee(3, 5, 1);
            (statics[0].ctx.quality, statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (4, epoch, true);
            (statics[1].ctx.defense, statics[1].ctx.rules_epoch, statics[1].ctx.v36_rules) = (4, epoch, true);
            statics[0].melee[0].name = "Blade".into();
            statics[0].melee[0].thrust = !alias;
            statics[0].melee[0].thrust_alias = alias;
            st.fatigued[0] = true;
            let mut tray = Tray::supplied(vec![vec![1, 1, 1, 1, 1, 1]]);
            let mut shot = ShootResult::default();
            let cc = ChargeClosest::uniform(true);
            strike_phase_closest(&statics, &mut st, 0, 1, true, 7.0, &cc, Seams { rules_epoch: epoch, ..exact_seams() }, &mut tray, &mut shot, StrikeSet::All, Cover::Recorded(None));
            tray.all_lines().into_iter().map(|l| l.text).collect::<Vec<_>>()
        };
        let th_new = run_th(NEW);
        assert!(th_new.iter().any(|l| l == want_new), "alias={alias} @199: {th_new:?}");
        let th_old = run_th(OLD);
        assert!(th_old.iter().any(|l| l == want_old), "alias={alias} @198: {th_old:?}");
    }
}
