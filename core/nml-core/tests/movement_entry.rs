use nml_core::unit::movement_entry;

#[test]
fn charge_inherits_printed_rush_only_for_a_missing_override() {
    for (charge, only, rush, reach, widened) in [
        (None, false, 4, 4, true),
        (None, true, 0, 4, true),
        (Some(0), false, 4, 0, true),
        (Some(0), true, 0, 0, false),
        (Some(-2), true, 0, -2, false),
    ] {
        let entry = movement_entry(-1, 4, charge, only, true, false, false);
        assert_eq!((entry.advance, entry.rush, entry.charge, entry.widened), (-1, rush, reach, widened));
        assert_eq!(entry.rush + entry.charge_extra(), reach);
    }
}

#[test]
fn terrain_and_already_counted_channels_gate_increments() {
    for (near, advance_done, rush_done, expected) in [
        (false, false, false, (0, 0, 0, false)),
        (true, false, true, (1, 0, 0, true)),
        (true, true, false, (0, -2, 0, false)),
        (true, true, true, (0, 0, 0, false)),
    ] {
        let entry = movement_entry(1, -2, Some(0), false, near, advance_done, rush_done);
        assert_eq!((entry.advance, entry.rush, entry.charge, entry.widened), expected);
    }
}
