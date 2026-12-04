# Tasks

## 1. Disk cache

- [ ] 1.1 Keep renders on disk (cap 50, keyed with the render version) and read them on a session-cache miss; a test red on main first (a render written in one cache instance is found by a fresh one). Depends on nothing.
