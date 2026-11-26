# picoruby-asterism-zenoh: checks that run on a PC, without a board.
#
#   rake               fetch, build, test (the default)
#   rake zenoh:fetch   clone the zenoh-pico release pinned in ZENOH_PICO_PIN
#                      into vendor/zenoh-pico (where mrbgem.rake looks)
#   rake mruby:fetch   clone the mruby pinned in host_test/MRUBY_PIN into vendor/mruby
#   rake build         build mruby with this gem for the host (POSIX platform)
#   rake test          run host_test/test_zenoh.rb against host_test/listener.rb,
#                      two mruby processes talking over a local TCP peer link
#   rake test_cruby    encoding, publishers and the router's timestamps
#                      against zenoh-c (CRuby + an asterism-zenoh checkout,
#                      ../asterism-zenoh or ASTERISM_ZENOH_DIR)
#   rake test_tls      messages in fragments (up to 16 KB) both ways through
#                      a zenohd over mutual TLS: the build with TLS links on,
#                      over the Mbed TLS pinned in host_test/MBEDTLS_PIN
#                      (needs docker, cmake and CRuby's openssl)
#   rake clean         remove the build (vendor/ stays)
#
# Environment overrides: ZENOH_PICO_DIR (a zenoh-pico checkout; mrbgem.rake
# reads it too), MRUBY_DIR (an mruby checkout) and MBEDTLS_DIR (an Mbed TLS
# 3.x checkout, for test_tls). Nothing here is needed to use the gem: a
# PicoRuby / mruby build only reads mrbgem.rake.
require "fileutils"
require "rbconfig"
require "socket"
require "timeout"

ROOT = __dir__
VENDOR = File.join(ROOT, "vendor")
BUILD_DIR = File.join(ROOT, "tmp", "mruby_build")
ZENOH_PICO_DIR = ENV["ZENOH_PICO_DIR"].to_s.empty? ? File.join(VENDOR, "zenoh-pico") : File.expand_path(ENV["ZENOH_PICO_DIR"])
MRUBY_DIR = ENV["MRUBY_DIR"].to_s.empty? ? File.join(VENDOR, "mruby") : File.expand_path(ENV["MRUBY_DIR"])
MBEDTLS_DIR = ENV["MBEDTLS_DIR"].to_s.empty? ? File.join(VENDOR, "mbedtls") : File.expand_path(ENV["MBEDTLS_DIR"])
TLS_BUILD_DIR = File.join(ROOT, "tmp", "mruby_build_tls")

# Pin files are plain `key: value` lines with # comments.
def read_pin(path)
  pin = {}
  File.readlines(path).each do |line|
    next if line.strip.empty? || line.start_with?("#")
    k, v = line.split(":", 2)
    pin[k.strip] = v.strip if v
  end
  abort "broken pin file #{path}" unless pin["repo"] && pin["commit"]
  pin
end

# Clones repo at the pinned commit into dir (shallow), or moves an existing
# clone there. Leaves the checkout detached at the commit.
def fetch_pinned(pin, dir)
  if Dir.exist?(File.join(dir, ".git"))
    head = `git -C #{dir} rev-parse HEAD 2>/dev/null`.strip
    return if head == pin["commit"]
  else
    FileUtils.mkdir_p(dir)
    sh "git", "-C", dir, "init", "-q"
    sh "git", "-C", dir, "remote", "add", "origin", pin["repo"]
  end
  sh "git", "-C", dir, "fetch", "-q", "--depth", "1", "origin", pin["commit"]
  sh "git", "-C", dir, "checkout", "-q", "--detach", pin["commit"]
  head = `git -C #{dir} rev-parse HEAD`.strip
  abort "#{dir} is at #{head}, expected #{pin['commit']}" unless head == pin["commit"]
end

def zenoh_pico_pin
  read_pin(File.join(ROOT, "ZENOH_PICO_PIN"))
end

namespace :zenoh do
  desc "Clone the pinned zenoh-pico release into vendor/zenoh-pico"
  task :fetch do
    next unless ENV["ZENOH_PICO_DIR"].to_s.empty?
    pin = zenoh_pico_pin
    fetch_pinned(pin, ZENOH_PICO_DIR)
    puts "zenoh-pico #{pin['tag']} (#{pin['commit'][0, 12]}) in #{ZENOH_PICO_DIR}"
  end
end

namespace :mruby do
  desc "Clone the mruby pinned in host_test/MRUBY_PIN into vendor/mruby"
  task :fetch do
    next unless ENV["MRUBY_DIR"].to_s.empty?
    pin = read_pin(File.join(ROOT, "host_test", "MRUBY_PIN"))
    fetch_pinned(pin, MRUBY_DIR)
    puts "mruby #{pin['commit'][0, 12]} in #{MRUBY_DIR}"
  end
end

namespace :mbedtls do
  desc "Clone the Mbed TLS pinned in host_test/MBEDTLS_PIN into vendor/mbedtls"
  task :fetch do
    next unless ENV["MBEDTLS_DIR"].to_s.empty?
    pin = read_pin(File.join(ROOT, "host_test", "MBEDTLS_PIN"))
    fetch_pinned(pin, MBEDTLS_DIR)
    # Its CMake build reads the framework submodule (build scripts only).
    unless File.exist?(File.join(MBEDTLS_DIR, "framework", "CMakeLists.txt"))
      sh "git", "-C", MBEDTLS_DIR, "submodule", "update", "-q", "--init", "--depth", "1", "framework"
    end
    puts "Mbed TLS #{pin['tag']} (#{pin['commit'][0, 12]}) in #{MBEDTLS_DIR}"
  end

  # The three libraries, built out of the source tree with Mbed TLS's
  # default configuration (TLS 1.3 and PSA on), without its tests and
  # programs.
  task build: :fetch do
    out = File.join(ROOT, "tmp", "mbedtls_build")
    FileUtils.mkdir_p(out)
    sh "cmake", "-S", MBEDTLS_DIR, "-B", out, "-DCMAKE_BUILD_TYPE=Release", "-DENABLE_TESTING=OFF",
       "-DENABLE_PROGRAMS=OFF", "-DCMAKE_POSITION_INDEPENDENT_CODE=ON", "-Wno-dev", out: File::NULL
    sh "cmake", "--build", out, "-j", (ENV["JOBS"] || "8"), out: File::NULL
  end
end

def mruby_build(config, build_dir, extra_env = {})
  env = { "MRUBY_CONFIG" => File.join(ROOT, "host_test", config), "MRUBY_BUILD_DIR" => build_dir }.merge(extra_env)
  env["ZENOH_PICO_DIR"] = ZENOH_PICO_DIR unless ENV["ZENOH_PICO_DIR"].to_s.empty?
  jobs = ENV["JOBS"] || "8"
  Dir.chdir(MRUBY_DIR) { sh env, RbConfig.ruby, "-S", "rake", "-j#{jobs}", "all" }
end

desc "Build mruby with this gem for the host"
task build: ["zenoh:fetch", "mruby:fetch"] do
  mruby_build("build_config.rb", BUILD_DIR)
end

desc "Build mruby with this gem and TLS links for the host (tmp/mruby_build_tls)"
task build_tls: ["zenoh:fetch", "mruby:fetch", "mbedtls:build"] do
  mruby_build("build_config_tls.rb", TLS_BUILD_DIR,
              "MBEDTLS_INCLUDE" => File.join(MBEDTLS_DIR, "include"),
              "MBEDTLS_LIB" => File.join(ROOT, "tmp", "mbedtls_build", "library"))
end

def mruby_bin(build_dir = BUILD_DIR)
  bin = File.join(build_dir, "host", "bin", "mruby")
  abort "#{bin} not found (rake build)" unless File.executable?(bin)
  bin
end

def free_port
  s = TCPServer.new("127.0.0.1", 0)
  port = s.addr[1]
  s.close
  port
end

desc "Run the host test (two mruby processes over a local TCP peer link)"
task test: :build do
  bin = mruby_bin
  port = free_port
  listener = IO.popen([bin, File.join(ROOT, "host_test", "listener.rb"), port.to_s], err: [:child, :out])
  begin
    line = Timeout.timeout(10) { listener.gets }
    abort "listener did not start: #{line.inspect}" unless line&.start_with?("ready")
    puts "listener: #{line}"
    ok = system(bin, File.join(ROOT, "host_test", "test_zenoh.rb"), port.to_s, zenoh_pico_pin["tag"].to_s)
    abort "host test failed" unless ok
    # The test ends by stopping the listener (pz/in/stop).
    rest = Timeout.timeout(10) { listener.read }
    puts "listener: #{rest}" unless rest.to_s.empty?
  ensure
    begin
      Process.kill("TERM", listener.pid)
    rescue Errno::ESRCH
      nil
    end
    listener.close
  end
end

desc "Reconnection over a router that restarts (needs docker and the zenohd image of ZENOH_PICO_PIN's release)"
task test_reconnect: :build do
  bin = mruby_bin
  port = free_port
  image = ENV["ZENOHD_IMAGE"] || "eclipse/zenoh:#{zenoh_pico_pin["tag"]}"
  name = "pico-reconnect-#{Process.pid}"
  sh "docker run -d --rm --name #{name} -p 127.0.0.1:#{port}:7447 #{image} " \
     "--no-multicast-scouting -l tcp/0.0.0.0:7447 > /dev/null"
  locator = "tcp/127.0.0.1:#{port}"
  a = nil
  begin
    sleep 1.5
    a = IO.popen([bin, File.join(ROOT, "host_test", "reconnect_a.rb"), locator], err: [:child, :out])
    line = Timeout.timeout(10) { a.gets }
    abort "reconnect_a did not start: #{line.inspect}" unless line&.start_with?("ready")
    puts "a: #{line}"
    t = Time.now
    sh "docker restart -t 1 #{name} > /dev/null"
    puts "router restarted in #{(Time.now - t).round(2)} s"
    out = []
    Timeout.timeout(30) do
      while (l = a.gets)
        puts "a: #{l}"
        out << l
        break if l.start_with?("back", "closed")
      end
    end
    abort "no reconnection" unless out.last.to_s.start_with?("back")
    ok = system(bin, File.join(ROOT, "host_test", "reconnect_b.rb"), locator)
    rest = Timeout.timeout(15) { a.read }
    puts rest.lines.map { "a: #{_1}" }.join
    abort "the declarations did not come back" unless ok && rest.include?("summary 2 1 token-open")
    puts "reconnection: ok"
  ensure
    if a
      begin
        Process.kill("TERM", a.pid)
      rescue Errno::ESRCH
        nil
      end
      a.close
    end
    system("docker rm -f #{name} > /dev/null 2>&1")
  end
end

desc "Encoding, publishers and the router's timestamps against zenoh-c (needs CRuby and an asterism-zenoh checkout)"
task test_cruby: :build do
  bin = mruby_bin
  dir = ENV["ASTERISM_ZENOH_DIR"].to_s.empty? ? File.expand_path("../asterism-zenoh", ROOT) : File.expand_path(ENV["ASTERISM_ZENOH_DIR"])
  abort "asterism-zenoh not built at #{dir} (rake compile there, or set ASTERISM_ZENOH_DIR)" unless
    Dir.glob(File.join(dir, "lib", "asterism", "asterism_zenoh.*")).any?
  port = free_port
  router = IO.popen([RbConfig.ruby, "-I", File.join(dir, "lib"), File.join(ROOT, "host_test", "cruby_router.rb"),
                     port.to_s], err: [:child, :out])
  begin
    line = Timeout.timeout(15) { router.gets }
    abort "cruby_router did not start: #{line.inspect}" unless line&.start_with?("ready")
    ok = system(bin, File.join(ROOT, "host_test", "cruby_check.rb"), port.to_s)
    out = Timeout.timeout(25) { router.read }
    puts out.lines.map { "zenoh-c: #{_1}" }.join
    want = ['got x/pico/p p1 "\\x01" image/png true', "got x/pico/p p2 nil text/csv true",
            "got x/pico/s s1 nil application/cdr true", "got x/pico/n s2 nil zenoh/bytes true"]
    missing = want.reject { |w| out.include?(w) }
    abort "zenoh-c did not get: #{missing.inspect}" unless missing.empty?
    abort "test_cruby failed" unless ok
    puts "test_cruby: ok"
  ensure
    begin
      Process.kill("TERM", router.pid)
    rescue Errno::ESRCH
      nil
    end
    router.close
  end
end

# A throwaway CA, a certificate for the router (localhost) and two for the
# clients (a, b), ECDSA P-256 as the console issues them. The PEMs go to dir
# for zenohd, their base64 (*.b64) for the mruby clients.
def write_test_certs(dir)
  require "openssl"
  require "base64"
  FileUtils.mkdir_p(dir)
  now = Time.now
  make = lambda do |cn, issuer_cert, issuer_key, ca|
    key = OpenSSL::PKey::EC.generate("prime256v1")
    cert = OpenSSL::X509::Certificate.new
    cert.version = 2
    cert.serial = rand(1 << 64)
    cert.subject = OpenSSL::X509::Name.parse("/CN=#{cn}")
    cert.issuer = issuer_cert ? issuer_cert.subject : cert.subject
    cert.public_key = key
    cert.not_before = now - 3600
    cert.not_after = now + 86_400
    ef = OpenSSL::X509::ExtensionFactory.new
    ef.subject_certificate = cert
    ef.issuer_certificate = issuer_cert || cert
    if ca
      cert.add_extension(ef.create_extension("basicConstraints", "CA:TRUE", true))
      cert.add_extension(ef.create_extension("keyUsage", "keyCertSign,cRLSign", true))
    else
      cert.add_extension(ef.create_extension("basicConstraints", "CA:FALSE", true))
      cert.add_extension(ef.create_extension("subjectAltName", "DNS:#{cn}"))
    end
    cert.sign(issuer_key || key, OpenSSL::Digest.new("SHA256"))
    [cert, key]
  end
  ca_cert, ca_key = make.call("asterism-zenoh-test-ca", nil, nil, true)
  File.write(File.join(dir, "ca.pem"), ca_cert.to_pem)
  { "router" => "localhost", "a" => "a", "b" => "b" }.each do |name, cn|
    cert, key = make.call(cn, ca_cert, ca_key, false)
    File.write(File.join(dir, "#{name}.pem"), cert.to_pem)
    File.write(File.join(dir, "#{name}.key"), key.private_to_pem)
  end
  %w[ca.pem a.pem a.key b.pem b.key].each do |f|
    File.write(File.join(dir, "#{f}.b64"), Base64.strict_encode64(File.read(File.join(dir, f))))
  end
  # zenohd in the container runs as another user.
  Dir.glob(File.join(dir, "*")).each { File.chmod(0o644, _1) }
  File.chmod(0o755, dir)
end

desc "Messages in fragments both ways through a zenohd over mutual TLS (needs docker, cmake and CRuby's openssl)"
task test_tls: :build_tls do
  bin = mruby_bin(TLS_BUILD_DIR)
  dir = File.join(ROOT, "tmp", "tls_certs")
  FileUtils.rm_rf(dir)
  write_test_certs(dir)
  File.write(File.join(dir, "zenohd.json5"), <<~JSON5)
    {
      mode: "router",
      listen: { endpoints: ["tls/0.0.0.0:7447"] },
      scouting: { multicast: { enabled: false }, gossip: { enabled: false } },
      transport: { link: { tls: {
        root_ca_certificate: "/certs/ca.pem",
        listen_certificate: "/certs/router.pem",
        listen_private_key: "/certs/router.key",
        enable_mtls: true
      } } }
    }
  JSON5
  File.chmod(0o644, File.join(dir, "zenohd.json5"))
  port = free_port
  image = ENV["ZENOHD_IMAGE"] || "eclipse/zenoh:#{zenoh_pico_pin["tag"]}"
  name = "pico-tls-#{Process.pid}"
  sh "docker run -d --rm --name #{name} -p 127.0.0.1:#{port}:7447 -v #{dir}:/certs:ro #{image} " \
     "-c /certs/zenohd.json5 > /dev/null"
  locator = "tls/localhost:#{port}"
  listener = nil
  begin
    sleep 1.5
    listener = IO.popen([bin, File.join(ROOT, "host_test", "tls_listener.rb"), dir, locator], err: [:child, :out])
    lines = []
    Timeout.timeout(15) do
      while (l = listener.gets)
        lines << l
        break if l.start_with?("ready")
      end
    end
    abort "tls_listener did not start: #{lines.join.inspect}" unless lines.last.to_s.start_with?("ready")
    ok = system(bin, File.join(ROOT, "host_test", "tls_check.rb"), dir, locator)
    rest = Timeout.timeout(15) { listener.read }
    out = lines.join + rest.to_s
    puts out.lines.map { "listener: #{_1}" }.join
    handshakes = out.scan("TLS handshake").size
    abort "the listener connected #{handshakes} times (its link was lost)" unless handshakes == 1
    abort "the listener's link was lost" unless out.include?("reconnecting false")
    abort "test_tls failed" unless ok
    puts "test_tls: ok"
  ensure
    if listener
      begin
        Process.kill("TERM", listener.pid)
      rescue Errno::ESRCH
        nil
      end
      listener.close
    end
    system("docker rm -f #{name} > /dev/null 2>&1")
    FileUtils.rm_rf(dir)
  end
end

desc "Remove the host build (vendor/ stays)"
task :clean do
  FileUtils.rm_rf(File.join(ROOT, "tmp"))
end

task default: :test
