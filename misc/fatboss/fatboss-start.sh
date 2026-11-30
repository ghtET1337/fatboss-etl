#!/bin/sh
# FatBoss add-on for Oksii's ET: Legacy image (oksii/etlegacy), used as the
# container entrypoint from docker-compose. Oksii's image and his settings repo
# stay untouched: his ./start still does all of the setup (settings, maps,
# configs, Lua scripts) and then launches /legacy/server/etlded. That one path
# is taken over by a tiny launcher, which right before the real server starts
#   - copies the FatBoss pk3s from /fatboss into the legacy dir (and removes
#     FatBoss pk3s of an older version, so players never download both),
#   - adds luascripts/fatboss.lua to the configs' lua_modules.
#
# docker-compose.yml, in the ETL server service:
#   entrypoint: ["/bin/sh", "/fatboss/fatboss-start.sh"]
#   volumes:
#     - /root/etlserver/fatboss:/fatboss:ro
# /root/etlserver/fatboss is filled by fatboss-install.sh: this script,
# fatboss.lua, the zzz_fatboss*.pk3 files and ETL_PK3.
#
# ETL_PK3 names the official pk3 the FatBoss cgame was built for (for example
# legacy_v2.86.2-188-g3c3ed8d.pk3). When the image carries another ET: Legacy
# version (an update Oksii shipped), the server starts without FatBoss instead
# of handing players a cgame that does not match the server.
#
# If /fatboss/fatboss.lua is missing, the server starts exactly as without it.
# Every step hands over with exec: ./start (Oksii's supervisor) takes this
# script's place and the real server takes the launcher's, so the supervisor
# still watches, stops and restarts the very process it started.
#
# The supervisor starts the ETLTV slave through the same path, with
# "+tv connect 127.0.0.1:<port>": the launcher hands that one straight to the
# real server, so a TV start never touches the game server's files. While
# FatBoss pk3s are in place it adds sv_pure 0 for the TV alone (why: there).
#
# When ./start replaces etlded itself (ETLDED_URL / ETLDED_REPO), that start
# runs without FatBoss; the next start keeps the new binary as etlded.real and
# puts the launcher back.
cd /legacy/server || exit 1

MARK="FatBoss launcher"

# etlded is a real server binary on a fresh container, and again after ./start
# downloaded a new one: keep a copy as etlded.real. Copied and renamed, so there
# is never a moment without etlded, even when this start is cut off half-way
if [ -f etlded ] && ! grep -q "$MARK" etlded; then
    cp -p etlded etlded.real.tmp && mv -f etlded.real.tmp etlded.real || exec ./start "$@"
elif [ ! -f etlded.real ]; then
    exec ./start "$@"
fi

cat > etlded.tmp <<LAUNCHER
#!/bin/sh
# $MARK: Oksii's settings are in place now; add FatBoss, start the server.
LAUNCHER
cat >> etlded.tmp <<'LAUNCHER'
# an ETLTV slave ("+tv connect ...") is a client of the game server: it needs
# nothing from here and must not touch the files the game server is using.
# It does take over the game server's pure list, where the cgame comes from the
# zzz_fatboss pk3, so a pure TV drops every spectator without FatBoss as
# "Unpure client detected": a stream or capture client, anybody who does not
# download. While FatBoss pk3s are in place the TV gets sv_pure 0 (last, so
# it wins): spectators without the pack watch with the stock cgame, those with
# it keep FatBoss. The game server stays pure, so players still need FatBoss.
case " $* " in
    *" +tv "*)
        for f in /legacy/server/legacy/zzz_fatboss*.pk3; do
            [ -f "$f" ] && exec /legacy/server/etlded.real "$@" +set sv_pure 0
        done
        exec /legacy/server/etlded.real "$@" ;;
esac
FB=/fatboss
LEGACY=/legacy/server/legacy
ready=1
if [ -f "$FB/ETL_PK3" ]; then
    want=$(tr -d ' \r\n' < "$FB/ETL_PK3")
    if [ -n "$want" ] && [ ! -f "$LEGACY/$want" ]; then
        echo "FatBoss: built for $want, but this image has: $(ls "$LEGACY" | grep '^legacy_v' | tr '\n' ' ')- starting without FatBoss"
        ready=0
    fi
fi
# FatBoss pk3s that are not the ones in /fatboss (an older version) go; a pk3
# the test script bind-mounts read-only cannot be removed and simply stays
for f in "$LEGACY"/zzz_fatboss*.pk3; do
    [ -f "$f" ] || continue
    if [ "$ready" = 1 ] && [ -f "$FB/$(basename "$f")" ]; then
        continue
    fi
    rm -f "$f" 2>/dev/null && echo "FatBoss: removed $(basename "$f")"
done
# copied beside and renamed into place: whoever reads the file meanwhile (the
# ETLTV slave, a download) never gets half of it
put() {
    cmp -s "$1" "$2" 2>/dev/null && return 0
    cp "$1" "$2.part" && mv -f "$2.part" "$2"
}
if [ "$ready" = 1 ]; then
    for f in "$FB"/zzz_fatboss*.pk3; do
        [ -f "$f" ] || continue
        put "$f" "$LEGACY/$(basename "$f")" && echo "FatBoss: $(basename "$f") in place"
    done
fi
if [ "$ready" = 1 ] && [ -f "$FB/fatboss.lua" ]; then
    put "$FB/fatboss.lua" "$LEGACY/luascripts/fatboss.lua"
    ok=0
    missing=""
    for f in /legacy/server/etmain/configs/*.config; do
        [ -f "$f" ] || continue
        grep -q 'luascripts/fatboss.lua' "$f" ||
            sed -i -E 's#(setl[[:space:]]+lua_modules[[:space:]]+"[^"]*)"#\1 luascripts/fatboss.lua"#' "$f"
        if grep -q 'luascripts/fatboss.lua' "$f"; then
            ok=$((ok + 1))
        else
            missing="$missing $(basename "$f")"
        fi
    done
    echo "FatBoss: luascripts/fatboss.lua is in lua_modules of $ok configs"
    if [ -n "$missing" ]; then
        echo "FatBoss: WARNING - no setl lua_modules line to add it to in:$missing - FatBoss's Lua does not run with those configs"
    fi
elif [ "$ready" = 1 ]; then
    echo "FatBoss: $FB/fatboss.lua not found, starting without it"
fi
exec /legacy/server/etlded.real "$@"
LAUNCHER
chmod 755 etlded.tmp && mv -f etlded.tmp etlded

exec ./start "$@"
