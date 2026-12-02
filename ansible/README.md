# Ansible: configure the app server from tools

1. Put the Terraform outputs in `inventory.ini` (APP_PRIVATE_IP, APP_PUBLIC_IP).
2. Check: `ansible-playbook site.yml --syntax-check` and `ansible app -m ping`
3. Dry run: `ansible-playbook site.yml --check --diff`
4. Real run: `ansible-playbook site.yml`
5. Verify: `kubectl get nodes` shows the node Ready.

Safe to run twice. After app is rebuilt with Terraform, its SSH host key
changes: run `ssh-keygen -R <app private IP>` before running Ansible again.
