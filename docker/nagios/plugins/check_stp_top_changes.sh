#!/bin/sh
# Checks the spanning tree topology change rate of a Cisco switch via
# BRIDGE-MIB dot1dStpTopChanges (1.3.6.1.2.1.17.2.4.0, Counter32).
# Usage: check_stp_top_changes.sh <host> <community> <vlan> <warn> <crit> <state dir>
#
# The rate is the counter delta since the previous check, normalized to
# changes per 5 minutes. The previous value and its timestamp are kept in
# a state file in the nagios-var volume, so the first check after a state
# loss only stores the baseline and reports UNKNOWN. A decreasing counter
# means the device was reset and is treated the same way.
#
# VLAN 0 queries the default context with the plain community. A real
# VLAN id queries that VLAN context through the Cisco community@vlan
# syntax.
#
# Exit codes: 0 OK, 1 WARNING, 2 CRITICAL, 3 UNKNOWN.

set -eu

if [ "$#" -ne 6 ]; then
  echo "UNKNOWN - usage: $0 <host> <community> <vlan> <warn> <crit> <state dir>"
  exit 3
fi

HOST="$1"
COMMUNITY="$2"
VLAN="$3"
WARN="$4"
CRIT="$5"
STATE_DIR="$6"

if [ "$VLAN" != "0" ]; then
  COMMUNITY="$COMMUNITY@$VLAN"
fi

if ! mkdir -p "$STATE_DIR" 2>/dev/null; then
  echo "UNKNOWN - cannot create the state directory $STATE_DIR"
  exit 3
fi

# The host name in the file name: keep the name readable, fold the rest.
SAFE_HOST=$(printf '%s' "$HOST" | tr -c 'A-Za-z0-9_-' '_')
STATE_FILE="$STATE_DIR/${SAFE_HOST}_vlan${VLAN}.state"

if ! VALUE=$(snmpget -v2c -c "$COMMUNITY" -t 5 -r 0 -On "$HOST" 1.3.6.1.2.1.17.2.4.0 2>/dev/null \
    | awk '{ v = $NF; gsub(/[^0-9]/, "", v); print v; exit }'); then
  echo "UNKNOWN - SNMP query to $HOST failed"
  exit 3
fi

case "$VALUE" in
  ''|*[!0-9]*)
    echo "UNKNOWN - no dot1dStpTopChanges on $HOST (VLAN $VLAN)"
    exit 3
    ;;
esac

NOW=$(date +%s)

store_state() {
  tmp="$STATE_FILE.tmp.$$"
  printf '%s %s\n' "$VALUE" "$NOW" > "$tmp"
  mv "$tmp" "$STATE_FILE"
}

PREV=""
PREV_TS=""
if [ -r "$STATE_FILE" ]; then
  # shellcheck disable=SC2086
  set -- $(cat "$STATE_FILE")
  PREV="${1:-}"
  PREV_TS="${2:-}"
  set --
fi

case "$PREV" in
  ''|*[!0-9]*)
    store_state
    echo "UNKNOWN - baseline stored for $HOST (VLAN $VLAN): dot1dStpTopChanges=$VALUE"
    exit 3
    ;;
esac
case "$PREV_TS" in
  ''|*[!0-9]*)
    store_state
    echo "UNKNOWN - baseline stored for $HOST (VLAN $VLAN): dot1dStpTopChanges=$VALUE"
    exit 3
    ;;
esac

ELAPSED=$((NOW - PREV_TS))
if [ "$ELAPSED" -le 0 ]; then
  echo "UNKNOWN - stored timestamp of $HOST (VLAN $VLAN) is not in the past"
  exit 3
fi

if [ "$VALUE" -lt "$PREV" ]; then
  store_state
  echo "UNKNOWN - counter of $HOST (VLAN $VLAN) was reset, baseline stored: dot1dStpTopChanges=$VALUE"
  exit 3
fi

DELTA=$((VALUE - PREV))
RATE=$(awk -v delta="$DELTA" -v elapsed="$ELAPSED" 'BEGIN { printf "%d", delta * 300 / elapsed }')

store_state

perf="stp_top_changes=${RATE}/5min;$WARN;$CRIT;0; stp_top_changes_total=$VALUE"
if [ "$RATE" -ge "$CRIT" ]; then
  echo "CRITICAL - STP topology changes on $HOST (VLAN $VLAN): $DELTA in ${ELAPSED}s, rate $RATE/5min | $perf"
  exit 2
fi
if [ "$RATE" -ge "$WARN" ]; then
  echo "WARNING - STP topology changes on $HOST (VLAN $VLAN): $DELTA in ${ELAPSED}s, rate $RATE/5min | $perf"
  exit 1
fi

echo "OK - STP topology changes on $HOST (VLAN $VLAN): $DELTA in ${ELAPSED}s, rate $RATE/5min | $perf"
exit 0
