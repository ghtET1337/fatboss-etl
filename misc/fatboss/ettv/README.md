# FatBoss on ETLTV servers

An ETLTV server connected to a FatBoss match server needs two things. Neither is a patched `tvgame`.

## 1. The FatBoss pk3s

The match server is pure, so the TV needs the same `zzz_fatboss_*.pk3` files (the cgame and every skins pk3) in
its `legacy/` folder, byte for byte, and spectators must be able to download them (`sv_wwwBaseURL`). Without
them the TV loops on `Missing paks: legacy/zzz_fatboss_...`.

## 2. `fatboss_tv.lua`, for graffiti

Copy [`fatboss_tv.lua`](fatboss_tv.lua) to the TV server as `legacy/fatboss_tv.dat` and add to the TV's config,
before `tv connect`:

```
set lua_modules "fatboss_tv.dat"
```

- **Keep the `.dat` name.** A TV connected to a pure server can't read a loose `.lua` file from disk
  (`can not open file`), but it can read `.dat`.
- If the TV already loads Lua modules, add it to that list instead of replacing it.
- The log should say `file 'fatboss_tv.dat' loaded into Lua VM`.
- `fatboss-start.sh` adds nothing to a TV started with `+tv connect`; configure it where that TV is started.

### What it does

`tvgame` drops match server commands it doesn't know, and graffiti is sent as the commands `fbspray` and
`fbspray_clear`. Before dropping one, `tvgame` offers it to Lua as `et_ClientCommand(-2, "<whole command>")`.
The script passes these two on to all viewers. It also remembers the graffiti on the walls and sends it to a
viewer who joins later, when that viewer's cgame asks with `fbsync`.

## What works

| feature | for ETLTV viewers |
|---|---|
| graffiti | with the script: live and for later joiners |
| skins, stickers, StatTrak, helmet prop | sent as configstrings, which the TV engine copies to viewers by itself (read from the source, appearance not tested) |
| Arsenal panel | no: it needs an answer from the match server |

## Why not change tvgame

- **Any host can use it today.** It is one text file and one cvar on the ET: Legacy release they already run.
- **Nothing to build or keep rebuilding.** A patched `tvgame` has to be compiled for each platform and rebased on
  every ET: Legacy update, and FatBoss follows snapshot builds that change often. Hosts would wait for whoever
  builds it.
- **TV servers keep their own version.** The test below ran `tvgame` 2.86.0 against a 2.86.2-188 match server.
- **Easy to trust and to remove.** About 40 readable lines instead of a replaced game module. It only acts on
  `fbspray`, `fbspray_clear` and `fbsync`, so other matches on the same TV are unaffected.
- **FatBoss stays an add-on.** The official mod and `tvgame` don't need to know about it, the same way the match
  server runs the official `qagame` with `fatboss.lua`.

The cost: the script relies on `tvgame` offering unknown match server commands to Lua, and **a new server command
in FatBoss needs a new line here** (configstrings pass by themselves).

## Tested

2026-11-30, x86_64, local: ET: Legacy 2.86.0 TV server and clients, match server with qagame and cgame
2.86.2-188, `fatboss.lua` 0.23, cgame b26. A spectator saw graffiti live through a TV with the script, saw a bare
wall through a TV without it, and saw it after joining the first TV later. Not tested: `fbspray_clear`,
`map_restart` and map changes, several players, other platforms.
