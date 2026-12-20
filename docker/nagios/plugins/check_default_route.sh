#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
    echo "UNKNOWN - usage: $0 <host> <community>"
    exit 3
fi

HOST="$1"
COMMUNITY="$2"

# ipRouteNextHop for 0.0.0.0 (1.3.6.1.2.1.4.21.1.7.0.0.0.0)
if ! NEXT_HOP=$(snmpget -v2c -c "$COMMUNITY" -Oqv "$HOST" 1.3.6.1.2.1.4.21.1.7.0.0.0.0 2>/dev/null); then
    echo "UNKNOWN - SNMP query to $HOST failed"
    exit 3
fi

case "$NEXT_HOP" in
    ""|*"No Such"*)
        echo "CRITICAL - default route (0.0.0.0) is missing in ipRouteTable"
        exit 2
        ;;
esac

if ping -c 2 -W 1 "$NEXT_HOP" >/dev/null 2>&1; then
    echo "OK - default route present, next-hop $NEXT_HOP is reachable"
    exit 0
else
    echo "CRITICAL - default route points to $NEXT_HOP, next-hop unreachable"
    exit 2
fi
