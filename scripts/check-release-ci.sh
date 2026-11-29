#!/usr/bin/env bash
set -euo pipefail

source_sha=${1:?Pass the full release commit SHA}
conclusion=$(gh run list --workflow ci.yml --branch master --event workflow_dispatch \
  --commit "$source_sha" --limit 1 --json conclusion --jq '.[0].conclusion // empty')

if [[ "$conclusion" != success ]]; then
  echo "Release requires successful CI dispatched on master for $source_sha (result: ${conclusion:-pending or missing})." >&2
  exit 1
fi
