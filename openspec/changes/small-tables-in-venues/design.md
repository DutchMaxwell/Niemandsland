# Design

## Context

Today a generated board carries a display-only `TableSetting` (plinth, 60 m floor, backdrop rings) chosen by
`BoardgenSetting.kind_for(theme)`, shown at High / Ultra on Forward+. The venue replaces what that node builds; the
gate, the theme choice and the "leaves with the board" rule stay.

## Goals / Non-Goals

**Goals:** a room at real scale per board theme, a cutaway that keeps every reachable camera useful, room light that
does not change the board's look, a perf cost within the budget of today's setting.

**Non-Goals:** see the proposal's out-of-scope list.

## Decisions

- **Scale.** Board 1.22 x 1.22 m, top at y 0; room floor at -0.80. Workshop 9.2 x 7.2 m, ceiling 3.4 m; tavern
  10 x 8 m, ceiling 3.0 m, beams 0.26 m below. Hanging lights never over the table.
- **Camera.** Limits stay (zoom 0.06-25 m, pitch -10 to -80). The capture cameras `start` and `low` lie inside both
  rooms; `far` lies just beyond the workshop's short wall; hence the dollhouse cutaway: five plane comparisons per
  frame, only while the venue is visible.
- **Lighting.** A `VENUE_LAYER`: the sun and model fill skip it, venue lights light only it. No shadow-casting venue
  light (an omni shadow costs ~0.5-1 ms); 6 small lights are estimated at 0.1-0.3 ms. Venue meshes cast no shadows,
  GI off.
- **Assets.** The room shell is procedural; hero props are CC0 models (Poly Haven), packed to GLB (1k, 512 px for
  small props) and delivered like the board kits through `assets/venue_manifest.json`; a box fallback when not cached.
- **Terms.** venue = the room round a small-system table; it replaces "setting" for these boards (glossary entry with
  the first code ticket).

## Risks / Trade-offs

- CDN upload of about 45-55 MB raw (20-30 MB packed), done by the lead: one-way door for the bucket's contents, blast
  radius small (new keys only).
- The cutaway lets the camera pass through a prop near a wall when panned there: accepted, display only.
- Removing the hall and square is a two-way door (git revert), blast radius medium (the look of two game systems).

## Open Questions

- D1: cap the maximum zoom while a venue is shown (proposal 7 m), or keep 25 m with the dollhouse view. Default: keep.
- D2: should the lamp over the table also light the board (more mood; the readability gate must be re-run)? Default: no.
- D3: the CDN upload of the venue kit by the lead (task 2.1).
