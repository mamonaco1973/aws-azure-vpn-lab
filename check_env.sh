#!/bin/bash
# ==============================================================================
# check_env.sh — confirm tools, AWS login and Azure login
#
# AWS: whatever the aws CLI is already using (SSO, profile or keys).
# Azure: a service principal in ARM_CLIENT_ID, ARM_CLIENT_SECRET,
#        ARM_SUBSCRIPTION_ID and ARM_TENANT_ID, which Terraform's azurerm
#        provider reads too.
# ==============================================================================

echo "NOTE: Validating that required commands are found in your PATH."
commands=("aws" "az" "terraform" "jq")

all_found=true
for cmd in "${commands[@]}"; do
  if ! command -v "$cmd" &> /dev/null; then
    echo "ERROR: $cmd is not found in the current PATH."
    all_found=false
  else
    echo "NOTE: $cmd is found in the current PATH."
  fi
done

if [ "$all_found" = true ]; then
  echo "NOTE: All required commands are available."
else
  echo "ERROR: One or more commands are missing."
  exit 1
fi

# ------------------------------------------------------------------------------
# AWS
# ------------------------------------------------------------------------------

echo "NOTE: Checking AWS cli connection."

if ! aws sts get-caller-identity --query "Account" --output text > /dev/null; then
  echo "ERROR: Failed to connect to AWS. Please check your credentials and environment variables."
  exit 1
fi
echo "NOTE: Successfully logged into AWS."

# ------------------------------------------------------------------------------
# Azure service principal login
# ------------------------------------------------------------------------------

echo "NOTE: Validating that required environment variables are set."
required_vars=("ARM_CLIENT_ID" "ARM_CLIENT_SECRET" "ARM_SUBSCRIPTION_ID" "ARM_TENANT_ID")

all_set=true
for var in "${required_vars[@]}"; do
  if [ -z "${!var}" ]; then
    echo "ERROR: $var is not set or is empty."
    all_set=false
  else
    echo "NOTE: $var is set."
  fi
done

if [ "$all_set" != true ]; then
  echo "ERROR: One or more environment variables are missing."
  exit 1
fi

echo "NOTE: Logging in to Azure using Service Principal..."
if ! az login --service-principal \
    --username "$ARM_CLIENT_ID" \
    --password "$ARM_CLIENT_SECRET" \
    --tenant "$ARM_TENANT_ID" > /dev/null 2>&1; then
  echo "ERROR: Azure login failed. Verify credentials and environment variables."
  exit 1
fi
az account set --subscription "$ARM_SUBSCRIPTION_ID"
echo "NOTE: Successfully logged into Azure."
