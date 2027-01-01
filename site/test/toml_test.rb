require_relative "helper"

class TomlTest < Minitest::Test
  def parse(text) = SpinSite::Toml.parse(text)

  def assert_error_line(line, text)
    error = assert_raises(SpinSite::Toml::Error) { parse(text) }
    assert_match(/\Aline #{line}:/, error.message)
  end

  def test_scalars_and_comments
    assert_equal({ "s" => "a\tb\u00e9\"", "l" => 'C:\n', "t" => true, "f" => false, "i" => -1_000 }, parse(<<~'TOML'))
      # leading comment
      s = "a\tb\u00e9\"" # trailing
      l = 'C:\n'
      t = true
      f = false
      i = -1_000
    TOML
  end

  def test_hash_in_string_is_not_a_comment
    assert_equal({ "a" => "x # y", "b" => "#" }, parse(%(a = "x # y" # z\nb = '#')))
  end

  def test_tables_and_arrays_of_tables
    expected = { "a" => { "x" => 1, "b" => { "y" => 2 } }, "r" => [{ "v" => 1 }, { "v" => 2, "t" => { "z" => 3 } }] }
    assert_equal expected, parse("[a]\nx = 1\n[a.b]\ny = 2\n[[r]]\nv = 1\n[[r]]\nv = 2\n[r.t]\nz = 3\n")
  end

  def test_arrays
    assert_equal({ "a" => [], "b" => [1, [2]], "c" => %w[x y] }, parse(<<~TOML))
      a = []
      b = [1, [2]]
      c = [
        "x", # first
        "y",
      ]
    TOML
  end

  def test_inline_tables_and_quoted_keys
    assert_equal({ "d" => { "p" => "../x", "f" => ["a"] }, "a.b" => {}, "c" => { "d e" => 1 } },
                 parse(%(d = { p = "../x", f = ["a"] }\n"a.b" = {}\nc.'d e' = 1\r\n)))
  end

  def test_errors_name_the_line
    assert_error_line 2, "a = 1\nnonsense\n"
    assert_error_line 3, "a = 1\n\nb = \"open\n"
    assert_error_line 1, "a = 1 2"
    assert_error_line 2, "a = 1\na = 2"
    assert_error_line 2, "a = 1\n[a]"
    assert_error_line 2, "a = [1]\n[[a]]\n"
    assert_error_line 1, "a = \"\\q\""
    assert_error_line 1, "a = \"\\ud800\""
    assert_error_line 1, "a = \"\xff\""
  end

  def test_deep_nesting_is_an_error_not_a_crash
    assert_error_line 1, "a = #{"[" * 100_000}"
  end

  def test_real_packages_parse
    files = Dir[File.join(SiteHelper::PACKAGES, "*.toml")]
    refute_empty files
    files.each { |file| assert_equal File.basename(file, ".toml"), parse(File.read(file, encoding: "UTF-8"))["name"] }
  end
end
