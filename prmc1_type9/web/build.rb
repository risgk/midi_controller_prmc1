#!/usr/bin/env ruby
# Generates "../prmc1_web.html" from "template.html", "emulated_hardware.rb", and "../prmc1_type9.rb"
# Usage: ruby build.rb (CRuby)
require_relative 'licenses'

root = File.expand_path('..', __dir__)
read = ->(path) { File.read(path, encoding: 'UTF-8').gsub("\r\n", "\n") }

script = read.call("#{root}/prmc1_type9.rb")
hardware = read.call("#{__dir__}/emulated_hardware.rb")
version = read.call("#{root}/README.md")[/\*\*Version ([\d.]+)/, 1]
ruby = hardware + script
abort 'The scripts cannot be embedded in HTML' if ruby =~ %r{</script|<!--}i

licenses = LICENSES.map { |name| "#{name}\n\n#{read.call("#{__dir__}/licenses/#{name}.txt").strip}" }.join("\n\n#{'-' * 60}\n\n")
licenses = licenses.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;')

html = read.call("#{__dir__}/template.html").gsub('@VERSION@') { version }.sub('@LICENSES@') { licenses }.sub('@RUBY@') { ruby }
File.binwrite("#{root}/prmc1_web.html", html)
puts "prmc1_web.html (type-9 #{version}, #{html.bytesize} bytes)"
