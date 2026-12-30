# step NAME SCRIPT -- sourced by linux-build/Dockerfile's build steps; needs
# PROJECT and BUILD.
#
# Run one build step. All its output goes to its log; its status lines
# ("* ..." and "  ...: OK") are also shown as they happen. On failure, the
# log's end is shown too.
step() {
    log="$BUILD/logs/$1.log"
    status="$BUILD/logs/.$1.exit"
    echo "== $1 (log: $log)"
    # (The status is noted even when the step fails, under set -e.)
    { rc=0; bash "$PROJECT/scripts/$2" 2>&1 || rc=$?; echo $rc > "$status"; } |
        tee "$log" | grep --line-buffered -E '^\* |^  [^ ]+: OK$' || true
    rc="$(cat "$status")"; rm -f "$status"
    if [ "$rc" != 0 ]; then
        echo "error: $2 failed; the end of $log:" >&2
        tail -n 30 "$log" >&2
        exit 1
    fi
}
