//! Mission reserves (Attack & Defend D8a, Last Stand D11a): the arrival die, the reserves a side loses with
//! nothing on the table, and the one recycled copy of a destroyed unit. The table asks these through the door.

use crate::deployment::{mission_arrivals, mission_recycle_due, mission_reserves_lost};

#[test]
fn a_held_unit_arrives_on_the_target_or_more_and_never_before_the_first_round() {
    assert_eq!(mission_arrivals(&[3, 4, 6], 2, 2, 4), vec![false, true, true], "4+ from round 2");
    assert_eq!(mission_arrivals(&[6, 6], 1, 2, 4), vec![false, false], "round 1 is before from_round");
    assert!(mission_arrivals(&[], 3, 2, 4).is_empty(), "nothing held, nothing rolls");
}

#[test]
fn reserves_are_lost_only_with_nothing_on_the_table_in_a_recycle_mission() {
    assert!(mission_reserves_lost(true, 2, 2, 0, 3));
    assert!(!mission_reserves_lost(true, 2, 2, 1, 3), "one unit standing keeps them");
    assert!(!mission_reserves_lost(true, 1, 2, 0, 3), "before from_round");
    assert!(!mission_reserves_lost(false, 2, 2, 0, 3), "not a recycle mission");
    assert!(!mission_reserves_lost(true, 2, 2, 0, 0), "nothing held");
}

#[test]
fn a_destroyed_unit_comes_back_once() {
    assert!(mission_recycle_due(true, true, false, false, false));
    assert!(!mission_recycle_due(true, true, true, false, false), "the copy's own destruction is final");
    assert!(!mission_recycle_due(true, true, false, true, false), "a held reserve is not destroyed on the table");
    assert!(!mission_recycle_due(true, true, false, false, true), "one copy per unit");
    assert!(!mission_recycle_due(true, false, false, false, false), "the side is not covered");
    assert!(!mission_recycle_due(false, true, false, false, false), "not a recycle mission");
}

mod round_and_judge {
    //! D8a/D11a door (D7-M): who a mission reserve rule covers, the round start of its reserves and the human placement
    //! judge — the table's filters, frozen at parity (KNOWN DEVIATIONS Q1-Q3 pinned as they stand).
    use crate::deployment::{
        mission_arrivals_open, mission_reserve_judge, mission_reserve_round, mission_reserve_sides, GateBreak,
        MissionReserveRule, Occupied, PlacedReserve, ReserveBreak,
    };
    use crate::objectives::Zone;

    fn rule(who: &str, recycle: bool) -> MissionReserveRule {
        MissionReserveRule { who: who.into(), recycle, ..MissionReserveRule::default() }
    }

    #[test]
    fn the_rule_covers_both_sides_or_the_named_role_attacker_first() {
        assert_eq!(mission_reserve_sides(&rule("both", false), 2, 1), vec![2, 1]);
        assert_eq!(mission_reserve_sides(&rule("attacker", true), 2, 1), vec![2]);
        assert_eq!(mission_reserve_sides(&rule("defender", false), 2, 1), vec![1]);
        assert!(mission_reserve_sides(&rule("nobody", false), 2, 1).is_empty());
        let d = MissionReserveRule::default();
        assert_eq!((d.who.as_str(), d.recycle, d.arrive_on, d.from_round), ("both", false, 4, 2), "the table's defaults");
    }

    #[test]
    fn held_units_roll_from_the_second_round_and_dead_ones_never() {
        // [side, alive, mission, held]
        let units = [(1, true, true, true), (1, false, true, true), (1, true, false, false), (2, true, true, true),
            (1, true, true, false)];
        let r1 = mission_reserve_round(&rule("both", false), 1, 2, &units, 1);
        assert_eq!(r1[0].held, vec![0], "a dead reserve is not held");
        assert_eq!(r1[0].on_table, 2, "the landed mission unit and the plain unit stand");
        assert!(r1.iter().all(|s| s.rolls.is_empty()), "round 1 rolls nothing");
        assert!(!mission_arrivals_open(&rule("both", false), 1));
        let r2 = mission_reserve_round(&rule("both", false), 1, 2, &units, 2);
        assert_eq!((r2[0].slot, r2[0].rolls.clone(), r2[1].slot, r2[1].rolls.clone()), (1, vec![0], 2, vec![3]));
        assert!(mission_arrivals_open(&rule("both", false), 2));
    }

    #[test]
    fn last_stand_loses_the_reserves_with_nothing_on_the_table_and_they_do_not_roll() {
        let units = [(1, true, true, true), (1, false, false, false), (2, true, false, false)];
        let s = &mission_reserve_round(&rule("attacker", true), 1, 2, &units, 2)[0];
        assert_eq!((s.slot, s.on_table, s.lost, s.lost_units.clone()), (1, 0, true, vec![0]));
        assert!(s.rolls.is_empty(), "lost reserves roll no die");
        assert!(!mission_reserve_round(&rule("attacker", true), 1, 2, &units, 1)[0].lost, "before from_round");
        assert!(!mission_reserve_round(&rule("attacker", false), 1, 2, &units, 2)[0].lost, "no recycle, no loss");
    }

    #[test]
    fn a_held_ambush_reserve_is_not_on_the_table() {
        // Last Stand: "no units on the table" - a plain Ambush reserve still held off the table does not keep the
        // mission reserves (lead ruling 10.12. Q1, book literal); a unit standing on the table still does
        let units = [(1, true, true, true), (1, true, false, true)];
        let s = &mission_reserve_round(&rule("attacker", true), 1, 2, &units, 3)[0];
        assert_eq!((s.on_table, s.lost, s.held.clone(), s.rolls.clone()), (0, true, vec![0], vec![]));
        // "any remaining reserves are destroyed": the held Ambush unit goes with the mission reserve (ruling 10.12.)
        assert_eq!(s.lost_units, vec![0, 1]);
        // reserves are reserves: Ambush units alone, nothing on the table, are lost too
        let only_ambush = [(1, true, false, true), (1, false, false, false)];
        let s = &mission_reserve_round(&rule("attacker", true), 1, 2, &only_ambush, 2)[0];
        assert_eq!((s.lost, s.lost_units.clone(), s.held.clone()), (true, vec![0], vec![]));
        let standing = [(1, true, true, true), (1, true, false, true), (1, true, false, false)];
        let s = &mission_reserve_round(&rule("attacker", true), 1, 2, &standing, 3)[0];
        assert_eq!((s.on_table, s.lost, s.rolls.clone()), (1, false, vec![0]));
        assert!(s.lost_units.is_empty());
    }

    fn placed(mission: bool, x: f64, z: f64) -> PlacedReserve {
        PlacedReserve { mission, centre: (x, z), models: vec![Occupied { pos: (x, z), radius: 0.0125 }] }
    }

    #[test]
    fn the_judge_reads_the_zone_by_the_centre_then_the_gates() {
        let zones = [Zone::Disc { c: [0.0, 0.0], r: 10.0 }];
        let inch = crate::IN2M;
        let enemy = [Occupied { pos: (0.0, 20.0 * inch), radius: 0.0125 }];
        let marker = [(-3.0 * inch, 0.0)];
        assert_eq!(mission_reserve_judge(&zones, 12.0, 12.0, &[placed(true, 11.0 * inch, 0.0)], &enemy, &marker),
            Some((0, ReserveBreak::Zone)));
        assert_eq!(mission_reserve_judge(&zones, 12.0, 0.0, &[placed(true, 0.0, 9.0 * inch)], &enemy, &marker),
            Some((0, ReserveBreak::Gate(GateBreak::FromEnemy(12.0)))));
        assert_eq!(mission_reserve_judge(&zones, 0.0, 12.0, &[placed(true, 0.0, 9.0 * inch)], &enemy, &marker),
            Some((0, ReserveBreak::Gate(GateBreak::FromMarker(12.0)))));
        assert_eq!(mission_reserve_judge(&zones, 0.0, 0.0, &[placed(true, 0.0, 9.0 * inch)], &enemy, &marker), None);
        // a unit that is no mission reserve is not judged; the first mission reserve that breaks is named
        let both = [placed(false, 50.0, 50.0), placed(true, 0.0, 0.0), placed(true, 30.0, 0.0)];
        assert_eq!(mission_reserve_judge(&zones, 0.0, 0.0, &both, &enemy, &marker), Some((2, ReserveBreak::Zone)));
        // KNOWN DEVIATION Q3: the centre stands inside, the base hangs out -> no break (the AI placer reads the base)
        let edge = PlacedReserve { mission: true, centre: (9.99 * inch, 0.0), models: vec![Occupied { pos: (9.99 * inch, 0.0), radius: 0.5 }] };
        assert_eq!(mission_reserve_judge(&zones, 0.0, 0.0, &[edge], &enemy, &marker), None);
    }
}
