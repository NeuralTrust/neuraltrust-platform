#!/usr/bin/env ruby
# frozen_string_literal: true

# Generates values.schema.json from values.yaml, for the top-level keys in ROOTS.
#
#   ruby scripts/generate-values-schema.rb           # write values.schema.json
#   ruby scripts/generate-values-schema.rb --check   # exit 1 when it is stale
#
# Helm refuses an install or upgrade whose values break the schema, so the
# schema stays permissive: it describes each key and asserts nothing on its own.
# It sets no type, because a value the chart reads as a boolean or a number often
# arrives as a string (Flux valuesFrom, Helmfile), and it allows unknown keys,
# which Helm ignores.
#
# For each key: the first paragraph of its comment (above the key, or on its
# line) becomes `description`, and its value becomes `default`. To add anything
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
ROOTS = %w[global].freeze

LINES = File.readlines(VALUES, chomp: true, encoding: 'UTF-8').freeze

# The comment lines directly above a key, at the key's own indentation.
def comment_above(key)
  indent = ' ' * key.start_column
  lines = []
  (key.start_line - 1).downto(0) do |n|
    break unless LINES[n].start_with?("#{indent}#")

    lines.unshift(LINES[n].delete_prefix("#{indent}#").delete_prefix(' '))
  end
  lines
end

# The comment after `key:` or `key: value` on the same line. The parser gives
# columns in characters, so a `#` inside a quoted value is never taken for one.
def comment_beside(key, value)
  scalar = value.is_a?(Psych::Nodes::Scalar) || flow?(value)
  from = scalar && value.end_line == key.start_line ? [value.end_column, key.end_column].max : key.end_column
  LINES[key.start_line][from..].to_s[/\A:?\s+#\s?(.*)\z/, 1]
end

def flow?(node)
  node.respond_to?(:style) && node.style == Psych::Nodes::Mapping::FLOW
end

def deep_merge(base, over)
  base.merge(over) { |_, a, b| a.is_a?(Hash) && b.is_a?(Hash) ? deep_merge(a, b) : b }
end

def describe(key, value)
  above = comment_above(key)
  annotations, text = above.partition { |l| l.start_with?('@schema ') }
  annotation = annotations.map { |l| JSON.parse(l.delete_prefix('@schema ')) }.reduce({}) { |a, b| deep_merge(a, b) }
  text = text.map { |l| l.strip.squeeze(' ') }
  # A ruled heading (--- domain ---) starts the comment of the key below it.
  heading = text.rindex { |l| l.match?(/\A-{3,}.*-{3,}\z/) }
  text = text.drop(heading + 1) if heading
  text = text.drop_while(&:empty?).take_while { |l| !l.empty? }
  text = [comment_beside(key, value)].compact if text.empty?
  [text.join("\n").strip, annotation]
rescue JSON::ParserError => e
  abort "values.yaml:#{key.start_line + 1}: @schema above #{key.value} is not one line of JSON: #{e.message}"
end

def entry(key, value, default)
  description, annotation = describe(key, value)
  out = {}
  out['description'] = description unless description.empty?
  if value.is_a?(Psych::Nodes::Mapping) && value.children.any?
    out['properties'] = properties(value, default)
  elsif key.value != 'tag'
    # An image tag changes with every image bump, which would make the schema
    # stale each time.
    out['default'] = default
  end
  deep_merge(out, annotation)
end

def properties(mapping, defaults)
  mapping.children.each_slice(2).to_h { |k, v| [k.value, entry(k, v, defaults[k.value])] }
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

source = LINES.join("\n")
root = Psych.parse(source).root
defaults = Psych.safe_load(source, aliases: true)
all = properties(root, defaults)

schema = {
  '$schema' => 'http://json-schema.org/draft-07/schema#',
  '$comment' => 'Generated from values.yaml by scripts/generate-values-schema.rb. Do not edit.',
  'title' => 'neuraltrust-platform values',
  'properties' => all.slice(*ROOTS)
}
text = "#{dump(schema)}\n"

if ARGV.include?('--check')
  exit 0 if File.exist?(SCHEMA) && File.read(SCHEMA, encoding: 'UTF-8') == text
  abort 'values.schema.json is stale: run `ruby scripts/generate-values-schema.rb` and commit the result.'
end
File.write(SCHEMA, text)
