# ruby site/test/preview.rb DIR: the real index with fixture READMEs, to look at in a browser.
require_relative "helper"
SiteHelper.write_realistic_site(ARGV.fetch(0), File.expand_path("../../packages", __dir__))
