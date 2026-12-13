#!/bin/sh
set -eu

# The object configuration is bind mounted from the clone on the server. Git
# creates new files with the umask of the checkout, which can deny the read
# for the nagios user and break the start. The modes are normalized here, so
# the start never depends on the umask of whoever pulled the repository.
chmod 755 /usr/local/nagios/etc/conf.d
chmod 644 /usr/local/nagios/etc/conf.d/*

# The secrets reach the container as read-only files in /run/secrets. They are
# kept outside the repository, see docker/secrets/README.md. A command
# substitution strips the trailing newline, an empty file is caught below.

# The mode validate prepares the resource file and validates the object
# configuration. Apache and the core are not started, so the command can run
# in a throwaway container while the production container is running.
if [ "${1:-}" = "validate" ]; then
  if [ ! -f /run/secrets/snmp_community ]; then
    echo "The secret file /run/secrets/snmp_community is missing" >&2
    exit 1
  fi
  SNMP_RO_COMMUNITY="$(cat /run/secrets/snmp_community)"
  : "${SNMP_RO_COMMUNITY:?SNMP_RO_COMMUNITY must not be empty}"
  RESOURCE_FILE=/usr/local/nagios/etc/resource.cfg
  printf '$USER1$=/usr/local/nagios/libexec\n$USER5$=%s\n' "$SNMP_RO_COMMUNITY" > "$RESOURCE_FILE"
  chown root:nagios "$RESOURCE_FILE"
  chmod 640 "$RESOURCE_FILE"
  /usr/local/nagios/bin/nagios -v /usr/local/nagios/etc/nagios.cfg
  exit 0
fi

: "${NAGIOS_ADMIN_USER:?NAGIOS_ADMIN_USER must be set in the Compose environment}"
: "${CERT_IP:?CERT_IP must be set in the Compose environment}"

if [ ! -f /run/secrets/nagios_admin_password ]; then
  echo "The secret file /run/secrets/nagios_admin_password is missing" >&2
  exit 1
fi
NAGIOS_ADMIN_PASSWORD="$(cat /run/secrets/nagios_admin_password)"

if [ ! -f /run/secrets/snmp_community ]; then
  echo "The secret file /run/secrets/snmp_community is missing" >&2
  exit 1
fi
SNMP_RO_COMMUNITY="$(cat /run/secrets/snmp_community)"

: "${NAGIOS_ADMIN_PASSWORD:?NAGIOS_ADMIN_PASSWORD must not be empty}"
: "${SNMP_RO_COMMUNITY:?SNMP_RO_COMMUNITY must not be empty}"

HTPASSWD_FILE=/usr/local/nagios/etc/htpasswd.users
htpasswd -B -b -c "$HTPASSWD_FILE" "$NAGIOS_ADMIN_USER" "$NAGIOS_ADMIN_PASSWORD"
chown root:nagios "$HTPASSWD_FILE"
chmod 640 "$HTPASSWD_FILE"

RESOURCE_FILE=/usr/local/nagios/etc/resource.cfg
printf '$USER1$=/usr/local/nagios/libexec\n$USER5$=%s\n' "$SNMP_RO_COMMUNITY" > "$RESOURCE_FILE"
chown root:nagios "$RESOURCE_FILE"
chmod 640 "$RESOURCE_FILE"

# The Telegram alerts, see docs/notifications.md. The Jenkins pipeline writes
# the bot token and the chat id from its credentials into the .env file of the
# secrets directory, which is mounted read-only. The notification script runs
# as the nagios user and cannot read that file, so the values are copied into
# a file that only root and the nagios group can read. A missing file or empty
# values disable the alerts, the core still starts.
TELEGRAM_ENV=/run/hmd621-secrets/.env
TELEGRAM_CONF=/usr/local/nagios/etc/telegram.conf
TELEGRAM_BOT_TOKEN=""
TELEGRAM_CHAT_ID=""
if [ -f "$TELEGRAM_ENV" ]; then
  TELEGRAM_BOT_TOKEN="$(sed -n 's/^TELEGRAM_TOKEN_MD621=//p' "$TELEGRAM_ENV" | tr -d '\r' | head -n 1)"
  TELEGRAM_CHAT_ID="$(sed -n 's/^TELEGRAM_CHAT_ID_MD621=//p' "$TELEGRAM_ENV" | tr -d '\r' | head -n 1)"
fi
if [ -n "$TELEGRAM_BOT_TOKEN" ] && [ -n "$TELEGRAM_CHAT_ID" ]; then
  ( umask 077; printf 'TELEGRAM_BOT_TOKEN=%s\nTELEGRAM_CHAT_ID=%s\n' "$TELEGRAM_BOT_TOKEN" "$TELEGRAM_CHAT_ID" > "$TELEGRAM_CONF" )
  chown root:nagios "$TELEGRAM_CONF"
  chmod 640 "$TELEGRAM_CONF"
else
  rm -f "$TELEGRAM_CONF"
  echo "The Telegram values in $TELEGRAM_ENV are missing or empty, the alerts are disabled" >&2
fi
unset TELEGRAM_BOT_TOKEN TELEGRAM_CHAT_ID

if [ ! -f /certs/nagios.crt ] || [ ! -f /certs/nagios.key ]; then
  echo "Generating self-signed certificate for ${CERT_IP}"
  openssl req -x509 -nodes -newkey rsa:2048 -days 825 \
    -keyout /certs/nagios.key -out /certs/nagios.crt \
    -subj "/CN=${CERT_IP}" -addext "subjectAltName=IP:${CERT_IP}"
  chmod 600 /certs/nagios.key
fi

# The livestatus socket lives in a volume that Docker creates as root. The
# core writes the socket as the nagios user, the Thruk container reads it
# with the same gid, so the directory belongs to the nagios group.
if [ -d /run/livestatus ]; then
  chown nagios:nagios /run/livestatus
  chmod 750 /run/livestatus
fi

/usr/sbin/apache2ctl configtest
/usr/local/nagios/bin/nagios -v /usr/local/nagios/etc/nagios.cfg

exec /usr/bin/supervisord -c /etc/supervisord.conf
