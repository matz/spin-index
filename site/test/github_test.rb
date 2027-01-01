require_relative "helper"

class GitHubTest < Minitest::Test
  include SiteHelper

  NOTHING = { description: nil, license: nil, stars: nil, forks: nil, commits: nil, last_commit: nil, contributors: nil,
              dependencies: nil, readme_html: nil }.freeze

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
               "/readme" => [200, {}, "<p>caf\u00e9</p>".b],
               "/contributors" => [200, {}, "[{}]"] }.merge(commits)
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
                  "https://api.github.com/repos/o/r/readme?ref=#{SHA}",
                  "https://api.github.com/repos/o/r/commits?per_page=1",
                  "https://api.github.com/repos/o/r/contributors?per_page=1&anon=1"].sort, urls.sort
    assert_equal "application/vnd.github.html+json", @http.requests.to_h.find { |url, _| url.include?("/readme") }.last["Accept"]
    assert(@http.requests.all? { |_, headers| headers["Authorization"] == "Bearer secret" })
  end

  def test_no_token_sends_no_authorization
    details({}, token: "")
    refute(@http.requests.any? { |_, headers| headers.key?("Authorization") })
  end

  def test_failures_become_nil_with_a_warning
    [[404, {}, "{}"], [403, {}, "{}"], Net::ReadTimeout, SocketError, [200, {}, "{oops"], [200, {}, "[]"]].each do |answer|
      assert_equal NOTHING, details({ "/repos/o/r/" => [404, {}, ""], "/repos/o/r" => answer })
      assert_equal 5, @github.warnings.size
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

  def commits(date: "2026-12-30T23:59:59Z", headers: {})
    { "/commits" => [200, headers, JSON.generate([{ commit: { committer: { date: } } }])] }
  end

  def pages(last, path = "commits")
    url = "https://api.github.com/repositories/7/#{path}?per_page=1&page="
    { "link" => %(<#{url}2>; rel="next", <#{url}#{last}>; rel="last") }
  end

  def test_statistics
    routes = commits(headers: pages(1234)).merge("/contributors" => [200, pages(56, "contributors"), "[{}]"])
    result = details(routes.merge(repo(stargazers_count: 0, forks_count: 7)))
    assert_equal({ stars: 0, forks: 7, commits: 1234, last_commit: "2026-12-30", contributors: 56 },
                 result.slice(:stars, :forks, :commits, :last_commit, :contributors))
  end

  def test_a_single_page_is_counted_by_its_entries
    result = details(commits.merge("/contributors" => [200, {}, "[]"]))
    assert_equal [1, 0], result.values_at(:commits, :contributors)
  end

  def test_bad_statistics_leave_the_rest
    result = details(repo(description: "Hi", stargazers_count: -1, forks_count: "9"))
    assert_equal ["Hi", nil, nil], result.values_at(:description, :stars, :forks)
    ["yesterday", "2026-02-31T00:00:00Z", nil, 5].each do |date|
      assert_equal [1, nil], details(commits(date:)).values_at(:commits, :last_commit)
    end
    assert_equal [1, nil], details({ "/commits" => [200, {}, '["x"]'] }).values_at(:commits, :last_commit)
    assert_nil details(commits(headers: { "link" => '<https://api.github.com/x?page=2>; rel="next"' }))[:commits]
    assert_equal [1, nil], details(commits.merge("/contributors" => [403, {}, "{}"])).values_at(:commits, :contributors)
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
      assert_equal 5, @http.requests.size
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
