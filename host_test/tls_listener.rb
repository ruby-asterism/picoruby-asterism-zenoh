# The receiving side of `rake test_tls`: a client of a zenohd over mutual
# TLS that answers queries and takes puts larger than a batch, so what the
# router sends it comes in fragments (Z_BATCH_UNICAST_SIZE 2048).
#
#   mruby tls_listener.rb CERT_DIR LOCATOR
#
# CERT_DIR holds ca.pem.b64, a.pem.b64 and a.key.b64 (base64 of the PEMs,
# as Asterism::Credentials#zenoh_config gives them). Answers:
#   x/tls/echo      the size of the query's payload ("2000")
#   x/tls/back?n=N  N bytes (the other way: fragments the client sends)
#   x/tls/stop      the sizes of the puts received on x/tls/put, then exits
Z = Asterism::Zenoh
dir, locator = ARGV
cfg = { "transport/link/tls/root_ca_certificate_base64" => File.read("#{dir}/ca.pem.b64"),
        "transport/link/tls/connect_certificate_base64" => File.read("#{dir}/a.pem.b64"),
        "transport/link/tls/connect_private_key_base64" => File.read("#{dir}/a.key.b64"),
        "transport/link/tls/enable_mtls" => "true" }
s = Z::Session.open(locator, config: cfg)
q_echo = s.queryable("x/tls/echo")
q_back = s.queryable("x/tls/back")
q_stop = s.queryable("x/tls/stop")
sub = s.subscribe("x/tls/put")
puts "ready"
$stdout.flush
puts_seen = []
stop = false
t = Time.now
until stop || Time.now - t > 60
  s.poll
  q_echo.each_pending { |q| q.reply("x/tls/echo", q.payload.bytesize.to_s) }
  q_back.each_pending do |q|
    n = q.params.split("=", 2)[1].to_i
    q.reply("x/tls/back", "r" * n)
  end
  sub.each_pending { |_k, payload, _a| puts_seen << payload.bytesize }
  q_stop.each_pending do |q|
    q.reply("x/tls/stop", puts_seen.join(","))
    stop = true
  end
  usleep 2000
end
# Let the last reply go out before the session closes.
t = Time.now
while Time.now - t < 0.3
  s.poll
  usleep 2000
end
puts "reconnecting #{s.reconnecting?}"
s.close
