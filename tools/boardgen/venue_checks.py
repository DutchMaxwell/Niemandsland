#!/usr/bin/env python3
"""venue_checks.py CAPTURE_DIR [--case CASE] [--target CAM=IMAGE ...] [--sheet OUT.jpg]: the value checks of a venue capture
(openspec/changes/small-tables-in-venues, design "Value"): the board reads first, the room stays darker round it.

CAPTURE_DIR is a `table_setting_capture.gd ... cams=venue mask=1` run: every still <case>_<cam>_<preset>.png has a pair
<...>_maskK.png / _maskW.png with the venue hidden over a black and a white background; where the board covers the background (the
pair agrees, or a translucent puff of the board's steam) the pixel is the board's (board, trays, models), everywhere else the venue's. Per still it reports and checks:
  ratio   room median luma / board median luma in 0.40-0.65 (S1, S2, S3 only)
  glare   room pixels above luma 235 <= 0.3 % of the frame
  crush   room p5 >= 6;  legible: room p90 >= 55
  halo    within 6 % of the frame height round the board, room pixels brighter than the board's p75 <= 0.2 % of the frame, or
          on an acceptance camera <= 1.1 x what the approved target itself shows there (HALO_TARGET: the targets light the
          table round the board, the windows and the inn's hearth behind it; a limit stricter than the approved look is wrong)
  colour  room pixels near a board signature colour (hazard yellow, marker red, zone blue, container blue-grey) <= 0.2 %
Writes CAPTURE_DIR/checks.json; exit 1 when a check fails. --sheet puts each S1 / S2 / S3 still beside its --target image.
The checks run on numpy arrays (testable without images); Pillow is needed only to read the stills and write the sheet."""
import argparse
import json
import os
import sys

import numpy as np

SIGNATURE = {"hazard_yellow": (214, 170, 40), "marker_red": (190, 40, 35), "zone_blue": (60, 110, 190), "container_blue_grey": (98, 112, 126)}
SIGNATURE_DISTANCE = 28.0
RATIO_CAMS = ("S1", "S2", "S3")
HALO_LIMIT = 0.002
## The halo of the approved concept targets (openspec/changes/small-tables-in-venues design, the acceptance set), measured with this
## check on each target at 1920 x 1080 with a hand-traced board mask (board, models and both trays; the targets have no mask pair).
## Per case and acceptance camera the limit is max(HALO_LIMIT, 1.1 x the target's); the board's own views (G*) keep HALO_LIMIT.
HALO_TARGET = {("deepworks", "S1"): 0.02124, ("deepworks", "S2"): 0.00370, ("deepworks", "S3"): 0.00503,
               ("ruintown", "S1"): 0.01339, ("ruintown", "S2"): 0.01222, ("ruintown", "S3"): 0.00461}


def halo_limit(case, cam):
    """The halo limit of camera `cam` in case `case`: never stricter than the approved target's own halo there."""
    return max(HALO_LIMIT, 1.1 * HALO_TARGET.get((case, cam), 0.0))


def luma(rgb):
    """Rec. 709 luma of 8-bit sRGB values, 0-255."""
    rgb = rgb.astype(np.float32)
    return 0.2126 * rgb[..., 0] + 0.7152 * rgb[..., 1] + 0.0722 * rgb[..., 2]


MIN_COVER = 0.15   # a board pixel covers at least this much of the background (steam, smoke, sparks are the board's too)


def board_mask(over_black, over_white, min_cover=MIN_COVER, tolerance=6):
    """True where the board covers the background: opaque (the pair agrees) or partly, as a translucent puff of the board's steam.
    The background shows through a pixel by its white - black difference against the bare background's (the frame's p99: the exposure
    and the town's mist keep the two backgrounds from 0 and 255); where the pair barely differs at all, the pixel is the board's."""
    diff = (over_white.astype(np.int16) - over_black.astype(np.int16)).max(axis=-1)
    full = max(float(np.percentile(diff, 99)), tolerance + 1.0)
    return (diff <= tolerance) | (diff / full <= 1.0 - min_cover)


def dilate(mask, radius):
    """Square dilation by `radius` pixels (separable running maximum via cumulative sums)."""
    out = mask
    for axis in (0, 1):
        m = np.moveaxis(out, axis, 0).astype(np.int32)
        c = np.concatenate([np.zeros((1,) + m.shape[1:], np.int32), np.cumsum(m, axis=0)])
        n = m.shape[0]
        lo = np.clip(np.arange(n) - radius, 0, n)
        hi = np.clip(np.arange(n) + radius + 1, 0, n)
        out = np.moveaxis((c[hi] - c[lo]) > 0, 0, axis)
    return out


def check(still, mask, cam, case=""):
    """The checks of one still: {name: {"value": ..., "ok": bool}}."""
    y = luma(still)
    room, board = y[~mask], y[mask]
    frame = float(y.size)
    out = {}
    if board.size == 0 or room.size == 0:
        return {"mask": {"value": int(board.size), "ok": False}}
    if cam in RATIO_CAMS:
        ratio = float(np.median(room) / max(np.median(board), 1e-6))
        out["ratio"] = {"value": round(ratio, 3), "ok": 0.40 <= ratio <= 0.65}
    glare = float((room > 235).sum()) / frame
    out["glare"] = {"value": round(glare, 5), "ok": glare <= 0.003}
    p5, p90 = (float(v) for v in np.percentile(room, [5, 90]))
    out["crush"] = {"value": round(p5, 1), "ok": p5 >= 6}
    out["legible"] = {"value": round(p90, 1), "ok": p90 >= 55}
    band = dilate(mask, max(1, int(round(0.06 * y.shape[0])))) & ~mask
    halo = float((y[band] > np.percentile(board, 75)).sum()) / frame
    out["halo"] = {"value": round(halo, 5), "ok": halo <= halo_limit(case, cam)}
    rgb = still[~mask].astype(np.float32)
    near = np.zeros(rgb.shape[0], bool)
    for colour in SIGNATURE.values():
        near |= np.linalg.norm(rgb - np.array(colour, np.float32), axis=-1) < SIGNATURE_DISTANCE
    share = float(near.sum()) / frame
    out["colour"] = {"value": round(share, 5), "ok": share <= 0.002}
    return out


def _load(path):
    from PIL import Image
    return np.asarray(Image.open(path).convert("RGB"))


def _sheet(rows, out_path):
    from PIL import Image
    w, h = 960, 540
    sheet = Image.new("RGB", (w * 2, h * len(rows)))
    for i, (game, target) in enumerate(rows):
        sheet.paste(Image.open(game).convert("RGB").resize((w, h)), (0, i * h))
        if target:
            sheet.paste(Image.open(target).convert("RGB").resize((w, h)), (w, i * h))
    sheet.save(out_path, quality=88)


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("capture_dir")
    ap.add_argument("--target", action="append", default=[], help="CAM=IMAGE, e.g. S1=concept.png")
    ap.add_argument("--sheet")
    ap.add_argument("--case", default="", help="only the stills of this case (deepworks, ruintown)")
    args = ap.parse_args(argv)
    manifest = json.load(open(os.path.join(args.capture_dir, "manifest.json")))
    results, failed, sheet_rows = {}, False, []
    targets = dict(t.split("=", 1) for t in args.target)
    for entry in manifest["stills"]:
        name = entry["file"] if isinstance(entry, dict) else entry
        if not name.startswith(args.case):
            continue
        base = os.path.join(args.capture_dir, name)
        pair = (base.replace(".png", "_maskK.png"), base.replace(".png", "_maskW.png"))
        if not all(os.path.exists(p) for p in pair):
            continue
        cam = name.split("_")[1]
        res = check(_load(base), board_mask(_load(pair[0]), _load(pair[1])), cam, name.split("_")[0])
        results[name] = res
        failed |= not all(r["ok"] for r in res.values())
        print(name, " ".join("%s=%s%s" % (k, r["value"], "" if r["ok"] else "!") for k, r in res.items()))
        if cam in RATIO_CAMS:
            sheet_rows.append((base, targets.get(cam)))
    json.dump(results, open(os.path.join(args.capture_dir, "checks.json"), "w"), indent=1)
    if args.sheet and sheet_rows:
        _sheet(sheet_rows, args.sheet)
    return 1 if failed or not results else 0


if __name__ == "__main__":
    sys.exit(main())
