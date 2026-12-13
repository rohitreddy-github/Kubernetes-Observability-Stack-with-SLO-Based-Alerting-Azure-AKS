#!/usr/bin/env bash
# Check that teardown removed everything this project created in Azure. Changes nothing.
# Exit 0: clean. Exit 1: something is left. Any az error also ends the script, so a failed
# query can never look like a clean result.
set -euo pipefail

RG=rg-obs-slo
groups=$(az group list --query "[].name" -o tsv)
resources=$(az resource list --query "[].join('  ', [resourceGroup, type, name])" -o tsv)

left=0
while read -r group; do
  [ -n "$group" ] || continue
  # Azure does not keep the letter case of group names consistent.
  case ${group,,} in
    "$RG" | "mc_${RG}_"*) echo "LEFT OVER  $group"; left=1 ;;
    networkwatcherrg) echo "free       $group (created by Azure itself, not a problem)" ;;
    *) echo "not ours   $group (leave it alone)" ;;
  esac
done <<<"$groups"

echo
echo "All resources in the subscription:"
echo "${resources:-(none)}"
echo
if [ "$left" = 1 ]; then
  echo "RESULT: resources of this project still exist and may cost money."
  exit 1
fi
echo "RESULT: clean. $RG and its MC_ node group are gone."
