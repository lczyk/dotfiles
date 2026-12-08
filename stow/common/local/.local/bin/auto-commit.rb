#!/usr/bin/env ruby
# frozen_string_literal: true

# auto-commit -- write a conventional-commit message for the staged changes
# with a fast claude model, show it, and commit on y (or edit first on e).
#
# sends the staged diff (trimmed to a fair share per file when it's big) to
# `claude --print`, sandboxed down to a pure json producer, and gets back a
# tag, a scope, a subject and a body. -a, or a list of paths, previews
# `git add -A` against a copy of the index, so nothing is staged unless you
# confirm.
#
# --base-url asks an openai-compatible server instead (llama.cpp, ollama,
# vllm and the like), with the same prompt and schema.
#
# shells out to the user's `git` and `claude`. the decisions are pure
# functions; everything with side effects (git, claude, the server, the
# terminal) comes in through an Env, which `auto-commit.rb --test` swaps for
# fakes to run the built-in self-test.

require "optparse"
require "json"
require "open3"
require "tmpdir"
require "tempfile"
require "fileutils"
require "net/http"
require "uri"

# clean ctrl+c: don't dump the watchdog or open3 reader-thread backtraces.
Thread.report_on_exception = false

VERSION = "0.4.0"

# sonnet at low effort answers without thinking, which makes it the quicker
# pick here: haiku 5.5 thinks at every effort, whatever alwaysThinkingEnabled
# says, and that costs more time than the smaller model saves.
DEFAULT_MODEL = "claude-sonnet-5-5"
DEFAULT_VARIANT = "low"

# budget for the diff sent to the model, truncation markers included.
MAX_DIFF_CHARS = 50_000

# give up on a single cli run or server request after this many seconds.
MODEL_TIMEOUT = 120

# --base-url defaults. a local server tends to run an 8k-token context, which
# has to hold the rules, the diff and the reply. the token cap stops a small
# model that loops before it eats the whole timeout.
SERVER_MAX_DIFF_CHARS = 16_000
SERVER_MAX_TOKENS = 1024
SERVER_TEMPERATURE = 0.2

# --- command line -----------------------------------------------------------

class UsageError < StandardError; end

def default_cfg
  { model: nil, variant: DEFAULT_VARIANT, base_url: nil, max_diff: nil, print: false, yes: false, all: false,
    paths: [], title: false, scope: true, verbose: 0 }
end

def diff_budget(cfg)
  cfg[:max_diff] || (cfg[:base_url] ? SERVER_MAX_DIFF_CHARS : MAX_DIFF_CHARS)
end

def server_url?(url)
  uri = URI.parse(url)
  %w[http https].include?(uri.scheme) && !uri.host.to_s.empty?
rescue URI::InvalidURIError
  false
end

def option_parser(cfg)
  OptionParser.new do |o|
    o.banner = <<~USAGE
      usage: auto-commit.rb [options] [path...]

      write a conventional-commit message for the staged changes with a fast
      claude model, show it, and commit on y, with the subject alone on t, or
      on e open it in git's editor first (empty it there to abort). -a
      previews `git add -A` against a copy of the index, so nothing is staged
      until you answer y, t or e -- and an edit aborted in the editor leaves
      the files staged.

      paths stage just those, the same way, and only when nothing is staged
      yet, so the commit holds exactly what you named.

      --base-url asks an openai-compatible server (llama.cpp, ollama, vllm,
      ...) in place of claude. AUTO_COMMIT_API_KEY, if set, goes along as a
      bearer token.

      options:
    USAGE

    o.on("-p", "--print", "print the message instead of committing") { cfg[:print] = true }
    o.on("-y", "--yes", "commit without the y/n confirmation") { cfg[:yes] = true }
    o.on("-a", "--all", "stage everything (git add -A) before generating") { cfg[:all] = true }
    o.on("-t", "--title", "subject line only, no body") { cfg[:title] = true }
    o.on("-s", "--no-scope", "no (scope) after the tag, and no look at past commits for one") { cfg[:scope] = false }
    o.on("-v", "--verbose", "repeatable, all to stderr. -v: progress, -vv: + model output, -vvv: + what we sent") { cfg[:verbose] += 1 }
    o.on("--model MODEL", "model id (default #{DEFAULT_MODEL}, or the server's first with --base-url)") { |v| cfg[:model] = v }
    o.on("--variant VARIANT", "passed to claude as --effort (default #{cfg[:variant]}); none pins thinking off instead") { |v| cfg[:variant] = v }
    o.on("--base-url URL", "ask an openai-compatible server at URL (.../v1) instead of claude") { |v| cfg[:base_url] = v }
    o.on("--max-diff CHARS", Integer,
         "diff budget in chars (default #{MAX_DIFF_CHARS}, #{SERVER_MAX_DIFF_CHARS} with --base-url)") { |v| cfg[:max_diff] = v }
    o.on("--version", "show the version") do
      puts "auto-commit #{VERSION}"
      exit 0
    end
    o.on("-h", "--help", "show this help") do
      color = $stdout.tty? && !ENV.key?("NO_COLOR")
      puts color ? paint_help(o.to_s, method(:sgr)) : o
      exit 0
    end
  end
end

# returns cfg; raises UsageError on a bad command line. --help and --version
# print and exit straight away.
def parse_args(argv)
  cfg = default_cfg
  argv = argv.dup
  begin
    option_parser(cfg).parse!(argv)
  rescue OptionParser::ParseError => e
    raise UsageError, "auto-commit: #{e.message} (see --help)"
  end
  raise UsageError, "auto-commit: -p and -y don't mix (see --help)" if cfg[:print] && cfg[:yes]
  raise UsageError, "auto-commit: -a and paths don't mix (see --help)" if cfg[:all] && !argv.empty?
  if cfg[:base_url] && !server_url?(cfg[:base_url])
    raise UsageError, "auto-commit: --base-url wants an http(s) url, got #{cfg[:base_url]} (see --help)"
  end
  raise UsageError, "auto-commit: --max-diff must be positive (see --help)" if cfg[:max_diff]&.<(1)

  cfg.merge(paths: argv)
end

# --- output -----------------------------------------------------------------

# basic 8-color SGR only (30-37), same palette as gh-retry.
def sgr(code, str)
  "\e[#{code}m#{str}\e[0m"
end

# --help for a terminal: headers blue, switches green, argument names yellow,
# `code` cyan. colour only wraps what's there, so the columns stay aligned.
def paint_help(text, paint)
  text.gsub(/^(?:usage|options):/) { paint.call("34", $&) }
      .gsub(/`[^`]+`/) { paint.call("36", $&) }
      .gsub(/^(\s+)(-\S.*?)(?=\s{2,}|$)/) do
        "#{$1}#{$2.gsub(/--?[\w-]+/) { paint.call("32", $&) }.gsub(/\b[A-Z]+\b/) { paint.call("33", $&) }}"
      end
end

# everything but the message and the y/n prompt goes through here, to stderr.
# warn and bad always show; info and good from -v, debug from -vv, trace from
# -vvv. `live` is the in-place status line, only drawn when stderr is a tty
# and nothing else is logging over it.
class Log
  def initialize(io:, label: nil, color: false, level: 0, live: false)
    @io = io
    @label = label
    @color = color
    @level = level
    @live = live
  end

  def with_label(label)
    Log.new(io: @io, label: label, color: @color, level: @level, live: @live)
  end

  def verbose?
    @level >= 1
  end

  def debugging?
    @level >= 2
  end

  def live?
    @live
  end

  def bad(msg)   line("31", msg) end # red
  def warn(msg)  line("33", msg) end # yellow
  def info(msg)  line("34", msg) if verbose? end # blue
  def good(msg)  line("32", msg) if verbose? end # green
  def debug(msg) line("36", msg) if debugging? end # cyan
  def trace(msg) line("35", msg) if @level >= 3 end # magenta

  # \r + clear-to-eol, then redraw. no newline: the next redraw overwrites it.
  def redraw(msg)
    clear("#{paint("34", tag)}#{msg}")
  end

  def clear(rest = "")
    @io.write("\r\e[2K#{rest}")
    @io.flush
  end

  def paint(code, str)
    @color ? sgr(code, str) : str
  end

  private

  def tag
    @label ? "[auto-commit #{@label}] " : "[auto-commit] "
  end

  def line(code, msg)
    @io.write("#{paint(code, tag)}#{msg}\n")
  end
end

# --- side effects -----------------------------------------------------------

class GitError < StandardError; end
class GenerateError < StandardError; end
class GenerateCancelled < GenerateError; end

# subprocess output is bytes in whatever the locale says; everything here
# measures and slices characters, so pin it to utf-8 and replace the junk.
def utf8(str)
  str.dup.force_encoding(Encoding::UTF_8).scrub
end

# the user's git, run from `cwd` (default: the current directory). `index`
# points every call at another index file (see #preview).
class Git
  def initialize(cwd: nil, index: nil)
    @cwd = cwd
    @index = index
  end

  # outside a repo the diff calls fall back to --no-index and fail with a page
  # of usage, so ask first.
  def check_repo
    run("rev-parse", "--git-dir")
    nil
  end

  def staged_binary_files
    parse_numstat(nul_fields("diff", "--cached", "--numstat"))
  end

  def staged_name_status
    parse_name_status(nul_fields("diff", "--cached", "--name-status"))
  end

  # the whole staged diff, no pathspec: a rename's old path would fall outside
  # one and show the new file as a fresh add, and a non-utf8 name only
  # survives here as its scrubbed copy, which matches nothing. binary files
  # cost one "Binary files ... differ" line. run from the root so a
  # diff.relative config can't narrow it to the cwd.
  def staged_diff
    root = run("rev-parse", "--show-toplevel").strip
    run("diff", "--cached", "--no-ext-diff", chdir: root)
  end

  # any unstaged edit or untracked file. only ask when nothing is staged --
  # `git status` counts staged entries too.
  def worktree_dirty?
    !run("status", "--porcelain", "-z").empty?
  end

  # newest first. an unborn branch has no log to read, which just means no
  # history to go by.
  def recent_subjects(limit)
    run("log", "-n", limit.to_s, "--no-merges", "--no-show-signature", "--format=%s").lines.map(&:chomp)
  rescue GitError
    []
  end

  # no paths: the whole tree.
  def add(paths)
    run("add", "-A", "--", *paths)
  end

  # -m, not -F: the hooks see exactly what a hand-typed `git commit -m` would.
  # with edit, git opens its own editor on the message (GIT_EDITOR,
  # core.editor, VISUAL, EDITOR, then vi), which needs the terminal.
  def commit(message, edit: false)
    edit ? run_attached("commit", "-e", "-m", message) : run("commit", "-m", message)
  end

  # yields a Git that reads and writes a throwaway copy of the index, so
  # add can be previewed without touching the repo. a fresh repo has no
  # index file yet; leaving the copy absent is how git spells "empty index",
  # whereas a zero-length file is a parse error.
  def preview
    real = File.expand_path(run("rev-parse", "--git-path", "index").strip, @cwd || Dir.pwd)
    Dir.mktmpdir("auto-commit-") do |dir|
      copy = File.join(dir, "index")
      FileUtils.cp(real, copy) if File.exist?(real)
      yield Git.new(cwd: @cwd, index: copy)
    end
  end

  private

  # the listings all pass -z: without it git quotes any path with non-ascii or
  # special characters, and the quoted form is useless as a pathspec later.
  def nul_fields(*args)
    run(*args, "-z").split("\0", -1)
  end

  # quotePath=false keeps non-ascii paths readable in the diff headers.
  def run(*args, chdir: @cwd)
    cmd = [@index ? { "GIT_INDEX_FILE" => @index } : {}, "git", "-c", "core.quotePath=false", *args]
    cmd << { chdir: chdir } if chdir
    out, err, status = Open3.capture3(*cmd)
    raise GitError, "git #{args.join(" ")} failed: #{utf8(err).strip}" unless status.success?

    utf8(out)
  rescue Errno::ENOENT
    raise GitError, "git not found on PATH"
  rescue ArgumentError => e
    # an argv item can't carry a NUL; spawn refuses before git ever runs.
    raise GitError, "git #{args.first} failed: #{e.message}"
  end

  # as #run, but on the user's terminal: git's output and errors go straight
  # there, so only the exit code comes back.
  def run_attached(*args)
    opts = @cwd ? { chdir: @cwd } : {}
    ok = system(@index ? { "GIT_INDEX_FILE" => @index } : {}, "git", "-c", "core.quotePath=false", *args, **opts)
    raise GitError, "git not found on PATH" if ok.nil?
    raise GitError, "git #{args.first} failed (rc=#{$?.exitstatus || -$?.termsig})" unless ok
  rescue ArgumentError => e
    raise GitError, "git #{args.first} failed: #{e.message}"
  end
end

# the user's claude cli. #run yields each stdout line and returns the child's
# stderr; a failed, timed-out or interrupted run raises instead. a block that
# returns :done has all it needs: #run returns there and then, and the child,
# which spends most of a second shutting down after its last line, is left to
# finish and reaped in the background.
class Claude
  def initialize(bin: "claude", timeout: MODEL_TIMEOUT)
    @bin = bin
    @timeout = timeout
  end

  def run(args)
    raise GenerateError, "`#{@bin}` cli not found on PATH" unless executable?(@bin)

    # stderr goes to a file rather than a pipe: nothing to drain, so a chatty
    # child can't fill a buffer and deadlock the stdout read loop.
    Tempfile.create("auto-commit-claude-") do |errf|
      out_r, out_w = IO.pipe
      # the prompt is an argv item, so the child needs no stdin -- and letting
      # it inherit ours lets it swallow the y/n answer typed after.
      pid = begin
        Process.spawn([@bin, @bin], *args, in: File::NULL, out: out_w, err: errf)
      rescue SystemCallError => e
        out_r.close
        raise GenerateError, "could not run #{@bin}: #{e.message}"
      ensure
        out_w.close
      end

      timed_out = false
      watchdog = Thread.new do
        sleep @timeout
        timed_out = true
        kill(pid)
      end

      interrupted = false
      drained = false
      done = false
      status = nil
      begin
        out_r.each_line do |line|
          done = yield(utf8(line)) == :done
          break if done
        end
        drained = true
      rescue Interrupt
        interrupted = true
      ensure
        out_r.close
        if done
          reap_later(pid, watchdog)
        else
          # anything but a clean eof (ctrl+c, or the caller's block raising)
          # leaves the child running with nobody reading it. after a clean eof
          # the watchdog stays up through the wait, in case it never exits.
          kill(pid) unless drained
          status, again = reap(pid)
          watchdog.kill
          interrupted ||= again
        end
      end

      raise GenerateCancelled, "aborted" if interrupted

      errf.rewind
      stderr = utf8(errf.read).strip
      return stderr if done
      raise GenerateError, "claude cli timed out after #{@timeout}s" if timed_out

      # a signal death reads as rc=-N so it can't pass for a plain exit code.
      rc = status.exitstatus || -status.termsig
      raise GenerateError, "claude cli failed (rc=#{rc}): #{stderr}" unless status.success?

      stderr
    end
  end

  private

  def executable?(bin)
    return File.file?(bin) && File.executable?(bin) if bin.include?("/")

    ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? do |dir|
      path = File.join(dir, bin)
      File.file?(path) && File.executable?(path)
    end
  end

  def kill(pid)
    Process.kill("KILL", pid)
  rescue Errno::ESRCH
    nil
  end

  # the watchdog outlives #run here, so a child that never exits still gets
  # killed; it has to go once the pid is reaped, before the pid can be reused.
  def reap_later(pid, watchdog)
    Thread.new do
      Process.wait(pid)
    ensure
      watchdog.kill
    end
  end

  # reap the child. returns [status, interrupted], the latter true when a
  # ctrl+c landed while waiting (which kills it, so the wait still ends).
  def reap(pid)
    interrupted = false
    begin
      _, status = Process.wait2(pid)
    rescue Interrupt
      interrupted = true
      kill(pid)
      retry
    end
    [status, interrupted]
  end
end

# a non-2xx answer from the server, kept apart so the caller can retry.
class HTTPError < GenerateError
  attr_reader :code, :body

  def initialize(code, body)
    @code = code
    @body = body
    super("server answered #{code}: #{error_text(body)}")
  end

  private

  def error_text(body)
    msg = JSON.parse(body).then { |j| dig_hash(j, "error", "message") || dig_hash(j, "error") }
    msg.is_a?(String) ? msg.lines.first.to_s.strip : body[0, 300]
  rescue JSON::ParserError
    body[0, 300].strip
  end
end

# an openai-compatible http api at `base_url` (the part before
# /chat/completions). every answer has to be a json object.
class OpenAICompat
  def initialize(base_url, timeout: MODEL_TIMEOUT, api_key: ENV.fetch("AUTO_COMMIT_API_KEY", nil))
    @base = URI.parse(base_url)
    @timeout = timeout
    @api_key = api_key
  end

  def models
    data = request(Net::HTTP::Get.new(path("models")))["data"]
    Array(data).filter_map { |m| m["id"] if m.is_a?(Hash) && m["id"].is_a?(String) }
  end

  def chat(body)
    req = Net::HTTP::Post.new(path("chat/completions"), "content-type" => "application/json")
    req.body = JSON.generate(body)
    request(req)
  end

  private

  def path(rest)
    "#{@base.path.chomp("/")}/#{rest}"
  end

  def request(req)
    req["authorization"] = "Bearer #{@api_key}" unless @api_key.to_s.empty?
    res = Net::HTTP.start(@base.host, @base.port, use_ssl: @base.scheme == "https", open_timeout: 5,
                                                  read_timeout: @timeout, write_timeout: @timeout) do |http|
      http.request(req)
    end
    body = utf8(res.body.to_s)
    raise HTTPError.new(res.code.to_i, body) unless res.is_a?(Net::HTTPSuccess)

    obj = JSON.parse(body)
    raise GenerateError, "server answered with json that isn't an object: #{body[0, 200]}" unless obj.is_a?(Hash)

    obj
  rescue GenerateError
    raise
  rescue JSON::ParserError
    raise GenerateError, "server answered with something other than json: #{JSON.generate(body[0, 200])}"
  rescue Net::OpenTimeout
    raise GenerateError, "timed out connecting to #{@base}"
  rescue Net::ReadTimeout, Net::WriteTimeout
    raise GenerateError, "server at #{@base} timed out after #{@timeout}s"
  rescue StandardError => e
    # refused, dns, tls: all the same to the user -- nothing there to ask.
    raise GenerateError, "can't reach #{@base}: #{e.message}"
  end
end

Env = Struct.new(:git, :claude, :server, :log, :cfg, :out, :input, keyword_init: true)

# --- decisions --------------------------------------------------------------

# mirrors the HEADERS list in the commit-msg hook, in the same order -- a tag
# this doesn't accept is a commit the hook will bounce. the glosses go into the
# prompt; without them the model gets the bare words and has to guess.
TAG_GLOSS = {
  "feat" => "new capability someone could use",
  "fix" => "corrects something that was wrong, including code that would break once used",
  "docs" => "prose for readers only (docs, readmes, explanatory comments). commented-out code is code",
  "test" => "tests only",
  "refactor" => "restructures code without changing what it does",
  "chore" => "anything else (deps, tooling, config, formatting, build files)",
  "bench" => "benchmarks only",
  "revert" => "undoes an earlier commit",
  "ci" => "ci config, pipelines, workflows",
  "perf" => "same behaviour, measurably faster or lighter",
  "release" => "version bump or release prep, nothing else",
}.freeze

VALID_TAGS = TAG_GLOSS.keys.freeze

# the model sometimes writes the tag into the message too, which then gets
# prefixed again -> `chore: chore: ...`. matches any run of such prefixes.
TAG_PREFIX = /\A(?:(?:#{VALID_TAGS.join("|")})(?:\([^)]*\))?[!?]?:[ \t]*)+/i.freeze

# the commit-msg hook's scope syntax.
SCOPE_RE = /\A[a-z0-9._-]+\z/.freeze

# how far back the scope list looks, and how much of it the prompt shows.
SCOPE_HISTORY = 200
MAX_SCOPES_SHOWN = 30

# a repo where fewer of its conventional commits carry a scope than this has
# no real habit of them, and the model is steered away from adding one.
SCOPE_HABIT = 0.25

# the rules ask for a subject no longer than this. claude's structured outputs
# refuse maxLength, so the schema carries it only for a server (whose grammar
# enforces it) and claude gets a warning after the fact.
MAX_SUBJECT = 72

# -t leaves the body field out, so there is nothing to write one into. the
# model writes the fields in this order, so the subject comes first: a tag
# picked before the change is put into words goes by what the lines look like
# (a commented-out line -> docs) rather than what the change does.
def commit_schema(scope: true, title: false, max_subject: nil)
  props = { "subject" => max_subject ? { "type" => "string", "maxLength" => max_subject } : { "type" => "string" } }
  props["body"] = { "type" => "string" } unless title
  props["tag"] = { "type" => "string", "enum" => VALID_TAGS }
  props["scope"] = { "type" => "string" } if scope
  { "type" => "object", "properties" => props, "required" => props.keys, "additionalProperties" => false }
end

COMMIT_SCHEMA = commit_schema.freeze

# general conventional-commit rules -- sensible for anyone. each field gets a
# sentence, not a `field: value` label: a small model reads `scope: optional`
# as the value to use. the glosses stay clear of `tag: ...` for the same
# reason -- echoed back, that line is a commit subject the hook would accept.
RULES_TAG = "the tag field is exactly one of these (tag -- what it covers):\n" +
            TAG_GLOSS.map { |tag, gloss| "  #{tag} -- #{gloss}\n" }.join +
            "pick it by what the change is for, not by the kind of file or lines it touches, and " \
            "pick the narrowest one that covers the whole diff. chore is the fallback when nothing " \
            "narrower fits, not a tie-breaker. the tag never goes in the subject."
RULES_SUBJECT = "the subject field is one line in the imperative, with no trailing period, at most " \
                "#{MAX_SUBJECT} chars. it is a terse reminder of what the change is about, not a " \
                "description -- don't name specific functions/classes/variables, and don't pad with " \
                "framing verbs (add, implement, introduce, support for) the tag already implies."
RULES_BODY = "the body field is an empty string unless the why isn't obvious from the diff. then it " \
             "explains why, not what, wrapped at ~72 chars."
RULES_PROSE = "avoid filler/marketing words (robust, seamless, leverage, crucial) and tacked-on " \
              "'-ing' clauses (ensuring..., highlighting..., reflecting...). no emoji. " \
              "ascii only (write -- not an em-dash, -> not an arrow). no backticks anywhere."

# personal voice/locale -- edit (or empty) to taste; appended to the common rules.
RULES_STYLE = "write lowercase and casual, in british english."

def rules(title: false)
  [RULES_SUBJECT, (RULES_BODY unless title), RULES_TAG, RULES_PROSE, RULES_STYLE].compact.join(" ")
end

# -s: without a scope field the model tends to write one into the subject.
RULES_NO_SCOPE = "don't start the subject with a component or area name and a colon."

SYSTEM_PROMPT = "you are a json producer. respond only with json matching the provided schema."

# the cli is invoked with --tools "", so the only tool it should report is the
# one the schema itself installs. bypassPermissions is only defensible while
# that holds -- anything else in the list can be escalated into.
ALLOWED_TOOLS = ["StructuredOutput"].freeze

STATUS_WORD = { "A" => "added", "M" => "modified", "D" => "deleted",
                "R" => "renamed", "C" => "copied", "T" => "type changed" }.freeze

# under -z a numstat record is `<add>\t<del>\t<path>`, except renames/copies,
# which leave the path empty and follow with old and new as separate fields.
# binary files report `-` for both counts. returns the binary paths.
def parse_numstat(fields)
  out = []
  i = 0
  while i < fields.size && !fields[i].empty?
    parts = fields[i].split("\t", -1)
    break unless parts.size == 3

    added, deleted, path = parts
    if path.empty?
      break if i + 2 >= fields.size

      path = fields[i + 2]
      i += 3
    else
      i += 1
    end
    out << path if added == "-" && deleted == "-"
  end
  out
end

# path -> single-letter change kind (A/M/D/R/C/T). renames/copies carry both
# paths, and the new one keys the entry (matches what --name-only reports).
def parse_name_status(fields)
  out = {}
  i = 0
  while i < fields.size && !fields[i].empty?
    kind = fields[i][0]
    n = "RC".include?(kind) ? 2 : 1
    break if i + n >= fields.size

    out[fields[i + n]] = kind
    i += n + 1
  end
  out
end

# keep the head, cut on a line boundary, say what was dropped. the marker
# comes out of the limit, so the result always fits it; a limit too small for
# even the marker keeps nothing (the file still shows in the prompt's list).
def truncate(text, limit)
  return text if text.length <= limit

  marker = ->(omitted) { "\n... [truncated, #{omitted} chars omitted]\n" }
  room = limit - marker.call(text.length).length
  return "" if room.negative?

  head = text[0, room]
  cut = head.rindex("\n")
  head = head[0, cut] if cut
  head + marker.call(text.length - head.length)
end

# one chunk per file, header included. only a header sits at column 0 with
# `diff --git `; body lines always carry a ' ', '+' or '-' prefix, so this
# can't be fooled by a diff of a diff.
def split_by_file(diff)
  chunks = []
  diff.each_line do |line|
    chunks << +"" if chunks.empty? || line.start_with?("diff --git ")
    chunks.last << line
  end
  chunks
end

# match a chunk back to the path that produced it. the header's last field is
# `<prefix>/<path>` (the new name, for renames), so an exact suffix match on
# `/<path>` survives spaces in filenames and near-identical names.
def chunk_label(chunk, paths)
  first = chunk.split("\n", 2).first.to_s
  paths.find { |p| first.end_with?("/#{p}") } || first
end

# max-min fair share: an equal slice each, and whatever a small file doesn't
# need is handed back to be split among the ones still short.
def fair_shares(sizes, budget)
  out = Array.new(sizes.size, 0)
  remaining = budget
  left = sizes.size
  (0...sizes.size).sort_by { |i| [sizes[i], i] }.each do |i|
    take = [sizes[i], remaining / left].min
    out[i] = take
    remaining -= take
    left -= 1
  end
  out
end

# trim a combined diff to `budget` chars by giving every file a fair share of
# it. breadth over depth -- a commit subject summarises the whole change, so
# every file should be represented even if none is represented fully.
def fit(diff, paths, budget = MAX_DIFF_CHARS, log: nil)
  return diff if diff.length <= budget

  chunks = split_by_file(diff)
  allowances = fair_shares(chunks.map(&:length), budget)
  chunks.zip(allowances).map do |chunk, allowance|
    if log&.debugging? && chunk.length > allowance
      log.debug("trimmed #{chunk_label(chunk, paths)}: #{chunk.length} -> #{allowance} chars")
    end
    truncate(chunk, allowance)
  end.join
end

# `  <path> (<kind>, binary)` -- the change kind keeps the model from reading
# an edit as a fresh add, and binary files have their diff withheld.
def fmt_file(path, binary, status)
  tags = [STATUS_WORD[status[path]], (binary.include?(path) ? "binary" : nil)].compact
  tags.empty? ? "  #{path}" : "  #{path} (#{tags.join(", ")})"
end

ScopeStats = Struct.new(:conventional, :scoped, :counts, keyword_init: true)

# how the repo has used scopes so far: of the conventional subjects, how many
# carry one, and how often each was used, most used first. any word counts as
# a tag here, so a repo with a different tag set still reads right.
def scope_stats(subjects)
  conventional = 0
  counts = Hash.new(0)
  subjects.each do |subject|
    m = subject.match(/\A[a-z]+(?:\(([^()]*)\))?[!?]?: /) or next
    conventional += 1
    counts[m[1]] += 1 if m[1]&.match?(SCOPE_RE)
  end
  ScopeStats.new(conventional: conventional, scoped: counts.values.sum,
                 counts: counts.sort_by { |scope, n| [-n, scope] }.to_h)
end

def scope_rules(stats)
  used = stats.counts.first(MAX_SCOPES_SHOWN).map { |scope, n| "#{scope} (#{n})" }.join(", ")
  habit =
    if stats.scoped.zero?
      "none of the last #{stats.conventional} conventional commits here has a scope, so leave it empty " \
        "unless one is plainly right."
    elsif stats.scoped < stats.conventional * SCOPE_HABIT
      "only #{stats.scoped} of the last #{stats.conventional} conventional commits here have a scope, " \
        "so prefer leaving it empty. used so far: #{used}."
    else
      "#{stats.scoped} of the last #{stats.conventional} conventional commits here have a scope. " \
        "used so far, most frequent first: #{used}. reuse one of these when it fits; a new one is fine " \
        "when none does."
    end
  "the scope field names the part of the project the change is in, as one short lowercase name " \
    "(only a-z 0-9 . _ -), or is an empty string for none. the commit reads <tag>(<scope>): <subject>, " \
    "or <tag>: <subject> without one. leave it empty when unsure, when the change spans several areas, " \
    "or when no name is clearly right. never repeat it in the subject. #{habit}"
end

# a fence longer than any backtick run in `text`, so the text can't close it
# early and have the rest read as instructions.
def fence_for(text)
  "`" * [3, (text.scan(/`+/).map(&:length).max || 0) + 1].max
end

# the diff goes first and the instructions last, where they are freshest when
# the model starts writing. `scopes` is the repo's ScopeStats, or nil to leave
# scopes out altogether.
def render_prompt(files, diff, binary: [], status: {}, title: false, scopes: nil)
  note = files.any? { |f| binary.include?(f) } ? "\nnote: binary files above have no diff content; only filenames were sent.\n" : ""
  fence = fence_for(diff)
  "files:\n" \
    "#{files.map { |f| fmt_file(f, binary, status) }.join("\n")}\n" \
    "#{note}\n" \
    "diff:\n#{fence}\n#{diff.empty? ? "(no text-file diffs)" : diff}\n#{fence}\n\n" \
    "write a commit message for the staged diff above.\n" \
    "#{rules(title: title)}\n#{scopes ? scope_rules(scopes) : RULES_NO_SCOPE}\n"
end

# NOTE: these flags sandbox the model to a pure json producer: --tools "" (no
# tools to run), empty+strict mcp, no slash-commands, no session persistence.
# bypassPermissions is safe *because* --tools "" leaves nothing to escalate
# into -- it's only here to stop interactive permission prompts hanging a
# non-interactive run. re-enabling tools means dropping it.
def claude_args(prompt, model:, variant:, schema: COMMIT_SCHEMA)
  # the cli spells this --effort; asking for one and pinning thinking off
  # contradict each other, so thinking is only pinned off without a variant.
  thinking = variant.empty? || variant == "none" ? ["--settings", '{"alwaysThinkingEnabled": false}'] : ["--effort", variant]
  ["--print", "--model", model, *thinking,
   "--system-prompt", SYSTEM_PROMPT,
   "--tools", "",
   "--strict-mcp-config", "--mcp-config", '{"mcpServers": {}}',
   "--disable-slash-commands",
   "--setting-sources", "project",
   "--no-session-persistence",
   "--permission-mode", "bypassPermissions",
   "--output-format", "stream-json", "--include-partial-messages", "--verbose",
   "--json-schema", JSON.generate(schema),
   prompt]
end

# what a single cli invocation told us about itself, built up a line at a time.
Stream = Struct.new(:phase, :chars, :result, :init, :thinking_tokens, :kind, :buf, keyword_init: true)

def new_stream
  Stream.new(phase: "connecting", chars: 0, result: nil, init: nil, thinking_tokens: 0, kind: "", buf: [])
end

def dig_hash(obj, *keys)
  keys.reduce(obj) { |acc, key| acc.is_a?(Hash) ? acc[key] : nil }
end

# feed one stream-json line in. returns false for a line that isn't json at
# all, true otherwise (the caller redraws its status then). `on_block` gets
# each completed thinking/text block; deltas are only buffered when it's set.
def stream_line(stream, raw, on_block: nil)
  raw = raw.strip
  return false if raw.empty?

  begin
    ev = JSON.parse(raw)
  rescue JSON::ParserError
    return false
  end
  return true unless ev.is_a?(Hash)

  case ev["type"]
  when "system"
    if ev["subtype"] == "init"
      stream.init = ev
    elsif ev["subtype"] == "status" && ev["status"] == "requesting"
      stream.phase = "waiting for first token"
    end
  when "result"
    stream.result = ev
    stream.phase = "done"
  when "stream_event"
    stream_event(stream, ev["event"], on_block) if ev["event"].is_a?(Hash)
  end
  true
end

def stream_event(stream, evt, on_block)
  case evt["type"]
  when "message_start"
    stream.phase = "thinking"
  when "content_block_start"
    block = evt["content_block"]
    case dig_hash(block, "type")
    when "thinking"
      stream.phase = stream.kind = "thinking"
    when "text"
      stream.phase = "responding"
      stream.kind = "text"
    when "tool_use"
      stream.phase = "calling #{block.fetch("name", "tool")}"
      stream.kind = ""
    end
  when "content_block_stop"
    flush_block(stream, on_block)
  when "content_block_delta"
    delta = evt["delta"]
    text = { "thinking_delta" => "thinking", "text_delta" => "text",
             "input_json_delta" => "partial_json" }[dig_hash(delta, "type")]
    piece = text && delta[text]
    return unless piece.is_a?(String)

    stream.chars += piece.length
    # the tool call carries the structured output, which gets logged whole
    # once it's parsed. no point buffering it.
    stream.buf << piece if on_block && text != "partial_json"
  when "message_delta"
    # only lives here -- the result event reports it as null.
    n = dig_hash(evt, "usage", "output_tokens_details", "thinking_tokens")
    stream.thinking_tokens += n if n.is_a?(Integer)
  end
end

def flush_block(stream, on_block)
  on_block.call(stream.kind, stream.buf.join) if on_block && !stream.buf.empty?
  stream.buf.clear
end

# the init event is the cli reporting the sandbox it actually built. a tool we
# didn't ask for means --tools "" stopped working, which is what makes
# bypassPermissions safe.
def sandbox_violations(init)
  (Array(init["tools"]) - ALLOWED_TOOLS).uniq.sort
end

# the checks on a finished stream, in order. returns the structured output.
def check_stream(stream)
  # no init event, no way to tell what the model could reach: refuse.
  raise GenerateError, "no init event from claude cli; can't confirm the sandbox" if stream.init.nil?

  extra = sandbox_violations(stream.init)
  unless extra.empty?
    raise GenerateError, "claude cli exposed unexpected tools despite --tools '': #{extra.join(", ")}. " \
                         "refusing to continue under --permission-mode bypassPermissions."
  end
  final = stream.result
  raise GenerateError, "no result event from claude cli" if final.nil?
  raise GenerateError, "claude reported error: #{JSON.generate(final["result"])}" if final["is_error"]

  structured = final["structured_output"]
  raise GenerateError, "missing structured_output in response. raw result: #{JSON.generate(final["result"])}" unless structured.is_a?(Hash)

  structured
end

# glosses long enough that no honest subject contains one.
ECHO_GLOSSES = TAG_GLOSS.values.select { |gloss| gloss.split.size >= 4 }.freeze

# [tag, message], the message being the subject, then a blank line and the
# body if there is one. a subject that runs onto more lines hands the rest to
# the body.
def parse_commit(obj)
  tag = obj["tag"]
  raise GenerateError, "invalid tag from model: #{JSON.generate(tag)}" unless VALID_TAGS.include?(tag)

  subject = obj["subject"].is_a?(String) ? obj["subject"].strip.sub(TAG_PREFIX, "").strip : ""
  raise GenerateError, "empty subject from model" if subject.empty?

  subject, spill = subject.split("\n", 2).map(&:strip)
  if ECHO_GLOSSES.any? { |gloss| subject.downcase.include?(gloss) }
    raise GenerateError, "model wrote the tag list back as the subject: #{JSON.generate(subject)}"
  end

  body = [spill, obj["body"]].grep(String).map(&:strip).reject(&:empty?).join("\n\n")
  [tag, body.empty? ? subject : "#{subject}\n\n#{body}"]
end

# the model's scope, lowercased, or nil for none. one the hook would bounce
# comes back as false, so the caller can say it was dropped.
def parse_scope(obj)
  scope = obj["scope"]
  return nil unless scope.is_a?(String)

  scope = scope.strip.downcase
  return nil if scope.empty?

  scope.match?(SCOPE_RE) ? scope : false
end

# the model sometimes writes the scope into the message as `<scope>: ...`
# instead of, or as well as, the field. a known scope there is lifted off and
# returned as [scope, rest]; anything else comes back as [nil, message].
def scope_prefix(message, known)
  m = message.match(/\A([a-z0-9._-]+):[ \t]*/i)
  return [nil, message] unless m && known.include?(m[1].downcase)

  [m[1].downcase, m.post_match]
end

# stitch the tag, and the scope if any, onto the first line of the body.
def format_message(tag, body, scope: nil)
  head = scope ? "#{tag}(#{scope})" : tag
  first, rest = body.split("\n", 2)
  rest.to_s.strip.empty? ? "#{head}: #{first}" : "#{head}: #{first}\n#{rest}"
end

# the y/n answer as text, nil at eof.
def read_reply(io)
  line = io.gets
  line && utf8(line)
end

# :commit, :title, :edit, or nil for anything that isn't a yes.
def choice(reply)
  case reply.strip.downcase
  when "", "y", "yes" then :commit
  when "t", "title" then :title
  when "e", "edit" then :edit
  end
end

def usage_summary(final, elapsed)
  usage = final["usage"].is_a?(Hash) ? final["usage"] : {}
  fresh, cache_w, cache_r, out_tok = %w[input_tokens cache_creation_input_tokens
                                        cache_read_input_tokens output_tokens].map { |k| usage[k].to_i }
  parts = ["#{fresh} fresh"]
  parts << "#{cache_w} cache write" if cache_w.positive?
  parts << "#{cache_r} cache read" if cache_r.positive?
  format("done in %<s>.1fs (%<in>d in [%<parts>s], %<out>d out)",
         s: elapsed, in: fresh + cache_w + cache_r, parts: parts.join(", "), out: out_tok)
end

def run_details(final, thinking_tokens)
  used = final["modelUsage"].is_a?(Hash) ? final["modelUsage"].keys : []
  bits = ["stop=#{final["stop_reason"] || "?"}", "resolved=#{used.empty? ? "?" : used.join(", ")}"]
  bits << format("cost=$%.5f", final["total_cost_usd"]) if final["total_cost_usd"].is_a?(Numeric)
  bits << "thinking=#{thinking_tokens} tok" if thinking_tokens.positive?
  { "ttft_ms" => "ttft", "duration_api_ms" => "api" }.each do |key, label|
    bits << "#{label}=#{final[key]}ms" unless final[key].nil?
  end
  bits.join(" ")
end

# --- claude -----------------------------------------------------------------

def monotonic
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

# one sandboxed model call. returns the structured output, unvalidated.
def ask_claude(env, prompt, schema: COMMIT_SCHEMA)
  cfg = env.cfg
  model = cfg[:model] || DEFAULT_MODEL
  log = env.log.with_label("claude")
  log.debug "running: claude --model #{model} --effort #{cfg[:variant]} ..."
  log.trace "prompt (#{prompt.length} chars):\n#{prompt}"

  started = monotonic
  stream = new_stream
  last = nil
  # the in-place status line would trample the phase logs, so under -v the
  # phases are logged instead, one line each.
  on_phase = lambda do |phase, chars|
    if log.live?
      log.redraw("#{phase} (#{format("%.0f", monotonic - started)}s#{chars.positive? ? ", #{chars} chars" : ""})")
    elsif phase != last
      log.info phase
      last = phase
    end
  end
  # thinking display defaults to omitted on current models, so most thinking
  # blocks arrive empty.
  on_block = log.debugging? ? ->(kind, text) { log.debug "#{kind}:\n#{text.strip}" unless text.strip.empty? } : nil

  log.redraw("connecting (0s)") if log.live?
  begin
    stderr = env.claude.run(claude_args(prompt, model: model, variant: cfg[:variant], schema: schema)) do |line|
      on_phase.call(stream.phase, stream.chars) if stream_line(stream, line, on_block: on_block)
      :done if stream.result
    end
  ensure
    log.clear if log.live?
  end
  flush_block(stream, on_block)
  log.trace "stderr:\n#{stderr}" unless stderr.empty?

  init = stream.init
  if init
    log.trace "sandbox: model=#{init["model"]} tools=#{Array(init["tools"]).join(",")} " \
              "mcp=#{JSON.generate(init["mcp_servers"])} permissions=#{init["permissionMode"]}"
  end
  structured = check_stream(stream)
  final = stream.result
  log.info usage_summary(final, monotonic - started)
  # visible without -v: it's the likeliest cause of whatever fails next.
  log.warn "output hit the token cap; the message may be truncated" if final["stop_reason"] == "max_tokens"
  log.debug run_details(final, stream.thinking_tokens)
  log.debug "structured_output: #{JSON.generate(structured)}"
  structured
end

# --- openai-compatible server -----------------------------------------------

# openai, llama-server, vllm and ollama take json_schema. llama-cpp-python
# knows only json_object, with the schema alongside, and answers the other
# with a 500 that names response_format.
def response_formats(schema)
  [{ "type" => "json_schema", "json_schema" => { "name" => "commit", "strict" => true, "schema" => schema } },
   { "type" => "json_object", "schema" => schema }]
end

def schema_refused?(err)
  (400..499).cover?(err.code) || err.body.include?("response_format")
end

# a server that ignores the schema tends to wrap the json in a markdown fence.
def parse_reply(content)
  raise GenerateError, "empty reply from server" unless content.is_a?(String) && !content.strip.empty?

  obj = JSON.parse(content.strip.sub(/\A```(?:json)?[ \t]*\n(.*?)\n?```\z/m, '\1'))
  raise GenerateError, "server reply isn't a json object: #{JSON.generate(content[0, 200])}" unless obj.is_a?(Hash)

  obj
rescue JSON::ParserError
  raise GenerateError, "server reply isn't json: #{JSON.generate(content[0, 200])}"
end

# the status line has no stream to drive it here, so a thread ticks it over.
def ticking(log, started)
  return yield unless log.live?

  ticker = Thread.new do
    loop do
      log.redraw("waiting (#{format("%.0f", monotonic - started)}s)")
      sleep 0.5
    end
  end
  begin
    yield
  ensure
    ticker.kill.join
    log.clear
  end
end

# one model call through env.server. returns the structured output, unvalidated.
def ask_server(env, prompt, schema: COMMIT_SCHEMA)
  cfg = env.cfg
  log = env.log.with_label("server")
  model = cfg[:model]
  unless model
    ids = env.server.models
    raise GenerateError, "#{cfg[:base_url]} lists no models; pass --model" if ids.empty?

    model = ids.first
    log.info "model: #{model} (first of #{ids.size} listed)"
  end
  log.debug "asking #{model} at #{cfg[:base_url]}"
  log.trace "prompt (#{prompt.length} chars):\n#{prompt}"

  body = { "model" => model, "max_tokens" => SERVER_MAX_TOKENS, "temperature" => SERVER_TEMPERATURE,
           "messages" => [{ "role" => "system", "content" => SYSTEM_PROMPT }, { "role" => "user", "content" => prompt }] }
  strict, loose = response_formats(schema)
  started = monotonic
  log.info "waiting for #{model}"
  res = ticking(log, started) do
    env.server.chat(body.merge("response_format" => strict))
  rescue HTTPError => e
    raise unless schema_refused?(e)

    log.debug "json_schema refused (#{e.message}); retrying with json_object"
    env.server.chat(body.merge("response_format" => loose))
  end

  choice = Array(res["choices"]).first
  usage = res["usage"].is_a?(Hash) ? res["usage"] : {}
  log.info format("done in %<s>.1fs (%<in>d in, %<out>d out)", s: monotonic - started,
                                                                in: usage["prompt_tokens"].to_i, out: usage["completion_tokens"].to_i)
  log.warn "output hit the token cap; the message may be truncated" if dig_hash(choice, "finish_reason") == "length"
  content = dig_hash(choice, "message", "content")
  log.debug "reply: #{content}"
  parse_reply(content)
end

def ask_model(env, prompt, schema:)
  env.cfg[:base_url] ? ask_server(env, prompt, schema: schema) : ask_claude(env, prompt, schema: schema)
end

# returns the commit message for the staged `files` and their combined `full`
# diff. `scopes` as for render_prompt.
def generate_message(env, files, full, binary: [], status: {}, scopes: nil)
  budget = diff_budget(env.cfg)
  diff = fit(full, files, budget, log: env.log)
  if diff.length < full.length
    env.log.info "#{files.size} files, diff #{full.length} chars > #{budget} -> trimmed to #{diff.length}"
  else
    env.log.info "#{files.size} files, diff #{full.length} chars, sent whole"
  end

  title = env.cfg[:title]
  prompt = render_prompt(files, diff, binary: binary, status: status, title: title, scopes: scopes)
  schema = commit_schema(scope: !scopes.nil?, title: title, max_subject: env.cfg[:base_url] && MAX_SUBJECT)
  obj = ask_model(env, prompt, schema: schema)
  tag, message = parse_commit(obj)
  scope = nil
  if scopes
    scope = parse_scope(obj)
    if scope == false
      env.log.warn "dropped scope #{JSON.generate(obj["scope"])} from model: only a-z 0-9 . _ - allowed"
      scope = nil
    end
    prefix, rest = scope_prefix(message, [scope, *scopes.counts.keys].compact)
    unless prefix.nil? || rest.strip.empty? || (scope && scope != prefix)
      scope = prefix
      message = rest
    end
  end
  # a subject that ran onto more lines can still bring a body along.
  message = message.lines.first.strip if title
  subject = message.lines.first.strip
  if subject.length > MAX_SUBJECT
    env.log.warn "subject is #{subject.length} chars, over the #{MAX_SUBJECT} the rules ask for"
  end
  format_message(tag, message, scope: scope)
end

# --- commit flow ------------------------------------------------------------

class NothingToCommit < StandardError; end

def staging?(cfg)
  cfg[:all] || !cfg[:paths].empty?
end

# stage (if asked), read the index, and return the commit message. `git` is
# the preview copy under -a or paths.
def compose(env, git = env.git)
  paths = env.cfg[:paths]
  git.add(paths) if staging?(env.cfg)
  status = git.staged_name_status
  files = status.keys
  binary = git.staged_binary_files
  if files.empty?
    raise NothingToCommit, "no changes in #{paths.join(" ")}; nothing to commit." unless paths.empty?
    if !env.cfg[:all] && git.worktree_dirty?
      raise NothingToCommit, "nothing staged. `git add` what you want committed, or pass -a to stage everything."
    end

    raise NothingToCommit, "working tree clean; nothing to commit."
  end

  unless binary.empty?
    env.log.warn "#{binary.size} binary file(s) staged; only filenames will be sent: #{binary.sort.join(", ")}"
  end
  # binary files go by name alone (git's diff carries no content for them),
  # so with nothing else staged the diff isn't fetched.
  full = (files - binary).empty? ? "" : git.staged_diff
  scopes = nil
  if env.cfg[:scope]
    scopes = scope_stats(git.recent_subjects(SCOPE_HISTORY))
    env.log.info "scopes: #{scopes.scoped} of #{scopes.conventional} recent conventional commits, " \
                 "#{scopes.counts.size} distinct"
  end
  generate_message(env, files, full, binary: binary, status: status, scopes: scopes)
end

# ctrl+c, or eof at the question: finish the line and say so.
def aborted(env)
  env.out.write("\n")
  env.log.warn "aborted."
  130
end

# the whole run. returns the exit code; never exits itself.
def run(env)
  cfg = env.cfg
  log = env.log
  log.info "resolved: all=#{cfg[:all]} paths=#{cfg[:paths].join(",")} yes=#{cfg[:yes]} print=#{cfg[:print]} title=#{cfg[:title]} scope=#{cfg[:scope]} model=#{cfg[:model]} variant=#{cfg[:variant]} base_url=#{cfg[:base_url]}"

  env.git.check_repo
  unless cfg[:paths].empty? || (staged = env.git.staged_name_status).empty?
    log.bad "#{staged.size} file(s) already staged. unstage them (`git restore --staged .`), " \
            "or `git add` the paths too and run without them."
    return 2
  end
  # -a and paths are previewed against a copy of the index; the real staging
  # only happens once the message is confirmed.
  message = staging?(cfg) ? env.git.preview { |git| compose(env, git) } : compose(env)

  env.out.puts message
  return 0 if cfg[:print]

  env.out.puts
  answer = :commit
  unless cfg[:yes]
    reply = env.input.call("#{log.paint("34", "commit with this message? [Y/n/[e]dit/[t]itle]")} ")
    return aborted(env) if reply.nil?

    answer = choice(reply)
    unless answer
      log.warn "aborted."
      return 1
    end
  end

  message = message.lines.first.strip if answer == :title
  env.git.add(cfg[:paths]) if staging?(cfg)
  env.git.commit(message, edit: answer == :edit)
  log.good "committed."
  0
rescue GitError => e
  log.bad e.message
  2
rescue GenerateCancelled, Interrupt
  aborted(env)
rescue NothingToCommit, GenerateError => e
  log.bad e.message
  1
end

# --- main -------------------------------------------------------------------

def main(argv)
  cfg = begin
    parse_args(argv)
  rescue UsageError => e
    warn e.message
    exit 2
  end

  # one colour decision for both streams: `auto-commit.rb | cat` should come
  # out plain even though the logs on stderr still face a tty.
  color = $stdout.tty? && $stderr.tty? && !ENV.key?("NO_COLOR")
  log = Log.new(io: $stderr, color: color, level: cfg[:verbose], live: $stderr.tty? && cfg[:verbose].zero?)
  input = lambda do |prompt|
    $stdout.write(prompt)
    $stdout.flush
    read_reply($stdin)
  end
  server = cfg[:base_url] && OpenAICompat.new(cfg[:base_url])
  env = Env.new(git: Git.new, claude: Claude.new, server: server, log: log, cfg: cfg, out: $stdout, input: input)
  exit run(env)
end

# --- self-test (auto-commit.rb --test) --------------------------------------

if ARGV.first == "--test"
  require "minitest"
  require "stringio"
  require "socket"

  TESTS = []

  def test(name, &blk)
    TESTS << [name, blk]
  end

  class SelfTest
    include Minitest::Assertions
    attr_accessor :assertions

    def initialize
      @assertions = 0
    end
  end

  # an in-memory index. add stages the unstaged paths (all, or those named);
  # preview hands out a copy, so whatever happens inside leaves this one
  # alone. calls are recorded
  # (the preview copy shares the log, tagged :preview), and an Exception in
  # `errors` is raised by the method it's keyed on.
  class FakeGit
    attr_reader :calls

    def initialize(staged: [], unstaged: [], binary: [], status: {}, diff: "", subjects: [], errors: {}, calls: [], tag: :real)
      @staged = staged.dup
      @unstaged = unstaged.dup
      @binary = binary
      @status = status
      @diff = diff
      @subjects = subjects
      @errors = errors
      @calls = calls
      @tag = tag
    end

    def check_repo
      call(:check_repo)
      nil
    end

    def staged_binary_files
      call(:staged_binary_files)
      @binary & @staged
    end

    def staged_name_status
      call(:staged_name_status)
      @staged.map { |path| [path, @status.fetch(path, "M")] }.to_h
    end

    def staged_diff
      call(:staged_diff)
      @diff
    end

    def worktree_dirty?
      call(:worktree_dirty?)
      !@unstaged.empty?
    end

    def recent_subjects(limit)
      call(:recent_subjects, limit)
      @subjects.first(limit)
    end

    def add(paths)
      call(:add, paths)
      picked = paths.empty? ? @unstaged : @unstaged & paths
      @staged |= picked
      @unstaged -= picked
    end

    def commit(message, edit: false)
      call(:commit, message, *(edit ? [:edit] : []))
    end

    def preview
      call(:preview)
      yield FakeGit.new(staged: @staged, unstaged: @unstaged, binary: @binary, status: @status,
                        diff: @diff, subjects: @subjects, errors: @errors, calls: @calls, tag: :preview)
    end

    private

    def call(name, *args)
      @calls << [@tag, name, *args]
      raise @errors[name] if @errors.key?(name)
    end
  end

  # replays canned stream-json lines until the block says :done, then raises
  # `raise_after` if set.
  class FakeClaude
    attr_reader :calls

    def initialize(lines = [], stderr: "", raise_after: nil)
      @lines = lines
      @stderr = stderr
      @raise_after = raise_after
      @calls = []
    end

    def run(args)
      @calls << args
      @lines.each { |line| break if yield(line) == :done }
      raise @raise_after if @raise_after

      @stderr
    end
  end

  # answers chat with each of `replies` in turn, raising one that's an
  # Exception, and models with `models`. calls are recorded.
  class FakeServer
    attr_reader :calls

    def initialize(replies = [], models: ["local-m"])
      @replies = replies.dup
      @models = models
      @calls = []
    end

    def models
      @calls << [:models]
      @models
    end

    def chat(body)
      @calls << [:chat, body]
      reply = @replies.shift
      raise reply if reply.is_a?(Exception)

      reply
    end
  end

  def ev(obj)
    JSON.generate(obj)
  end

  def sev(event)
    ev("type" => "stream_event", "event" => event)
  end

  def delta(type, key, text)
    sev("type" => "content_block_delta", "delta" => { "type" => type, key => text })
  end

  def block_start(type, extra = {})
    sev("type" => "content_block_start", "content_block" => { "type" => type }.merge(extra))
  end

  def stream_event_line(type)
    sev("type" => type)
  end

  # canned lines in, finished Stream out -- the state machine without a child.
  def parse_stream(lines, on_phase: nil, on_block: nil)
    stream = new_stream
    lines.each do |line|
      on_phase&.call(stream.phase, stream.chars) if stream_line(stream, line, on_block: on_block)
    end
    flush_block(stream, on_block)
    stream
  end

  INIT_OK = { "type" => "system", "subtype" => "init", "tools" => ["StructuredOutput"], "model" => "m" }.freeze

  # a clean run that answers with `structured`.
  def answer(structured, result: {})
    [ev(INIT_OK), stream_event_line("message_start"),
     ev({ "type" => "result", "structured_output" => structured,
          "usage" => { "input_tokens" => 10, "cache_read_input_tokens" => 5, "output_tokens" => 7 } }.merge(result))]
  end

  # a chat completion carrying `structured`, or `content` as is.
  def completion(structured, finish: "stop", content: nil)
    { "choices" => [{ "message" => { "content" => content || JSON.generate(structured) }, "finish_reason" => finish }],
      "usage" => { "prompt_tokens" => 12, "completion_tokens" => 3 } }
  end

  def fake_env(git: FakeGit.new, claude: FakeClaude.new, server: nil, replies: [], verbose: 0, **cfg)
    out = StringIO.new
    err = StringIO.new
    prompts = []
    input = lambda do |prompt|
      prompts << prompt
      reply = replies.shift
      raise reply if reply.is_a?(Exception) || reply == Interrupt

      reply
    end
    cfg = default_cfg.merge(verbose: verbose).merge(cfg)
    env = Env.new(git: git, claude: claude, server: server, log: Log.new(io: err, level: verbose), cfg: cfg, out: out,
                  input: input)
    [env, out, err, prompts]
  end

  def diff_chunk(path, body_lines)
    body = (0...body_lines).map { |i| "+line #{i}\n" }.join
    "diff --git c/#{path} i/#{path}\n--- c/#{path}\n+++ i/#{path}\n@@ -0,0 +1 @@\n#{body}"
  end

  # an http server on a free port that answers one connection per
  # [status, body, delay] in `responses`, recording each request. yields its
  # base url and the requests.
  def with_http_stub(responses)
    tcp = TCPServer.new("127.0.0.1", 0)
    requests = []
    thread = Thread.new do
      responses.each do |status, body, delay|
        client = tcp.accept
        head = +""
        while (line = client.gets) && line != "\r\n"
          head << line
        end
        requests << { head: head, body: client.read(head[/^content-length: *(\d+)/i, 1].to_i) }
        sleep delay if delay
        client.write("HTTP/1.1 #{status} X\r\ncontent-length: #{body.bytesize}\r\nconnection: close\r\n\r\n#{body}")
        client.close
      end
    end
    yield "http://127.0.0.1:#{tcp.addr[1]}/v1", requests
  ensure
    thread&.kill
    tcp&.close
  end

  def sh(*args, stdin: "")
    out, status = Open3.capture2e(*args, stdin_data: stdin)
    raise "#{args.join(" ")} failed:\n#{out}" unless status.success?

    out
  end

  def in_tmpdir(&blk)
    Dir.mktmpdir("auto-commit-test-", &blk)
  end

  def assert_quick(seconds = 3)
    started = monotonic
    yield
    assert_operator monotonic - started, :<, seconds
  end

  # a throwaway repo as the cwd, with a local identity so commits work
  # whatever the user's global config says.
  def in_repo
    in_tmpdir do |dir|
      Dir.chdir(dir) do
        sh("git", "init", "-q")
        sh("git", "config", "user.email", "t@t")
        sh("git", "config", "user.name", "t")
        sh("git", "config", "commit.gpgsign", "false")
        yield dir
      end
    end
  end

  def fixture_commit(subject)
    sh("git", "commit", "-qm", subject)
  end

  def last_message
    sh("git", "log", "-1", "--format=%B").strip
  end

  # a stand-in claude on disk: records its argv, then runs `body`.
  def fake_claude_bin(dir, body)
    path = File.join(dir, "fake-claude")
    File.write(path, "#!/bin/sh\nprintf '%s\\n' \"$@\" > \"#{dir}/argv\"\n#{body}\n")
    File.chmod(0o755, path)
    path
  end

  # --- command line ---

  test "parse_args: defaults and flags" do
    assert_equal default_cfg, parse_args([])
    cfg = parse_args(%w[-a -vvv --model m --variant high -y])
    assert_equal [true, 3, "m", "high", true], cfg.values_at(:all, :verbose, :model, :variant, :yes)
    assert_equal true, parse_args(%w[-ap])[:print]
    assert_equal [true, true], [parse_args(%w[-t])[:title], parse_args(%w[--title])[:title]]
    assert_equal [false, false], [parse_args(%w[-s])[:scope], parse_args(%w[--no-scope])[:scope]]
    assert_equal [true, false, true], parse_args(%w[-pts]).values_at(:print, :scope, :title)
  end

  test "parse_args: usage errors" do
    e = assert_raises(UsageError) { parse_args(%w[-p -y]) }
    assert_equal "auto-commit: -p and -y don't mix (see --help)", e.message
    e = assert_raises(UsageError) { parse_args(%w[--model]) }
    assert_equal "auto-commit: missing argument: --model (see --help)", e.message
    assert_raises(UsageError) { parse_args(%w[--bogus]) }
    e = assert_raises(UsageError) { parse_args(%w[-a junk]) }
    assert_equal "auto-commit: -a and paths don't mix (see --help)", e.message
  end

  test "parse_args: --base-url and --max-diff" do
    cfg = parse_args(%w[--base-url http://127.0.0.1:8080/v1 --max-diff 9000])
    assert_equal ["http://127.0.0.1:8080/v1", 9000], cfg.values_at(:base_url, :max_diff)
    assert_equal [MAX_DIFF_CHARS, SERVER_MAX_DIFF_CHARS, 9000],
                 [diff_budget(default_cfg), diff_budget(default_cfg.merge(base_url: "http://h")), diff_budget(cfg)]
    ["localhost:8080", "ftp://h/v1", "http://", "http://a b"].each do |url|
      e = assert_raises(UsageError) { parse_args(["--base-url", url]) }
      assert_equal "auto-commit: --base-url wants an http(s) url, got #{url} (see --help)", e.message
    end
    %w[0 -5 lots].each { |n| assert_raises(UsageError, n) { parse_args(["--max-diff", n]) } }
  end

  test "parse_args: leftover arguments are paths, before or after the options" do
    assert_equal [[], %w[a.py src/]], [parse_args(%w[-t])[:paths], parse_args(%w[a.py -t src/])[:paths]]
    assert_equal %w[-y], parse_args(%w[-- -y])[:paths]
  end

  # --- output ---

  test "log: levels, labels and colour" do
    io = StringIO.new
    Log.new(io: io).info("hidden")
    Log.new(io: io).warn("shown")
    Log.new(io: io, level: 1).with_label("claude").info("hi")
    Log.new(io: io, level: 1).debug("hidden")
    Log.new(io: io, level: 3).trace("deep")
    Log.new(io: io, color: true).bad("no")
    assert_equal "[auto-commit] shown\n[auto-commit claude] hi\n[auto-commit] deep\n\e[31m[auto-commit] \e[0mno\n", io.string
  end

  test "log: live status redraws in place" do
    io = StringIO.new
    log = Log.new(io: io, live: true).with_label("claude")
    log.redraw("thinking (1s)")
    log.clear
    assert_equal "\r\e[2K[auto-commit claude] thinking (1s)\r\e[2K", io.string
  end

  # --- decisions ---

  test "parse_numstat: binary files, renames included" do
    fields = ["1\t0\ta.txt", "-\t-\tblob.dat", "-\t-\t", "old.bin", "new.bin", "2\t1\t", "o.txt", "n.txt", ""]
    assert_equal %w[blob.dat new.bin], parse_numstat(fields)
    assert_equal [], parse_numstat([""])
    assert_equal [], parse_numstat(["garbage"])
  end

  test "parse_name_status: new path keys renames" do
    fields = ["M", "a.py", "R100", "old.txt", "new.txt", "A", "blob.dat", ""]
    assert_equal({ "a.py" => "M", "new.txt" => "R", "blob.dat" => "A" }, parse_name_status(fields))
    assert_equal({}, parse_name_status(["R100", "old.txt"]))
  end

  test "truncate: cuts on a line boundary" do
    assert_equal "abc", truncate("abc", 10)
    text = (1..20).map { |i| "line #{i}\n" }.join
    out = truncate(text, 60)
    assert_equal "line 1\nline 2\nline 3\n... [truncated, #{text.length - 20} chars omitted]\n", out
    assert_operator out.length, :<=, 60
    # a limit smaller than the marker keeps nothing at all.
    assert_equal "", truncate("aaaa\nbbbb\ncccc\n", 12)
  end

  test "split_by_file: not fooled by a diff of a diff" do
    inner = diff_chunk("a.txt", 1) + "diff --git c/b.txt i/b.txt\n+++ b\n"
    nested = inner.lines.map { |l| "+#{l}" }.join
    chunks = split_by_file("diff --git c/p.patch i/p.patch\n#{nested}#{diff_chunk("real.txt", 1)}")
    assert_equal 2, chunks.size
    assert chunks[0].start_with?("diff --git c/p.patch")
    assert chunks[1].start_with?("diff --git c/real.txt")
    assert_equal [], split_by_file("")
  end

  test "chunk_label: spaces and shared suffixes" do
    paths = ["a.py", "xa.py", "my file.txt"]
    assert_equal "xa.py", chunk_label("diff --git c/xa.py i/xa.py\nbody", paths)
    assert_equal "a.py", chunk_label("diff --git c/a.py i/a.py\nbody", paths)
    assert_equal "my file.txt", chunk_label("diff --git c/my file.txt i/my file.txt", paths)
    assert_equal "diff --git c/z i/z", chunk_label("diff --git c/z i/z", paths)
  end

  test "fair_shares: max-min fair" do
    assert_equal [370, 10, 10, 10], fair_shares([1000, 10, 10, 10], 400)
    assert_equal [5, 5], fair_shares([5, 5], 100)
    assert_equal [25, 25], fair_shares([100, 100], 50)
    # ties keep their order, so the remainder lands the same way every time.
    assert_equal [33, 33, 34], fair_shares([50, 50, 50], 100)
  end

  test "fit: every file stays represented" do
    diff = diff_chunk("big.py", 400) + diff_chunk("small.py", 2)
    assert_operator diff.length, :>, 1000
    io = StringIO.new
    out = fit(diff, ["big.py", "small.py"], 1000, log: Log.new(io: io, level: 2))
    assert_operator out.length, :<=, 1000
    assert_includes out, "diff --git c/small.py"
    assert_includes out, "diff --git c/big.py"
    assert_includes out, "truncated"
    assert_match(/trimmed big\.py: \d+ -> \d+ chars/, io.string)
    small = diff_chunk("a.py", 2)
    assert_same small, fit(small, ["a.py"], 10_000)
  end

  test "fmt_file: annotations" do
    assert_equal "  a.py (modified)", fmt_file("a.py", [], "a.py" => "M")
    assert_equal "  a.bin (added, binary)", fmt_file("a.bin", ["a.bin"], "a.bin" => "A")
    assert_equal "  a.py", fmt_file("a.py", [], {})
  end

  test "tags and scope syntax match the commit-msg hook itself" do
    hook = File.read(File.expand_path("../../../git/.config/git/hooks/commit-msg", File.dirname(File.realpath(__FILE__))))
    assert_equal hook[/^HEADERS=\((.*)\)$/, 1].split, VALID_TAGS
    assert_includes hook, "\\(#{SCOPE_RE.source.delete_prefix("\\A").delete_suffix("\\z")}\\)"
    refute_includes rules, "\\n"
  end

  test "render_prompt: files and diff first, then the rules" do
    prompt = render_prompt(["a.py", "b.bin"], "", binary: ["b.bin"], status: { "a.py" => "M", "b.bin" => "A" })
    assert_equal "files:\n  a.py (modified)\n  b.bin (added, binary)\n\nnote: binary files above have no diff " \
                 "content; only filenames were sent.\n\ndiff:\n```\n(no text-file diffs)\n```\n\n" \
                 "write a commit message for the staged diff above.\n#{rules}\n#{RULES_NO_SCOPE}\n", prompt
    assert render_prompt(["a.py"], "D\n").start_with?("files:\n  a.py\n\ndiff:\n```\nD\n\n```\n\nwrite")
    stats = scope_stats(["feat(a): x"])
    titled = render_prompt(["a.py"], "D\n", title: true, scopes: stats)
    assert titled.end_with?("above.\n#{rules(title: true)}\n#{scope_rules(stats)}\n")
    refute_includes titled, RULES_BODY
    assert_includes rules, RULES_BODY
  end

  test "render_prompt: the fence outlasts any backtick run in the diff" do
    assert_equal "```", fence_for("plain `x`")
    assert_equal "`````", fence_for("+  \"diff:\\n````\\n\"")
    prompt = render_prompt(["a.rb"], "+x = \"```\"\n")
    assert_includes prompt, "diff:\n````\n+x = \"```\"\n\n````\n"
  end

  test "rules: each field in a sentence, glosses never read as a commit subject" do
    text = rules + scope_rules(scope_stats([]))
    %w[tag scope subject body].each { |field| refute_match(/(\A|[.\n] *)#{field}: /, text, field) }
    TAG_GLOSS.each { |tag, gloss| assert_includes text, "  #{tag} -- #{gloss}\n" }
    # same order as the schema: the change in words first, then its tag.
    assert_operator rules.index(RULES_SUBJECT), :<, rules.index(RULES_TAG)
    refute_match(/\A(#{VALID_TAGS.join("|")}): /, TAG_GLOSS.map { |tag, gloss| "#{tag} -- #{gloss}" }.join("\n"))
  end

  test "scope_stats: conventional subjects only, hook-valid scopes only, most used first" do
    stats = scope_stats(["feat(hooks): a", "fix(hooks): b", "chore(fish)!: c", "docs: d", "build(ci): e",
                         "Merge branch x", "fix(Bad Scope): f", "wip(a): g", "perf(a)?: h", "feat(): i"])
    assert_equal [9, 6], [stats.conventional, stats.scoped]
    assert_equal [["a", 2], ["hooks", 2], ["ci", 1], ["fish", 1]], stats.counts.to_a
    assert_equal ScopeStats.new(conventional: 0, scoped: 0, counts: {}), scope_stats([])
  end

  test "scope_rules: none, a few, or a habit" do
    assert_includes scope_rules(scope_stats(["feat: a", "fix: b"])),
                    "none of the last 2 conventional commits here has a scope, so leave it empty"
    few = scope_rules(scope_stats(["feat(x): a"] + ["fix: b"] * 9))
    assert_includes few, "only 1 of the last 10 conventional commits here have a scope, so prefer leaving it empty. used so far: x (1)."
    habit = scope_rules(scope_stats(["feat(x): a", "fix(y): b", "fix(x): c", "docs: d"]))
    assert_includes habit, "3 of the last 4 conventional commits here have a scope. used so far, most frequent first: x (2), y (1). reuse one"
    many = scope_stats((0...40).map { |i| "feat(s#{i}): a" })
    assert_equal MAX_SCOPES_SHOWN, scope_rules(many).scan(/s\d+ \(1\)/).size
  end

  test "commit_schema: scope and body unless left out, maxLength only when asked" do
    assert_equal %w[subject body tag scope], COMMIT_SCHEMA["required"]
    assert_equal %w[subject tag], commit_schema(scope: false, title: true)["properties"].keys
    refute COMMIT_SCHEMA["properties"]["subject"].key?("maxLength")
    assert_equal 72, commit_schema(max_subject: 72)["properties"]["subject"]["maxLength"]
  end

  test "claude_args: sandbox flags, thinking off by default" do
    args = claude_args("PROMPT", model: "m", variant: "none")
    assert_equal ["--print", "--model", "m", "--settings", '{"alwaysThinkingEnabled": false}',
                  "--system-prompt", SYSTEM_PROMPT, "--tools", "",
                  "--strict-mcp-config", "--mcp-config", '{"mcpServers": {}}',
                  "--disable-slash-commands", "--setting-sources", "project", "--no-session-persistence",
                  "--permission-mode", "bypassPermissions",
                  "--output-format", "stream-json", "--include-partial-messages", "--verbose",
                  "--json-schema"], args[0..-3]
    assert_equal COMMIT_SCHEMA, JSON.parse(args[-2])
    assert_equal "PROMPT", args.last
    assert_equal ["--effort", "high"], claude_args("p", model: "m", variant: "high")[3, 2]
    assert_equal "--settings", claude_args("p", model: "m", variant: "")[3]
  end

  test "parse_stream: phases, char count and result, junk skipped" do
    phases = []
    lines = ["", "not json", "[1]",
             ev("type" => "system", "subtype" => "status", "status" => "requesting"),
             stream_event_line("message_start"),
             delta("thinking_delta", "thinking", "abc"),
             block_start("text"), delta("text_delta", "text", "hello"),
             block_start("tool_use", "name" => "grep"), delta("input_json_delta", "partial_json", "{}"),
             ev("type" => "result", "structured_output" => { "tag" => "fix", "subject" => "x" })]
    stream = parse_stream(lines, on_phase: ->(phase, _) { phases << phase })
    assert_equal({ "tag" => "fix", "subject" => "x" }, stream.result["structured_output"])
    assert_equal 10, stream.chars
    assert_equal ["connecting", "waiting for first token", "thinking", "thinking", "responding", "responding",
                  "calling grep", "calling grep", "done"], phases
    assert_nil parse_stream([stream_event_line("message_start")]).result
  end

  test "parse_stream: init kept, thinking tokens summed, not clobbered" do
    thinking = lambda do |n|
      ev("type" => "stream_event",
         "event" => { "type" => "message_delta", "usage" => { "output_tokens_details" => { "thinking_tokens" => n } } })
    end
    lines = [ev(INIT_OK), thinking.call(228), thinking.call(2),
             ev("type" => "result", "usage" => { "output_tokens_details" => nil })]
    stream = parse_stream(lines)
    assert_equal ["StructuredOutput"], stream.init["tools"]
    assert_equal 230, stream.thinking_tokens
  end

  test "parse_stream: completed blocks, last one flushed, tool json not buffered" do
    blocks = []
    lines = [block_start("thinking"), delta("thinking_delta", "thinking", "hmm"), stream_event_line("content_block_stop"),
             block_start("tool_use", "name" => "StructuredOutput"), delta("input_json_delta", "partial_json", "{}"),
             stream_event_line("content_block_stop"),
             block_start("text"), delta("text_delta", "text", "answer")]
    parse_stream(lines, on_block: ->(kind, text) { blocks << [kind, text] })
    assert_equal [%w[thinking hmm], %w[text answer]], blocks
  end

  test "check_stream: no init refused, sandbox next, then result checks in order" do
    good = parse_stream(answer({ "tag" => "fix", "subject" => "x" }))
    assert_equal({ "tag" => "fix", "subject" => "x" }, check_stream(good))

    leaky = parse_stream([ev(INIT_OK.merge("tools" => %w[StructuredOutput Bash Bash Read]))])
    e = assert_raises(GenerateError) { check_stream(leaky) }
    assert_equal "claude cli exposed unexpected tools despite --tools '': Bash, Read. " \
                 "refusing to continue under --permission-mode bypassPermissions.", e.message
    {
      [] => "no init event from claude cli; can't confirm the sandbox",
      [ev("type" => "result", "structured_output" => { "tag" => "fix" })] => "no init event from claude cli; can't confirm the sandbox",
      [ev(INIT_OK)] => "no result event from claude cli",
      [ev(INIT_OK), ev("type" => "result", "is_error" => true, "result" => "rate limited")] => 'claude reported error: "rate limited"',
      [ev(INIT_OK), ev("type" => "result", "result" => nil)] => "missing structured_output in response. raw result: null",
    }.each do |lines, want|
      e = assert_raises(GenerateError) { check_stream(parse_stream(lines)) }
      assert_equal want, e.message
    end
  end

  test "parse_commit: subject and body, an empty body is none, a spilled subject joins the body" do
    assert_equal ["feat", "add thing\n\nbecause"], parse_commit("tag" => "feat", "subject" => "add thing", "body" => " because\n")
    assert_equal ["feat", "add thing"], parse_commit("tag" => "feat", "subject" => "add thing", "body" => "  ")
    assert_equal ["feat", "add thing\n\nwhy\n\nmore"],
                 parse_commit("tag" => "feat", "subject" => "add thing\n\nwhy", "body" => "more")
  end

  test "parse_commit: the tag list written back as a subject is refused" do
    e = assert_raises(GenerateError) do
      parse_commit("tag" => "feat", "subject" => "New capability someone could use, fixes behaviour")
    end
    assert_equal 'model wrote the tag list back as the subject: "New capability someone could use, fixes behaviour"',
                 e.message
    # the short glosses are ordinary words in a real subject.
    assert_equal ["ci", "run tests only on linux"], parse_commit("tag" => "ci", "subject" => "run tests only on linux")
  end

  test "parse_commit: ok, and repeated tag prefixes stripped" do
    assert_equal %w[feat add\ thing], parse_commit("tag" => "feat", "subject" => "  add thing  ")
    {
      "chore: add dependency tree notes" => "add dependency tree notes",
      "chore: chore: add dependency tree notes" => "add dependency tree notes",
      "Chore(deps)!: bump uv" => "bump uv",
      "feat: add thing\n\nwhy it matters" => "add thing\n\nwhy it matters",
      # only a tag followed by a colon counts as a prefix.
      "fixup handling of feat: lines" => "fixup handling of feat: lines",
      "docs: docs site layout" => "docs site layout",
    }.each { |raw, want| assert_equal ["chore", want], parse_commit("tag" => "chore", "subject" => raw), raw }
  end

  test "parse_commit: bad tag, empty or prefix-only message" do
    e = assert_raises(GenerateError) { parse_commit("tag" => "nope", "subject" => "x") }
    assert_equal 'invalid tag from model: "nope"', e.message
    e = assert_raises(GenerateError) { parse_commit("subject" => "x") }
    assert_equal "invalid tag from model: null", e.message
    ["", "   ", nil, "chore: ", 3].each do |msg|
      e = assert_raises(GenerateError) { parse_commit("tag" => "fix", "subject" => msg, "body" => "why") }
      assert_equal "empty subject from model", e.message
    end
  end

  test "parse_scope: lowercased, empty is none, hook-invalid is false" do
    assert_equal "auto-commit", parse_scope("scope" => "  Auto-Commit ")
    assert_equal "v1.2_x", parse_scope("scope" => "v1.2_x")
    [{}, { "scope" => "" }, { "scope" => "  " }, { "scope" => nil }, { "scope" => 3 }].each do |obj|
      assert_nil parse_scope(obj), obj.inspect
    end
    ["two words", "a/b", "(x)", "caf#{[0xE9].pack("U")}"].each { |s| assert_equal false, parse_scope("scope" => s), s }
  end

  test "scope_prefix: only known scopes come off" do
    assert_equal ["auto-commit", "switch to sonnet"], scope_prefix("auto-commit: switch to sonnet", ["auto-commit"])
    assert_equal ["hooks", "x\n\nbody"], scope_prefix("Hooks:x\n\nbody", ["hooks"])
    assert_equal [nil, "note: something"], scope_prefix("note: something", ["hooks"])
    assert_equal [nil, "retry on 5xx: backoff"], scope_prefix("retry on 5xx: backoff", ["5xx"])
  end

  test "format_message and choice" do
    assert_equal "fix: patch bug", format_message("fix", "patch bug")
    assert_equal "fix: patch bug", format_message("fix", "patch bug\n  \n")
    assert_equal "fix: patch bug\n\nbecause", format_message("fix", "patch bug\n\nbecause")
    assert_equal "fix(api): patch bug\n\nbecause", format_message("fix", "patch bug\n\nbecause", scope: "api")
    ["", "y", "Y", " yes\n"].each { |r| assert_equal :commit, choice(r), r.inspect }
    ["e", "E\n", " edit "].each { |r| assert_equal :edit, choice(r), r.inspect }
    ["t", "Title\n"].each { |r| assert_equal :title, choice(r), r.inspect }
    ["n", "no", "yy", "q", "ed"].each { |r| assert_nil choice(r), r.inspect }
  end

  test "usage_summary and run_details" do
    final = { "usage" => { "input_tokens" => 10, "cache_creation_input_tokens" => 0, "cache_read_input_tokens" => 5, "output_tokens" => 7 },
              "stop_reason" => "end_turn", "modelUsage" => { "claude-haiku-4-5" => {} },
              "total_cost_usd" => 0.0012, "ttft_ms" => 300, "duration_api_ms" => 900 }
    assert_equal "done in 1.2s (15 in [10 fresh, 5 cache read], 7 out)", usage_summary(final, 1.24)
    assert_equal "stop=end_turn resolved=claude-haiku-4-5 cost=$0.00120 thinking=3 tok ttft=300ms api=900ms",
                 run_details(final, 3)
    assert_equal "done in 0.0s (0 in [0 fresh], 0 out)", usage_summary({ "usage" => nil }, 0)
    assert_equal "stop=? resolved=?", run_details({}, 0)
  end

  # --- generate, with fakes ---

  test "generate_message: -t leaves the body out, and drops one that spills from the subject" do
    claude = FakeClaude.new(answer({ "tag" => "fix", "subject" => "patch bug\n\nbecause it broke" }))
    env, = fake_env(claude: claude, title: true)
    assert_equal "fix: patch bug", generate_message(env, ["a.py"], "diff-a")
    refute JSON.parse(claude.calls[0][-2])["properties"].key?("body")
    refute_includes claude.calls[0].last, RULES_BODY
  end

  test "generate_message: an overlong subject is let through with a warning" do
    long = "x" * (MAX_SUBJECT + 1)
    env, _, err = fake_env(claude: FakeClaude.new(answer({ "tag" => "fix", "subject" => long, "body" => "" })))
    assert_equal "fix: #{long}", generate_message(env, ["a.py"], "d")
    assert_equal "[auto-commit] subject is #{MAX_SUBJECT + 1} chars, over the #{MAX_SUBJECT} the rules ask for\n", err.string
    env, _, err = fake_env(claude: FakeClaude.new(answer({ "tag" => "fix", "subject" => "x" * MAX_SUBJECT, "body" => "" })))
    generate_message(env, ["a.py"], "d")
    assert_equal "", err.string
  end

  test "generate_message: scope from the field, or lifted off the message" do
    scopes = scope_stats(["feat(auto-commit): a", "fix(hooks): b"])
    {
      { "tag" => "perf", "scope" => "new-bit", "subject" => "go faster" } => "perf(new-bit): go faster",
      { "tag" => "perf", "scope" => "", "subject" => "auto-commit: go faster" } => "perf(auto-commit): go faster",
      { "tag" => "perf", "scope" => "auto-commit", "subject" => "auto-commit: go faster" } => "perf(auto-commit): go faster",
      { "tag" => "perf", "scope" => "hooks", "subject" => "auto-commit: go faster" } => "perf(hooks): auto-commit: go faster",
      { "tag" => "perf", "scope" => "", "subject" => "auto-commit:" } => "perf: auto-commit:",
    }.each do |obj, want|
      env, = fake_env(claude: FakeClaude.new(answer(obj)))
      assert_equal want, generate_message(env, ["a.py"], "d", scopes: scopes), obj.inspect
    end

    claude = FakeClaude.new(answer({ "tag" => "fix", "scope" => "two words", "subject" => "x" }))
    env, _, err = fake_env(claude: claude)
    assert_equal "fix: x", generate_message(env, ["a.py"], "d", scopes: scopes)
    assert_equal "[auto-commit] dropped scope \"two words\" from model: only a-z 0-9 . _ - allowed\n", err.string
    assert_equal COMMIT_SCHEMA, JSON.parse(claude.calls[0][-2])
    assert_includes claude.calls[0].last, "auto-commit (1), hooks (1)"
  end

  test "compose: recent history read for scopes, unless -s" do
    model_says = { "tag" => "feat", "scope" => "x", "subject" => "y" }
    git = FakeGit.new(staged: ["a.py"], diff: "d", subjects: ["feat(x): a"])
    env, _, err = fake_env(git: git, claude: FakeClaude.new(answer(model_says)), verbose: 1)
    assert_equal "feat(x): y", compose(env)
    assert_includes git.calls, [:real, :recent_subjects, SCOPE_HISTORY]
    assert_match(/^\[auto-commit\] scopes: 1 of 1 recent conventional commits, 1 distinct$/, err.string)

    git = FakeGit.new(staged: ["a.py"], diff: "d", subjects: ["feat(x): a"])
    claude = FakeClaude.new(answer(model_says))
    env, = fake_env(git: git, claude: claude, scope: false)
    assert_equal "feat: y", compose(env)
    refute(git.calls.any? { |c| c[1] == :recent_subjects })
    refute JSON.parse(claude.calls[0][-2])["properties"].key?("scope")
  end

  test "compose: binaries named and warned about, diff fetched only for text files" do
    [[%w[a.py z.bin b.png], true], [%w[z.bin], false]].each do |staged, fetched|
      git = FakeGit.new(staged: staged, binary: %w[z.bin b.png], diff: "d")
      env, _, err = fake_env(git: git, claude: FakeClaude.new(answer(OK)))
      compose(env)
      assert_equal fetched, git.calls.include?([:real, :staged_diff]), staged.inspect
      assert_includes err.string, "only filenames will be sent: #{(staged & %w[z.bin b.png]).sort.join(", ")}\n"
    end
  end

  test "generate_message: a huge diff is trimmed to the budget, and says so" do
    diff = diff_chunk("big.py", MAX_DIFF_CHARS / 8) + diff_chunk("small.py", 1)
    claude = FakeClaude.new(answer(OK))
    env, _, err = fake_env(claude: claude, verbose: 1)
    generate_message(env, ["big.py", "small.py"], diff)
    assert_includes claude.calls[0].last, "truncated"
    assert_match(/2 files, diff #{diff.length} chars > #{MAX_DIFF_CHARS} -> trimmed to \d+/, err.string)
  end

  test "ask_claude: phases and summary under -v, details under -vv" do
    lines = [stream_event_line("message_start"), block_start("thinking"), delta("thinking_delta", "thinking", "hmm"),
             stream_event_line("content_block_stop"),
             block_start("thinking"), delta("thinking_delta", "thinking", ""), stream_event_line("content_block_stop")] +
            answer({ "tag" => "fix", "subject" => "x" })
    env, _, err = fake_env(claude: FakeClaude.new(lines), verbose: 2)
    ask_claude(env, "p")
    log = err.string
    assert_equal 1, log.scan(/^\[auto-commit claude\] thinking$/).size
    assert_equal ["hmm"], log.scan(/^\[auto-commit claude\] thinking:\n(.*)$/).flatten
    assert_match(/^\[auto-commit claude\] done in \d+\.\ds \(15 in \[10 fresh, 5 cache read\], 7 out\)$/, log)
    assert_match(/^\[auto-commit claude\] structured_output: \{"tag":"fix","subject":"x"\}$/, log)
    refute_match(/prompt \(/, log)
  end

  test "ask_claude: token cap warns without -v, stderr shows at -vvv" do
    claude = FakeClaude.new(answer({ "tag" => "fix", "subject" => "x" }, result: { "stop_reason" => "max_tokens" }), stderr: "noise")
    env, _, err = fake_env(claude: claude)
    ask_claude(env, "p")
    assert_equal "[auto-commit claude] output hit the token cap; the message may be truncated\n", err.string
    env, _, err = fake_env(claude: FakeClaude.new(answer({ "tag" => "fix", "subject" => "x" }), stderr: "noise"), verbose: 3)
    ask_claude(env, "PROMPT")
    assert_match(/^\[auto-commit claude\] prompt \(6 chars\):\nPROMPT$/, err.string)
    assert_match(/^\[auto-commit claude\] stderr:\nnoise$/, err.string)
    assert_match(/^\[auto-commit claude\] sandbox: model=m tools=StructuredOutput mcp=null permissions=$/, err.string)
  end

  test "parse_reply: plain or fenced json objects only" do
    assert_equal({ "tag" => "fix" }, parse_reply(' {"tag": "fix"} '))
    assert_equal({ "tag" => "fix" }, parse_reply("```json\n{\"tag\": \"fix\"}\n```"))
    {
      nil => "empty reply from server",
      "  " => "empty reply from server",
      "[1]" => 'server reply isn\'t a json object: "[1]"',
      "sure! here" => 'server reply isn\'t json: "sure! here"',
    }.each do |content, want|
      e = assert_raises(GenerateError) { parse_reply(content) }
      assert_equal want, e.message
    end
  end

  test "ask_server: model from the server's list unless given, summary under -v" do
    server = FakeServer.new([completion({ "tag" => "fix", "subject" => "x" })], models: %w[a b])
    env, _, err = fake_env(server: server, base_url: "http://h/v1", verbose: 2)
    assert_equal({ "tag" => "fix", "subject" => "x" }, ask_server(env, "PROMPT"))
    assert_equal [:models], server.calls[0]
    body = server.calls[1][1]
    assert_equal ["a", SERVER_MAX_TOKENS, SYSTEM_PROMPT, "PROMPT"],
                 [body["model"], body["max_tokens"], *body["messages"].map { |m| m["content"] }]
    assert_equal response_formats(COMMIT_SCHEMA)[0], body["response_format"]
    log = err.string
    assert_includes log, "[auto-commit server] model: a (first of 2 listed)\n"
    assert_match(/^\[auto-commit server\] done in \d+\.\ds \(12 in, 3 out\)$/, log)
    assert_includes log, "[auto-commit server] reply: {\"tag\":\"fix\",\"subject\":\"x\"}\n"

    server = FakeServer.new([completion({ "tag" => "fix", "subject" => "x" })])
    env, = fake_env(server: server, base_url: "http://h/v1", model: "given")
    ask_server(env, "p")
    assert_equal [[:chat, "given"]], server.calls.map { |name, b| [name, b["model"]] }

    env, = fake_env(server: FakeServer.new(models: []), base_url: "http://h/v1")
    e = assert_raises(GenerateError) { ask_server(env, "p") }
    assert_equal "http://h/v1 lists no models; pass --model", e.message
  end

  test "ask_server: a refused json_schema retries as json_object, other failures don't" do
    ok = completion({ "tag" => "fix", "subject" => "x" })
    [HTTPError.new(422, "{}"), HTTPError.new(500, '{"error":{"message":"response_format: wants text or json_object"}}')].each do |refusal|
      server = FakeServer.new([refusal, ok])
      env, = fake_env(server: server, base_url: "http://h/v1", model: "m")
      assert_equal "fix", ask_server(env, "p")["tag"]
      assert_equal [response_formats(COMMIT_SCHEMA)[0], { "type" => "json_object", "schema" => COMMIT_SCHEMA }],
                   server.calls.map { |_, b| b["response_format"] }
    end
    server = FakeServer.new([HTTPError.new(500, "out of memory"), ok])
    env, = fake_env(server: server, base_url: "http://h/v1", model: "m")
    e = assert_raises(HTTPError) { ask_server(env, "p") }
    assert_equal "server answered 500: out of memory", e.message
    assert_equal 1, server.calls.size
  end

  test "ask_server: token cap warns without -v" do
    server = FakeServer.new([completion(nil, finish: "length", content: '{"tag": "fix", "mess')])
    env, _, err = fake_env(server: server, base_url: "http://h/v1", model: "m")
    e = assert_raises(GenerateError) { ask_server(env, "p") }
    assert_equal 'server reply isn\'t json: "{\"tag\": \"fix\", \"mess"', e.message
    assert_equal "[auto-commit server] output hit the token cap; the message may be truncated\n", err.string
  end

  test "generate_message: --base-url goes to the server, with its own diff budget" do
    diff = diff_chunk("big.py", SERVER_MAX_DIFF_CHARS / 8) + diff_chunk("small.py", 1)
    claude = FakeClaude.new
    server = FakeServer.new([completion(OK)])
    env, _, err = fake_env(claude: claude, server: server, base_url: "http://h/v1", model: "m", verbose: 1)
    assert_equal "feat: add thing\n\nbecause", generate_message(env, ["big.py", "small.py"], diff)
    assert_empty claude.calls
    assert_match(/ > #{SERVER_MAX_DIFF_CHARS} -> trimmed to \d+/, err.string)

    env, _, err = fake_env(server: FakeServer.new([completion(OK)]), base_url: "http://h/v1", model: "m", max_diff: 100, verbose: 1)
    generate_message(env, ["a.py"], diff_chunk("a.py", 50))
    assert_match(/ > 100 -> trimmed to \d+/, err.string)
  end

  # --- run, with fakes ---

  OK = { "tag" => "feat", "subject" => "add thing", "body" => "because" }.freeze

  test "run: enter commits, e commits through the editor, t commits the subject alone" do
    [["\n", ["feat: add thing\n\nbecause"]], ["e\n", ["feat: add thing\n\nbecause", :edit]],
     ["t\n", ["feat: add thing"]]].each do |reply, commit|
      git = FakeGit.new(staged: ["a.py"])
      env, out, err, prompts = fake_env(git: git, claude: FakeClaude.new(answer(OK)), replies: [reply])
      assert_equal 0, run(env)
      assert_equal "feat: add thing\n\nbecause\n\n", out.string
      assert_equal ["commit with this message? [Y/n/[e]dit/[t]itle] "], prompts
      assert_equal [[:real, :commit, *commit]], git.calls.select { |c| c[1] == :commit }
      assert_equal "", err.string
    end
  end

  test "run: -p prints only, -y skips the question" do
    git = FakeGit.new(staged: ["a.py"])
    env, out, _, prompts = fake_env(git: git, claude: FakeClaude.new(answer(OK)), print: true)
    assert_equal 0, run(env)
    assert_equal "feat: add thing\n\nbecause\n", out.string
    assert_empty prompts
    refute(git.calls.any? { |c| c[1] == :commit })

    git = FakeGit.new(staged: ["a.py"])
    env, _, _, prompts = fake_env(git: git, claude: FakeClaude.new(answer(OK)), yes: true)
    assert_equal 0, run(env)
    assert_empty prompts
    assert_includes git.calls, [:real, :commit, "feat: add thing\n\nbecause"]
  end

  test "read_reply: bytes in, text out, nil at eof" do
    assert read_reply(StringIO.new("\xFF\n".b)).valid_encoding?
    assert_equal "y\n", read_reply(StringIO.new("y\n"))
    assert_nil read_reply(StringIO.new(""))
  end

  test "run: declined, eof and ctrl+c at the question" do
    [["n\n", 1, ""], [nil, 130, "\n"], [Interrupt, 130, "\n"]].each do |reply, code, tail|
      git = FakeGit.new(staged: ["a.py"])
      env, out, err = fake_env(git: git, claude: FakeClaude.new(answer(OK)), replies: [reply])
      assert_equal code, run(env), reply.inspect
      assert out.string.end_with?("because\n\n#{tail}"), reply.inspect
      assert_equal "[auto-commit] aborted.\n", err.string
      refute(git.calls.any? { |c| c[1] == :commit })
    end
  end

  test "run: nothing staged vs nothing to commit" do
    nothing_staged = "nothing staged. `git add` what you want committed, or pass -a to stage everything."
    clean = "working tree clean; nothing to commit."
    [
      [["a.py"], {}, nothing_staged],
      [[], {}, clean],
      [[], { all: true }, clean],
      [["a.py"], { paths: %w[b.py c.py] }, "no changes in b.py c.py; nothing to commit."],
    ].each do |unstaged, cfg, want|
      env, _, err = fake_env(git: FakeGit.new(unstaged: unstaged), **cfg)
      assert_equal 1, run(env)
      assert_equal "[auto-commit] #{want}\n", err.string
    end
  end

  test "run: paths stage only those, and only into an empty index" do
    git = FakeGit.new(unstaged: %w[a.py b.py])
    env, = fake_env(git: git, claude: FakeClaude.new(answer(OK)), paths: ["a.py"], replies: ["y"])
    assert_equal 0, run(env)
    assert_equal [[:preview, :add, ["a.py"]], [:real, :add, ["a.py"]]], git.calls.select { |c| c[1] == :add }
    assert_equal ["a.py"], git.staged_name_status.keys

    git = FakeGit.new(staged: %w[x.py y.py], unstaged: ["a.py"])
    env, _, err = fake_env(git: git, paths: ["a.py"])
    assert_equal 2, run(env)
    assert_equal "[auto-commit] 2 file(s) already staged. unstage them (`git restore --staged .`), " \
                 "or `git add` the paths too and run without them.\n", err.string
    assert_equal [[:real, :check_repo], [:real, :staged_name_status]], git.calls
  end

  test "run: -a stages on a copy until confirmed, for real just before the commit" do
    git = FakeGit.new(staged: ["a.py"], unstaged: ["new.py"])
    env, = fake_env(git: git, claude: FakeClaude.new(answer(OK)), all: true, replies: ["n"])
    assert_equal 1, run(env)
    assert_equal [[:real, :preview], [:preview, :add, []]], git.calls.select { |c| %i[preview add].include?(c[1]) }
    assert_equal ["a.py"], git.staged_name_status.keys

    git = FakeGit.new(staged: ["a.py"], unstaged: ["new.py"])
    env, = fake_env(git: git, claude: FakeClaude.new(answer(OK)), all: true, replies: ["e"])
    assert_equal 0, run(env)
    tail = git.calls.drop_while { |c| c[0] == :preview || %i[check_repo preview].include?(c[1]) }
    assert_equal [[:real, :add, []], [:real, :commit, "feat: add thing\n\nbecause", :edit]], tail
  end

  test "run: outside a repo, -a or not" do
    [false, true].each do |all|
      git = FakeGit.new(errors: { check_repo: GitError.new("git rev-parse --git-dir failed: fatal: not a git repository") })
      env, _, err = fake_env(git: git, all: all)
      assert_equal 2, run(env)
      assert_equal "[auto-commit] git rev-parse --git-dir failed: fatal: not a git repository\n", err.string
      assert_equal [[:real, :check_repo]], git.calls
    end
  end

  test "run: model and git failures map to exit codes" do
    env, out, err = fake_env(git: FakeGit.new(staged: ["a.py"]), claude: FakeClaude.new(raise_after: GenerateCancelled.new("aborted")))
    assert_equal 130, run(env)
    assert_equal "\n", out.string
    assert_equal "[auto-commit] aborted.\n", err.string

    env, _, err = fake_env(git: FakeGit.new(staged: ["a.py"]), claude: FakeClaude.new(answer({ "tag" => "nope", "subject" => "x" })))
    assert_equal 1, run(env)
    assert_equal "[auto-commit] invalid tag from model: \"nope\"\n", err.string

    env, _, err = fake_env(git: FakeGit.new(errors: { staged_name_status: GitError.new("git diff failed: boom") }))
    assert_equal 2, run(env)
    assert_equal "[auto-commit] git diff failed: boom\n", err.string

    git = FakeGit.new(staged: ["a.py"], errors: { commit: GitError.new("git commit failed: hook said no") })
    env, _, err = fake_env(git: git, claude: FakeClaude.new(answer(OK)), yes: true)
    assert_equal 2, run(env)
    assert_equal "[auto-commit] git commit failed: hook said no\n", err.string
  end

  # --- real git ---

  test "git: non-ascii paths unquoted, the diff whole from a nested directory" do
    name = "caf#{[0xE9].pack("U")}.txt"
    in_repo do |dir|
      File.write(name, "staged content\n")
      sh("git", "add", "--", name)
      Dir.mkdir("nested")
      Dir.chdir(File.join(dir, "nested")) do
        assert_equal({ name => "A" }, Git.new.staged_name_status)
        assert_includes Git.new.staged_diff, "staged content"
      end
    end
  end

  test "git: recent_subjects, newest first, none on an unborn branch" do
    in_repo do
      assert_equal [], Git.new.recent_subjects(5)
      %w[one two three].each do |name|
        File.write("#{name}.txt", "#{name}\n")
        sh("git", "add", "--", "#{name}.txt")
        fixture_commit("feat(#{name}): add #{name}")
      end
      assert_equal ["feat(three): add three", "feat(two): add two"], Git.new.recent_subjects(2)
    end
  end

  test "git: worktree_dirty? when nothing is staged" do
    in_repo do
      File.write("file.txt", "committed\n")
      sh("git", "add", "--", "file.txt")
      fixture_commit("chore: init")
      git = Git.new
      refute git.worktree_dirty?
      File.write("file.txt", "edited\n")
      assert git.worktree_dirty?
      File.write("file.txt", "committed\n")
      File.write("untracked.txt", "new\n")
      assert git.worktree_dirty?
    end
  end

  test "git: preview leaves the real index alone" do
    in_repo do
      File.write("tracked.txt", "committed\n")
      File.write(".gitignore", "kept.log\n")
      File.write("kept.log", "tracked despite the ignore\n")
      sh("git", "add", "--", "tracked.txt", ".gitignore")
      sh("git", "add", "-f", "--", "kept.log")
      fixture_commit("chore: init")
      File.write("tracked.txt", "edited\n")
      File.write("untracked.txt", "new\n")
      before = sh("git", "status", "--porcelain")
      git = Git.new
      git.preview do |copy|
        copy.add([])
        # an empty index would lose kept.log: add -A never re-adds an ignored file.
        assert_equal({ "tracked.txt" => "M", "untracked.txt" => "A" }, copy.staged_name_status)
      end
      assert_empty git.staged_name_status
      assert_equal before, sh("git", "status", "--porcelain")
    end
  end

  test "git: add stages only the named paths, deletions too, and refuses a typo" do
    in_repo do
      File.write("gone.txt", "x\n")
      sh("git", "add", "--", "gone.txt")
      fixture_commit("chore: init")
      File.delete("gone.txt")
      File.write("a.txt", "a\n")
      File.write("b.txt", "b\n")
      git = Git.new
      git.add(%w[a.txt gone.txt])
      assert_equal({ "a.txt" => "A", "gone.txt" => "D" }, git.staged_name_status)
      assert_raises(GitError) { git.add(["nope.txt"]) }
    end
  end

  test "git: preview in a repo with no index file yet" do
    in_repo do
      File.write("first.txt", "new\n")
      refute File.exist?(".git/index")
      Git.new.preview do |copy|
        copy.add([])
        assert_equal({ "first.txt" => "A" }, copy.staged_name_status)
      end
      assert_empty Git.new.staged_name_status
      refute File.exist?(".git/index")
    end
  end

  test "git: a rename lists and diffs as one, a binary is listed by name" do
    in_repo do
      File.write("old.txt", "x\n")
      sh("git", "add", "--", "old.txt")
      fixture_commit("chore: init")
      sh("git", "mv", "old.txt", "new.txt")
      File.binwrite("blob.dat", "\x00\x01\x02")
      sh("git", "add", "--", "blob.dat")
      git = Git.new
      assert_equal({ "new.txt" => "R", "blob.dat" => "A" }, git.staged_name_status)
      assert_equal ["blob.dat"], git.staged_binary_files
      assert_includes git.staged_diff, "rename from old.txt\nrename to new.txt"
      refute_match(/new\.txt\nnew file mode/, git.staged_diff)
    end
  end

  test "git: a non-utf8 path still gets its diff" do
    in_repo do
      blob = sh("git", "hash-object", "-w", "--stdin", stdin: "raw bytes\n").strip
      # straight into the index: some filesystems won't hold a name like this.
      sh("git", "update-index", "--add", "--cacheinfo", "100644,#{blob},caf\xE9.txt".b)
      git = Git.new
      assert_equal ["caf#{[0xFFFD].pack("U")}.txt"], git.staged_name_status.keys
      assert_includes git.staged_diff, "+raw bytes"
    end
  end

  # git picks the editor; one in GIT_EDITOR rewrites or empties the message.
  def with_git_editor(dir, body)
    editor = File.join(dir, ".git", "fake-editor")
    File.write(editor, "#!/bin/sh\n#{body}\n")
    File.chmod(0o755, editor)
    saved = ENV.fetch("GIT_EDITOR", nil)
    ENV["GIT_EDITOR"] = editor
    yield
  ensure
    ENV["GIT_EDITOR"] = saved
  end

  # an attached git writes to fds 1 and 2 directly; keep that out of the report.
  def quietly
    saved = [$stdout, $stderr].map { |io| io.flush.dup }
    [$stdout, $stderr].each { |io| io.reopen(File::NULL, "w") }
    yield
  ensure
    $stdout.reopen(saved[0])
    $stderr.reopen(saved[1])
  end

  # an emptied message fails either in the commit-msg hook (agent runs) or at
  # git's own empty-message check, both rc=1.
  test "git: commit through the editor, and an emptied message aborts" do
    in_repo do |dir|
      File.write("a.txt", "a\n")
      sh("git", "add", "--", "a.txt")
      with_git_editor(dir, %(grep -q '^feat: drafted$' "$1" && printf 'fix: edited\\n' > "$1")) do
        quietly { Git.new.commit("feat: drafted", edit: true) }
      end
      assert_equal "fix: edited", last_message

      File.write("b.txt", "b\n")
      sh("git", "add", "--", "b.txt")
      with_git_editor(dir, %(: > "$1")) do
        e = assert_raises(GitError) { quietly { Git.new.commit("feat: drafted", edit: true) } }
        assert_equal "git commit failed (rc=1)", e.message
      end
      assert_equal "fix: edited", last_message
    end
  end

  test "git: a NUL in an argument is a GitError, not a crash" do
    in_repo do
      e = assert_raises(GitError) { Git.new.commit("fix: a\0b") }
      assert_match(/\Agit commit failed: .*null byte/, e.message)
    end
  end

  test "git: outside a repo, check_repo says so in one line" do
    in_tmpdir do |dir|
      git = Git.new(cwd: dir)
      e = assert_raises(GitError) { git.check_repo }
      assert_match(/\Agit rev-parse --git-dir failed: fatal: not a git repository/, e.message)
      assert_equal 1, e.message.lines.size
    end
  end

  # --- real claude stand-in ---

  test "claude: runs the binary with the args, returns its stderr" do
    in_tmpdir do |dir|
      bin = fake_claude_bin(dir, "echo line1; echo line2; echo warned >&2")
      lines = []
      assert_equal "warned", Claude.new(bin: bin).run(%w[--print x]) { |l| lines << l }
      assert_equal ["line1\n", "line2\n"], lines
      assert_equal "--print\nx\n", File.read(File.join(dir, "argv"))
    end
  end

  test "claude: failure, timeout, missing binary" do
    in_tmpdir do |dir|
      bin = fake_claude_bin(dir, "echo boom >&2; exit 3")
      e = assert_raises(GenerateError) { Claude.new(bin: bin).run([]) {} }
      assert_equal "claude cli failed (rc=3): boom", e.message

      # the second closes stdout but lingers: the timeout has to cover the wait too.
      ["exec sleep 5", "exec >&-; exec sleep 5"].each do |body|
        bin = fake_claude_bin(dir, body)
        assert_quick do
          e = assert_raises(GenerateError) { Claude.new(bin: bin, timeout: 0.2).run([]) {} }
          assert_equal "claude cli timed out after 0.2s", e.message
        end
      end

      e = assert_raises(GenerateError) { Claude.new(bin: File.join(dir, "nope")).run([]) {} }
      assert_match(/nope` cli not found on PATH\z/, e.message)

      bin = fake_claude_bin(dir, "kill -9 $$")
      e = assert_raises(GenerateError) { Claude.new(bin: bin).run([]) {} }
      assert_equal "claude cli failed (rc=-9): ", e.message
    end
  end

  test "claude: a raising reader still kills the child" do
    in_tmpdir do |dir|
      bin = fake_claude_bin(dir, "echo started; exec sleep 5")
      assert_quick do
        assert_raises(Errno::EPIPE) { Claude.new(bin: bin).run([]) { |_| raise Errno::EPIPE } }
      end
    end
  end

  test "claude: ctrl+c mid-stream cancels and reaps" do
    in_tmpdir do |dir|
      bin = fake_claude_bin(dir, "echo started; exec sleep 5")
      main = Thread.current
      assert_quick do
        e = assert_raises(GenerateCancelled) do
          Claude.new(bin: bin).run([]) { |_| Thread.new { sleep 0.1; main.raise(Interrupt) } }
        end
        assert_equal "aborted", e.message
      end
      assert_raises(Errno::ECHILD) { Process.wait(-1, Process::WNOHANG) }
    end
  end

  test "claude: :done returns at once, the child finishes on its own" do
    in_tmpdir do |dir|
      marker = File.join(dir, "finished")
      bin = fake_claude_bin(dir, "echo warned >&2; echo one; echo two; sleep 1; touch '#{marker}'")
      lines = []
      started = monotonic
      stderr = Claude.new(bin: bin).run([]) do |l|
        lines << l
        :done
      end
      assert_operator monotonic - started, :<, 0.7
      assert_equal "warned", stderr
      assert_equal ["one\n"], lines
      assert_quick { sleep 0.02 until File.exist?(marker) }
    end
  end

  test "claude: a child that lingers after :done still meets the timeout" do
    in_tmpdir do |dir|
      pidfile = File.join(dir, "pid")
      bin = fake_claude_bin(dir, "echo $$ > '#{pidfile}'; echo one; exec sleep 5")
      Claude.new(bin: bin, timeout: 1).run([]) { |_| :done }
      pid = Integer(File.read(pidfile))
      assert_quick { sleep 0.02 while alive?(pid) }
    end
  end

  # a zombie still answers signal 0, so this is false only once it's reaped too.
  def alive?(pid)
    Process.kill(0, pid)
    true
  rescue Errno::ESRCH
    false
  end

  test "ask_claude: stops reading at the result event" do
    late = ev("type" => "result", "structured_output" => { "tag" => "docs", "subject" => "late" })
    env, = fake_env(claude: FakeClaude.new(answer({ "tag" => "fix", "subject" => "x" }) + [late]))
    assert_equal({ "tag" => "fix", "subject" => "x" }, ask_claude(env, "p"))
  end

  test "server: over real http -- paths, bearer, json both ways" do
    with_http_stub([[200, '{"data":[{"id":"m1"},{"x":1},"junk"]}'], [200, '{"ok":true}']]) do |url, requests|
      server = OpenAICompat.new("#{url}/", api_key: "k")
      assert_equal ["m1"], server.models
      assert_equal({ "ok" => true }, server.chat({ "a" => 1 }))
      assert_match(%r{\AGET /v1/models HTTP}, requests[0][:head])
      assert_match(%r{\APOST /v1/chat/completions HTTP}, requests[1][:head])
      assert_match(/^authorization: Bearer k\r$/i, requests[1][:head])
      assert_equal '{"a":1}', requests[1][:body]
    end
    with_http_stub([[200, "{}"]]) do |url, requests|
      OpenAICompat.new(url, api_key: nil).chat({})
      refute_match(/^authorization:/i, requests[0][:head])
    end
  end

  test "server: error answers, junk, timeout, nobody listening" do
    {
      [500, %({"error":{"message":"bad schema\\nTraceback"}})] => "server answered 500: bad schema",
      [401, '{"error":"no key"}'] => "server answered 401: no key",
      [502, "<html>gateway</html>"] => "server answered 502: <html>gateway</html>",
      [200, "not json"] => 'server answered with something other than json: "not json"',
      [200, "[1]"] => "server answered with json that isn't an object: [1]",
    }.each do |response, want|
      with_http_stub([response]) do |url|
        e = assert_raises(GenerateError) { OpenAICompat.new(url, api_key: nil).chat({}) }
        assert_equal want, e.message
      end
    end
    with_http_stub([[200, "{}", 2]]) do |url|
      assert_quick do
        e = assert_raises(GenerateError) { OpenAICompat.new(url, timeout: 0.2, api_key: nil).chat({}) }
        assert_equal "server at #{url} timed out after 0.2s", e.message
      end
    end
    port = TCPServer.new("127.0.0.1", 0).then { |s| s.addr[1].tap { s.close } }
    e = assert_raises(GenerateError) { OpenAICompat.new("http://127.0.0.1:#{port}/v1", api_key: nil).models }
    assert_match(%r{\Acan't reach http://127\.0\.0\.1:#{port}/v1: .*refused}i, e.message)
  end

  # --- end to end ---

  test "e2e: stand-in claude, real repo, real commit" do
    in_repo do |dir|
      File.write("hello.txt", "hello\n")
      sh("git", "add", "--", "hello.txt")
      bin = fake_claude_bin(dir, "cat <<'EOF'\n#{answer({ "tag" => "feat", "scope" => "", "subject" => "greet the world" }).join("\n")}\nEOF")
      cfg = default_cfg.merge(yes: true)
      out = StringIO.new
      env = Env.new(git: Git.new, claude: Claude.new(bin: bin), log: Log.new(io: StringIO.new),
                    cfg: cfg, out: out, input: ->(_) { flunk "asked" })
      assert_equal 0, run(env)
      assert_equal "feat: greet the world\n\n", out.string
      assert_equal "feat: greet the world", last_message
      argv = File.read(File.join(dir, "argv"))
      assert_includes argv, "none of the last 0 conventional commits here has a scope"
      assert_includes argv, "  hello.txt (added)"
      assert_includes argv, "+hello"
    end
  end

  test "e2e: stand-in server, real repo, real commit" do
    in_repo do
      File.write("hello.txt", "hello\n")
      sh("git", "add", "--", "hello.txt")
      reply = JSON.generate(completion({ "tag" => "feat", "scope" => "", "subject" => "greet the world" }))
      with_http_stub([[200, '{"data":[{"id":"m1"}]}'], [200, reply]]) do |url, requests|
        env = Env.new(git: Git.new, claude: FakeClaude.new, server: OpenAICompat.new(url, api_key: nil),
                      log: Log.new(io: StringIO.new), cfg: default_cfg.merge(yes: true, base_url: url),
                      out: StringIO.new, input: ->(_) { flunk "asked" })
        assert_equal 0, run(env)
        assert_equal "feat: greet the world", last_message
        sent = JSON.parse(requests[1][:body])
        assert_equal "m1", sent["model"]
        assert_includes sent["messages"].last["content"], "+hello"
      end
    end
  end

  # --- runner ---

  def self_test
    color = $stdout.tty? && !ENV.key?("NO_COLOR")
    paint = ->(code, str) { color ? sgr(code, str) : str }
    failures = 0
    TESTS.each do |name, blk|
      print "#{name} ... "
      SelfTest.new.instance_exec(&blk)
      puts paint.call("32", "pass")
    rescue Minitest::Assertion, StandardError => e
      failures += 1
      puts paint.call("31", "fail")
      detail = e.is_a?(Minitest::Assertion) ? e.message : "#{e.class}: #{e.message}\n#{e.backtrace.first}"
      puts detail.gsub(/^/, "    ")
    end

    if failures.zero?
      puts paint.call("32", "self-test passed (#{TESTS.size})")
    else
      puts paint.call("31", "self-test failed (#{failures}/#{TESTS.size})")
    end
    failures.zero?
  end
end

ARGV.first == "--test" ? exit(self_test) : main(ARGV)
