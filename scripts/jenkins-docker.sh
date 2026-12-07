#!/bin/sh
# Runs docker with a known endpoint, ignoring any inherited context/TLS settings.
# Our Jenkins (tools server) has the host socket mounted at /var/run/docker.sock.
# A Jenkins that instead reaches Docker through a "docker" proxy container on its
# network can use tcp://docker:2375, or set JENKINS_DOCKER_HOST explicitly.
set -eu

unset DOCKER_CONTEXT DOCKER_TLS_VERIFY DOCKER_CERT_PATH DOCKER_TLS
if [ -n "${JENKINS_DOCKER_HOST:-}" ]; then
    DOCKER_HOST="$JENKINS_DOCKER_HOST"
elif [ -S /var/run/docker.sock ]; then
    DOCKER_HOST='unix:///var/run/docker.sock'
else
    DOCKER_HOST='tcp://docker:2375'
fi
export DOCKER_HOST

exec docker "$@"
