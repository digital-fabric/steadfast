# frozen_string_literal

require 'bundler/inline'

gemfile do
  source 'https://gem.coop'
  gem 'steadfast', path: '..'
  gem 'benchmark-ips'
end

require 'steadfast'
require 'benchmark/ips'

eval <<~RUBY
  def foo_eval
    42
  end
RUBY

x = 42
define_method(:foo_define_method) do
  x
end

class Object
  def define_method2(sym, &block)
    ast = Steadfast.to_ast(block)
    def_node = Steadfast.make_node("def #{sym}(x); 1; end", location: ast)
    ast2 = Steadfast.rewrite(def_node, def_node => {
      parameters: ast.block.parameters&.parameters,
      body: ast.block.body
    })
    Steadfast.eval_ast(ast2, binding:)
  end
end

define_method2(:foo_define_method2) do
  42
end

Benchmark.ips do |x|
  x.report("eval")            { foo_eval }
  x.report("define_method")   { foo_define_method }
  x.report("define_method2")  { foo_define_method2 }

  x.compare!(order: :baseline)
end
