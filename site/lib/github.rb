require "date"
require "json"
require "net/http"
require "uri"
require_relative "toml"

module SpinSite
  # What GitHub knows about a spin's repository and latest release. Anything that cannot be
  # fetched or understood is nil and leaves a warning.
  class GitHub
    API = "https://api.github.com"
    TIMEOUT = 10
    MAX_REDIRECTS = 3
    NOTHING = {
      description: nil, license: nil, stars: nil, forks: nil, commits: nil, last_commit: nil, contributors: nil,
      dependencies: nil, readme_html: nil
    }.freeze
    JSON_TYPE = "application/vnd.github+json"

    HTTP = lambda do |uri, headers|
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: TIMEOUT, read_timeout: TIMEOUT) do |http|
        http.get(uri.request_uri, headers)
      end
      [response.code.to_i, { "location" => response["location"], "link" => response["link"] }, response.body.to_s]
    end

    attr_reader :warnings

    def initialize(token:, http: HTTP)
      @token = token.to_s
      @http = http
      @warnings = []
    end

    def details(spin)
      owner, name = spin.github
      return NOTHING unless owner

      base = "#{API}/repos/#{owner}/#{name}"
      ref = spin.latest.ref
      {
        **NOTHING,
        **fetch(base, JSON_TYPE) { |body| parse_about(body) }.to_h,
        **fetch("#{base}/commits?per_page=1", JSON_TYPE) { |body, link| parse_commits(body, link) }.to_h,
        contributors: fetch("#{base}/contributors?per_page=1&anon=1", JSON_TYPE) { |body, link| count(parse_list(body), link) },
        dependencies: fetch("#{base}/contents/spin.toml?ref=#{ref}", "application/vnd.github.raw+json") { |body| parse_dependencies(body) },
        readme_html: fetch("#{base}/readme?ref=#{ref}", "application/vnd.github.html+json") { |body| rewrite_links(body, "#{owner}/#{name}", ref) }
      }
    end

    private

    def fetch(url, accept)
      headers, body = get(url, accept)
      yield body.dup.force_encoding(Encoding::UTF_8).scrub, headers["link"]
    rescue StandardError => e
      @warnings << "#{url}: #{e.class}: #{e.message}"
      nil
    end

    def get(url, accept)
      (MAX_REDIRECTS + 1).times do
        uri = URI(url.to_s)
        # The token goes along, so a redirect may not lead anywhere else.
        raise "refused to follow a redirect" unless uri.is_a?(URI::HTTPS) && uri.host == "api.github.com" && uri.port == 443

        headers = { "Accept" => accept, "User-Agent" => "spin-index-site", "X-GitHub-Api-Version" => "2022-11-28" }
        headers["Authorization"] = "Bearer #{@token}" unless @token.empty?
        status, response_headers, body = @http.call(uri, headers)
        case status
        when 200 then return response_headers, body
        when 301, 302, 307, 308 then url = response_headers["location"]
        else raise "HTTP #{status}"
        end
      end
      raise "too many redirects"
    end

    def parse_about(body)
      repo = JSON.parse(body)
      raise "unexpected JSON" unless repo.is_a?(Hash)
      license = repo["license"]
      spdx = license["spdx_id"] if license.is_a?(Hash)
      {
        description: text(repo["description"]), license: (text(spdx) unless spdx == "NOASSERTION"),
        stars: natural(repo["stargazers_count"]), forks: natural(repo["forks_count"])
      }
    end

    def parse_commits(body, link)
      list = parse_list(body)
      { commits: count(list, link), last_commit: commit_date(list.first) }
    end

    def parse_list(body)
      list = JSON.parse(body)
      list.is_a?(Array) ? list : raise("unexpected JSON")
    end

    # With one entry per page, the last page's number is the number of entries.
    def count(list, link)
      return list.size unless link
      url = link[/<([^>]*)>;\s*rel="last"/, 1] or raise "no last page"
      Integer(url[/[?&]page=(\d+)/, 1], 10)
    end

    def commit_date(entry)
      date = entry.dig("commit", "committer", "date")
      Date.strptime(date[/\A\d{4}-\d\d-\d\d(?=T)/], "%Y-%m-%d").iso8601
    rescue TypeError, NoMethodError, Date::Error
      nil
    end

    def natural(value) = (value if value.is_a?(Integer) && !value.negative?)

    def text(value) = (value if value.is_a?(String) && !value.strip.empty?)

    # { name => constraint, or the kind of source ("path", "git") }
    def parse_dependencies(body)
      dependencies = Toml.parse(body).fetch("dependencies", {})
      raise "dependencies is not a table" unless dependencies.is_a?(Hash)
      dependencies.transform_values do |spec|
        kind = %w[path git].find { |key| spec.key?(key) } if spec.is_a?(Hash)
        constraint = spec.is_a?(Hash) ? spec["version"] : spec
        kind || (constraint.is_a?(String) ? constraint : "*")
      end
    end

    def rewrite_links(html, slug, ref)
      blob = "https://github.com/#{slug}/blob/#{ref}/"
      raw = "https://raw.githubusercontent.com/#{slug}/#{ref}/"
      dir = html[/\A\s*<div id="readme"[^>]*? data-path="([^"]*\/)[^"\/]*"/, 1].to_s
      html.gsub(/<[a-z](?:"[^"]*"|'[^']*'|[^"'>])*+>/i) do |tag|
        # The page's policy blocks inline styles; GitHub puts one on each image.
        tag.gsub(/\s(?:style="[^"]*"|(href|src|srcset)="([^"]*)")/) do
          name, value = $1, $2
          case name
          when "href" then %( href="#{value.start_with?("#") ? fragment(value) : absolute(value, blob, dir)}")
          when "src" then %( src="#{absolute(value, raw, dir)}")
          when "srcset" then %( srcset="#{value.split(/,\s+/).map { |url| absolute(url.strip, raw, dir) }.join(", ")}")
          end
        end
      end
    end

    # GitHub prefixes the ids in rendered Markdown, but not the links to them.
    def fragment(href) = href.match?(/\A#(user-content-|\z)/) ? href : "#user-content-#{href.delete_prefix("#")}"

    def absolute(url, base, dir)
      return url if url.empty? || url.match?(%r{\A(?:[a-z][a-z0-9+.-]*:|//)}i)
      url.start_with?("/") ? base + url.delete_prefix("/") : base + dir + url
    end
  end
end
