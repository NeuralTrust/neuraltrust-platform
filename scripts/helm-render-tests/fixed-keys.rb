# scripts/helm-render-tests/fixed-keys.rb CHART_COPY
#
# Rewrites a copy of the chart so that rendering it generates no RSA keys. Most
# of a `helm template` of this chart is Sprig searching for RSA primes
# (genPrivateKey, genCA, genSignedCert, genSelfSignedCert), so the render suite
# spends most of its CPU on keys no assertion looks inside. Each call is replaced
# by its Sprig *WithKey form, or by the key itself, using keys generated once per
# run with the sizes Sprig uses. Certificates are still issued and signed on
# every render: serials, validity, names and the CA chain stay as the chart makes
# them.
#
# Run only against a copy: scripts/test-helm-render.sh builds one in its temp
# directory. A generation call this script does not recognise fails the run, so a
# new one is never left generating keys or rewritten wrongly.

require "openssl"
require "json"

dir = ARGV.fetch(0)
abort "fixed-keys.rb: #{dir} is not a chart copy" unless File.file?(File.join(dir, "Chart.yaml"))
abort "fixed-keys.rb: refusing to rewrite a git checkout" if File.exist?(File.join(dir, ".git"))

def rsa(bits)
  pem = OpenSSL::PKey::RSA.new(bits).to_pem
  abort "fixed-keys.rb: expected a PKCS#1 key, as Sprig emits" unless pem.start_with?("-----BEGIN RSA PRIVATE KEY-----")
  # A Go template string literal: JSON's escapes are a subset of Go's.
  "(print #{pem.to_json})"
end

# genPrivateKey "rsa" is 4096-bit in Sprig; certificate keys are 2048-bit.
private_key = rsa(4096)
ca_key = rsa(2048)
leaf_key = rsa(2048)

GEN = /\bgen(PrivateKey|CA|SignedCert|SelfSignedCert)\b/
COMMENT = %r{\{\{-?\s*/\*.*?\*/\s*-?\}\}}m
ACTION = /\{\{.*?\}\}/m

rewritten = 0
leftover = []
Dir.glob(File.join(dir, "{templates,charts/*/templates}/**/*.{yaml,tpl}")).sort.each do |path|
  src = File.read(path)
  out = src
    .gsub(/(=\s*)genPrivateKey\s+"rsa"/) { "#{$1}#{private_key}" }
    .gsub(/(=\s*)genCA\b(.*?)(\s*-?\}\})/) { "#{$1}genCAWithKey#{$2} #{ca_key}#{$3}" }
    .gsub(/(=\s*)(genSignedCert|genSelfSignedCert)\b(.*?)(\s*-?\}\})/) { "#{$1}#{$2}WithKey#{$3} #{leaf_key}#{$4}" }
  if out != src
    File.write(path, out)
    rewritten += 1
  end
  out.gsub(COMMENT, "").scan(ACTION).each do |action|
    leftover << "#{path.delete_prefix("#{dir}/")}: #{action[0, 120]}" if action.match?(GEN)
  end
end

unless leftover.empty?
  abort "fixed-keys.rb: key generation this script does not rewrite; add its form here:\n  " + leftover.join("\n  ")
end
abort "fixed-keys.rb: no key generation found; the chart's generation calls changed shape" if rewritten.zero?
puts "fixed-keys.rb: #{rewritten} templates render with fixed keys"
