require_relative "helper"

class GitHubTest < Minitest::Test
  include SiteHelper

  NOTHING = { description: nil, license: nil, dependencies: nil, readme_html: nil }.freeze

  def details(routes, spin: self.spin, token: "secret")
    @http = FakeHTTP.new(routes)
    @github = SpinSite::GitHub.new(token:, http: @http)
    @github.details(spin)
  end

  def repo(**json) = { "/repos/o/r/" => [404, {}, ""], "/repos/o/r" => [200, {}, JSON.generate(json)] }

  def readme(html, spin: self.spin)
    details({ "/readme" => [200, {}, html] }, spin:)[:readme_html]
  end

  def test_success
    routes = { "/contents/" => [200, {}, "[dependencies]\na = \"~> 1.0\"\nb = { path = \"../b\" }\nc = { git = \"https://x.test/c\" }\nd = { version = \"*\" }"],
               "/readme" => [200, {}, "<p>caf\u00e9</p>".b] }
    result = details(routes.merge(repo(description: "Hi", license: { spdx_id: "MIT" })))
    assert_equal "Hi", result[:description]
    assert_equal "MIT", result[:license]
    assert_equal({ "a" => "~> 1.0", "b" => "path", "c" => "git", "d" => "*" }, result[:dependencies])
    assert_equal "<p>caf\u00e9</p>", result[:readme_html]
    assert_empty @github.warnings
  end

  def test_requests
    details({})
    urls = @http.requests.map(&:first)
    assert_equal ["https://api.github.com/repos/o/r", "https://api.github.com/repos/o/r/contents/spin.toml?ref=#{SHA}",
                  "https://api.github.com/repos/o/r/readme?ref=#{SHA}"], urls
    assert_equal "application/vnd.github.html+json", @http.requests.last.last["Accept"]
    assert(@http.requests.all? { |_, headers| headers["Authorization"] == "Bearer secret" })
  end

  def test_no_token_sends_no_authorization
    details({}, token: "")
    refute(@http.requests.any? { |_, headers| headers.key?("Authorization") })
  end

  def test_failures_become_nil_with_a_warning
    [[404, {}, "{}"], [403, {}, "{}"], Net::ReadTimeout, SocketError, [200, {}, "{oops"], [200, {}, "[]"]].each do |answer|
      assert_equal NOTHING, details({ "/repos/o/r/" => [404, {}, ""], "/repos/o/r" => answer })
      assert_equal 3, @github.warnings.size
    end
  end

  def test_one_failure_leaves_the_rest
    result = details({ "/contents/" => Net::OpenTimeout, "/readme" => [200, {}, "<p>x</p>"] }.merge(repo(description: "Hi")))
    assert_equal ["Hi", nil, "<p>x</p>"], result.values_at(:description, :dependencies, :readme_html)
  end

  def test_missing_license_and_description
    assert_equal NOTHING, details(repo(license: nil, description: ""))
    assert_nil details(repo(license: { spdx_id: "NOASSERTION" }))[:license]
  end

  def test_dependencies
    parse = ->(toml) { details({ "/contents/" => [200, {}, toml] })[:dependencies] }
    assert_equal({}, parse.("[package]\nname = \"x\""))
    assert_nil parse.("dependencies = 1")
    assert_equal({ "a" => "*", "b" => "*" }, parse.("[dependencies]\na = 1\nb.version.x = 1"))
    assert_nil parse.("[dependencies]\nx.version#{".a" * 10_000} = 1")
    assert_nil parse.("not toml")
  end

  def test_follows_a_renamed_repository
    routes = { "/repositories/7" => [200, {}, '{"description":"Moved"}'],
               "/repos/o/r" => [301, { "location" => "https://api.github.com/repositories/7" }, ""] }
    assert_equal "Moved", details(routes)[:description]
  end

  def test_does_not_follow_redirects_elsewhere
    ["https://evil.test/x", "http://api.github.com/x", "https://api.github.com:444/x", "https://api.github.com.evil.test/", nil].each do |location|
      assert_equal NOTHING, details({ "/repos/o/r" => [302, { "location" => location }, ""] })
      assert_equal 3, @http.requests.size
    end
  end

  def test_redirect_loop_ends
    assert_equal NOTHING, details({ "" => [302, { "location" => "https://api.github.com/loop" }, ""] })
  end

  def test_other_hosts_are_not_fetched
    ["https://gitlab.com/o/r", "https://github.com.evil.test/o/r", "http://github.com/o/r", "https://github.com/o/..", "x"].each do |repo|
      assert_equal NOTHING, details({}, spin: spin(repo:))
      assert_empty @http.requests
    end
  end

  def test_git_suffix
    details({}, spin: spin(repo: "https://github.com/o/r.git"))
    assert_equal "https://api.github.com/repos/o/r", @http.requests.first.first
  end

  def test_link_rewriting
    blob = "https://github.com/o/r/blob/#{SHA}"
    raw = "https://raw.githubusercontent.com/o/r/#{SHA}"
    {
      '<a href="docs/a.md#x">' => %(<a href="#{blob}/docs/a.md#x">),
      '<a href="/LICENSE">' => %(<a href="#{blob}/LICENSE">),
      '<img alt="a > b" src="a.png">' => %(<img alt="a > b" src="#{raw}/a.png">),
      '<source srcset="a.png 1x, https://x.test/b.png 2x">' => %(<source srcset="#{raw}/a.png 1x, https://x.test/b.png 2x">),
      '<a href="#usage">' => '<a href="#user-content-usage">',
      '<a href="#user-content-fn-1">' => '<a href="#user-content-fn-1">',
      '<img data-src="a.png" style="max-width: 100%;">' => '<img data-src="a.png">'
    }.each { |html, expected| assert_equal expected, readme(html) }
    ['<a href="https://x.test/">', '<a href="mailto:a@b.test">', '<a href="//x.test/a">', '<p>href="a"</p>'].each do |html|
      assert_equal html, readme(html)
    end
  end

  def test_links_are_relative_to_a_nested_readme
    html = '<div id="readme" data-path="docs/README.md"><a href="a.md"></a><a href="/b.md"></a></div>'
    assert_includes readme(html), "/blob/#{SHA}/docs/a.md"
    assert_includes readme(html), "/blob/#{SHA}/b.md"
  end
end
