#!/usr/bin/env bash
# Scan each image once; derive both the SARIF report and gate from that JSON.
set -euo pipefail
if (( $# < 2 )); then
  echo "Usage: scan-images.sh REPORT_DIRECTORY NAME=IMAGE[|DOCKERFILE] [...]" >&2
  exit 2
fi
REPORT_DIR=$1
shift
mkdir -p -- "$REPORT_DIR"
status=0
for specification in "$@"; do
  name=${specification%%=*}
  input=${specification#*=}
  image=${input%%|*}
  if [[ ! "$name" =~ ^[a-z0-9-]+$ || "$input" == "$specification" || -z "$image" ]]; then
    echo "Invalid image specification: $specification" >&2
    exit 2
  fi
  target=("$image")
  if [[ -n "${SCAN_PLATFORM:-}" ]]; then
    target=(--platform "$SCAN_PLATFORM" "$image")
  fi
  if [[ "$image" == archive:* ]]; then
    target=(--input "${image#archive:}")
  fi
  if ! trivy image --scanners vuln --ignorefile /dev/null --ignore-unfixed=false \
    --severity UNKNOWN,LOW,MEDIUM,HIGH,CRITICAL --exit-code 0 \
    --timeout 10m --format json --output "$REPORT_DIR/$name.json" "${target[@]}"; then
    status=1
    continue
  fi
  if ! trivy convert --ignorefile /dev/null --format sarif --severity UNKNOWN,LOW,MEDIUM,HIGH,CRITICAL \
    --output "$REPORT_DIR/$name.sarif" "$REPORT_DIR/$name.json"; then
    status=1
  else
    # Code scanning needs a distinct analysis category for every image and arch.
    jq --arg category "$name-${SCAN_CATEGORY:-default}/" \
      '.runs[].automationDetails.id = $category' "$REPORT_DIR/$name.sarif" > "$REPORT_DIR/$name.sarif.tmp"
    mv -- "$REPORT_DIR/$name.sarif.tmp" "$REPORT_DIR/$name.sarif"
  fi
  # Conversion has no --ignore-unfixed flag: filter only the gate input.
  base_layers='[]'
  if [[ "$input" == *'|'* ]]; then
    dockerfile=${input#*|}
    # Resolve a literal first FROM. The layer prefix check below verifies inheritance.
    base=$(awk 'toupper($1) == "FROM" { print $2; exit }' "$dockerfile") || base=
    platform=${SCAN_PLATFORM:-}
    platform_args=()
    if [[ -n "$platform" ]]; then
      platform_args=(--platform "$platform")
    fi
    if [[ -n "$base" && "$base" != scratch && "$base" != -* && "$base" != *'$'* ]] \
      && docker pull ${platform_args[@]+"${platform_args[@]}"} "$base" >&2 \
      && layers=$(docker image inspect ${platform_args[@]+"${platform_args[@]}"} --format '{{json .RootFS.Layers}}' "$base"); then
      base_layers=$layers
    else
      echo "Warning: cannot verify base layers for $name. Applying the full gate." >&2
    fi
  fi
  jq --argjson base "$base_layers" '
    def fixable: .Status == "fixed" or (.Status == null and (.FixedVersion // "") != "");
    def inherited_high($layers):
      .Severity == "HIGH" and (.Layer.DiffID as $layer | $layers | index($layer) != null);
    ($base // []) as $layers
    | (if .Metadata.DiffIDs[:($layers | length)] == $layers then $layers
       elif ($layers | length) > 0 then
         ("Warning: base layers do not match the scanned image. Applying the full gate.\n")
         | stderr | []
       else [] end) as $verified
    | .Results |= map(if .Vulnerabilities then
        .Vulnerabilities |= map(if inherited_high($verified) then
          ("Warning: inherited HIGH " + .VulnerabilityID + " in " + .PkgName + "\n")
          | stderr | empty
        else select(fixable) end)
      else . end)
  ' "$REPORT_DIR/$name.json" > "$REPORT_DIR/$name.gate.json"
  if ! trivy convert --ignorefile .trivyignore.yaml --scanners vuln --format table \
    --severity HIGH,CRITICAL --exit-code 1 "$REPORT_DIR/$name.gate.json"; then
    status=1
  fi
done
exit "$status"
