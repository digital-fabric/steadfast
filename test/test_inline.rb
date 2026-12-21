# frozen_string_literal: true

require_relative './helper'

class InlineCallNodeTest < Minitest::Test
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

  def test_inline_call_node_positional_args_too_few_args
    raise_line = __LINE__ + 3
    foo_ast = Steadfast.quote(binding) {
      ->(x) {
        x + 4
      }
    }
    ast = Steadfast.quote(binding) {
      ->() {
        x = 3
        [foo(), x]
      }
    }
    ast2 = Steadfast.rewrite(ast) { |n|
      next n if !(n in Steadfast::P::CallNode(receiver: nil, name: :foo))

      Steadfast.inline_call_node(n, foo_ast, lvar_prefix: '__1_')
    }

    # puts format_src(Steadfast.to_source(ast2))
    refute_nil Steadfast.find(ast) { it in Steadfast::P::CallNode }

    l = Steadfast.eval_ast(ast2, binding:, translate_backtrace: true)
    e = capture_exception { l.() }
    assert_kind_of NoMethodError, e
    loc = bt_entry_location(e.backtrace.first)
    assert_equal [__FILE__, raise_line], loc
  end

  def test_inline_call_node_positional_args_too_many_args
    foo_ast = Steadfast.quote(binding) {
      ->(x) {
        x + 4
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
    assert_equal [8, 3], l.()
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

  def test_inline_lambda_with_mixed_args
    foo_ast = Steadfast.quote(binding) {
      ->(a, b, *c, d, x:, y:, **z) {
        [a, b, c, d, x, y, z]
      }
    }
    ast = Steadfast.quote(binding) {
      ->() {
        x = 1
        [foo(5, 4, 3, 2, 1, x: 2, y: 5, foo: 42), x]
      }
    }

    ast2 = Steadfast.rewrite(ast) { |n|
      next n if !(n in Steadfast::P::CallNode(receiver: nil, name: :foo))

      Steadfast.inline_call_node(n, foo_ast, lvar_prefix: '__1_')
    }

    refute_nil Steadfast.find(ast) { it in Steadfast::P::CallNode }

    l = Steadfast.eval_ast(ast2, binding:, translate_backtrace: true)
    assert_equal [[5, 4, [3, 2], 1, 2, 5, { foo: 42 }], 1], l.()
  end
end

class InlineCallNodeFromMethodTest < Minitest::Test
  def foo(x, y)
    x + y
  end

  def test_inline_call_node_from_method
    foo_ast = Steadfast.to_ast(method(:foo))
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
end

class InlineCallNodeBeginBlockTest < Minitest::Test
  def foo(x, y)
    raise 'BOOM'
  rescue => e
    e
  end

  def test_inline_call_node_with_begin_rescue_block
    foo_ast = Steadfast.to_ast(method(:foo))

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

    # puts Steadfast.to_source(ast2)
    refute_nil Steadfast.find(ast) { it in Steadfast::P::CallNode }

    l = Steadfast.eval_ast(ast2, binding:, translate_backtrace: true)
    r = l.()
    assert_kind_of Array, r
    assert_equal 2, r.size
    assert_equal 1, r.last
    e = r.first
    assert_kind_of RuntimeError, e
    assert_equal 'BOOM', e.message
  end
end

class InlineCallNodeWithBlockTest < Minitest::Test
  def test_inline_call_node_with_block
    foo_ast = Steadfast.quote(binding) {
      ->(x, &block) {
        block.(x)
      }
    }
    ast = Steadfast.quote(binding) {
      ->() {
        foo(42) { |y| y + 3 }
      }
    }
    ast2 = Steadfast.rewrite(ast) { |n|
      next n if !(n in Steadfast::P::CallNode(receiver: nil, name: :foo))

      Steadfast.inline_call_node(n, foo_ast, lvar_prefix: '__1_')
    }

    # puts format_src(Steadfast.to_source(ast2))
    refute_nil Steadfast.find(ast) { it in Steadfast::P::CallNode }

    l = Steadfast.eval_ast(ast2, binding:, translate_backtrace: true)
    assert_equal 45, l.()
  end

  def test_inline_call_node_with_nested_blocks
    @buf = []

    div_ast = Steadfast.quote(binding) {
      ->(&block) {
        @buf << :div_in
        block.()
        @buf << :div_out
      }
    }
    ast = Steadfast.quote(binding) {
      -> {
        div {
          div {
            div {
              @buf << 1
            }
          }
        }
      }
    }

    last_inline_id = 0
    ast2 = Steadfast.rewrite(ast) { |n, &b|
      next n if !(n in Steadfast::P::CallNode(receiver: nil, name: :div))

      n2 = Steadfast.inline_call_node(n, div_ast, lvar_prefix: "__#{last_inline_id += 1}_")
      Steadfast.rewrite(n2, &b)
    }

    r = Steadfast.eval_ast(ast2, binding:).()
    assert_equal [:div_in, :div_in, :div_in, 1, :div_out, :div_out, :div_out], r
  end

  def test_inline_call_node_method_target_with_block
    skip
  end

  def test_inline_call_node_method_target_with_block_using_yield
    skip
  end

  def test_inline_call_node_with_block_argument
    skip
    
    @buf = []

    div_ast = Steadfast.quote(binding) {
      ->(&block) {
        @buf << :div_in
        block.()
        @buf << :div_out
      }
    }
    ast = Steadfast.quote(binding) {
      foo = -> { @buf << 1 }
      -> {
        div {
          div {
            div(&foo)
          }
        }
      }
    }

    last_inline_id = 0
    ast2 = Steadfast.rewrite(ast) { |n, &b|
      next n if !(n in Steadfast::P::CallNode(receiver: nil, name: :div))

      n2 = Steadfast.inline_call_node(n, div_ast, lvar_prefix: "__#{last_inline_id += 1}_")
      Steadfast.rewrite(n2, &b)
    }
    # puts format_src(Steadfast.to_source(ast2))

    r = Steadfast.eval_ast(ast2, binding:).()
    assert_equal [:div_in, :div_in, :div_in, 1, :div_out, :div_out, :div_out], r
  end
end
