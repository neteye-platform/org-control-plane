#!/usr/bin/env bash
# Writes to operations.tf the moved and removed blocks of the operations on the
# repositories or the teams, for the instances in the state. Arguments:
# `--rename <old> <new>` and `--forget <name>`, as many as needed.
set -euo pipefail

: >operations.tf

if ! addresses=$(terraform state list 2>&1); then
  case "$addresses" in
    # A new category has no state yet.
    *"No state file was found!"*) addresses= ;;
    *)
      printf '%s\n' "$addresses" >&2
      exit 1
      ;;
  esac
fi

move() {
  printf 'moved {\n  from = %s\n  to   = %s\n}\n\n' "$1" "$2" >>operations.tf
}

remove() {
  printf 'removed {\n  from = %s\n\n  lifecycle {\n    destroy = false\n  }\n}\n\n' "$1" >>operations.tf
}

forget() {
  local to
  to="${1%%.*}.forget_$(printf '%s' "$1" | sha256sum | cut -c1-16)"
  move "$1" "$to"
  remove "$to"
}

# The instances of a repository or a team: its name is the key or the key prefix.
instances() {
  local address
  while IFS= read -r address; do
    case "$address" in
      data.*) ;;
      *"[\"$1\"]" | *"[\"$1/"*) printf '%s\n' "$address" ;;
    esac
  done <<<"$addresses"
}

# An apply that fails after the moves leaves the moved instances in the state.
while IFS= read -r address; do
  if [[ $address =~ ^[a-z0-9_]+\.forget_[0-9a-f]{16}$ ]]; then
    remove "$address"
  fi
done <<<"$addresses"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --forget)
      while IFS= read -r address; do
        forget "$address"
      done < <(instances "$2")
      shift 2
      ;;
    --rename)
      while IFS= read -r address; do
        case "$address" in
          # A new `repository` or `team_slug` replaces them, and the replacement
          # removes the labels from the issues or the role from the team. A new
          # instance takes them over instead.
          github_issue_labels.* | github_organization_role_team.* | github_repository_dependabot_security_updates.*)
            forget "$address"
            ;;
          *)
            move "$address" "${address/"[\"$2"/"[\"$3"}"
            ;;
        esac
      done < <(instances "$2")
      shift 3
      ;;
    *)
      printf 'Unknown argument: %s\n' "$1" >&2
      exit 1
      ;;
  esac
done
