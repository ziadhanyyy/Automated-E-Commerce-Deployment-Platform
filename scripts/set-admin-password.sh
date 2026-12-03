#!/usr/bin/env bash
# Replace the seeded admin password (admin123 from database/init) with a random one.
# The password lives only in the Kubernetes Secret store-secrets (key admin-password);
# the database gets its bcrypt hash. Safe to run again: it reuses the stored password.
#
# Read it:  kubectl -n store get secret store-secrets -o jsonpath='{.data.admin-password}' | base64 -d; echo
# Rotate:   delete the key first, then run this script again:
#           kubectl -n store patch secret store-secrets --type json -p '[{"op":"remove","path":"/data/admin-password"}]'
set -euo pipefail
umask 077
NS=store

if [ -z "$(kubectl -n "$NS" get secret store-secrets -o jsonpath='{.data.admin-password}')" ]; then
  patch=$(mktemp)
  trap 'rm -f "$patch"' EXIT
  printf '{"stringData":{"admin-password":"%s"}}' "$(openssl rand -hex 16)" > "$patch"
  kubectl -n "$NS" patch secret store-secrets --type merge --patch-file "$patch" >/dev/null
  echo "Generated a new admin password in secret store-secrets."
fi

# Hash inside the backend pod (it has bcrypt); the password goes through stdin only.
hash=$(kubectl -n "$NS" get secret store-secrets -o jsonpath='{.data.admin-password}' | base64 -d \
  | kubectl -n "$NS" exec -i deploy/backend -c backend -- \
      python -c 'import sys, bcrypt; print(bcrypt.hashpw(sys.stdin.buffer.read(), bcrypt.gensalt()).decode())')
case "$hash" in '$2'*) ;; *) echo "Hashing failed." >&2; exit 1 ;; esac

printf "UPDATE users SET password='%s' WHERE email='admin' AND role='admin';\n" "$hash" \
  | kubectl -n "$NS" exec -i mysql-0 -c mysql -- sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysql -uroot event_planner'
echo "Admin password set from secret store-secrets (key admin-password)."
