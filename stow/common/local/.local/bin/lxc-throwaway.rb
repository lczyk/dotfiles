#!/usr/bin/env ruby
# frozen_string_literal: true

# lxc-throwaway -- throwaway ubuntu lxd containers, ready to ssh into.
#
# launches throwaway-<release>-NN on the current lxc remote, waits for it to
# boot, adds your ssh key, installs fish and prints (and copies) the ssh
# command. clean deletes every throwaway again.
#
# shells out to the user's `lxc` and openssh. the decisions are pure functions;
# everything with side effects (lxc, ssh, the clipboard, time, output) comes in
# through an Env, which `lxc-throwaway.rb --test` swaps for fakes to run the
# built-in self-test.

require "optparse"
require "json"
require "open3"
require "shellwords"

# clean ctrl+c: don't dump the open3 reader-thread backtrace.
Thread.report_on_exception = false

PREFIX = "throwaway-"

# seconds a new container gets to accept commands, and then to finish booting.
BOOT_TIMEOUT = 300

# seconds to wait for an ipv4 address once booted.
ADDRESS_TIMEOUT = 30

KEY_VAR = "LXC_THROWAWAY_SSH_KEY_PATH"
KNOWN_HOSTS_VAR = "LXC_THROWAWAY_KNOWN_HOSTS_PATH"

# --- command line -----------------------------------------------------------

class UsageError < StandardError; end

USAGE = <<~USAGE
  usage: lxc-throwaway.rb <command>

  manage throwaway ubuntu lxd containers on the current lxc remote.

  commands:
    new <release> [lxc launch options]   create one and print how to ssh in
    which [release]                      show the ssh command of each throwaway
    list                                 list the throwaways
    stop                                 stop the running throwaways
    clean                                delete every throwaway, running or not

  <release> is a codename or a version, whatever the ubuntu: remote carries.

  examples:
    lxc-throwaway.rb new noble
    lxc-throwaway.rb new 26.04 --vm -c limits.cpu=2

  environment:
    #{KEY_VAR}       ssh public key (*.pub) to let in
    #{KNOWN_HOSTS_VAR}   known_hosts file to keep up to date

  options:
USAGE

# returns [command, args]. raises UsageError on a bad command line. --help
# prints and exits straight away.
def parse_args(argv)
  parser = OptionParser.new do |o|
    o.banner = USAGE
    o.on("-h", "--help", "show this help") do
      puts o
      exit 0
    end
  end
  begin
    # order!, not parse!: whatever follows `new <release>` belongs to lxc.
    command, *args = parser.order(argv)
  rescue OptionParser::ParseError => e
    raise UsageError, "lxc-throwaway: #{e.message} (see --help)"
  end

  case command
  when nil then raise UsageError, parser.to_s
  when "new" then raise UsageError, "lxc-throwaway: new needs a release, e.g. noble or 24.04" if args.empty?
  when "which" then raise UsageError, "lxc-throwaway: which takes at most one release" if args.size > 1
  when "list", "stop", "clean" then raise UsageError, "lxc-throwaway: #{command} takes no arguments" if args.any?
  else raise UsageError, "lxc-throwaway: unknown command #{command.inspect} (see --help)"
  end

  if args.any? && !release?(args.first)
    raise UsageError, "lxc-throwaway: #{args.first.inspect} is not a release -- expected a codename (noble) or a version (24.04)"
  end
  [command, args]
end

def release?(str)
  str.match?(/\A([a-z]+|\d\d\.\d\d)\z/)
end

# --- output -----------------------------------------------------------------

def sgr(code, str)
  "\e[#{code}m#{str}\e[0m"
end

class Log
  def initialize(io:, color: false)
    @io = io
    @color = color
  end

  def info(msg) line("34", msg) end # blue
  def good(msg) line("32", msg) end # green
  def warn(msg) line("33", msg) end # yellow
  def bad(msg)  line("31", msg) end # red

  private

  def line(code, msg)
    tag = "[lxc-throwaway] "
    @io.write("#{@color ? sgr(code, tag) : tag}#{msg}\n")
  end
end

# --- side effects -----------------------------------------------------------

class ThrowawayError < StandardError; end

class Lxc
  def initialize(bin: "lxc")
    @bin = bin
  end

  def list
    out, err, status = Open3.capture3(@bin, "list", "--format", "json", stdin_data: "")
    raise ThrowawayError, "lxc list failed:\n#{err}#{out}" unless status.success?

    JSON.parse(out)
  rescue JSON::ParserError => e
    raise ThrowawayError, "lxc list gave bad json: #{e.message}"
  end

  def launch(image, name, extra)
    attached("launch", image, name, *extra)
  end

  # returns [combined output, exit code].
  def exec(name, *cmd, stdin: "")
    out, status = Open3.capture2e(@bin, "exec", name, "--", *cmd, stdin_data: stdin)
    [out, status.exitstatus || 128 + status.termsig.to_i]
  end

  def stop(names)
    attached("stop", *names)
  end

  def delete(names)
    attached("delete", "--force", *names)
  end

  private

  # lxc draws its own progress on the terminal. no stdin, since launch would
  # read it as the instance config.
  def attached(*args)
    system(@bin, *args, in: File::NULL)
  end
end

# the user's key and known_hosts file, both named by the environment.
class Ssh
  attr_reader :key_path, :known_hosts

  def initialize(key_path:, known_hosts:)
    @key_path = key_path
    @known_hosts = known_hosts
  end

  # raises unless both files are there, before anything gets created.
  def check
    require_file(KEY_VAR, @key_path, "your ssh public key")
    raise ThrowawayError, "#{KEY_VAR} must name a *.pub file, not #{@key_path}" unless @key_path.end_with?(".pub")

    require_file(KNOWN_HOSTS_VAR, @known_hosts, "your known_hosts file")
  end

  def public_key
    "#{File.read(@key_path).chomp}\n"
  end

  def forget(ip)
    return if @known_hosts.to_s.empty?

    Open3.capture2e("ssh-keygen", "-f", @known_hosts, "-R", ip)
  end

  # true once the host's keys are in known_hosts.
  def learn(ip)
    keys, _err, _status = Open3.capture3("ssh-keyscan", "-H", ip)
    return false if keys.empty?

    File.write(@known_hosts, keys, mode: "a")
    true
  end

  private

  def require_file(var, path, what)
    raise ThrowawayError, "#{var} is not set -- point it at #{what}" if path.to_s.empty?
    raise ThrowawayError, "#{var}: no such file: #{path}" unless File.file?(path)
  end
end

class Clipboard
  TOOLS = [%w[pbcopy], %w[wl-copy], %w[xclip -selection clipboard]].freeze

  # true if some tool took the text.
  def copy(text)
    TOOLS.any? do |cmd|
      IO.popen(cmd, "w", out: File::NULL, err: File::NULL) { |io| io.write(text) }
      $?.success?
    rescue Errno::ENOENT, Errno::EPIPE
      false
    end
  end
end

class Clock
  def now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  def sleep(seconds)
    Kernel.sleep(seconds)
  end
end

Env = Struct.new(:lxc, :ssh, :clipboard, :clock, :log, :out, keyword_init: true)

# --- decisions --------------------------------------------------------------

# instance names allow no dots, so 24.04 becomes 24-04.
def name_prefix(release)
  "#{PREFIX}#{release.tr(".", "-")}-"
end

def next_name(release, taken)
  (0..).lazy.map { |n| format("%s%02d", name_prefix(release), n) }.find { |name| !taken.include?(name) }
end

def throwaways(instances, release = nil)
  prefix = release ? name_prefix(release) : PREFIX
  instances.select { |i| i["name"].start_with?(prefix) }.sort_by { |i| i["name"] }
end

def running?(instance)
  instance["status"] == "Running"
end

# the instance's own global ipv4, or nil. bridges are skipped: docker or lxd
# running inside the instance adds some, and they aren't reachable from here.
def address(instance)
  nics = instance.dig("state", "network") || {}
  nics.reject { |nic, _| nic.match?(/\A(lo\z|docker|br-|lxdbr|virbr)/) }
      .flat_map { |_, data| data["addresses"] || [] }
      .find { |a| a["family"] == "inet" && a["scope"] == "global" }
      &.fetch("address")
end

def ssh_command(key_path, ip)
  key = key_path.to_s.empty? ? [] : ["-i", key_path]
  ["ssh", *key, "ubuntu@#{ip}"].shelljoin
end

# --- commands ---------------------------------------------------------------

# polls until the block returns something truthy, or raises after `seconds`.
def wait_for(env, seconds, what)
  deadline = env.clock.now + seconds
  loop do
    got = yield
    return got if got
    raise ThrowawayError, "gave up waiting for #{what} after #{seconds}s" if env.clock.now >= deadline

    env.clock.sleep(1)
  end
end

def exec!(env, name, what, *cmd, stdin: "")
  out, code = env.lxc.exec(name, *cmd, stdin: stdin)
  raise ThrowawayError, "failed to #{what} (exit #{code}):\n#{out}" unless code.zero?
end

def wait_booted(env, name)
  env.log.info "waiting for #{name} to boot"
  # a vm takes a while to run its agent, and refuses exec until then.
  wait_for(env, BOOT_TIMEOUT, "#{name} to accept commands") { env.lxc.exec(name, "true").last.zero? }

  out, code = env.lxc.exec(name, "timeout", BOOT_TIMEOUT.to_s, "cloud-init", "status", "--wait")
  raise ThrowawayError, "#{name} did not finish booting in #{BOOT_TIMEOUT}s" if code == 124

  env.log.warn "cloud-init finished with problems (exit #{code}): #{out.strip}" unless code.zero?
end

ADD_KEY = <<~SH
  set -e
  install -d -m 700 -o ubuntu -g ubuntu /home/ubuntu/.ssh
  cat >>/home/ubuntu/.ssh/authorized_keys
  chown ubuntu:ubuntu /home/ubuntu/.ssh/authorized_keys
  chmod 600 /home/ubuntu/.ssh/authorized_keys
SH

ADD_FISH = <<~SH
  set -e
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get upgrade -y
  apt-get install -y fish
  chsh -s /usr/bin/fish ubuntu
SH

def set_up(env, name)
  wait_booted(env, name)
  env.log.info "adding the ssh key and a password (ubuntu) for the ubuntu user"
  exec!(env, name, "set the password", "chpasswd", stdin: "ubuntu:ubuntu\n")
  exec!(env, name, "add the ssh key", "sh", "-c", ADD_KEY, stdin: env.ssh.public_key)

  env.log.info "upgrading packages and installing fish"
  out, code = env.lxc.exec(name, "sh", "-c", ADD_FISH)
  env.log.warn "no fish, the shell stays as it was (exit #{code}):\n#{out.lines.last(5).join}" unless code.zero?

  wait_for(env, ADDRESS_TIMEOUT, "an ipv4 address on #{name}") do
    instance = env.lxc.list.find { |i| i["name"] == name }
    instance && address(instance)
  end
end

def cmd_new(env, release, *extra)
  env.ssh.check
  name = next_name(release, env.lxc.list.map { |i| i["name"] })
  env.log.info "creating #{name}"
  raise ThrowawayError, "failed to launch #{name}" unless env.lxc.launch("ubuntu:#{release}", name, extra)

  begin
    ip = set_up(env, name)
  rescue ThrowawayError
    env.log.warn "#{name} is left half set up -- `lxc delete --force #{name}` removes it"
    raise
  end

  env.ssh.forget(ip)
  env.log.warn "no ssh host keys from #{ip}, so ssh will ask about them" unless env.ssh.learn(ip)
  command = ssh_command(env.ssh.key_path, ip)
  env.log.good "#{name} is up#{" (command copied)" if env.clipboard.copy(command)}"
  env.out.puts command
end

def cmd_which(env, release = nil)
  found = throwaways(env.lxc.list, release)
  raise ThrowawayError, "no throwaways#{" for #{release}" if release}" if found.empty?

  found.each do |instance|
    ip = address(instance)
    env.out.puts "#{instance["name"]}  #{ip ? ssh_command(env.ssh.key_path, ip) : "(#{instance["status"].downcase}, no address)"}"
  end
end

def cmd_list(env)
  throwaways(env.lxc.list).each { |i| env.out.puts i["name"] }
end

def cmd_stop(env)
  names = throwaways(env.lxc.list).select { |i| running?(i) }.map { |i| i["name"] }
  return env.log.info("nothing to stop") if names.empty?
  raise ThrowawayError, "lxc stop failed" unless env.lxc.stop(names)

  env.log.good "stopped #{names.join(", ")}"
end

def cmd_clean(env)
  found = throwaways(env.lxc.list)
  return env.log.info("nothing to clean") if found.empty?

  names = found.map { |i| i["name"] }
  raise ThrowawayError, "lxc delete failed" unless env.lxc.delete(names)

  found.filter_map { |i| address(i) }.each { |ip| env.ssh.forget(ip) }
  env.log.good "deleted #{names.join(", ")}"
end

# returns the exit code.
def run(env, command, args)
  send("cmd_#{command}", env, *args)
  0
rescue ThrowawayError => e
  env.log.bad e.message
  1
end

# --- main -------------------------------------------------------------------

def main(argv)
  command, args = begin
    parse_args(argv)
  rescue UsageError => e
    warn e.message
    exit 2
  end

  log = Log.new(io: $stderr, color: $stderr.tty? && !ENV.key?("NO_COLOR"))
  Signal.trap("INT") do
    $stderr.write("\n")
    log.warn "interrupted -- a half set up container stays until you clean"
    exit 130
  end

  ssh = Ssh.new(key_path: ENV.fetch(KEY_VAR, nil), known_hosts: ENV.fetch(KNOWN_HOSTS_VAR, nil))
  env = Env.new(lxc: Lxc.new, ssh: ssh, clipboard: Clipboard.new, clock: Clock.new, log: log, out: $stdout)
  exit run(env, command, args)
rescue Errno::ENOENT => e
  warn "lxc-throwaway: #{e.message}"
  exit 1
end

# --- self-test (lxc-throwaway.rb --test) ------------------------------------

if ARGV.first == "--test"
  require "minitest"
  require "stringio"
  require "tmpdir"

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

  # an in-memory remote. exec answers come from `replies`, matched on a word of
  # the command, each a queue whose last entry repeats. unmatched commands pass.
  class FakeLxc
    attr_reader :instances, :calls

    def initialize(instances = [], launch_ok: true, replies: {}, addresses: ["10.0.0.9"])
      @instances = instances
      @launch_ok = launch_ok
      @replies = replies
      @addresses = addresses
      @calls = []
    end

    def list
      @instances
    end

    def launch(image, name, extra)
      @calls << [:launch, image, name, extra]
      return false unless @launch_ok

      @instances += [{ "name" => name, "status" => "Running", "state" => { "network" => {
        "eth0" => { "addresses" => @addresses.map { |a| { "family" => "inet", "scope" => "global", "address" => a } } }
      } } }]
      true
    end

    def exec(name, *cmd, stdin: "")
      @calls << [:exec, name, cmd, stdin]
      _, queue = @replies.find { |word, _| cmd.join(" ").include?(word) }
      return ["", 0] unless queue

      queue.size > 1 ? queue.shift : queue.first
    end

    def stop(names)
      @calls << [:stop, names]
      true
    end

    def delete(names)
      @calls << [:delete, names]
      true
    end

    def called(kind)
      @calls.select { |c| c.first == kind }
    end
  end

  class FakeSsh
    attr_reader :key_path, :forgotten, :learned

    def initialize(key_path: "/k/id.pub", problem: nil, learns: true)
      @key_path = key_path
      @problem = problem
      @learns = learns
      @forgotten = []
      @learned = []
    end

    def check
      raise ThrowawayError, @problem if @problem
    end

    def public_key
      "ssh-ed25519 AAAA me\n"
    end

    def forget(ip)
      @forgotten << ip
    end

    def learn(ip)
      @learned << ip
      @learns
    end
  end

  class FakeClipboard
    attr_reader :text

    def copy(text)
      @text = text
      true
    end
  end

  # sleeping advances the clock, so deadlines play out instantly.
  class FakeClock
    attr_reader :now

    def initialize
      @now = 0
    end

    def sleep(seconds)
      @now += seconds
      raise "fake clock ran away" if @now > 86_400
    end
  end

  def fake_env(lxc = FakeLxc.new, ssh: FakeSsh.new)
    Env.new(lxc: lxc, ssh: ssh, clipboard: FakeClipboard.new, clock: FakeClock.new,
            log: Log.new(io: StringIO.new), out: StringIO.new)
  end

  def log_of(env)
    env.log.instance_variable_get(:@io).string
  end

  def instance(name, status: "Running", nics: { "eth0" => "10.0.0.1" })
    network = nics&.transform_values do |ip|
      { "addresses" => [{ "family" => "inet6", "scope" => "global", "address" => "fd42::1" },
                        { "family" => "inet", "scope" => "global", "address" => ip }] }
    end
    { "name" => name, "status" => status, "state" => { "network" => network } }
  end

  # --- pure ---

  test "parse_args: commands and their arguments" do
    assert_equal ["new", ["noble"]], parse_args(%w[new noble])
    assert_equal ["which", []], parse_args(%w[which])
    assert_equal ["which", ["24.04"]], parse_args(%w[which 24.04])
    assert_equal ["clean", []], parse_args(%w[clean])
  end

  test "parse_args: options after the release go to lxc untouched" do
    args = %w[new noble --vm -c limits.cpu=2 -h]
    assert_equal ["new", args.drop(1)], parse_args(args)
  end

  test "parse_args: rejects bad command lines" do
    [[], %w[new], %w[frob], %w[list x], %w[clean noble], %w[stop x], %w[which a b], %w[new --vm],
     %w[new Noble], %w[new images:debian/13], %w[which 24], %w[--nope]].each do |argv|
      assert_raises(UsageError, argv.inspect) { parse_args(argv) }
    end
  end

  test "next_name: first free number, dots folded" do
    assert_equal "throwaway-noble-00", next_name("noble", [])
    assert_equal "throwaway-noble-02", next_name("noble", %w[throwaway-noble-00 throwaway-noble-01 throwaway-noble-03])
    assert_equal "throwaway-24-04-00", next_name("24.04", ["throwaway-noble-00"])
  end

  test "throwaways: only ours, by release, sorted" do
    all = %w[throwaway-noble-01 web my-throwaway-noble-00 throwaway-jammy-00 throwaway-noble-00].map { |n| instance(n) }
    assert_equal %w[throwaway-jammy-00 throwaway-noble-00 throwaway-noble-01], throwaways(all).map { |i| i["name"] }
    assert_equal %w[throwaway-noble-00 throwaway-noble-01], throwaways(all, "noble").map { |i| i["name"] }
    assert_empty throwaways(all, "nob")
  end

  test "address: global ipv4 of a real nic" do
    assert_equal "10.0.0.1", address(instance("a"))
    assert_equal "10.0.0.2", address(instance("a", nics: { "lo" => "127.0.0.1", "docker0" => "172.17.0.1", "enp5s0" => "10.0.0.2" }))
    assert_nil address(instance("a", nics: { "lo" => "127.0.0.1" }))
    assert_nil address(instance("a", nics: nil))
    assert_nil address({ "name" => "a", "state" => nil })
  end

  test "ssh_command: quotes the key path, does without one" do
    assert_equal "ssh -i /k/id.pub ubuntu@10.0.0.1", ssh_command("/k/id.pub", "10.0.0.1")
    assert_equal "ssh -i /my\\ keys/id.pub ubuntu@10.0.0.1", ssh_command("/my keys/id.pub", "10.0.0.1")
    assert_equal "ssh ubuntu@10.0.0.1", ssh_command(nil, "10.0.0.1")
  end

  # --- new ---

  test "new: launches, sets up, prints and copies the ssh command" do
    lxc = FakeLxc.new([instance("throwaway-noble-00")])
    env = fake_env(lxc)
    assert_equal 0, run(env, "new", ["noble", "--vm"])
    assert_equal [[:launch, "ubuntu:noble", "throwaway-noble-01", ["--vm"]]], lxc.called(:launch)
    assert(lxc.called(:exec).all? { |c| c[1] == "throwaway-noble-01" })
    assert_includes lxc.called(:exec).map(&:last), "ubuntu:ubuntu\n"
    assert_includes lxc.called(:exec).map(&:last), "ssh-ed25519 AAAA me\n"
    assert_equal ["10.0.0.9"], env.ssh.forgotten
    assert_equal ["10.0.0.9"], env.ssh.learned
    assert_equal "ssh -i /k/id.pub ubuntu@10.0.0.9\n", env.out.string
    assert_equal env.out.string.chomp, env.clipboard.text
  end

  test "new: bad ssh settings stop it before anything is created" do
    lxc = FakeLxc.new
    env = fake_env(lxc, ssh: FakeSsh.new(problem: "no key"))
    assert_equal 1, run(env, "new", ["noble"])
    assert_empty lxc.calls
    assert_match(/no key/, log_of(env))
  end

  test "new: failed launch" do
    lxc = FakeLxc.new(launch_ok: false)
    env = fake_env(lxc)
    assert_equal 1, run(env, "new", ["warty"])
    assert_empty lxc.called(:exec)
    assert_match(/failed to launch throwaway-warty-00/, log_of(env))
    refute_match(/half set up/, log_of(env))
  end

  test "new: waits for a vm that refuses exec at first" do
    env = fake_env(FakeLxc.new(replies: { "true" => [["", 255], ["", 255], ["", 0]] }))
    assert_equal 0, run(env, "new", ["noble"])
    assert_equal 2, env.clock.now
  end

  test "new: gives up on a container that never answers, and says how to remove it" do
    env = fake_env(FakeLxc.new(replies: { "true" => [["", 255]] }))
    assert_equal 1, run(env, "new", ["noble"])
    assert_equal BOOT_TIMEOUT, env.clock.now
    assert_match(/gave up waiting for throwaway-noble-00 to accept commands/, log_of(env))
    assert_match(/lxc delete --force throwaway-noble-00/, log_of(env))
  end

  test "new: cloud-init timing out is fatal, a degraded finish is a warning" do
    env = fake_env(FakeLxc.new(replies: { "cloud-init" => [["", 124]] }))
    assert_equal 1, run(env, "new", ["noble"])
    assert_match(/did not finish booting/, log_of(env))

    env = fake_env(FakeLxc.new(replies: { "cloud-init" => [["status: done\n", 2]] }))
    assert_equal 0, run(env, "new", ["noble"])
    assert_match(/cloud-init finished with problems \(exit 2\): status: done$/, log_of(env))
  end

  test "new: failing to add the key is fatal, failing to add fish isn't" do
    env = fake_env(FakeLxc.new(replies: { "authorized_keys" => [["disk full", 1]] }))
    assert_equal 1, run(env, "new", ["noble"])
    assert_match(/failed to add the ssh key \(exit 1\):\ndisk full/, log_of(env))
    assert_empty env.out.string

    env = fake_env(FakeLxc.new(replies: { "apt-get" => [["E: no network", 100]] }))
    assert_equal 0, run(env, "new", ["noble"])
    assert_match(/no fish.*\nE: no network/, log_of(env))
    refute_empty env.out.string
  end

  test "new: no address, or no host keys" do
    env = fake_env(FakeLxc.new(addresses: []))
    assert_equal 1, run(env, "new", ["noble"])
    assert_match(/gave up waiting for an ipv4 address/, log_of(env))

    env = fake_env(ssh: FakeSsh.new(learns: false))
    assert_equal 0, run(env, "new", ["noble"])
    assert_match(/no ssh host keys from 10.0.0.9/, log_of(env))
  end

  # --- which, list, stop, clean ---

  def mixed
    [instance("web"), instance("throwaway-noble-00", nics: { "eth0" => "10.0.0.5" }),
     instance("throwaway-jammy-00", status: "Stopped", nics: nil)]
  end

  test "which: ssh commands, or the state of a container without an address" do
    env = fake_env(FakeLxc.new(mixed))
    assert_equal 0, run(env, "which", [])
    assert_equal "throwaway-jammy-00  (stopped, no address)\nthrowaway-noble-00  ssh -i /k/id.pub ubuntu@10.0.0.5\n", env.out.string

    env = fake_env(FakeLxc.new(mixed))
    assert_equal 1, run(env, "which", ["focal"])
    assert_match(/no throwaways for focal/, log_of(env))
  end

  test "list: names only" do
    env = fake_env(FakeLxc.new(mixed))
    assert_equal 0, run(env, "list", [])
    assert_equal "throwaway-jammy-00\nthrowaway-noble-00\n", env.out.string
  end

  test "stop: running throwaways only" do
    lxc = FakeLxc.new(mixed)
    assert_equal 0, run(fake_env(lxc), "stop", [])
    assert_equal [[:stop, ["throwaway-noble-00"]]], lxc.calls
  end

  test "clean: every throwaway and nothing else" do
    lxc = FakeLxc.new(mixed)
    env = fake_env(lxc)
    assert_equal 0, run(env, "clean", [])
    assert_equal [[:delete, %w[throwaway-jammy-00 throwaway-noble-00]]], lxc.calls
    assert_equal ["10.0.0.5"], env.ssh.forgotten
  end

  test "stop and clean: nothing of ours, nothing called" do
    %w[stop clean].each do |command|
      lxc = FakeLxc.new([instance("web")])
      assert_equal 0, run(fake_env(lxc), command, [])
      assert_empty lxc.calls
    end
  end

  # --- the real Lxc and Ssh, against a stub binary and temp files ---

  # a stub that logs its arguments and stdin, then runs `body`.
  def with_stub(body)
    Dir.mktmpdir do |dir|
      bin = File.join(dir, "lxc")
      File.write(bin, "#!/bin/sh\nprintf '%s\\n' \"$@\" >'#{dir}/args'\ncat >'#{dir}/stdin'\n#{body}\n")
      File.chmod(0o755, bin)
      yield Lxc.new(bin: bin), ->(file) { File.read(File.join(dir, file)) }
    end
  end

  test "Lxc: list parses json, reports failure and garbage" do
    with_stub(%q(echo '[{"name":"a"}]')) { |lxc, _| assert_equal [{ "name" => "a" }], lxc.list }
    with_stub("echo nope >&2; exit 1") { |lxc, _| assert_match(/nope/, assert_raises(ThrowawayError) { lxc.list }.message) }
    with_stub("echo '<html>'") { |lxc, _| assert_match(/bad json/, assert_raises(ThrowawayError) { lxc.list }.message) }
  end

  test "Lxc: exec passes stdin and returns output and exit code" do
    with_stub("echo out; echo err >&2; exit 3") do |lxc, read|
      assert_equal ["out\nerr\n", 3], lxc.exec("c", "sh", "-c", "x y", stdin: "in\n")
      assert_equal "exec\nc\n--\nsh\n-c\nx y\n", read.call("args")
      assert_equal "in\n", read.call("stdin")
    end
  end

  test "Lxc: launch and delete arguments" do
    with_stub("") do |lxc, read|
      assert lxc.launch("ubuntu:noble", "c", ["--vm"])
      assert_equal "launch\nubuntu:noble\nc\n--vm\n", read.call("args")
      assert lxc.delete(%w[a b])
      assert_equal "delete\n--force\na\nb\n", read.call("args")
    end
  end

  test "Ssh: check names the variable at fault" do
    Dir.mktmpdir do |dir|
      pub, private_key, hosts = %w[id.pub id known_hosts].map { |f| File.join(dir, f).tap { |p| File.write(p, "x") } }
      Ssh.new(key_path: pub, known_hosts: hosts).check
      {
        [nil, hosts] => /#{KEY_VAR} is not set/,
        ["#{dir}/gone.pub", hosts] => /#{KEY_VAR}: no such file/,
        [private_key, hosts] => /\*\.pub/,
        [pub, ""] => /#{KNOWN_HOSTS_VAR} is not set/
      }.each do |(key, known), message|
        assert_match(message, assert_raises(ThrowawayError) { Ssh.new(key_path: key, known_hosts: known).check }.message)
      end
    end
  end

  test "Ssh: public_key ends in exactly one newline" do
    Dir.mktmpdir do |dir|
      ["k", "k\n"].each do |text|
        File.write("#{dir}/id.pub", text)
        assert_equal "k\n", Ssh.new(key_path: "#{dir}/id.pub", known_hosts: nil).public_key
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
