#!/bin/sh
# DSM reconnect flow informed by RR wireless; see THIRD-PARTY-NOTICES.md.
set -u
umask 077
app=${MSHELL_WIFI_APP:-/usr/local/libexec/mshell-wifi}
sysnet=${MSHELL_WIFI_SYSNET:-/sys/class/net}
runtime=${MSHELL_WIFI_RUN:-/run/mshell-wifi-dsm}
synonet=${MSHELL_WIFI_SYNONET:-/usr/syno/sbin/synonet}
route_file=${MSHELL_WIFI_ROUTE_FILE:-/proc/net/route}
config="$app/wpa.conf"
log() { logger -t mshell-wifi "$1" 2>/dev/null || true; }
dhcp_manager_active() {
    ps 2>/dev/null | awk -v iface="$iface" '
        { for (i=1; i<=NF; i++) {
            cmd=$i; sub(/^.*\//, "", cmd)
            if (cmd == "dhcpcd" || cmd == "NetworkManager" || cmd == "systemd-networkd") found=1
            if (cmd == "udhcpc" || cmd == "dhclient") {
                for (j=i+1; j<=NF; j++)
                    if ($j == iface || $j == "-i" iface || $j == "--interface=" iface) found=1
            }
        }} END {exit !found}'
}
[ -s "$config" ] && [ -s "$app/wifi-tools.tgz" ] || { log 'DSM Wi-Fi payload missing'; exit 1; }
mkdir -p "$runtime" || exit 1
chmod 0700 "$runtime"
mkdir "$runtime/lock" 2>/dev/null || { log 'DSM Wi-Fi worker already running'; exit 0; }
trap 'rmdir "$runtime/lock" 2>/dev/null || true' EXIT HUP INT TERM
tar -xzf "$app/wifi-tools.tgz" -C "$runtime" || { log 'DSM Wi-Fi tools extraction failed'; exit 1; }
loader="$runtime/lib/ld-musl-x86_64.so.1"
wpa="$runtime/bin/wpa_supplicant"
cli="$runtime/bin/wpa_cli"
[ -x "$loader" ] && [ -x "$wpa" ] && [ -x "$cli" ] || { log 'DSM Wi-Fi tools unavailable'; exit 1; }
ctrl="$runtime/ctrl"
{ printf 'ctrl_interface=%s\n' "$ctrl"; cat "$config"; } > "$runtime/wpa.conf" || exit 1
chmod 0600 "$runtime/wpa.conf"
count=0
while [ "$count" -lt 150 ]; do
    for phy in "$sysnet"/*/phy80211; do
        [ -e "$phy" ] || continue
        iface=${phy%/phy80211}; iface=${iface##*/}
        case "$iface" in p2p*) continue ;; esac
        if [ -S "/var/run/wpa_supplicant/$iface" ] || [ -S "$ctrl/$iface" ]; then
            log "Existing Wi-Fi supplicant controls $iface; skipping"
            exit 0
        fi
        ip link set "$iface" up || { log "Cannot bring up $iface"; exit 1; }
        "$loader" --library-path "$runtime/lib" "$wpa" -D nl80211 -i "$iface" -c "$runtime/wpa.conf" -B -P "$runtime/wpa.pid" >/dev/null 2>&1 || { log "Supplicant failed on $iface"; exit 1; }
        elapsed=0
        while [ "$elapsed" -lt 60 ]; do
            state=$("$loader" --library-path "$runtime/lib" "$cli" -p "$ctrl" -i "$iface" status 2>/dev/null | sed -n 's/^wpa_state=//p')
            if [ "$state" = COMPLETED ]; then
                if ip -4 addr show dev "$iface" 2>/dev/null | awk '$1 == "inet" && $2 !~ /^169\.254\./ {found=1} END {exit !found}'; then
                    log "Authenticated on $iface; existing IPv4 preserved"
                    exit 0
                fi
                if dhcp_manager_active; then
                    log "Authenticated on $iface; existing network manager owns DHCP"
                    exit 0
                fi
                if [ ! -r "$route_file" ]; then
                    log 'Cannot inspect existing routes; leaving DHCP unchanged'
                    exit 1
                fi
                if awk -v iface="$iface" 'NR > 1 && $2 == "00000000" && $1 != iface {found=1} END {exit !found}' "$route_file" 2>/dev/null; then
                    log "Authenticated on $iface; existing default route preserved"
                    exit 0
                fi
                if [ -x "$synonet" ]; then
                    "$synonet" --dhcp "$iface" >/dev/null 2>&1 || { log "DHCP request failed on $iface"; exit 1; }
                    log "Authenticated on $iface; requested DHCP"
                    exit 0
                fi
                log "DSM synonet unavailable on $iface"
                exit 1
            fi
            sleep 2; elapsed=$((elapsed + 2))
        done
        log "Wi-Fi authentication timed out on $iface"
        exit 1
    done
    sleep 2; count=$((count + 1))
done
log 'No Wi-Fi interface appeared within 300 seconds'
exit 1
