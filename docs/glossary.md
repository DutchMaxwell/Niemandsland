# Glossary

The words below are the project's shared vocabulary. Code, tests, log lines, docs and pull
requests use them with exactly this meaning. When a change needs a new term, add it here in the
same pull request; do not invent a synonym for a term that already exists.

| Term | Meaning | Avoid |
| --- | --- | --- |
| rules core | The Rust crate `core/nml-core`: dice, state and legality of a game, deterministic for a given seed. The single source of truth for rules. | "engine", "backend", "simulator" for the core alone |
| table | The Godot game (`scripts/`): what the player sees and touches - board, models, dialogs, battle log. It asks the rules core and presents the answer. | "frontend", "client" |
| NACHTMAHR | The built-in solo opponent shown in the table setup and logs; runs on the rules core and searches with Erlkönig when its packed brain loads, except in Age of Fantasy: Regiments, where it uses the core search's hand-written evaluation. | "the AI" for a specific opponent |
| Erlkönig | The trained neural-network value net that scores positions for NACHTMAHR's search when the rules core and its packed brain load, in every game system except Age of Fantasy: Regiments. | "the model" alone |
| Dämmerung | The gentler in-memory solo preset kept only for tutorial lessons; ordinary solo raises saved lower grades to NACHTMAHR. | "difficulty level" as a selectable grade |
| Tiefwerk | The generated four-tier undercity board for Grimdark Future: Firefight. | "dungeon", "undercity map" |
| table resolver | The GDScript code that still resolves a rule itself instead of asking the rules core. Legacy; removed step by step. | "old engine", "GD rules" |
| door | `CoreActivation` (`scripts/solo/core_activation.gd`): the seam where the table hands an activation to the rules core and receives the result. See ADR 0001. | "bridge", "adapter" |
| UI scale | The factor the player sets in Settings > Display (0.8 to 2.0) that multiplies every menu and HUD size. One UI-scale unit is one pixel at UI scale 1.0 in a 1920 x 1080 window. | "zoom", "DPI" |
| sheet | A framed overlay that holds menu pages, such as Settings: modal over a scrim in the menu, see-through at the table. | "popup", "dialog window" |
| menu page | One screen of the main menu: the main menu itself, a route such as Help, the lesson page, Play online, Load, each step of the table setup, Credits and Quit. | "screen", "view" |
| activation | One unit's turn step: its action (Hold, Advance, Rush, Charge), movement, shooting or melee and the rolls that follow. | "move" for the whole step |
| unit owner | The player whose seat a unit belongs to: they alone activate it, place it and answer for it. In a room with two allied people it is not the same as the side. | "player" for a side |
| side | Everybody who wins and loses together: each player in a game of two people, all people of the room in a game against NACHTMAHR. A rule about friendly and enemy units goes by side. | "team", "faction" |
| side on turn | The side that has to begin the next activation. Any owner on that side may begin it. | "active player" |
| owed answer | One activation or pass that NACHTMAHR still has to make for an End of the people's side. The host counts it. | "debt", "pending reply" |
| technical hold | A short time in which nobody can begin a step of play, because another step is still running. It says nothing about whether a move is legal. | "lock", "blocked by the rules" |
| volley | All shooting of one unit in one activation against its target(s), resolved as one batch of rolls. | "attack" for shooting only |
| held volley | A volley the rules core cannot resolve and the table no longer resolves: it is not fired, and one battle-log line names the unit and the reason. | "skipped shot", "dropped volley" |
| rules epoch | The integer `CURRENT_RULES_EPOCH`: every change of a rule outcome is gated behind the epoch it ships in, so old replays and recordings stay reproducible. See ADR 0002. | "rules version" |
| battle log | The in-game list of rule events a player reads; every applied special rule writes a line to it. | "console", "game log" |
| owner request | The table asks the human who owns a unit for its dice or a choice over the network; no answer in time = a visible automatic roll or the core's automatic pick. The wire lives in `scripts/owner_requests.gd`. | "roll prompt", "remote roll" |
| host's record | The state of an online game on the host's table. A step of play stands when it is recorded there; a step the host never recorded counts as not made. | "server state", "authoritative state" |
| table number | The number of the table of an online room: an identity of the room and a count that only the host raises. Loading a game and Clear Table raise it; a lost connection never does. A message with an older number does nothing. | "session id", "generation" for the online number |
| grant | The host's yes to one activation: at most one is open in an online room, and it is closed exactly once. | "lock", "token" |
| way back | The fixed order in which a player who lost the connection returns to an online room: seat, the host's table, settling the open activation, open questions, play. | "resync", "rejoin flow" |
| settling | The host closes an activation that a lost connection has interrupted, once: when the player's table stands again or 25 seconds after the first loss (the settling time). It goes back to its start, or it ends by the rules. | "rollback", "grace period", "return window" |
| snapshot pin | A literal expected value in a test that records what the rules core produced on `main`, not a value derived from the rulebook. See ADR 0005. | "golden value" without saying it is a snapshot |
| digest | A hash over a seeded run of the rules core; identical digests before and after a change prove the change did not alter any outcome. | "checksum" |
| placement overlay | What the table draws on the board while a player places a Scout or an Ambush unit: the allowed area and the no-go areas, as the rules core answers them. Display only; it changes no legality. | "deployment helper", "ghost zone" |
| generated board | A board built from a seed by `boardgen` (layout, levels, walls, ladders); its grid is the gameplay truth for movement, cover and sight. | "map", "level" |
| dressing | The authored modules placed over a generated board for its look; it never changes what the grid says. See ADR 0003. | "decoration", "skin" |
| game table | The large textured table top under a generated small-system board (`BoardgenGameTable`) that fades into black beyond the board's rim, chosen by the board's theme (worn metal plates for Tiefwerk, weathered wood planks for ruin town). Display only. | "venue", "surround", "backdrop" for the table top |
| fade band | The ring of a game table (1 ft to 4 ft beyond the board's table rim) where texture, specular and normal strength fade smoothly into black. | "vignette", "border haze" |
| kit / module / manifest | The dressing's assets: a module is one authored mesh (wall panel, roof segment, ...), the kit is the set of modules, the manifest (`assets/ruintown_dress.json`) lists them with their materials and bounds. See ADR 0004. | "prefab", "tile" |
| honesty rules | The checks R0-R5 in `BoardgenDressRules` that a dressing must pass so it never lies about the grid (no fake cover, no blocked ladder, no overhang over a walkable cell). | "validation" alone |
| living spec | `openspec/specs/<capability>/spec.md`: the requirements and scenarios of one capability as `main` behaves today. Changed only by archiving a change, or directly for wording fixes. | "design doc", "spec" for a plan |
| capability | A durable piece of behaviour a living spec describes, named for what the game or tooling does (`table-setup/opponent`), not for the work that built it. | "feature" for a spec path |
| change (OpenSpec) | `openspec/changes/<id>/`: one planned piece of work - proposal, spec deltas, design and tasks. | "spec" for the plan, "ticket" for the whole |
| spec delta | The `ADDED` / `MODIFIED` / `REMOVED` / `RENAMED Requirements` of a change for one capability; archiving the change applies it to the living spec. | "spec diff", "patch" |
| archive (a change) | `openspec archive <id>`: apply the change's spec deltas to the living specs and move the change to `openspec/changes/archive/<date>-<id>/`. | "close", "merge the spec" |
| block | A Regiments unit as the rules core sees it: it moves and pivots as one oriented rectangle (its frame) with a facing, a frontage and a starting frontage, anchored at the centre of its front edge and running back to the rear of its last occupied rank; distances are still measured from its real bases (`regiment::block`). Exists only for game system `aofr` with a facing. The table's node for it is the tray. | "formation", "squad box" |
| facing | The direction a block's front points, as an angle in the table plane (yaw = Godot `rotation.y`; front = local +Z; the unit's right = local -X). Rules-core state; the tray only shows it. See ADR 0006. | "orientation", "rotation" for the rule value |
| arc | One of a block's four sectors - front, left flank, right flank, rear - bounded by its edges and by 45-degree rays out of its corners; a point on a front-corner ray belongs to the front arc, a point on a rear-corner ray to the flank. Left and right are the unit's own. | "zone", "quadrant", "centre arc" |
| pivot | A turn of a block about its centre that costs no distance and ignores terrain and units while turning, but not the table edge; its end pose must be legal. Limits per action: Hold 180, Advance / Rush / Charge 90 (one each), consolidation 180, Shaken 90 degrees. | "wheel", "rotate" for the rule |
| front row | The foremost row of a block, one row: its living models, a fitting Hero first. With a Hero beside the block once, it votes on the charged facing. What strikes are the striking rows. | "front rank", "first line"; "front row" for both rows |
| striking rows | The first two rows of a block after casualties close the ranks (layout slots 0 to 2 x frontage - 1). Only the models in them strike, roll Impact and count for Brace; a fitting Hero is one of them however many places his base covers, a Hero beside the block is counted with them once. Read from the living models each time a rule asks (`regiment::striking_rows_models`). | "front rows", "front-row models" |
| full row | One whole multiple of a block's starting frontage (before heroes) in its living models plus a fitting hero's footprint; the enemy's full rows add to a side's melee result. | "rank bonus", "complete rank" |
| charged facing | The arc of the target a charge aims at, fixed at declaration by the most base centres of the charger's front row. The charger aligns with it where it can. | "charge side", "flank charge" for every non-front case |
| charged side | The side of the target's block the charger stands on when its charge has ended; the charged facing unless that one was taken or out of reach. Decides strike-back, flank morale, Brace and Parry for the one melee that follows; never kept in the state. | "charged arc", "hit side" |
| Hero beside the block | A joined Hero whose base does not fit into the formation: it stands next to the front row on the unit's own left and moves with the block. Whether he fits is decided once, when the block is formed. Counts once wherever the striking rows are counted and in the vote on the charged facing, and for full rows only when the last row is all that is left. | "misfit hero", "outrider" |
