use super::*;
use super::melee_landing_gaps::{exact_seams, two_unit_melee};

    // ---- Melee door lines (one-core-melee M1): a rule the strike applied names itself at the door (rules-must-log); lines only ----

    /// Every die the strike asks for is 1 unless a case plants it: the tray must never run dry in a line test.
    fn tray_with(planted: Vec<Vec<u8>>) -> Tray {
        let mut faces = planted;
        faces.extend((0..24).map(|_| vec![1u8; 24]));
        Tray::supplied(faces)
    }

    /// The lines the door hears and the dice the strike asked (count, target, faces).
    type Struck = (Vec<String>, Vec<(i64, i64, Vec<u8>)>);

    /// The charger "Att" (3 models) strikes "Def" (5 models) on a charge from 7"; the lines the door hears and the dice it asked.
    fn strike(tune: impl FnOnce(&mut [UnitStatic], &mut State), planted: Vec<Vec<u8>>) -> Struck {
        strike_from(7.0, tune, planted)
    }

    fn strike_from(from_in: f64, tune: impl FnOnce(&mut [UnitStatic], &mut State), planted: Vec<Vec<u8>>) -> Struck {
        let (mut statics, mut st) = two_unit_melee(3, 5, 1);
        tune(&mut statics, &mut st);
        let mut tray = tray_with(planted);
        let mut shot = ShootResult::default();
        strike_phase(&statics, &mut st, 0, 1, true, from_in, exact_seams(), &mut tray, &mut shot, StrikeSet::All, Cover::Recorded(None));
        (tray.all_lines().into_iter().map(|l| l.text).collect(), shot.rolls.iter().map(|r| (r.count, r.target, r.faces.clone())).collect())
    }

    fn lines(tune: impl FnOnce(&mut [UnitStatic], &mut State), planted: Vec<Vec<u8>>) -> Vec<String> {
        strike(tune, planted).0
    }

    fn says(lines: &[String], text: &str) -> bool {
        lines.iter().any(|l| l == text)
    }

    /// Unpredictable Fighter's one die names itself and what it gave (1-3 AP(+1), 4-6 +1 to hit). RED: the die rolls silently.
    #[test]
    fn the_unpredictable_fighter_die_names_its_effect() {
        let upr = |s: &mut [UnitStatic], _: &mut State| s[0].ctx.unpredictable = true;
        assert!(says(&lines(upr, vec![vec![2]]), "Unpredictable Fighter: Att rolls 2 → AP(+1)"), "{:?}", lines(upr, vec![vec![2]]));
        assert!(says(&lines(upr, vec![vec![5]]), "Unpredictable Fighter: Att rolls 5 → +1 to hit"));
        assert!(lines(|_, _| {}, vec![]).iter().all(|l| !l.contains("Unpredictable")), "no rule, no line");
    }

    /// Generic `Unpredictable` in melee logs its own rule name (`Unpredictable: ...`), while `Unpredictable Fighter`
    /// (including alongside `Unpredictable Shooter`) keeps logging `Unpredictable Fighter: ...`. RED: hardcoded `Unpredictable Fighter:`.
    #[test]
    fn unpredictable_in_melee_logs_its_own_name() {
        let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
        let base = four_unit_line().profiles.list[0].clone();
        let build = |reg: &mut crate::rules::Registries, rule: &str| {
            let mut p = base.clone();
            p.unit_id = "att".into();
            p.name = "Att".into();
            p.model_count = 3;
            p.wounds_max = vec![1; 3];
            p.game_system = "gff".into();
            p.faction_folder = "brute_coalitions".into();
            p.special_rules = vec![rule.into()];
            UnitStatic::build_for(reg, &p, CURRENT_RULES_EPOCH)
        };
        let u_gen = build(&mut reg, "Unpredictable");
        let u_ftr = build(&mut reg, "Unpredictable Fighter");
        let gen_low = lines(|s, _| { s[0].ctx.unpredictable = u_gen.ctx.unpredictable; s[0].ctx.unpredictable_name = u_gen.ctx.unpredictable_name; }, vec![vec![2]]);
        assert!(says(&gen_low, "Unpredictable: Att rolls 2 → AP(+1)"), "{gen_low:?}");
        assert!(gen_low.iter().all(|l| !l.contains("Unpredictable Fighter")), "{gen_low:?}");
        let gen_high = lines(|s, _| { s[0].ctx.unpredictable = u_gen.ctx.unpredictable; s[0].ctx.unpredictable_name = u_gen.ctx.unpredictable_name; }, vec![vec![5]]);
        assert!(says(&gen_high, "Unpredictable: Att rolls 5 → +1 to hit"), "{gen_high:?}");
        let ftr_low = lines(|s, _| { s[0].ctx.unpredictable = u_ftr.ctx.unpredictable; s[0].ctx.unpredictable_name = u_ftr.ctx.unpredictable_name; }, vec![vec![2]]);
        assert!(says(&ftr_low, "Unpredictable Fighter: Att rolls 2 → AP(+1)"), "{ftr_low:?}");
        // Unpredictable Fighter alongside Unpredictable Shooter must never log "Unpredictable Shooter" in melee.
        let mixed = lines(|s, _| { s[0].ctx.unpredictable = true; s[0].ctx.unpredictable_name = "Unpredictable Shooter"; }, vec![vec![2]]);
        assert!(says(&mixed, "Unpredictable Fighter: Att rolls 2 → AP(+1)"), "{mixed:?}");
    }

    /// Ravage's direct-wound dice name the rule, the dice and the wounds. RED: they roll silently.
    #[test]
    fn a_ravage_roll_names_its_dice_and_wounds() {
        let rav = |s: &mut [UnitStatic], _: &mut State| s[0].ctx.ravage = 1;
        let got = lines(rav, vec![vec![6, 1, 1]]);
        assert!(says(&got, "Ravage(1): Att rolls 3 dice → 1 wound (no save)"), "{got:?}");
        assert!(lines(|_, _| {}, vec![]).iter().all(|l| !l.contains("Ravage")), "no rule, no line");
    }

    /// A Precise weapon names its +1 in melee as it does in a volley. RED: only the engine log said it.
    #[test]
    fn a_precise_strike_names_its_bonus() {
        assert!(says(&lines(|s, _| s[0].melee[0].precise = true, vec![]), "Precise: +1 to hit"));
        assert!(!says(&lines(|_, _| {}, vec![]), "Precise: +1 to hit"), "no rule, no line");
    }

    /// An Imprecise weapon names its -1 in melee as it does in a volley (the AIG-G2 test's line). RED: only the engine log said it.
    #[test]
    fn an_imprecise_strike_names_its_penalty() {
        let got = lines(|s, _| { s[0].melee[0].imprecise = true; s[0].ctx.v36_rules = true; }, vec![]);
        assert!(says(&got, "Imprecise: -1 to hit"), "{got:?}");
        assert!(!says(&lines(|_, _| {}, vec![]), "Imprecise: -1 to hit"), "no rule, no line");
    }

    /// The defender's melee to-hit penalty names its rule (the table's to-hit note): Evasive, Melee Evasion, a named Boost, and the Stealth
    /// family's alias on a charge past its gate (Changebound here). The dice are the same with and without the line. RED: no to-hit line.
    #[test]
    fn the_defenders_to_hit_penalty_names_its_rule() {
        let evasive = lines(|s, _| s[1].ctx.evasive = true, vec![]);
        assert!(says(&evasive, "To-hit vs Def: Evasive -1 → hits on 5+"), "{evasive:?}");
        assert!(says(&lines(|s, _| s[1].ctx.melee_evasion = true, vec![]), "To-hit vs Def: Melee Evasion -1 → hits on 5+"));
        let boost = lines(|s, _| (s[1].ctx.evasive, s[1].ctx.evasive_alias, s[1].ctx.evasive_alias_name) = (true, true, "Machine-Fog Boost"), vec![]);
        assert!(says(&boost, "To-hit vs Def: Machine-Fog Boost -1 → hits on 5+"), "{boost:?}");
        let alias = |s: &mut [UnitStatic], _: &mut State| {
            let c = &mut s[1].ctx;
            (c.stealth_alias_penalty, c.stealth_alias_name, c.stealth_alias_applies_charged, c.stealth_alias_over_in) = (1, "Changebound", true, 0.0);
        };
        let (alias_lines, alias_rolls) = strike(alias, vec![]);
        assert!(alias_lines.iter().any(|l| l.starts_with("To-hit vs Def: Changebound -1 → hits on ")), "{alias_lines:?}");
        assert!(lines(|_, _| {}, vec![]).iter().all(|l| !l.starts_with("To-hit vs")), "no penalty, no line");
        // lines only: the same alias without its name rolls the same dice
        let (silent, silent_rolls) = strike(|s, st| { alias(s, st); s[1].ctx.stealth_alias_name = ""; }, vec![]);
        assert!(silent.iter().all(|l| !l.starts_with("To-hit vs")), "{silent:?}");
        assert_eq!(alias_rolls, silent_rolls, "the line changes no die");
    }

    /// A weapon's own Unstoppable names itself when it cleared a negative to-hit modifier; with nothing to clear it stays silent. RED: silent.
    #[test]
    fn an_unstoppable_weapon_names_the_cleared_penalty() {
        let un = |evasive: bool| move |s: &mut [UnitStatic], _: &mut State| { s[0].melee[0].unstoppable = true; s[1].ctx.evasive = evasive; };
        assert!(says(&lines(un(true), vec![]), "Unstoppable: negative to-hit modifiers ignored"));
        assert!(!says(&lines(un(false), vec![]), "Unstoppable: negative to-hit modifiers ignored"), "nothing to clear, no line");
    }

    /// An Armor defender names its Defense before the strikes in melee too (the volley's `say_armor`). RED: only the volley said it.
    #[test]
    fn an_armor_defender_names_its_defense_in_melee() {
        let got = lines(|s, _| s[1].ctx.armor_line = 3, vec![]);
        assert_eq!(got.first().map(String::as_str), Some("Def has Armor(3): counts as Defense 3+"), "{got:?}");
        assert!(lines(|_, _| {}, vec![]).iter().all(|l| !l.contains("Armor(")), "no rule, no line");
    }

    /// A Strafing weapon never strikes in melee and says so on its carrier's strike. RED: the weapon is left out silently.
    #[test]
    fn a_strafing_weapon_says_it_does_not_strike_in_melee() {
        let strafe = |s: &mut [UnitStatic], _: &mut State| s[0].strafe_shoot = vec![ShootProfile { name: "Sky-Charges".into(), strafing: true, attacks: 2, count: 1, ..Default::default() }];
        let got = lines(strafe, vec![]);
        assert!(says(&got, "Strafing: Sky-Charges attacks only when Att moves through an enemy unit — it does not strike in melee"), "{got:?}");
        assert!(lines(|_, _| {}, vec![]).iter().all(|l| !l.contains("Strafing")), "no weapon, no line");
    }

    /// The Warding family's charge gate says its verdict under the name the defender carries (Angelic Blessing, Knightborn) on both legs:
    /// charged from over the gate and from within it. RED: the verdict was in the engine log only.
    #[test]
    fn the_warding_gate_names_the_carried_alias() {
        let gated = |name: &'static str| move |s: &mut [UnitStatic], _: &mut State| {
            let c = &mut s[1].ctx;
            (c.regeneration, c.regen_target, c.regen_groups, c.regen_names) = (true, 6, [0, 6, 0, 0], ["", name, "", ""]);
            c.regen_gate_charge_in = 6.0;
        };
        let hits = || vec![vec![4, 4, 4, 4, 4, 4]];
        let far = lines(gated("Angelic Blessing"), hits());
        assert!(far.iter().any(|l| l == "Angelic Blessing (Warding): Def ignores wounds on 6+ (charged from over 6in)"), "{far:?}");
        let knight = lines(gated("Knightborn"), hits());
        assert!(knight.iter().any(|l| l.starts_with("Knightborn (Warding): Def ignores wounds on 6+")), "{knight:?}");
        let near = strike_from(3.0, gated("Knightborn"), hits()).0;
        assert!(near.iter().any(|l| l == "Knightborn (Warding): no 6+ ignore, Def was charged from within 6in"), "{near:?}");
        let plain = lines(gated("Warding"), hits());
        assert!(plain.iter().any(|l| l == "Warding: Def ignores wounds on 6+ (charged from over 6in)"), "{plain:?}");
        assert!(lines(|_, _| {}, vec![vec![4, 4, 4, 4, 4, 4]]).iter().all(|l| !l.contains("ignores wounds on 6+")), "no rule, no line");
    }

    /// A weapon's Thrust names its charge bonus once per weapon, only on the charge (GFF and AoFS). A game recorded below
    /// epoch 199 replays with the log it was recorded with, without this line; the table's battle log has it at every epoch.
    #[test]
    fn a_weapon_thrust_names_its_charge_bonus_once_per_weapon_in_gff_and_aofs() {
        let legs = [CURRENT_RULES_EPOCH, crate::acts::EPOCH_199_MARK_GRANTS - 1, 181];
        for ((system, faction), epoch) in [("gff", "brute_coalitions"), ("aofs", "brute_clans")].into_iter().flat_map(|s| legs.map(|e| (s, e))) {
            let p: Profile = serde_json::from_str(&format!(
                r#"{{"unit_id":"u","name":"Thrusters","quality":4,"defense":4,"tough":1,"wounds_max":[1,1,1],"model_count":3,"base_radius":0.016,"game_system":"{system}","faction_folder":"{faction}","special_rules":[],"item_grants":[],"attached_hero_rules":[],"weapons":[{{"name":"Blade","range":0,"attacks":2,"count":1,"ap":0,"rules":["Thrust"]}}]}}"#
            )).expect("profile");
            let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
            let us = UnitStatic::build_for(&mut reg, &p, epoch);
            assert!(us.melee[0].thrust, "{system}: weapon Thrust stamps");
            let (mut statics, mut st) = two_unit_melee(3, 1, 1);
            statics[0].melee = us.melee.clone();
            statics[0].ctx.rules_epoch = epoch;
            let mut tray = tray_with(vec![]);
            let mut shot = ShootResult::default();
            strike_phase(&statics, &mut st, 0, 1, true, 7.0, Seams { rules_epoch: epoch, ..exact_seams() }, &mut tray, &mut shot, StrikeSet::All, Cover::Recorded(None));
            let tray_lines: Vec<String> = tray.all_lines().into_iter().map(|l| l.text).collect();
            assert_eq!(shot.log.iter().filter(|l| l.as_str() == "Thrust: +1 to hit, AP(+1) on the charge").count(), usize::from(epoch >= crate::acts::EPOCH_199_MARK_GRANTS), "{system} {epoch}: {shot:?}");
            assert_eq!(tray_lines.iter().filter(|l| l.as_str() == "Thrust: +1 to hit, AP(+1) on the charge").count(), 1, "{system} {epoch}: {tray_lines:?}");
            let att = Ctx { quality: 4, rules_epoch: epoch, ..Default::default() };
            let def = Ctx { defense: 4, tough: 1, models: 1, ..Default::default() };
            let mut idle_tray = tray_with(vec![]);
            let idle = crate::dice::resolve_melee_with_tray(&[crate::dice::Shooter { profiles: &statics[0].melee, keep: &[0], attacks: &[2], att: &att, owner: "Att" }], &def, "Def", false, true, false, &mut idle_tray);
            let idle_lines: Vec<String> = idle_tray.all_lines().into_iter().map(|l| l.text).collect();
            assert!(idle.log.iter().chain(idle_lines.iter()).all(|l| !l.contains("Thrust")), "{system}: {idle:?} {idle_lines:?}");
        }
    }

    /// Dodge names itself in the to-hit note when it is the source (GFF and AoFS).
    #[test]
    fn dodge_names_itself_in_the_to_hit_note_in_gff_and_aofs() {
        for (system, faction) in [("gff", "brute_coalitions"), ("aofs", "brute_clans")] {
            let p: Profile = serde_json::from_str(&format!(
                r#"{{"unit_id":"d","name":"Dodger","quality":4,"defense":4,"tough":1,"wounds_max":[1,1,1,1,1],"model_count":5,"base_radius":0.016,"game_system":"{system}","faction_folder":"{faction}","special_rules":["Dodge"],"item_grants":[],"attached_hero_rules":[],"weapons":[]}}"#
            )).expect("profile");
            let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
            let us = UnitStatic::build_for(&mut reg, &p, CURRENT_RULES_EPOCH);
            assert!(us.ctx.dodge, "{system}: Dodge is stamped");
            let (got, _) = strike(|s, _| s[1].ctx = us.ctx, vec![]);
            assert!(says(&got, "To-hit vs Def: Dodge -1 → hits on 5+"), "{system}: {got:?}");
            assert!(got.iter().all(|l| !l.contains("Melee Evasion -1")), "{system}: {got:?}");
        }
    }
