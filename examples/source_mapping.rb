# frozen_string_literal: true
require "bundler/inline"

gemfile do
  source 'https://gem.coop'
  gem 'steadfast', path: '..'
end

class Dummy
  def test(_dummy_arg)
    ErrorHighlight.spot(caller_locations.first.syntax_tree)
  end
end
# pp Dummy.new.test(42)

l = Steadfast.quote {
  foo = 1
  Dummy.new.test(foo)
}

pp Steadfast.eval_ast(l, binding:)

# class Dummy
#   def test(_dummy_arg)
#     node = RubyVM::AbstractSyntaxTree.of(caller_locations.first, keep_script_lines: true)
#     ErrorHighlight.spot(node)
#   end
# end
# pp Dummy.new.test(42)

# 1.time {}
# def extract_value(data)
#   data[:results].first[:value]
# end
# extract_value({ :results => [] })

