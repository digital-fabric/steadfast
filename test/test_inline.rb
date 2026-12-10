# frozen_string_literal: true

require_relative './helper'

class InlineTest < Minitest::Test
  def test_inline_call_node_simple_no_args
    foo_ast = Steadfast.quote(binding) { ->() { :foo } }
    buf = []
    ast = Steadfast.quote(binding) {
      ->() {
        buf << 1
        buf << foo
        buf << 2
      }
    }
    ast2 = Steadfast.rewrite(ast) { |n|
      next n if !(n in Steadfast::P::CallNode(receiver: nil, name: :foo))

      Steadfast.inline_call_node(n, foo_ast, lvar_prefix: 'lvar_prefix_')
    }

    l = Steadfast.eval_ast(ast2, binding:)
    assert_equal [], buf
    l.()
    assert_equal [1, :foo, 2], buf
  end

  def test_inline_call_node_simple_lvars
    foo_ast = Steadfast.quote(binding) { ->() { x = 1; binding.local_variables.sort } }
    buf = []
    ast = Steadfast.quote(binding) {
      ->() {
        buf << 1
        buf << foo
        buf << 2
      }
    }

    ast2 = Steadfast.rewrite(ast) { |n|
      next n if !(n in Steadfast::P::CallNode(receiver: nil, name: :foo))

      Steadfast.inline_call_node(n, foo_ast, lvar_prefix: 'pfx1_')
    }

    l = Steadfast.eval_ast(ast2, binding:)
    assert_equal [], buf
    l.()
    assert_equal [1, [:ast, :ast2, :buf, :foo_ast, :l, :pfx1_x], 2], buf
  end

  def test_inline_call_node_positional_args
    foo_ast = Steadfast.quote(binding) {
      ->(x, y) {
        x + y
      }
    }
    ast = Steadfast.quote(binding) {
      ->() {
        x = 1
        [foo(2, 5), x]
      }
    }
    ast2 = Steadfast.rewrite(ast) { |n|
      next n if !(n in Steadfast::P::CallNode(receiver: nil, name: :foo))

      Steadfast.inline_call_node(n, foo_ast, lvar_prefix: '__1_')
    }

    # puts format_src(Steadfast.to_source(ast2))
    refute_nil Steadfast.find(ast) { it in Steadfast::P::CallNode }

    l = Steadfast.eval_ast(ast2, binding:, translate_backtrace: true)
    assert_equal [7, 1], l.()
  end

  def test_inline_call_node_positional_args_lvar_arg
    foo_ast = Steadfast.quote(binding) {
      ->(x, y) {
        x + y
      }
    }
    ast = Steadfast.quote(binding) {
      ->() {
        x = 3
        [foo(4, x), x]
      }
    }
    ast2 = Steadfast.rewrite(ast) { |n|
      next n if !(n in Steadfast::P::CallNode(receiver: nil, name: :foo))

      Steadfast.inline_call_node(n, foo_ast, lvar_prefix: '__1_')
    }

    # puts format_src(Steadfast.to_source(ast2))
    refute_nil Steadfast.find(ast) { it in Steadfast::P::CallNode }

    l = Steadfast.eval_ast(ast2, binding:, translate_backtrace: true)
    assert_equal [7, 3], l.()
  end

  def test_inline_call_node_positional_args_with_rest_and_posts
    foo_ast = Steadfast.quote(binding) {
      ->(a, *b, c) {
        [a, b, c]
      }
    }
    ast = Steadfast.quote(binding) {
      ->() {
        x = 1
        [foo(2, 3, 4, 5), x]
      }
    }
    ast2 = Steadfast.rewrite(ast) { |n|
      next n if !(n in Steadfast::P::CallNode(receiver: nil, name: :foo))

      Steadfast.inline_call_node(n, foo_ast, lvar_prefix: '__2_')
    }

    # puts format_src(Steadfast.to_source(ast2))
    refute_nil Steadfast.find(ast) { it in Steadfast::P::CallNode }

    l = Steadfast.eval_ast(ast2, binding:, translate_backtrace: true)
    assert_equal [[2, [3, 4], 5], 1], l.()
  end

  def test_inline_lambda_with_optional_params
    foo_ast = Steadfast.quote(binding) {
      ->(a, b = 2) {
        [a, b]
      }
    }
    ast = Steadfast.quote(binding) {
      ->() {
        x = 1
        [foo(2, 3), x]
      }
    }
    assert_raises(Steadfast::Error) {
      ast2 = Steadfast.rewrite(ast) { |n|
        next n if !(n in Steadfast::P::CallNode(receiver: nil, name: :foo))
        
        Steadfast.inline_call_node(n, foo_ast, lvar_prefix: '__2_')
      }
    }
  end

  def test_inline_lambda_with_keyword_args
    foo_ast = Steadfast.quote(binding) {
      ->(x:, y:) {
        x + y
      }
    }
    ast = Steadfast.quote(binding) {
      ->() {
        x = 1
        [foo(x: 2, y: 5), x]
      }
    }
    
    ast2 = Steadfast.rewrite(ast) { |n|
      next n if !(n in Steadfast::P::CallNode(receiver: nil, name: :foo))

      Steadfast.inline_call_node(n, foo_ast, lvar_prefix: '__1_')
    }

    refute_nil Steadfast.find(ast) { it in Steadfast::P::CallNode }

    l = Steadfast.eval_ast(ast2, binding:, translate_backtrace: true)
    assert_equal [7, 1], l.()
  end

  def test_inline_lambda_with_keyword_args_with_rest
    foo_ast = Steadfast.quote(binding) {
      ->(x:, y:, **z) {
        [x, y, z]
      }
    }
    ast = Steadfast.quote(binding) {
      ->() {
        x = 1
        [foo(x: 2, y: 5), x]
      }
    }
    
    ast2 = Steadfast.rewrite(ast) { |n|
      next n if !(n in Steadfast::P::CallNode(receiver: nil, name: :foo))

      Steadfast.inline_call_node(n, foo_ast, lvar_prefix: '__1_')
    }

    refute_nil Steadfast.find(ast) { it in Steadfast::P::CallNode }

    l = Steadfast.eval_ast(ast2, binding:, translate_backtrace: true)
    assert_equal [[2, 5, {}], 1], l.()
  end
end
