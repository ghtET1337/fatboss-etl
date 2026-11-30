#!/usr/bin/env bash
# FatBoss test server, next to the production ETL server on the same host.
#
#   bash fbtest.sh start    download a FatBoss release, start container etl-fbtest
#   bash fbtest.sh status   show whether players got in (ClientBegin / unpure) and what FatBoss logged
#   bash fbtest.sh stop     remove the test container and the files this script put in place
#
# The production server is never touched: the test container reuses its image
# (same ET: Legacy build) and its environment, on another port. FatBoss runs
# the way production will, without a fork of anything: the pk3s go into the
# legacy dir, and fatboss-start.sh (the container entrypoint) adds
# fatboss.lua to Oksii's lua_modules at start.
#
# Test mode (FATBOSS_TEST=1): everybody can spray the fatboss graffiti, and
# /fbequip <knife|colt|luger|thompson|mp40|graffiti> <name> [wear] tries any
# skin, in any wear (0..1 or fn mw ft ww bs).
#
# Against the real FatBoss site (loadouts from the Arsenal tab, /fblink codes):
#   FB_LOADOUT_URL=https://<fatboss>/crates/api/game/loadouts FB_API_TOKEN=<FATBOSS_GAME_TOKEN> bash fbtest.sh start
#
# A newer Oksii image than production runs (production untouched, its environment still copied):
#   FB_IMAGE=oksii/etlegacy:v2.86.0-13 bash fbtest.sh start
# (pulling a tag production also uses, like stable, moves it there at its next recreate)
set -euo pipefail

VER="${FB_VER:-b30}"            # cgame release: fatboss-<VER>
SKINS="${FB_SKINS:-s9}"        # skins release: fatboss-skins-<SKINS>, pk3 names listed in its skins.txt
SERVER="${FB_SERVER:-0.24}"     # server files release: fatboss-server-<SERVER> (fatboss.lua, fatboss-start.sh)
REL="https://github.com/ghtET1337/fatboss-etl/releases/download"
ETL_DIR="${ETL_DIR:-/root/etlserver}"
PROD="${PROD:-etl-server1}"
NAME="etl-fbtest"
PORT="${PORT:-27970}"
PASS="${FB_PASS:-fbtest}"
EXPECT=""                      # the official pk3 this cgame was built for, from the release notes of the pk3
PK3="zzz_fatboss_${VER}.pk3"
FB_DIR="$ETL_DIR/fatboss-test" # fatboss-start.sh, fatboss.lua and the list of what this script installed
WEB="$ETL_DIR/maps/legacy"     # what the redirect web server hands to players

fetch() { # <release tag> <file>...
	local tag=$1
	shift
	for f in "$@"; do
		curl -fsSL -o "$tmp/$f" "$REL/$tag/$f"
		curl -fsSL -o "$tmp/$f.sha256" "$REL/$tag/$f.sha256"
		(cd "$tmp" && sha256sum -c --quiet "$f.sha256") || { echo "STOP: $f does not match its sha256"; exit 1; }
	done
}

# the skins pk3s: one already on this host with the right sha256 is not downloaded again
fetch_skins() { # <release tag> <file>...
	local tag=$1 d got
	shift
	for f in "$@"; do
		curl -fsSL -o "$tmp/$f.sha256" "$REL/$tag/$f.sha256"
		got=
		for d in "$FB_DIR" "$WEB"; do
			if [ -f "$d/$f" ] && [ "$(sha256sum < "$d/$f" | cut -c1-64)" = "$(cut -c1-64 "$tmp/$f.sha256")" ]; then
				cp "$d/$f" "$tmp/$f" && got=1 && break
			fi
		done
		if [ -z "$got" ]; then
			curl -fsSL -o "$tmp/$f" "$REL/$tag/$f"
		fi
		(cd "$tmp" && sha256sum -c --quiet "$f.sha256") || { echo "STOP: $f does not match its sha256"; exit 1; }
	done
}

# removes the pk3s an earlier run put on the redirect, except the ones given
remove_installed() {
	[ -f "$FB_DIR/installed.txt" ] || return 0
	while read -r f; do
		case " $* " in *" $f "*) continue ;; esac
		# production's own FatBoss install (fatboss-install.sh) needs it on the redirect too
		[ -f "$ETL_DIR/fatboss/$f" ] && continue
		[ -n "$f" ] && rm -f "$WEB/$f" && echo "removed $f from $WEB"
	done < "$FB_DIR/installed.txt"
}

start() {
	tmp=$(mktemp -d)
	trap 'rm -rf "$tmp"' EXIT
	# the ET: Legacy version the cgame was built for: a release (2.86.0) or a snapshot (2.86.0-13-g39c75a3)
	curl -fsSL -o "$tmp/$PK3.txt" "$REL/fatboss-$VER/$PK3.txt"
	etl=$(sed -n 's/^et:legacy: *v\{0,1\}\([0-9][0-9.]*\(-[0-9][0-9]*-g[0-9a-f][0-9a-f]*\)\{0,1\}\).*/\1/p' "$tmp/$PK3.txt" | head -n 1)
	[ -n "$etl" ] || { echo "STOP: $PK3.txt does not say which ET: Legacy it was built for"; exit 1; }
	EXPECT="legacy_v${etl}.pk3"
	# the image under test: production's own, or FB_IMAGE (pulled fresh)
	if [ -n "${FB_IMAGE:-}" ]; then
		echo "Pulling $FB_IMAGE ..."
		docker pull -q "$FB_IMAGE" >/dev/null
		image="$FB_IMAGE"
	else
		image=$(docker inspect "$PROD" --format '{{.Image}}')
	fi
	# the cgame must match the mod version the image runs
	have=$(docker run --rm --entrypoint ls "$image" /legacy/server/legacy/ | grep '^legacy_v' || true)
	if ! grep -qx "$EXPECT" <<< "$have"; then
		echo "STOP: fatboss-$VER is built for $EXPECT, but the image ${FB_IMAGE:-of $PROD} has: ${have:-no legacy_v pk3}"
		exit 1
	fi

	echo "Downloading fatboss-$VER, fatboss-skins-$SKINS and fatboss-server-$SERVER ..."
	fetch "fatboss-$VER" "$PK3"
	fetch "fatboss-server-$SERVER" fatboss.lua fatboss-start.sh
	fetch "fatboss-skins-$SKINS" skins.txt
	mapfile -t skins < <(grep -E '^zzz_fatboss_(skins?|wear)_[a-z0-9_]+\.pk3$' "$tmp/skins.txt")
	[ "${#skins[@]}" -gt 0 ] || { echo "STOP: skins.txt lists no pk3"; exit 1; }
	fetch_skins "fatboss-skins-$SKINS" "${skins[@]}"

	# beside the old file as <name>.part, then moved over it: the redirect and a running server never get half a file
	put() { install -m 644 "$1" "$2.part" && mv -f "$2.part" "$2" || { rm -f "$2.part"; return 1; }; }
	mkdir -p "$WEB" "$FB_DIR"
	remove_installed "$PK3" "${skins[@]}"
	rm -f "$FB_DIR"/zzz_fatboss*.pk3
	# the same way production gets them: fatboss-start.sh copies the pk3s from /fatboss
	for f in "$PK3" "${skins[@]}"; do
		put "$tmp/$f" "$WEB/$f"
		put "$tmp/$f" "$FB_DIR/$f"
	done
	printf '%s\n' "$PK3" "${skins[@]}" > "$FB_DIR/installed.txt"
	put "$tmp/fatboss.lua" "$FB_DIR/fatboss.lua"
	put "$tmp/fatboss-start.sh" "$FB_DIR/fatboss-start.sh"
	echo "$EXPECT" > "$FB_DIR/ETL_PK3"
	# players on older clients download the official pk3 too, and at 34 MB it
	# only arrives over the web: the UDP fallback stalls for good at 32 MiB
	if [ ! -f "$WEB/$EXPECT" ]; then
		cid=$(docker create "$image")
		# through $tmp, so an interrupted copy never leaves a half pk3 on the redirect
		if docker cp "$cid:/legacy/server/legacy/$EXPECT" "$tmp/" >/dev/null 2>&1; then
			put "$tmp/$EXPECT" "$WEB/$EXPECT"
			echo "Added $EXPECT to $WEB for the redirect"
		else
			echo "WARNING: could not copy $EXPECT out of the image; players without it cannot finish the download"
		fi
		docker rm -v "$cid" >/dev/null
	fi

	# the production container's own environment, minus what the test changes
	docker inspect "$PROD" --format '{{range .Config.Env}}{{println .}}{{end}}' \
		| grep -vE '^(PATH|HOME|HOSTNAME|MAP_PORT|PASSWORD|STATS_SUBMIT|STATS_GATHER_FEATURES|STATS_AUTO_[A-Z_]*|SETTINGSBRANCH|AUTORESTART|SVTRACKER|ADVERT|MAPS|MAPS_AUTO|STARTMAP|ETLTV_[A-Z_]*|FATBOSS_[A-Z_]*)=' \
		| grep . > "$tmp/env" || true
	# optionally the real FatBoss site instead of /fbequip alone
	if [ -n "${FB_LOADOUT_URL:-}" ]; then
		printf 'FATBOSS_LOADOUT_URL=%s\nFATBOSS_API_TOKEN=%s\nFATBOSS_DEFAULT_GRAFFITI=fatboss\n' "$FB_LOADOUT_URL" "${FB_API_TOKEN:-}" >> "$tmp/env"
		echo "Loadouts and /fblink go to $FB_LOADOUT_URL"
	fi

	# Oksii's stats.lua loads only from the etl-stats-api settings branch, which
	# production gets through STATS_SUBMIT=true. The test loads it the same way
	# but submits nothing and runs none of the gather automation (rename, sort,
	# auto start, map, config), so it cannot touch api.etl.lol or real matches.
	docker rm -f -v "$NAME" >/dev/null 2>&1 || true
	# --init: fatboss.lua forks a background curl+mv each minute; without an init those orphans land on
	# etlded (PID 1), which never reaps them, and the zombies pile up until the pids limit is hit
	docker run -d --init --name "$NAME" --restart no \
		--label com.centurylinklabs.watchtower.enable=false \
		--env-file "$tmp/env" \
		-e MAP_PORT="$PORT" \
		-e HOSTNAME="^3FatBoss ^7test" \
		-e PASSWORD="$PASS" \
		-e SETTINGSBRANCH=etl-stats-api \
		-e STATS_SUBMIT=false \
		-e STATS_GATHER_FEATURES=false \
		-e STATS_AUTO_RENAME=false -e STATS_AUTO_SORT=false -e STATS_AUTO_START=false \
		-e STATS_AUTO_MAP=false -e STATS_AUTO_CONFIG=false -e STATS_AUTO_SCORES=false \
		-e STATS_API_DUMPJSON=true -e STATS_API_PATH=/legacy/homepath/legacy/fbtest-stats/ \
		-e AUTORESTART=false \
		-e SVTRACKER= -e ADVERT=0 \
		-e MAPS= -e MAPS_AUTO=false \
		-e STARTMAP=oasis \
		-e FATBOSS_TEST=1 \
		-v "$FB_DIR:/fatboss:ro" \
		-p "$PORT:$PORT/udp" \
		--entrypoint /bin/sh \
		"$image" /fatboss/fatboss-start.sh >/dev/null

	sleep 20
	if ! docker ps --format '{{.Names}}' | grep -qx "$NAME"; then
		echo "Test container did not stay up:"
		docker logs --tail 40 "$NAME"
		exit 1
	fi
	echo "OK: $NAME on UDP $PORT with $PK3 ${skins[*]} (image $image)"
	docker logs "$NAME" 2>&1 | grep -iE "fatboss" | tail -5 || true
	if docker exec "$NAME" sh -c 'grep -l "luascripts/fatboss.lua" /legacy/server/etmain/configs/*.config' >/dev/null 2>&1; then
		echo "OK: fatboss.lua is in lua_modules:"
		docker exec "$NAME" sh -c 'grep -h "lua_modules" /legacy/server/etmain/configs/*.config' | sort | uniq -c
	else
		echo "WARNING: fatboss.lua did not get into lua_modules"
	fi

	# the redirect must serve the pk3s; over UDP they crawl, and past 32 MiB they never finish
	redirect=$(docker exec "$NAME" printenv REDIRECTURL 2>/dev/null || true)
	if [ -z "$redirect" ]; then
		echo "WARNING: no REDIRECTURL, players download everything over UDP (very slow)"
	else
		for f in "$EXPECT" "$PK3" "${skins[@]}"; do
			if curl -fsI --max-time 10 "$redirect/legacy/$f" >/dev/null; then
				echo "OK: redirect serves $redirect/legacy/$f"
			else
				echo "WARNING: $redirect/legacy/$f is not reachable - players fall back to slow UDP downloads"
			fi
		done
	fi
	if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then
		ufw status | grep -q "^$PORT/udp" || echo "Note: ufw is active and $PORT/udp is not open (ufw allow $PORT/udp)"
	fi
	echo "In game:  /password $PASS   then   /connect <this host IP>:$PORT"
	echo "Then:     bind t spray   bind i +ilookatweapon   ESC -> FatBoss Arsenal (or /fbmenu)   /fbequip colt fade bs   /fbequip prop dong 5   /fb_skins"
}

status() {
	docker ps --filter "name=^${NAME}$" --format '{{.Names}}  {{.Status}}  {{.Ports}}'
	docker logs "$NAME" 2>&1 | grep -iE "ClientConnect|ClientBegin|clientDownload|unpure|nChkSum|Dropped|disconnected|fatboss|lua" | tail -40 || true
	# Oksii's stats.lua writes each finished round here instead of sending it to api.etl.lol
	echo "Stats files written by stats.lua (one per finished round):"
	docker exec "$NAME" sh -c 'ls -la /legacy/homepath/legacy/fbtest-stats/ 2>/dev/null | tail -n +2' || true
}

stop() {
	docker rm -f -v "$NAME" >/dev/null 2>&1 && echo "removed $NAME" || echo "$NAME was not running"
	remove_installed
	rm -rf "$FB_DIR" && echo "removed $FB_DIR"
}

case "${1:-}" in
	start) start ;;
	status) status ;;
	stop) stop ;;
	*) echo "usage: bash $0 start|status|stop"; exit 2 ;;
esac
