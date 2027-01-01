# Sourced by CI's image checks (ci-smoke.sh, ci-tests.sh), with OUT set: checks run side by side.

# run_lanes: runs "label::function_or_cmd" items in parallel, printing each lane's output in order; fails if any failed.
# Logs are kept as $OUT/lane-LABEL.log so CI uploads capture pending lanes even on timeout.
run_lanes() {
  local pids=() labels=() logs=() item label fn log start=$SECONDS
  for item in "$@"; do
    label="${item%%::*}"
    fn="${item#*::}"
    log="$OUT/lane-${label}.log"
    rm -f "$OUT/.lane-${label}-done"
    labels+=("$label")
    logs+=("$log")
    ( trap "echo \$((SECONDS - $start)) > '$OUT/.lane-${label}-done'" EXIT; ( set -e; "$fn" ) ) > "$log" 2>&1 &
    pids+=("$!")
  done
  local status=0 rc i times=""
  for i in "${!pids[@]}"; do
    rc=0
    wait "${pids[$i]}" || rc=$?
    echo "=== ${labels[$i]} ==="
    cat "${logs[$i]}"
    if [[ "$rc" != 0 ]]; then
      echo "$(basename "$0"): lane '${labels[$i]}' failed (exit $rc)" >&2
      status=1
    fi
  done
  for label in "${labels[@]}"; do
    times+=" $label $(cat "$OUT/.lane-${label}-done" 2>/dev/null || echo '?') s,"
  done
  echo "lanes:${times%,}"
  return "$status"
}
