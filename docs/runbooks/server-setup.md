# Server Setup: Nagios Core on Ubuntu Server 26.04

Host: `10.7.99.103` (Ubuntu Server 26.04 LTS).
Phase 1 device: Cisco ISR4431/K9 at `10.7.0.101`.

Run the commands as a user with `sudo` rights. Replace placeholders before running.

## 1. Install Docker Engine

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates curl git
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo usermod -aG docker "$USER"
```

Log out and log back in so the `docker` group takes effect, then check:

```bash
docker compose version
```

If the Docker repository does not yet provide packages for this Ubuntu release, the `apt-get install` step fails. Send the error output before continuing.

## 2. Network access

This project manages no host firewall. The web interface is published on the address of the host in the admin network, `10.7.99.103:4433`, so the port is not reachable through the other interfaces of the host. Access beyond that is not filtered by this repository.

## 3. Get the repository

```bash
cd ~
git clone https://github.com/macnaer/HMD621_monitoring.git
cd HMD621_monitoring/docker
```

## 4. Create the secret files

```bash
cd ~/HMD621_monitoring/docker
mkdir -p secrets
chmod 700 secrets
umask 077
printf '%s' '<NAGIOS_ADMIN_PASSWORD>' > secrets/nagios_admin_password
printf '%s' '<SNMP_RO_COMMUNITY>'    > secrets/snmp_community
chmod 600 secrets/nagios_admin_password secrets/snmp_community
```

The Telegram bot token and chat id of the monitoring alerts are not created here. Every `master` build of the Jenkins pipeline writes them from the Jenkins credentials to `secrets/.env`, see [notifications.md](../notifications.md). Without the file the alerts are disabled, everything else works.

Each file holds only the exact value on one line, without quotes and without a `KEY=` prefix. The directory is ignored by Git and must stay on the server. The SNMP community accepts letters, digits, periods, underscores, and hyphens. The format is documented in [secrets/README.md](../../docker/secrets/README.md).

The remaining settings have defaults in the Compose file: `TZ` (`Europe/Kyiv`), `CERT_IP` (`10.7.99.103`), `NAGIOS_ADMIN_USER` (`nagiosadmin`). Override them in the `environment` of the Compose file if needed.

**Migration from the old `.env`:** if the server still has `docker/.env`, copy the two values from it into the files above, then delete the file. Compose does not read `.env` anymore.

## 5. Build and start

```bash
docker compose up -d --build
docker compose ps
docker compose logs --tail=100 nagios
```

## 6. Validate the Nagios configuration

```bash
docker compose exec nagios /usr/local/nagios/bin/nagios -v /usr/local/nagios/etc/nagios.cfg
```

Expected result: no errors in the summary.

## 7. Open the web UI

The primary web interface is Thruk. From a host in `10.7.0.0/16`, open `https://10.7.99.103:4433/thruk/`. The browser warns about the self-signed certificate. Check that the address matches `CERT_IP`, then accept the warning. Log in with `NAGIOS_ADMIN_USER` and the password from `secrets/nagios_admin_password`. Thruk shows the host and its services and sends acknowledgements and downtimes through Livestatus.

The CGI of the core stays inside the Docker network. Use it for troubleshooting:

```bash
docker compose exec nagios wget --no-check-certificate -S -O /dev/null https://127.0.0.1/nagios/ 2>&1 | head -n 1
```

## 7a. Verify Livestatus

The core writes the Livestatus socket into the shared volume on every start:

```bash
docker compose logs nagios | grep -i livestatus
docker compose exec nagios ls -l /run/livestatus/
```

Expected: a line `livestatus: ... opened UNIX socket at /run/livestatus/live.sock` in the log, and the socket with mode `0660` owned by `nagios:nagios`. Thruk reports the backend `Nagios` as up on its home page. If the core logs `Error: Could not load module`, the Livestatus module does not match the core, see the fallback in [ADR 0002](../adr/0002-thruk-livestatus.md).

List the hosts the core reports through Livestatus:

```bash
docker compose exec nagios sh -c "printf 'GET hosts\nColumns: name state\n\n' | /usr/local/nagios/libexec/unixcat /run/livestatus/live.sock"
```

Expected: one line per host of the inventory, for example `rtr1.academy;0` when the router is up.

## 6a. Check SNMP access to the router

```bash
cd ~/HMD621_monitoring/docker
docker compose exec nagios /usr/local/nagios/libexec/check_snmp -H 10.7.0.101 -P 2c -C "$(cat secrets/snmp_community)" -o .1.3.6.1.2.1.1.3.0
docker compose exec nagios /usr/local/nagios/libexec/check_cisco_mem.sh 10.7.0.101 "$(cat secrets/snmp_community)" 85 95
```

Both commands must return `OK`. If the first one times out, check the router ACL and the route between `10.7.99.103` and `10.7.0.101`. The container leaves through the bridge network of the host, the requests are source-NATed to the address of the host, which is the address the router ACL permits.

## Updates

Jenkins deploys every merge into `master`, see [Deployment in ci-cd.md](../ci-cd.md#deployment). Do not edit files in the clone by hand: a changed tracked file blocks the next deployment.

Without Jenkins, for example during a Jenkins outage, deploy by hand:

```bash
cd ~/HMD621_monitoring
git pull
cd docker
docker compose up -d --build
```

## Configuration changes

Jenkins validates and deploys configuration changes. After a manual `git pull` of changes to `nagios/conf.d/`, validate first and restart only if validation passes:

```bash
docker compose exec nagios /usr/local/nagios/bin/nagios -v /usr/local/nagios/etc/nagios.cfg
docker compose restart nagios
```

The entrypoint normalizes the modes of the configuration files at every start, so the umask of the checkout on the server does not matter. The container exits before the core starts when the validation fails, it comes back with the restart policy after the configuration is fixed.

## The inventory and the hostgroups

The network devices come from the IPAM at `http://10.7.99.101:8000/api/ip-addresses/`. The reviewed mirror is `nagios/inventory/devices.yml`, the Nagios configuration is generated from it:

```bash
cd ~/HMD621_monitoring
python3 scripts/sync_ipam.py                       # report: the IPAM against the inventory
python3 scripts/sync_ipam.py --emit >> nagios/inventory/devices.yml   # add missing devices, disabled by default
python3 scripts/render_devices.py                  # regenerate nagios/conf.d/network-devices.cfg
git diff
```

Review the diff, remove unwanted fragments, then commit and open a pull request. A device becomes active when its `enabled` switches to true after its address is approved and its reachability from the monitoring host is confirmed. The details and the rendering rules are in [docs/inventory.md](../inventory.md).

The generated file `nagios/conf.d/network-devices.cfg` is never edited by hand.

## Continuous integration

A Jenkins pipeline builds the images, validates the object configuration and deploys every `master` build that passes, see [ADR 0003](../adr/0003-jenkins-automatic-deployment.md). The steps in this runbook stay for the first setup, for recovery and for a Jenkins outage.

The pipeline needs the same checks without touching the running container. It uses its own Compose project, `hmd621_monitoring_ci`, so the validation container never touches the production volume. The build stage builds both images, the Nagios core and Thruk:

```bash
cd ~/HMD621_monitoring/docker
NAGIOS_IMAGE=hmd621/nagios-core:ci THRUK_IMAGE=hmd621/thruk:ci \
  docker compose -p hmd621_monitoring_ci config -q
NAGIOS_IMAGE=hmd621/nagios-core:ci THRUK_IMAGE=hmd621/thruk:ci \
  docker compose -p hmd621_monitoring_ci build
NAGIOS_IMAGE=hmd621/nagios-core:ci THRUK_IMAGE=hmd621/thruk:ci \
  docker compose -p hmd621_monitoring_ci run --rm --no-deps nagios validate
```

The last command runs `nagios -v` in a throwaway container and ends with `Total Errors: 0`. The details and the Jenkins job setup are in [docs/ci-cd.md](../ci-cd.md).

The pipeline reads the same secret files that the manual deployment uses, by the path set in the `Jenkinsfile` as `SECRETS_DIR`. It only checks that the files exist, it never reads the values. Keep the directory readable by the Jenkins user only:

```bash
chmod 700 ~/HMD621_monitoring/docker/secrets
chmod 600 ~/HMD621_monitoring/docker/secrets/*
```

The Compose project name is pinned to `hmd621_monitoring`, so the container and the volume keep their names regardless of the directory the commands are run from. On a host that already ran the project under the old directory name, the state volume `nagios-var` is created under the new name and the old one stays behind as an unused volume. Remove it after the next deployment if it is no longer needed:

```bash
docker volume ls | grep nagios-var
```

## Troubleshooting

- View logs: `docker compose logs -f nagios`
- Regenerate the certificate: `rm -f certs/nagios.crt certs/nagios.key`, then `docker compose restart nagios`
- Change the password: write the new value into `secrets/nagios_admin_password`, then run `docker compose up -d --force-recreate`
- The container exits with `The secret file ... is missing`: one of the files in `docker/secrets/` is absent or empty, see section 4

## Scope of this runbook

This runbook covers the Nagios Core container only. It does not include device checks (added in a later PR) or Thruk (deferred until the Livestatus build is decided). The Jenkins pipeline is documented in [docs/ci-cd.md](../ci-cd.md).
