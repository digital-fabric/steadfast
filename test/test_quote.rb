# frozen_string_literal: true

require_relative './helper'

class QuoteTest < Minitest::Test
  include Steadfast::Quote

  def foo; :foo; end
  def bar(x); [x]; end

  def test_quote_no_unquote
    n = quote { 1 }
    assert_kind_of Steadfast::P::IntegerNode, n
    assert_equal 1, Steadfast.eval_ast(n)

    n = quote { true }
    assert_kind_of Steadfast::P::TrueNode, n
    assert_equal true, Steadfast.eval_ast(n)

    n = quote { nil }
    assert_kind_of Steadfast::P::NilNode, n
    assert_nil Steadfast.eval_ast(n)

    n = quote { [1] }
    assert_kind_of Steadfast::P::ArrayNode, n
    assert_equal [1], Steadfast.eval_ast(n)

    n = quote { 'abc' }
    assert_kind_of Steadfast::P::StringNode, n
    assert_equal 'abc', Steadfast.eval_ast(n)

    n = quote { "abc#{'def'}" }
    assert_kind_of Steadfast::P::InterpolatedStringNode, n
    assert_equal 'abcdef', Steadfast.eval_ast(n)

    n = quote { foo }
    assert_kind_of Steadfast::P::CallNode, n
    assert_equal :foo, Steadfast.eval_ast(n, receiver: self)
  end

  def test_quote_no_unquote_multiple_statements
    n = quote { 1; :foo }
    assert_kind_of Steadfast::P::StatementsNode, n
    assert_equal "1\n:foo", Steadfast.to_source(n)
  end

  def test_quote_unquote_literal
    n = quote(binding) {
      unquote(2)
    }
    assert_kind_of Steadfast::P::IntegerNode, n
    assert_equal 2, Steadfast.eval_ast(n, receiver: self)

    n = quote(binding) {
      unquote([:a,  1, [:b, 2]])
    }
    assert_kind_of Steadfast::P::ArrayNode, n
    assert_equal([:a,  1, [:b, 2]], Steadfast.eval_ast(n, receiver: self))

    n = quote(binding) {
      unquote({ a: 1, b: 2})
    }
    assert_kind_of Steadfast::P::HashNode, n
    assert_equal({ a: 1, b: 2}, Steadfast.eval_ast(n, receiver: self))
  end

  def test_quote_unquote_from_binding
    x = 4
    n = quote(binding) {
      3 + unquote(x)
    }
    assert_kind_of Steadfast::P::CallNode, n
    assert_equal 7, Steadfast.eval_ast(n)
  end

  def test_quote_unquote_non_literal
    x = Object.new
    assert_raises(Steadfast::Error) {
      quote(binding) {
        3 + unquote(x)
      }
    }
  end

  def test_quote_unquote_method_call
    n = quote(binding) {
      unquote(foo)
    }
    assert_kind_of Steadfast::P::SymbolNode, n
    assert_equal :foo, Steadfast.eval_ast(n)
  end

  def test_quote_unquote_block
    n = quote(binding) {
      unquote { :foo }
    }
    assert_kind_of Steadfast::P::SymbolNode, n
    assert_equal :foo, Steadfast.eval_ast(n)

    n = quote(binding) {
      unquote { foo }
    }
    assert_kind_of Steadfast::P::SymbolNode, n
    assert_equal :foo, Steadfast.eval_ast(n)

    buf = []
    n = quote(binding) {
      unquote { buf << 1; buf << foo; buf.join(',') }
    }
    assert_kind_of Steadfast::P::StringNode, n
    assert_equal '1,foo', Steadfast.eval_ast(n)
  end

  def test_quote_unquote_nested_quote
    n = quote(binding) {
      unquote {
        quote { 'foo' }
      }
    }
    assert_kind_of Steadfast::P::StringNode, n
    assert_equal 'foo', Steadfast.eval_ast(n)
  end

  def test_quote_unquote_invalid_args
    assert_raises(ArgumentError) {
      quote {
        unquote(1, 2)
      }
    }
    assert_raises(ArgumentError) {
      quote {
        unquote(1) { 2 }
      }
    }
    assert_raises(ArgumentError) {
      quote {
        unquote()
      }
    }
  end

  def test_quote_unquote_node
    n = quote(binding) {
      unquote {
        Steadfast.make_literal([1])
      }
    }
    assert_kind_of Steadfast::P::ArrayNode, n
    assert_equal [1], Steadfast.eval_ast(n)

    l = ->(x) { x ** 2 }
    n = quote(binding) {
      unquote {
        Steadfast.to_ast(l)
      }
    }
    assert_kind_of Steadfast::P::LambdaNode, n
    l2 = Steadfast.eval_ast(n)
    assert_equal 9, l2.(3)
  end

  def test_quote_unquote_array_of_nodes
    a = [42, 43].map { Steadfast.make_literal(it) }
    n = quote(binding) {
      unquote(a)
    }
    assert_kind_of Steadfast::P::StatementsNode, n
    assert_source_match "42; 43", Steadfast.to_source(n)
  end

  def test_quote_unquote_nop
    n1 = quote(binding) {
      -> {
        foo
        unquote(:__nop__)
        bar
        unquote(nil)
      }
    }
    n2 = quote(binding) {
      -> {
        foo
        bar
        nil
      }
    }
    assert_source_match Steadfast.to_source(n2), Steadfast.to_source(n1)
  end

  def test_quote_unquote_nop_lambda_body_alone
    n1 = quote(binding) {
      -> {
        unquote(:__nop__)
      }
    }
    n2 = quote(binding) {
      -> {}
    }
    assert_source_match Steadfast.to_source(n2), Steadfast.to_source(n1)
  end

  def test_quote_unquote_nop_naked
    n1 = quote(binding) {
      unquote(:__nop__)
    }
    assert_kind_of Steadfast::P::ParenthesesNode, n1
  end

  def test_quote_unquote_nop_expr
    n1 = quote(binding) {
      foo(unquote(:__nop__))
    }
    n2 = quote(binding) {
      foo()
    }
    assert_source_match Steadfast.to_source(n2), Steadfast.to_source(n1)
  end

  def eval_quote(binding = nil, &)
    ast = quote(binding, &)
    Steadfast.eval_ast(ast, binding:)
  end

  def test_quote_various_expressions_1
    assert_equal 2, eval_quote { 1 + 1 }
    assert_equal :foo, eval_quote { if true; :foo; else; :bar; end }
    assert_equal :foo, eval_quote { case; when true; :foo; else; :bar; end }
    assert_equal :foo, eval_quote { i = 0; while i < 4 do; i += 1; end; :foo }
    assert_equal :foo, eval_quote { (1; :foo) }
    assert_equal :foo, eval_quote { 1 && :foo }
    assert_equal true, eval_quote { 1 in Integer }
  end
end

class UnquoteTest < Minitest::Test
  include Steadfast::Quote

  def test_unquote_literal
    n = unquote(2)
    assert_kind_of Steadfast::P::IntegerNode, n
    assert_equal 2, Steadfast.eval_ast(n)

    n = unquote([:foo])
    assert_kind_of Steadfast::P::ArrayNode, n
    assert_equal [:foo], Steadfast.eval_ast(n)

    n = unquote(Steadfast.to_ast(->() { 42 }))
    assert_kind_of Steadfast::P::LambdaNode, n
    assert_equal 42, Steadfast.eval_ast(n).()
  end

  def test_unquote_nop
    assert_kind_of Steadfast::P::NilNode, unquote(nil)
    assert_kind_of Steadfast::P::ParenthesesNode, unquote(:__nop__)
  end
end

class SteadfastQuoteTest < Minitest::Test
  def test_steadfast_quote
    ast = Steadfast.quote(binding) { 42 }
    assert_kind_of Steadfast::P::IntegerNode, ast
    assert_equal 42, Steadfast.eval_ast(ast)
  end

  def test_steadfast_unquote
    ast = Steadfast.unquote(42)
    assert_kind_of Steadfast::P::IntegerNode, ast
    assert_equal 42, Steadfast.eval_ast(ast)
  end
end

class QuoteScenarioAdderTest < Minitest::Test
  include Steadfast::Quote

  def make_adder(v)
    ast = quote(binding) {
      ->(x) { x + unquote(v) }
    }
    Steadfast.eval_ast(ast)
  end

  def test_quote_scenario_adder
    a = make_adder(42)
    assert_kind_of Proc, a
    assert_equal 47, a.(5)
  end
end

class QuoteScenarioValidatorTest < Minitest::Test
  include Steadfast::Quote

  def create_validator(*conds)
    @raise_line = __LINE__ + 5
    ast = quote(binding) {
      ->(v) {
        unquote conds.map { |c|
          quote {
            raise unless unquote(c) === v
          }
        }
        v
      }
    }
    Steadfast.eval_ast(ast)
  end

  def test_quote_scenario_validator
    v = create_validator(String, /abc/)
    assert_kind_of Proc, v
    assert_equal 'abc', v.('abc')
    assert_raises(RuntimeError) { v.(1) }
    assert_raises(RuntimeError) { v.('def') }

    call_line = __LINE__ + 1
    e = capture_exception { v.('Abc') }
    assert_kind_of RuntimeError, e
    bt = Steadfast::SourceMapping.translate_backtrace(e.backtrace)
    assert_equal [__FILE__, @raise_line], bt_entry_location(bt[0])
    assert_equal [__FILE__, call_line], bt_entry_location(bt[1])
  end
end

class QuoteScenarioInlineTest < Minitest::Test
  def test_quote_scenario_inline_simple
    buf = []
    l = ->(x) {
      case x
      when 1
        foo
      when 2
        bar
      else
        baz
      end
    }
    replacements = {
      foo: Steadfast.quote { 3 },
      bar: Steadfast.quote { 2 + 2 },
      baz: Steadfast.quote { buf << :a; buf << :b; :c },
    }

    # naive inlining
    ast = Steadfast.to_ast(l)
    ast2 = Steadfast.rewrite(ast) do |n|
      next n if !(n in Steadfast::P::CallNode(receiver: nil, name: key))

      body = replacements[key]
      next n if !body

      parens = Steadfast.make_node('(1)', location: n)
      Steadfast.rewrite(parens, parens.body => { body: [body] })
    end

    l2 = Steadfast.eval_ast(ast2, binding:)

    assert_equal 3, l2.(1)
    assert_equal 4, l2.(2)
    assert_equal [], buf
    assert_equal :c, l2.(3)
    assert_equal [:a, :b], buf
  end
end

class QuoteScenarioMemoize < Minitest::Test
  def memoize(*methods)
    methods.each do |m|
      ast = Steadfast.to_ast(method(m))
      body2 = Steadfast.quote(binding) {
        (@memo ||= {})[unquote(m)] ||= (unquote(ast.body))
      }
      ast2 = Steadfast.rewrite(ast, ast.body => body2)
      Steadfast.eval_ast(ast2, binding:, translate_backtrace: true)
    end
  end

  def foo
    @buf << :foo
    42
  end

  def test_quote_scenario_memoize
    @buf = []
    assert_equal 42, foo
    assert_equal 42, foo
    assert_equal [:foo, :foo], @buf

    @buf = []
    memoize(:foo)
    assert_equal 42, foo
    assert_equal [:foo], @buf
    assert_equal 42, foo
    assert_equal [:foo], @buf
    assert_equal 42, @memo[:foo]
  end
end

class QuoteScenarioUnrollTest < Minitest::Test
  def test_quote_scenario_unroll
    items = [3, 4, 5]
    ast = Steadfast.quote(binding) {
      unquote items.reverse.map { |i|
        quote {
          @buf << unquote(i)
        }
      }
    }
    @buf = []
    Steadfast.eval_ast(ast, binding:, translate_backtrace: true)
    assert_equal [5, 4, 3], @buf
  end
end

class QuoteScenarioTestDSLTest < Minitest::Test
  class CustomAssertError < StandardError
  end

  def my_test(&block)
    ast = Steadfast.to_ast(block)
    ast2 = Steadfast.rewrite(ast) { |n, &b|
      next n if !(n in Steadfast::P::CallNode(receiver: nil, name: :assert))
      next n if !n.arguments || n.arguments.arguments.size != 1

      arg = n.arguments.arguments[0]

      Steadfast.quote(binding) {
        if unquote(arg)
          @buf << unquote(Steadfast.to_source(arg))
        else
          raise CustomAssertError, "assert failed: #{unquote(Steadfast.to_source(arg))}"
        end
      }
    }
    ast2 = Steadfast.find(ast2) { it in Steadfast::P::StatementsNode }

    Steadfast.eval_ast(ast2, binding:, translate_backtrace: true)
  end

  def test_quote_scenario_test_dsl
    t = -> {
      my_test {
        assert 'abc'.is_a?(String)
        assert 1 + 1 == 2
        assert 2 != 2
      }
    }
    @buf = []
    e = capture_exception { t.() }
    assert_kind_of CustomAssertError, e
    assert_equal ["'abc'.is_a?(String)", "1 + 1 == 2"], @buf
  end
end

class QuoteScenarioBuilderPatternTest < Minitest::Test

end
