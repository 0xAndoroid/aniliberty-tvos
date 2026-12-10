#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "::error::usage: $0 <nightly|release-gate>" >&2
  exit 2
}

if [[ $# -ne 1 ]]; then
  usage
fi

mode=$1
case "$mode" in
  nightly | release-gate) ;;
  *) usage ;;
esac

if [[ -z ${RUNNER_TEMP:-} ]]; then
  echo "::error::RUNNER_TEMP must be set so DerivedData and SwiftPM stay in per-job storage." >&2
  exit 2
fi

# Select Xcode via DEVELOPER_DIR rather than sudo xcode-select so Studio's shared host state is untouched.
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
if [[ ! -d $DEVELOPER_DIR ]]; then
  echo "::error::Missing Xcode developer directory: $DEVELOPER_DIR" >&2
  exit 2
fi

slot_bin=
if [[ $mode == nightly && ${NIGHTLY_RUNNER_TARGET:-} == macbook-home ]]; then
  slot_bin=${CI_IOS_SLOT_BIN:-}
  if [[ ! -x $slot_bin ]]; then
    echo "::error::macbook-home requires an executable CI_IOS_SLOT_BIN: $slot_bin" >&2
    exit 2
  fi
fi

derived_data="$RUNNER_TEMP/derived-data"
spm_dir="$RUNNER_TEMP/spm"
mkdir -p "$derived_data" "$spm_dir"

total_start=$(date +%s)
summary_rows=()

write_summary() {
  local total_end total_elapsed
  total_end=$(date +%s)
  total_elapsed=$((total_end - total_start))
  echo "xcode-gate: total wall time ${total_elapsed}s"
  if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
    {
      echo "### Xcode gate (\`${mode}\`)"
      echo ""
      echo "| Step | Status | Wall time |"
      echo "| --- | --- | ---: |"
      if (( ${#summary_rows[@]} > 0 )); then
        printf '%s\n' "${summary_rows[@]}"
      fi
      echo "| **Total** | | **${total_elapsed}s** |"
    } >> "$GITHUB_STEP_SUMMARY"
  fi
}

trap write_summary EXIT

wait_for_host_gate() {
  local label=$1
  if [[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]]; then
    return 0
  fi

  local wait_secs=${CI_HOST_GATE_WAIT:-300}
  if ! [[ $wait_secs =~ ^[0-9]+$ ]]; then
    echo "::error::host gate: CI_HOST_GATE_WAIT must be a nonnegative integer, got '$wait_secs'" >&2
    return 2
  fi

  local deadline now remaining sleep_secs pressure load lb load1 load5 load15 rb extra
  deadline=$(($(date +%s) + wait_secs))
  while :; do
    pressure=$(LC_ALL=C sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null) || pressure=
    load=$(LC_ALL=C sysctl -n vm.loadavg 2>/dev/null) || load=
    lb='' load1='' load5='' load15='' rb='' extra=''
    read -r lb load1 load5 load15 rb extra <<<"$load" || true
    if ! [[ $pressure =~ ^[124]$ ]] \
      || [[ $lb != "{" || $rb != "}" || -n $extra ]] \
      || ! [[ $load1 =~ ^[0-9]+(\.[0-9]+)?$ ]] \
      || ! [[ $load5 =~ ^[0-9]+(\.[0-9]+)?$ ]] \
      || ! [[ $load15 =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
      echo "::error::host gate: unreadable kern.memorystatus_vm_pressure_level '$pressure' or vm.loadavg '$load'; refusing $label" >&2
      return 2
    fi

    if [[ $pressure == 1 ]] && { [[ -n $slot_bin ]] || LC_ALL=C awk -v l="$load1" 'BEGIN { exit !(l < 36) }'; }; then
      echo "host gate: memory pressure level $pressure, load1 $load1; starting $label"
      return 0
    fi

    now=$(date +%s)
    if (( now >= deadline )); then
      local required="pressure=1"
      if [[ -z $slot_bin ]]; then required+=" and load1<36"; fi
      echo "::error::host gate: memory pressure level $pressure, load1 $load1 (need $required) for ${wait_secs}s; refusing $label" >&2
      return 1
    fi

    remaining=$((deadline - now))
    sleep_secs=$((remaining < 5 ? remaining : 5))
    echo "host gate: memory pressure level $pressure, load1 $load1; waiting ${sleep_secs}s before rechecking for $label" >&2
    sleep "$sleep_secs"
  done
}

run_xcodebuild() {
  local label=$1
  shift
  local step_start step_end elapsed status rc=0
  step_start=$(date +%s)

  wait_for_host_gate "$label" || rc=$?
  if (( rc != 0 )); then
    step_end=$(date +%s)
    elapsed=$((step_end - step_start))
    summary_rows+=("| $label | host-gate failed (exit $rc) | ${elapsed}s |")
    return "$rc"
  fi

  local cmd=(
    xcodebuild
    -project Anilibria.xcodeproj
    -derivedDataPath "$derived_data"
    -clonedSourcePackagesDirPath "$spm_dir"
    "$@"
  )
  if [[ -n $slot_bin ]]; then
    cmd=("$slot_bin" run build --label ci-aniliberty-build --with-jobs -- "${cmd[@]}")
  fi
  echo "::group::$label"
  "${cmd[@]}" || rc=$?
  echo "::endgroup::"

  step_end=$(date +%s)
  elapsed=$((step_end - step_start))
  if (( rc == 0 )); then
    status="passed"
  else
    status="failed (exit $rc)"
  fi
  summary_rows+=("| $label | $status | ${elapsed}s |")
  echo "xcode-gate: $label $status in ${elapsed}s"
  return "$rc"
}

xcodebuild -version

if [[ $mode == nightly ]]; then
  # Simulator builds keep local signing enabled because unsigned simulator builds lack keychain access.
  run_xcodebuild "AniLiberty (iOS Simulator)" \
    -scheme AniLiberty \
    -destination 'generic/platform=iOS Simulator' \
    build

  run_xcodebuild "AniLibertyTV (tvOS Simulator)" \
    -scheme AniLibertyTV \
    -destination 'generic/platform=tvOS Simulator' \
    build

  # Device builds compile against the Apple TV SDK without requiring a signing certificate on CI.
  run_xcodebuild "AniLibertyTV (tvOS device)" \
    -scheme AniLibertyTV \
    -destination 'generic/platform=tvOS' \
    CODE_SIGNING_ALLOWED=NO \
    build
else
  run_xcodebuild "AniLibertyTV (tvOS Release)" \
    -scheme AniLibertyTV \
    -configuration Release \
    -destination 'generic/platform=tvOS' \
    CODE_SIGNING_ALLOWED=NO \
    build
fi
