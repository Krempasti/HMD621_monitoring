# Local secrets

This directory is ignored by Git except for this README. Create the files
locally before starting the Compose stack:

- `nagios_admin_password`: the password of the web interface user. It protects the CGI of the core and the Thruk interface, both use the same login.
- `snmp_community`: the read-only SNMPv2c community configured on the router.
- `telegram_bot_token`: the token of the Telegram bot that sends the monitoring alerts, see `docs/notifications.md`.
- `telegram_chat_id`: the id of the chat that receives the alerts. A group chat id starts with `-`.

All four files must exist, otherwise Compose refuses to start. Empty Telegram
files disable the alerts, the core still starts.

Each file holds only the exact value on one line, without quotes and without a
`KEY=` prefix. Example format only; replace it and do not use it as a real
credential:

    replace-with-the-existing-read-only-community

The community is stored in the container's runtime Nagios resource file and is
never stored in Git. The accepted character set is letters, digits, periods,
underscores, and hyphens, so the value cannot break the Nagios plugin commands
that read it.

The Compose file resolves this directory from `${SECRETS_DIR:-./secrets}`. A
manual deployment uses the default, the Jenkins pipeline sets `SECRETS_DIR` to
the directory on the server. The pipeline only checks that the files exist, it
never reads the values.

Keep the files readable by the deployment administrator only:

```sh
chmod 600 secrets/nagios_admin_password
chmod 600 secrets/snmp_community
chmod 600 secrets/telegram_bot_token
chmod 600 secrets/telegram_chat_id
```

## Rotation

```sh
NEW='<new value>'
printf '%s' "$NEW" | sudo tee /home/master/HMD621_monitoring/docker/secrets/snmp_community >/dev/null
sudo chmod 600 /home/master/HMD621_monitoring/docker/secrets/snmp_community
cd /home/master/HMD621_monitoring/docker && docker compose up -d --force-recreate
```

The same steps with `nagios_admin_password`, `telegram_bot_token` or
`telegram_chat_id` rotate the password of the web interface or the Telegram
values. The entrypoint applies all of them on every start.

SNMPv2c sends the community unencrypted on the network. Restrict UDP/161 on the
router to the monitoring host, see the skill `cisco-device-monitoring`.

Do not paste secret values into chat, commits, issues, or PRs.
