#!/bin/sh
set -eu
case "${1:-}" in
rcExit)
    sh /exts/wifi-tools/wifi-connect.sh </dev/null >/dev/null 2>&1 &
    ;;
late)
    root=${TMPROOT:-/tmpRoot}
    addon=${MSHELL_WIFI_ADDON:-/exts/wifi-tools}
    config=${MSHELL_WIFI_CONFIG:-/addons/mshell-wifi.conf}
    [ -d "$root/usr" ] || { echo 'wifi-tools: DSM root unavailable' >&2; exit 1; }
    version="$root/etc.defaults/VERSION"
    [ -r "$version" ] || version="$root/etc/VERSION"
    [ -r "$version" ] || { echo 'wifi-tools: DSM version unavailable; skip DSM service' >&2; exit 0; }
    major=$(sed -n 's/^majorversion="\{0,1\}\([0-9]*\)"\{0,1\}$/\1/p' "$version" | head -1)
    [ "$major" = 7 ] || { echo "wifi-tools: DSM $major service not supported; skipping"; exit 0; }
    app="$root/usr/local/libexec/mshell-wifi"
    unit="$root/usr/lib/systemd/system/mshell-wifi.service"
    wants="$root/usr/lib/systemd/system/multi-user.target.wants/mshell-wifi.service"
    if [ ! -s "$config" ]; then
        # Remove only our own previously staged service and credential when
        # Wi-Fi has subsequently been disabled in the loader configuration.
        if [ -f "$unit" ] && [ ! -L "$unit" ] && grep -q '^# Managed by MSHELL wifi-tools$' "$unit"; then
            if [ -L "$wants" ] && [ "$(readlink "$wants")" = /usr/lib/systemd/system/mshell-wifi.service ]; then rm -f "$wants"; fi
            rm -f "$unit" "$app/wpa.conf"
            echo 'wifi-tools: removed managed DSM service and credential (Wi-Fi disabled)'
        else
            echo 'wifi-tools: no wireless configuration; skip DSM service'
        fi
        exit 0
    fi
    [ -s "$addon/wifi-tools.tgz" ] && [ -s "$addon/wifi-dsm-connect.sh" ] || { echo 'wifi-tools: DSM payload missing' >&2; exit 1; }
    mkdir -p "$app" "$(dirname "$unit")" "$(dirname "$wants")"
    chmod 0700 "$app"
    cp "$config" "$app/wpa.conf"
    chmod 0600 "$app/wpa.conf"
    cp "$addon/wifi-tools.tgz" "$app/wifi-tools.tgz"
    cp "$addon/wifi-dsm-connect.sh" "$app/wifi-dsm-connect.sh"
    chmod 0600 "$app/wifi-tools.tgz"
    chmod 0755 "$app/wifi-dsm-connect.sh"
    cat > "$unit" <<'UNIT_EOF'
# Managed by MSHELL wifi-tools
[Unit]
Description=MSHELL Wi-Fi connection
After=systemd-udevd.service

[Service]
Type=oneshot
ExecStart=/bin/sh /usr/local/libexec/mshell-wifi/wifi-dsm-connect.sh
TimeoutStartSec=420
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
UNIT_EOF
    chmod 0644 "$unit"
    ln -sfn /usr/lib/systemd/system/mshell-wifi.service "$wants"
    echo 'wifi-tools: DSM Wi-Fi service staged'
    ;;
esac
