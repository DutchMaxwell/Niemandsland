"""The venue value checks fail on frames built to break each one, and pass on a frame that keeps them all."""
import numpy as np

import json
import os

import venue_checks
from venue_checks import board_mask, check, dilate


def frame(room=(60, 50, 40)):
    """A 200 x 320 frame: a board square of luma ~100 with grey detail in a uniform warm room, and its mask."""
    still = np.zeros((200, 320, 3), np.uint8)
    still[:] = room
    still[0:4, :] = (12, 10, 8)      # a dark strip: the room's own shadow
    still[170:200, :] = (110, 90, 70)   # a lit band: the room's own legible highlight (no halo: far from the board)
    mask = np.zeros((200, 320), bool)
    mask[70:130, 130:190] = True
    still[mask] = (100, 100, 100)
    still[70:100, 130:190] = (130, 130, 130)
    return still, mask


def failing(still, mask, cam="S1"):
    return {k for k, r in check(still, mask, cam).items() if not r["ok"]}


def test_a_dark_room_round_a_bright_board_passes():
    still, mask = frame()
    assert failing(still, mask) == set()


def test_a_room_as_bright_as_the_board_fails_the_ratio():
    still, mask = frame(room=(110, 110, 110))
    assert "ratio" in failing(still, mask)


def test_the_ratio_is_judged_on_the_acceptance_cameras_only():
    still, mask = frame(room=(110, 110, 110))
    assert "ratio" not in failing(still, mask, cam="G3")


def test_glare_fails():
    still, mask = frame()
    still[5:30, 5:60] = (250, 250, 250)
    assert "glare" in failing(still, mask)


def test_crushed_blacks_fail():
    still, mask = frame()
    still[4:60, :] = (0, 0, 0)
    assert "crush" in failing(still, mask)


def test_an_illegible_room_fails():
    still, mask = frame(room=(25, 22, 18))
    still[170:200, :] = (25, 22, 18)
    assert "legible" in failing(still, mask)


def test_a_bright_halo_round_the_board_fails():
    still, mask = frame()
    still[64:70, 130:190] = (200, 200, 200)
    assert "halo" in failing(still, mask)


def test_a_board_colour_in_the_room_fails():
    still, mask = frame()
    still[150:180, 10:60] = (214, 170, 40)
    assert "colour" in failing(still, mask)


def test_the_mask_is_where_the_pair_agrees():
    black = np.zeros((4, 4, 3), np.uint8)
    white = np.full((4, 4, 3), 255, np.uint8)
    black[1, 1] = white[1, 1] = (90, 80, 70)
    assert board_mask(black, white).sum() == 1 and board_mask(black, white)[1, 1]


def test_dilate_grows_by_the_radius():
    m = np.zeros((9, 9), bool)
    m[4, 4] = True
    assert dilate(m, 2).sum() == 25


def test_the_boards_steam_is_board_not_room():
    black = np.zeros((4, 4, 3), np.uint8)
    white = np.full((4, 4, 3), 255, np.uint8)
    black[2, 2], white[2, 2] = (80, 80, 80), (220, 220, 220)   # a translucent puff: the background shows through by about half
    assert board_mask(black, white)[2, 2] and board_mask(black, white).sum() == 1


def test_a_bright_room_next_to_the_boards_steam_still_fails_the_halo():
    still, mask = frame()
    black = np.where(mask[..., None], still, 0).astype(np.uint8)
    white = np.where(mask[..., None], still, 255).astype(np.uint8)
    black[60:70, 140:180], white[60:70, 140:180] = (90, 90, 90), (200, 200, 200)   # steam over the board's edge: board
    still[60:70, 140:180] = (240, 240, 240)
    assert "halo" not in failing(still, board_mask(black, white))
    still[52:60, 140:190] = (200, 200, 200)   # a lit room surface right beside it: still the room's, still a halo
    assert "halo" in failing(still, board_mask(black, white))



def _capture(tmp_path, still, mask, name="ruintown_S2_high.png"):
    """A capture folder as table_setting_capture.gd writes it (the still, its venue-hidden pair, the manifest), run through the checks'
    own entry point; the images are served from memory (no Pillow on the test runners), the files only stand where main() looks."""
    images = {name: still, name.replace(".png", "_maskK.png"): np.where(mask[..., None], still, 0).astype(np.uint8),
              name.replace(".png", "_maskW.png"): np.where(mask[..., None], still, 255).astype(np.uint8)}
    for file_name in images:
        (tmp_path / file_name).write_bytes(b"")
    (tmp_path / "manifest.json").write_text(json.dumps({"stills": [name]}))
    loader = venue_checks._load
    venue_checks._load = lambda path: images[os.path.basename(path)]
    try:
        venue_checks.main([str(tmp_path)])
    finally:
        venue_checks._load = loader
    return json.loads((tmp_path / "checks.json").read_text())[name]["halo"]["ok"]


def test_a_halo_far_over_the_inns_own_target_still_fails(tmp_path):
    still, mask = frame()
    still[30:70, 100:220] = (200, 200, 200)   # a lit room surface along the board: about 7 % of the frame, over the inn S2 target's 1.2 %
    assert not _capture(tmp_path, still, mask)


def test_a_halo_like_the_inns_approved_s2_passes_there(tmp_path):
    still, mask = frame()
    still[64:70, 130:190] = (200, 200, 200)   # about 0.6 % of the frame: over the plain 0.2 %, under the inn S2 target's 1.2 %
    assert _capture(tmp_path, still, mask)


def test_the_same_halo_fails_where_the_target_is_strict(tmp_path):
    still, mask = frame()
    still[64:70, 130:190] = (200, 200, 200)   # the vault's S2 target shows 0.37 %: 0.6 % fails there, and on the board's own view
    assert not _capture(tmp_path, still, mask, "deepworks_S2_high.png")
    assert not _capture(tmp_path, still, mask, "ruintown_G1_high.png")


def test_g7_is_s2s_low_view_and_takes_its_target():
    assert venue_checks.halo_limit("ruintown", "G7") == venue_checks.halo_limit("ruintown", "S2")
    assert venue_checks.halo_limit("ruintown", "G1") == venue_checks.HALO_LIMIT


def test_crush_and_legible_are_never_stricter_than_the_approved_look():
    assert venue_checks.floor_limit("ruintown", "S3", "crush", 6.0) == 0.9 * 0.4
    assert venue_checks.floor_limit("deepworks", "S3", "crush", 6.0) == 6.0   # the vault's S3 target passes the plain limit: it stays
    assert abs(venue_checks.floor_limit("ruintown", "S3", "legible", 55.0) - 0.9 * 48.5) < 1e-9
    assert venue_checks.floor_limit("ruintown", "G1", "legible", 55.0) == 55.0
