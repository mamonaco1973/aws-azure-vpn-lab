#!/bin/bash
# ==============================================================================
# azure.sh — curl the AWS VM from the Azure VM, across the VPN
#
# The command runs on the Azure VM through Azure Run Command (the VM has no
# public IP). The answer comes from the AWS VM's private IP.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"
source ./lab-common.sh

aws_ip=$(tf_out aws_vm_ip)
az_ip=$(tf_out azure_vm_ip)

echo "NOTE: AWS EC2 instance is ${aws_ip}."
echo "NOTE: Azure VM instance is ${az_ip}."
echo "NOTE: On the Azure VM instance: curl http://${aws_ip}/"
echo ""

az_run "$(tf_out azure_resource_group)" "$(tf_out azure_vm_name)" \
  "curl -s -m 5 http://${aws_ip}/ || echo 'ERROR: no answer from ${aws_ip}'" |
  sed '/^$/d'
