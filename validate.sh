#!/bin/bash
# ==============================================================================
# validate.sh — prove the VPN from both clouds
#
#   Tunnels   AWS's VGW telemetry for each tunnel (UP / DOWN) and Azure's
#             status for each connection (Connected / NotConnected).
#   Traffic   from each VM to the other VM's private IP: a ping and an HTTP
#             request. The page answers with its cloud, its own IP and the
#             IP the request came from, which must be the calling VM's own
#             private IP: no NAT anywhere, just routing over the tunnel.
#
# Commands run on the VMs through SSM (AWS) and Run Command (Azure): neither
# VM has a public IP.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"
source ./lab-common.sh

aws_vm=$(tf_out aws_vm_id)
aws_ip=$(tf_out aws_vm_ip)
aws_vpn=$(tf_out aws_vpn_id)
rg=$(tf_out azure_resource_group)
az_vm=$(tf_out azure_vm_name)
az_ip=$(tf_out azure_vm_ip)

pass=0
fail=0

row() {
  local check=$1 result=$2 ok=$3
  if [[ "${ok}" == "yes" ]]; then
    pass=$((pass + 1)); printf "%-26s %-34s %s\n" "${check}" "${result}" "PASS"
  else
    fail=$((fail + 1)); printf "%-26s %-34s %s\n" "${check}" "${result}" "FAIL"
  fi
}

echo ""
echo "============================================================"
echo "AWS <-> Azure Site-to-Site VPN Lab - Validation Output"
echo "============================================================"
echo ""
printf "NOTE: %-8s %-14s %s\n" "AWS:" "10.0.0.0/16" "VM ${aws_ip}"
printf "NOTE: %-8s %-14s %s\n" "Azure:" "172.16.0.0/16" "VM ${az_ip}"
echo ""
printf "%-26s %-34s %s\n" "Check" "Result" ""
printf "%-26s %-34s %s\n" "-----" "------" ""

# ------------------------------------------------------------------------------
# Tunnel status, both sides
# ------------------------------------------------------------------------------

n=1
while read -r status; do
  row "AWS tunnel ${n}" "${status}" "$([[ ${status} == UP ]] && echo yes)"
  n=$((n + 1))
done < <(aws ec2 describe-vpn-connections --vpn-connection-ids "${aws_vpn}" \
  --query "VpnConnections[0].VgwTelemetry[].Status" --output text | tr '\t' '\n')

for c in $(terraform -chdir=01-vpn output -json azure_connections | jq -r '.[]'); do
  status=$(az network vpn-connection show -g "${rg}" -n "${c}" --query connectionStatus -o tsv)
  row "Azure connection ${c##*-tunnel}" "${status}" "$([[ ${status} == Connected ]] && echo yes)"
done

# ------------------------------------------------------------------------------
# Traffic, both directions
# ------------------------------------------------------------------------------
#
# probe TARGET prints two lines:
#   PING <received>/<sent> <avg ms>
#   HTTP <cloud> <its ip> from <caller ip>
# ------------------------------------------------------------------------------

probe() {
  cat <<EOF
p=\$(ping -c 3 -W 2 $1 2>&1)
rx=\$(echo "\$p" | sed -n 's/.* \([0-9]*\) received.*/\1/p')
avg=\$(echo "\$p" | sed -n 's|.*= [0-9.]*/\([0-9.]*\)/.*|\1|p')
echo "PING \${rx:-0}/3 \${avg:--}"
echo "HTTP \$(curl -s -m 5 http://$1/text || echo none)"
EOF
}

check_traffic() {
  local label=$1 out=$2 want_cloud=$3 want_ip=$4 from_ip=$5
  local ping http rx avg
  ping=$(grep '^PING ' <<<"${out}" || true)
  http=$(grep '^HTTP ' <<<"${out}" | sed 's/^HTTP //' || true)
  rx=$(awk '{print $2}' <<<"${ping}")
  avg=$(awk '{print $3}' <<<"${ping}")

  row "${label} ping" "${rx:-0/3} replies, ${avg:--} ms" \
    "$([[ ${rx:-0} != 0/3 && -n ${rx} ]] && echo yes)"
  row "${label} HTTP" "${http:-no answer}" \
    "$([[ ${http} == "${want_cloud} ${want_ip} from ${from_ip}" ]] && echo yes)"
}

aws_out=$(aws_run "${aws_vm}" "$(probe "${az_ip}")" || true)
check_traffic "AWS -> Azure" "${aws_out}" "Azure" "${az_ip}" "${aws_ip}"

az_out=$(az_run "${rg}" "${az_vm}" "$(probe "${aws_ip}")" || true)
check_traffic "Azure -> AWS" "${az_out}" "AWS" "${aws_ip}" "${az_ip}"

echo ""
if [[ ${fail} -eq 0 ]]; then
  echo "NOTE: All ${pass} checks passed."
else
  echo "ERROR: ${fail} of $((pass + fail)) checks failed."
  exit 1
fi
