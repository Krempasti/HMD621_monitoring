// CI/CD pipeline for the HMD621 monitoring system.
//
// Runs on the remote-docker agent, which is the monitoring host itself, so the
// image is rebuilt in place. The pipeline never deploys: it builds the image
// and validates the Nagios configuration in a throwaway container. The
// deployment stays a manual step of docs/runbooks/server-setup.md.
//
// Policy:
//   * every branch is built and validated;
//   * the production container is never touched;
//   * the secret files stay on the server, outside the Jenkins workspace, and
//     the pipeline only checks that they exist. It never reads the values;
//   * the only secrets in the Jenkins credential store are the Telegram token
//     and the chat id. They feed the build notification, and master builds
//     write them to secrets/.env for the monitoring alerts of the core.

pipeline {
  agent { label 'remote-docker' }

  options {
    timestamps()
    disableConcurrentBuilds()
    buildDiscarder(logRotator(numToKeepStr: '20'))
    skipDefaultCheckout()
    timeout(time: 30, unit: 'MINUTES')
  }

  environment {
    // The CI uses its own Compose project, so the validation container never
    // touches the volume and the name of the production project.
    COMPOSE_PROJECT = 'hmd621_monitoring_ci'
    COMPOSE_DIR     = 'docker'
    // The pipeline builds into separate tags, the production tags
    // hmd621/nagios-core:4.5.14 and hmd621/thruk:3.30 stay untouched.
    NAGIOS_IMAGE    = 'hmd621/nagios-core:ci'
    THRUK_IMAGE     = 'hmd621/thruk:ci'
    // The secret files stay on the monitoring host, outside the Jenkins
    // workspace. The pipeline only checks that they exist, it never reads the
    // values. A manual deployment uses the default, ./secrets in the clone.
    SECRETS_DIR     = '/home/master/HMD621_monitoring/docker/secrets'
  }

  stages {
    stage('Checkout') {
      steps {
        script {
          // skipDefaultCheckout() means Jenkins does not export the Git
          // variables to env, so keep the branch from the checkout result for
          // the Telegram notification.
          def scmVars = checkout scm
          env.GIT_BRANCH = scmVars?.GIT_BRANCH ?: ''
        }
      }
    }

    stage('Verify agent') {
      steps {
        sh 'docker version'
        sh 'docker compose version'
        // The secret files live on the server, outside the Jenkins workspace.
        // The pipeline checks that they exist, it never reads the values.
        sh "test -d '${SECRETS_DIR}'"
        sh "test -f '${SECRETS_DIR}/nagios_admin_password'"
        sh "test -f '${SECRETS_DIR}/snmp_community'"
        // The monitoring alerts read secrets/.env, which the next stage writes
        // from the Jenkins credentials. A missing file only disables the
        // alerts, so it never blocks the build.
        sh "test -f '${SECRETS_DIR}/.env' || echo 'WARNING: ${SECRETS_DIR}/.env is missing, the monitoring Telegram alerts are disabled'"
        // curl runs on the agent host for the Telegram notification below. The
        // notification is optional, so a missing curl must not block the build.
        sh 'command -v curl || echo "curl is missing on the agent, the Telegram notification will fail"'
        // render_devices.py runs on the agent host and needs PyYAML.
        sh '''python3 -c 'import yaml' || { echo "python3 with PyYAML (package python3-yaml) is missing on the agent" >&2; exit 1; }'''
      }
    }

    // The monitoring alerts take the bot token and the chat id from the
    // Jenkins credentials, the same ones as the build notification. The stage
    // writes them to secrets/.env on the monitoring host, see
    // docs/notifications.md. Only master builds write the file. A failure only
    // warns: a missing file disables the alerts, it never blocks the build.
    stage('Write the Telegram configuration') {
      when { expression { (env.BRANCH_NAME ?: env.GIT_BRANCH ?: '') ==~ /(origin\/)?master/ } }
      steps {
        script {
          try {
            withCredentials([
              string(credentialsId: 'TELEGRAM_TOKEN_MD621', variable: 'TELEGRAM_TOKEN_MD621'),
              string(credentialsId: 'CHAT_ID_MD621', variable: 'TELEGRAM_CHAT_ID_MD621')
            ]) {
              // The values never reach the command trace: set +x before they
              // are used, printf is a shell builtin, the file is written with
              // mode 0600 and replaced atomically.
              sh(label: 'Write secrets/.env from the Jenkins credentials', script: '''
                set +x
                set -eu
                umask 077
                env_file="$SECRETS_DIR/.env"
                tmp_file="$(mktemp "$env_file.XXXXXX")"
                printf 'TELEGRAM_TOKEN_MD621=%s\\nTELEGRAM_CHAT_ID_MD621=%s\\n' \
                  "$TELEGRAM_TOKEN_MD621" "$TELEGRAM_CHAT_ID_MD621" > "$tmp_file"
                chmod 600 "$tmp_file"
                mv "$tmp_file" "$env_file"
                echo "Wrote $env_file"
              ''')
            }
          } catch (err) {
            echo "WARNING: could not write ${SECRETS_DIR}/.env, the monitoring Telegram alerts stay disabled: ${err}"
          }
        }
      }
    }

    stage('Validate configuration') {
      steps {
        sh '''
          set -eu
          cd "$COMPOSE_DIR"
          docker compose -p "$COMPOSE_PROJECT" config -q
        '''
      }
    }

    // The generated host configuration must match the inventory. A hand edit
    // of network-devices.cfg or a forgotten render fails the build here,
    // before the images are built.
    stage('Check the generated configuration') {
      steps {
        sh 'python3 scripts/render_devices.py --check'
      }
    }

    stage('Build image') {
      steps {
        sh '''
          set -eu
          cd "$COMPOSE_DIR"
          docker image rm -f "$NAGIOS_IMAGE" "$THRUK_IMAGE" || true
          docker compose -p "$COMPOSE_PROJECT" build
        '''
      }
    }

    // The validation runs in a throwaway container. The mode validate of the
    // entrypoint writes the resource file and runs nagios -v, Apache and the
    // core are not started, so the production container keeps its ports.
    stage('Validate the Nagios configuration') {
      steps {
        sh '''
          set -eu
          cd "$COMPOSE_DIR"
          docker compose -p "$COMPOSE_PROJECT" run --rm --no-deps nagios validate
        '''
      }
    }
  }

  post {
    always {
      script {
        // Telegram notification about the build result.
        //
        // The bot token and the chat id come from the Jenkins credential store
        // as Secret text credentials with the ids TELEGRAM_TOKEN_MD621 and
        // CHAT_ID_MD621. The notification never influences the build result.
        try {
          def result = currentBuild.result ?: 'SUCCESS'
          def icon = result == 'SUCCESS' ? '✅' : (result == 'ABORTED' ? '⚠️' : '❌')
          // Branch: multibranch name, then the checkout result, then Git itself
          def branch = env.BRANCH_NAME ?: env.GIT_BRANCH ?: ''
          if (!branch) {
            try {
              branch = sh(script: "git name-rev --name-only --refs='refs/remotes/*' HEAD 2>/dev/null || true", returnStdout: true).trim()
            } catch (branchError) {
              echo "Could not read the branch name: ${branchError}"
            }
          }
          // Strip refs/heads/, refs/remotes/<remote>/, origin/ and ~N / ^N suffixes
          branch = (branch ?: '').replaceFirst(/^(refs\/)?(heads\/|remotes\/[^\/]+\/|origin\/)/, '').replaceAll(/[~^].*$/, '')
          if (!branch || branch == 'undefined') {
            branch = 'unknown'
          }
          def commit = 'unknown'
          try {
            commit = sh(script: 'git rev-parse --short HEAD', returnStdout: true).trim() ?: 'unknown'
          } catch (gitError) {
            echo "Could not read the commit hash: ${gitError}"
          }
          withCredentials([
            string(credentialsId: 'TELEGRAM_TOKEN_MD621', variable: 'TELEGRAM_TOKEN_MD621'),
            string(credentialsId: 'CHAT_ID_MD621', variable: 'TELEGRAM_CHAT_ID_MD621')
          ]) {
            withEnv([
              "TELEGRAM_ICON=${icon}",
              "TELEGRAM_JOB=${env.JOB_NAME}",
              "TELEGRAM_BUILD=${env.BUILD_NUMBER}",
              "TELEGRAM_BRANCH=${branch}",
              "TELEGRAM_COMMIT=${commit}",
              "TELEGRAM_RESULT=${result}"
            ]) {
              // The token must not appear in the process arguments, so the
              // request URL is passed to curl through a private config file.
              sh(label: 'Notify Telegram', script: """
                set -eu
                message_file="\$(mktemp)"
                config_file="\$(mktemp)"
                trap 'rm -f "\$message_file" "\$config_file"' EXIT
                chmod 600 "\$config_file"
                printf '%s %s #%s\\nBranch: %s\\nCommit: %s\\nResult: %s\\n' \\
                  "\$TELEGRAM_ICON" "\$TELEGRAM_JOB" "\$TELEGRAM_BUILD" \\
                  "\$TELEGRAM_BRANCH" "\$TELEGRAM_COMMIT" "\$TELEGRAM_RESULT" > "\$message_file"
                printf 'url = "https://api.telegram.org/bot%s/sendMessage"\\ndata-urlencode = "chat_id=%s"\\n' \\
                  "\$TELEGRAM_TOKEN_MD621" "\$TELEGRAM_CHAT_ID_MD621" > "\$config_file"
                curl -sS -f --max-time 20 --config "\$config_file" \\
                  --data-urlencode "text@\$message_file"
              """)
            }
          }
        } catch (err) {
          echo "Telegram notification failed: ${err}"
        }
      }
    }
  }
}
