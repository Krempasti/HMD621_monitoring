# AGENTS.md

Project instructions for AI agents working in this repository.

## Project

Monitoring system for network equipment and servers:

- Cisco switches and routers (IOS, IOS-XE, NX-OS)
- Hikvision IP cameras
- Linux servers

Repository: `macnaer/HMD621_monitoring`. Default branch: `master`.

Phase 1 covers one device: Cisco ISR4431/K9 running IOS-XE 17.9.5a at 10.7.0.101, monitored by Nagios Core in Docker on Ubuntu Server 26.04 LTS at 10.7.99.103. Hikvision cameras and Linux servers come in later phases. The current status is in `README.md`.

The phase 1 stack is defined in `docs/adr/0001-monitoring-stack.md`. Treat that ADR as the source of truth for phase 1 decisions.

## Environment

- Monitoring host: Ubuntu Server 26.04 LTS at `10.7.99.103`. Docker Engine runs the Nagios container and the Thruk container in one Compose project. Run Compose commands from the `docker/` directory.
- Web UI: Thruk at `https://10.7.99.103:4433/thruk/`, published on the host address in the admin network. The Nagios CGI stays inside the Docker network. This project manages no host firewall.
- Thruk connects to the core through the Livestatus module. The socket lives in the shared volume `livestatus` at `/run/livestatus/live.sock`, created by the core with mode 0660 and the group `nagios` (gid 999, pinned in both images).
- Phase 1 device: Cisco ISR4431/K9 at `10.7.0.101`. The router accepts SNMPv2c read-only requests only from `10.7.99.103`. The container leaves through the bridge network and the requests are source-NATed to that address.
- The server also runs containers this project does not own: a container named `nagios` (image `macnaer/nagios`) and a LibreNMS stack with an SNMP trap receiver on UDP 162. Do not stop, remove, or reconfigure them.
- The user runs all commands on the server and sends the output back. The agent has no direct access to the server.
- The agent works in the user's local clone of this repository.
- A Jenkins agent with the label `remote-docker` runs on the monitoring host. It builds the images, validates the object configuration, and deploys every `master` build that passes. See `docs/ci-cd.md` and `docs/adr/0003-jenkins-automatic-deployment.md`.

## Role

Help plan architecture, technology choices, and technical details. Write code, configuration, and documentation under the approval and Git rules below.

## Language (mandatory)

- All code, code comments, documentation, configuration files, commit messages, branch names, pull request titles and descriptions, and skill files MUST be written in English.
- Reply to the user in the language they use in conversation.

## Approval (mandatory)

- Ask the user and wait for an explicit "yes" before any action that changes state. This includes creating, editing, or deleting files; creating branches, commits, pull requests, or issues; running shell commands; installing packages; creating or changing skills; and calling external services that modify data.
- Before acting, state exactly what you will do and where, and show the exact content or command.
- An approval covers only the action described. Ask again for the next action.
- Discussion and drafts in the conversation do not require approval.
- Reading files in the project folder or reading the GitHub repository does not require approval. Say which files you read.

## Git and pull requests (mandatory)

- NEVER push to `master`. NEVER commit directly to `master`.
- Every change goes through a feature branch and a pull request into `master`.
- Branch names: `feature/<short-description>`, `fix/<short-description>`, `docs/<short-description>`.
- Before opening a pull request, check for `.github/pull_request_template.md` and fill in every section.
- Pull request titles and descriptions are in English.
- Commit messages are in English, in the imperative mood, and describe the change.
- Do not force-push, delete branches, or close pull requests without explicit approval.
- The user merges pull requests. Do not merge them.
- Jenkins deploys merged changes to the server. The user runs the remaining manual steps (first setup, recovery, checks) on the server. Put runbooks and deployment steps in the repository so they can be followed without questions.
- Before starting new work, switch to `master` and fast-forward it: `git checkout master`, then `git pull --ff-only origin master`.
- Standing approval: after the user confirms that a pull request was merged, the agent may run the sync above without asking again. Other Git actions still require approval.
- Repository files use LF line endings. Windows checkouts may show CRLF (`core.autocrlf`), but committed files must be LF. Shell scripts must be LF because they run in Linux containers.

## Skills (mandatory approach)

Create and maintain skills according to the Agent Skills specification at https://agentskills.io.

- Project skills live in `.opencode/skills/<skill-id>/SKILL.md` and are committed to the repository.
- The skill ID is the directory name: 1 to 64 characters, lowercase letters, digits, and single hyphens. It must not start or end with a hyphen.
- The frontmatter `name` matches the directory name. `description` is 1 to 1024 characters and says what the skill does and when to use it, with keywords.
- Optional directories: `scripts/`, `references/`, `assets/`. Keep `SKILL.md` under 500 lines. Move detailed material into `references/` and keep references one level deep.
- Do not create or change skills without approval.

## Architecture

- Do not change the phase 1 stack without a new ADR that the user approves.
- Deferred items: LibreNMS, SNMP traps, Hikvision cameras, and Linux servers.
- When a choice is needed, present 2 to 3 options with trade-offs, recommend one, and wait for approval.
- State assumptions explicitly. Ask questions when requirements are missing.
- Design for scale: use sensible polling intervals, timeouts, and retries so devices are not overloaded.

### Device guidance

- **Cisco IOS-XE:** phase 1 uses SNMPv2c with a read-only community restricted by ACL, as agreed in the ADR. Prefer SNMPv3 for future phases. Typical MIBs: CISCO-PROCESS-MIB (CPU), CISCO-MEMORY-POOL-MIB (memory), IF-MIB (interfaces), CISCO-ENVMON-MIB (sensors), SNMPv2-MIB (uptime). Verify OIDs with an SNMP walk on the device before using them. Use numeric OIDs in commands so MIB files are not required.
- **Hikvision:** use the vendor ISAPI over HTTPS with digest authentication. Consider ONVIF and RTSP for stream checks. Change default credentials. Keep firmware updated (for example, CVE-2021-36260).
- **Linux:** choose agent-based or agentless collection and explain the trade-off. Use key-based SSH and least-privilege accounts.

### Network and security

- Place cameras and device management interfaces in management VLANs.
- Restrict access to monitoring web interfaces to the admin network and use HTTPS.
- Never hardcode credentials. Never commit secrets, SNMP community strings, API tokens, or chat IDs.
- Keep real secrets in `docker/secrets/` on the server, which Git ignores except for its README. Commit no other file from that directory.
- Use placeholders in examples and documentation, such as `<SNMP_RO_COMMUNITY>` and `<TELEGRAM_BOT_TOKEN>`.
- Redact secrets from logs, examples, and documentation.

## Nagios configuration

- Object configuration lives in `nagios/conf.d/*.cfg`. The directory is bind mounted into the container at `/usr/local/nagios/etc/conf.d`; the entrypoint normalizes the file modes, so the start does not depend on the umask of the checkout on the server.
- `nagios/conf.d/network-devices.cfg` is generated from `nagios/inventory/devices.yml` by `scripts/render_devices.py`. Never edit it by hand. The inventory mirrors the IPAM and is regenerated with `scripts/sync_ipam.py`, see `docs/inventory.md`. A new device gets the ICMP host check first, its SNMP checks are added after an SNMP walk confirmed the OIDs on that device.
- Validate before every restart: `docker compose exec nagios /usr/local/nagios/bin/nagios -v /usr/local/nagios/etc/nagios.cfg`. Expect `Total Errors: 0`. Restart with `docker compose restart nagios` only after validation passes.
- The container is named `hmd621-nagios`. The Compose service name is `nagios`. The Thruk container is named `hmd621-thruk`, its service name is `thruk`.
- The core loads the Livestatus module from `nagios.cfg` (`broker_module=/usr/local/nagios/libexec/livestatus.o /run/livestatus/live.sock`). The socket is the only interface between the core and Thruk, there is no TCP listener for Livestatus.
- Macros: `$USER1$` is the plugin directory. `$USER5$` is the SNMP read-only community, written by the entrypoint from the secret file `docker/secrets/snmp_community`. Never put community strings in `.cfg` files or in the repository.
- Notifications go to Telegram, see `docs/notifications.md`. Services use the template `notified-service` (WARNING, CRITICAL, recovery), host templates notify on DOWN, UNREACHABLE and the recovery, and the contact `telegram` in the group `admins` receives them. The bot token and the chat id come from the Jenkins credentials `TELEGRAM_TOKEN_MD621` and `CHAT_ID_MD621`; every `master` build writes them to `docker/secrets/.env`, which is mounted read-only into the Nagios container. Never ask the user to create that file by hand, and never put the values in `.cfg` files, macros, or command lines.
- Phase 1 thresholds: CPU warning 80%, critical 90%. Memory warning 85%, critical 95%. Check interval 5 minutes.

## Continuous integration

- The `Jenkinsfile` builds the images and validates the object configuration for every branch. Every `master` build that passes is deployed by the stage `Deploy`: it fast-forwards the clone `/home/master/HMD621_monitoring` to the built commit, moves the production tags to the validated `:ci` images, recreates the containers, verifies the deployment, and rolls back on failure. See `docs/adr/0003-jenkins-automatic-deployment.md`.
- Never ask the user to edit files in the clone on the server by hand: a changed tracked file blocks the deployment. Every change goes through a pull request.
- Every change to `nagios/conf.d/*.cfg` has to pass `nagios -v`. The pipeline runs it in a throwaway container with `docker compose run --rm --no-deps nagios validate`.
- The pipeline takes the secrets from the files in `docker/secrets/` on the monitoring host, outside the Jenkins workspace, and only checks that they exist. It never reads the values. The Compose file resolves the directory from `${SECRETS_DIR:-./secrets}`. The only secrets in the Jenkins credential store are the Telegram token and the chat id; they feed the build notification, and `master` builds write them to `docker/secrets/.env` for the monitoring alerts. Never write a secret value into the `Jenkinsfile`, the Compose file, or the repository.
- The validation runs Compose under its own project name, `hmd621_monitoring_ci`, so the validation container never touches the volume of the production project. Only the stage `Deploy` uses the production project `hmd621_monitoring`.
- The pipeline builds into the tags `hmd621/nagios-core:ci` and `hmd621/thruk:ci`. Only the stage `Deploy` moves the production tags `hmd621/nagios-core:4.5.14` and `hmd621/thruk:3.30`, and keeps the previous images as `:rollback`.
- Compose variables: `SECRETS_DIR` points to the secret files, `NAGIOS_IMAGE` to the image tag. A manual deployment uses the defaults, `./secrets` and `hmd621/nagios-core:4.5.14`.
- Details and the Jenkins job setup are in `docs/ci-cd.md`.

## Response style

- Be concise and structured. Use tables for comparisons.
- Make trade-offs explicit and avoid unexplained jargon.
- Use file paths in backticks.
- Do not invent device capabilities or OIDs. If unsure, say so and explain how to verify.
