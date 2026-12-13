# Planned checks per device class

Additional checks, on top of the checks that are already deployed: the ICMP
host check for every enabled device and, for the router `rtr1.academy`,
uptime, memory usage, CPU load and the operational status of the interfaces
in scope.

Status of the document: planning. The status of each check is noted with
the check, most of them are not implemented yet. The document is adapted from the reference project
`cmr621_monitoring`, which monitors the same devices, its empirical findings
about the devices are kept and marked as such.

## Preconditions on the devices

The checks rely on objects the devices have to expose over SNMPv2c with the
read-only community. They have to be confirmed per device before the
thresholds are fixed. The community comes from
`docker/secrets/snmp_community`, the walk runs from the Nagios container:

```sh
docker compose exec nagios snmpwalk -v2c -c "$(cat secrets/snmp_community)" <address> 1.3.6.1.2.1.1        # SNMPv2-MIB
docker compose exec nagios snmpwalk -v2c -c "$(cat secrets/snmp_community)" <address> 1.3.6.1.2.1.2.2.1    # IF-MIB
docker compose exec nagios snmpwalk -v2c -c "$(cat secrets/snmp_community)" <address> 1.3.6.1.2.1.4        # ipRouteTable
docker compose exec nagios snmpwalk -v2c -c "$(cat secrets/snmp_community)" <address> 1.3.6.1.4.1.9.9.13    # CISCO-ENVMON-MIB
docker compose exec nagios snmpwalk -v2c -c "$(cat secrets/snmp_community)" <address> 1.3.6.1.4.1.9.9.14    # CISCO-POWER-REDUNDANCY-MIB
docker compose exec nagios snmpwalk -v2c -c "$(cat secrets/snmp_community)" <address> 1.3.6.1.4.1.9.9.109   # CISCO-PROCESS-MIB
```

For the Cisco devices, `rtr1.academy`, `sw3.school` and `sw3.academy`.

For the MikroTik devices, `gw1.academy`, `wifi.academy`, `wifi.school` and
the seven CAPs. RouterOS 7 exposes its own MIB, some objects depend on the
firmware and on the configuration of the device:

```sh
docker compose exec nagios snmpwalk -v2c -c "$(cat secrets/snmp_community)" <address> 1.3.6.1.2.1.2.2.1    # IF-MIB
docker compose exec nagios snmpwalk -v2c -c "$(cat secrets/snmp_community)" <address> 1.3.6.1.4.1.14988     # MIKROTIK-MIB
```

## Checks for rtr1.academy, the Cisco ISR4431 edge router

### 1. Default route and next hop reachability

- **Detects:** the uplink is physically up, but there is no route to the
  internet, or the next hop does not answer. The router stays reachable from
  the management network, so the host check stays green.
- **Implementation:** `ipRouteTable` (`1.3.6.1.2.1.4.21`) or
  `ipCidrRouteTable` (CISCO-IP-ROUTE-MIB) for the default route, plus a
  reachability check of the next hop.
- **State:** CRITICAL when no default route is present in the table, or when
  the next hop does not answer.
- **Open:** is the default route static or learned? A learned route changes
  the table during a convergence, the check needs a grace period to avoid
  false positives.

### 2. Unexpected restart of the device

- **Detects:** the router rebooted by itself, a crash, a watchdog reset or a
  power event, and runs normally again now. Nothing else in the current set
  reports this.
- **Implementation:** `sysUpTime` (`1.3.6.1.2.1.1.3`). The existing uptime
  check reports the value as performance data only.
- **State:** CRITICAL when the uptime is below a threshold, for example 600
  seconds, so that a restart inside the last ten minutes is reported.
- **Note:** applies to every device of the inventory, not only to the router.

### 3. Power supply and loss of redundancy

- **Detects:** one power supply of the router failed. The device keeps
  running, but without any redundancy, so the next failure takes the edge
  router down.
- **Implementation:** CISCO-POWER-REDUNDANCY-MIB, `ciscoPowerSupplyStatus`,
  and CISCO-ENVMON-MIB, `ciscoEnvMonSupplyStatus`. The exact objects have to
  be read from the device, the MIB is not necessarily implemented.
- **State:** OK for every supply, CRITICAL when a supply is not OK, or when
  the redundancy is lost while the device still runs.
- **Note:** the ISR4431 of this project reported no temperature objects over
  CISCO-ENVMON-MIB, the same caution applies here. A device with a single
  power supply can never report redundancy, the check has to report the
  absence of the object as an unknown state instead of a failure.

### 4. Inlet temperature

- **Detects:** the router overheats in the cabinet. A fan failure or a
  blocked airflow shows up here long before the device stops.
- **Implementation:** CISCO-ENVMON-MIB, the temperature table with the inlet
  sensor. The leaf object and the index of the inlet sensor have to be read
  from the device.
- **State:** OK, WARNING and CRITICAL with the thresholds of the vendor.
  The thresholds must not be invented, the operating range of the platform is
  the reference.
- **Status:** not applicable to `rtr1.academy`. The walk of
  `ciscoEnvMonTemperatureStatusValue` on this device answers `No Such Object
  available on this agent at this OID`, the ISR4431 exposes no temperature
  objects over SNMP. Do not build this check for this platform, see the
  skill `cisco-device-monitoring`.

## Checks for the Cisco switches, sw3.school and sw3.academy

Both switches are enabled in the inventory together with the hardware health
check, check 3. No SNMP walk was available before, the first results after
the deployment are the verification, see
[ADR 0004](adr/0004-check-nwc-health.md). The uplink interface checks of
check 5 resolve the `ifIndex` from `ifDescr` at check time, so no walk has
to be confirmed before they are added either.

### 1. PoE budget and per port consumption

- **Detects:** the power budget of the switch is exhausted or a port draws an
  unexpected amount of power. A switch that runs out of PoE drops connected
  devices one by one, with every device on it green.
- **Implementation:** CISCO-POE-MIB, the power Ethernet groups. The objects
  and the per port detail depend on the model and have to be read from the
  device.
- **State:** CRITICAL when the budget is exhausted, WARNING at a configured
  share of the budget.
- **Status:** not applicable, a finding of the reference project. Both
  switches answer the POWER-ETHERNET-MIB objects with `No Such Instance`,
  they have no PoE.

### 2. Spanning tree topology change rate

- **Detects:** an unstable switching fabric, a loop or a flapping port. The
  switch stays reachable, the topology changes do not.
- **Implementation:** BRIDGE-MIB, `dot1dStpTopChanges`
  (`1.3.6.1.2.1.17.2.4.0`) as a delta over the check interval, per VLAN
  through the `community@vlan` syntax of the SNMP tools. The wrapper
  `check_stp_top_changes.sh` keeps the previous counter value and its
  timestamp in a state file in the `nagios-var` volume and reports the
  delta normalized to changes per 5 minutes. The first check after a
  state loss, and the first check after the counter was reset by a
  device restart, only stores the baseline and reports UNKNOWN.
- **State:** WARNING above a configured rate over an interval, CRITICAL on a
  sustained rate.
- **Open:** the rate has to be calibrated with a baseline first. Which
  VLANs beside the default context (0) are worth a service of their own
  is part of that baseline.
- **Status:** implemented as the service `STP topology changes` of the
  hostgroup `cisco_switches` in `nagios/conf.d/cisco-switches.cfg`, in the
  default VLAN context, with the starting thresholds WARNING from 5 and
  CRITICAL from 20 changes per 5 minutes. Alerts go to Telegram on
  WARNING, CRITICAL and the recovery. Verification on the switches
  pending, as for check 3 the first results after the deployment are the
  verification and the baseline for the thresholds.

### 3. Hardware health, temperature, fans and power supplies

- **Detects:** an overheating switch, a failed fan or a failing power supply
  in the cabinet.
- **Implementation:** CISCO-ENVMON-MIB, `ciscoEnvMon*` objects.
  `check_nwc_health` has a hardware health mode for Cisco devices, the mode
  and the supported objects have to be confirmed per platform.
- **State:** OK, WARNING and CRITICAL with the thresholds of the vendor.
- **Status:** implemented as the service `Hardware health` of the hostgroup
  `cisco_switches` in `nagios/conf.d/cisco-switches.cfg`, with
  `check_nwc_health --mode=hardware-health` per
  [ADR 0004](adr/0004-check-nwc-health.md). Alerts go to Telegram on
  WARNING, CRITICAL and the recovery. Verification on the switches pending.

### 4. Port security violations

- **Detects:** a rogue or an unexpected device on an access port. In a school
  environment this is the most common way a student side incident starts.
- **Implementation:** CISCO-PORT-SECURITY-MIB, the violation counters. The
  MIB and the objects depend on the IOS release and have to be read from the
  device.
- **State:** WARNING on a violation, the check has to distinguish between a
  violation on an expected port and one on a port that is configured for
  auto recovery.
- **Open:** port security has to be configured on the switch, without it
  there are no objects to read. The distinction between an expected port and
  a port with auto recovery needs per port data that the inventory does not
  carry yet.
- **Status:** implemented as the service `Port security violations` of the
  hostgroup `cisco_switches` in `nagios/conf.d/cisco-switches.cfg`. The
  wrapper `check_cisco_port_security.sh` reads `cpsIfViolationCount`
  (`1.3.6.1.4.1.9.9.315.1.2.1.1.9`) and reports the violations since the
  previous check, so a historical counter does not alert forever. A
  violation is a WARNING, the warning threshold is a starting value to
  calibrate. Port security is not confirmed on the switches, until it is
  configured the check returns UNKNOWN.

### 5. Availability of the uplink to the router

- **Detects:** the switch is reachable, but its uplink to the router is down
  or flapping.
- **Implementation:** the interface status checks. The wrapper
  `check_ifoper_by_name.sh` resolves the `ifIndex` of the named interface
  from `ifDescr` (1.3.6.1.2.1.2.2.1.2) and reads `ifOperStatus`
  (1.3.6.1.2.1.2.2.1.8), so the services carry interface names instead of
  indexes that have to be walked first.
- **State:** CRITICAL on a down uplink.
- **Status:** implemented in `nagios/conf.d/cisco-switches.cfg` as one
  service per uplink interface, bound to the switch hosts (not to the
  hostgroup, the interfaces differ per switch): `Uplink Gi0/43 to
  rtr1.academy` on `sw3.academy` and `Po1 member Gi0/45` / `Po1 member
  Gi0/46` on both switches. Alerts go to Telegram on CRITICAL and the
  recovery through `notified-service`. Verification on the switches
  pending, as for check 3 the first results after the deployment are the
  verification.
- **Note, the topology from the reference project:** `sw3.academy` uses
  `GigabitEthernet0/43` as the direct link to `rtr1.academy`. `sw3.school`
  has no direct link to the router, it uses `Port-channel1`, the EtherChannel
  to `sw3.academy`, whose members `GigabitEthernet0/45` and
  `GigabitEthernet0/46` are worth monitoring on both switches, so the loss of
  one member is reported although the port channel stays up.

## Checks for the MikroTik router, gw1.academy

The router is a MikroTik, the RouterOS MIB objects have to be confirmed
before any check of this class is built, the same rule as for the Cisco
devices.

### 1. CPU load

- **Detects:** an overloaded router. The routing, the firewall and the
  connection tracking of the whole site share one CPU.
- **Implementation:** HOST-RESOURCES-MIB, `hrProcessorLoad`
  (`1.3.6.1.2.1.25.3.3.1.2`), one row per processor. RouterOS 7 does not
  expose the processor load as a MIKROTIK-MIB scalar, the standard MIB is the
  source. The row indexes are read from the device, the plugin discovers them
  at check time.
- **State:** the same thresholds as the Cisco devices, warning 80, critical
  95, sustained. The CPU service of `rtr1.academy` uses warning 80 and
  critical 90, see `cisco-isr4431.cfg`; the two numbers are not the same.
- **Status:** implemented as the service `CPU load` of `gw1.academy` in
  `nagios/conf.d/mikrotik-routers.cfg`, with the command `check_mikrotik_cpu`
  in `nagios/conf.d/commands-snmp.cfg` and the plugin
  `docker/nagios/plugins/check_mikrotik_resource.sh`. The highest processor of
  the device decides the state, so a saturated core is not hidden by the idle
  ones. A sustained condition is reported after `max_check_attempts` of the
  generic-service template, as for every other service.

### 2. Memory usage

- **Detects:** memory pressure on the router, a classic cause for a crash of
  RouterOS under load.
- **Implementation:** HOST-RESOURCES-MIB, `hrStorageTable`
  (`1.3.6.1.2.1.25.2.3.1`), the row whose `hrStorageDescr` is `main memory`.
  `hrStorageUsed` and `hrStorageSize` give the usage. RouterOS 7 does not
  expose the memory as MIKROTIK-MIB objects, the standard MIB is the source.
- **State:** the same thresholds as the Cisco devices, warning 85, critical
  95 percent.
- **Status:** implemented as the service `Memory` of `gw1.academy` in
  `nagios/conf.d/mikrotik-routers.cfg`, with the command
  `check_mikrotik_memory` in `nagios/conf.d/commands-snmp.cfg` and the same
  plugin as the CPU check. The row is found by its description, so the
  `hrStorageIndex` of the board does not matter.

### 3. Board health, temperature and voltage

- **Detects:** an overheating board or an out of range input voltage.
- **Implementation:** MIKROTIK-MIB, the health objects. The temperature and
  the voltage depend on the board model, the objects have to be read from the
  device.
- **State:** the thresholds of the vendor for the board model.
- **Status:** implemented for `gw1.academy` as the service `Board health` in
  `nagios/conf.d/mikrotik-routers.cfg`, with the command
  `check_mikrotik_health` in `nagios/conf.d/commands-snmp.cfg` and the plugin
  `docker/nagios/plugins/check_mikrotik_health.sh`. The plugin reads the
  temperature sensors and the supply voltage of `mtxrHealth`, scales the
  deci-units and reports an absent object as UNKNOWN instead of OK. Warning
  65 C is the vendor default of `fan-full-speed-temp`, critical 70 C and the
  input range 12-57 V come from the datasheet of the board model. The first
  check after the deployment confirms the sensors that the board exposes, the
  other MikroTik devices follow with their own entry.

### 4. DHCP pool usage

- **Detects:** the DHCP pool of the site is exhausted and new devices cannot
  get an address, while everything else looks healthy.
- **Implementation:** MIKROTIK-MIB, `mtxrDHCPLeaseCount`
  (`1.3.6.1.4.1.14988.1.1.6.1`, Gauge32), the number of the active leases of
  the device. RouterOS reports no object with the size of the pool, the size is
  a property of the RouterOS configuration, so the check takes it as an
  argument and reports the usage in percent of it. No RouterOS API access is
  needed, the object is enough.
- **State:** WARNING above a configured share of the pool size, 85 percent,
  critical 95 percent, as for the memory.
- **Status:** implemented as the service `DHCP leases` of `gw1.academy` in
  `nagios/conf.d/mikrotik-routers.cfg`, with the command `check_mikrotik_dhcp`
  in `nagios/conf.d/commands-snmp.cfg` and the plugin
  `docker/nagios/plugins/check_mikrotik_dhcp.sh`. An absent object is UNKNOWN
  instead of OK. The open value is the size of the DHCP pool of the router:
  the service starts with 254, the count of the usable addresses of a /24, the
  size of the network gw1.academy shares with rtr1.academy. The first check
  prints the actual lease count, the argument is narrowed once the pool range
  is confirmed. A pool narrower than 254 only delays the warning.

### 5. Availability of the uplink to rtr1.academy

- **Detects:** the router is reachable, but its link to the Cisco router is
  down or flapping.
- **Implementation:** the interface status check of IF-MIB, with the interface
  identified by the local address it carries instead of its name.
  `ipAdEntIfIndex` (`1.3.6.1.2.1.4.20.1.2`) resolves the `ifIndex` of the
  address, `ifOperStatus` (`1.3.6.1.2.1.2.2.1.8`) gives the state, the message
  names the interface by its `ifDescr` (`1.3.6.1.2.1.2.2.1.2`). The name of an
  interface is a property of the RouterOS configuration, the address is the one
  the monitoring already knows, so the check survives a rename of the port.
- **State:** CRITICAL when the interface is not up, even though the router
  stays reachable.
- **Status:** implemented as the service `Uplink to rtr1.academy` of
  `gw1.academy` in `nagios/conf.d/mikrotik-routers.cfg`, with the command
  `check_mikrotik_uplink` in `nagios/conf.d/commands-snmp.cfg` and the plugin
  `docker/nagios/plugins/check_mikrotik_uplink.sh`. The address is 10.5.5.1,
  the address of the router in the network it shares with rtr1.academy, which
  holds 10.5.5.2. When that address is configured on a bridge, the bridge stays
  up while one member port is up; such a device needs a per port service with
  `check_ifoper_by_name.sh` instead, as the Cisco switches have. The first
  check prints the resolved interface, so the device reveals the name without a
  manual walk.

## Checks for the WiFi devices

The class covers the two controllers, `wifi.academy` and `wifi.school`, and
the seven access points, the `cap.*` hosts. All of them are MikroTik devices,
the MIKROTIK-MIB applies to all of them and its objects have to be confirmed
per model. The CAPs run RouterOS as CAPsMAN clients, the SNMP coverage of
the wireless state is partial and has to be verified first.

### 1. Associated clients of an access point

- **Detects:** an access point that serves nobody while the site expects
  clients on it, and the capacity trend of the wireless network.
- **Implementation:** MIKROTIK-MIB, the wireless client objects. The exact
  objects depend on the firmware and have to be read from the device, the
  SNMP coverage of the wireless state in RouterOS 7 is partial.
- **State:** WARNING when the client count is zero on an access point that
  should serve clients, or when it exceeds the planned capacity of the AP.
- **Note:** the zero client check has to know which access points are
  expected to serve clients, the inventory is the place for that.

### 2. Radio operational state

- **Detects:** a disabled or a stuck radio. The host is up and pingable, the
  radio serves nothing.
- **Implementation:** MIKROTIK-MIB, the wireless interface objects, the radio
  state, the frequency and the channel. The objects have to be read from the
  device.
- **State:** CRITICAL when the radio of a configured SSID is not enabled, or
  when the frequency and the channel deviate from the inventory.

### 3. Registration of an access point at the controller

- **Detects:** a CAP that lost its controller and serves nothing. The host
  itself is up, the wireless service is gone.
- **Implementation:** the state of the CAPsMAN registration on the CAP. The
  SNMP coverage of CAPsMAN is partial, the objects have to be verified. The
  fallback is a reachability check of the controller from the CAP.
- **State:** CRITICAL when the CAP is not registered at its controller.

### 4. Registered access points on the controllers

- **Detects:** a capacity loss of the wireless network. The controller is
  green, but it lost some of its access points.
- **Implementation:** MIKROTIK-MIB or the CAPsMAN state on `wifi.academy` and
  `wifi.school`, the number of registered CAPs. The SNMP coverage has to be
  verified, otherwise the count goes through the RouterOS API.
- **State:** CRITICAL when the count drops below the number of CAPs that the
  inventory assigns to the controller.

### 5. Board health and unexpected restart

- **Detects:** an overheating access point and a device that rebooted by
  itself. A restarted CAP is a coverage hole that nobody notices while it is
  up again.
- **Implementation:** MIKROTIK-MIB, the health objects, and `sysUpTime`
  (`1.3.6.1.2.1.1.3`), the same restart check as for the Cisco router.
- **State:** the thresholds of the vendor for the board model, and CRITICAL
  for a restart inside the last ten minutes.

## Order of implementation

| Check | Device class | Effort | Value | Depends on |
| --- | --- | --- | --- | --- |
| Unexpected restart | every device | low | high | nothing |
| CPU load | MikroTik router | low | high | the HOST-RESOURCES-MIB objects |
| Memory usage | MikroTik router | low | high | the HOST-RESOURCES-MIB objects |
| Uplink interfaces in the inventory | switches and router | low | high | the local address of the link |
| DHCP pool usage | MikroTik router | low | medium | the pool size of the router |
| Board health | MikroTik devices | low | medium | the MIKROTIK-MIB objects |
| Default route and next hop | edge router | medium | high | the routing protocol |
| PoE budget | switches | medium | medium | not applicable, no PoE |
| Associated clients | WiFi devices | high | high | the wireless objects confirmed |
| Radio state | WiFi devices | high | high | the wireless objects confirmed |
| CAP registration | WiFi devices | high | high | CAPsMAN coverage confirmed |
| Registered CAPs | controllers | high | high | CAPsMAN coverage confirmed |
| Hardware health | Cisco devices | low | medium | confirmed on the switches by the reference |
| STP topology changes | switches | low | medium | confirmed on the switches by the reference |
| Port security | switches | medium | medium | port security not confirmed |
| Power supply | edge router | medium | medium | the REDUNDANCY objects |

The wireless checks are the most valuable and the most uncertain at the same
time. The SNMP coverage of the wireless state of RouterOS 7 decides whether
they are possible at all, that has to be established before any of them is
planned further.

## How the checks would be wired in

- `nagios/conf.d/commands-snmp.cfg`: the check commands. The plain SNMP
  checks, the restart check, the route check and the interface checks are
  `check_snmp` queries. The hardware health of the Cisco devices goes through
  `check_nwc_health`, which is not part of the image yet, the MikroTik
  specific checks need either a MIKROTIK-MIB aware plugin or plain
  `check_snmp` queries against the confirmed objects.
- The services are added as object files in `nagios/conf.d/`, one file per
  device class, after the OIDs are confirmed on the device. The generated
  `network-devices.cfg` carries the hosts and the hostgroups only, the
  services stay hand written, see `cisco-isr4431.cfg` for the pattern.
- `nagios/inventory/devices.yml`: the thresholds next to the devices, and
  the inventory entries that carry the expected wireless state, which access
  points serve clients and which controller they belong to. The inventory
  stays the source of truth.
- The cameras stay ping only, no SNMP, RTSP or ONVIF checks for them unless
  the addresses exist and the owner asks for them.

## Open items for the routing session check

The state of the BGP or OSPF session with the ISP is the most valuable check
for the edge router and it is not part of this document, because it needs a
check of its own. `bgpPeerState` (`1.3.6.1.2.1.15.3.1.2`) and `ospfNbrState`
(`1.3.6.1.2.1.14.10.1.6`) carry the state, everything else depends on which
protocol the session uses. That has to be established first.

The same applies to the routing session between `rtr1.academy` and
`gw1.academy`, if the site uses a routing protocol there.
