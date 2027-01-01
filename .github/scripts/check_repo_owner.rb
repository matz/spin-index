# frozen_string_literal: true

# Checks that a pull request's author owns the repositories it registers.
#
# For every packages/*.toml the pull request touches, the author must be the
# owner of `repo`, or a public member of the organization that owns it. The
# `repo` already on the base branch is checked too, so an existing package
# cannot be repointed or removed by someone else.

require "erb"
require "json"
require "net/http"
require "perfect_toml"

class GitHubAPI
  def initialize(token, base = "https://api.github.com")
    @token = token
    @base = base
  end

  # GETs an API path. Returns the body, or nil on 404.
  def get(path, accept: "application/vnd.github+json")
    uri = URI("#{@base}/#{path}")
    5.times do
      response = request(uri, accept)
      case response
      when Net::HTTPSuccess then return response.body.to_s
      when Net::HTTPNotFound then return nil
      when Net::HTTPRedirection
        target = uri.merge(response["location"])
        raise "#{uri} redirects to another host" if target.origin != uri.origin
        uri = target
      else raise "GET #{uri} failed: #{response.code} #{response.message}"
      end
    end
    raise "too many redirects for #{path}"
  end

  private

  def request(uri, accept)
    headers = {
      "Accept" => accept,
      "Authorization" => "Bearer #{@token}",
      "User-Agent" => "check-repo-owner"
    }
    Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
                    open_timeout: 30, read_timeout: 30) do |http|
      http.get(uri.request_uri, headers)
    end
  end
end

class RepoOwnerCheck
  # A reason the author cannot be confirmed as an owner.
  class Error < StandardError; end

  REPO_URL = %r{\Ahttps://github\.com/([A-Za-z0-9-]+)/([A-Za-z0-9._-]+?)(?:\.git)?/?\z}

  def initialize(api, index, pull)
    @api = api
    @index = index
    @pull = pull
    @author = pull["user"]
  end

  # Returns { path => problem or nil } for every package file touched.
  def run
    changed_packages.to_h do |old, new|
      check_package(old, new)
      [new || old, nil]
    rescue Error => e
      [new || old, e.message]
    end
  end

  private

  def package?(path) = path.start_with?("packages/") && path.end_with?(".toml")

  # [path on the base branch, path in the pull request or nil] pairs.
  def changed_packages
    changed_files.filter_map do |file|
      new = file["filename"]
      old = file["previous_filename"] || new
      next unless package?(new) || package?(old)

      [old, file["status"] == "removed" ? nil : new]
    end
  end

  def changed_files
    files = []
    (1..).each do |page|
      batch = JSON.parse(@api.get("repos/#{@index}/pulls/#{@pull["number"]}/files?per_page=100&page=#{page}"))
      files.concat(batch)
      return files if batch.size < 100
    end
  end

  def check_package(old, new)
    urls = []
    if new && package?(new)
      urls << (registered_repo(new, @pull["head"]["sha"]) or
        raise Error, "could not be read from the pull request")
    end
    urls << registered_repo(old, @pull["base"]["ref"]) if package?(old)
    urls.compact.uniq.each { |url| check_owner(url) }
  end

  # The `repo` of a package file at `ref`, or nil if there is no such file.
  def registered_repo(path, ref)
    escaped = path.split("/").map { |part| ERB::Util.url_encode(part) }.join("/")
    body = @api.get("repos/#{@index}/contents/#{escaped}?ref=#{ERB::Util.url_encode(ref)}",
                    accept: "application/vnd.github.raw+json")
    return if body.nil?

    source = body.dup.force_encoding(Encoding::UTF_8)
    raise Error, "not valid TOML: not UTF-8" unless source.valid_encoding?

    repo = PerfectTOML.parse(source)["repo"]
    raise Error, "`repo` is missing or not a string" unless repo.is_a?(String)

    repo
  rescue PerfectTOML::ParseError => e
    raise Error, "not valid TOML: #{e.message}"
  end

  # Raises Error unless the author owns the repository at `url`.
  def check_owner(url)
    _, owner, name = *REPO_URL.match(url)
    if name.nil? || name == "." || name == ".."
      raise Error, "#{url.inspect} is not a https://github.com/<owner>/<name> URL, so its owner cannot be checked"
    end

    # A renamed or transferred repository redirects to where it lives now.
    body = @api.get("repos/#{owner}/#{name}") or
      raise Error, "#{url} does not exist or is not public"
    owner = JSON.parse(body)["owner"]
    return if owner["id"] == @author["id"]

    login = @author["login"]
    org = owner["login"]
    raise Error, "#{url} is owned by #{org}, not by #{login}" if owner["type"] != "Organization"
    return if @api.get("orgs/#{org}/public_members/#{login}")

    raise Error, "#{login} is not a public member of #{org}, which owns #{url}. " \
                 "If you are a member, make your membership public at " \
                 "https://github.com/orgs/#{org}/people and ask a maintainer to re-run this check"
  end
end

if $PROGRAM_NAME == __FILE__
  event = JSON.parse(File.read(ENV.fetch("GITHUB_EVENT_PATH")))
  api = GitHubAPI.new(ENV.fetch("GITHUB_TOKEN"), ENV.fetch("GITHUB_API_URL", "https://api.github.com"))
  results = RepoOwnerCheck.new(api, event["repository"]["full_name"], event["pull_request"]).run

  results.each do |path, problem|
    if problem
      message = "#{path}: #{problem}".gsub("%", "%25").gsub("\r", "%0D").gsub("\n", "%0A")
      puts "::error title=Repo owner not confirmed::#{message}"
    else
      puts "ok: #{path.inspect}"
    end
  end
  exit 1 if results.values.any?
end
