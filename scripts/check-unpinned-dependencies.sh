#!/bin/bash

# Check for unpinned dependencies in package.json, package-lock.json, the
# Dockerfile and Compose files
set -e

check_package_json() {
  local filename="$1"
  
  if [[ ! -f "$filename" ]]; then
    echo "ERROR: File not found: $filename"
    return 1
  fi
  
  local unpinned_deps
  unpinned_deps=$(jq -r '
    (.dependencies // {}, .devDependencies // {}) |
    to_entries[] |
    select(.value | test("^[^0-9]")) |
    "\(.key): \(.value)"
  ' "$filename")
  
  if [[ -n "$unpinned_deps" ]]; then
    echo "ERROR: Unpinned dependencies found in $filename:"
    echo "$unpinned_deps"
    return 1
  fi
  
  return 0
}

check_package_lock_json() {
  local filename="$1"
  
  if [[ ! -f "$filename" ]]; then
    echo "ERROR: File not found: $filename"
    return 1
  fi
  
  local unpinned_deps
  unpinned_deps=$(jq -r '
    .packages."".dependencies // {}, .packages."".devDependencies // {} |
    to_entries[] |
    select(.value | test("^[^0-9]")) |
    "\(.key): \(.value)"
  ' "$filename")
  
  if [[ -n "$unpinned_deps" ]]; then
    echo "ERROR: Unpinned dependencies found in $filename:"
    echo "$unpinned_deps"
    return 1
  fi
  
  return 0
}

check_dockerfile() {
  local filename="$1"

  [[ -f "$filename" ]] || return 0

  local stages errors=""
  # Stage names declared with `FROM ... AS <name>`; a FROM that refers to one
  # of these is building on an earlier stage, not pulling an image.
  stages=$(awk 'toupper($1) == "FROM" && toupper($(NF-1)) == "AS" { print tolower($NF) }' "$filename")

  while read -r image; do
    [[ -z "$image" ]] && continue
    if [[ "$image" == *'${'* || "$image" == *'$'* ]]; then
      errors+="  $image (image built from an ARG)"$'\n'
      continue
    fi
    [[ "$image" == "scratch" ]] && continue
    grep -qxF "$(echo "$image" | tr '[:upper:]' '[:lower:]')" <<< "$stages" && continue
    local ref="${image%@*}"
    local tag=""
    [[ "${ref##*/}" == *:* ]] && tag="${ref##*:}"
    if [[ -z "$tag" || "$tag" == "latest" ]]; then
      errors+="  $image (no exact tag)"$'\n'
    fi
  done < <(awk 'toupper($1) == "FROM" { for (i = 2; i <= NF; i++) if ($i !~ /^--/) { print $i; break } }' "$filename")

  if [[ -n "$errors" ]]; then
    echo "ERROR: Unpinned base images found in $filename:"
    printf "%s" "$errors"
    return 1
  fi

  return 0
}

check_compose_file() {
  local filename="$1"

  [[ -f "$filename" ]] || return 0

  local unpinned
  unpinned=$(grep -nE '^[[:space:]]*image:' "$filename" | grep -v '@sha256:' || true)

  if [[ -n "$unpinned" ]]; then
    echo "ERROR: Compose images without a sha256 digest found in $filename:"
    echo "$unpinned"
    return 1
  fi

  return 0
}

# Check all files
status=0
check_package_json "package.json" || status=1
check_package_lock_json "package-lock.json" || status=1
check_dockerfile "Dockerfile" || status=1
for compose_file in compose*.yaml compose*.yml docker-compose*.yaml docker-compose*.yml; do
  [[ -e "$compose_file" ]] && { check_compose_file "$compose_file" || status=1; }
done

if [[ $status -ne 0 ]]; then
  exit 1
fi

echo "All dependencies are properly pinned."
exit 0
