"""The venue value checks fail on frames built to break each one, and pass on a frame that keeps them all."""
import numpy as np

from venue_checks import HALO_LIMIT, board_mask, check, dilate, halo_limit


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


def test_the_halo_limit_follows_the_approved_target_on_its_camera_only():
    assert abs(halo_limit("ruintown", "S2") - 1.1 * 0.01222) < 1e-9
    assert halo_limit("ruintown", "G1") == HALO_LIMIT   # the board's own views have no target: the plain limit
    assert halo_limit("", "S2") == HALO_LIMIT


def test_a_halo_over_the_targets_own_still_fails():
    still, mask = frame()
    still[64:70, 130:190] = (200, 200, 200)   # about 0.6 % of the frame: over the plain limit, under the inn S2 target's 1.3 %
    assert "halo" not in failing_case(still, mask, "S2", "ruintown")
    assert "halo" in failing_case(still, mask, "S2", "deepworks")   # the vault's S2 target shows 0.37 %: 0.6 % fails there
    still[40:70, 100:220] = (200, 200, 200)   # far over the inn target's too
    assert "halo" in failing_case(still, mask, "S2", "ruintown")


def failing_case(still, mask, cam, case):
    return {k for k, r in check(still, mask, cam, case).items() if not r["ok"]}
