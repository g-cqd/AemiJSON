#!/bin/bash
# Catches an accidental public-API removal or change in a pull request (additions are fine): the head against the commit the
# pull request is based on. Run by swift-ci as the `api-stability` command, on pull requests only.
set -euo pipefail

base="$(python3 -c 'import json, os; print(json.load(open(os.environ["GITHUB_EVENT_PATH"]))["pull_request"]["base"]["sha"])')"
# The checkout is shallow: the tool compares with a revision of this repository's history.
git fetch --no-tags --unshallow origin 2> /dev/null || git fetch --no-tags origin
git cat-file -e "$base^{commit}" 2> /dev/null || git fetch --no-tags origin "$base"
swift package diagnose-api-breaking-changes "$base"
