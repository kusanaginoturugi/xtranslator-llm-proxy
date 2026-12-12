#!/usr/bin/env ruby
# frozen_string_literal: true

# The glossary terms the proxy would give the LLM, for scripts outside the proxy.
# Reads JSON lines with "text" on stdin; writes the same objects with "terms" added.
#
#   scripts/match-terms.rb < lines.jsonl > lines-with-terms.jsonl
require 'json'
require_relative '../lib/dictionary'

dictionary = Dictionary.new(
  snapshot: File.expand_path(ENV.fetch('XTRANSLATOR_DICTIONARY', '~/.local/share/xtranslator-llm-proxy/dictionary.jsonl')),
  local_paths: ENV.fetch('XTRANSLATOR_GLOSSARY_PREPEND', File.join(__dir__, '..', 'xtranslator-glossary.local.tsv'))
                  .split(':').map { File.expand_path(_1) }
)
$stdin.each_line do |line|
  row = JSON.parse(line)
  row['terms'] = dictionary.match_terms(row['text']).map { |t| { source: t[:source], target: t[:target] } }
  puts JSON.generate(row)
end
