#!/bin/bash
# ==============================================================================
# apply.sh — build the AWS <-> Azure site-to-site VPN lab
#
# 01-vpn: AWS VPC + VM + site-to-site VPN, Azure VNet + VM + VPN gateway,
#         and the two Azure connections, one per AWS tunnel.
#
# Then waits for both VMs to come up and both tunnels to connect, and runs
# validate.sh. The Azure VPN gateway is most of the time: 25-45 minutes.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"
./check_env.sh
source ./lab-common.sh

# ==============================================================================
# BUILD
# ==============================================================================

echo "NOTE: Building both networks, both VMs and the VPN."

cd 01-vpn
terraform init
terraform apply -auto-approve
cd ..

aws_vm=$(tf_out aws_vm_id)
aws_vpn=$(tf_out aws_vpn_id)
rg=$(tf_out azure_resource_group)
az_vm=$(tf_out azure_vm_name)
conns=$(terraform -chdir=01-vpn output -json azure_connections | jq -r '.[]')

# ==============================================================================
# WAIT FOR THE VMS
# ==============================================================================
#
# Each VM's startup script writes /opt/vpn-lab/ready once the page is up.
# The AWS VM first has to register with SSM through the VPC endpoints.
# ==============================================================================

echo "NOTE: Waiting for the AWS VM to register with SSM."

for i in $(seq 1 40); do
  online=$(aws ssm describe-instance-information \
    --filters "Key=InstanceIds,Values=${aws_vm}" \
    --query "InstanceInformationList[0].PingStatus" --output text 2>/dev/null || true)
  if [[ "${online}" == "Online" ]]; then
    break
  fi
  if [[ $i -eq 40 ]]; then
    echo "ERROR: AWS VM did not register with SSM after 10 minutes."
    exit 1
  fi
  sleep 15
done

ready='test -f /opt/vpn-lab/ready && echo READY || echo WAITING'

for i in $(seq 1 30); do
  if [[ "$(aws_run "${aws_vm}" "${ready}" || true)" == READY* ]]; then
    echo "NOTE: AWS VM is serving its page."
    break
  fi
  if [[ $i -eq 30 ]]; then
    echo "ERROR: AWS VM page not ready after about 5 minutes."
    exit 1
  fi
  sleep 10
done

echo "NOTE: Waiting for the Azure VM to serve its page."

for i in $(seq 1 30); do
  if [[ "$(az_run "${rg}" "${az_vm}" "${ready}" 2>/dev/null || true)" == READY* ]]; then
    echo "NOTE: Azure VM is serving its page."
    break
  fi
  if [[ $i -eq 30 ]]; then
    echo "ERROR: Azure VM page not ready after about 15 minutes."
    exit 1
  fi
  sleep 10
done

# ==============================================================================
# WAIT FOR THE TUNNELS
# ==============================================================================
#
# AWS reports each tunnel UP or DOWN in its VGW telemetry; Azure reports each
# connection Connected or NotConnected. Telemetry on both sides lags the
# tunnel itself by a minute or two.
# ==============================================================================

echo "NOTE: Waiting for both tunnels to come up on both sides."

for i in $(seq 1 60); do
  aws_up=$(aws ec2 describe-vpn-connections --vpn-connection-ids "${aws_vpn}" \
    --query "length(VpnConnections[0].VgwTelemetry[?Status=='UP'])" --output text)
  az_up=0
  for c in ${conns}; do
    s=$(az network vpn-connection show -g "${rg}" -n "${c}" --query connectionStatus -o tsv 2>/dev/null || true)
    [[ "${s}" == "Connected" ]] && az_up=$((az_up + 1))
  done

  echo "NOTE: AWS tunnels up: ${aws_up}/2, Azure connections up: ${az_up}/2."
  if [[ "${aws_up}" == "2" && "${az_up}" == "2" ]]; then
    break
  fi
  if [[ $i -eq 60 ]]; then
    echo "ERROR: Tunnels not up after 15 minutes."
    exit 1
  fi
  sleep 15
done

# ==============================================================================
# VALIDATE
# ==============================================================================

./validate.sh
