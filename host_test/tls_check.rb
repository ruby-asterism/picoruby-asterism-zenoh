# The sending side of `rake test_tls` (see tls_listener.rb): queries and
# puts from 1,950 bytes (one batch) up to 16,000 (fragments, near
# Z_FRAG_MAX_SIZE 16384) go to the other client through the router over
# mutual TLS, and replies of the same sizes come back. Before the TLS stream
# took a read with no room as "nothing yet", the receiver shut its link
# down at the first message that came in fragments (the read after a full
# batch has len 0, and mbedtls_ssl_read() returns 0 for it).
#
#   mruby tls_check.rb CERT_DIR LOCATOR
Z = Asterism::Zenoh
dir, locator = ARGV
$fails = 0

def check(cond, what)
  return if cond
  $fails += 1
  puts "FAIL: #{what}"
end

def wait_get(s, g)
  t = Time.now
  until g.done? || Time.now - t > 4
    s.poll
    usleep 2000
  end
  g.each_reply.map { _1[1] }
end

cfg = { "transport/link/tls/root_ca_certificate_base64" => File.read("#{dir}/ca.pem.b64"),
        "transport/link/tls/connect_certificate_base64" => File.read("#{dir}/b.pem.b64"),
        "transport/link/tls/connect_private_key_base64" => File.read("#{dir}/b.key.b64"),
        "transport/link/tls/enable_mtls" => "true" }
s = Z::Session.open(locator, config: cfg)
# Let the router learn the other client's declarations.
t = Time.now
while Time.now - t < 0.5
  s.poll
  usleep 2000
end

sizes = [1_950, 2_000, 2_100, 4_000, 8_000, 12_000, 16_000]
# To the other client: a query's payload (what the console's calls are).
sizes.each do |n|
  rs = wait_get(s, s.get("x/tls/echo", payload: "q" * n, timeout: 3))
  check(rs == [n.to_s], "a #{n}-byte query over TLS: replies #{rs.inspect}")
end
# From it: replies of the same sizes.
sizes.each do |n|
  rs = wait_get(s, s.get("x/tls/back", params: "n=#{n}", timeout: 3))
  check(rs.map(&:bytesize) == [n], "a #{n}-byte reply over TLS: #{rs.map(&:bytesize)}")
end
# Puts.
sizes.each do |n|
  s.put("x/tls/put", "p" * n)
  s.poll
end
rs = wait_get(s, s.get("x/tls/stop", timeout: 3))
check(rs == [sizes.join(",")], "puts over TLS: #{rs.inspect}")
check(!s.reconnecting?, "the sender's link stayed up")
s.close
puts $fails == 0 ? "tls_check: ok" : "tls_check: #{$fails} failed"
exit($fails == 0 ? 0 : 1)
