#!/bin/sh
set -eu

unset DOCKER_CONTEXT DOCKER_TLS_VERIFY DOCKER_CERT_PATH DOCKER_TLS
export DOCKER_HOST='tcp://docker:2375'

exec docker "$@"
