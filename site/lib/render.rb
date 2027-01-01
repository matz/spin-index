require "erb"
require "fileutils"
require_relative "github"
require_relative "index"

module SpinSite
  class Render
    include ERB::Util

    ROOT = File.expand_path("..", __dir__)
    SITE_URL = "https://matz.github.io/spin-index/"

    # Each template becomes a method.
    { layout: "title, summary, root, body", list: "", spin: "spin, details", not_found: "" }.each do |name, parameters|
      path = File.join(ROOT, "templates/#{name}.erb")
      ERB.new(File.read(path, encoding: "UTF-8"), trim_mode: "-").def_method(self, "#{name}_template(#{parameters})", path)
    end

    # details maps a spin's name to what GitHub#details returned for it.
    def initialize(spins, details, site_url: SITE_URL)
      @spins = spins.sort_by { |spin| [spin.name.downcase, spin.name] }
      @details = details
      @site_url = "#{site_url.chomp("/")}/"
    end

    def write(out)
      FileUtils.mkdir_p(out)
      FileUtils.cp_r(File.join(ROOT, "assets"), out)
      write_page(out, "index.html", list_page)
      write_page(out, "404.html", not_found_page)
      @spins.each { |spin| write_page(out, "spins/#{spin.name}/index.html", spin_page(spin)) }
    end

    def list_page
      layout_template("spin-index: packages for Spinel", "Every spin registered in the package index for Spinel.", "", list_template)
    end

    def spin_page(spin)
      details = details_of(spin)
      layout_template("#{spin.name} #{spin.latest.version} | spin-index", details[:description] || "#{spin.name}, a spin for Spinel.",
                      "../../", spin_template(spin, details))
    end

    # Served at any depth, so its links cannot be relative.
    def not_found_page
      layout_template("Page not found | spin-index", "Page not found.", @site_url, not_found_template)
    end

    private

    def details_of(spin) = GitHub::NOTHING.merge(@details[spin.name] || {})

    def write_page(out, path, html)
      file = File.join(out, path)
      FileUtils.mkdir_p(File.dirname(file))
      File.write(file, html, encoding: "UTF-8")
    end

    # The text, linked when the address is safe to link to.
    def link(url, text)
      url.to_s.match?(%r{\Ahttps://[^\s"'<>]+\z}) ? %(<a href="#{h url}">#{h text}</a>) : h(text)
    end

    def date(text)
      text.to_s.match?(/\A\d{4}-\d\d-\d\d\z/) ? %(<time datetime="#{text}">#{text}</time>) : ""
    end

    def number(count) = count.to_s.gsub(/(?<=\d)(?=(?:\d{3})+\z)/, ",")

    # [label, HTML] for each statistic that is known.
    def statistics(details)
      counts = { "Stars" => :stars, "Forks" => :forks, "Commits" => :commits, "Contributors" => :contributors }
      rows = counts.map { |label, key| [label, number(details[key])] }
      (rows << ["Last commit", date(details[:last_commit])]).reject { |_, html| html.empty? }
    end

    def result(probe)
      %(<span class="probe #{probe.result == "pass" ? "pass" : "fail"}">#{h(probe.result || "unknown")}</span>)
    end

    def spinel_build(probe)
      sha = probe.spinel
      link(("https://github.com/matz/spinel/commit/#{sha}" if sha.match?(/\A\h{7,40}\z/)), sha)
    end

    def commit(spin, release)
      link(("https://github.com/#{spin.github.join("/")}/commit/#{release.ref}" if spin.github), release.ref[0, 7])
    end

    def dependency(name)
      @spins.any? { |spin| spin.name == name } ? %(<a href="../#{h name}/">#{h name}</a>) : h(name)
    end
  end
end
