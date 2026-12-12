# frozen_string_literal: true

require "json"

# Who says a line, looked up by its English text in the context tables that
# scripts/esp-context.rb writes from the plugins (one JSONL per plugin).
#
# xTranslator sends only the text, so the same text can come from several rows
# (several speakers, or the same "Yes." in other topics). Only what all of them
# agree on is used: one speaker, or at least one sex.
#
# Character sheets (CHARACTERS/<NPC EditorID>.md) describe a speaker's tone and are
# written or corrected by hand; overrides (JSONL of source and target) are lines a
# person translated, returned as they are.
class DialogueContext
  Speaker = Struct.new(:id, :name, :sex, :voice, keyword_init: true)
  Line = Struct.new(:kind, :speaker, :sex, :prev, :next, :sheet, keyword_init: true) do
    def npc? = kind == "npc-line"
    def player? = kind.start_with?("player")
  end

  attr_reader :row_count, :override_count

  def initialize(tables:, characters_dir:, overrides_path:)
    @tables = tables
    @characters_dir = characters_dir
    @overrides_path = overrides_path
    @signature = nil
    refresh!
  end

  def files
    @tables.flat_map { |pattern| Dir.glob(pattern) }.sort + [@overrides_path].select { |p| File.file?(p) }
  end

  def refresh!
    signature = files.map { |path| [path, File.mtime(path).to_f, File.size(path)] }
    return false if signature == @signature

    load_tables
    load_overrides
    @signature = signature
    true
  end

  def override(text) = @overrides[text.strip]

  # The Line for this text, or nil when no table has it.
  def [](text)
    rows = @rows[text.strip]
    return nil unless rows

    kinds = rows.map { |r| r["kind"] }.uniq
    # Only dialogue: names, books and messages are translated as before.
    return nil unless kinds.size == 1 && (kinds.first == "npc-line" || kinds.first.start_with?("player"))

    line = Line.new(kind: kinds.first)
    if line.npc?
      speakers = rows.map { |r| speaker_of(r) }
      ids = speakers.map { |s| s&.id }.uniq
      line.speaker = speakers.first if ids.size == 1 && ids.first
      sexes = speakers.map { |s| s&.sex }.uniq
      line.sex = sexes.first if sexes.size == 1
      if rows.size == 1
        line.prev = rows.first["prev"]
        line.next = rows.first["next"]
      end
      line.sheet = sheet(line.speaker.id) if line.speaker
    end
    line
  end

  private

  def load_tables
    @rows = Hash.new { |h, k| h[k] = [] }
    @voice_owners = Hash.new { |h, k| h[k] = {} }
    files.reject { |p| p == @overrides_path }.each do |path|
      File.foreach(path) do |json|
        row = JSON.parse(json)
        next if row["text"].to_s.strip.empty?

        @rows[row["text"].strip] << row
        Array(row.dig("speaker", "npc")).each do |npc|
          @voice_owners[npc["voice"]][npc["edid"]] = npc if npc["voice"] && npc["edid"]
        end
      end
    end
    @rows = @rows.to_h
    @voice_owners = @voice_owners.to_h
    @row_count = @rows.size
  end

  def load_overrides
    @overrides = {}
    return unless File.file?(@overrides_path)

    File.foreach(@overrides_path) do |json|
      row = JSON.parse(json)
      @overrides[row["source"].strip] = row["target"] unless row["target"].to_s.strip.empty?
    end
    @override_count = @overrides.size
  end

  # One NPC named by the conditions, or the voice type when that is all there is.
  def speaker_of(row)
    who = row["speaker"] || {}
    npcs = Array(who["npc"])
    if npcs.size == 1 && npcs.first["edid"]
      n = npcs.first
      return Speaker.new(id: n["edid"], name: n["name"] || n["edid"], sex: n["female"] ? "female" : "male", voice: n["voice"])
    end

    voices = Array(who["voice_type"])
    if npcs.empty? && voices.size == 1
      owners = (@voice_owners[voices.first] || {}).values
      sexes = owners.map { |n| n["female"] ? "female" : "male" }.uniq
      sex = sexes.size == 1 ? sexes.first : voice_sex_by_name(voices.first)
      # The NPC that has this voice, when only one does (a follower's own voice type).
      if owners.size == 1
        n = owners.first
        return Speaker.new(id: n["edid"], name: n["name"] || n["edid"], sex: sex, voice: voices.first)
      end
      return Speaker.new(id: nil, name: nil, sex: sex, voice: voices.first)
    end

    sex = who["sex"]
    sex ? Speaker.new(id: nil, sex: sex) : nil
  end

  def voice_sex_by_name(voice)
    return "female" if voice.to_s.start_with?("Female")
    return "male" if voice.to_s.start_with?("Male")

    nil
  end

  def sheet(id)
    path = File.join(@characters_dir, "#{id}.md")
    File.file?(path) ? File.read(path).strip : nil
  end
end
