use super::*;

    // --- Wave 4 "Boost bases 2" family (rules-wave4-boostbases2, epoch 7) ---
    //
    // One test per ported name, through the REAL registry (each name's own
    // (system, faction) block, the folder its book prints). The three Boost
    // AURAS that grant these bases already read core-live; this family ports
    // the GRANTED BASES, so an aura grant lands on a live handler instead of
    // a name the core never reads. Every spelling is stated BY NAME by
    // `build_for`'s epoch-7 arms (the frozen `EPOCH_7_TABLE_RULES`); the
    // epoch literals here are 7/6, never `CURRENT_RULES_EPOCH`, so a wave-5
    // bump cannot re-date what these assertions mean.

    /// The family's carrier template: one rifle and one blade, so both stamped
    /// arrays are non-empty. `boostbases2_unit` swaps in the faction whose
    /// block fields the name and the rules the carrier prints.
    const BOOSTBASES2_HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{
      "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
        "defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
        "base_radius":0.016,"game_system":"aof","faction_folder":"robot_legions",
        "special_rules":[],"item_grants":[],
        "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
        "weapons":[{"name":"Rifle","range":24,"attacks":2,"count":1,"ap":0,"rules":[]},
          {"name":"Blade","range":0,"attacks":1,"count":1,"ap":0,"rules":[]}]}}}"#;

    /// The REAL `build_for` product of a carrier printing `rules` in
    /// `aof/<faction>`, read at `epoch`.
    fn boostbases2_unit(faction: &str, rules: &[&str], epoch: u32) -> UnitStatic {
        let printed =
            rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",");
        let tpl = BOOSTBASES2_HEADER
            .replace(
                "\"faction_folder\":\"robot_legions\"",
                &format!("\"faction_folder\":\"{faction}\""),
            )
            .replace("\"special_rules\":[]", &format!("\"special_rules\":[{printed}]"));
        let header = read_act_header(&tpl).expect("BOOSTBASES2_HEADER parses");
        let mut reg = Registries::new(&repo_root());
        let p = header.profiles.get("carrier").expect("carrier");
        UnitStatic::build_for(&mut reg, p, epoch)
    }

    /// One 64-attack rifle volley by `us` at centre distance `dist_in`,
    /// against a plain Defense-5 target — the seam the widened Bane window
    /// rides (the DEFENDER re-rolls its successful saves).
    fn bane_volley(us: &UnitStatic, dist_in: f64) -> crate::dice::ShootResult {
        let profiles = [us.shoot[0].clone()];
        let att = Ctx { quality: 4, ..Default::default() };
        let def = Ctx { defense: 5, models: 1, tough: 1, ..Default::default() };
        let strikers = [crate::dice::Shooter {
            profiles: &profiles, keep: &[0], attacks: &[64], att: &att, owner: "att",
        }];
        let mut tray = crate::dice::Tray::seeded(27);
        crate::dice::resolve_volley_with_tray(
            &strikers, &def, "Target", dist_in, dist_in, true, false, false, false, &mut tray,
        )
    }

    /// One 64-attack rifle volley AT `us` at centre distance `dist_in` — the
    /// seam the unconditional -1 to hit rides (the carrier is the DEFENDER).
    fn incoming_volley(us: &UnitStatic, dist_in: f64) -> crate::dice::ShootResult {
        let profiles = [us.shoot[0].clone()];
        let att = Ctx { quality: 4, ..Default::default() };
        let strikers = [crate::dice::Shooter {
            profiles: &profiles, keep: &[0], attacks: &[64], att: &att, owner: "att",
        }];
        let mut tray = crate::dice::Tray::seeded(27);
        crate::dice::resolve_volley_with_tray(
            &strikers, &us.ctx, "Target", dist_in, dist_in, false, false, false, false, &mut tray,
        )
    }

    /// "Bestial Boost" (aof/beastmen): the Bane family's WIDENED save re-roll
    /// window — the entry's own `reroll_save_low: 5` + `over_in: 9`, behind
    /// its `upgrades` coupling ("If this model has Bestial"). Past 9" the
    /// defender's successful unmodified 5s re-roll too, not just its 6s, and
    /// the firing names itself (rules-must-log). PRESENT at 7, ABSENT at 6
    /// (the base "Bestial" alias itself banes at every epoch — only the
    /// WIDENED window is epoch-7 born), and exactly 9" is not "over".
    #[test]
    fn enhanced_bestial_widens_the_bane_window_over_nine_inches_at_epoch_7() {
        let us = boostbases2_unit("beastmen", &["Bestial", "Enhanced Bestial"], 7);
        assert!(us.shoot[0].bane, "the base alias banes at every epoch");
        let on = bane_volley(&us, 12.0);
        let saves = &on.rolls[1];
        assert_eq!(saves.kind, "defense", "rolls[1] is the save batch");
        let fives = saves.faces.iter().filter(|&&f| f == 5).count();
        let sixes = saves.faces.iter().filter(|&&f| f == 6).count();
        assert!(fives > 0 && sixes > 0, "this seed must land both faces or the test is blind");
        assert_eq!(
            on.rolls[2].count as usize,
            fives + sixes,
            "epoch 7, 12\": every successful 5-6 re-rolls (the widened window)"
        );
        assert!(
            on.log.iter().any(|l| l.contains("Enhanced Bestial")),
            "rules-must-log: the widened window names itself (RED before the fix)"
        );

        // Exactly 9" is not "over": the base 6s-only window.
        let at9 = bane_volley(&us, 9.0);
        assert_eq!(
            at9.rolls[2].count as usize,
            at9.rolls[1].faces.iter().filter(|&&f| f == 6).count(),
            "exactly 9\" stays shut"
        );

        // Epoch 6: the record predates this wave — the base 6s-only window.
        let us6 = boostbases2_unit("beastmen", &["Bestial", "Enhanced Bestial"], 6);
        let off = bane_volley(&us6, 12.0);
        assert_eq!(off.rolls[2].count as usize, sixes, "epoch 6: the base window, byte-exact");
        assert!(
            !off.log.iter().any(|l| l.contains("Enhanced Bestial")),
            "epoch 6: the widened window is not born yet"
        );

        // Without the Boost the base carrier keeps the 6s-only window.
        let base = boostbases2_unit("beastmen", &["Bestial"], 7);
        let without = bane_volley(&base, 12.0);
        assert_eq!(without.rolls[2].count as usize, sixes, "no Boost: only the 6s re-roll");
        assert!(
            !without.log.iter().any(|l| l.contains("Enhanced Bestial")),
            "no widened window fired, nothing logs"
        );
    }

    /// "Empyrean Spirit Boost" (aof/ghostly_undead): the printed unconditional
    /// form of Empyrean Spirit's own -1 ("enemies attacking them always get -1
    /// to hit … instead of only over 9\" away"). It folds into the evasive
    /// flag (any range) and the base entry's conditional Stealth alias leg
    /// stands down, so the two never stack. PRESENT at 7, ABSENT at 6 (the
    /// alias leg keeps its over-9" gate, byte-exact).
    #[test]
    fn enhanced_empyrean_spirit_makes_the_minus_one_unconditional_at_epoch_7() {
        let on = boostbases2_unit("ghostly_undead", &["Empyrean Spirit", "Enhanced Empyrean Spirit"], 7);
        assert!(on.ctx.evasive, "epoch 7: the Boost folds into evasive (RED before the fix)");
        assert_eq!(
            on.ctx.stealth_alias_penalty, 0,
            "the base entry's conditional alias leg stands down (never stacks)"
        );

        let off = boostbases2_unit("ghostly_undead", &["Empyrean Spirit", "Enhanced Empyrean Spirit"], 6);
        assert!(!off.ctx.evasive, "epoch 6: pre-port records stay inert");
        assert_eq!(
            off.ctx.stealth_alias_penalty, 1,
            "epoch 6: the base alias leg keeps its over-9\" gate, byte-exact"
        );

        // The volley 6" out (inside the base alias gate): the -1 lands anyway.
        let shot = incoming_volley(&on, 6.0);
        assert_eq!(
            shot.rolls[0].target, 5,
            "epoch 7, 6\": the always -1 (4+ minus 1 = 5+) (RED before the fix)"
        );
        assert!(
            shot.log.iter().any(|l| l.contains("Enhanced Empyrean Spirit")),
            "rules-must-log: the Boost names itself at the volley seam"
        );

        // Without the Boost the conditional leg stays shut inside 9".
        let base = boostbases2_unit("ghostly_undead", &["Empyrean Spirit"], 7);
        let base_shot = incoming_volley(&base, 6.0);
        assert_eq!(
            base_shot.rolls[0].target, 4,
            "without the Boost the conditional alias stays shut inside 9\""
        );
        assert!(
            !base_shot.log.iter().any(|l| l.contains("Enhanced Empyrean Spirit")),
            "nothing fired, nothing logs"
        );
    }

    /// "Wave-Step Boost" (aof/deep_sea_elves): the placement rolls 2d3 instead
    /// of the base entry's single die, behind its own `upgrades` coupling
    /// ("If this model has Wave-Step"). The core's own per-entry read of the
    /// entry's `place_die` — `bounding_dice_count`, which the table asks — is the
    /// evidence-only `bounding` shape (PR #653): the placement itself reaches
    /// this core precomputed through the RECORDED `bounding_d3` faces. 0 at
    /// epoch 6, 0 without the Boost, 0 without the base.
    #[test]
    fn enhanced_wave_step_reads_its_own_two_dice_placement_at_epoch_7() {
        assert_eq!(
            boostbases2_unit("deep_sea_elves", &["Wave-Step", "Enhanced Wave-Step"], 7).bounding_dice,
            2,
            "epoch 7: the entry's own place_die \"2d3\" (RED before the fix)"
        );
        assert_eq!(
            boostbases2_unit("deep_sea_elves", &["Wave-Step", "Enhanced Wave-Step"], 6).bounding_dice,
            0,
            "epoch 6: pre-port records read the base single die"
        );
        assert_eq!(
            boostbases2_unit("deep_sea_elves", &["Wave-Step"], 7).bounding_dice,
            0,
            "no Boost, no second die"
        );
        assert_eq!(
            boostbases2_unit("deep_sea_elves", &["Enhanced Wave-Step"], 7).bounding_dice,
            0,
            "the `upgrades` coupling: the Boost alone is not carried"
        );
    }

    /// The corpus floor, in one place: a record stamped BELOW
    /// `EPOCH_7_TABLE_RULES` sees none of this wave's three bases — the exact
    /// reading it had before the wave existed.
    #[test]
    fn an_epoch_six_record_sees_none_of_the_three_wave_four_boosts() {
        let bane = boostbases2_unit("beastmen", &["Bestial", "Enhanced Bestial"], 6);
        assert_eq!(bane.shoot[0].bane_low, 0, "epoch 6: the base 6s-only window");
        assert_eq!(bane.shoot[0].bane_rule, "", "epoch 6: nothing to name");
        let spirit =
            boostbases2_unit("ghostly_undead", &["Empyrean Spirit", "Enhanced Empyrean Spirit"], 6);
        assert!(!spirit.ctx.evasive, "epoch 6: the -1 keeps its over-9\" gate");
        assert_eq!(spirit.ctx.evasive_alias_name, "", "epoch 6: nothing to name");
        assert_eq!(
            boostbases2_unit("deep_sea_elves", &["Wave-Step", "Enhanced Wave-Step"], 6).bounding_dice,
            0,
            "epoch 6: the base single-die placement"
        );
    }

    /// `bounding_dice_count`, the one parse the table asks through `NmlCore.bounding_dice` (its rings, the capture's
    /// worst-case reach, the AI's own roll): `dice_count` (GF / GFF), else the head of an "NdM" `place_die` (AoF, any
    /// case), else one die; a zero count or no params keep the single die.
    #[test]
    fn bounding_dice_count_reads_both_registry_shapes() {
        let entry = |params: serde_json::Value| crate::rules::Entry { primitive: None, params, since_epoch: None, next: None };
        for (params, want) in [
            (serde_json::json!({"dice_count": 2}), 2),
            (serde_json::json!({"place_die": "2d3"}), 2),
            (serde_json::json!({"place_die": "2D3"}), 2),
            (serde_json::json!({"place_d3_plus": 1}), 1),
            (serde_json::json!({}), 1),
            (serde_json::json!({"dice_count": 0}), 1),
            (serde_json::Value::Null, 1),
        ] {
            assert_eq!(crate::unit::bounding_dice_count(&entry(params.clone())), want, "{params}");
        }
    }

    /// `action_gate`, the hold-only and Cumbersome limits the table's AI asks through `NmlCore.action_gate`:
    /// Immobile always holds (and shoots when it can), Artillery holds only below rules 3.6, a Cumbersome unit keeps
    /// an Advance without its shot and any other move becomes a Hold; the hold-only limit is skipped without
    /// `with_hold`, and a Hold is never cut.
    #[test]
    fn action_gate_applies_hold_only_and_cumbersome() {
        use crate::sim::{ADVANCE, CHARGE, HOLD, RUSH};
        let gate_shaken = |rules: &[&str], epoch: u32, action: i64, shoot: bool, with_hold: bool, shaken: bool| {
            let printed = rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",");
            let tpl = BOOSTBASES2_HEADER.replace("\"special_rules\":[]", &format!("\"special_rules\":[{printed}]"));
            let header = read_act_header(&tpl).expect("BOOSTBASES2_HEADER parses");
            let mut reg = Registries::new(&repo_root());
            reg.set_rules_epoch(epoch);
            let g = crate::unit::action_gate(&mut reg, header.profiles.get("carrier").expect("carrier"), epoch, action,
                shoot, true, with_hold, shaken);
            (g.action, g.shoot, g.rule)
        };
        let gate = |rules: &[&str], epoch: u32, action: i64, shoot: bool, with_hold: bool| gate_shaken(rules, epoch,
            action, shoot, with_hold, false);
        let v36 = crate::acts::EPOCH_73_V36;
        assert_eq!(gate(&["Immobile"], v36, RUSH, false, true), (HOLD, true, "Immobile".to_string()));
        assert_eq!(gate(&["Immobile"], v36, RUSH, false, false), (RUSH, false, String::new()), "no hold-only asked");
        assert_eq!(gate(&["Artillery"], v36 - 1, CHARGE, false, true), (HOLD, true, "Artillery".to_string()));
        assert_eq!(gate(&["Artillery"], v36, CHARGE, false, true), (CHARGE, false, String::new()), "3.6 Artillery moves");
        assert_eq!(gate(&["Cumbersome"], v36, ADVANCE, true, true), (ADVANCE, false, "Cumbersome".to_string()));
        assert_eq!(gate(&["Cumbersome"], v36, RUSH, false, true), (HOLD, true, "Cumbersome".to_string()));
        assert_eq!(gate(&["Cumbersome"], v36, HOLD, true, true), (HOLD, true, String::new()), "a Hold is never cut");
        assert_eq!(gate(&["Cumbersome"], v36 - 1, RUSH, true, true), (RUSH, true, String::new()), "before rules 3.6");
        assert_eq!(gate(&["Fearless"], v36, CHARGE, true, true), (CHARGE, true, String::new()));
        // GF 3.6.1 pp. 1–2 Aircraft: Advance only, even Shaken; a Shaken one stays idle and keeps no shot.
        let air = |shaken| gate_shaken(&["Aircraft", "Cumbersome"], v36, RUSH, true, false, shaken);
        assert_eq!(air(false), (ADVANCE, true, "Aircraft".to_string()), "a ready Aircraft may fire");
        assert_eq!(air(true), (ADVANCE, false, "Aircraft".to_string()), "a Shaken Aircraft holds its fire");
        assert_eq!(gate_shaken(&["Fearless"], v36, CHARGE, true, true, true), (CHARGE, true, String::new()));
    }

    /// `bounding_place_pick` + `bounding_roll`, the pair the table's AI asks through `NmlCore.bounding_roll`: the longest
    /// family member is picked (Enhanced Wave-Step's 2D3 over Wave-Step's D3), and the dice are one `randi_range(1, 3)`
    /// each on the caller's own stream, which ends exactly where the table's per-die draws left it.
    #[test]
    fn bounding_roll_picks_the_longest_member_and_draws_one_d3_per_die() {
        let pick = |rules: &[&str]| {
            let printed = rules.iter().map(|r| format!("\"{r}\"")).collect::<Vec<_>>().join(",");
            let tpl = BOOSTBASES2_HEADER
                .replace("\"faction_folder\":\"robot_legions\"", "\"faction_folder\":\"deep_sea_elves\"")
                .replace("\"special_rules\":[]", &format!("\"special_rules\":[{printed}]"));
            let header = read_act_header(&tpl).expect("BOOSTBASES2_HEADER parses");
            let mut reg = Registries::new(&repo_root());
            crate::unit::bounding_place_pick(&mut reg, header.profiles.get("carrier").expect("carrier"))
        };
        let both = pick(&["Wave-Step", "Enhanced Wave-Step"]).expect("a member");
        assert_eq!((both.name.as_str(), both.dice), ("Enhanced Wave-Step", 2), "the 2D3 upgrade wins");
        let base = pick(&["Wave-Step"]).expect("a member");
        assert_eq!((base.name.as_str(), base.dice), ("Wave-Step", 1));
        assert!(pick(&[]).is_none(), "no family rule, no roll");
        for seed in [7i64, 27, 1234] {
            let mut door = crate::rng::GodotRng::new(seed);
            let mut table = crate::rng::GodotRng::new(seed);
            let faces = crate::unit::bounding_roll(&both, &mut door);
            let want: Vec<i64> = (0..2).map(|_| table.randi_range(1, 3)).collect();
            assert_eq!(faces, want, "seed {seed}: the same two draws");
            assert_eq!(door.state_i64(), table.state_i64(), "seed {seed}: the stream ends where the table's did");
        }
    }
