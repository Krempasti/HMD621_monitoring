#!/bin/sh
# Sends a Nagios host or service notification to the Telegram chat.
# Invoked by the notification commands in nagios/conf.d/notifications.cfg,
# see docs/notifications.md.
#
# Usage: notify_telegram.sh <host|service> <type> <host_name> <host_alias>
#                           <service> <state> <output> <date_time>
#
# All arguments are plain Nagios macros, never secret values. The bot token
# and the chat id are read from a file that the entrypoint writes from the
# Docker secrets. They never appear in the arguments, the environment or the
# log: curl gets the request URL from a private config file.
#
# A missing or empty configuration skips the notification with exit code 0,
# so the alerts degrade gracefully instead of flooding the log of the core.

set -eu
umask 077

CONF=/usr/local/nagios/etc/telegram.conf

kind="${1:-service}"
type="${2:-PROBLEM}"
host_name="${3:-}"
host_alias="${4:-}"
service="${5:-}"
state="${6:-}"
output="${7:-}"
date_time="${8:-}"

if [ ! -r "$CONF" ]; then
  echo "notify_telegram: $CONF is missing, notification skipped" >&2
  exit 0
fi
token="$(sed -n 's/^TELEGRAM_BOT_TOKEN=//p' "$CONF" | head -n 1)"
chat_id="$(sed -n 's/^TELEGRAM_CHAT_ID=//p' "$CONF" | head -n 1)"
if [ -z "$token" ] || [ -z "$chat_id" ]; then
  echo "notify_telegram: the token or the chat id is empty, notification skipped" >&2
  exit 0
fi

case "$state" in
  OK|UP)               icon="🟢" ;;
  WARNING)             icon="⚠️" ;;
  CRITICAL|DOWN)       icon="🔴" ;;
  UNKNOWN|UNREACHABLE) icon="❓" ;;
  *)                   icon="ℹ️" ;;
esac

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
message_file="$tmp_dir/message.txt"
config_file="$tmp_dir/curl.config"

{
  if [ "$kind" = "host" ]; then
    printf '%s HMD621 %s: %s\n' "$icon" "$state" "${host_alias:-$host_name}"
  else
    printf '%s HMD621 %s: %s / %s\n' "$icon" "$state" "${host_alias:-$host_name}" "$service"
  fi
  printf 'Type: %s\n' "$type"
  printf 'Host: %s\n' "$host_name"
  if [ "$kind" != "host" ]; then
    printf 'Service: %s\n' "$service"
  fi
  printf 'Output: %s\n' "$output"
  printf 'Time: %s\n' "$date_time"
} > "$message_file"

# printf is a shell builtin, so the token never shows up in the process list.
printf 'url = "https://api.telegram.org/bot%s/sendMessage"\ndata-urlencode = "chat_id=%s"\n' \
  "$token" "$chat_id" > "$config_file"

curl -sS -f --max-time 20 --config "$config_file" \
  --data-urlencode "text@$message_file" >/dev/null
