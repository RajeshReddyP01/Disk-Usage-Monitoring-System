#!/usr/bin/env bash
#
# check_disk.sh — Monitor disk usage and send alerts when usage exceeds threshold
#
# Usage:
#   ./check_disk.sh [options]
#
# Options:
#   -t, --threshold PERCENT   Alert threshold (default: 80)
#   -m, --mount-point PATH    Check only this mount point (e.g., /, /home)
#   -e, --email EMAIL         Send alert email to this address
#   -s, --slack WEBHOOK_URL   Send alert to Slack via webhook
#   -q, --quiet               Only output on alerts (for cron usage)
#   -h, --help                Show this help message
#
# Examples:
#   ./check_disk.sh                          # Check all mounts, default 80% threshold
#   ./check_disk.sh -t 90                    # Alert at 90% usage
#   ./check_disk.sh -m / -e admin@example.com  # Check root only, email alert
#   ./check_disk.sh -s https://hooks.slack.com/...   # Slack alert
#
# Exit codes:
#   0 — All disks below threshold
#   1 — At least one disk exceeds threshold
#   2 — Invalid arguments

set -o pipefail

# ─── Configuration ──────────────────────────────────────────────────────────

THRESHOLD=80
MOUNT_POINT=""
EMAIL=""
SLACK_WEBHOOK=""
QUIET=false

# ─── Help ───────────────────────────────────────────────────────────────────

show_help() {
    sed -n '/^#/p; /^$/q' "$0" | sed 's/^# //; s/^#$//'
    exit 0
}

# ─── Parse Arguments ────────────────────────────────────────────────────────

while [[ $# -gt 0 ]]; do
    case "$1" in
        -t|--threshold)
            THRESHOLD="$2"
            shift 2
            ;;
        -m|--mount-point)
            MOUNT_POINT="$2"
            shift 2
            ;;
        -e|--email)
            EMAIL="$2"
            shift 2
            ;;
        -s|--slack)
            SLACK_WEBHOOK="$2"
            shift 2
            ;;
        -q|--quiet)
            QUIET=true
            shift
            ;;
        -h|--help)
            show_help
            ;;
        *)
            echo "Error: Unknown option '$1'" >&2
            echo "Usage: $0 [-t threshold] [-m mount] [-e email] [-s slack_url] [-q]" >&2
            exit 2
            ;;
    esac
done

# Validate threshold
if ! [[ "$THRESHOLD" =~ ^[0-9]+$ ]] || [[ "$THRESHOLD" -lt 1 ]] || [[ "$THRESHOLD" -gt 100 ]]; then
    echo "Error: Threshold must be an integer between 1 and 100." >&2
    exit 2
fi

# ─── Lock File (prevents concurrent runs via cron) ─────────────────────────

LOCKFILE="/tmp/check_disk.lock"

cleanup() {
    rm -f "$LOCKFILE"
}

if ! mkdir "$LOCKFILE" 2>/dev/null; then
    echo "Error: Another instance is already running (lock: $LOCKFILE)." >&2
    exit 1
fi
trap cleanup EXIT

# ─── Detect OS and Disk Command ─────────────────────────────────────────────

# Gather disk usage. Use -Pk for POSIX output with 1024-byte blocks
# (works on both Linux and macOS). We exclude pseudo filesystems.
get_disk_info() {
    if ! command -v df &>/dev/null; then
        echo "Error: 'df' command not found." >&2
        exit 1
    fi

    if [[ -n "$MOUNT_POINT" ]]; then
        df -Pk "$MOUNT_POINT" 2>/dev/null
    elif [[ "$(uname)" == "Darwin" ]]; then
        # macOS df doesn't support -x flags
        df -Pk 2>/dev/null
    else
        # Exclude pseudo filesystems on Linux
        df -Pk -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null
    fi
}

# ─── Format Alert Message ───────────────────────────────────────────────────

ALERT_LINES=()
OVER_THRESHOLD=false
PARSED_COUNT=0

while IFS= read -r line; do
    # Skip header line
    if [[ "$line" == Filesystem* ]]; then
        continue
    fi

    # Parse df -P output: Filesystem 1024-blocks Used Available Capacity Mounted-on
    read -r fs blocks used avail capacity_percent mount <<< "$line"

    # Strip trailing '%' from capacity
    capacity="${capacity_percent%\%}"

    # Skip if we couldn't parse a valid number
    if ! [[ "$capacity" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
        continue
    fi

    ((PARSED_COUNT++))

    used_mb=$(( used / 1024 ))
    avail_mb=$(( avail / 1024 ))
    total_mb=$(( (used + avail) / 1024 ))

    if [[ "$capacity" -ge "$THRESHOLD" ]]; then
        OVER_THRESHOLD=true
        ALERT_LINES+=(
"⚠️  ALERT: $mount is at ${capacity}% usage!
   Mount:      $mount
   Total:      ${total_mb} MB
   Used:       ${used_mb} MB
   Available:  ${avail_mb} MB
   Threshold:  ${THRESHOLD}%")
    else
        if ! $QUIET; then
            echo "✅ $mount — ${capacity}% used (${avail_mb} MB free)"
        fi
    fi
done < <(get_disk_info | tail -n +2)

# ─── Check for empty results ────────────────────────────────────────────────

if [[ "$PARSED_COUNT" -eq 0 ]]; then
    echo "Warning: No mount points were parsed. Check the mount point or 'df' output." >&2
    exit 1
fi

# ─── Output ─────────────────────────────────────────────────────────────────

if $OVER_THRESHOLD; then
    SEP="────────────────────────────────────────"
    MESSAGE="Disk Usage Alert — Threshold: ${THRESHOLD}%"
    FULL_ALERT="$MESSAGE
$SEP
$(printf '%s\n\n' "${ALERT_LINES[@]}")"

    echo ""
    echo "$FULL_ALERT" >&2

    # ── Email Alert ──
    if [[ -n "$EMAIL" ]]; then
        if command -v mail &>/dev/null; then
            echo "$FULL_ALERT" | mail -s "$MESSAGE" "$EMAIL"
            echo "   📧 Alert emailed to $EMAIL"
        else
            echo "   ⚠️  'mail' command not found. Cannot send email alert." >&2
        fi
    fi

    # ── Slack Alert ──
    if [[ -n "$SLACK_WEBHOOK" ]]; then
        if command -v curl &>/dev/null; then
            # Build Slack payload
            SLACK_PAYLOAD="{\"text\":\"\`\`\`${FULL_ALERT}\`\`\`\"}"
            if curl -s -X POST -H 'Content-type: application/json' \
                --data "$SLACK_PAYLOAD" "$SLACK_WEBHOOK" &>/dev/null; then
                echo "   💬 Slack alert sent"
            else
                echo "   ⚠️  Failed to send Slack alert." >&2
            fi
        else
            echo "   ⚠️  'curl' not found. Cannot send Slack alert." >&2
        fi
    fi

    exit 1
else
    if ! $QUIET; then
        echo ""
        echo "✅ All disks are below ${THRESHOLD}% usage."
    fi
    exit 0
fi
