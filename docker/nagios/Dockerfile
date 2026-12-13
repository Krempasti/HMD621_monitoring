FROM ubuntu:24.04

ARG NAGIOS_VERSION=4.5.14
ARG NAGIOS_CORE_SHA256=dce59f306577789c56d2748471d4c3856ecba8572d6b0811cf79f9de2f9afabb
ARG NAGIOS_PLUGINS_VERSION=2.5
ARG NAGIOS_PLUGINS_SHA256=44d1510b5e17055fd9aa4a1d9662a234fc5d5c1b96548852c8e78701584b2684
# Livestatus module, see docs/adr/0002-thruk-livestatus.md. The fork carries the
# Nagios 4.5.9 headers and fixes the recurring timeperiod cache log error.
ARG MK_LIVESTATUS_COMMIT=42f8eafb96706e2b0025e285a31637106345acd8
ARG MK_LIVESTATUS_SHA256=4c272970ac15f83af1bb9f78a237655e902bef8c9aaef8195b6e2cb3287c1a0b
# The ids of the nagios user are pinned: the state volume keeps its ownership,
# and the livestatus socket is created with the group of the core process, so
# the web server of the Thruk image needs the same gid to read the socket.
ARG NAGIOS_UID=1001
ARG NAGIOS_GID=999

ENV DEBIAN_FRONTEND=noninteractive

# The ping binary has to be present before the Nagios plugins are configured:
# the configure of check_ping probes the syntax of the system ping and bakes
# the command line into the plugin. Without the binary the host check cannot
# work, see the setcap of /bin/ping in the plugins build step.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      apache2 apache2-utils build-essential ca-certificates iputils-ping libcap2-bin libgd-dev \
      libssl-dev libapache2-mod-php openssl php snmp supervisor unzip wget \
 && rm -rf /var/lib/apt/lists/*

# The build dependencies of the Livestatus module, see the next build step:
# librrd for rrd_xport, Boost for the asio event loop, libre2 for the pattern
# matching. The configure of the module fails without them.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      libboost-dev libboost-system-dev librrd-dev libre2-dev \
 && rm -rf /var/lib/apt/lists/*

# The group and the user are created with the pinned ids before the install.
# The install script of Nagios Core skips its own creation for existing
# accounts, and the ownership of the state volume and of the livestatus
# socket stays stable across image builds.
RUN groupadd -g ${NAGIOS_GID} nagios \
 && useradd -u ${NAGIOS_UID} -g nagios -d /usr/local/nagios -s /usr/sbin/nologin nagios

RUN mkdir -p /tmp/build && cd /tmp/build \
 && wget -q "https://github.com/NagiosEnterprises/nagioscore/releases/download/nagios-${NAGIOS_VERSION}/nagios-${NAGIOS_VERSION}.tar.gz" \
 && echo "${NAGIOS_CORE_SHA256}  nagios-${NAGIOS_VERSION}.tar.gz" | sha256sum -c - \
 && tar xzf "nagios-${NAGIOS_VERSION}.tar.gz" \
 && cd "nagios-${NAGIOS_VERSION}" \
 && ./configure --with-httpd-conf=/etc/apache2/sites-enabled \
 && make all \
 && make install-groups-users \
 && usermod -a -G nagios www-data \
 && make install \
 && make install-commandmode \
 && make install-config \
 && make install-webconf

RUN cd /tmp/build \
 && wget -q "https://github.com/nagios-plugins/nagios-plugins/releases/download/release-${NAGIOS_PLUGINS_VERSION}/nagios-plugins-${NAGIOS_PLUGINS_VERSION}.tar.gz" \
 && echo "${NAGIOS_PLUGINS_SHA256}  nagios-plugins-${NAGIOS_PLUGINS_VERSION}.tar.gz" | sha256sum -c - \
 && tar xzf "nagios-plugins-${NAGIOS_PLUGINS_VERSION}.tar.gz" \
 && cd "nagios-plugins-${NAGIOS_PLUGINS_VERSION}" \
 && ./configure --prefix=/usr/local/nagios --with-nagios-user=nagios --with-nagios-group=nagios \
 && make \
 && make install \
 && setcap cap_net_raw+ep /usr/local/nagios/libexec/check_icmp \
 && setcap cap_net_raw+ep /bin/ping

# The livestatus module gives Thruk read access to the running core, see
# docs/adr/0002-thruk-livestatus.md. The socket path is the shared volume
# that the Compose file mounts into the Nagios and the Thruk container.
# The dependency tracking is disabled: the generated Makefile includes about
# a hundred .deps/*.Po files that have no rule of their own, and make stops
# on the first missing one. A one shot build in Docker does not need them.
RUN cd /tmp/build \
 && wget -q "https://github.com/EdCa361/mk_livestatus-for-Nagios-4.5.X/archive/${MK_LIVESTATUS_COMMIT}.tar.gz" \
 && echo "${MK_LIVESTATUS_SHA256}  ${MK_LIVESTATUS_COMMIT}.tar.gz" | sha256sum -c - \
 && tar xzf "${MK_LIVESTATUS_COMMIT}.tar.gz" \
 && cd "mk_livestatus-for-Nagios-4.5.X-${MK_LIVESTATUS_COMMIT}" \
 && ./configure --disable-dependency-tracking \
 && make -j"$(nproc)" \
 && install -m 0755 src/livestatus.o /usr/local/nagios/libexec/livestatus.o \
 && install -m 0755 src/unixcat /usr/local/nagios/libexec/unixcat \
 && echo "broker_module=/usr/local/nagios/libexec/livestatus.o /run/livestatus/live.sock" >> /usr/local/nagios/etc/nagios.cfg \
 && rm -rf /tmp/build

RUN mkdir -p /usr/local/nagios/etc/conf.d /certs \
 && echo "cfg_dir=/usr/local/nagios/etc/conf.d" >> /usr/local/nagios/etc/nagios.cfg \
 && a2dissite 000-default \
 && a2enmod ssl cgi rewrite \
 && a2ensite default-ssl \
 && echo "ServerName localhost" > /etc/apache2/conf-available/servername.conf \
 && a2enconf servername \
 && sed -i 's#/etc/ssl/certs/ssl-cert-snakeoil.pem#/certs/nagios.crt#; s#/etc/ssl/private/ssl-cert-snakeoil.key#/certs/nagios.key#' /etc/apache2/sites-available/default-ssl.conf

# The Telegram alerts, see docs/notifications.md. curl sends the message, it
# is installed in a layer of its own so the compiled layers above stay cached.
# The contact nagiosadmin of the sample configuration notifies by email, and
# the image has no mail binary: its notifications are disabled, the alerts go
# through the telegram contact of nagios/conf.d/notifications.cfg. The grep
# fails the build when the sample file changes and the edit does not apply.
RUN apt-get update \
 && apt-get install -y --no-install-recommends curl \
 && rm -rf /var/lib/apt/lists/* \
 && sed -i \
      -e '/contact_name *nagiosadmin/a\    host_notifications_enabled      0' \
      -e '/contact_name *nagiosadmin/a\    service_notifications_enabled   0' \
      /usr/local/nagios/etc/objects/contacts.cfg \
 && grep -q '^ *service_notifications_enabled *0' /usr/local/nagios/etc/objects/contacts.cfg \
 && grep -q '^ *host_notifications_enabled *0' /usr/local/nagios/etc/objects/contacts.cfg

# check_nwc_health of ConSol Labs for the hardware health of the Cisco
# switches, see docs/adr/0004-check-nwc-health.md. The release tarball bundles
# the GLPlugin library, the tag archives on GitHub do not. perl -c compiles the
# installed plugin with all its modules, so a missing Perl dependency fails the
# build instead of the first check.
ARG NWC_HEALTH_VERSION=12.10.1
ARG NWC_HEALTH_SHA256=993a22516961571fa98d1f17804cb5824c0d872db310514b7d025b37dbe0656e
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      libfile-slurp-perl libjson-perl libjson-xs-perl libnet-snmp-perl \
 && rm -rf /var/lib/apt/lists/* \
 && mkdir -p /tmp/nwc && cd /tmp/nwc \
 && wget -q "https://labs.consol.de/assets/downloads/nagios/check_nwc_health-${NWC_HEALTH_VERSION}.tar.gz" \
 && echo "${NWC_HEALTH_SHA256}  check_nwc_health-${NWC_HEALTH_VERSION}.tar.gz" | sha256sum -c - \
 && tar xzf "check_nwc_health-${NWC_HEALTH_VERSION}.tar.gz" \
 && cd "check_nwc_health-${NWC_HEALTH_VERSION}" \
 && ./configure --prefix=/usr/local/nagios --with-nagios-user=nagios --with-nagios-group=nagios --with-perl=/usr/bin/perl \
 && make \
 && make install \
 && test -x /usr/local/nagios/libexec/check_nwc_health \
 && perl -c /usr/local/nagios/libexec/check_nwc_health \
 && rm -rf /tmp/nwc

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY supervisord.conf /etc/supervisord.conf
COPY plugins/check_cisco_mem.sh /usr/local/nagios/libexec/check_cisco_mem.sh
COPY plugins/check_cisco_port_security.sh /usr/local/nagios/libexec/check_cisco_port_security.sh
COPY plugins/notify_telegram.sh /usr/local/nagios/libexec/notify_telegram.sh
RUN chmod 755 /usr/local/nagios/libexec/check_cisco_mem.sh /usr/local/nagios/libexec/check_cisco_port_security.sh /usr/local/nagios/libexec/notify_telegram.sh
COPY plugins/check_ifoper_by_name.sh /usr/local/nagios/libexec/check_ifoper_by_name.sh
COPY plugins/check_mikrotik_dhcp.sh /usr/local/nagios/libexec/check_mikrotik_dhcp.sh
COPY plugins/check_mikrotik_health.sh /usr/local/nagios/libexec/check_mikrotik_health.sh
COPY plugins/check_mikrotik_resource.sh /usr/local/nagios/libexec/check_mikrotik_resource.sh
COPY plugins/check_mikrotik_uplink.sh /usr/local/nagios/libexec/check_mikrotik_uplink.sh
COPY plugins/notify_telegram.sh /usr/local/nagios/libexec/notify_telegram.sh
RUN chmod 755 /usr/local/nagios/libexec/check_cisco_mem.sh /usr/local/nagios/libexec/check_ifoper_by_name.sh /usr/local/nagios/libexec/check_mikrotik_dhcp.sh /usr/local/nagios/libexec/check_mikrotik_health.sh /usr/local/nagios/libexec/check_mikrotik_resource.sh /usr/local/nagios/libexec/check_mikrotik_uplink.sh /usr/local/nagios/libexec/notify_telegram.sh
COPY plugins/check_stp_top_changes.sh /usr/local/nagios/libexec/check_stp_top_changes.sh
COPY plugins/notify_telegram.sh /usr/local/nagios/libexec/notify_telegram.sh
RUN chmod 755 /usr/local/nagios/libexec/check_cisco_mem.sh /usr/local/nagios/libexec/check_ifoper_by_name.sh /usr/local/nagios/libexec/check_mikrotik_health.sh /usr/local/nagios/libexec/check_mikrotik_resource.sh /usr/local/nagios/libexec/check_stp_top_changes.sh /usr/local/nagios/libexec/notify_telegram.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

EXPOSE 443
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
