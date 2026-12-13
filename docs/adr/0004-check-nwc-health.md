# ADR 0004: check_nwc_health for Hardware Health

- Status: Accepted
- Date: 2026-12-13

## Context

`docs/planned-checks.md` plans a hardware health check for the Cisco switches
`sw3.school` and `sw3.academy`: temperature, fans and power supplies. ADR 0001
limits the phase 1 checks to `check_snmp` and small wrapper scripts. The
reference project `cmr621_monitoring` runs this check on the same switches
with `check_nwc_health --mode=hardware-health`, which reads CISCO-ENVMON-MIB
and the other sensor MIBs of the platform and applies the vendor thresholds.

## Options

| Option | Benefits | Risks |
|---|---|---|
| A. Own wrapper script over CISCO-ENVMON-MIB | No new component, fits ADR 0001 | Covers one MIB only, our code to maintain |
| B. `check_nwc_health` (ConSol Labs) | Proven on these switches in the reference project, vendor detection, several sensor MIBs, reusable for later checks | New component in the image, Perl dependencies |

## Decision

Option B, chosen by the owner.

- `check_nwc_health` 12.10.1 is built in the Nagios image from the release
  tarball of ConSol Labs, pinned by version and SHA-256, installed to
  `/usr/local/nagios/libexec`.
- The Perl dependencies come from the Ubuntu packages `libnet-snmp-perl`,
  `libjson-perl`, `libjson-xs-perl` and `libfile-slurp-perl`.
- The state files go to `/usr/local/nagios/var/check_nwc_health`, inside the
  volume `nagios-var`, so they survive a redeployment.
- The plugin reads the community from `$USER5$`, like the `check_snmp`
  commands. It uses SNMPv2c.
- The first use is the `Hardware health` service of the hostgroup
  `cisco_switches`. Other modes need their own decision per check.

## Consequences

- The image grows by the plugin and its Perl dependencies.
- An upgrade changes the version and the checksum in the Dockerfile and goes
  through a pull request, the pipeline validates it.
- The check runs on the Cisco switches only. The router ISR4431 exposes no
  sensor MIB, see `docs/planned-checks.md`.

## Open items

- No SNMP walk of the switches was available before the implementation. By
  decision of the owner both switches are enabled together with the check,
  and the first results in Thruk after the deployment serve as the
  verification: a host DOWN means no reachability, an UNKNOWN `Hardware
  health` means no SNMP access or no sensor MIB on the switch.
