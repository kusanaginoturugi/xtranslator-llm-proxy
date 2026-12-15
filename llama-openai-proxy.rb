#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "json"
require "net/http"
require "socket"
require "time"
require "uri"
require_relative "lib/dictionary"

BRIEF_LOG = !!(ARGV.delete("--brief") || ARGV.delete("-b"))
DUMP_PATH = (i = ARGV.index("--dump")) ? ARGV.slice!(i, 2)[1] : ENV["XTRANSLATOR_DUMP"]

def env(key, default) = ENV.fetch("XTRANSLATOR_#{key}", default)

LISTEN_HOST = env("LISTEN_HOST", "127.0.0.1")
LISTEN_PORT = env("LISTEN_PORT", "8091").to_i
UPSTREAM = URI(env("UPSTREAM", "http://127.0.0.1:8080/v1/chat/completions"))
UPSTREAM_API_KEY = env("UPSTREAM_API_KEY", "")
UPSTREAM_DISABLE_THINKING = env("UPSTREAM_DISABLE_THINKING", "0") == "1"
MODEL = env("MODEL", "gemma-4-12b-it-qat-imatrix")
SHORT_MODEL = env("SHORT_MODEL", "")
SHORT_MODEL_MAX_LINES = env("SHORT_MODEL_MAX_LINES", "2").to_i
SHORT_MODEL_MAX_CHARS = env("SHORT_MODEL_MAX_CHARS", "160").to_i
TEMPERATURE = env("TEMPERATURE", "0").to_f
UPSTREAM_TIMEOUT = env("UPSTREAM_TIMEOUT", "30").to_f
RETRIES = env("RETRIES", "1").to_i
# xTranslator (Delphi REST) は約 20 秒で接続を切る。この秒数に収まりそうなときだけ再試行する
CLIENT_BUDGET = env("CLIENT_BUDGET", "18").to_f
WARMUP = env("WARMUP", "1") != "0"
# 訳がこの秒数で終わらなければ先にヘッダーを返し、同じ間隔で空白を流して接続を保つ。0 で無効
KEEPALIVE = env("KEEPALIVE", "0").to_f

DICTIONARY_PATH = File.expand_path(env("DICTIONARY", "~/.local/share/llama-openai-proxy/dictionary.jsonl"))
SESSION_PATH = env("SESSION", File.expand_path("~/.local/share/llama-openai-proxy/session.jsonl"))
GAME_TITLE = env("GAME_TITLE", "The Elder Scrolls V: Skyrim")
GLOSSARY_PREPEND = env("GLOSSARY_PREPEND", File.join(__dir__, "xtranslator-glossary.local.tsv"))
GLOSSARY_LIMIT = env("GLOSSARY_LIMIT", "40").to_i
EXAMPLE_LIMIT = env("EXAMPLE_LIMIT", "3").to_i
SESSION_EXAMPLE_LIMIT = env("SESSION_EXAMPLE_LIMIT", "2").to_i
CACHE_PATH = env("CACHE", File.expand_path("~/.cache/llama-openai-proxy/translations.jsonl"))
PROMPT_VERSION = "4"
CHUNK_MAX_CHARS = env("CHUNK_MAX_CHARS", "2000").to_i
HUD_STATUS = env("HUD_STATUS", File.expand_path("~/.local/bin/hud-status"))
HUD_MESSAGE = env("HUD_MESSAGE", File.expand_path("~/.local/bin/hud"))

DICTIONARY = Dictionary.new(
  snapshot: DICTIONARY_PATH,
  local_paths: GLOSSARY_PREPEND.split(":").map { |path| File.expand_path(path) },
  session: SESSION_PATH.empty? ? nil : File.expand_path(SESSION_PATH)
)

# ---- xTranslator request ----

def source_text_from(content)
  content.to_s.split(/\r?\n/, 2)[1].to_s
end

def user_message_from(payload)
  messages = payload["messages"]
  return nil unless messages.is_a?(Array)

  messages.find { |m| m.is_a?(Hash) && m["role"] == "user" && m["content"].is_a?(String) }
end

def model_for_source_text(source_text)
  return MODEL if SHORT_MODEL.empty?

  lines = source_text.to_s.split(/\r?\n/, -1)
  compact_text = source_text.to_s.gsub(/\s+/, "")
  return SHORT_MODEL if lines.length <= SHORT_MODEL_MAX_LINES && compact_text.length <= SHORT_MODEL_MAX_CHARS

  MODEL
end

def completion_response(content, model, finish_reason = "stop")
  JSON.dump(
    choices: [
      {
        finish_reason: finish_reason,
        index: 0,
        message: {
          role: "assistant",
          content: content
        }
      }
    ],
    object: "chat.completion",
    model: model
  )
end

# ---- cache ----

# 検証を通った LLM 訳だけを JSONL に追記して再利用する。
class TranslationCache
  def initialize(path)
    @path = path
    @entries = {}
    return if path.to_s.empty? || !File.file?(path)

    File.foreach(path, chomp: true) do |line|
      row = JSON.parse(line)
      @entries[row["key"]] = row["text"]
    rescue JSON::ParserError
      next
    end
  end

  def key(model, text) = [PROMPT_VERSION, model, text].join("\t")

  def [](model, text) = @entries[key(model, text)]

  def store(model, text, translated)
    return if @path.to_s.empty?

    k = key(model, text)
    @entries[k] = translated
    FileUtils.mkdir_p(File.dirname(@path))
    File.open(@path, "a") { |f| f.puts JSON.dump(key: k, text: translated) }
  end

  def size = @entries.size
end

CACHE = TranslationCache.new(CACHE_PATH)

# ---- prompt ----

def build_prompt(text, terms, examples, problems = [], protected_terms = {})
  sections = []
  sections << <<~RULES.chomp
    You are a professional English (en) to Japanese (ja) translator for the video game #{GAME_TITLE}.
    Your goal is to accurately convey the meaning and nuances of the original English text while adhering to Japanese grammar, vocabulary, and the style of the official Japanese localization.
    Produce only the Japanese translation, without any additional explanations or commentary.
    Keep exactly the same number of lines as the source text.
    Keep angle-bracket placeholders such as <mag>, <dur> and <Alias=Player> exactly as they are.
    Keep [pagebreak] markers exactly as they are.
    For titles, spell names, effect names, item names, and noun phrases, output a Japanese noun phrase, not a full sentence.
  RULES

  if protected_terms.any?
    sections << "Keep numbered markers such as [[TERM_1]] exactly as they are, in the same line and order. They will be replaced with the glossary translations after your response."
  end

  unless terms.empty?
    sections << "Glossary. Always use these exact Japanese terms:\n" +
                terms.map { |t| "#{t[:source]} = #{t[:target]}" }.join("\n")
  end

  unless protected_terms.empty?
    sections << "Fixed terms (keep the marker in your output):\n" +
                protected_terms.map { |marker, target| "#{marker} = #{target}" }.join("\n")
  end

  unless examples.empty?
    sections << "Reference translations of similar lines (official localization and earlier translations). Follow their wording:\n" +
                examples.map { |s, t| "English: #{s}\nJapanese: #{t}" }.join("\n\n")
  end

  unless problems.empty?
    sections << "Your previous translation had these problems. Fix them:\n" + problems.map { |p| "- #{p}" }.join("\n")
  end

  sections << "Please translate the following English text into Japanese:\n\n\n#{text}"
  sections.join("\n\n")
end

# ---- response cleanup (旧実装から継承) ----

def strip_model_markup(text)
  text
    .lines
    .reject { |line| line.match?(/\A\s*```/) }
    .reject { |line| line.include?("=>") }
    .join
    .gsub(/(?m)^\s*[-*•]\s+/, "")
    .gsub(/(?m)^\s*\d+[.)]\s+/, "")
    .gsub(/(?m)^\s*<\d+>\s+/, "")
    .gsub(/\*\*([^*\r\n]+)\*\*/, "\\1")
    .gsub(/__([^_\r\n]+)__/, "\\1")
    .gsub(/`([^`\r\n]+)`/, "\\1")
    .sub(/\A\s*(?:Japanese|日本語|翻訳|訳文)\s*[:：]\s*/, "")
    .sub(/\r?\n+\z/, "")
end

def angle_tags(text)
  text.to_s.scan(/<[^<>\r\n]+>/)
end

def strip_unseen_angle_tags(text, source_text)
  source_lines = source_text.to_s.split(/\r?\n/, -1)
  output_lines = text.to_s.split(/\r?\n/, -1)

  if source_lines.length == output_lines.length
    return output_lines.each_with_index.map do |line, index|
      allowed = angle_tags(source_lines[index]).uniq
      line.gsub(/<[^<>\r\n]+>/) { |tag| allowed.include?(tag) ? tag : "" }
    end.join("\n")
  end

  allowed = angle_tags(source_text).uniq
  text.gsub(/<[^<>\r\n]+>/) { |tag| allowed.include?(tag) ? tag : "" }
end

def enforce_source_line_count(text, source_text)
  source_lines = source_text.to_s.split(/\r?\n/, -1)
  output_lines = text.to_s.split(/\r?\n/, -1)
  return text if source_lines.length == output_lines.length

  compact_lines = output_lines.map(&:strip).reject(&:empty?)
  return compact_lines.join if source_lines.length == 1
  return compact_lines.join("\n") if source_lines.length == compact_lines.length

  text
end

def strip_added_terminal_periods(text, source_text)
  source_lines = source_text.to_s.split(/\r?\n/, -1)
  output_lines = text.to_s.split(/\r?\n/, -1)
  return text unless source_lines.length == output_lines.length

  output_lines.each_with_index.map do |line, index|
    source_line = source_lines[index].rstrip
    next line if source_line.match?(/[.。]\z/)

    line.sub(/[.。]\z/, "")
  end.join("\n")
end

def sanitize(content, source_text)
  content = strip_model_markup(content.to_s)
  content = strip_unseen_angle_tags(content, source_text)
  content = enforce_source_line_count(content, source_text)
  strip_added_terminal_periods(content, source_text)
end

# ---- validation ----

def normalize_ja(text) = text.to_s.gsub(/[\s・=＝]/, "")

def problems_in(output, source_text, terms)
  problems = []
  problems << "Remove unresolved glossary markers." if output.match?(/\[\[TERM_\d+\]\]/)
  source_lines = source_text.split(/\r?\n/, -1)
  output_lines = output.split(/\r?\n/, -1)
  problems << "The source has #{source_lines.length} lines but the translation has #{output_lines.length} lines." if source_lines.length != output_lines.length

  missing_tags = angle_tags(source_text).tally.select { |tag, n| output.scan(tag).length < n }.keys
  problems << "Keep these placeholders: #{missing_tags.join(' ')}" unless missing_tags.empty?
  if source_lines.length == output_lines.length && source_lines.each_index.any? do |i|
       angle_tags(source_lines[i]).tally != angle_tags(output_lines[i]).tally
     end
    problems << "Keep angle-bracket tags on their original lines."
  end
  source_pagebreaks = source_lines.map { |line| line.scan("[pagebreak]").length }
  output_pagebreaks = output_lines.map { |line| line.scan("[pagebreak]").length }
  problems << "Keep all [pagebreak] markers on their original lines." if source_pagebreaks != output_pagebreaks

  terms.each do |t|
    next if normalize_ja(output).include?(normalize_ja(t[:target]))

    problems << "Translate \"#{t[:source]}\" as \"#{t[:target]}\"."
  end

  # タグ (<...>) と本のページ区切りなど ([pagebreak]) の中の英字は数えない
  plain = output.gsub(/<[^<>]*>|\[[^\[\]]*\]/, "")
  if Dictionary.words(Dictionary.mask_tags(source_text)).length >= 3 &&
     plain.scan(/[A-Za-z]/).length > plain.gsub(/\s/, "").length / 2
    problems << "The text was not translated into Japanese."
  else
    # 訳文に混ざった小文字始まりのラテン文字の単語（"wielderに", "voluntadで"）。固有名詞は大文字なので対象外
    leaked = plain.scan(/(?<![\p{Latin}\d%])\p{Ll}[\p{Latin}']{2,}(?![\p{Latin}])/).uniq
    problems << "These words are not Japanese. Translate them: #{leaked.join(', ')}" unless leaked.empty?
  end

  problems
end

def protect_terms(text)
  hits = DICTIONARY.term_occurrences(text, limit: GLOSSARY_LIMIT)
  markers = {}
  by_source = {}
  protected = +""
  offset = 0

  hits.each do |hit|
    entry = hit[:entry]
    key = Dictionary.term_key(entry[:source])
    marker = by_source[key] ||= "[[TERM_#{by_source.length + 1}]]"
    markers[marker] = entry[:target]
    protected << text[offset...hit[:start]] << marker
    offset = hit[:finish]
  end

  protected << text[offset..]
  [protected, markers]
end

def marker_problems(output, source_text)
  expected = source_text.split("\n", -1).map { |line| line.scan(/\[\[TERM_\d+\]\]/) }
  actual = output.split("\n", -1).map { |line| line.scan(/\[\[TERM_\d+\]\]/) }
  return [] if expected == actual

  ["Keep every numbered marker on its original line and in its original order."]
end

# ---- upstream ----

class UpstreamError < StandardError
  attr_reader :status, :body

  def initialize(status, body)
    @status = status
    @body = body
    super("upstream #{status}: #{body.to_s[0, 200]}")
  end
end

def upstream_chat(model, prompt, max_tokens)
  post = Net::HTTP::Post.new(UPSTREAM)
  post["Content-Type"] = "application/json"
  post["Accept"] = "application/json"
  post["Authorization"] = "Bearer #{UPSTREAM_API_KEY}" unless UPSTREAM_API_KEY.empty?
  payload = {
    model: model,
    messages: [{ role: "user", content: prompt }],
    temperature: TEMPERATURE,
    max_tokens: max_tokens,
    stream: false
  }
  payload[:chat_template_kwargs] = { enable_thinking: false } if UPSTREAM_DISABLE_THINKING
  post.body = JSON.dump(payload)

  Net::HTTP.start(UPSTREAM.host, UPSTREAM.port, use_ssl: UPSTREAM.scheme == "https") do |http|
    if UPSTREAM_TIMEOUT.positive?
      # 長文は生成に時間がかかるので、最悪 25 tok/s として read timeout を延ばす
      http.open_timeout = UPSTREAM_TIMEOUT
      http.read_timeout = UPSTREAM_TIMEOUT + max_tokens / 25.0
    end

    http.request(post)
  end
end

# LLM で訳す。問題があれば指摘付きで再試行し、問題の少ない方を採る。
# 戻り値: [訳文, 残った問題]
def translate_with_llm(model, text, lock_terms: false)
  terms = DICTIONARY.match_terms(text, limit: GLOSSARY_LIMIT)
  prompt_text, markers = lock_terms ? protect_terms(text) : [text, {}]
  examples = DICTIONARY.similar_examples(text, limit: EXAMPLE_LIMIT, session_limit: SESSION_EXAMPLE_LIMIT)
  max_tokens = (prompt_text.length * 3).clamp(64, 8192)
  best = nil
  problems = []
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  (RETRIES + 1).times do |attempt|
    prompt = build_prompt(prompt_text, lock_terms ? [] : terms, examples, problems, markers)
    log_verbose("---- upstream prompt #{model} (attempt #{attempt + 1}) ----", prompt)

    response = upstream_chat(model, prompt, max_tokens)
    raise UpstreamError.new(response.code.to_i, response.body) unless response.code.to_i == 200

    content = JSON.parse(response.body).dig("choices", 0, "message", "content").to_s
    output = sanitize(content, prompt_text)
    problems = marker_problems(output, prompt_text)
    output = markers.reduce(output) { |translated, (marker, target)| translated.gsub(marker, target) }
    problems.concat(problems_in(output, text, terms))
    log_verbose("---- llama.cpp output (attempt #{attempt + 1}) ----", content, "problems: #{problems.inspect}")

    best = [output, problems] if best.nil? || problems.length < best[1].length
    break if problems.empty?

    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    if !lock_terms && elapsed * (attempt + 2) / (attempt + 1) > CLIENT_BUDGET
      log_verbose("skip retry: #{elapsed.round(1)}s elapsed, budget #{CLIENT_BUDGET}s")
      break
    end
  end

  best
end

def translate_chunked(model, lines, resolved, progress: nil)
  problems_count = 0
  translated_count = 0
  cache_hits = 0
  index = 0

  while index < lines.length
    if resolved[index]
      index += 1
      next
    end

    indices = []
    size = 0
    while index < lines.length && !resolved[index]
      additional = lines[index].length + (indices.empty? ? 0 : 1)
      break if !indices.empty? && size + additional > CHUNK_MAX_CHARS

      indices << index
      size += additional
      index += 1
    end

    source = indices.map { |i| lines[i] }.join("\n")
    pieces = indices.length == 1 ? split_long_line(source, CHUNK_MAX_CHARS) : [source]
    outputs = pieces.map do |piece|
      output, count, hit = translate_piece(model, piece)
      problems_count += count
      cache_hits += 1 if hit
      translated_count += 1
      output
    end
    output = outputs.join

    translated = output.split("\n", -1)
    if translated.length != indices.length
      problems_count += 1
      translated = indices.map { |i| lines[i] }
    end
    indices.each_with_index { |line_index, i| resolved[line_index] = translated[i] }
    progress[:done] = indices.last + 1 if progress
  end

  label = cache_hits == translated_count ? "cache" : model
  label += " (#{problems_count} problems)" if problems_count.positive?
  [resolved.join("\n"), "chunked #{label}"]
end

def translatable_fragment?(text)
  text.match?(/[A-Za-z]/) &&
    !japanese_text?(text) &&
    !text.match?(/\A<[^<>]+>\z/) &&
    !text.strip.match?(/\A\[pagebreak\]\z/i)
end

def japanese_text?(text)
  text.match?(/[\p{Hiragana}\p{Katakana}\p{Han}]/)
end

def english_text?(text)
  text.gsub(/<[^<>]*>|\[pagebreak\]/i, " ").match?(/[A-Za-z]{2,}/)
end

def mixed_prose?(text)
  return false unless japanese_text?(text)

  plain = text.gsub(/<[^<>]*>|\[pagebreak\]/i, " ")
  Dictionary.words(plain).count { |word| word.match?(/[a-z]{2}/i) } >= 5
end

def translate_mixed(model, lines, progress: nil)
  review_count = 0
  resolved = lines.map do |line|
    if japanese_text?(line)
      review_count += 1 if mixed_prose?(line)
      line
    elsif !english_text?(line)
      line
    else
      DICTIONARY.lookup(line)
    end
  end

  return [lines.join("\n"), "Japanese unchanged"] if resolved.all?

  _output, label = translate_chunked(model, lines, resolved, progress: progress)
  lines.each_index do |i|
    next if japanese_text?(lines[i]) || !english_text?(lines[i])
    next unless resolved[i] == lines[i] && lines[i].length <= 160

    resolved[i], = translate_piece(model, lines[i])
  end
  remaining = lines.each_index.count do |i|
    !japanese_text?(lines[i]) && english_text?(lines[i]) && resolved[i] == lines[i]
  end
  label = label.sub(/ \(\d+ problems\)\z/, "")
  label += " (#{remaining + review_count} problems)" if remaining + review_count > 0
  progress[:done] = lines.length if progress
  [resolved.join("\n"), "mixed #{label}"]
end

def tagged_fragments(text)
  text.split(/(<[^<>]+>|\[pagebreak\])/i)
end

def translate_tagged(model, lines, resolved, progress: nil)
  problems_count = 0
  review_count = 0
  translated_count = 0
  cache_hits = 0
  progress[:unit] = "区間" if progress
  progress[:total] = lines.each_index.sum do |i|
    resolved[i] ? 0 : tagged_fragments(lines[i]).count { |part| translatable_fragment?(part) }
  end if progress

  lines.each_index do |i|
    next if resolved[i]

    parts = tagged_fragments(lines[i]).map do |part|
      review_count += 1 if mixed_prose?(part)
      next part unless translatable_fragment?(part)
      if (known = DICTIONARY.lookup(part))
        next known
      end

      pieces = split_long_line(part, CHUNK_MAX_CHARS)
      pieces.map do |piece|
        output, count, hit = translate_piece(model, piece)
        problems_count += count
        cache_hits += 1 if hit
        translated_count += 1
        output
      end.join
    ensure
      progress[:done] += 1 if progress && translatable_fragment?(part)
    end
    resolved[i] = parts.join
  end

  label = cache_hits == translated_count ? "cache" : model
  label += " (#{problems_count + review_count} problems)" if problems_count + review_count > 0
  [resolved.join("\n"), "tagged #{label}"]
end

def split_long_line(text, max_chars)
  pieces = []
  rest = text.dup
  while rest.length > max_chars
    cut = nil
    rest[0, max_chars].to_enum(:scan, /[ \t]+/).each do
      match = Regexp.last_match
      position = match.end(0)
      cut = position if position >= max_chars / 2 &&
                        rest[0...position].count("<") == rest[0...position].count(">")
    end
    cut ||= max_chars
    if rest[0...cut].count("<") != rest[0...cut].count(">")
      closing = rest.index(">", cut)
      cut = closing + 1 if closing
    end
    pieces << rest.slice!(0, cut)
  end
  pieces << rest unless rest.empty?
  pieces
end

def translate_piece(model, source)
  cached = CACHE[model, source]
  return [cached, 0, true] if cached

  output, problems = translate_with_llm(model, source, lock_terms: true)
  if problems.any? && angle_tags(source).empty? && !source.include?("[pagebreak]")
    fallback, fallback_problems = translate_with_llm(model, source)
    output, problems = fallback, fallback_problems if fallback_problems.length < problems.length
  end
  if problems.empty?
    CACHE.store(model, source, output)
    remember_lines(source, output)
    [output, 0, false]
  else
    [source, problems.length, false]
  end
end

# 検証を通った訳を 1 行ずつ作業中辞書へ。以降の用語・例文・完全一致に使われる。
def remember_lines(text, output)
  sources = text.split("\n", -1)
  targets = output.split("\n", -1)
  return unless sources.length == targets.length

  sources.zip(targets).each { |source, target| DICTIONARY.remember(source, target) }
end

# 1 リクエスト分を訳す。戻り値: [訳文, ログ用ラベル]
def translate(source_text, progress: nil)
  DICTIONARY.refresh!

  whole = DICTIONARY.lookup(source_text)
  return [whole, "glossary"] if whole

  lines = source_text.split(/\r?\n/, -1)
  if japanese_text?(source_text)
    model = model_for_source_text(source_text)
    if source_text.include?("<L_F>")
      return translate_tagged(model, lines, Array.new(lines.length), progress: progress)
    end
    return translate_mixed(model, lines, progress: progress)
  end

  resolved = lines.map { |line| line.strip.empty? ? line : DICTIONARY.lookup(line) }
  pending = lines.each_index.reject { |i| resolved[i] }
  return [resolved.join("\n"), "glossary"] if pending.empty?

  model = model_for_source_text(source_text)
  return translate_tagged(model, lines, resolved, progress: progress) if source_text.include?("<L_F>")
  if CHUNK_MAX_CHARS.positive? && source_text.length > CHUNK_MAX_CHARS
    lines.each_with_index do |line, i|
      resolved[i] = line if line.strip.match?(/\A(?:\[pagebreak\]|<[^<>]+>)\z/i)
    end
    return translate_chunked(model, lines, resolved, progress: progress)
  end

  partial = pending.length < lines.count { |line| !line.strip.empty? }
  text = partial ? pending.map { |i| lines[i] }.join("\n") : source_text

  if (cached = CACHE[model, text])
    output = cached
    label = "cache"
  else
    output, problems = translate_with_llm(model, text)
    output = text if output.match?(/\[\[TERM_\d+\]\]/)
    CACHE.store(model, text, output) if problems.empty?
    remember_lines(text, output) if problems.empty?
    label = problems.empty? ? model : "#{model} (#{problems.length} problems)"
  end

  return [output, label] unless partial

  translated = output.split(/\r?\n/, -1)
  if translated.length == pending.length
    pending.each_with_index { |line_index, i| resolved[line_index] = translated[i] }
    return [resolved.join("\n"), "glossary+#{label}"]
  end

  # 行数が合わなければ部分合成を諦めて全文を訳す
  output, = translate_with_llm(model, source_text)
  [output, model]
end

# ---- HTTP ----

def read_request(sock)
  head = +""
  head << sock.readpartial(1024) until head.include?("\r\n\r\n")
  header, rest = head.split("\r\n\r\n", 2)
  lines = header.lines.map(&:chomp)
  request_line = lines.shift
  headers = {}

  lines.each do |line|
    key, value = line.split(":", 2)
    headers[key.downcase] = value.to_s.strip if key
  end

  length = headers["content-length"].to_i
  body = rest.to_s
  body << sock.read(length - body.bytesize) while body.bytesize < length

  [request_line, headers, body.force_encoding(Encoding::UTF_8)]
end

STREAM_HEAD = "HTTP/1.1 200 OK\r\n" \
              "Content-Type: application/json; charset=utf-8\r\n" \
              "Transfer-Encoding: chunked\r\n" \
              "Connection: close\r\n\r\n"

def write_chunk(sock, bytes)
  sock.write "#{bytes.bytesize.to_s(16)}\r\n#{bytes}\r\n"
end

# ヘッダー送信後は status を変えられないので、本文を最後のチャンクとして送って閉じる
def write_response(sock, status, body, streaming: false)
  bytes = body.b
  if streaming
    write_chunk(sock, bytes)
    sock.write "0\r\n\r\n"
    return
  end

  reason = status == 200 ? "OK" : "Error"
  sock.write "HTTP/1.1 #{status} #{reason}\r\n"
  sock.write "Content-Type: application/json; charset=utf-8\r\n"
  sock.write "Content-Length: #{bytes.bytesize}\r\n"
  sock.write "Connection: close\r\n"
  sock.write "\r\n"
  sock.write bytes
end

def client_disconnected?(error)
  error.is_a?(Errno::EPIPE) || error.is_a?(Errno::ECONNRESET) || error.is_a?(IOError)
end

def upstream_timeout_error?(error)
  error.is_a?(Net::OpenTimeout) || error.is_a?(Net::ReadTimeout)
end

def hud_status(action, text = nil)
  return unless File.executable?(HUD_STATUS)

  args = [HUD_STATUS, action, "xtranslator"]
  args << text if text
  system(*args, out: File::NULL, err: File::NULL)
end

def hud_notice(text)
  return unless File.executable?(HUD_MESSAGE)

  system(HUD_MESSAGE, text, out: File::NULL, err: File::NULL)
end

def hud_progress(progress, started)
  elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to_i
  hud_status("set", "xTranslator 翻訳中 #{progress[:done]}/#{progress[:total]}#{progress.fetch(:unit, '行')} · #{elapsed}秒")
end

# xTranslator は約 20 秒で切断するので、長くかかる訳の間は空白 (JSON の前に置いても有効) を流す。
# ヘッダーを送ったら block を呼ぶ。切断されても訳は最後まで作ってキャッシュに入れる。
def translate_keeping_alive(sock, source_text)
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  progress = if CHUNK_MAX_CHARS.positive? && source_text.length > CHUNK_MAX_CHARS && File.executable?(HUD_STATUS)
               { done: 0, total: source_text.split("\n", -1).length }
             end
  hud_progress(progress, started) if progress

  unless KEEPALIVE.positive?
    result = translate(source_text, progress: progress)
    hud_notice(result[1].include?("problems") ? "xTranslator 翻訳完了・要確認" : "xTranslator 翻訳完了") if progress
    return result
  end

  worker = Thread.new { translate(source_text, progress: progress) }
  worker.report_on_exception = false
  streaming_started = false

  until worker.join(KEEPALIVE)
    hud_progress(progress, started) if progress
    begin
      unless streaming_started
        sock.write STREAM_HEAD
        yield
        warn "keepalive: streaming after #{(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(1)}s"
        streaming_started = true
      end
      write_chunk(sock, " ")
    rescue => e
      raise unless client_disconnected?(e)

      worker.join rescue nil
      raise
    end
  end

  result = worker.value
  hud_notice(result[1].include?("problems") ? "xTranslator 翻訳完了・要確認" : "xTranslator 翻訳完了") if progress
  result
rescue
  hud_notice("xTranslator 翻訳失敗") if progress
  raise
ensure
  hud_status("clear") if progress
end

# ---- logging ----

def log_verbose(*lines)
  return if BRIEF_LOG

  lines.each { |line| warn line }
end

def brief_style(text, code)
  return text unless $stderr.tty?

  "\e[#{code}m#{text}\e[0m"
end

def log_brief_translation(source_text, translated, model)
  return unless BRIEF_LOG

  warn brief_style("モデル: #{model}", "1;35")
  warn brief_style("ソース", "1;32")
  warn source_text
  warn brief_style("訳文", "1;36")
  warn translated
  warn brief_style("────────────────", "2")
end

def dump_request(request_line, headers, body)
  return if DUMP_PATH.to_s.empty?

  File.open(DUMP_PATH, "a") do |f|
    f.puts JSON.dump(time: Time.now.iso8601, request_line: request_line, headers: headers, body: body)
  end
end

# ---- main ----

if $PROGRAM_NAME == __FILE__
hud_status("clear")
if WARMUP
  Thread.new do
    upstream_chat(MODEL, "Translate into Japanese: Hello", 4)
    warn "warmup: #{MODEL} loaded"
  rescue => e
    warn "warmup failed: #{e.class}: #{e.message}"
  end
end

server = TCPServer.new(LISTEN_HOST, LISTEN_PORT)
warn "listening on http://#{LISTEN_HOST}:#{LISTEN_PORT}/v1/chat/completions"
warn "upstream #{UPSTREAM} model=#{MODEL}#{SHORT_MODEL.empty? ? '' : " short=#{SHORT_MODEL}"}"
warn "dictionary #{DICTIONARY_PATH} memory=#{DICTIONARY.memory_size} terms=#{DICTIONARY.term_size} examples=#{DICTIONARY.example_size} session=#{DICTIONARY.session_size} cache=#{CACHE.size}"
warn "dump requests to #{DUMP_PATH}" unless DUMP_PATH.to_s.empty?

trap("INT") do
  warn "\nbye"
  exit
end

loop do
  sock = server.accept
  streaming = false
  raw_source = nil

  begin
    request_line, headers, body = read_request(sock)
    dump_request(request_line, headers, body)
    log_verbose("---- xTranslator request ----", request_line, headers.inspect, body)

    user_message = user_message_from(JSON.parse(body))
    raise "no user message in request" unless user_message

    # xTranslator は配列の各要素を \r\n でつないで送り、同じ改行で分割して受け取る。
    # 中では \n で扱い、返すときに元の改行へ戻す。
    raw_source = source_text_from(user_message["content"])
    eol = raw_source.include?("\r\n") ? "\r\n" : "\n"
    source_text = raw_source.gsub("\r\n", "\n")

    begin
      translated, label = translate_keeping_alive(sock, source_text) { streaming = true }
    rescue => e
      raise unless upstream_timeout_error?(e)

      warn "upstream timeout (base #{UPSTREAM_TIMEOUT}s): #{model_for_source_text(source_text)}"
      log_brief_translation(source_text, source_text, "timeout")
      write_response(sock, 200, completion_response(raw_source, "timeout", "length"), streaming: streaming)
      next
    end

    log_brief_translation(source_text, translated, label)
    write_response(sock, 200, completion_response(translated.gsub(/\r?\n/, eol), label), streaming: streaming)
  rescue UpstreamError => e
    warn "proxy error: #{e.message}"
    begin
      if streaming
        write_response(sock, 200, completion_response(raw_source, "error", "length"), streaming: true)
      else
        write_response(sock, e.status, e.body.to_s)
      end
    rescue => write_error
      raise write_error unless client_disconnected?(write_error)
    end
  rescue => e
    if client_disconnected?(e)
      warn "client disconnected: #{e.class}: #{e.message}"
      next
    end

    warn "proxy error: #{e.class}: #{e.message}"
    warn e.backtrace.first(5).join("\n")
    begin
      if streaming
        write_response(sock, 200, completion_response(raw_source.to_s, "error", "length"), streaming: true)
      else
        write_response(sock, 500, JSON.dump(error: e.message))
      end
    rescue => write_error
      raise write_error unless client_disconnected?(write_error)

      warn "client disconnected while writing error response: #{write_error.class}: #{write_error.message}"
    end
  ensure
    sock.close
  end
end
end
