#!/usr/bin/env bash
set -euo pipefail

smoke_test() (
  workers=$1
  test_dir=$(mktemp -d /tmp/puma-status.XXXXXX)
  puma_pid=

  cleanup() {
    local result=$?
    if [[ -n "$puma_pid" ]]; then
      kill "$puma_pid" 2>/dev/null || true
      wait "$puma_pid" || true
    fi
    if (( result != 0 )); then
      cat "$test_dir/puma.log"
    fi
    rm -rf "$test_dir"
  }
  trap cleanup EXIT

  cat > "$test_dir/config.ru" <<'RACK'
run ->(_env) { [200, { 'content-type' => 'text/plain' }, ['ok']] }
RACK

  puma --workers "$workers" --threads 1:5 \
    --bind "unix://$test_dir/app.sock" \
    --control-url "unix://$test_dir/control.sock" --control-token smoke-test \
    --state "$test_dir/puma.state" "$test_dir/config.ru" > "$test_dir/puma.log" 2>&1 &
  puma_pid=$!

  echo "Testing Puma with $workers cluster workers"
  curl --fail --silent --show-error --retry 15 --retry-all-errors --retry-delay 1 \
    --max-time 2 --unix-socket "$test_dir/app.sock" http://localhost/ > /dev/null

  # Cluster statistics are reported asynchronously by the workers.
  expected_rows=$(( workers == 0 ? 1 : workers ))
  for (( attempt = 0; attempt < 20; attempt++ )); do
    output=$(NO_COLOR=1 bundle exec ruby -Ilib bin/puma-status "$test_dir/puma.state")
    worker_rows=$(awk '/^ └ +[0-9]+ CPU: +[0-9.]+% Mem: +[1-9][0-9]* MB/ { count++ } END { print count+0 }' <<< "$output")
    if [[ "$output" == "$puma_pid ($test_dir/puma.state)"* &&
          "$output" == *'Req: 1'* && "$output" != *killed* &&
          "$worker_rows" == "$expected_rows" ]]; then
      printf '%s\n' "$output"
      return 0
    fi
    sleep 1
  done

  printf 'Unexpected puma-status output:\n%s\n' "$output" >&2
  return 1
)

smoke_test 0
smoke_test 2
