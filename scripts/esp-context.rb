#!/usr/bin/env ruby
# frozen_string_literal: true

# Context table of a plugin's strings, one JSON line each: the record and field,
# and for dialogue who says it (NPC, sex, voice type, or the player), the topic,
# the quest, and the neighbouring lines of the same topic.
#
#   scripts/esp-context.rb MOD.esp [--master Skyrim.esm ...] [--translated MOD-ja.esp] > context.jsonl
#
# --master: plugins that define NPCs and voice types the conditions point at.
# --translated: the same plugin after translation; its text goes in "ja".
require 'json'
require 'optparse'
require_relative '../lib/esp'

masters = []
translated = nil
OptionParser.new do |o|
  o.on('--master PATH') { |v| masters << v }
  o.on('--translated PATH') { |v| translated = v }
end.parse!
abort 'usage: esp-context.rb MOD.esp [--master ESM] [--translated ESP]' unless ARGV.size == 1

plugin = Esp::Plugin.new(ARGV[0])
lookups = masters.map { |m| Esp::Plugin.new(m, only: %w[NPC_ VTYP FLST]) } + [plugin]

npcs = {}
voices = {}
lookups.each do |pl|
  pl.records.each do |r|
    case r.sig
    when 'VTYP' then voices[pl.global(r.formid)] = r.edid
    when 'NPC_'
      acbs = r.first('ACBS')
      npcs[pl.global(r.formid)] = { edid: r.edid, female: acbs && (acbs.unpack1('V') & 1) == 1,
                                    voice: r.first('VTCK')&.unpack1('V')&.then { [pl, _1] },
                                    name: (pl.localized ? nil : r.cstr(r.first('FULL'))) }
    end
  end
end
npcs.each_value { |n| n[:voice] = n[:voice] && voices[n[:voice][0].global(n[:voice][1])] }

ja = {}
if translated
  tp = Esp::Plugin.new(translated)
  tp.records.each do |r|
    count = Hash.new(0)
    r.subs.each do |name, data|
      next unless %w[FULL NAM1 RNAM DESC ITXT NNAM SHRT CNAM].include?(name)

      ja[[r.formid, name, count[name]]] = r.cstr(data)
      count[name] += 1
    end
  end
end

dials = plugin.records.select { |r| r.sig == 'DIAL' }.to_h { |r| [r.formid, r] }
infos = plugin.records.select { |r| r.sig == 'INFO' }.group_by(&:group_label)

def speaker_of(info, plugin, npcs, voices)
  out = { npc: [], sex: nil, voice_type: [], faction: [] }
  info.all('CTDA').map { Esp.condition(_1) }.each do |c|
    next unless c.run_on.zero? # the subject: the one who speaks

    equal = c.op.zero? && c.value == 1.0
    case c.function
    when Esp::GET_IS_ID
      next if c.param.zero? # an empty condition (no NPC chosen), seen next to a real one
      n = npcs[plugin.global(c.param)]
      out[:npc] << (n ? n.slice(:edid, :name, :female, :voice) : { formid: format('%08X', c.param) }) if equal
    when Esp::GET_IS_SEX then out[:sex] = (c.param == 1) == equal ? 'female' : 'male'
    when Esp::GET_IS_VOICE_TYPE then out[:voice_type] << (voices[plugin.global(c.param)] || format('%08X', c.param)) if equal
    when Esp::GET_IN_FACTION then out[:faction] << format('%08X', c.param) if equal
    end
  end
  out.reject { |_, v| v.nil? || v == [] }
end

emit = lambda do |row|
  row[:ja] = ja[[row.delete(:formid_raw), row[:field], row[:index] || 0]] if translated
  puts JSON.generate(row.compact)
end

dials.each_value do |d|
  topic = d.cstr(d.first('FULL'))
  quest = d.first('QNAM')&.unpack1('V')
  emit.call(formid: format('%08X', d.formid), formid_raw: d.formid, rec: 'DIAL', field: 'FULL', edid: d.edid,
            kind: 'player-topic', text: topic, quest: quest && format('%08X', quest)) if topic && !topic.empty?
  lines = (infos[d.formid] || []).flat_map { |i| i.all('NAM1').map { |t| i.cstr(t) } }.reject { _1.strip.empty? }
  (infos[d.formid] || []).each do |info|
    who = speaker_of(info, plugin, npcs, voices)
    prompt = info.cstr(info.first('RNAM'))
    if prompt && !prompt.empty?
      emit.call(formid: format('%08X', info.formid), formid_raw: info.formid, rec: 'INFO', field: 'RNAM', edid: info.edid,
                kind: 'player-prompt', text: prompt, topic: topic, topic_edid: d.edid, to: who)
    end
    info.all('NAM1').each_with_index do |t, n|
      text = info.cstr(t)
      next if text.strip.empty?

      at = lines.index(text)
      emit.call(formid: format('%08X', info.formid), formid_raw: info.formid, rec: 'INFO', field: 'NAM1', index: n,
                edid: info.edid, kind: 'npc-line', text: text, speaker: who, topic: topic, topic_edid: d.edid,
                prev: at&.positive? ? lines[at - 1] : nil, next: at && lines[at + 1])
    end
  end
end

plugin.records.each do |r|
  next if %w[DIAL INFO].include?(r.sig)

  count = Hash.new(0)
  r.subs.each do |name, data|
    field_ok = %w[FULL DESC ITXT NNAM SHRT].include?(name) || (name == 'CNAM' && r.sig == 'QUST') ||
               (name == 'NAM1' && r.sig == 'QUST')
    next unless field_ok

    text = r.cstr(data)
    index = count[name]
    count[name] += 1
    next if text.nil? || text.strip.empty? || text.bytesize < 2 || !text.match?(/[A-Za-z]/)

    emit.call(formid: format('%08X', r.formid), formid_raw: r.formid, rec: r.sig, field: name, index: index,
              edid: r.edid, kind: r.sig == 'BOOK' && name == 'DESC' ? 'book' : 'text', text: text)
  end
end
