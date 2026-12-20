#!/bin/sh
# Checks port security violations of a Cisco switch via CISCO-PORT-SECURITY-MIB.
# Usage: check_cisco_port_security.sh <host> <community> <warning>
# Reads cpsIfViolationCount (1.3.6.1.4.1.9.9.315.1.2.1.1.9), a per interface
# Counter32, and reports the violations that appeared since the previous run.
# The last counter values are kept in a state file per host. A violation is a
# WARNING, the planned check defines no critical state.
# Exit codes: 0 OK, 1 WARNING, 3 UNKNOWN.

set -eu

if [ "$#" -ne 3 ]; then
  echo "UNKNOWN - usage: $0 <host> <community> <warning>"
  exit 3
fi

HOST="$1"
COMMUNITY="$2"
WARN="$3"

OID="1.3.6.1.4.1.9.9.315.1.2.1.1.9"
STATEDIR="/usr/local/nagios/var/check_cisco_port_security"
STATE="$STATEDIR/$HOST.state"

# cpsIfViolationCount: one Counter32 per ifIndex. The table is empty when port
# security is not configured or not supported on the switch.
if ! TABLE=$(snmpwalk -v2c -c "$COMMUNITY" -On -Oq "$HOST" "$OID" 2>/dev/null); then
  echo "UNKNOWN - SNMP query to $HOST failed"
  exit 3
fi

if [ -z "$TABLE" ]; then
  echo "UNKNOWN - no port security interfaces reported, port security is not configured or not supported"
  exit 3
fi

if ! mkdir -p "$STATEDIR" 2>/dev/null || [ ! -w "$STATEDIR" ]; then
  echo "UNKNOWN - state directory $STATEDIR is not writable"
  exit 3
fi

if [ -f "$STATE" ]; then FIRST=0; else FIRST=1; fi

# Interface names, best effort, so the output names the port instead of the
# ifIndex. ifDescr (1.3.6.1.2.1.2.2.1.2) is present on Cisco IOS.
NAMES=$(snmpwalk -v2c -c "$COMMUNITY" -On -Oq "$HOST" 1.3.6.1.2.1.2.2.1.2 2>/dev/null || true)

printf '%s\n' "$TABLE" | awk -v warn="$WARN" -v state="$STATE" -v names="$NAMES" -v first="$FIRST" '
  BEGIN {
    count = split(names, nl, "\n")
    for (i = 1; i <= count; i++) {
      if (nl[i] == "") continue
      idx = nl[i]
      sub(/ .*$/, "", idx)
      split(idx, p, ".")
      idx = p[length(p)]
      val = nl[i]
      sub(/^[^ ]+ +/, "", val)
      name[idx] = val
    }
    while ((getline line < state) > 0) {
      if (split(line, f, " ") < 2) continue
      prev[f[1]] = f[2]
    }
    close(state)
  }
  {
    split($1, p, ".")
    idx = p[length(p)]
    cur = $2 + 0
    interfaces++
    hist += cur
    old = (idx in prev) ? prev[idx] + 0 : cur
    delta = cur - old
    if (delta < 0) delta = 0
    if (delta > 0) {
      total += delta
      detail = detail (detail == "" ? "" : ", ") ((idx in name) ? name[idx] : "ifIndex " idx) " +" delta
    }
    current[idx] = cur
  }
  END {
    if (interfaces == 0) {
      print "UNKNOWN - no port security interfaces reported"
      exit 3
    }
    for (idx in current) print idx, current[idx] > state
    perf = sprintf("violations=%d;%s", total, warn)
    if (total >= warn) { print "WARNING - " total " new port security violations: " detail " | " perf; exit 1 }
    if (first) { print "OK - baseline recorded, " hist " historical violations on " interfaces " secure interfaces | " perf; exit 0 }
    print "OK - no new port security violations on " interfaces " secure interfaces | " perf
    exit 0
  }'
