# mruby build for the TLS host test (rake test_tls): the build of
# build_config.rb with TLS links on (Z_FEATURE_LINK_TLS=1), the stream
# ports/posix/zp_tls_posix.c over an Mbed TLS 3.x the Rakefile has built
# (MBEDTLS_INCLUDE: its include/, MBEDTLS_LIB: the directory with
# libmbedtls.a, libmbedx509.a and libmbedcrypto.a; its default
# configuration has TLS 1.3 and PSA, which a zenohd with mutual TLS needs).
mbedtls_inc = ENV["MBEDTLS_INCLUDE"].to_s
mbedtls_lib = ENV["MBEDTLS_LIB"].to_s
raise "build_config_tls.rb: set MBEDTLS_INCLUDE and MBEDTLS_LIB (rake test_tls does)" if
  mbedtls_inc.empty? || mbedtls_lib.empty?

MRuby::Build.new("host") do |conf|
  conf.toolchain :gcc
  conf.enable_debug
  conf.cc.flags << "-O1"

  conf.gem core: "mruby-bin-mruby"
  conf.gem core: "mruby-sleep"
  conf.gem core: "mruby-time"
  conf.gem core: "mruby-string-ext"
  conf.gem core: "mruby-array-ext"
  conf.gem core: "mruby-kernel-ext"
  conf.gem core: "mruby-sprintf"
  conf.gem core: "mruby-exit"
  conf.gem core: "mruby-io"
  conf.gem core: "mruby-enum-ext"
  conf.gem File.expand_path("..", __dir__) do |spec|
    spec.cc.defines << "Z_FEATURE_LINK_TLS=1"
    spec.cc.include_paths << mbedtls_inc
  end
  conf.linker.library_paths << mbedtls_lib
  conf.linker.libraries.concat(%w[mbedtls mbedx509 mbedcrypto])
end
