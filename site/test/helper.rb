require "json"
require "minitest/autorun" unless $PROGRAM_NAME.end_with?("preview.rb")
require "tmpdir"
%w[toml index github render].each { |lib| require_relative "../lib/#{lib}" }

module SiteHelper
  PACKAGES = File.expand_path("../../packages", __dir__)
  README = File.read(File.join(__dir__, "fixtures/readme.html"), encoding: "UTF-8")
  SHA = "a" * 40
  OLD_SHA = "b" * 40

  module_function

  # Loads { "name.toml" => text } through a real directory.
  def load_index(files)
    Dir.mktmpdir do |dir|
      files.each { |name, text| File.binwrite(File.join(dir, name), text) }
      SpinSite::Index.load(dir)
    end
  end

  def package(name, *versions, repo: "https://github.com/o/r", extra: "")
    releases = versions.map { |v| "[[release]]\nversion = \"#{v}\"\nref = \"#{SHA}\"\n" }
    "name = \"#{name}\"\nrepo = \"#{repo}\"\n#{releases.join}#{extra}"
  end

  def spin(name = "demo", *versions, **options)
    versions = ["0.1.0"] if versions.empty?
    spins, warnings = load_index("#{name}.toml" => package(name, *versions, **options))
    spins.first or raise warnings.join("\n")
  end

  # Stands in for SpinSite::GitHub::HTTP. Routes map a URL fragment to a
  # [status, headers, body] response or an exception; other URLs are 404.
  class FakeHTTP
    attr_reader :requests

    def initialize(routes)
      @routes = routes
      @requests = []
    end

    def call(uri, headers)
      @requests << [uri.to_s, headers]
      _, response = @routes.find { |fragment, _| uri.to_s.include?(fragment) }
      raise response if response.is_a?(Class)
      response || [404, {}, "{}"]
    end
  end

  def realistic_http
    FakeHTTP.new(
      "/readme" => [200, {}, README],
      "/contents/spin.toml" => [200, {}, <<~TOML],
        [package]
        name = "redis"

        [dependencies]
        spinel-http = "~> 0.1"
        openssl = ">= 1.0.0"
        local = { path = "../local" }
        edge = { git = "https://github.com/o/edge", ref = "main" }
      TOML
      "/repos/" => [200, {}, JSON.generate(
        description: "Client library for the services that Spinel programs talk to, tested against each release",
        license: { spdx_id: "MIT" }
      )]
    )
  end

  # Writes the whole site with the real index and made-up GitHub answers.
  def write_realistic_site(out)
    spins, = SpinSite::Index.load(PACKAGES)
    github = SpinSite::GitHub.new(token: nil, http: realistic_http)
    SpinSite::Render.new(spins, spins.to_h { |s| [s.name, github.details(s)] }).write(out)
  end
end
