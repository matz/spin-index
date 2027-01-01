require_relative "helper"
require "open3"
require "rbconfig"

class RenderTest < Minitest::Test
  include SiteHelper

  BUILD = File.expand_path("../build.rb", __dir__)

  def page(spin, **details) = SpinSite::Render.new([spin], { spin.name => details }).spin_page(spin)
  def list(*spins, **options) = SpinSite::Render.new(spins, {}, **options).list_page

  def probe(result, detail: nil, spinel: "abc1234", version: "0.1.0")
    fields = { version:, spinel:, result:, date: "2026-12-01", detail: }.compact
    "[[probe]]\n" + fields.map { |key, value| "#{key} = #{value.to_json}\n" }.join
  end

  def build(*args, env: {})
    Open3.capture2e({ "GITHUB_ACTIONS" => nil, "SITE_URL" => nil }.merge(env), RbConfig.ruby, BUILD, *args)
  end

  def test_untrusted_text_is_escaped
    evil = "<script>alert(1)</script>\"'"
    html = page(spin(extra: probe("fail", detail: evil, spinel: evil)), description: evil, license: evil, dependencies: { evil => evil })
    refute_includes html, "<script>alert"
    assert_operator html.scan("&lt;script&gt;").size, :>=, 5
  end

  def test_only_https_links
    html = page(spin(repo: "javascript:alert(1)//github.com/o/r"))
    refute_match(/(href|src)="javascript:/, html)
    assert_includes html, "javascript:alert(1)"
    refute_includes page(spin(repo: "http://github.com/o/r")), 'href="http:'
  end

  def test_page_without_details
    html = page(spin)
    assert_includes html, "spin add demo <span>--version &quot;~&gt; 0.1&quot;</span>"
    assert_includes html, "README is not available"
    refute_includes html, "License"
  end

  def test_probe_states
    assert_includes page(spin), "No probe recorded"
    assert_match(/class="probe pass">pass</, page(spin(extra: probe("pass"))))
    html = page(spin(extra: probe("fail", detail: "link error")))
    assert_match(/class="probe fail">fail</, html)
    assert_includes html, "link error"
    assert_match(/class="probe fail">fail</, list(spin(extra: probe("fail"))))
  end

  def test_spinel_build_link_needs_a_hex_sha
    assert_includes page(spin(extra: probe("pass"))), 'href="https://github.com/matz/spinel/commit/abc1234"'
    refute_includes page(spin(extra: probe("pass", spinel: "../evil"))), "matz/spinel/commit"
  end

  def test_release_links_to_its_commit
    assert_includes page(spin), %(href="https://github.com/o/r/commit/#{SHA}")
    refute_includes page(spin(repo: "https://gitlab.com/o/r")), "/commit/"
  end

  def test_dependencies_link_to_registered_spins
    html = page(spin, dependencies: { "demo" => "*", "other" => "~> 1.0", "near" => "path" })
    assert_includes html, 'href="../demo/"'
    refute_includes html, "../other/"
    assert_includes html, "path"
    assert_includes page(spin, dependencies: {}), "None"
  end

  def test_site_links_are_relative_and_resolve
    Dir.mktmpdir do |out|
      write_realistic_site(out)
      pages = Dir[File.join(out, "**/*.html")] - [File.join(out, "404.html")]
      assert_operator pages.size, :>, 29
      pages.each do |file|
        File.read(file, encoding: "UTF-8").scan(/\s(?:href|src)="([^"]*)"/).flatten.each do |url|
          next if url.match?(/\A(https:|mailto:|data:|#)/)
          refute_match(%r{\A(/|[a-z]+:)}, url, file)
          target = File.expand_path(url, File.dirname(file))
          target = File.join(target, "index.html") if url.end_with?("/")
          assert File.file?(target), "#{file} links to missing #{url}"
        end
      end
    end
  end

  def test_404_uses_the_site_url
    assert_includes SpinSite::Render.new([spin], {}).not_found_page, 'href="https://matz.github.io/spin-index/"'
    html = SpinSite::Render.new([spin], {}, site_url: "https://x.test/base").not_found_page
    assert_includes html, 'href="https://x.test/base/assets/style.css"'
  end

  def test_pages_have_the_policy_and_nothing_inline
    write = Dir.mktmpdir { |out| write_realistic_site(out); Dir[File.join(out, "**/*.html")].map { |f| File.read(f, encoding: "UTF-8") } }
    write.each do |html|
      assert_includes html, %(content="default-src 'none'; style-src 'self'; script-src 'self'; img-src 'self' https: data:; base-uri 'none'; form-action 'none'")
      refute_match(/<style|\sstyle=|\son[a-z]+=|<script(?! src=)/, html)
    end
  end

  def test_offline_build
    Dir.mktmpdir do |dir|
      out = File.join(dir, "out")
      2.times do
        output, status = build("--offline", "--out", out)
        assert status.success?, output
        assert_equal Dir[File.join(PACKAGES, "*.toml")].size, Dir[File.join(out, "spins/*/index.html")].size
        File.write(File.join(out, "spins/stale"), "")
      end
      build("--offline", "--out", out)
      refute File.exist?(File.join(out, "spins/stale"))
    end
  end

  def test_build_refuses_to_clean_a_foreign_directory
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "precious"), "")
      _, status = build("--offline", "--out", dir)
      refute status.success?
      assert File.exist?(File.join(dir, "precious"))
    end
  end

  def test_build_fails_when_it_cannot_write
    _, status = build("--offline", "--out", "/dev/null/out")
    refute status.success?
  end
end
