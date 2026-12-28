#!/usr/bin/env ruby
# frozen_string_literal: true

# Installs a released chart on a real cluster, upgrades it to the working tree
# with the same values, and fails when the upgrade would lose or replace
# something an install depends on.
#
#   scripts/upgrade-test.rb --context CONTEXT [--base release|previous-minor|REF]
#                           [--shapes a,b] [--summary FILE]
#
# scripts/render-diff.rb compares two renders. This covers what needs an API
# server: `lookup` finding the live Secrets, the API accepting every object, and
# immutable fields. For each shape:
#
#   1. install BASE;
#   2. upgrade to the working tree: the API accepts it, no Secret, PVC or
#      StatefulSet disappears, no Secret key disappears or changes value, and
#      nothing is deleted and created again;
#   3. upgrade once more with the same chart: no pod template and no Secret
#      changes, so an upgrade never restarts pods or replaces a credential for
#      no reason.
#
# An object the chart keeps (helm.sh/resource-policy: keep) stays on the cluster
# when a release drops it, so this does not see that one: render-diff.rb does.
#
# It needs no registry key, so pods are not expected to start: readiness is not
# checked, and hooks are skipped (--no-hooks) because they run private images.
# The in-cluster secrets generator is off for the same reason.
#
# --context is required and never defaults to the current one. Use a throwaway
# cluster, for example `kind create cluster --name upgrade-test` and
# `--context kind-upgrade-test`.

require 'json'
require 'open3'
require 'optparse'
require 'securerandom'
require 'tmpdir'

CHART_DIR = File.expand_path('..', __dir__)
RELEASE = 'neuraltrust-platform'

# Both sides use BASE's copy of these files: an existing install keeps its values.
SHAPES = {
  'hybrid'           => 'values-required.yaml',
  'hybrid-managed'   => 'values-hybrid.yaml.example',
  'external'         => 'values-external.yaml.example',
  'external-managed' => 'values-managed-datastores.yaml.example',
}.freeze

# Findings that are intended, as printed ("Secret/name: key KEY changed value"),
# each with a comment saying why existing installs are safe. Remove an entry
# once the release that made the change is older than the previous minor.
ACCEPTED = [].freeze

# Losing one of these loses credentials or data.
DATA_KINDS = %w[Secret PersistentVolumeClaim StatefulSet].freeze
WORKLOADS = %w[Deployment StatefulSet DaemonSet].freeze
KINDS = %w[secrets persistentvolumeclaims services deployments statefulsets daemonsets].freeze

def run(*cmd)
  out, err, status = Open3.capture3(*cmd)
  [status.success?, out, err]
end

def sh!(*cmd)
  ok, out, err = run(*cmd)
  abort "#{cmd.join(' ')} failed:\n#{err}" unless ok
  out
end

def resolve_base(name)
  return name unless %w[release previous-minor].include?(name)

  versions = sh!('git', '-C', CHART_DIR, 'tag', '--list', 'v*').lines
                .filter_map { |t| t.strip[/\Av(\d+\.\d+\.\d+)\z/, 1] }
                .map { |v| Gem::Version.new(v) }.sort
  abort 'no release tag found: fetch the tags first (git fetch --tags)' if versions.empty?
  latest = versions.last
  return "v#{latest}" if name == 'release'

  previous = versions.reject { |v| v.segments.first(2) == latest.segments.first(2) }.last
  previous ? "v#{previous}" : abort("no release before the #{latest.segments.first(2).join('.')} minor")
end

# One namespace on the test cluster.
class Install
  attr_reader :namespace

  def initialize(context, namespace, values)
    @context = context
    @namespace = namespace
    @values = values
  end

  def create!
    kubectl!('create', 'namespace', @namespace)
  end

  # Returns nil, or why Helm failed.
  def helm(action, chart)
    ok, _, err = run('helm', action, RELEASE, chart, '--kube-context', @context, '--namespace', @namespace,
                     '-f', @values, '--set', 'global.secrets.generator.enabled=false',
                     '--no-hooks', '--timeout', '2m')
    ok ? nil : err.lines.grep_v(/^(WARNING|level=)/).join.strip
  end

  # "Kind/name" => what must survive an upgrade. Secret values stay in memory
  # and are never printed.
  def snapshot
    items = JSON.parse(kubectl!('--namespace', @namespace, 'get', KINDS.join(','), '--output', 'json')).fetch('items')
    items.reject { |i| i['type'].to_s.start_with?('helm.sh/') }.to_h do |i|
      meta = i['metadata']
      ["#{i['kind']}/#{meta['name']}",
       { kind: i['kind'], uid: meta['uid'], pods: i.dig('spec', 'template'),
         data: i['kind'] == 'Secret' ? i['data'] || {} : {} }]
    end
  end

  def delete
    run('helm', 'uninstall', RELEASE, '--kube-context', @context, '--namespace', @namespace, '--no-hooks')
    run('kubectl', '--context', @context, 'delete', 'namespace', @namespace, '--wait=false')
  end

  private

  def kubectl!(*args)
    sh!('kubectl', '--context', @context, *args)
  end
end

def lost_or_replaced(before, after)
  before.flat_map do |key, b|
    a = after[key]
    next DATA_KINDS.include?(b[:kind]) ? ["#{key}: removed"] : [] unless a

    found = []
    found << "#{key}: deleted and created again" if a[:uid] != b[:uid]
    b[:data].each do |k, v|
      if !a[:data].key?(k) then found << "#{key}: key #{k} removed"
      elsif a[:data][k] != v then found << "#{key}: key #{k} changed value"
      end
    end
    found
  end
end

def restarted(before, after)
  after.filter_map do |key, a|
    b = before[key]
    "#{key}: pods restart on an upgrade to the same chart" if b && WORKLOADS.include?(a[:kind]) && a[:pods] != b[:pods]
  end
end

# The caller creates the namespace first: this deletes it, so it must be ours.
def test_shape(install, base_chart, head_chart)
  error = install.helm('install', base_chart)
  return ["installing the base failed: #{error}"] if error

  installed = install.snapshot
  abort "#{install.namespace}: the base install created nothing to compare" if installed.empty?

  error = install.helm('upgrade', head_chart)
  return ["the upgrade failed: #{error}"] if error

  upgraded = install.snapshot
  error = install.helm('upgrade', head_chart)
  return ["the second upgrade failed: #{error}"] if error

  again = install.snapshot
  (lost_or_replaced(installed, upgraded) + lost_or_replaced(upgraded, again) + restarted(upgraded, again)).uniq - ACCEPTED
ensure
  install.delete
end

opts = { base: 'release', shapes: SHAPES.keys }
OptionParser.new do |o|
  o.on('--context NAME') { |v| opts[:context] = v }
  o.on('--base REF') { |v| opts[:base] = v }
  o.on('--shapes LIST', Array) { |v| opts[:shapes] = v }
  o.on('--summary FILE') { |v| opts[:summary] = v }
end.parse!
abort 'usage: scripts/upgrade-test.rb --context CONTEXT [--base release|previous-minor|REF]' unless opts[:context]
unknown = opts[:shapes] - SHAPES.keys
abort "unknown shapes: #{unknown.join(', ')} (known: #{SHAPES.keys.join(', ')})" if unknown.any?

base_ref = resolve_base(opts[:base])
run_id = SecureRandom.hex(3) # a namespace from an earlier run may still be terminating
report = []
failed = 0
Dir.mktmpdir do |tmp|
  tar = File.join(tmp, 'base.tar')
  base_chart = File.join(tmp, 'base')
  Dir.mkdir(base_chart)
  sh!('git', '-C', CHART_DIR, 'archive', '--output', tar, base_ref)
  sh!('tar', '-xf', tar, '-C', base_chart)
  # The head runs from a copy so dependency builds never touch the working tree.
  # Uncommitted changes are tested too; ignored files are left out.
  head_chart = File.join(tmp, 'head')
  Dir.mkdir(head_chart)
  files = sh!('git', '-C', CHART_DIR, 'ls-files', '--cached', '--others', '--exclude-standard').lines(chomp: true)
  list = File.join(tmp, 'files')
  File.write(list, files.select { |f| File.exist?(File.join(CHART_DIR, f)) }.join("\n"))
  sh!('tar', '-C', CHART_DIR, '-cf', tar, '-T', list)
  sh!('tar', '-xf', tar, '-C', head_chart)
  [base_chart, head_chart].each do |chart|
    ok, = run('helm', 'dependency', 'build', chart)
    sh!('helm', 'dependency', 'update', '--skip-refresh', chart) unless ok
  end

  opts[:shapes].each do |shape|
    install = Install.new(opts[:context], "upgrade-test-#{shape}-#{run_id}", File.join(base_chart, SHAPES.fetch(shape)))
    install.create!
    findings = test_shape(install, base_chart, head_chart)
    failed += 1 if findings.any?
    report << "- #{findings.any? ? '**failed**' : 'passed'} `#{shape}`"
    findings.each { |f| report << "  - #{f.gsub("\n", "\n    ")}" }
    warn report.last(findings.size + 1)
  end
end

verdict = failed.zero? ? 'existing installs keep their Secrets, volumes and workloads' : "#{failed} of #{opts[:shapes].size} shapes failed"
text = (["## Upgrade from `#{base_ref}`: #{verdict}", ''] + report).join("\n") + "\n"
opts[:summary] ? File.write(opts[:summary], text) : puts(text)
exit(failed.zero? ? 0 : 1)
