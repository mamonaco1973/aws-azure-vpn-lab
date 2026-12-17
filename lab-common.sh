# ==============================================================================
# lab-common.sh — helpers sourced by apply.sh and validate.sh
#
# Both VMs are private with no internet path, so commands reach them through
# each cloud's own agent:
#
#   aws_run   SSM Run Command (AWS-RunShellScript) through the VPC endpoints
#   az_run    Azure Run Command (RunShellScript) through the VM agent
#
# Each prints the command's standard output only.
# ==============================================================================

tf_out() { terraform -chdir="$(dirname "${BASH_SOURCE[0]}")/01-vpn" output -raw "$1"; }

# aws_run INSTANCE_ID SCRIPT
aws_run() {
  local id=$1 script=$2 cmd status
  cmd=$(aws ssm send-command --instance-ids "${id}" \
    --document-name AWS-RunShellScript \
    --parameters "$(jq -n --arg s "${script}" '{commands: [$s]}')" \
    --query "Command.CommandId" --output text) || return 1

  for _ in $(seq 1 60); do
    status=$(aws ssm get-command-invocation --command-id "${cmd}" --instance-id "${id}" \
      --query "Status" --output text 2>/dev/null || echo Pending)
    case "${status}" in
      Success|Failed) break ;;
      Cancelled|TimedOut) return 1 ;;
    esac
    sleep 2
  done

  aws ssm get-command-invocation --command-id "${cmd}" --instance-id "${id}" \
    --query "StandardOutputContent" --output text
}

# az_run RESOURCE_GROUP VM SCRIPT
az_run() {
  local rg=$1 vm=$2 script=$3 msg err
  # stderr goes to a file: on a terminal az draws a "Running .." spinner there.
  err=$(mktemp)
  if ! msg=$(az vm run-command invoke -g "${rg}" -n "${vm}" \
      --command-id RunShellScript --scripts "${script}" \
      --query "value[0].message" -o tsv 2>"${err}"); then
    cat "${err}" >&2
    rm -f "${err}"
    return 1
  fi
  rm -f "${err}"
  sed -n '/^\[stdout\]/,/^\[stderr\]/p' <<<"${msg}" | sed '1d;$d'
}
