# Design

## Context

The session cache keys a render by way, table size, biome and layout (or board id, version, seed) plus a render
version. The disk cache reuses that key as the file name.

## Decisions

- One PNG per key in a preview cache folder in user data; the render version is part of the key, so an older file is
  never read.
- Cap 50 files, oldest modification time dropped first, checked after each write.
- Reading a file stays off the input path: the placeholder shows first, as for a session-cache miss.

## Risks / Trade-offs

- Disk use: 50 small PNGs. Two-way door, blast radius small (a cache folder the player can delete).
