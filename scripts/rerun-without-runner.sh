#!/bin/bash
# Runs the failed jobs of $RUN again if one of them got no runner. Called by rerun.yml.
set -euo pipefail

# a run of an older commit would cancel the one of the newest
newest=$(gh api "repos/$HEAD_REPO/commits/$(jq -rn --arg b "$HEAD_BRANCH" '$b|@uri')" --jq .sha || true)
if [ "$newest" != "$HEAD_SHA" ]; then
  echo "$HEAD_BRANCH has moved on"
  exit 0
fi

jobs=$(gh api "repos/$REPO/actions/runs/$RUN/jobs" --jq '.jobs[] | select(.conclusion == "cancelled" and .runner_id == 0) | .id')
for job in $jobs; do
  if gh api "repos/$REPO/check-runs/$job/annotations" --jq '.[].message' | grep -q 'not acquired by Runner'; then
    echo "job $job got no runner"
    ${DRY_RUN:+echo} gh api -X POST "repos/$REPO/actions/runs/$RUN/rerun-failed-jobs"
    exit 0
  fi
done

echo "every job had a runner"
