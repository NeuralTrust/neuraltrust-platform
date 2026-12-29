#!/usr/bin/env ruby
# frozen_string_literal: true

# Generates values.schema.json and docs/values-reference.md from values.yaml.
#
#   ruby scripts/generate-values-schema.rb           # write both files
#   ruby scripts/generate-values-schema.rb --check   # exit 1 when one is stale
#
# Helm refuses an install or upgrade whose values break the schema, so the
# schema stays permissive: it describes each key and asserts nothing on its own.
# It sets no type, because a value the chart reads as a boolean or a number often
# arrives as a string (Flux valuesFrom, Helmfile), and it allows unknown keys,
# which Helm ignores.
#
# For each key: the first paragraph of its comment (above the key, or on its
# line) becomes `description`, and its value becomes `default`. A subchart key
# without a comment takes the one in charts/<name>/values.yaml. To add anything
# else, put one line of JSON in the comment above the key:
#
#   # @schema {"enum": ["a", "b"]}
#
# It is merged over the generated entry. `properties` in it can name keys that
# values.yaml only shows commented out. See docs/contributing/values.md for what
# an annotation may assert.

require 'json'
require 'psych'

CHART_DIR = File.expand_path('..', __dir__)
VALUES = File.join(CHART_DIR, 'values.yaml')
SCHEMA = File.join(CHART_DIR, 'values.schema.json')
REFERENCE = File.join(CHART_DIR, 'docs', 'values-reference.md')

# One values file: its keys, and the comments the parser drops.
class Source
  attr_reader :path, :root, :defaults

  def initialize(path)
    @path = path
    @lines = File.readlines(path, chomp: true, encoding: 'UTF-8')
    @root = Psych.parse(@lines.join("\n")).root
    @defaults = Psych.safe_load(@lines.join("\n"), aliases: true)
  end

  # The comment lines directly above a key, at the key's own indentation.
  def comment_above(key)
    indent = ' ' * key.start_column
    lines = []
    (key.start_line - 1).downto(0) do |n|
      break unless @lines[n].start_with?("#{indent}#")

      lines.unshift(@lines[n].delete_prefix("#{indent}#").delete_prefix(' '))
    end
    lines
  end

  # The comment after `key:` or `key: value` on the same line. The parser gives
  # columns in characters, so a `#` inside a quoted value is never taken for one.
  def comment_beside(key, value)
    scalar = value.is_a?(Psych::Nodes::Scalar) || flow?(value)
    from = scalar && value.end_line == key.start_line ? [value.end_column, key.end_column].max : key.end_column
    @lines[key.start_line][from..].to_s[/\A:?\s+#\s?(.*)\z/, 1]
  end

  def description(key, value)
    text = comment_above(key).reject { |l| l.start_with?('@schema ') || l.match?(/\A={3,}\z/) }
    text = text.map { |l| l.strip.squeeze(' ') }
    # A ruled heading (--- domain ---) starts the comment of the key below it.
    heading = text.rindex { |l| l.match?(/\A-{3,}.*-{3,}\z/) }
    text = text.drop(heading + 1) if heading
    text = text.drop_while(&:empty?).take_while { |l| !l.empty? }
    text = [comment_beside(key, value)].compact if text.empty?
    # Readers of the schema and the reference cannot open the issues.
    text.join("\n").gsub(/\s*\((?:(?:AUT|ENG|RUN)-\d+(?:, )?)+\)/, '').strip
  end

  def annotation(key)
    comment_above(key).select { |l| l.start_with?('@schema ') }
                      .map { |l| JSON.parse(l.delete_prefix('@schema ')) }
                      .reduce({}) { |a, b| deep_merge(a, b) }
  rescue JSON::ParserError => e
    abort "#{path}:#{key.start_line + 1}: @schema above #{key.value} is not one line of JSON: #{e.message}"
  end

  # The description of the key at a path, or '' when it has none.
  def description_at(path)
    node = @root
    pair = nil
    path.each do |name|
      return '' unless node.is_a?(Psych::Nodes::Mapping)

      pair = node.children.each_slice(2).find { |k, _| k.value == name }
      return '' unless pair

      node = pair.last
    end
    pair ? description(*pair) : ''
  end
end

def flow?(node)
  node.respond_to?(:style) && node.style == Psych::Nodes::Mapping::FLOW
end

def deep_merge(base, over)
  base.merge(over) { |_, a, b| a.is_a?(Hash) && b.is_a?(Hash) ? deep_merge(a, b) : b }
end

def entry(source, path, key, value, default)
  description = source.description(key, value)
  description = SUBCHARTS[path.first].description_at(path.drop(1)) if description.empty? && SUBCHARTS.key?(path.first)
  out = {}
  out['description'] = description unless description.empty?
  if value.is_a?(Psych::Nodes::Mapping) && value.children.any?
    out['properties'] = properties(source, path, value, default)
  elsif key.value != 'tag' || default == ''
    # An image tag changes with every image bump, which would make the schema
    # stale each time.
    out['default'] = default
  end
  deep_merge(out, source.annotation(key))
end

def properties(source, path, mapping, defaults)
  mapping.children.each_slice(2).to_h do |k, v|
    [k.value, entry(source, path + [k.value], k, v, defaults[k.value])]
  end
end

# One line per key without children, so a change to a value is a one-line diff.
def dump(node, indent = 0)
  return JSON.generate(node) unless node.is_a?(Hash) && node.key?('properties')

  pad = '  ' * (indent + 1)
  fields = node.map do |name, value|
    next "#{pad}#{JSON.generate(name)}: #{JSON.generate(value)}" unless name == 'properties'

    keys = value.map { |k, v| "#{pad}  #{JSON.generate(k)}: #{dump(v, indent + 2)}" }
    "#{pad}\"properties\": {\n#{keys.join(",\n")}\n#{pad}}"
  end
  "{\n#{fields.join(",\n")}\n#{'  ' * indent}}"
end

# Markdown for one table cell, with pipes and markup outside code spans escaped.
# A comment line that breaks well before the usual width is a list item or a new
# statement, so its break is kept; the others are only wrapped.
def cell(text)
  lines = text.split("\n")
  text = lines.each_with_index.map do |line, i|
    following = lines[i + 1]
    next line unless following

    line + (line.length + following[/\A\S*/].length < 55 ? "\n" : ' ')
  end.join
  text.split(/(`[^`]*`)/).map do |part|
    # A code span shows backslashes and markup as they are; only a pipe ends the cell.
    special = part.start_with?('`') ? /\|/ : /[\\|<*]/
    part.gsub(special) { |c| c == '<' ? '&lt;' : "\\#{c}" }.gsub("\n", '<br>')
  end.join
end

def code(value)
  "`#{cell("`#{JSON.generate(value)}`").delete_prefix('`').delete_suffix('`')}`"
end

def default_cell(name, node)
  return code(node['default']) if node.key?('default')

  name == 'tag' ? 'set by each release' : 'unset'
end

def rows(path, node)
  return node['properties'].flat_map { |k, v| rows(path + [k], v) }.unshift(*group_row(path, node)) if node.key?('properties')

  accepted = (node['enum'] || node['examples'] || []).reject { |v| ['', nil].include?(v) }
  text = [cell(node.fetch('description', ''))]
  text << "Accepts #{accepted.map { |v| code(v) }.join(', ')}." if accepted.any?
  ["| `#{path.join('.')}` | #{default_cell(path.last, node)} | #{text.reject(&:empty?).join('<br>')} |"]
end

def group_row(path, node)
  node.key?('description') ? ["| `#{path.join('.')}` | | #{cell(node['description'])} |"] : []
end

def table(rows)
  "| Key | Default | Description |\n|---|---|---|\n#{rows.join("\n")}"
end

def section(level, path, node)
  text = ["#{'#' * level} `#{path.join('.')}`"]
  text << cell(node['description']) if node.key?('description')
  if SUBCHARTS.key?(path.first)
    file = "charts/#{path.first}/values.yaml"
    text << "Every other key of this subchart is in [`#{file}`](../#{file})."
  end
  groups, keys = node['properties'].partition { |_, v| level == 2 && path == ['global'] && v.key?('properties') }
  keys = keys.flat_map { |k, v| rows(path + [k], v) }
  text << table(keys) if keys.any?
  text + groups.flat_map { |k, v| section(level + 1, path + [k], v) }
end

umbrella = Source.new(VALUES)
SUBCHARTS = umbrella.defaults.keys.to_h { |name| [name, File.join(CHART_DIR, 'charts', name, 'values.yaml')] }
                    .select { |_, path| File.exist?(path) }.transform_values { |path| Source.new(path) }.freeze

schema = {
  '$schema' => 'http://json-schema.org/draft-07/schema#',
  '$comment' => 'Generated from values.yaml by scripts/generate-values-schema.rb. Do not edit.',
  'title' => 'neuraltrust-platform values',
  'properties' => properties(umbrella, [], umbrella.root, umbrella.defaults)
}

reference = <<~MARKDOWN
  <!-- Generated from values.yaml by scripts/generate-values-schema.rb. Do not edit. -->
  # Values reference

  Every key in [`values.yaml`](../values.yaml), with its default. Set only what you
  change: start from one of the [values examples](../README.md#values-examples).

  #{schema['properties'].flat_map { |name, node| section(2, [name], node) }.join("\n\n")}
MARKDOWN

outputs = { SCHEMA => "#{dump(schema)}\n", REFERENCE => reference }
if ARGV.include?('--check')
  stale = outputs.reject { |path, text| File.exist?(path) && File.read(path, encoding: 'UTF-8') == text }.keys
  exit 0 if stale.empty?
  names = stale.map { |path| path.delete_prefix("#{CHART_DIR}/") }.join(' and ')
  abort "Stale: #{names}. Run `ruby scripts/generate-values-schema.rb` and commit the result."
end
outputs.each { |path, text| File.write(path, text) }
