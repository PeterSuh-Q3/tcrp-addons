#!/usr/bin/env ash
# Experimental SA6400 7.4.1-90080: production addon plus scemd NULL guard.
BB_DIR="/tmp/nvmesystem-test.$$"
BB="$BB_DIR/busybox"
SCEMD=/usr/syno/bin/scemd
LOG=/tmp/nvmesystem-test.log
ORIGINAL=1a1a0cd4a9d2713e2a86c854993fbc416680943125f70f2a686712673e8769ee
PRODUCTION=2bd307967714eaea8d2e5bae3a4e3a6abb8d4a146b8630ba4554727f1a039e70
PATCHED=bce0fb64a9c08be2b3eed8335a2e9bc715faa69ad747ce03b1e6f61c1d017635
log() { echo "nvmesystem-test: $*" | tee -a "$LOG"; }
if [ "$1" = late ]; then
  if [ -f "$LOG" ] && [ -d /tmpRoot/var/log ]; then cp -p "$LOG" /tmpRoot/var/log/nvmesystem-test.log; fi
  exec /bin/sh ./production-install.sh "$@"
fi
[ "$1" = early ] || exec /bin/sh ./production-install.sh "$@"
[ -f ./busybox-static ] || { log 'ERROR: verifier unavailable'; exit 1; }
mkdir -m 700 "$BB_DIR" || { log 'ERROR: verifier directory setup failed'; exit 1; }
cp ./busybox-static "$BB" && chmod 700 "$BB" || { rm -rf "$BB_DIR"; log 'ERROR: verifier setup failed'; exit 1; }
trap 'rm -rf "$BB_DIR"; [ -z "${tmp:-}" ] || rm -f "$tmp"' EXIT HUP INT TERM
model=$(/bin/get_key_value /etc.defaults/synoinfo.conf unique 2>/dev/null)
build=$(/bin/get_key_value /etc.defaults/VERSION buildnumber 2>/dev/null)
[ "$model" = synology_epyc7002_sa6400 ] && [ "$build" = 90080 ] || { log "ERROR: unsupported model/build: $model/$build"; exit 1; }
[ -f "$SCEMD" ] && [ ! -L "$SCEMD" ] || { log 'ERROR: missing or symlink scemd'; exit 1; }
links=$("$BB" stat -c %h "$SCEMD") || exit 1
[ "$links" = 1 ] || { log "ERROR: scemd has $links hard links"; exit 1; }
hash=$("$BB" sha256sum "$SCEMD") || exit 1
hash=${hash%% *}
[ "$hash" = "$ORIGINAL" ] || [ "$hash" = "$PRODUCTION" ] || [ "$hash" = "$PATCHED" ] || { log "ERROR: unrecognized scemd sha256=$hash"; exit 1; }
/bin/sh ./production-install.sh early || { log 'ERROR: production early stage failed'; exit 1; }
hash=$("$BB" sha256sum "$SCEMD") || exit 1
hash=${hash%% *}
[ "$hash" = "$PATCHED" ] && { log "already patched sha256=$hash"; exit 0; }
[ "$hash" = "$PRODUCTION" ] || { log "ERROR: unexpected scemd after production early stage sha256=$hash"; exit 1; }
tmp="${SCEMD}.nvmesystem-test.$$"
cp -p "$SCEMD" "$tmp" || { log 'ERROR: copy failed'; exit 1; }
printf '\105\204\355\165\016\110\213\114\044\010\343\007\073\001\351\345\116\004\000\351\220\116\004\000' | "$BB" dd of="$tmp" bs=1 seek=115368 conv=notrunc 2>/dev/null || { log 'ERROR: guard write failed'; exit 1; }
printf '\351\017\261\373\377' | "$BB" dd of="$tmp" bs=1 seek=397716 conv=notrunc 2>/dev/null || { log 'ERROR: branch write failed'; exit 1; }
hash=$("$BB" sha256sum "$tmp") || exit 1
hash=${hash%% *}
[ "$hash" = "$PATCHED" ] || { log "ERROR: patched hash mismatch $hash"; exit 1; }
mv -f "$tmp" "$SCEMD" || { log 'ERROR: activation failed'; exit 1; }
log "applied scemd sha256=$hash (experimental NULL guard; runtime unverified)"
