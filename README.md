# HMD621 Monitoring

Monitoring system for network equipment and servers:

- Cisco switches and routers (SNMP)
- Hikvision IP cameras (planned)
- Linux servers (planned)

## Status

Phase 1 covers one device: a Cisco ISR4431/K9 running IOS-XE 17.9.5a at `10.7.0.101`. Nagios Core runs in Docker on Ubuntu Server 26.04 at `10.7.99.103`.

| Component | Status |
|---|---|
| Nagios Core 4.5.14 in Docker | Implemented and running |
| Nagios web interface (CGI and PHP) | Implemented, reachable only inside the Docker network |
| Thruk web interface with Livestatus | Implemented per [ADR 0002](docs/adr/0002-thruk-livestatus.md), the primary web interface on `https://10.7.99.103:4433/thruk/` |
| ICMP, uptime, and memory checks | Implemented, SNMP results pending |
| Hostgroups and inventory from the IPAM | Implemented, new devices start with the ICMP host check |
| CPU check (80/90%) | Implemented, OID index confirmed, server verification pending |
| Interface checks (Gi0/0/0, Gi0/0/1, Service-Engine0/4/0) | Implemented, server verification pending |
| Temperature check | Not supported by the ISR4431 (SNMP reports no object) |
| Hardware health of the switches sw3.school and sw3.academy (temperature, fans, power supplies) | Implemented with `check_nwc_health` per [ADR 0004](docs/adr/0004-check-nwc-health.md), verification on the switches pending |
| Uplink availability of the switches (sw3.academy Gi0/43 to rtr1.academy, Port-channel1 members Gi0/45 and Gi0/46 on both switches) | Implemented, interface resolved by name at check time, verification on the switches pending |
| Spanning tree topology change rate of the switches | Implemented with starting thresholds (WARNING from 5, CRITICAL from 20 changes per 5 minutes, default VLAN context), baseline calibration pending |
| Jenkins pipeline (build, validation, automatic deployment of `master`) | Build and validation running, deployment per [ADR 0003](docs/adr/0003-jenkins-automatic-deployment.md) |
| Telegram alerts (WARNING, CRITICAL, DOWN, recovery) | Implemented and verified, see [docs/notifications.md](docs/notifications.md) |
| LibreNMS and SNMP traps | Deferred |
| Hikvision cameras and Linux servers | Later phases |

## Repository layout

```
AGENTS.md               Rules for AI agents working in this repository
Jenkinsfile             Build and validation pipeline for the Jenkins agent
scripts/                Inventory synchronisation and rendering scripts
.opencode/skills/       Project agent skills
docker/
  docker-compose.yml    Nagios and Thruk service definitions
  secrets/              Local secret files of the Compose stack (only README is committed)
  nagios/               Dockerfile, entrypoint, supervisord, Livestatus module, check plugins
  thruk/                Dockerfile, entrypoint, Thruk backend configuration
docs/
  adr/                  Architecture decision records
  ci-cd.md              The Jenkins pipeline, its stages, the secrets
  inventory.md          The device inventory and the rendering rules
  notifications.md      The Telegram alerts of the monitored devices
  planned-checks.md     The checks that are planned per device class
  runbooks/             Server setup and operations
nagios/
  conf.d/               Nagios object configuration, mounted into the container
  inventory/            The device inventory, the reviewed mirror of the IPAM
.github/                Pull request template
```

## Getting started

Server setup and operations: [docs/runbooks/server-setup.md](docs/runbooks/server-setup.md).

Phase 1 decisions: [docs/adr/0001-monitoring-stack.md](docs/adr/0001-monitoring-stack.md).

The Jenkins pipeline: [docs/ci-cd.md](docs/ci-cd.md).

## Contributing

- `master` is the default branch. Do not commit or push to it directly.
- Make changes on a branch with the `feature/`, `fix/`, or `docs/` prefix and open a pull request.
- Fill in the pull request template.
- A maintainer merges the pull request.

## Security

- Never commit SNMP community strings, API tokens, chat IDs, passwords, or private keys.
- Keep secrets on the server in `docker/secrets/`, which Git ignores except for its README.
- Use placeholders such as `<SNMP_RO_COMMUNITY>` in examples.
