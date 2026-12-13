#!/bin/sh
# Checks the operational status of the interface that carries a local address.
# Usage: check_mikrotik_uplink.sh <host> <community> <local address>
#
# The uplink is identified by the address it carries, not by an interface
# name: the name is a property of the RouterOS configuration and changes with
# a rename, the address is the one the monitoring already knows. The ifIndex is
# read from ipAdEntIfIndex (1.3.6.1.2.1.4.20.1.2), the state from ifOperStatus
# (1.3.6.1.2.1.2.2.1.8). The name in the output is the ifDescr
# (1.3.6.1.2.1.2.2.1.2) of the resolved interface, so the first check of a new
# device also reveals the interface it monitors.
#
# The address has to be the one of the link to the peer, so the check follows
# the link when the port is renamed or replaced. When the address is configured
# on a bridge, the bridge stays up while one of its member ports is up, a down
# member is then not reported by this check. Such a device needs a per port
# service with check_ifoper_by_name.sh.
# Exit codes: 0 OK, 2 CRITICAL, 3 UNKNOWN.

set -eu

if [ "$#" -ne 3 ]; then
  echo "UNKNOWN - usage: $0 <host> <community> <local address>"
  exit 3
fi

HOST="$1"
COMMUNITY="$2"
ADDR="$3"

case "$ADDR" in
  ''|*[!0-9.]*)
    echo "UNKNOWN - the address $ADDR is not a number in the dotted form"
    exit 3
    ;;
esac

# Prints the numeric value of a scalar OID, nothing when the object is absent.
snmp_value() {
  answer=$(snmpget -v2c -c "$COMMUNITY" -t 5 -r 0 -On "$HOST" "$1" 2>/dev/null) || return 0
  value=${answer##* }
  case "$value" in
    ''|*[!0-9-]*) return 0 ;;
  esac
  printf '%s' "$value"
}

# sysUpTime tells apart an unreachable device from a missing object below.
if ! snmpget -v2c -c "$COMMUNITY" -t 5 -r 0 -On "$HOST" 1.3.6.1.2.1.1.3.0 >/dev/null 2>&1; then
  echo "UNKNOWN - SNMP query to $HOST failed"
  exit 3
fi

INDEX=$(snmp_value "1.3.6.1.2.1.4.20.1.2.$ADDR")
if [ -z "$INDEX" ]; then
  echo "UNKNOWN - the address $ADDR is not configured on $HOST"
  exit 3
fi

# ifDescr is only used in the message, a missing one does not change the state.
descr=$(snmpget -v2c -c "$COMMUNITY" -t 5 -r 0 -On "$HOST" "1.3.6.1.2.1.2.2.1.2.$INDEX" 2>/dev/null) || descr=""
descr=$(printf '%s\n' "$descr" | sed -e 's/^[^=]*= *//' -e 's/^[A-Za-z][A-Za-z0-9-]*: *//' -e 's/^"//' -e 's/"$//')
if [ -n "$descr" ]; then
  label="$descr (ifIndex $INDEX)"
else
  label="ifIndex $INDEX"
fi

OPER=$(snmp_value "1.3.6.1.2.1.2.2.1.8.$INDEX")
if [ -z "$OPER" ]; then
  echo "UNKNOWN - no ifOperStatus for $label on $HOST"
  exit 3
fi
ADMIN=$(snmp_value "1.3.6.1.2.1.2.2.1.7.$INDEX")
admin_text="$ADMIN"
if [ -z "$ADMIN" ]; then
  admin_text="n/a"
fi

perf="ifoper=${OPER}"
if [ -n "$ADMIN" ]; then
  perf="$perf ifadmin=${ADMIN}"
fi

if [ "$OPER" -eq 1 ]; then
  echo "OK - address $ADDR on $label is up (admin=$admin_text) | $perf"
  exit 0
fi

echo "CRITICAL - address $ADDR on $label is not up: ifOperStatus=$OPER (admin=$admin_text) | $perf"
exit 2
