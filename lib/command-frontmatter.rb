#!/usr/bin/env ruby
require 'json'
require 'yaml'

YAML12_NONSTRING = /\A(?:~|null|Null|NULL|true|True|TRUE|false|False|FALSE|[-+]?(?:[0-9]+|0o[0-7]+|0x[0-9a-fA-F]+|(?:[0-9]+\.[0-9]*|\.[0-9]+)(?:[eE][-+]?[0-9]+)?|[0-9]+[eE][-+]?[0-9]+|\.(?:inf|Inf|INF))|\.(?:nan|NaN|NAN))\z/

def yaml_string(value)
  JSON.generate(value).gsub(/[\u007f-\u009f\ufffe\uffff]/) { |char| format('\\u%04x', char.ord) }
end

begin
  action, path, argument = ARGV
  content = File.read(path, encoding: 'UTF-8')
  match = content.match(/\A---[ \t]*\r?\n(.*?)^---[ \t]*(?:\r?\n|\z)/m)
  raise 'missing frontmatter fences' unless match

  source = match[1]
  if action == 'badge' || action == 'bump'
    source = source.sub(/^(description:[ \t]+)(\[\d+\.\d+\.\d+\][ \t]+[^\r\n]*)(\r?)$/) { "#{$1}#{yaml_string($2)}#{$3}" }
  end
  mapping = YAML.parse(source)&.root
  raise 'frontmatter must be a mapping' unless mapping.is_a?(Psych::Nodes::Mapping)
  frontmatter = {}
  mapping.children.each_slice(2) do |key, value|
    raise 'frontmatter keys must be strings' unless key.is_a?(Psych::Nodes::Scalar)
    raise "alias is not supported for #{key.value}" if value.is_a?(Psych::Nodes::Alias)
    raise "duplicate frontmatter key: #{key.value}" if frontmatter.key?(key.value)
    frontmatter[key.value] = value
  end
  node = frontmatter['description']
  raise 'description must be a nonempty string' unless node.is_a?(Psych::Nodes::Scalar)
  raise 'description must be a string' if node.tag && !['!', 'tag:yaml.org,2002:str'].include?(node.tag)
  raise 'description must be a string' if !node.tag && !node.quoted && YAML12_NONSTRING.match?(node.value)
  description = node.value
  raise 'description must be a nonempty string' if description.strip.empty?
  body = content[match.end(0)..]

  case action
  when 'generate'
    extra_keys = frontmatter.keys - %w[name description]
    raise "unsupported frontmatter keys: #{extra_keys.join(', ')}" unless extra_keys.empty?
    name = frontmatter['name']
    raise 'name must be a scalar string' unless name.is_a?(Psych::Nodes::Scalar)
    raise 'name must be a string' if name.tag && !['!', 'tag:yaml.org,2002:str'].include?(name.tag)
    raise 'name must be a string' if !name.tag && !name.quoted && YAML12_NONSTRING.match?(name.value)
    raise 'name must be a nonempty string' if name.value.strip.empty?
    description = "[#{argument}] #{description}"
    print "---\ndescription: #{yaml_string(description)}\n---\n", body
  when 'reverse'
    raise 'body is empty' if body.strip.empty?
    description = description.sub(/\A\[\d+\.\d+\.\d+\][ \t]/, '')
    raise 'description is empty after removing badge' if description.strip.empty?
    print "---\nname: #{argument}\ndescription: #{yaml_string(description)}\n---\n", body
  when 'badge'
    print description[/\A\[(\d+\.\d+\.\d+)\](?=[ \t]|\z)/, 1].to_s
  when 'bump'
    if description.match?(/\A\[\d+\.\d+\.\d+\](?=[ \t]|\z)/)
      description = description.sub(/\A\[\d+\.\d+\.\d+\]/, "[#{argument}]")
      lines = source.lines
      start_offset = lines.take(node.start_line).sum(&:length) + node.start_column
      end_offset = lines.take(node.end_line).sum(&:length) + node.end_column
      replacement = yaml_string(description)
      replacement << "\n" if node.end_line > node.start_line && node.end_column.zero?
      updated = source[0...start_offset] + replacement + source[end_offset..]
      print content[0...match.begin(1)], updated, content[match.end(1)..]
    else
      print content
    end
  else
    raise "unknown action: #{action}"
  end
rescue StandardError => e
  warn "command-frontmatter: #{path}: #{e.message}"
  exit 1
end
