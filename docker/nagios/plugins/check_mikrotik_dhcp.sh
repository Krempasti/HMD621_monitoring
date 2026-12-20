#!/bin/sh
# Checks the DHCP lease usage of a MikroTik RouterOS device.
# Usage: check_mikrotik_dhcp.sh <host> <community> <pool size> <warn> <crit>
#
# RouterOS reports the number of active DHCP leases as mtxrDHCPLeaseCount
# (1.3.6.1.4.1.14988.1.1.6.1, Gauge32) and nothing about the size of the pool:
# the size is a property of the RouterOS configuration, not of the MIB, so the
# check takes it as an argument. The usage in percent is the lease count
# against that size, the thresholds are the percentages of the pool.
# An absent object is UNKNOWN instead of OK, a device without the object would
# otherwise look healthy.
# Exit codes: 0 OK, 1 WARNING, 2 CRITICAL, 3 UNKNOWN.

set -eu

if [ "$#" -ne 5 ]; then
  echo "UNKNOWN - usage: $0 <host> <community> <pool size> <warn> <crit>"
  exit 3
fi

HOST="$1"
COMMUNITY="$2"
POOL="$3"
WARN="$4"
CRIT="$5"

case "$POOL" in
  ''|*[!0-9]*)
    echo "UNKNOWN - the pool size $POOL is not a number"
    exit 3
    ;;
esac
if [ "$POOL" -le 0 ]; then
  echo "UNKNOWN - the pool size $POOL must be greater than zero"
  exit 3
fi

# sysUpTime tells apart an unreachable device from a missing object below.
if ! snmpget -v2c -c "$COMMUNITY" -t 5 -r 0 -On "$HOST" 1.3.6.1.2.1.1.3.0 >/dev/null 2>&1; then
  echo "UNKNOWN - SNMP query to $HOST failed"
  exit 3
fi

# The last field of "OID = Gauge32: 33" is the value.
answer=$(snmpget -v2c -c "$COMMUNITY" -t 5 -r 0 -On "$HOST" 1.3.6.1.4.1.14988.1.1.6.1.0 2>/dev/null) || answer=""
leases=${answer##* }
case "$leases" in
  ''|*[!0-9]*)
    echo "UNKNOWN - no mtxrDHCPLeaseCount object on $HOST, confirm MIKROTIK-MIB on the device"
    exit 3
    ;;
esac

# The usage in percent decides the state. The lease counts that correspond to
# the percentages give the graph in the web interface an absolute reference.
values=$(awk -v leases="$leases" -v pool="$POOL" -v warn="$WARN" -v crit="$CRIT" 'BEGIN {
  printf "%d %d %d\n", int(leases * 100 / pool + 0.5), int(pool * warn / 100 + 0.5), int(pool * crit / 100 + 0.5)
}')
set -- $values
percent="$1"
warn_leases="$2"
crit_leases="$3"

perf="leases=${leases};${warn_leases};${crit_leases};0;${POOL} pool_used=${percent}%;${WARN};${CRIT};0;100"
if [ "$percent" -ge "$CRIT" ]; then
  echo "CRITICAL - ${leases} of ${POOL} DHCP leases used (${percent}%) | $perf"
  exit 2
fi
if [ "$percent" -ge "$WARN" ]; then
  echo "WARNING - ${leases} of ${POOL} DHCP leases used (${percent}%) | $perf"
  exit 1
fi
echo "OK - ${leases} of ${POOL} DHCP leases used (${percent}%) | $perf"
exit 0
