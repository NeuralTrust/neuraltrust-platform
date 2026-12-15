#!/usr/bin/env bash
# Render scenario 60. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"

# ---------------------------------------------------------------------------
# 60. The hybrid egress collector enforces the published support telemetry
#     allowlist.
#
# fixtures/support-telemetry-allowlist.json is the list customers approve, as
# the watchdog publishes it. With operational telemetry on, the egress
# collector must allow exactly those metric names, sending services,
# datapoint attribute keys and resource attribute keys, and must check every
# datapoint attribute value against a fixed shape. A deliberate change to the
# allowlist edits the fixture and the chart together.
# ---------------------------------------------------------------------------
blue "==> Scenario 60: hybrid egress allowlist matches the published list"

out60="$TMP/scenario-egress-allowlist.yaml"
render_default "$out60" --set global.observability.operationalTelemetry=true

# Read into a variable first: bash 3.2 cannot parse a heredoc inside $( ).
read -r -d '' parity <<'RUBY' || true
  out, fixture = ARGV
  want = JSON.parse(File.read(fixture))
  maps = YAML.load_stream(File.read(out)).compact.select do |d|
    d['kind'] == 'ConfigMap' &&
      d.dig('metadata', 'labels', 'app.kubernetes.io/component') == 'clickstack-egress-collector'
  end
  abort 'no egress collector ConfigMap rendered' if maps.empty?

  # "^(a[.]b|c)$" -> ["a.b", "c"]
  alternation = lambda do |stmt, pattern|
    m = stmt.match(pattern) or return nil
    m[1].split('|').map { |s| s.gsub('[.]', '.') }.sort
  end
  find = lambda do |stmts, pattern, what|
    stmts.each { |s| v = alternation.(s, pattern); return v if v }
    abort "#{what}: no statement matches #{pattern.source}"
  end

  maps.each do |cm|
    name = cm.dig('metadata', 'name')
    cfg = YAML.safe_load(cm.dig('data', 'config.yaml'))
    filter = cfg.dig('processors', 'filter/support_metrics', 'metrics', 'metric') or abort "#{name}: no filter/support_metrics"
    xform = cfg.dig('processors', 'transform/support_metrics', 'metric_statements') or abort "#{name}: no transform/support_metrics"
    dp = xform.find { |c| c['context'] == 'datapoint' }['statements']
    res = xform.find { |c| c['context'] == 'resource' }['statements']

    got = {
      'metrics' => find.(filter, /\Anot IsMatch\(metric\.name, "\^\((.*)\)\$"\)\z/, 'metrics'),
      'services' => find.(filter, /\Ametric\.name != "watchdog\.up" and not IsMatch\(resource\.attributes\["service\.name"\], "\^\((.*)\)\$"\)\z/, 'services'),
      'pointAttributes' => find.(dp, /\Akeep_matching_keys\(datapoint\.attributes, "\^\((.*)\)\$"\)\z/, 'pointAttributes'),
      'resourceAttributes' => find.(res, /\Akeep_matching_keys\(resource\.attributes, "\^\((.*)\)\$"\)\z/, 'resourceAttributes'),
    }
    want.each do |k, v|
      next if got[k] == v.sort
      abort "#{name}: #{k} differs from the published allowlist\n  chart:     #{got[k].inspect}\n  published: #{v.sort.inspect}"
    end

    unless filter.include?('metric.name == "watchdog.up" and resource.attributes["service.name"] != "neuraltrust-watchdog"')
      abort "#{name}: watchdog.up is not limited to the watchdog as sender"
    end

    # Every allowed datapoint attribute value is checked against a shape, and
    # only a string or an int can pass it (bytes would be read as hex).
    shapes = {}
    dp.each do |s|
      m = s.match(/\Aset\(datapoint\.attributes\["([^"]+)"\], "other"\) where datapoint\.attributes\["\1"\] != nil and \(not \(IsString\(datapoint\.attributes\["\1"\]\) or IsInt\(datapoint\.attributes\["\1"\]\)\) or not IsMatch\(datapoint\.attributes\["\1"\], "(.*)"\)\)\z/)
      shapes[m[1]] = m[2] if m
    end
    unless shapes.keys.sort == want['pointAttributes'].sort
      abort "#{name}: value shapes cover #{shapes.keys.sort.inspect}, want every allowed key"
    end

    # The shapes keep product values and turn identifiers and raw paths into
    # "other". Ruby anchors ^ and $ per line; the samples have no newlines.
    samples = {
      'http.route' => [%w[/v1/evaluate /v1/items/{id} mcp.rpc _other], %w[/v1/users/alice@example.com /a/b/c/d/e/f/g /Upper]],
      'route' => [%w[admin.list proxy.forward], %w[/v1/evaluate a?b]],
      'http.response.status_code' => [%w[200 503], %w[600 20 abc]],
      'http.response.status_class' => [%w[2xx 5xx], %w[200 6xx]],
      'http.request.method' => [%w[GET _OTHER other], %w[get BREW]],
      'engine' => [%w[v1 v12], %w[v123 1]],
      'outcome' => [%w[allowed probe], %w[denied]],
    }
    samples.each do |key, (ok, bad)|
      re = Regexp.new(shapes.fetch(key))
      ok.each { |v| abort "#{name}: #{key} shape rejects #{v.inspect}" unless re.match?(v) }
      bad.each { |v| abort "#{name}: #{key} shape admits #{v.inspect}" if re.match?(v) }
    end

    unless res.any? { |s| s.start_with?('delete_key(resource.attributes, "service.version") where') && s.include?('not IsString(') }
      abort "#{name}: an off-shape or non-string service.version is not dropped"
    end
    drop_id = res.index { |s| s.start_with?('delete_key(resource.attributes, "service.instance.id") where') && s.include?('not IsString(') }
    hash_id = res.index { |s| s.include?('SHA256(resource.attributes["service.instance.id"])') }
    unless drop_id && hash_id && drop_id < hash_id
      abort "#{name}: a non-string service.instance.id is not dropped before hashing"
    end
  end
RUBY

if ! err="$(ruby -ryaml -rjson -e "$parity" "$out60" "$(dirname "$0")/fixtures/support-telemetry-allowlist.json" 2>&1)"; then
  red "FAIL: hybrid egress allowlist parity"
  red "  $err"
  exit 1
fi
green "ok  - hybrid egress: metric names, services and attribute keys match the published allowlist"
green "ok  - hybrid egress: every datapoint attribute value is checked against its shape"
