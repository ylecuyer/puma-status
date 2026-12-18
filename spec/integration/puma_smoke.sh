#!/usr/bin/env bash
set -euo pipefail

smoke_test() (
  workers=$1
  test_dir=$(mktemp -d /tmp/puma-status.XXXXXX)
  control_token=smoke-test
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
    --control-url "unix://$test_dir/control.sock" --control-token "$control_token" \
    --state "$test_dir/puma.state" "$test_dir/config.ru" > "$test_dir/puma.log" 2>&1 &
  puma_pid=$!

  echo "Testing Puma with $workers cluster workers"
  curl --fail --silent --show-error --retry 15 --retry-all-errors --retry-delay 1 \
    --max-time 2 --unix-socket "$test_dir/app.sock" http://localhost/ > /dev/null

  # Cluster statistics are reported asynchronously by the workers.
  expected_rows=$(( workers == 0 ? 1 : workers ))
  output=
  for (( attempt = 0; attempt < 20; attempt++ )); do
    if {
      curl --fail --silent --show-error --max-time 2 --unix-socket "$test_dir/control.sock" \
        "http://localhost/stats?token=$control_token" | ruby spec/integration/check_puma_stats.rb "$workers"
    } > "$test_dir/stats.log" 2>&1; then
      output=$(NO_COLOR=1 bundle exec ruby -Ilib bin/puma-status "$test_dir/puma.state")
      master_line=${output%%$'\n'*}
      if [[ "$master_line" == "$puma_pid ($test_dir/puma.state)"*' | Req: 1' ]] &&
        awk -v expected="$expected_rows" '
          /^ └ / {
            workers++
            if (/^ └ +[0-9]+ CPU: +[0-9.]+% Mem: +[1-9][0-9]* MB .* \| Req: [0-9]+( |$)/)
              ready++
          }
          END { exit !(workers == expected && ready == expected) }
        ' <<< "$output"; then
        printf '%s\n' "$output"
        return 0
      fi
    fi
    sleep 1
  done

  if [[ -s "$test_dir/stats.log" ]]; then
    printf 'Unexpected Puma /stats response:\n' >&2
    cat "$test_dir/stats.log" >&2
  else
    printf 'Unexpected puma-status output:\n%s\n' "$output" >&2
  fi
  return 1
)

smoke_test 0
smoke_test 2
