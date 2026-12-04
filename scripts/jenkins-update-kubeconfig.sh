#!/usr/bin/env bash
# Replace the Jenkins credential "k3s-kubeconfig" with ~/.kube/config (written by Ansible),
# without clicking through the Jenkins UI. Needed after app is rebuilt: a new k3s cluster
# has new certificates, so the old kubeconfig stops working.
# How: a one-shot Groovy script in $JENKINS_HOME/init.groovy.d runs when Jenkins restarts,
# swaps the credential and deletes itself. Jenkins restarts (~1 min); waits for idle first.
set -euo pipefail
C=${JENKINS_CONTAINER:-jenkins}
KUBECONFIG_FILE=${1:-$HOME/.kube/config}
JH=/var/jenkins_home
[ -s "$KUBECONFIG_FILE" ] || { echo "No kubeconfig at $KUBECONFIG_FILE" >&2; exit 1; }

# Do not restart in the middle of a build.
for i in $(seq 1 60); do
  busy=$(docker exec "$C" sh -c "grep -l '<duration>0</duration>' $JH/jobs/*/builds/*/build.xml 2>/dev/null | wc -l")
  [ "$busy" = 0 ] && break
  [ "$i" = 1 ] && echo "Waiting for the running Jenkins build to finish..."
  sleep 10
done
[ "$busy" = 0 ] || { echo "A Jenkins build is still running after 10 min; not restarting. Run again later." >&2; exit 1; }

docker exec "$C" mkdir -p $JH/init.groovy.d
docker cp "$KUBECONFIG_FILE" "$C":$JH/k3s-kubeconfig.new
docker exec -u 0 "$C" sh -c "chown 1000:1000 $JH/k3s-kubeconfig.new && chmod 600 $JH/k3s-kubeconfig.new"
docker exec -i "$C" sh -c "cat > $JH/init.groovy.d/zz-update-k3s-kubeconfig.groovy" <<'GROOVY'
import com.cloudbees.plugins.credentials.CredentialsScope
import com.cloudbees.plugins.credentials.SecretBytes
import com.cloudbees.plugins.credentials.SystemCredentialsProvider
import org.jenkinsci.plugins.plaincredentials.impl.FileCredentialsImpl

def home = jenkins.model.Jenkins.get().rootDir
def src = new File(home, 'k3s-kubeconfig.new')
def me = new File(home, 'init.groovy.d/zz-update-k3s-kubeconfig.groovy')
try {
  if (src.exists()) {
    def store = SystemCredentialsProvider.getInstance().getStore()
    def fresh = new FileCredentialsImpl(CredentialsScope.GLOBAL, 'k3s-kubeconfig',
        'kubeconfig for the k3s cluster on app', 'k3s-kubeconfig', SecretBytes.fromBytes(src.bytes))
    def done = false
    store.getDomains().each { d ->
      store.getCredentials(d).findAll { it.id == 'k3s-kubeconfig' }.each { old ->
        store.updateCredentials(d, old, fresh); done = true
      }
    }
    if (!done) store.addCredentials(com.cloudbees.plugins.credentials.domains.Domain.global(), fresh)
    println "k3s-kubeconfig credential ${done ? 'updated' : 'created'}"
  }
} finally {
  src.delete(); me.delete()
}
GROOVY

echo "Restarting Jenkins to apply the new kubeconfig..."
docker restart "$C" >/dev/null
for i in $(seq 1 60); do
  docker exec "$C" test -e $JH/init.groovy.d/zz-update-k3s-kubeconfig.groovy 2>/dev/null || break
  sleep 5
done
if docker exec "$C" test -e $JH/init.groovy.d/zz-update-k3s-kubeconfig.groovy; then
  echo "Jenkins did not run the update script. Replace k3s-kubeconfig by hand in Manage Jenkins > Credentials." >&2
  exit 1
fi
docker logs --since 5m "$C" 2>&1 | grep -E "k3s-kubeconfig credential|zz-update" | tail -3
