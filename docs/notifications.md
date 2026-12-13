# Telegram alerts

Nagios sends the alerts of the monitored devices to a Telegram chat. ADR 0001
names the Telegram group as the notification channel. This document describes
the implementation.

These alerts are about the monitored devices. The build notifications of the
Jenkins pipeline are a separate mechanism, see [ci-cd.md](ci-cd.md).

## What is sent

| Object | States | Repeated |
|---|---|---|
| Service | WARNING, CRITICAL, and the recovery to OK | Every 60 minutes while the state is not OK |
| Host | DOWN, UNREACHABLE, and the recovery to UP | Every 60 minutes while the state is not UP |

- Only hard states notify: a check has to fail `max_check_attempts` times in a
  row, so a single lost SNMP reply does not alert.
- UNKNOWN is not sent, for example an SNMP timeout of a service check. A real
  outage of the device shows up as the host going DOWN.
- While a host is DOWN, Nagios suppresses the notifications of its services.
- A host that is not enabled in the inventory is never checked, so it never
  notifies.
- Acknowledging a problem in Thruk stops the repetition until the state
  changes. A scheduled downtime suppresses the alerts while it lasts.

A message looks like this:

```
🔴 HMD621 CRITICAL: rtr1.academy (Cisco ISR4431/K9) / CPU 5min
Type: PROBLEM
Host: rtr1.academy
Service: CPU 5min
Output: SNMP CRITICAL - *93*
Time: Sun Dec 13 10:15:00 EET 2026
```

## How it works

| Part | File | Role |
|---|---|---|
| Templates | `nagios/conf.d/notifications.cfg` | The service template `notified-service`, which every service of the router uses |
| Host templates | `nagios/conf.d/cisco-isr4431.cfg`, `nagios/conf.d/host-templates.cfg` | Enable the host notifications |
| Contact | `nagios/conf.d/notifications.cfg` | The contact `telegram`, a member of the group `admins`, which is the contact group of every host |
| Commands | `nagios/conf.d/notifications.cfg` | `notify-host-by-telegram` and `notify-service-by-telegram` call the script with plain macros |
| Script | `docker/nagios/plugins/notify_telegram.sh` | Builds the message and posts it with curl |
| Secrets | `docker/secrets/telegram_bot_token`, `docker/secrets/telegram_chat_id` | The bot token and the chat id |

The contact `nagiosadmin` of the sample configuration notifies by email, and
the image has no mail binary. Its notifications are disabled in the
`Dockerfile`, so the core does not log failed mail commands.

## Secret handling

- The token and the chat id are Docker secrets. They never appear in the
  repository, the Compose file, the environment or the command line.
- The entrypoint copies them at every start into
  `/usr/local/nagios/etc/telegram.conf`, owned by `root:nagios` with mode
  0640. The script runs as the `nagios` user and cannot read `/run/secrets`.
- The script passes the request URL, which contains the token, to curl in a
  private config file with mode 0600, so the token does not show up in the
  process list. The file is removed when the script ends.
- Empty secret files disable the alerts. The core still starts and the
  entrypoint logs `The Telegram secrets are missing or empty`.

## Setup on the server

Create the secret files, see section 4 of
[server-setup.md](runbooks/server-setup.md):

```bash
cd ~/HMD621_monitoring/docker
umask 077
printf '%s' '<TELEGRAM_BOT_TOKEN>' > secrets/telegram_bot_token
printf '%s' '<TELEGRAM_CHAT_ID>'   > secrets/telegram_chat_id
chmod 600 secrets/telegram_bot_token secrets/telegram_chat_id
docker compose up -d --build nagios
```

The bot has to be a member of the chat. A group chat id starts with `-`.

Send a test message:

```bash
docker compose exec -u nagios nagios /usr/local/nagios/libexec/notify_telegram.sh \
  service PROBLEM rtr1.academy rtr1.academy Test WARNING "Test notification" "$(date)"
```

The message arrives within a few seconds. If it does not, the command prints
the error of curl, for example `401` for a wrong token or `400` for a wrong
chat id.

## Troubleshooting

```bash
docker compose logs nagios | grep -i -E 'telegram|NOTIFICATION'
docker compose exec nagios ls -l /usr/local/nagios/etc/telegram.conf
```

- `SERVICE NOTIFICATION: telegram;...` in the log: the core sent the alert.
- `notify_telegram: ... notification skipped`: the configuration file is
  missing or empty, check the secret files and recreate the container.
- No notification line at all: the state is still soft, the object is
  acknowledged or in a downtime, or the notifications were disabled in Thruk.

## Rotation

Write the new value into the secret file, then recreate the container:

```bash
cd ~/HMD621_monitoring/docker
docker compose up -d --force-recreate nagios
```
