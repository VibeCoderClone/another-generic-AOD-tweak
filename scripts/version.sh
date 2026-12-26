#!/bin/bash
# Prints the package version: the one in control, bumped once for every commit
# made since that line last changed.
#   "type!: ..." or a "BREAKING CHANGE:" line   major
#   "feat: ..."                                 minor
#   anything else                               patch
# Needs the full git history. Runs on the bash 3.2 that macOS ships.
set -euo pipefail
cd "$(dirname "$0")/.."

base=$(git log -1 --format=%H -G'^Version:' -- control)
IFS=. read -r major minor patch <<< "$(awk '/^Version:/{print $2}' control)"

breaking='^[A-Za-z]+(\([^)]*\))?!:'
feature='^[Ff]eat(\([^)]*\))?:'

for commit in $(git rev-list --reverse --first-parent "$base..HEAD"); do
	subject=$(git log -1 --format=%s "$commit")
	body=$(git log -1 --format=%b "$commit")
	if [[ $subject =~ $breaking ]] || grep -qE '^BREAKING[ -]CHANGE:' <<< "$body"; then
		major=$((major + 1)) minor=0 patch=0
	elif [[ $subject =~ $feature ]]; then
		minor=$((minor + 1)) patch=0
	else
		patch=$((patch + 1))
	fi
done

echo "$major.$minor.$patch"
