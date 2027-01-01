require_relative "helper"

class IndexTest < Minitest::Test
  include SiteHelper

  def real = @real ||= SpinSite::Index.load(PACKAGES)
  def real_spin(name) = real.first.find { |s| s.name == name }

  def test_real_index_loads_without_warnings
    assert_equal Dir[File.join(PACKAGES, "*.toml")].size, real.first.size
    assert_empty real.last
  end

  def test_versions_are_numeric_and_file_order_is_irrelevant
    assert_equal %w[0.10.0 0.9.0 0.1.0], spin("demo", "0.9.0", "0.10.0", "0.1.0").releases.map(&:version)
    assert_equal %w[0.3.3 0.3.1 0.2.0 0.1.1 0.1.0], real_spin("redis").releases.map(&:version)
    assert_equal "0.3.3", real_spin("redis").latest.version
  end

  def test_short_versions_are_zero_padded
    assert_equal 0, SpinSite::Index.compare("1.2", "1.2.0")
    assert_equal(-1, SpinSite::Index.compare("1.2", "1.2.1"))
  end

  def test_probes_match_by_version_equality_newest_first
    extra = [%w[0.1 2026-01-01], %w[0.1.0 2026-03-01], %w[0.2.0 2026-04-01]].map do |version, date|
      "[[probe]]\nversion = \"#{version}\"\nspinel = \"abc\"\nresult = \"pass\"\ndate = \"#{date}\"\n"
    end
    assert_equal %w[2026-03-01 2026-01-01], spin("demo", "0.1.0", extra: extra.join).latest.probes.map(&:date)
    assert_empty real_spin("wardite").latest.probes
  end

  def test_owner
    assert_equal "roundhouse-rb", real_spin("redis").owner
    assert_nil spin(repo: "javascript:alert(1)").owner
  end

  def test_bad_files_are_skipped_with_a_warning
    spins, warnings = load_index(
      "good.toml" => package("good", "1.0.0"), "broken.toml" => "name = ", "other.toml" => package("good", "1.0.0"),
      "empty.toml" => package("empty"), "norepo.toml" => "name = \"norepo\"", "scalar.toml" => "name = \"scalar\"\nrepo = \"x\"\nrelease = 1",
      "latin.toml" => "name = \"\xff\"", "bad name.toml" => package("bad name", "1.0.0")
    )
    assert_equal ["good"], spins.map(&:name)
    assert_equal 7, warnings.size
    assert warnings.any? { |w| w.include?("broken.toml") && w.include?("line 1") }
  end

  def test_traversal_name_is_rejected
    spins, warnings = load_index("x.toml" => package("../x", "1.0.0"), "..toml" => package(".", "1.0.0"))
    assert_empty spins
    refute_empty warnings
  end

  def test_bad_releases_are_dropped_with_a_warning
    extra = "[[release]]\nversion = \"2.0.0\"\nref = \"main\"\n"
    spins, warnings = load_index("demo.toml" => package("demo", "1.0.0", '$(id)', "~1", extra:))
    assert_equal ["1.0.0"], spins.first.releases.map(&:version)
    assert_equal 3, warnings.size
  end

  def test_constraint_resolves_to_the_latest_release
    assert_equal "~> 0.3.3", real_spin("redis").constraint
    assert_equal "~> 0.1", real_spin("jwt").constraint
    assert_equal "~> 1.0", spin("demo", "1").constraint
    assert_equal "~> 2.0", spin("demo", "1.9.0", "2.0.1").constraint
  end
end
