#!/bin/bash
# `notifications actions` and `notifications reply` on the Wear fixture, as a watch and then as a phone, against the local
# runtime or a Linux image: notification-reply-check.sh APK OUTPUT [IMAGE]
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$(mkdir -p "$2" && cd "$2" && pwd)"
port="${WEAR_PORT:-7551}"
cp "$1" "$out/wear.apk"
name=apksim-notify-$$
pid=
# The recording is saved here first: on a Mac the app's sandbox keeps it from writing to an output folder under the home folder.
tmp="$(mktemp -d /tmp/apksim-notify.XXXXXX)"
trap 'rm -rf "$tmp"; if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then kill "$pid" || true; fi; [[ -z "${3:-}" ]] || docker rm -f "$name" >/dev/null 2>&1 || true' EXIT
drive() { APKSIM_DRIVE_TRIES=900 python3 "$root/scripts/drive.py" "$port" "$@"; }

for device in watch phone; do
  if [[ -n "${3:-}" ]]; then rec=/work/$device.apkrec; else rec=$tmp/$device.apkrec; fi
  rm -f "$out/$device.apkrec"
  args=(--headless --device "$device" --permissions grant --activity .NotifyActivity --rec input --rec-checkpoint 0 --control "$port")
  if [[ -n "${3:-}" ]]; then
    platform="linux/$(docker image inspect -f '{{.Architecture}}' "$3")"
    docker run -d --name "$name" --platform "$platform" -p "127.0.0.1:$port:$port" -v "$out:/work" "$3" \
      "${args[@]}" --control-bind 0.0.0.0 wear.apk >/dev/null
  else
    "${APKSIM:-$root/apksim}" "${args[@]}" "$out/wear.apk" >"$out/$device.log" 2>&1 &
    pid=$!
  fi
  answered=  # Docker's port proxy accepts before the app listens
  for _ in $(seq 1 480); do
    if APKSIM_DRIVE_TRIES=1 python3 "$root/scripts/drive.py" "$port" ping 2>/dev/null | grep -q pong; then answered=1; break; fi
    sleep 0.25
  done
  [[ -n "$answered" ]] || { echo "The $device never answered on the control channel" >&2; exit 1; }
  # By their ids: 1 the message, 2 with actions of its own for a watch, 3 whose reply is FLAG_IMMUTABLE,
  # 4 whose reply is one of two choices and starts an activity, which brings the app back from the home screen.
  # Once the message, the newest, is taken back, `last` is the trip, posted after the others in one turn.
  drive 'wait until text=Notifications present 15000' 'settle 10000 300' 'notifications actions 1' 'notifications actions 2' \
    'notifications reply 1 See you at eight' 'settle 5000 300' notifications \
    'notifications reply last Later' 'settle 5000 300' notifications \
    'notifications reply 2 x' 'notifications action 2 1' 'settle 5000 300' notifications \
    'notifications reply 3 x' 'settle 5000 300' notifications \
    home 'notifications reply 1 Hi' 'settle 5000 300' sysbars \
    'notifications reply 4 Great' 'notifications reply 4 Good' 'settle 5000 300' nodes sysbars \
    'notifications actions last' 'notifications dismiss 1' 'settle 5000 300' 'notifications actions last' \
    'notifications reply Tomorrow' 'notifications reply Tomorrow at 8' "rec save $rec" 'wait 500' 'rec status' quit >"$out/$device.txt"
  if [[ -n "${3:-}" ]]; then
    docker logs "$name" >"$out/$device.log" 2>&1 || true
    docker rm -f "$name" >/dev/null
  else
    wait "$pid" || true
    pid=
    if [[ -f "$rec" ]]; then cp "$rec" "$out/"; fi
  fi
  [[ "$device" == watch ]] && action='Run again' || action='Open on phone'
  for want in 'actions 1 -> 1: Reply (takes a text: On my way, Later) ; 2: Mark read' "actions 2 -> 1: $action" \
      'reply 1 (16 characters) -> ok' '1: Ana — typed: See you at eight' 'reply last (5 characters) -> ok' '1: Ana — chosen: Later' \
      'reply 2 (1 characters) -> it takes no reply' "1: Ana — pressed: $action" 'reply 3 (1 characters) -> sent, but' '1: Ana — pressed: Note' 'text="Opened with: Good"' \
      'reply 4 (5 characters) -> error: it takes only Good, Bad'; do
    grep -Fq -- "$want" "$out/$device.txt" || { printf 'notification-reply-check, %s: no "%s" in\n%s\n' "$device" "$want" "$(cat "$out/$device.txt")" >&2; exit 1; }
  done
  hidden="$(grep -Eo 'hidden=[a-z]+' "$out/$device.txt" | tr '\n' ' ')"
  [[ "$hidden" == 'hidden=home hidden=none ' ]] || { echo "notification-reply-check, $device: a broadcast's reply leaves the app behind the home screen and an activity's brings it back, not: $hidden" >&2; exit 1; }
  last="$(grep -F 'actions last -> ' "$out/$device.txt")"
  [[ "$(sed -n 1p <<<"$last")" == *'-> 1: Reply'* && "$(sed -n 2p <<<"$last")" == *'-> 1: Note'* ]] \
    || { echo "notification-reply-check, $device: the last one, and that after it was taken back: $last" >&2; exit 1; }
  if grep -E 'control .*(eight|Later|Good|Tomorrow)' "$out/$device.log"; then echo "notification-reply-check: the log has a reply's text" >&2; exit 1; fi
  # The banner that stays is the newest one's, which a click on it opens: they are shown in the order they were posted.
  # Without Ana's, which the first reply may have posted again before the runtime first looks.
  order="$(sed -n 's/^\[apksim\] notification: \(.*\) — .*/\1/p' "$out/$device.log" | grep -v '^Ana$' | head -5 | tr '\n' ',')"
  [[ "$order" == 'Build finished,Survey,Team,Team,Trip,' ]] || { echo "notification-reply-check, $device: the order of the banners: $order" >&2; exit 1; }
  if grep -q Tomorrow "$out/$device.txt"; then echo "notification-reply-check: drive.py has a reply's text" >&2; exit 1; fi
  # A recording has how long a reply is, not what it says; nor what is left of a command that names no notification.
  python3 - "$out/$device.apkrec" <<'EOF' || { echo "notification-reply-check, $device: the recording of the replies" >&2; exit 1; }
import json, sys, zipfile
replies = [c for c in (json.loads(l).get("cmd") for l in zipfile.ZipFile(sys.argv[1]).read("input.jsonl").decode().splitlines()) if c and c[:2] == ["notifications", "reply"]]
wanted = [["1", 16], ["last", 5], ["2", 1], ["3", 1], ["1", 2], ["4", 5], ["4", 4], [8], [13]]
wanted = [["notifications", "reply", *w[:-1], f"<{w[-1]} characters>"] for w in wanted]
if replies != wanted: sys.exit(f"{replies}, not {wanted}")
EOF
done
echo "Replies reached the app, typed and chosen, and a watch had its own actions"
