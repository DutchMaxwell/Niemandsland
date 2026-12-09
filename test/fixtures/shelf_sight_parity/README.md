# Free shelf piece sight parity

`cases.json`: 1,000 seeded sight lines, each against ONE freely placed shelf piece (a 6x3" 2.5" solid, a 9x6"
6" ruin hull or a 6x4" 3.4" forest hull; yaw 0/45/90 deg or random), with the table's verdict
(the retired GDScript sight module's `has_los`, seed 20261003). Values are stored exactly as GDScript held them
(Vector2 = 32-bit floats). The table module is gone; the file stays as a frozen golden the Rust core replays
(sight.rs, `free_shelf_piece_sight_matches_the_table_on_1000_cases`). Do not regenerate it.
