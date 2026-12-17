# Design

## Context

The generator's landmark stage (`core/nml-core/src/boardgen/landmarks.rs`) puts one self-mirrored 2 x 2 solid piece
(`TankCluster`, drawn as the fountain) on the four middle cells of every town board when the theme's budget asks for a
centre piece. The square itself is 4 cells across and 6 deep about the board centre (x 6..9, z 5..10), all level-0
street. A board code is `<prefix>-<version>-<seed>`; today a code of another version is refused, and a save or an MP
peer falls back to the layout it carries.

## Terms

- **market square**, **landmark**, **board code**, **layout grid**, **dressing**: as in `docs/glossary.md` and ADR 0003.
- **square piece**: a landmark standing on the market square. **generator version**: `GENERATOR_VERSION`, the number
  in a board code.

## Decisions

- **Versioned generation.** The core gains `generate_versioned(seed, symmetry, theme, version)`; `generate_themed` is
  that call at the current version. Version 1 keeps the fixed centre piece; version 2 picks. Only the landmark stage
  reads the version, so the Tiefwerk board (no square) is the same board at both versions.
- **The pick.** Its own seed stream (not the pair stage's), so the landmark pairs of a version-2 board are drawn as
  before: fountain (`TankCluster`, 2 x 2), statue plinth (`Crane`, 1 x 1), collapsed monument (new `Monument`, 2 x 2,
  solid, the container class like the fountain) or none, one in four each. Footprints off the four middle cells:
  a 2 x 2 piece in rows 5-6 (its twin in rows 9-10), a statue in rows 5-6 (twin in rows 9-10). The candidate cells are
  shuffled; the first spot whose half-turn twin also fits (level 0, no ladder foot, the board still one walkable area)
  is taken; when none fits the square stays empty. The twin is the half-turn image under both symmetries: the square
  is centred, so it always lies in the other half.
- **The budget check stays version-free.** The landmark budget counts the pieces off the square (town: 6, i.e. three
  pairs) and allows at most two on it. A version-1 town always has exactly one square piece and six others, so its
  boards are accepted exactly as before and every version-1 board is unchanged (pinned by a test).
- **Binding and table.** `NmlCore.boardgen_layout_versioned` and `boardgen_tiers_versioned` take the version; the old
  calls mean the current version. `GeneratedBoard.parse` accepts every version from 1 to the current one; the record
  carries its version and the table lays and verifies that version's board.
- **Dressing (ADR 0003).** The drawn piece is the grid's piece: the fountain and the statue keep their modules
  wherever they stand; the monument is drawn inside its footprint from existing modules (a statue plinth and fallen
  rubble), kit off as one solid stone box like the statue.

## Risks / Trade-offs

- Strongest argument against: a board code's meaning now depends on a version branch inside the generator, which must
  stay forever (like a rules epoch). Kept small: one branch in one stage, pinned by a version-1 golden.
- The solid pieces off the middle can close a gap between the square and an artery: the connectivity check rejects
  such a spot, and the census over 200 seeds shows every pick occurs.
- Version bump: one-way door for board codes (a version-2 code cannot be laid by an older build, which says so);
  blast radius medium (every new town board). The look itself is a two-way door.

## Why one task

The version bump, the table's version-1 laying and the drawing of the new kind must land together: alone, the first
leaves main refusing version-1 codes or holding a solid piece nothing draws.
