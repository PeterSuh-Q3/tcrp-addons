#!/usr/bin/env ash
# Isolated SA6400 7.4.1-90080 test: simulate a crash, not a NULL access.
LOG=/tmp/nvmesystem-test.log
MARK=/tmp/nvmesystem-test-watcher.started
STOP=/tmp/nvmesystem-test-watcher.stop
log() { echo "nvmesystem-test: $*" >> "$LOG"; }

if [ "${1:-}" = late ]; then
  : > "$STOP"
  if [ -f "$LOG" ] && [ -d /tmpRoot/var/log ]; then cp -p "$LOG" /tmpRoot/var/log/nvmesystem-test.log; fi
  exit 0
fi
[ "${1:-}" = early ] || exit 0
model=$(/bin/get_key_value /etc.defaults/synoinfo.conf unique 2>/dev/null)
build=$(/bin/get_key_value /etc.defaults/VERSION buildnumber 2>/dev/null)
[ "$model" = synology_epyc7002_sa6400 ] && [ "$build" = 90080 ] || { log "ERROR: unsupported model/build: $model/$build"; exit 1; }
[ -e "$MARK" ] && { log 'watcher already started; no second signal'; exit 0; }
: > "$MARK" || exit 1
log 'Starting one-shot SIGSEGV simulation; this is not a NULL dereference.'
(
  i=0
  while [ "$i" -lt 120 ]; do
    [ -e "$STOP" ] && { log 'Late stage reached; watcher stopped without signalling DSM scemd.'; exit 0; }
    for proc in /proc/[0-9]*; do
      [ -r "$proc/comm" ] || continue
      IFS= read -r name < "$proc/comm" || continue
      [ "$name" = scemd ] || continue
      exe=$(readlink "$proc/exe" 2>/dev/null) || continue
      [ "$exe" = /usr/syno/bin/scemd ] || continue
      [ -e "$STOP" ] && exit 0
      pid=${proc#/proc/}
      log "Sending SIGSEGV to junior scemd pid=$pid exe=$exe; simulated crash, not NULL access."
      if kill -s SEGV "$pid" 2>/dev/null; then
        log "SIGSEGV sent to pid=$pid; delivery does not prove termination."
      else
        log "ERROR: could not send SIGSEGV to pid=$pid."
      fi
      exit 0
    done
    sleep 1
    i=$((i + 1))
  done
  log 'No matching junior scemd found within 120 seconds; no signal sent.'
) </dev/null >/dev/null 2>&1 &
exit 0
