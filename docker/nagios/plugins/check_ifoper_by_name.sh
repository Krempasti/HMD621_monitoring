#!/bin/sh
# Checks the operational status of a named interface via IF-MIB.
# Usage: check_ifoper_by_name.sh <host> <community> <interface name>
#
# The ifIndex is resolved from ifDescr at check time, so the configuration
# carries interface names and stays valid when indexes change. The result
# is OK only for ifOperStatus 1 (up); every other value is CRITICAL.
# Exit codes: 0 OK, 2 CRITICAL, 3 UNKNOWN.

set -eu

if [ "$#" -ne 3 ]; then
  echo "UNKNOWN - usage: $0 <host> <community> <interface name>"
  exit 3
fi

HOST="$1"
COMMUNITY="$2"
IFNAME="$3"

# ifDescr (1.3.6.1.2.1.2.2.1.2): the index is the last OID component, the
# name is the last field of the line. The trailing field also holds the
# name in the quoted "STRING: ..." form, so quotes are stripped.
if ! TABLE=$(snmpwalk -v2c -c "$COMMUNITY" -t 5 -r 0 -On "$HOST" 1.3.6.1.2.1.2.2.1.2 2>/dev/null); then
  echo "UNKNOWN - SNMP query to $HOST failed"
  exit 3
fi

INDEX=$(printf '%s\n' "$TABLE" | awk -v name="$IFNAME" '
  {
    v = $NF
    gsub(/"/, "", v)
    if (v == name) {
      n = split($1, p, ".")
      print p[n]
      exit
    }
  }')

if [ -z "$INDEX" ]; then
  echo "UNKNOWN - interface $IFNAME not found on $HOST"
  exit 3
fi

# ifAdminStatus (1.3.6.1.2.1.2.2.1.7) is only reported, ifOperStatus
# (1.3.6.1.2.1.2.2.1.8) decides: 1 means up, anything else is not serving.
get_value() {
  snmpget -v2c -c "$COMMUNITY" -t 5 -r 0 -On "$HOST" "$1" 2>/dev/null \
    | awk '{ v = $NF; gsub(/[^0-9-]/, "", v); print v; exit }'
}

if ! OPER=$(get_value "1.3.6.1.2.1.2.2.1.8.$INDEX"); then
  echo "UNKNOWN - SNMP query to $HOST failed"
  exit 3
fi
ADMIN=$(get_value "1.3.6.1.2.1.2.2.1.7.$INDEX" || true)

case "$OPER" in
  ''|*[!0-9-]*)
    echo "UNKNOWN - no ifOperStatus for $IFNAME (ifIndex $INDEX) on $HOST"
    exit 3
    ;;
esac

perf="ifoper=$OPER"
if [ "$OPER" -eq 1 ]; then
  echo "OK - $IFNAME is up (admin=$ADMIN) | $perf"
  exit 0
fi

echo "CRITICAL - $IFNAME is not up: ifOperStatus=$OPER (admin=$ADMIN) | $perf"
exit 2
