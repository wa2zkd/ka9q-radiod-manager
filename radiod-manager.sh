#!/bin/bash
set -o pipefail
umask 077

fail() {
    echo "ERROR: $*" >&2
    exit 1
}

mapfile -t SERVICES < <(
    systemctl list-units --type=service --state=running --no-legend --plain 'radiod*.service' |
    awk '$1 ~ /^radiod(@[^[:space:]]+)?\.service$/ { print $1 }'
)

case ${#SERVICES[@]} in
    0) fail "No running radiod services found." ;;
    1) SERVICE=${SERVICES[0]} ;;
    *)
        echo "Select radiod instance:"
        select SERVICE in "${SERVICES[@]}"; do
            [[ -n "$SERVICE" ]] && break
        done
        [[ -n "$SERVICE" ]] || exit 1
        ;;
esac

find_config() {
    local pid argument config=
    pid=$(systemctl show "$SERVICE" -p MainPID --value) || return 1
    [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
    while IFS= read -r -d '' argument; do
        if [[ "$argument" =~ ^/etc/radio/[^/]+\.conf$ ]]; then
            [[ -z "$config" ]] || return 1
            config=$argument
        fi
    done < "/proc/$pid/cmdline" || return 1
    [[ -f "$config" && -r "$config" && ! -L "$config" ]] || return 1
    printf '%s\n' "$config"
}

CONF=$(find_config) || fail "Expected one readable configuration in /etc/radio."
TEMP=$(mktemp -d) || exit 1
trap 'rm -rf -- "$TEMP"' EXIT
WORK=$TEMP/config
ORIGINAL=$TEMP/original
cp "$CONF" "$ORIGINAL" && cp "$ORIGINAL" "$WORK" || exit 1

groups() {
    awk '
    function emit() {
        if (name != "" && tolower(name) != "global" && !hardware)
            print name
    }
    /^[[:space:]]*\[[^]]+\]/ {
        emit()
        name=$0
        sub(/^[[:space:]]*\[/,"",name)
        sub(/\].*$/,"",name)
        gsub(/^[[:space:]]+|[[:space:]]+$/,"",name)
        if (name == "" || seen[tolower(name)]++) exit 1
        hardware=0
        next
    }
    tolower($0) ~ /^[[:space:]]*device[[:space:]]*=/ { hardware=1 }
    END { emit() }
    ' "$WORK"
}

groups > "$TEMP/groups" || fail "Check for empty or duplicate section names."
mapfile -t GROUPS_LIST < "$TEMP/groups"
(( ${#GROUPS_LIST[@]} )) || fail "No receiver groups found."

group_state() {
    TARGET="$1" awk -v value="$2" '
    function finish() {
        if (value && active && !found) print "disable = " value
    }
    /^[[:space:]]*\[[^]]+\]/ {
        finish()
        name=$0
        sub(/^[[:space:]]*\[/,"",name)
        sub(/\].*$/,"",name)
        gsub(/^[[:space:]]+|[[:space:]]+$/,"",name)
        active=(":" name == ":" ENVIRON["TARGET"])
        found=0
    }
    active && tolower($0) ~ /^[[:space:]]*disable[[:space:]]*=/ {
        found=1
        match($0,/^[^=]*=[[:space:]]*/)
        prefix=substr($0,1,RLENGTH)
        rest=substr($0,RLENGTH+1)
        state=tolower(rest)
        sub(/[[:space:]#;].*$/,"",state)
        sub(/^[^[:space:]#;]*/,"",rest)
        if (value) $0=prefix value rest
    }
    value { print }
    END {
        finish()
        if (!value) print (state ~ /^(yes|true|1|on)$/ ? "DISABLED" : "ENABLED")
    }
    ' "$WORK"
}

set_state() {
    group_state "$1" "$2" > "$WORK.new" && mv "$WORK.new" "$WORK" ||
        fail "Cannot update working copy."
}

restart_radio() {
    echo "Restarting $SERVICE..."
    if sudo systemctl restart "$SERVICE"; then
        sleep 2
        if systemctl is-active --quiet "$SERVICE"; then
            echo "SUCCESS: radiod is running."
            return 0
        fi
    fi
    echo "ERROR: radiod failed to start."
    sudo journalctl -u "$SERVICE" -n 20 --no-pager
    return 1
}

save_config() {
    local backup staged
    if cmp -s "$WORK" "$ORIGINAL"; then
        echo "No changes to save."
        return
    fi
    [[ "$(find_config)" == "$CONF" ]] && cmp -s "$CONF" "$ORIGINAL" ||
        { echo "Config changed externally or service changed. Save cancelled."; return 1; }
    backup="$CONF.bak.$(date +%Y%m%d-%H%M%S-%N)"
    staged=$(sudo mktemp "$CONF.tmp.XXXXXXXX") || return 1
    if ! sudo cp -a "$CONF" "$backup" ||
       ! sudo cp -a "$backup" "$staged" ||
       ! sudo cp "$WORK" "$staged" ||
       ! cmp -s "$ORIGINAL" "$backup" ||
       ! cmp -s "$ORIGINAL" "$CONF" ||
       ! sudo mv -T "$staged" "$CONF"; then
        sudo rm -f "$staged"
        echo "ERROR: Configuration save failed."
        return 1
    fi
    echo "Backup: $backup"
    if restart_radio; then
        cp "$WORK" "$ORIGINAL" || exit 1
    else
        echo "Restoring previous configuration..."
        cmp -s "$WORK" "$CONF" || fail "Config changed. Check $CONF and $backup."
        staged=$(sudo mktemp "$CONF.tmp.XXXXXXXX") || fail "Restore manually from $backup."
        sudo cp -a "$backup" "$staged" && sudo mv -T "$staged" "$CONF" ||
            fail "Restore manually from $backup."
        restart_radio || fail "Configuration restored. Check service logs."
    fi
}

while true; do
    [[ -t 1 ]] && clear
    printf '\nRADIOD GROUP MANAGER\nService: %s\nConfig: %s\n' "$SERVICE" "$CONF"
    for index in "${!GROUPS_LIST[@]}"; do
        group=${GROUPS_LIST[index]}
        state=$(group_state "$group") || exit 1
        printf '%2d. %-20s %s\n' "$((index+1))" "$group" "$state"
    done
    echo "A - Enable all groups     D - Disable all groups"
    echo "S - Save and restart      R - Restart without saving"
    echo "V - View service status   Q - Quit without saving"
    cmp -s "$WORK" "$ORIGINAL" || echo "UNSAVED CONFIGURATION CHANGES"
    read -rp "Selection: " choice || exit 0
    case "$choice" in
        a|A|d|D)
            value=no
            [[ "$choice" == [dD] ]] && value=yes
            for group in "${GROUPS_LIST[@]}"; do
                set_state "$group" "$value"
            done
            ;;
        s|S) save_config; read -rp "Press Enter..." ;;
        r|R) restart_radio; read -rp "Press Enter..." ;;
        v|V) systemctl status "$SERVICE" --no-pager -l; read -rp "Press Enter..." ;;
        q|Q) exit 0 ;;
        *)
            if [[ "$choice" =~ ^[1-9][0-9]{0,8}$ ]] &&
               (( choice <= ${#GROUPS_LIST[@]} )); then
                group=${GROUPS_LIST[choice-1]}
                state=$(group_state "$group") || exit 1
                if [[ "$state" == DISABLED ]]; then
                    set_state "$group" no
                else
                    set_state "$group" yes
                fi
            fi
            ;;
    esac
done
