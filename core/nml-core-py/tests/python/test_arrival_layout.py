"""`nml_core.place_arrived_models`: from the arrival-layout epoch an arriving unit stands on the footprint its spot was
checked with (the self-play Ambush arrival, `selfplay._arrive_reserves`); below it, or for another size, the fixed grid."""
import nml_core

ARRIVAL_EPOCH = 114   # acts::PENDING_EPOCH_ARRIVAL_LAYOUT (not exported to Python)
FOOTPRINT = [(-0.06, -0.06), (-0.02, -0.06), (0.02, -0.06), (0.06, -0.06)]


def test_the_arrival_stands_on_its_checked_footprint_from_its_epoch():
    e = ARRIVAL_EPOCH
    now = nml_core.place_arrived_models((0.5, 0.25), 4, FOOTPRINT, e)
    assert [tuple(round(c, 6) for c in m) for m in now] == [(0.44, 0.19), (0.48, 0.19), (0.52, 0.19), (0.56, 0.19)]
    assert nml_core.place_arrived_models((0.5, 0.25), 4, FOOTPRINT, e - 1) == nml_core.place_models((0.5, 0.25), 4)


def test_a_footprint_of_another_size_keeps_the_fixed_grid():
    assert nml_core.place_arrived_models((0.5, 0.25), 5, FOOTPRINT, ARRIVAL_EPOCH) == nml_core.place_models((0.5, 0.25), 5)
