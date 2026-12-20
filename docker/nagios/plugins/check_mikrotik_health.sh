#!/bin/sh
# Checks the board health of a MikroTik RouterOS device over SNMPv2c.
#
# Reads the temperature sensors and the supply voltage of MIKROTIK-MIB
# (mtxrHealth, 1.3.6.1.4.1.14988.1.1.3). SNMP returns the temperature and the
# voltage in deci-units, the script scales them to degrees Celsius and volts.
#
# A board exposes only the sensors of its model, so the temperature is the
# highest reading of the sensors that answer. An absent object is UNKNOWN and
# never OK, so a board without the object is not reported as healthy.
#
# Usage: $0 <host> <community> <warn_temp> <crit_temp> <volt_min> <volt_max>
# The thresholds are in degrees Celsius and volts, the same units as the
# output. Exit codes: 0 OK, 1 WARNING, 2 CRITICAL, 3 UNKNOWN.

set -eu

if [ "$#" -ne 6 ]; then
    echo "UNKNOWN - usage: $0 <host> <community> <warn_temp> <crit_temp> <volt_min> <volt_max>"
    exit 3
fi

HOST="$1"
COMMUNITY="$2"
WARN_TEMP="$3"
CRIT_TEMP="$4"
VOLT_MIN="$5"
VOLT_MAX="$6"

# mtxrHealth, label=OID. The sensors of the different boards, see the health
# page of the RouterOS manual and /system/health/print oid on the device.
TEMP_SENSORS="mtxrHlTemperature=1.3.6.1.4.1.14988.1.1.3.10.0
mtxrHlBoardTemperature=1.3.6.1.4.1.14988.1.1.3.7.0
mtxrHlCpuTemperature=1.3.6.1.4.1.14988.1.1.3.6.0
mtxrHlSensorTemperature=1.3.6.1.4.1.14988.1.1.3.5.0
mtxrHlProcessorTemperature=1.3.6.1.4.1.14988.1.1.3.11.0"

VOLTAGE_OID="1.3.6.1.4.1.14988.1.1.3.8.0"

# Prints the integer value of a scalar OID. An absent object, a non-numeric
# answer and a failed query all print nothing.
snmp_scalar() {
    if ! answer=$(snmpget -v2c -c "$COMMUNITY" -t 5 -r 1 -Oqv "$HOST" "$1" 2>/dev/null); then
        return 0
    fi
    answer=$(printf '%s' "$answer" | tr -d '[:space:]')
    case $answer in
        ''|*[!0-9-]*) return 0 ;;
    esac
    printf '%s' "$answer"
}

# sysUpTime tells apart an unreachable device from a board without the object.
if ! snmpget -v2c -c "$COMMUNITY" -t 5 -r 1 -Oqv "$HOST" 1.3.6.1.2.1.1.3.0 >/dev/null 2>&1; then
    echo "UNKNOWN - SNMP query to $HOST failed"
    exit 3
fi

temp_raw=""
temp_label=""
while IFS='=' read -r label oid; do
    [ -n "$oid" ] || continue
    value=$(snmp_scalar "$oid")
    [ -n "$value" ] || continue
    if [ -z "$temp_raw" ] || [ "$value" -gt "$temp_raw" ]; then
        temp_raw="$value"
        temp_label="$label"
    fi
done <<EOF
$TEMP_SENSORS
EOF

volt_raw=$(snmp_scalar "$VOLTAGE_OID")

if [ -z "$temp_raw" ]; then
    echo "UNKNOWN - no temperature object of mtxrHealth answers, confirm the sensors of this board with /system/health/print oid"
    exit 3
fi

if [ -z "$volt_raw" ]; then
    echo "UNKNOWN - no mtxrHlVoltage object answers, confirm the voltage sensor of this board with /system/health/print oid"
    exit 3
fi

temp_c=$(awk -v raw="$temp_raw" 'BEGIN { printf "%.1f", raw / 10 }')
volt_v=$(awk -v raw="$volt_raw" 'BEGIN { printf "%.1f", raw / 10 }')

MESSAGE="temperature ${temp_c} C (${temp_label}), voltage ${volt_v} V"
PERF="temperature=${temp_c};${WARN_TEMP};${CRIT_TEMP};0; voltage=${volt_v};;;${VOLT_MIN};${VOLT_MAX}"

if awk -v value="$temp_c" -v limit="$CRIT_TEMP" 'BEGIN { exit !(value >= limit) }' \
    || awk -v value="$volt_v" -v min="$VOLT_MIN" -v max="$VOLT_MAX" 'BEGIN { exit !(value < min || value > max) }'; then
    echo "CRITICAL - board health: $MESSAGE | $PERF"
    exit 2
fi

if awk -v value="$temp_c" -v limit="$WARN_TEMP" 'BEGIN { exit !(value >= limit) }'; then
    echo "WARNING - board health: $MESSAGE | $PERF"
    exit 1
fi

echo "OK - board health: $MESSAGE | $PERF"
exit 0
