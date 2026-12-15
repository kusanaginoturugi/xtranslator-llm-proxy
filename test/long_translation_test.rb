# frozen_string_literal: true

require "json"
require "minitest/autorun"
require "stringio"
require "tmpdir"

TEST_DIR = Dir.mktmpdir("llama-openai-proxy-test")
ENV["XTRANSLATOR_DICTIONARY"] = File.join(TEST_DIR, "dictionary.jsonl")
ENV["XTRANSLATOR_SESSION"] = ""
ENV["XTRANSLATOR_CACHE"] = File.join(TEST_DIR, "cache.jsonl")
ENV["XTRANSLATOR_WARMUP"] = "0"
ENV["XTRANSLATOR_HUD_STATUS"] = ""
ENV["XTRANSLATOR_HUD_MESSAGE"] = ""
File.write(ENV["XTRANSLATOR_DICTIONARY"], [
  { source: "Sun's Dawn", target: "薄明の月" },
  { source: "Sithis", target: "シシス" },
  { source: "White", target: "ホワイト" },
  { source: "Gold", target: "ゴールド" }
].map { |row| JSON.dump(row) }.join("\n") + "\n")
require_relative "../llama-openai-proxy"

Minitest.after_run { FileUtils.remove_entry(TEST_DIR) }

class LongTranslationTest < Minitest::Test
  def setup
    @calls = 0
    @chunk_lengths = []
    @upstream_texts = []
    @upstream = lambda do |text|
      text.split("\n", -1).map { |line| "#{line.scan(/\[\[TERM_\d+\]\]/).join}訳文" }.join("\n")
    end
  end

  def upstream_chat(_model, prompt, _max_tokens)
    @calls += 1
    source = prompt.split("Please translate the following English text into Japanese:\n\n\n", 2).last
    @chunk_lengths << source.length
    @upstream_texts << source
    output = @upstream.call(source)
    Struct.new(:code, :body).new("200", JSON.dump(choices: [{ message: { content: output } }]))
  end

  def test_repeated_terms_keep_their_positions
    source = "Sun's Dawn and Sun's Dawn\n<img src='x'> Sun's Dawn"
    protected, markers = protect_terms(source)

    assert_equal "[[TERM_1]] and [[TERM_1]]\n<img src='x'> [[TERM_1]]", protected
    assert_equal({ "[[TERM_1]]" => "薄明の月" }, markers)
    assert_equal ["Keep every numbered marker on its original line and in its original order."],
                 marker_problems("[[TERM_1]] and [[TERM_1]]\n訳文", protected)
  end

  def test_hyphenated_words_do_not_match_single_word_terms
    assert_empty DICTIONARY.match_terms("White-Gold Concordat")
    assert_equal ["White", "Gold"], DICTIONARY.match_terms("White and Gold").map { |term| term[:source] }
  end

  def test_dictionary_ignores_unresolved_glossary_markers
    path = File.join(TEST_DIR, "polluted.jsonl")
    File.write(path, [
      { source: "Sithis", target: "[[TERM_1]]" },
      { source: "Ravenscar Hollow Cage Key", target: "レイヴンスカー・ホロウ [[TERM_1]]" },
      { source: "Lorkhan", target: "ロルカーン" }
    ].map { |row| JSON.dump(row) }.join("\n") + "\n")
    dictionary = Dictionary.new(snapshot: path)

    assert_nil dictionary.lookup("Sithis")
    assert_nil dictionary.lookup("Ravenscar Hollow Cage Key")
    assert_equal "ロルカーン", dictionary.lookup("Lorkhan")
    assert_equal 1, dictionary.memory_size
  end

  def test_short_tagged_book_uses_fragment_translation
    source = "[pagebreak]<L_F><p align=\"center\"><L_F>SITHIS<L_F></p><L_F><p align=\"left\"><L_F>Sithis began the house.<L_F></p>"

    output, label = translate(source)

    assert_match(/tagged/, label)
    assert_equal source.scan(/<[^<>]+>/), output.scan(/<[^<>]+>/)
    assert_includes output, "シシス"
    refute_includes output, "[[TERM_1]]"
  end

  def test_unresolved_marker_is_a_validation_problem
    assert_includes problems_in("[[TERM_1]]の訳", "Sithis of the house", []), "Remove unresolved glossary markers."
  end

  def test_plain_prompt_does_not_suggest_term_markers
    plain = build_prompt("The Emperor left Ionith.", [], [])
    locked = build_prompt("[[TERM_1]] left Ionith.", [], [], [], { "[[TERM_1]]" => "皇帝" })

    refute_includes plain, "[[TERM_1]]"
    assert_includes locked, "Keep numbered markers"
  end

  def test_long_book_preserves_lines_pagebreaks_and_terms
    paragraph = ("The legion marched across the province. " * 24).strip
    source = (["[pagebreak]", "<p align=\"left\">", "Sun's Dawn #{paragraph}", ""] +
              Array.new(13, paragraph) + ["[pagebreak]", "</p>"]).join("\n")

    progress = { done: 0, total: source.split("\n", -1).length }
    output, label = translate(source, progress: progress)

    assert_equal source.split("\n", -1).length, output.split("\n", -1).length
    assert_equal 2, output.scan("[pagebreak]").length
    assert_includes output, "薄明の月"
    assert_includes output, "<p align=\"left\">"
    assert_operator @calls, :>, 1
    assert @chunk_lengths.all? { |length| length <= CHUNK_MAX_CHARS }
    assert_match(/chunked/, label)
    assert_operator progress[:done], :>, 0

    calls = @calls
    assert_equal output, translate(source).first
    assert_equal calls, @calls
  end

  def test_invalid_chunk_is_not_cached_and_keeps_source
    paragraph = "Sun's Dawn " + ("The army crossed the pass. " * 100)
    @upstream = ->(_text) { "訳文" }

    output, label = translate(paragraph)

    first_piece = split_long_line(paragraph, CHUNK_MAX_CHARS).first
    assert_equal paragraph, split_long_line(paragraph, CHUNK_MAX_CHARS).join
    assert @chunk_lengths.all? { |length| length <= CHUNK_MAX_CHARS }
    assert output.start_with?(first_piece)
    assert_match(/problems/, label)
    assert_operator @calls, :>=, RETRIES + 1
    assert_nil CACHE[MODEL, first_piece]
  end

  def test_book_with_inline_line_break_tags_translates_text_only
    paragraph = "The explorer traveled through Skyrim and wrote down every adventure. " * 5
    book = "[pagebreak]<L_F><p align=\"center\"><L_F>Book Title<L_F></p><L_F>" +
           Array.new(8, "<p align=\"left\">#{paragraph}<L_F><i>Another journey begins.</i></p><L_F>").join
    source = [book, book.sub("Book Title", "Second Book")].join("\n")

    output, label = translate(source)

    assert_match(/tagged/, label)
    assert_equal source.split("\n", -1).length, output.split("\n", -1).length
    assert_equal source.scan(/<[^<>]+>/), output.scan(/<[^<>]+>/)
    assert_equal 2, output.scan("[pagebreak]").length
    assert_includes output, "訳文"
    refute_equal source, output
    assert @upstream_texts.all? { |text| !text.include?("<") && !text.include?("[pagebreak]") }
  end

  def test_mixed_book_preserves_existing_japanese_lines
    japanese = "皇帝ウリエル6世は帝都へ戻った。4E 201 に記録された。"
    english = "When Uriel VI fell off a horse, Morihatha took the imperial tiara."
    source = "<p align=\"left\">\n#{japanese}\n\n#{english}\n</p>"

    output, label = translate(source)

    assert_match(/mixed chunked/, label)
    assert_equal japanese, output.split("\n")[1]
    assert_equal source.split("\n", -1).length, output.split("\n", -1).length
    assert_includes output, "訳文"
    refute @upstream_texts.any? { |text| japanese_text?(text) }
  end

  def test_ambiguous_mixed_line_is_kept_for_review
    mixed = "皇帝は the army crossed the mountains and returned to Ionith."
    source = "#{mixed}\nThe fleet returned safely to Black Harbor."

    output, label = translate(source)

    assert_equal mixed, output.split("\n").first
    assert_match(/problems/, label)
    refute @upstream_texts.any? { |text| japanese_text?(text) }
  end

  def test_mixed_book_retries_short_headings_separately
    @upstream = ->(text) { text.include?("\n") ? "訳文" : "#{text.scan(/\[\[TERM_\d+\]\]/).join}訳文" }
    source = "既訳の本文。\nA Brief History\nof the Empire\nPart Four"

    output, label = translate(source)

    assert_equal ["既訳の本文。", "訳文", "訳文", "訳文"], output.split("\n")
    assert_match(/mixed chunked/, label)
    refute_match(/problems/, label)
    refute @upstream_texts.any? { |text| japanese_text?(text) }
  end

  def test_japanese_fragment_with_latin_name_is_not_translated
    source = "<L_F>皇帝は Imperial City に帰還した。<L_F>The fleet returned safely."

    output, label = translate(source)

    assert_match(/tagged/, label)
    assert_includes output, "皇帝は Imperial City に帰還した。"
    assert_equal source.scan(/<[^<>]+>/), output.scan(/<[^<>]+>/)
    refute @upstream_texts.any? { |text| japanese_text?(text) }
  end

  def test_tagged_fragment_with_english_prose_is_flagged_and_preserved
    mixed = "既訳。 The army crossed the mountains and returned to Ionith."
    source = "<L_F>#{mixed}<L_F>The fleet returned safely."

    output, label = translate(source)

    assert_includes output, mixed
    assert_match(/problems/, label)
    refute @upstream_texts.any? { |text| japanese_text?(text) }
  end

  def test_failed_term_markers_fall_back_to_plain_translation
    source = "Sun's Dawn begins a long journey through the northern mountains."
    @upstream = lambda do |text|
      text.include?("[[TERM_1]]") ? "訳文" : "薄明の月の旅が始まる"
    end

    output, problems, = translate_piece(MODEL, source)

    assert_equal "薄明の月の旅が始まる", output
    assert_equal 0, problems
    assert_operator @calls, :>=, RETRIES + 2
  end

  def test_keepalive_updates_hud_more_than_once
    original_keepalive = KEEPALIVE
    original_hud_status = HUD_STATUS
    Object.send(:remove_const, :KEEPALIVE)
    Object.const_set(:KEEPALIVE, 0.01)
    Object.send(:remove_const, :HUD_STATUS)
    Object.const_set(:HUD_STATUS, "/bin/true")

    define_singleton_method(:translate) do |_source, progress: nil|
      sleep 0.04
      ["訳文", "model"]
    end
    define_singleton_method(:hud_status) do |action, text = nil|
      (@hud_calls ||= []) << [action, text]
    end
    define_singleton_method(:hud_notice) { |_text| }

    socket = StringIO.new
    result = translate_keeping_alive(socket, "a" * (CHUNK_MAX_CHARS + 1)) { }

    assert_equal ["訳文", "model"], result
    assert_operator @hud_calls.count { |action, _| action == "set" }, :>=, 2
    assert_includes socket.string, STREAM_HEAD
  ensure
    Object.send(:remove_const, :KEEPALIVE)
    Object.const_set(:KEEPALIVE, original_keepalive)
    Object.send(:remove_const, :HUD_STATUS)
    Object.const_set(:HUD_STATUS, original_hud_status)
  end
end
