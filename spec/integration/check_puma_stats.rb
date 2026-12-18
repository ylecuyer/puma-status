require 'json'

def check_requests_count(value, field)
  abort "Expected #{field} to be a nonnegative integer, got #{value.inspect}" unless value.is_a?(Integer) && value >= 0
end

expected_workers = Integer(ARGV.fetch(0))
begin
  stats = JSON.parse($stdin.read)
rescue JSON::ParserError => error
  abort "Invalid JSON from /stats: #{error.message}"
end
abort 'Expected /stats to return a JSON object' unless stats.is_a?(Hash)

if expected_workers.zero?
  check_requests_count(stats['requests_count'], 'requests_count')
else
  workers = stats['worker_status']
  abort "Expected worker_status to contain #{expected_workers} workers" unless workers.is_a?(Array) && workers.size == expected_workers

  workers.each_with_index do |worker, index|
    field = "worker_status[#{index}]"
    abort "Expected #{field} to be an object" unless worker.is_a?(Hash)

    pid = worker['pid']
    abort "Expected #{field}.pid to be a positive integer, got #{pid.inspect}" unless pid.is_a?(Integer) && pid.positive?

    status = worker['last_status']
    abort "Expected #{field}.last_status to be an object" unless status.is_a?(Hash)
    check_requests_count(status['requests_count'], "#{field}.last_status.requests_count")
  end
end
