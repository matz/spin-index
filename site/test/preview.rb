# ruby site/test/preview.rb DIR: the site with fixture READMEs, to look at in a browser.
require_relative "helper"
SiteHelper.write_realistic_site(ARGV.fetch(0))
