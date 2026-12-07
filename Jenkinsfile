pipeline {
    agent any

    options {
        // One build at a time: no second workspace (DEPI_DevOps@2) and no two deploys racing.
        disableConcurrentBuilds()
        buildDiscarder(logRotator(numToKeepStr: '20'))
    }

    parameters {
        // Untick in "Build with Parameters" to build and test without deploying.
        booleanParam(name: 'DEPLOY', defaultValue: true,
                     description: 'Push the images to Docker Hub and roll them out to the k3s cluster')
    }

    environment {
        // Fixed names, whatever folder Jenkins builds in: store-backend:<build number>, ...
        COMPOSE_PROJECT_NAME = 'store'
        IMAGE_TAG = "${env.BUILD_NUMBER}"
        SERVICES = 'backend catalog frontend'
    }

    stages {
        stage('Check Docker engine') {
            steps {
                sh '''
                    set -e
                    echo "Docker endpoint: unix:///var/run/docker.sock"
                    sh scripts/jenkins-docker.sh info --format 'Docker Engine {{.ServerVersion}} is reachable'
                '''
            }
        }

        stage('Build frontend') {
            steps {
                // The Dockerfile runs npm ci and the production Angular build,
                // so the frontend is built once, inside the image that ships.
                sh 'sh scripts/jenkins-docker.sh compose build frontend'
            }
        }

        stage('Test backend') {
            steps {
                sh '''
                    set -e
                    cd Backend-main/Backend
                    python3 -m venv .venv
                    .venv/bin/python -m pip install --disable-pip-version-check -r requirements-dev.txt
                    export UPLOAD_DIR="${WORKSPACE}@tmp/backend-uploads"
                    .venv/bin/python -m pytest
                '''
            }
        }

        stage('Test catalog service') {
            steps {
                sh '''
                    set -e
                    cd services/catalog-service
                    python3 -m venv .venv
                    .venv/bin/python -m pip install --disable-pip-version-check -r requirements-dev.txt
                    .venv/bin/python -m pytest
                '''
            }
        }

        stage('Test database schema') {
            steps {
                // Run database/init on a throwaway MySQL exactly as the cluster does on first
                // start; fail if any script errors or any table it declares is missing.
                sh '''
                    set -e
                    c="dbinit-$BUILD_TAG"
                    sh scripts/jenkins-docker.sh rm -f "$c" >/dev/null 2>&1 || true
                    sh scripts/jenkins-docker.sh create --name "$c" -e MYSQL_ROOT_PASSWORD=ci-only-throwaway \
                        -e MYSQL_DATABASE=event_planner mysql:8.4 >/dev/null
                    sh scripts/jenkins-docker.sh cp database/init/. "$c":/docker-entrypoint-initdb.d/
                    sh scripts/jenkins-docker.sh start "$c" >/dev/null

                    for i in $(seq 1 90); do
                        sh scripts/jenkins-docker.sh logs "$c" 2>&1 | grep -q "MySQL init process done" && break
                        if [ "$(sh scripts/jenkins-docker.sh inspect -f '{{.State.Running}}' "$c")" != true ]; then
                            sh scripts/jenkins-docker.sh logs "$c" 2>&1 | grep -E "running /docker|ERROR" >&2
                            echo "database/init failed." >&2
                            exit 1
                        fi
                        sleep 2
                    done
                    until sh scripts/jenkins-docker.sh exec "$c" mysqladmin ping -uroot -pci-only-throwaway --silent 2>/dev/null; do sleep 1; done

                    grep -ohiE "CREATE TABLE IF NOT EXISTS [a-z_]+" database/init/*.sql | awk '{print $6}' | sort -u > expected.txt
                    sh scripts/jenkins-docker.sh exec "$c" mysql -uroot -pci-only-throwaway -N -e "SHOW TABLES" event_planner 2>/dev/null | sort > actual.txt
                    missing=$(comm -23 expected.txt actual.txt)
                    if [ -n "$missing" ]; then
                        echo "Tables missing after database/init: $missing" >&2
                        exit 1
                    fi
                    echo "database/init OK: $(wc -l < actual.txt) tables"
                '''
            }
            post {
                always { sh 'sh scripts/jenkins-docker.sh rm -f "dbinit-$BUILD_TAG" >/dev/null 2>&1 || true; rm -f expected.txt actual.txt' }
            }
        }

        stage('Build Docker images') {
            steps {
                sh 'sh scripts/jenkins-docker.sh compose build backend catalog'
            }
        }

        stage('Push images') {
            when { expression { params.DEPLOY } }
            steps {
                withCredentials([usernamePassword(credentialsId: 'dockerhub',
                                                  usernameVariable: 'DOCKERHUB_USER',
                                                  passwordVariable: 'DOCKERHUB_TOKEN')]) {
                    sh '''
                        set -e
                        echo "$DOCKERHUB_TOKEN" | sh scripts/jenkins-docker.sh login -u "$DOCKERHUB_USER" --password-stdin
                        for s in $SERVICES; do
                            for t in "$IMAGE_TAG" latest; do
                                sh scripts/jenkins-docker.sh tag "store-$s:$IMAGE_TAG" "$DOCKERHUB_USER/store-$s:$t"
                                sh scripts/jenkins-docker.sh push "$DOCKERHUB_USER/store-$s:$t"
                            done
                        done
                    '''
                }
            }
            post {
                always { sh 'sh scripts/jenkins-docker.sh logout || true' }
            }
        }

        stage('Deploy to k3s') {
            when { expression { params.DEPLOY } }
            steps {
                withCredentials([file(credentialsId: 'k3s-kubeconfig', variable: 'KUBECONFIG'),
                                 usernamePassword(credentialsId: 'dockerhub',
                                                  usernameVariable: 'DOCKERHUB_USER',
                                                  passwordVariable: 'DOCKERHUB_TOKEN')]) {
                    sh '''
                        set -e
                        # Apply every manifest with this build's images: manifest changes and new
                        # images go out together in one rolling update. (Edits only the workspace copy.)
                        sed -i -e "s#newName: [^/]*/store-#newName: $DOCKERHUB_USER/store-#" \
                               -e "s#newTag: .*#newTag: '$IMAGE_TAG'#" k8s/kustomization.yaml
                        kubectl apply -k k8s/

                        ok=1
                        for s in $SERVICES; do
                            kubectl -n store rollout status "deployment/$s" --timeout=5m || ok=0
                        done

                        if [ "$ok" -ne 1 ]; then
                            echo "Rollout failed: rolling every service back to its previous version." >&2
                            for s in $SERVICES; do
                                kubectl -n store rollout undo "deployment/$s" || true
                            done
                            for s in $SERVICES; do
                                kubectl -n store rollout status "deployment/$s" --timeout=5m || true
                            done
                            exit 1
                        fi
                    '''
                }
            }
        }

        stage('Smoke test') {
            when { expression { params.DEPLOY } }
            steps {
                withCredentials([file(credentialsId: 'k3s-kubeconfig', variable: 'KUBECONFIG')]) {
                    sh '''
                        set -e
                        ip=$(kubectl -n store get ingress frontend -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
                        host=$(kubectl -n store get ingress frontend -o jsonpath='{.spec.tls[0].hosts[0]}')
                        if [ -z "$ip" ] || [ -z "$host" ]; then
                            echo "The frontend ingress has no address or TLS host yet." >&2
                            exit 1
                        fi
                        # Over HTTPS to the cluster, with full certificate checking (no -k):
                        # the site, the backend (and its database) and the catalog must all answer 200.
                        for path in / /api/health/ready /catalog-api/health/ready; do
                            for i in $(seq 1 12); do
                                code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 \
                                       --resolve "$host:443:$ip" "https://$host$path" || true)
                                [ "$code" = 200 ] && break
                                sleep 5
                            done
                            echo "https://$host$path -> $code"
                            if [ "$code" != 200 ]; then
                                echo "Smoke test failed for $path" >&2
                                exit 1
                            fi
                        done
                        # Plain HTTP must redirect to HTTPS.
                        code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 --resolve "$host:80:$ip" "http://$host/" || true)
                        echo "http://$host/ -> $code"
                        case "$code" in 301|308) ;; *) false ;; esac || { echo "HTTP does not redirect to HTTPS" >&2; exit 1; }
                    '''
                }
            }
        }
    }
}
