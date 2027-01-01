require "json"
require "minitest/autorun" unless $PROGRAM_NAME.end_with?("preview.rb")
require "tmpdir"
%w[toml index github render].each { |lib| require_relative "../lib/#{lib}" }

module SiteHelper
  PACKAGES = File.join(__dir__, "fixtures/packages")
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

  def realistic_http(seed)
    stats = seed != 1 # one spin has none
    FakeHTTP.new(
      "/readme" => [200, {}, README],
      "/commits" => stats ? [200, last_page(seed * 97 + 1), %([{"commit":{"committer":{"date":"2026-12-#{10 + seed % 20}T09:00:00Z"}}}])] : [500, {}, ""],
      "/contributors" => stats ? [200, last_page(seed + 1), "[{}]"] : [500, {}, ""],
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
        license: { spdx_id: "MIT" },
        **(stats ? { stargazers_count: [1204, 0, 1, 38][seed % 4] + seed / 4, forks_count: seed * 3 } : {})
      )]
    )
  end

  def last_page(number) = { "link" => %(<https://api.github.com/x?per_page=1&page=#{number}>; rel="last") }

  # Writes a whole site with made-up GitHub answers.
  def write_realistic_site(out, packages = PACKAGES)
    spins, = SpinSite::Index.load(packages)
    details = spins.each_with_index.to_h { |s, i| [s.name, SpinSite::GitHub.new(token: nil, http: realistic_http(i)).details(s)] }
    SpinSite::Render.new(spins, details).write(out)
  end
end
