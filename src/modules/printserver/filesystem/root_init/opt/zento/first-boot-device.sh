#!/usr/bin/env bash
# First-boot device init for a Zento print-server Pi.
#
# Reads /boot/firmware/zento-device.txt (KEY=value pairs). If HOSTNAME
# is set, applies it via hostnamectl. If TS_AUTHKEY is set + looks like
# a real key, brings up tailscale with that key. Marks itself done so
# subsequent boots are a no-op.
#
# Run as root by zento-device-init.service.

set -u

DEVICE_FILE=/boot/firmware/zento-device.txt
DONE_MARKER=/var/lib/zento/device-init.done
LOG_PREFIX="zento-device-init:"

mkdir -p "$(dirname "$DONE_MARKER")"

if [ ! -f "$DEVICE_FILE" ]; then
    echo "$LOG_PREFIX no $DEVICE_FILE — leaving Pi untouched"
    touch "$DONE_MARKER"
    exit 0
fi

# Parse KEY=value, skipping blank lines + comments. Don't `source` the
# file — operator-supplied content shouldn't be evaluated as bash.
HOSTNAME_VAL=""
TS_AUTHKEY_VAL=""
while IFS='=' read -r key val; do
    key="${key// /}"
    val="${val#"${val%%[![:space:]]*}"}"   # ltrim
    val="${val%"${val##*[![:space:]]}"}"   # rtrim
    case "$key" in
        ''|\#*) continue ;;
        HOSTNAME)   HOSTNAME_VAL="$val" ;;
        TS_AUTHKEY) TS_AUTHKEY_VAL="$val" ;;
    esac
done < "$DEVICE_FILE"

# --- Hostname ---------------------------------------------------------
if [ -n "$HOSTNAME_VAL" ]; then
    echo "$LOG_PREFIX setting hostname to $HOSTNAME_VAL"
    hostnamectl set-hostname "$HOSTNAME_VAL" || true
    # Keep /etc/hosts in lockstep so sudo doesn't whine about
    # "unable to resolve host".
    sed -i "s/^127\.0\.1\.1.*/127.0.1.1\t$HOSTNAME_VAL/" /etc/hosts || true
else
    echo "$LOG_PREFIX HOSTNAME blank — keeping default"
fi

# --- Tailscale --------------------------------------------------------
# Skip if blank or still the placeholder. Real keys start with
# "tskey-" — anything else is a paste error and we'd rather no-op
# than burn the auth key on a bad invocation.
if [ -n "$TS_AUTHKEY_VAL" ] && [[ "$TS_AUTHKEY_VAL" == tskey-* ]]; then
    HOSTNAME_FOR_TS="${HOSTNAME_VAL:-$(hostname)}"
    echo "$LOG_PREFIX bringing up tailscale as $HOSTNAME_FOR_TS"
    # --ssh enables tailscale SSH so the operator can reach the Pi via
    # the tailnet without exposing port 22 to the LAN.
    tailscale up \
        --authkey="$TS_AUTHKEY_VAL" \
        --hostname="$HOSTNAME_FOR_TS" \
        --ssh \
        --accept-routes || echo "$LOG_PREFIX tailscale up failed (continuing)"
else
    echo "$LOG_PREFIX TS_AUTHKEY blank or placeholder — skipping tailscale"
fi

# Done — drop the marker so the service short-circuits next boot.
touch "$DONE_MARKER"
echo "$LOG_PREFIX complete"
