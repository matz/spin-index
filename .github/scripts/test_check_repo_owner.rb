# frozen_string_literal: true

# Run with: gem install perfect_toml && ruby .github/scripts/test_check_repo_owner.rb

require "minitest/autorun"
require_relative "check_repo_owner"

class RepoOwnerCheckTest < Minitest::Test
  FakeAPI = Struct.new(:responses) do
    def get(path, accept: nil) = responses[path]
  end

  PULL = {
    "number" => 7,
    "user" => { "login" => "alice", "id" => 1 },
    "head" => { "sha" => "HEAD" },
    "base" => { "ref" => "main" }
  }.freeze

  def self.repo(login, id, type = "User") = JSON.generate(owner: { login:, id:, type: })

  REPOS = {
    "repos/alice/x" => repo("alice", 1),
    "repos/bob/x" => repo("bob", 2),
    "repos/acme/x" => repo("acme", 3, "Organization"),
    "orgs/acme/public_members/alice" => "",
    "repos/other/x" => repo("other", 4, "Organization")
  }.freeze

  def toml(repo) = %(name = "x"\nrepo = "#{repo}"\n)

  def problems(files, head: {}, base: {})
    responses = REPOS.dup
    (files.each_slice(100).to_a << []).each.with_index(1) do |batch, page|
      responses["repos/i/i/pulls/7/files?per_page=100&page=#{page}"] = JSON.generate(batch)
    end
    head.each { |path, body| responses["repos/i/i/contents/#{path}?ref=HEAD"] = body }
    base.each { |path, body| responses["repos/i/i/contents/#{path}?ref=main"] = body }
    RepoOwnerCheck.new(FakeAPI.new(responses), "i/i", PULL).run.values.compact
  end

  def added(body)
    problems([{ filename: "packages/x.toml", status: "added" }], head: { "packages/x.toml" => body })
  end

  def assert_problem(text, problems)
    assert_equal 1, problems.size, problems.inspect
    assert_includes problems.first, text
  end

  def test_owner
    %w[alice/x alice/x.git alice/x/].each do |path|
      assert_empty added(toml("https://github.com/#{path}"))
    end
  end

  def test_public_organization_member
    assert_empty added(toml("https://github.com/acme/x"))
  end

  def test_someone_elses_repository
    assert_problem "owned by bob", added(toml("https://github.com/bob/x"))
  end

  def test_not_an_organization_member
    assert_problem "not a public member", added(toml("https://github.com/other/x"))
  end

  def test_missing_repository
    assert_problem "does not exist", added(toml("https://github.com/alice/none"))
  end

  def test_unsupported_urls
    [
      "https://gitlab.com/alice/x",
      "https://github.com.evil.example/alice/x",
      "https://github.com/alice/..",
      "https://github.com/alice/x/../../bob/x",
      "https://github.com/alice/x?y",
      'https://github.com/alice/x\nhttps://github.com/bob/x',
      'https://github.com/alice/x\n'
    ].each { |url| assert_problem "cannot be checked", added(toml(url)) }
  end

  def test_invalid_files
    assert_problem "not valid TOML", added("repo = ")
    assert_problem "not valid TOML", added("\xff".b)
    assert_problem "`repo` is missing", added('name = "x"')
  end

  def test_repointing_someone_elses_package
    assert_problem "owned by bob", problems(
      [{ filename: "packages/x.toml", status: "modified" }],
      head: { "packages/x.toml" => toml("https://github.com/alice/x") },
      base: { "packages/x.toml" => toml("https://github.com/bob/x") }
    )
  end

  def test_removing_someone_elses_package
    assert_problem "owned by bob", problems(
      [{ filename: "packages/x.toml", status: "removed" }],
      base: { "packages/x.toml" => toml("https://github.com/bob/x") }
    )
  end

  def test_moving_someone_elses_package_away
    assert_problem "owned by bob", problems(
      [{ filename: "old/x.toml", previous_filename: "packages/x.toml", status: "renamed" }],
      base: { "packages/x.toml" => toml("https://github.com/bob/x") }
    )
  end

  def test_other_files_are_ignored
    assert_empty problems([{ filename: "README.md", status: "modified" }])
  end

  def test_every_page_of_files_is_checked
    files = Array.new(100) { |n| { filename: "#{n}.md", status: "added" } }
    files << { filename: "packages/x.toml", status: "added" }
    assert_problem "owned by bob",
                   problems(files, head: { "packages/x.toml" => toml("https://github.com/bob/x") })
  end
end
