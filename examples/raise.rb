# frozen_string_literal

require 'bundler/inline'

gemfile do
  source 'https://gem.coop'
  gem 'steadfast', path: '..'
end

require 'steadfast'

ast = Steadfast.quote(nil) { raise 'Hello' }
Steadfast.eval_ast(ast, translate_backtrace: true)
