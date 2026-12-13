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
| Secrets | Jenkins credentials `TELEGRAM_TOKEN_MD621`, `CHAT_ID_MD621` | The bot token and the chat id, written by the pipeline to `docker/secrets/.env` |

The contact `nagiosadmin` of the sample configuration notifies by email, and
the image has no mail binary. Its notifications are disabled in the
`Dockerfile`, so the core does not log failed mail commands.

## Secret handling

The Jenkins credential store is the source of the bot token and the chat id,
the same Secret text credentials that send the build notifications:

| Jenkins credential ID | Pipeline variable | Key in `docker/secrets/.env` |
|---|---|---|
| `TELEGRAM_TOKEN_MD621` | `TELEGRAM_TOKEN_MD621` | `TELEGRAM_TOKEN_MD621` |
| `CHAT_ID_MD621` | `TELEGRAM_CHAT_ID_MD621` | `TELEGRAM_CHAT_ID_MD621` |

- Every build of `master` runs the stage `Write the Telegram configuration`.
  It writes both values to `docker/secrets/.env` on the monitoring host, with
  mode 0600, replaced atomically. The values never reach the build log.
- Nobody creates or edits the file by hand. Git ignores it.
- Compose mounts the secrets directory read-only at `/run/hmd621-secrets`.
- The entrypoint copies the values at every start into
  `/usr/local/nagios/etc/telegram.conf`, owned by `root:nagios` with mode
  0640. The script runs as the `nagios` user and cannot read the mounted file.
- The script passes the request URL, which contains the token, to curl in a
  private config file with mode 0600, so the token does not show up in the
  process list. The file is removed when the script ends.
- A missing `.env` or empty values disable the alerts. The core still starts,
  the entrypoint logs `The Telegram values in /run/hmd621-secrets/.env are
  missing or empty`, and the pipeline only warns.

## Setup on the server

1. Check that the Jenkins credentials `TELEGRAM_TOKEN_MD621` and
   `CHAT_ID_MD621` exist. The bot has to be a member of the chat, a group chat
   id starts with `-`.
2. Run a build of `master` in Jenkins. The log shows
   `Wrote /home/master/HMD621_monitoring/docker/secrets/.env`.
3. Deploy, so the entrypoint reads the file:

```bash
cd ~/HMD621_monitoring && git pull
cd docker
docker compose up -d --build nagios
docker compose logs --tail=50 nagios | grep -i telegram
```

No line `The Telegram values ... are missing or empty` means the alerts are on.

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
ls -l ~/HMD621_monitoring/docker/secrets/.env
docker compose logs nagios | grep -i -E 'telegram|NOTIFICATION'
docker compose exec nagios ls -l /usr/local/nagios/etc/telegram.conf
```

- No `.env` on the host: the stage `Write the Telegram configuration` did not
  run or failed, see its warning in the build log. It runs for `master` only.
- `SERVICE NOTIFICATION: telegram;...` in the log: the core sent the alert.
- `notify_telegram: ... notification skipped`: the configuration file is
  missing or empty, check `.env` and restart the container.
- No notification line at all: the state is still soft, the object is
  acknowledged or in a downtime, or the notifications were disabled in Thruk.

## Rotation

Update the two credentials in Jenkins, run a build of `master`, then restart
the core so the entrypoint reads the new values:

```bash
cd ~/HMD621_monitoring/docker
docker compose restart nagios
```
