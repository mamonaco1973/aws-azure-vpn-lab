#!/bin/bash
# ==============================================================================
# azure.sh — interactive shell on the Azure VM
#
# The Azure serial console: the VM has no public IP and there is no Bastion,
# so this is the way in that costs nothing. It is a login prompt, so the
# script prints the user and password first. Press Enter if no prompt shows.
#
# To leave: log out with exit, then press Ctrl+] and then q.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"
source ./lab-common.sh

echo "NOTE: AWS EC2 instance is $(tf_out aws_vm_ip)."
echo "NOTE: Azure VM instance is $(tf_out azure_vm_ip)."

if ! az extension show --name serial-console &> /dev/null; then
  echo "NOTE: Installing the Azure CLI serial-console extension."
  az extension add --name serial-console --only-show-errors
fi

echo "NOTE: Log in as ubuntu with password: $(tf_out azure_vm_password)"
echo "NOTE: To leave: exit, then Ctrl+] and q."

az serial-console connect \
  --resource-group "$(tf_out azure_resource_group)" \
  --name "$(tf_out azure_vm_name)"
