# Local secrets

This directory is ignored by Git except for this README. Create the files
locally before starting the Compose stack:

- `nagios_admin_password`: the password of the web interface user. It protects the CGI of the core and the Thruk interface, both use the same login.
- `snmp_community`: the read-only SNMPv2c community configured on the router.
Both files must exist, otherwise Compose refuses to start.

The directory also holds `.env` with the Telegram bot token and chat id of the
monitoring alerts. Do not create it by hand: every `master` build of the
Jenkins pipeline writes it from the Jenkins credentials `TELEGRAM_TOKEN_MD621`
and `CHAT_ID_MD621`, see `docs/notifications.md`. A missing `.env` only
disables the alerts.

Each of the two files above holds only the exact value on one line, without quotes and without a
`KEY=` prefix. Example format only; replace it and do not use it as a real
credential:

    replace-with-the-existing-read-only-community

The community is stored in the container's runtime Nagios resource file and is
never stored in Git. The accepted character set is letters, digits, periods,
underscores, and hyphens, so the value cannot break the Nagios plugin commands
that read it.

The Compose file resolves this directory from `${SECRETS_DIR:-./secrets}`. A
manual deployment uses the default, the Jenkins pipeline sets `SECRETS_DIR` to
the directory on the server. The pipeline only checks that the two files
exist, it never reads the values. It writes `.env` with mode 0600.

Keep the files readable by the deployment administrator only:

```sh
chmod 600 secrets/nagios_admin_password
chmod 600 secrets/snmp_community
```

## Rotation

```sh
NEW='<new value>'
printf '%s' "$NEW" | sudo tee /home/master/HMD621_monitoring/docker/secrets/snmp_community >/dev/null
sudo chmod 600 /home/master/HMD621_monitoring/docker/secrets/snmp_community
cd /home/master/HMD621_monitoring/docker && docker compose up -d --force-recreate
```

The same steps with `nagios_admin_password` rotate the password of the web
interface. The entrypoint applies both on every start.

The Telegram values are rotated in Jenkins: update the two credentials, run a
`master` build, then `docker compose restart nagios`.

SNMPv2c sends the community unencrypted on the network. Restrict UDP/161 on the
router to the monitoring host, see the skill `cisco-device-monitoring`.

Do not paste secret values into chat, commits, issues, or PRs.
