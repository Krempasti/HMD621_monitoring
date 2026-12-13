#!/bin/sh
# Checks the CPU load or the memory usage of a MikroTik RouterOS device.
# Usage: check_mikrotik_resource.sh <host> <community> <cpu|memory> <warn> <crit>
#
# RouterOS answers the processor load and the main memory through the standard
# HOST-RESOURCES-MIB, not through MIKROTIK-MIB:
#   hrProcessorLoad  1.3.6.1.2.1.25.3.3.1.2  one row per processor, percent
#   hrStorageTable   1.3.6.1.2.1.25.2.3.1    the main memory is the row whose
#                                             hrStorageDescr says "main memory"
# The indexes depend on the device, so they are discovered at check time and
# never hard coded. The highest processor of the device decides the state.
# Exit codes: 0 OK, 1 WARNING, 2 CRITICAL, 3 UNKNOWN.

set -eu

if [ "$#" -ne 5 ]; then
  echo "UNKNOWN - usage: $0 <host> <community> <cpu|memory> <warn> <crit>"
  exit 3
fi

HOST="$1"
COMMUNITY="$2"
MODE="$3"
WARN="$4"
CRIT="$5"

# Prints the numeric value of a scalar OID, nothing when the object is absent.
snmp_value() {
  answer=$(snmpget -v2c -c "$COMMUNITY" -t 5 -r 0 -On "$HOST" "$1" 2>/dev/null) || return 0
  value=${answer##* }
  case "$value" in
    ''|*[!0-9-]*) return 0 ;;
  esac
  printf '%s' "$value"
}

check_cpu() {
  # hrProcessorLoad: one row per processor, the highest load is reported so a
  # saturated core is not hidden by the idle ones.
  rows=$(snmpwalk -v2c -c "$COMMUNITY" -t 5 -r 0 -On "$HOST" 1.3.6.1.2.1.25.3.3.1.2 2>/dev/null) || rows=""
  summary=$(printf '%s\n' "$rows" | awk '
    $NF ~ /^[0-9]+$/ {
      count++
      if (count == 1 || $NF > load) load = $NF
    }
    END { if (count > 0) print load, count }')
  if [ -z "$summary" ]; then
    echo "UNKNOWN - no hrProcessorLoad object on $HOST, confirm HOST-RESOURCES-MIB on the device"
    exit 3
  fi
  set -- $summary
  load="$1"
  cores="$2"
  label="cores"
  if [ "$cores" -eq 1 ]; then
    label="core"
  fi
  perf="cpu_load=${load}%;${WARN};${CRIT};0;100 cpu_cores=${cores}"
  if [ "$load" -ge "$CRIT" ]; then
    echo "CRITICAL - cpu load ${load}% (highest of ${cores} ${label}) | $perf"
    exit 2
  fi
  if [ "$load" -ge "$WARN" ]; then
    echo "WARNING - cpu load ${load}% (highest of ${cores} ${label}) | $perf"
    exit 1
  fi
  echo "OK - cpu load ${load}% (highest of ${cores} ${label}) | $perf"
  exit 0
}

check_memory() {
  # hrStorageDescr: the index of the main memory row. The exact name of
  # RouterOS wins, any other description with "memory" is the fallback.
  index=$(snmpwalk -v2c -c "$COMMUNITY" -t 5 -r 0 -On "$HOST" 1.3.6.1.2.1.25.2.3.1.3 2>/dev/null \
    | awk '
      {
        oid = $1
        descr = $0
        sub(/^[^=]*=[[:space:]]*/, "", descr)
        sub(/^[A-Za-z][A-Za-z0-9-]*:[[:space:]]*/, "", descr)
        gsub(/"/, "", descr)
        key = tolower(descr)
        if (key == "main memory" && exact == "") exact = oid
        else if (key ~ /memory/ && any == "") any = oid
      }
      END {
        oid = (exact != "") ? exact : any
        if (oid != "") { n = split(oid, part, "."); print part[n] }
      }')
  if [ -z "$index" ]; then
    echo "UNKNOWN - no main memory row in hrStorageTable on $HOST"
    exit 3
  fi
  size=$(snmp_value "1.3.6.1.2.1.25.2.3.1.5.$index")
  used=$(snmp_value "1.3.6.1.2.1.25.2.3.1.6.$index")
  unit=$(snmp_value "1.3.6.1.2.1.25.2.3.1.4.$index")
  [ -n "$unit" ] || unit=1024
  if [ -z "$size" ] || [ -z "$used" ] || [ "$size" -le 0 ]; then
    echo "UNKNOWN - the main memory row of hrStorageTable on $HOST is incomplete"
    exit 3
  fi
  # The allocation units cancel out in the percentage; they scale the MB
  # values of the output. RouterOS reports 1024 byte units.
  values=$(awk -v used="$used" -v size="$size" -v unit="$unit" 'BEGIN {
    printf "%d %d %d\n", int(used * 100 / size + 0.5), int(used * unit / 1048576 + 0.5), int(size * unit / 1048576 + 0.5)
  }')
  set -- $values
  percent="$1"
  used_mb="$2"
  total_mb="$3"
  perf="mem_used_pct=${percent}%;${WARN};${CRIT};0;100 mem_used=${used_mb}MB;;;0;${total_mb}"
  if [ "$percent" -ge "$CRIT" ]; then
    echo "CRITICAL - memory used ${percent}% (${used_mb} MB of ${total_mb} MB) | $perf"
    exit 2
  fi
  if [ "$percent" -ge "$WARN" ]; then
    echo "WARNING - memory used ${percent}% (${used_mb} MB of ${total_mb} MB) | $perf"
    exit 1
  fi
  echo "OK - memory used ${percent}% (${used_mb} MB of ${total_mb} MB) | $perf"
  exit 0
}

case "$MODE" in
  cpu|memory) ;;
  *)
    echo "UNKNOWN - unknown mode $MODE, expected cpu or memory"
    exit 3
    ;;
esac

# sysUpTime tells apart an unreachable device from a missing object below.
if ! snmpget -v2c -c "$COMMUNITY" -t 5 -r 0 -On "$HOST" 1.3.6.1.2.1.1.3.0 >/dev/null 2>&1; then
  echo "UNKNOWN - SNMP query to $HOST failed"
  exit 3
fi

case "$MODE" in
  cpu) check_cpu ;;
  memory) check_memory ;;
esac
