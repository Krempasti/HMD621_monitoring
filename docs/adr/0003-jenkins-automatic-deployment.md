# ADR 0003: Automatic Deployment from Jenkins

- Status: Accepted
- Date: 2026-12-13

## Context

The Jenkins pipeline builds the images into the `:ci` tags, validates the
object configuration and writes the Telegram values to `docker/secrets/.env`.
It never deploys. Every update of the running stack is a manual `git pull` and
`docker compose up -d --build` on the monitoring host.

The manual step is easy to get wrong. After PR #27 the core was only
restarted, so the Compose and entrypoint changes of PR #25, pulled in the same
`git pull`, did not reach the running container until the deployment of
PR #30. The pipeline had already built and validated the exact revision, but
it could not put it live.

Constraints:

- One monitoring host, `10.7.99.103`. The Jenkins agent `remote-docker` runs
  on it as the user `master`.
- The running stack, Compose project `hmd621_monitoring`, runs from the clone
  `/home/master/HMD621_monitoring`. Its secrets in `docker/secrets/` and its
  certificates in `docker/certs/` live only there.
- Secret values must never reach the workspace, the command line or the build
  log.
- The manual deployment from the runbook must keep working for setup and
  recovery.

## Options

| Option | Benefits | Risks | Notes |
|---|---|---|---|
| A. Manual deployment only (current) | Full control | Forgotten `--build` or `up`, as with PR #25 | No work |
| B. Jenkins deploys `master` after a manual approval | One click, verification, rollback | The approval waits, the build holds the executor | Rejected by the owner: no approval step |
| C. Jenkins deploys every `master` build automatically | No manual step, the validated revision goes live at once | A broken merge reaches production, mitigated by verification and rollback | Chosen |
| D. Jenkins deploys from its own workspace | No access to the clone | Two sources of truth for configuration, certificates and the runbook | Rejected |

## Decision

Option C.

1. **Scope.** Only builds of the branch `master` deploy. The branch comes from
   the checkout result (`origin/master`). No ancestor check is used, because
   it lets an old, already merged branch deploy an old revision. Other
   branches are built and validated only.
2. **Order.** Deployment runs after all existing stages have passed: the
   Compose check, the inventory check, the image build, `nagios -v` in a
   throwaway container, and the Telegram configuration. A failure in any
   earlier stage deploys nothing.
3. **Single source of truth.** The stack keeps running from the clone
   `/home/master/HMD621_monitoring`. The pipeline checks that the clone is on
   the branch `master` with no tracked changes. It runs `git fetch` and then
   `git merge --ff-only <built commit>`, and checks that `HEAD` equals the
   built commit. If the clone has diverged, the deployment stops before
   anything changes.
4. **No second build.** The pipeline tags the running images as `:rollback`
   and the validated `:ci` images as `hmd621/nagios-core:4.5.14` and
   `hmd621/thruk:3.30`. Then it runs `docker compose up -d --no-build` in the
   clone with the default image tags. The Nagios container is always
   recreated, so a configuration-only change goes live. Thruk is recreated
   only when its image changed.
5. **Verification.** After the deployment the pipeline checks that:
   - the Livestatus socket appears within 3 minutes;
   - `nagios -v` in the running container reports `Total Errors: 0`;
   - Livestatus lists `rtr1.academy` (`unixcat`);
   - `https://<CERT_IP>:4433/thruk/` answers `401`.
6. **Rollback.** If a verification step fails, the pipeline tags the
   `:rollback` images back and resets the clone to the commit it had before
   the deployment (`git reset --hard <previous commit>`, no other commit is
   lost because the clone was clean). It recreates the containers and fails
   the build. The next merged fix fast-forwards the clone again.
7. **Notification.** The Telegram build message reports `Deploy: deployed`,
   `not deployed` or `rolled back`. Only the result is sent, without the
   Telegram API response.
8. **Secrets.** Unchanged. The pipeline only checks that the secret files
   exist, writes `.env` from the Jenkins credentials, and never prints a
   value.

## Consequences

- A merge into `master` goes live within one polling interval and one build,
  without a manual step.
- A broken revision is live for the few minutes until the verification fails
  and the rollback finishes. Checks that pass verification but misbehave
  later need a fix PR or a manual rollback from the runbook.
- The rule "the pipeline never deploys" changes to "the pipeline deploys
  every `master` build after validation". `AGENTS.md`, `README.md`,
  `docs/ci-cd.md`, `docs/runbooks/server-setup.md` and the skill `ci-cd` are
  updated in the implementation PR.
- Hand edits in the clone block the deployment until they are committed
  through a PR or reverted. The runbook keeps the manual path for setup,
  recovery and the case where Jenkins is down.
- The production tags are now written by the pipeline. A manual
  `docker compose up -d --build` still works and produces the same images.

## Open items

- None.
