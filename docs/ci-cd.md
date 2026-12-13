# CI/CD

The `Jenkinsfile` in the repository root describes the pipeline. It runs on the
`remote-docker` agent, which is the monitoring host itself.

The pipeline builds and validates every branch. Every `master` build that
passes all validation stages is deployed to the running stack, see
[ADR 0003](adr/0003-jenkins-automatic-deployment.md) and
[Deployment](#deployment). The manual steps of
[server-setup.md](runbooks/server-setup.md) stay for the first setup and for
recovery.

## Pipeline stages

1. Checkout the repository on the agent.
2. Verify the agent: Docker and Docker Compose are installed, the secret
   directory with both files exists, curl is available for the Telegram
   notification, and python3 with PyYAML is available for the inventory
   check. A missing `secrets/.env` only prints a warning.
3. Write the Telegram configuration, `master` builds only: the bot token and
   the chat id of the Jenkins credentials go to `secrets/.env` on the
   monitoring host for the monitoring alerts, see
   [notifications.md](notifications.md). A failure only warns.
4. Validate the Compose file with `docker compose config -q`. The quiet flag
   keeps the resolved values out of the build log.
5. Check that `nagios/conf.d/network-devices.cfg` matches
   `nagios/inventory/devices.yml` with `scripts/render_devices.py --check`.
   A hand edit of the generated file or a forgotten render fails the build
   before the images are built.
6. Build both images into the tags `hmd621/nagios-core:ci` and
   `hmd621/thruk:ci`. The production tags `hmd621/nagios-core:4.5.14` and
   `hmd621/thruk:3.30` are moved only by the stage `Deploy`, after every
   validation has passed.
7. Validate the Nagios configuration in a throwaway container with
   `nagios -v`. The container is removed afterwards, the production container
   and its state are not affected.
8. Deploy, `master` builds only, see [Deployment](#deployment).

Every branch is built and validated. Stages 3 and 8 run for `master` only.

## Deployment

The stage `Deploy` puts the validated revision live. The running stack, Compose
project `hmd621_monitoring`, keeps running from the clone
`/home/master/HMD621_monitoring` (`DEPLOY_DIR`), the same clone that the
runbook uses.

1. **Check the clone.** The clone must be on the branch `master` and must
   have no changes in tracked files. Otherwise the build fails and nothing is
   changed.
2. **Fast-forward the clone.** `git fetch` and `git merge --ff-only` to the
   built commit. A clone that has diverged fails the build, nothing is
   changed.
3. **Move the production tags.** The running images are tagged
   `hmd621/nagios-core:rollback` and `hmd621/thruk:rollback`, the validated
   `:ci` images become `hmd621/nagios-core:4.5.14` and `hmd621/thruk:3.30`.
   There is no second build.
4. **Recreate the containers.** `docker compose up -d --no-build` with the
   production tags. The Nagios container is always recreated, so a
   configuration-only change goes live. Thruk is recreated only when its image
   changed. Thruk loses its backend for a few seconds.
5. **Verify.** Livestatus answers within 3 minutes, `nagios -v` in the running
   container reports no error, Livestatus lists `rtr1.academy`, and
   `https://10.7.99.103:4433/thruk/` answers `401`.
6. **Roll back on failure.** When step 3, 4 or 5 fails, the clone is reset to
   the previous commit, the `:rollback` images get the production tags back,
   the containers are recreated, and the build fails.

The Telegram build message reports `Deploy: deployed`, `not deployed` or
`rolled back`.

The rollback restores the images and the configuration, not the state of the
core in the volume `nagios-var`. After a rollback the clone is behind
`origin/master` until a fix is merged, the next build fast-forwards it.

### When the deployment is blocked

The build log names the cause:

- `The clone ... is on <branch>, not on master`: switch the clone back with
  `git -C ~/HMD621_monitoring checkout master`.
- `The clone ... has local changes`: a file in the clone was edited by hand.
  Move the change into a pull request, then discard it with
  `git -C ~/HMD621_monitoring checkout -- <file>`.
- `Not possible to fast-forward`: the clone has local commits. Inspect them
  with `git -C ~/HMD621_monitoring log origin/master..master`.

Then run the job again.

### Manual rollback

When a deployed revision misbehaves later, put the previous images back by
hand:

```bash
cd ~/HMD621_monitoring/docker
docker image tag hmd621/nagios-core:rollback hmd621/nagios-core:4.5.14
docker image tag hmd621/thruk:rollback hmd621/thruk:3.30
docker compose up -d --no-build --force-recreate
```

A configuration problem is fixed with a pull request, its merge deploys the
fix.

## The validate mode of the entrypoint

`docker compose run --rm --no-deps nagios validate` runs the entrypoint with
the argument `validate`. The mode writes the resource file with `$USER1$` and
`$USER5$`, then runs `nagios -v` and exits with its status code.

Apache and the core are not started. The mode also reads the SNMP community from
the secret file mounted in `/run/secrets`, so it needs the same secret files as
the production container, but it never binds a port and never touches the state
of the production container.

The mode reads only the object configuration from `nagios/conf.d`, which the
pipeline mounts from the workspace. A broken object configuration therefore
fails the build before anything is deployed.

## Secrets during a pipeline run

The secret values never reach the workspace, the command line or the build log.
They stay in two files on the monitoring host, outside the Jenkins workspace, and
the pipeline only checks that they exist. It never reads the values.

The files are the same ones that the manual deployment uses. The directory is set
in the `Jenkinsfile`:

```groovy
SECRETS_DIR = '/home/master/HMD621_monitoring/docker/secrets'
```

Change it when the clone lives somewhere else. The directory holds one file per
secret, see `docker/secrets/README.md`:

| File | Content |
| --- | --- |
| `nagios_admin_password` | the Nagios web interface password |
| `snmp_community` | the SNMPv2c read-only community of the router |
| `.env` | the Telegram bot token and chat id of the monitoring alerts, written by the pipeline |

The `Verify agent` stage checks that the directory and the first two files
exist. The pipeline never reads them. `.env` is not created by hand: the stage
`Write the Telegram configuration` writes it from the Jenkins credentials. The
Compose file resolves the directory from `SECRETS_DIR`:

```yaml
secrets:
  nagios_admin_password:
    file: ${SECRETS_DIR:-./secrets}/nagios_admin_password
  snmp_community:
    file: ${SECRETS_DIR:-./secrets}/snmp_community
```

The values reach the container as read-only files in `/run/secrets`, never as
environment variables, so `docker inspect` does not show them.

The only secrets in the Jenkins credential store are the Telegram token and the
chat id. They feed the build notification, and `master` builds write them to
`secrets/.env` for the monitoring alerts, see
[Telegram build notifications](#telegram-build-notifications).

The secret files must be readable by the deployment administrator only:

```sh
chmod 700 /home/master/HMD621_monitoring/docker/secrets
chmod 600 /home/master/HMD621_monitoring/docker/secrets/*
```

## Compose variables

| Variable | Default | Meaning |
| --- | --- | --- |
| `SECRETS_DIR` | `./secrets` | Directory of the secret files that Compose reads. The pipeline sets it to the directory on the server |
| `NAGIOS_IMAGE` | `hmd621/nagios-core:4.5.14` | Tag of the Nagios core image. The pipeline builds into `hmd621/nagios-core:ci` and deploys with the default |
| `THRUK_IMAGE` | `hmd621/thruk:3.30` | Tag of the Thruk image. The pipeline builds into `hmd621/thruk:ci` and deploys with the default |

The production project name is pinned in the Compose file
(`name: hmd621_monitoring`), so the container and the volume keep their names
regardless of the directory the Compose file is used from. The pipeline runs
under its own project name, `hmd621_monitoring_ci`, so the validation container
never touches the production volume. Only the stage `Deploy` uses the
production project.

## Jenkins job configuration

- Job type: Pipeline, script from SCM.
- SCM: Git, `https://github.com/macnaer/HMD621_monitoring`, branch `master`.
- Trigger: poll the repository on a schedule, for example `*/15 * * * *`.
  The repository is public, so no credentials are needed.
- The job must be restricted to the `remote-docker` node. The agent user needs
  membership in the `docker` group and a Docker Compose v2 installation.
- The workspace root has to exist and be writable by the agent user, otherwise
  the checkout fails with `Failed to exec spawn helper`:

```sh
sudo mkdir -p /home/master/nagios/workspace
sudo chown -R master:master /home/master/nagios
```

The secret files are read by their path from the manual clone, not from the
workspace. The workspace holds no secrets, so the directory that keeps the
production `docker/secrets/` must not be used as the workspace.

The image is compiled from source in the build stage. The build uses the CPU
and the memory of the monitoring host, so schedule it outside the busy hours.

## Telegram build notifications

The pipeline reports its own build results to Telegram. The `post` block sends
a message after every build, for successful, failed and aborted runs alike.
The message contains the job name, the build number, the branch, the short
commit hash, the build result and the deploy result. The answer of the
Telegram API is discarded, it does not reach the build log.

The bot token and the chat id come from the Jenkins credential store as two
Secret text credentials:

| Credential ID | Content |
| --- | --- |
| `TELEGRAM_TOKEN_MD621` | the Telegram bot token |
| `CHAT_ID_MD621` | the chat id that receives the messages |

The pipeline binds them to the variables `TELEGRAM_TOKEN_MD621` and
`TELEGRAM_CHAT_ID_MD621`.

The notification never influences the build result. A missing credential, a
wrong token or an unreachable Telegram API only adds a
`Telegram notification failed` warning to the build log.

The token is not passed as a command line argument. The request URL is written
to a temporary file with mode 0600 and handed to curl through `--config`; the
file is removed when the step ends, also when the request fails.

These notifications are about the build, not about the monitored devices. The
monitoring alerts are sent by the Nagios core itself, with the same bot and
chat: the stage `Write the Telegram configuration` writes both credentials to
`secrets/.env` with mode 0600, replaced atomically, with the command trace
switched off, so the values never reach the build log. A failure of the stage
only warns, see [notifications.md](notifications.md).

## Reproducing the pipeline on the server

The same checks can be run by hand, with the production secret files. The
`SECRETS_DIR` default of the Compose file points at `./secrets` in the clone, so
only the image tag and the project name have to be set:

```bash
cd ~/HMD621_monitoring/docker
NAGIOS_IMAGE=hmd621/nagios-core:ci THRUK_IMAGE=hmd621/thruk:ci \
  docker compose -p hmd621_monitoring_ci config -q
NAGIOS_IMAGE=hmd621/nagios-core:ci THRUK_IMAGE=hmd621/thruk:ci \
  docker compose -p hmd621_monitoring_ci build
NAGIOS_IMAGE=hmd621/nagios-core:ci THRUK_IMAGE=hmd621/thruk:ci \
  docker compose -p hmd621_monitoring_ci run --rm --no-deps nagios validate
```

The last command runs `nagios -v` in a throwaway container. The validation prints
the summary and ends with `Total Errors: 0` when the object configuration is
correct.
