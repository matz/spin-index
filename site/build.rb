# ruby site/build.rb [--offline] [--packages DIR] [--out DIR]
require "optparse"
%w[index github render].each { |lib| require_relative "lib/#{lib}" }

def warning(message)
  # A workflow command ends at the line's end, so a message must not hold one.
  return warn("warning: #{message}") unless ENV["GITHUB_ACTIONS"] == "true"
  puts "::warning::#{message.gsub("%", "%25").gsub("\r", "%0D").gsub("\n", "%0A")}"
end

offline = false
packages = File.expand_path("../packages", __dir__)
out = File.join(__dir__, "_out")
OptionParser.new do |options|
  options.on("--offline", "Skip GitHub: no descriptions, licenses, dependencies or READMEs") { offline = true }
  options.on("--packages DIR", "The index files to read") { |dir| packages = dir }
  options.on("--out DIR", "Where to write the site (cleaned first)") { |dir| out = File.expand_path(dir) }
end.parse!

spins, warnings = SpinSite::Index.load(packages)
warnings.each { |message| warning(message) }
abort "no spins loaded" if spins.empty?
abort "#{out} has other files in it" unless !Dir.exist?(out) || Dir.empty?(out) || File.exist?(File.join(out, "404.html"))

github = SpinSite::GitHub.new(token: ENV["GITHUB_TOKEN"])
details = offline ? {} : spins.to_h { |spin| [spin.name, github.details(spin)] }
github.warnings.each { |message| warning(message) }

FileUtils.rm_rf(out, secure: true)
SpinSite::Render.new(spins, details, site_url: ENV["SITE_URL"] || SpinSite::Render::SITE_URL).write(out)
puts "#{spins.size} spins written to #{out}"
