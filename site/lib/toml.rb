require "strscan"

module SpinSite
  # The TOML subset that index files and spin.toml use.
  class Toml
    class Error < StandardError; end

    ESCAPES = { "b" => "\b", "t" => "\t", "n" => "\n", "f" => "\f", "r" => "\r", '"' => '"', "\\" => "\\" }.freeze
    MAX_DEPTH = 32

    def self.parse(text) = new(text).parse

    def initialize(text)
      raise Error, "line 1: not valid UTF-8" unless text.valid_encoding?
      @in = StringScanner.new(text)
      @depth = 0
    end

    def parse
      root = table = {}
      until skip_blank && @in.eos?
        if @in.skip(/\[\[/)
          path = key_path
          expect(/\]\]/, "]]")
          table = append_table(root, path)
        elsif @in.skip(/\[/)
          path = key_path
          expect(/\]/, "]")
          table = descend(root, path)
        else
          assign(table)
        end
        @in.skip(/[ \t]*(#[^\n]*)?/)
        @in.eos? || expect(/\r?\n/, "end of line")
      end
      root
    end

    private

    def fail!(message)
      raise Error, "line #{@in.string.byteslice(0, @in.pos).count("\n") + 1}: #{message}"
    end

    def expect(pattern, what) = @in.skip(pattern) || fail!("expected #{what}")
    def skip_blank = @in.skip(/(?:[ \t\r\n]|#[^\n]*)*/)
    def skip_space = @in.skip(/[ \t]*/)

    def key_path
      parts = []
      loop do
        skip_space
        parts << (@in.scan(/[A-Za-z0-9_-]+/) || string || fail!("expected a key"))
        skip_space
        return parts unless @in.skip(/\./)
        fail!("key path is too long") if parts.size == MAX_DEPTH
      end
    end

    def descend(table, path)
      path.reduce(table) do |parent, key|
        child = parent.fetch(key) { parent[key] = {} }
        child = child.last if child.is_a?(Array)
        child.is_a?(Hash) ? child : fail!("#{key.inspect} is not a table")
      end
    end

    def append_table(root, path)
      parent = descend(root, path[0..-2])
      list = parent.fetch(path.last) { parent[path.last] = [] }
      fail!("#{path.last.inspect} is not an array of tables") unless list.is_a?(Array) && list.all?(Hash)
      list.push({}).last
    end

    def assign(table)
      *parents, key = key_path
      target = descend(table, parents)
      fail!("duplicate key #{key.inspect}") if target.key?(key)
      expect(/=[ \t]*/, "=")
      target[key] = value
    end

    def value
      if (text = string) then text
      elsif @in.skip(/true\b/) then true
      elsif @in.skip(/false\b/) then false
      elsif (digits = @in.scan(/[+-]?\d[\d_]*(?![\w.:-])/)) then digits.delete("_").to_i
      elsif @in.skip(/\[/) then nested { array }
      elsif @in.skip(/\{/) then nested { inline_table }
      else fail!("unsupported value")
      end
    end

    def string
      if @in.scan(/"((?:[^"\\\n]|\\.)*+)"/)
        unescape(@in[1])
      elsif @in.scan(/'([^'\n]*)'/)
        @in[1]
      end
    end

    def unescape(text)
      text.gsub(/\\(?:u(\h{4})|U(\h{8})|(.))/) do
        code = $1 || $2
        next ESCAPES.fetch($3) { fail!("bad escape") } unless code
        code.hex.chr(Encoding::UTF_8)
      rescue RangeError
        fail!("bad escape")
      end
    end

    def nested
      fail!("nested too deeply") if (@depth += 1) > MAX_DEPTH
      yield.tap { @depth -= 1 }
    end

    def array
      items = []
      loop do
        skip_blank
        return items if @in.skip(/\]/)
        items << value
        skip_blank
        @in.skip(/,/) || @in.check(/\]/) || fail!("expected , or ]")
      end
    end

    def inline_table
      table = {}
      skip_space
      return table if @in.skip(/\}/)
      loop do
        assign(table)
        skip_space
        return table if @in.skip(/\}/)
        expect(/,/, ", or }")
      end
    end
  end
end
