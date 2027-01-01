require_relative "toml"

module SpinSite
  Probe = Struct.new(:spinel, :result, :date, :detail)
  Release = Struct.new(:version, :ref, :probes)

  Spin = Struct.new(:name, :repo, :owner, :releases) do
    def latest = releases.first

    # [owner, repository] on github.com, or nil.
    def github
      match = repo.match(%r{\Ahttps://github\.com/([A-Za-z0-9-]+)/(?!\.{1,2}/?\z)([A-Za-z0-9._-]+?)(?:\.git)?/?\z})
      match&.captures
    end

    # spin picks the lowest release that satisfies a constraint, so "~> X.Y"
    # only gives the latest one when no older release satisfies it too.
    def constraint
      floor = latest.version.split(".").push("0").first(2).join(".")
      older = releases.any? do |release|
        Index.compare(release.version, floor) >= 0 && Index.compare(release.version, latest.version).negative?
      end
      "~> #{older ? latest.version : floor}"
    end
  end

  module Index
    NAME = /\A[A-Za-z0-9_][A-Za-z0-9_.+-]*\z/
    VERSION = /\A[A-Za-z0-9_.+][A-Za-z0-9_.+~-]*\z/
    REF = /\A\h{40}\z/

    module_function

    def load(dir)
      warnings = []
      spins = Dir.children(dir).select { |file| file.end_with?(".toml") }.sort.filter_map do |file|
        load_spin(File.join(dir, file), file.delete_suffix(".toml")) { |message| warnings << "#{file}: #{message}" }
      rescue Toml::Error, SystemCallError => e
        warnings << "#{file}: skipped: #{e.message}"
        nil
      end
      [spins, warnings]
    end

    # Orders versions as the spin CLI does: numeric fields, missing ones are 0.
    def compare(a, b)
      a, b = [a, b].map { |version| version.split(".").map(&:to_i) }
      size = [a.size, b.size].max
      a.fill(0, a.size...size) <=> b.fill(0, b.size...size)
    end

    def load_spin(path, basename, &warn)
      data = Toml.parse(File.read(path, encoding: "UTF-8"))
      name, repo = data.values_at("name", "repo")
      problem =
        if !(name.is_a?(String) && name.match?(NAME)) then "invalid name"
        elsif name != basename then "name #{name.inspect} differs from the file name"
        elsif !repo.is_a?(String) then "no repo"
        end
      releases = problem ? [] : load_releases(data, &warn)
      problem ||= "no releases" if releases.empty?
      return warn.call("skipped: #{problem}") && nil if problem

      Spin.new(name, repo, repo[%r{\Ahttps://[^/]+/([^/]+)/[^/]}, 1], releases)
    end

    def load_releases(data, &warn)
      probes = tables(data, "probe").select { |probe| probe["version"].is_a?(String) }
      releases = tables(data, "release").filter_map do |release|
        version, ref = release.values_at("version", "ref").map { |field| field.is_a?(String) ? field : "" }
        next warn.call("release dropped: invalid version #{version.inspect}") && nil unless version.match?(VERSION)
        next warn.call("release #{version} dropped: ref is not a full commit SHA") && nil unless ref.match?(REF)
        Release.new(version, ref, matching_probes(probes, version))
      end
      releases.sort { |a, b| compare(b.version, a.version) }
    end

    def matching_probes(probes, version)
      probes.select { |probe| compare(probe["version"], version).zero? }
            .map { |probe| Probe.new(*probe.values_at("spinel", "result", "date", "detail").map { |field| field if field.is_a?(String) }) }
            .sort_by.with_index { |probe, i| [probe.date.to_s, i] }.reverse
    end

    def tables(data, key)
      list = data[key]
      list.is_a?(Array) ? list.grep(Hash) : []
    end
  end
end
