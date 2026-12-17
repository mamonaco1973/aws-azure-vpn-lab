#!/bin/bash
# ==============================================================================
# aws.sh — interactive shell on the AWS VM
#
# SSM Session Manager, through the VPC endpoints: the VM has no public IP and
# no inbound rules for it. Needs the Session Manager plugin for the AWS CLI.
# The session opens as the ubuntu user. Type exit to leave.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"
source ./lab-common.sh

echo "NOTE: AWS EC2 instance is $(tf_out aws_vm_ip)."
echo "NOTE: Azure VM instance is $(tf_out azure_vm_ip)."

if ! command -v session-manager-plugin &> /dev/null; then
  echo "ERROR: session-manager-plugin is not installed."
  echo "       https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html"
  exit 1
fi

aws ssm start-session --target "$(tf_out aws_vm_id)" \
  --document-name AWS-StartInteractiveCommand \
  --parameters '{"command":["sudo -iu ubuntu"]}'
