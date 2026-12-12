# frozen_string_literal: true

# Minimal reader for Skyrim SE plugins (.esp/.esm/.esl): records, subrecords,
# and the dialogue context of each string (who says it, to whom, around what).
# Only what the translation context needs; no writing.
require 'zlib'

module Esp
  # Condition functions (CTDA) used to find the speaker.
  GET_IS_SEX = 70
  GET_IN_FACTION = 71
  GET_IS_ID = 72
  GET_IS_VOICE_TYPE = 426
  FUNCTIONS = { GET_IS_SEX => 'GetIsSex', GET_IN_FACTION => 'GetInFaction', GET_IS_ID => 'GetIsID',
                GET_IS_VOICE_TYPE => 'GetIsVoiceType' }.freeze

  Record = Struct.new(:sig, :formid, :flags, :subs, :group_label, :group_type, keyword_init: true) do
    def first(name) = subs.find { |s, _| s == name }&.last
    def all(name) = subs.select { |s, _| s == name }.map(&:last)
    def edid = cstr(first('EDID'))
    def cstr(data) = data && data.sub(/\0+\z/, '').force_encoding('UTF-8').then { |s| s.valid_encoding? ? s : s.force_encoding('Windows-1252').encode('UTF-8') }
  end

  class Plugin
    attr_reader :path, :masters, :records, :localized

    # only: record types to keep (top-level groups of other types are skipped).
    def initialize(path, only: nil)
      @path = path
      @only = only
      @buf = File.binread(path)
      @records = []
      header = read_records(0, @buf.bytesize, nil, nil).first
      @masters = header.all('MAST').map { |m| m.sub(/\0+\z/, '') }
      @localized = (header.flags & 0x80) != 0
    end

    # The full formid (with this plugin's load index replaced by a name) for global lookups.
    def global(formid)
      index = formid >> 24
      owner = index < @masters.size ? @masters[index] : File.basename(@path)
      [owner.downcase, formid & 0xFFFFFF]
    end

    private

    def read_records(off, stop, label, type)
      out = []
      while off < stop
        sig = @buf.byteslice(off, 4)
        size = @buf.byteslice(off + 4, 4).unpack1('V')
        if sig == 'GRUP'
          glabel = @buf.byteslice(off + 8, 4).unpack1('V')
          gtype = @buf.byteslice(off + 12, 4).unpack1('l<')
          wanted = !@only || gtype != 0 || @only.include?([glabel].pack('V'))
          read_records(off + 24, off + size, glabel, gtype) if wanted
          off += size
          next
        end
        flags, formid = @buf.byteslice(off + 8, 8).unpack('VV')
        data = @buf.byteslice(off + 24, size)
        data = Zlib::Inflate.inflate(data.byteslice(4..)) if (flags & 0x40000) != 0
        rec = Record.new(sig: sig, formid: formid, flags: flags, subs: subrecords(data), group_label: label, group_type: type)
        out << rec
        @records << rec unless sig == 'TES4'
        off += 24 + size
      end
      out
    end

    def subrecords(data)
      subs = []
      o = 0
      big = nil
      while o < data.bytesize
        name = data.byteslice(o, 4)
        size = data.byteslice(o + 4, 2).unpack1('v')
        if name == 'XXXX'
          big = data.byteslice(o + 6, 4).unpack1('V')
          o += 6 + size
          next
        end
        size = big if big
        big = nil
        subs << [name, data.byteslice(o + 6, size)]
        o += 6 + size
      end
      subs
    end
  end

  # One CTDA condition: function, parameter, comparison, and who it runs on.
  Condition = Struct.new(:function, :param, :value, :op, :run_on, keyword_init: true)

  def self.condition(data)
    type = data.getbyte(0)
    function = data.byteslice(8, 2).unpack1('v')
    Condition.new(function: function, param: data.byteslice(12, 4).unpack1('V'),
                  value: data.byteslice(4, 4).unpack1('e'), op: type >> 5,
                  run_on: data.byteslice(20, 4).unpack1('V'))
  end
end
