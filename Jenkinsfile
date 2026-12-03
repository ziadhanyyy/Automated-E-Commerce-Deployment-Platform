pipeline {
    agent any

    options {
        // One build at a time: no second workspace (DEPI_DevOps@2) and no two deploys racing.
        disableConcurrentBuilds()
        buildDiscarder(logRotator(numToKeepStr: '20'))
    }

    parameters {
        // Turn this default to true once the app server, the k3s cluster and the
        // Jenkins credentials 'dockerhub' and 'k3s-kubeconfig' exist (plan stages 4-6).
        booleanParam(name: 'DEPLOY', defaultValue: false,
                     description: 'Push the images to Docker Hub and roll them out to the k3s cluster')
    }

    environment {
        // Fixed names, whatever folder Jenkins builds in: store-backend:<build number>, ...
        COMPOSE_PROJECT_NAME = 'store'
        IMAGE_TAG = "${env.BUILD_NUMBER}"
        SERVICES = 'backend catalog frontend'
    }

    stages {
        stage('Build frontend') {
            steps {
                // The Dockerfile runs npm ci and the production Angular build,
                // so the frontend is built once, inside the image that ships.
                sh 'docker compose build frontend'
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

        stage('Build Docker images') {
            steps {
                sh 'docker compose build backend catalog'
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
                        echo "$DOCKERHUB_TOKEN" | docker login -u "$DOCKERHUB_USER" --password-stdin
                        for s in $SERVICES; do
                            for t in "$IMAGE_TAG" latest; do
                                docker tag "store-$s:$IMAGE_TAG" "$DOCKERHUB_USER/store-$s:$t"
                                docker push "$DOCKERHUB_USER/store-$s:$t"
                            done
                        done
                    '''
                }
            }
            post {
                always { sh 'docker logout || true' }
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
                        for s in $SERVICES; do
                            kubectl -n store set image "deployment/$s" "$s=$DOCKERHUB_USER/store-$s:$IMAGE_TAG"
                        done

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
                        if [ -z "$ip" ]; then
                            echo "The frontend ingress has no address yet." >&2
                            exit 1
                        fi
                        for i in $(seq 1 12); do
                            code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "http://$ip/" || true)
                            echo "http://$ip/ -> $code"
                            [ "$code" = 200 ] && exit 0
                            sleep 5
                        done
                        echo "The site did not return HTTP 200." >&2
                        exit 1
                    '''
                }
            }
        }
    }
}
