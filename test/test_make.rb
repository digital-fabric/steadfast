# frozen_string_literal: true

require_relative './helper'

class MakeNodeTest < Minitest::Test
  include Steadfast::Make

  def test_make_node
    n = make_node('-> { 42 }')
    assert_kind_of Steadfast::P::LambdaNode, n
    assert_equal 1, n.start_line
    assert_nil n.send(:source).__filename__
    assert_source_match '-> { 42 }', Steadfast.to_source(n)
    assert_equal 42, Steadfast.eval_ast(n).()
  end

  def test_make_node_with_location
    line = __LINE__ + 1
    l = -> { 3 }
    l_ast = Steadfast.to_ast(l)

    n = make_node('-> { 42 }', location: l_ast)
    assert_kind_of Steadfast::P::LambdaNode, n
    assert_equal line, n.start_line
    assert_equal __FILE__, n.send(:source).__filename__
    assert_source_match '-> { 42 }', Steadfast.to_source(n)
    assert_equal 42, Steadfast.eval_ast(n).()
  end

  def test_make_node_bad_syntax
    assert_raises(SyntaxError) { make_node('l(abc') }
  end

  def test_make_node_lvars
    n = make_node('x')
    assert_kind_of Steadfast::P::CallNode, n
    assert_equal :x, n.name

    n = make_node('x', lvars: [:y])
    assert_kind_of Steadfast::P::CallNode, n
    assert_equal :x, n.name

    n = make_node('x', lvars: [:x])
    assert_kind_of Steadfast::P::LocalVariableReadNode, n
    assert_equal :x, n.name
  end

  def test_make_node_binding
    x = 1

    n = make_node('x')
    assert_kind_of Steadfast::P::CallNode, n
    assert_equal :x, n.name

    n = make_node('y', binding:)
    assert_kind_of Steadfast::P::CallNode, n
    assert_equal :y, n.name

    n = make_node('x', binding:)
    assert_kind_of Steadfast::P::LocalVariableReadNode, n
    assert_equal :x, n.name
  end

  def test_make_node_lvars_plus_binding
    x = 1

    n = make_node('x + y', binding:)
    assert_kind_of Steadfast::P::CallNode, n
    assert_equal :+, n.name
    assert_kind_of Steadfast::P::LocalVariableReadNode, n.receiver
    assert_equal :x, n.receiver.name
    assert_kind_of Steadfast::P::CallNode, n.arguments.arguments[0]
    assert_equal :y, n.arguments.arguments[0].name

    n = make_node('x + y', lvars: [:y])
    assert_kind_of Steadfast::P::CallNode, n
    assert_equal :+, n.name
    assert_kind_of Steadfast::P::CallNode, n.receiver
    assert_equal :x, n.receiver.name
    assert_kind_of Steadfast::P::LocalVariableReadNode, n.arguments.arguments[0]
    assert_equal :y, n.arguments.arguments[0].name

    n = make_node('x + y', binding:, lvars: [:y])
    assert_kind_of Steadfast::P::CallNode, n
    assert_equal :+, n.name
    assert_kind_of Steadfast::P::LocalVariableReadNode, n.receiver
    assert_equal :x, n.receiver.name
    assert_kind_of Steadfast::P::LocalVariableReadNode, n.arguments.arguments[0]
    assert_equal :y, n.arguments.arguments[0].name
  end

  def test_steadfast_make_node
    n = Steadfast.make_node('-> { 42 }')
    assert_kind_of Steadfast::P::LambdaNode, n
    assert_equal 1, n.start_line
    assert_nil n.send(:source).__filename__
    assert_source_match '-> { 42 }', Steadfast.to_source(n)
    assert_equal 42, Steadfast.eval_ast(n).()
  end
end

class MakeDefTest < Minitest::Test
  include Steadfast::Make

  def test_make_def
    l1 = -> {
      'foo'
    }
    n = make_def(:foo, body: Steadfast.to_ast(l1).find { it in Steadfast::P::StatementsNode })
    assert_kind_of Steadfast::P::DefNode, n
    assert_equal :foo, n.name
    assert_source_match "def foo(); 'foo'; end", Steadfast.to_source(n)

    o = Object.new
    Steadfast.eval_ast(n, receiver: o)
    assert_equal 'foo', o.foo
  end

  def test_make_def_location
    e_line = __LINE__ + 2
    l1 = -> {
      raise 'foobar'
    }
    n = make_def(:foo, body: Steadfast.to_ast(l1).find { it in Steadfast::P::StatementsNode })
    assert_kind_of Steadfast::P::DefNode, n
    assert_equal :foo, n.name
    assert_source_match "def foo(); raise 'foobar'; end", Steadfast.to_source(n)

    o = Object.new
    Steadfast.eval_ast(n, receiver: o)

    e = capture_exception { o.foo }
    assert_kind_of RuntimeError, e
    assert_equal 'foobar', e.message
    bt = Steadfast::SourceMapping.translate_backtrace(e.backtrace)
    assert_equal [__FILE__, e_line], bt_entry_location(bt[0])
  end

  def test_make_def_params
    l1 = ->(x, y) { x + y }
    l_ast = Steadfast.to_ast(l1)
    params = l_ast.find { it in Steadfast::P::ParametersNode }
    body = l_ast.find { it in Steadfast::P::StatementsNode }
    n = make_def(:add, params:, body:)
    assert_kind_of Steadfast::P::DefNode, n
    assert_equal :add, n.name
    assert_source_match "def add(x, y); x + y; end", Steadfast.to_source(n)

    o = Object.new
    Steadfast.eval_ast(n, receiver: o)
    assert_equal 7, o.add(3, 4)
  end

  def test_make_def_invalid_name
    l1 = ->() { 42 }
    assert_raises(SyntaxError) { make_def(1, body: nil) }
    assert_raises(SyntaxError) { make_def(nil, body: nil) }
    assert_raises(SyntaxError) { make_def('1a', body: nil) }
    assert_raises(SyntaxError) { make_def('b a', body: nil) }
    assert_raises(SyntaxError) { make_def('c:a', body: nil) }
    assert_raises(SyntaxError) { make_def('D:a', body: nil) }
    assert_raises(SyntaxError) { make_def('foo(x)', body: nil) }
    assert_raises(SyntaxError) { make_def('foo; end; exit', body: nil) }
    make_def('Wd', body: nil)
    make_def('_é', body: nil)
    make_def('_ù', body: nil)
    make_def('ù', body: nil)
    make_def('zλ', body: nil)
  end

  def test_steadfast_make_def
    n = Steadfast.make_def('foo', body: nil)
    assert_kind_of Steadfast::P::DefNode, n
  end
end

class MakeLVarReadTest < Minitest::Test
  include Steadfast::Make

  def test_make_lvar_read
    n = make_lvar_read(:foo)
    assert_kind_of Steadfast::P::LocalVariableReadNode, n
    assert_equal :foo, n.name
  end

  def test_make_lvar_read_invalid_name
    assert_raises(SyntaxError) { make_lvar_read(1) }
    assert_raises(SyntaxError) { make_lvar_read(nil) }
    assert_raises(SyntaxError) { make_lvar_read(true) }
    assert_raises(SyntaxError) { make_lvar_read('1d') }
    assert_raises(SyntaxError) { make_lvar_read('a b')}
    assert_raises(SyntaxError) { make_lvar_read('a; exit!')}
    assert_raises(SyntaxError) { make_lvar_read('a);')}

    %w[_é _ù ù λ].each { make_lvar_read(it) }
  end

  def test_steadfast_make_lvar_read
    n = Steadfast.make_lvar_read(:foo)
    assert_kind_of Steadfast::P::LocalVariableReadNode, n
  end
end

class MakeLiteralTest < Minitest::Test
  include Steadfast::Make

  def test_make_literal
    n = make_literal(42)
    assert_kind_of Steadfast::P::IntegerNode, n
    assert_equal 42, Steadfast.eval_ast(n)

    n = make_literal(true)
    assert_kind_of Steadfast::P::TrueNode, n
    assert_equal true, Steadfast.eval_ast(n)

    n = make_literal(nil)
    assert_kind_of Steadfast::P::NilNode, n
    assert_nil Steadfast.eval_ast(n)

    n = make_literal('foo')
    assert_kind_of Steadfast::P::StringNode, n
    assert_equal 'foo', Steadfast.eval_ast(n)

    n = make_literal(:foo)
    assert_kind_of Steadfast::P::SymbolNode, n
    assert_equal :foo, Steadfast.eval_ast(n)

    n = make_literal([:foo, { bar: 'baz' }])
    assert_kind_of Steadfast::P::ArrayNode, n
    assert_equal [:foo, { bar: 'baz' }], Steadfast.eval_ast(n)
  end

  def test_make_array
    n = make_array([1, 2, 3])
    assert_kind_of Steadfast::P::ArrayNode, n
    assert_equal [1, 2, 3], Steadfast.eval_ast(n)

    n = make_array([1, true, false, nil, 'abc', :def, /ghi/])
    assert_kind_of Steadfast::P::ArrayNode, n
    assert_equal [1, true, false, nil, 'abc', :def, /ghi/], Steadfast.eval_ast(n)

    n = make_array([1, ['2', 3], [[:foo, 5, [/ghi/]]]])
    assert_kind_of Steadfast::P::ArrayNode, n
    assert_equal [1, ['2', 3], [[:foo, 5, [/ghi/]]]], Steadfast.eval_ast(n)

    assert_raises(ArgumentError) { make_array(1) }
    assert_raises(ArgumentError) { make_array([Object.new]) }
  end

  def test_make_array_with_nodes
    x = 4
    n = make_array([
      1,
      Steadfast.quote { :foo },
      Steadfast.quote { x + 3 }
    ])
    assert_kind_of Steadfast::P::ArrayNode, n
    assert_equal [1, :foo, 7], Steadfast.eval_ast(n, binding:)
  end

  def test_make_hash_with_hash
    n = make_hash({ 1 => 2 })
    assert_kind_of Steadfast::P::HashNode, n
    assert_equal({ 1 => 2 }, Steadfast.eval_ast(n))

    n = make_hash({ a: 1, b: 2 })
    assert_kind_of Steadfast::P::HashNode, n
    assert_equal({ a: 1, b: 2 }, Steadfast.eval_ast(n))

    n = make_hash({ a: [1, 2, 3], b: { c: 'd' } })
    assert_kind_of Steadfast::P::HashNode, n
    assert_equal({ a: [1, 2, 3], b: { c: 'd' } }, Steadfast.eval_ast(n))
  end

  def test_make_hash_with_keyword_hash_node
    call_node = Steadfast.quote { foo(a: 1, (b + c) => (c + d)) }
    kw_hash_node = call_node.arguments.arguments[0]
    assert_kind_of Steadfast::P::KeywordHashNode, kw_hash_node
    n = make_hash(kw_hash_node)
    assert_kind_of Steadfast::P::HashNode, n
    assert_source_match "{ a: 1, (b + c) => (c + d) }", Steadfast.to_source(n)
  end

  def test_make_hash_with_hash_containing_nodes
    h = {
      Steadfast.quote { :foo } =>
      Steadfast.quote { 42 },
      bar: Steadfast.quote { "43" }
    }
    n = make_hash(h)
    assert_kind_of Steadfast::P::HashNode, n
    assert_equal({ foo: 42, bar: "43" }, Steadfast.eval_ast(n))
  end

  module Foo
  end

  def test_make_literal_class_module
    n = make_literal(String)
    assert_kind_of Steadfast::P::ConstantReadNode, n
    assert_equal String, Steadfast.eval_ast(n)

    n = make_literal(Foo)
    assert_kind_of Steadfast::P::ConstantPathNode, n
    assert_equal Foo, Steadfast.eval_ast(n)

    n = make_literal(Steadfast::Make)
    assert_kind_of Steadfast::P::ConstantPathNode, n
    assert_equal Steadfast::Make, Steadfast.eval_ast(n)
  end
end

class MakeConstantTest < Minitest::Test
  include Steadfast::Make

  ABC = 42

  def test_make_constant
    n = make_constant('ABC')
    assert_kind_of Steadfast::P::ConstantReadNode, n
    assert_equal 42, Steadfast.eval_ast(n, receiver: self)
  end

  def test_make_constant_invalid_name
    assert_raises(SyntaxError) { make_constant('abc') }
    assert_raises(SyntaxError) { make_constant('1QD') }
    assert_raises(SyntaxError) { make_constant('A D') }
  end
end

class MakeStatementsTest < Minitest::Test
  include Steadfast::Make

  def test_make_statements
    n = Steadfast.quote(nil) { 42 }
    n2 = Steadfast.make_statements(n)
    assert_kind_of Steadfast::P::IntegerNode, n
    assert_kind_of Steadfast::P::StatementsNode, n2
    assert_equal 42, Steadfast.eval_ast(n)
    assert_equal 42, Steadfast.eval_ast(n2)

    n = Steadfast.quote(nil) { 42; 43 }
    n2 = Steadfast.make_statements(n)
    assert_kind_of Steadfast::P::StatementsNode, n2
    assert_equal n, n2

    buf = []
    s1 = Steadfast.quote(binding) { buf << 42 }
    s2 = Steadfast.quote(binding) { buf << 43; :foo }
    n2 = Steadfast.make_statements([s1, s2])
    assert_kind_of Steadfast::P::StatementsNode, n2
    assert_equal :foo, Steadfast.eval_ast(n2, binding:)
    assert_equal [42, 43], buf

    n2 = Steadfast.make_statements([])
    assert_kind_of Steadfast::P::StatementsNode, n2
    assert_nil Steadfast.eval_ast(n2)
  end

  def test_make_statements_invalid_statements
    assert_raises(ArgumentError) { Steadfast.make_statements(nil) }
    assert_raises(ArgumentError) { Steadfast.make_statements('1QD') }
    assert_raises(ArgumentError) { Steadfast.make_statements([:foo]) }
  end
end

class MakeParensTest < Minitest::Test
  include Steadfast::Make

  def test_make_parens
    n = Steadfast.quote(nil) { 42 }
    n2 = Steadfast.make_parens(n)
    assert_kind_of Steadfast::P::IntegerNode, n
    assert_kind_of Steadfast::P::ParenthesesNode, n2
    assert_equal 42, Steadfast.eval_ast(n)
    assert_equal 42, Steadfast.eval_ast(n2)

    n = Steadfast.quote(nil) { 42; 43 }
    n2 = Steadfast.make_parens(n)
    assert_kind_of Steadfast::P::ParenthesesNode, n2
    assert_equal 43, Steadfast.eval_ast(n2)

    buf = []
    s1 = Steadfast.quote(binding) { buf << 42 }
    s2 = Steadfast.quote(binding) { buf << 43; :foo }
    n2 = Steadfast.make_parens([s1, s2])
    assert_kind_of Steadfast::P::ParenthesesNode, n2
    assert_equal :foo, Steadfast.eval_ast(n2, binding:)
    assert_equal [42, 43], buf

    n2 = Steadfast.make_parens([])
    assert_kind_of Steadfast::P::ParenthesesNode, n2
    assert_nil Steadfast.eval_ast(n2)
  end

  def test_make_parens_invalid_statements
    assert_raises(ArgumentError) { Steadfast.make_parens(nil) }
    assert_raises(ArgumentError) { Steadfast.make_parens('1QD') }
    assert_raises(ArgumentError) { Steadfast.make_parens([:foo]) }
  end
end

class MakeMultiWriteTest < Minitest::Test
  def test_make_multi_write
    n = Steadfast.make_multi_write([:x, :y], Steadfast.make_node('[3, 4]'))
    assert_kind_of Steadfast::P::MultiWriteNode, n
    
    ast = Steadfast.quote(binding) {
      -> {
        unquote(n)
        [x ** 2, y ** 2]
      }
    }
    l = Steadfast.eval_ast(ast)
    assert_equal [9, 16], l.()
  end

  def test_make_multi_write_with_parameters_node
    nl = Steadfast.quote { ->(a, *b, c) {} }
    np = nl.parameters.parameters
    assert_kind_of Steadfast::P::ParametersNode, np

    n = Steadfast.make_multi_write(np, Steadfast.make_array([1, 2, 3, 4, 5]))
    assert_kind_of Steadfast::P::MultiWriteNode, n
    
    ast = Steadfast.quote(binding) {
      -> {
        unquote(n)
        [a, b, c]
      }
    }
    l = Steadfast.eval_ast(ast)
    assert_equal [1, [2, 3, 4], 5], l.()
  end

  def test_make_multi_write_with_parameters_node_with_optionals
    nl = Steadfast.quote { ->(a, b = 2) {} }
    np = nl.parameters.parameters
    assert_kind_of Steadfast::P::ParametersNode, np

    assert_raises(Steadfast::Error) {
      Steadfast.make_multi_write(np, Steadfast.make_array([]))
    }
  end

  def test_make_multi_write_single_assignment
    nl = Steadfast.quote { ->(a) {} }
    np = nl.parameters.parameters
    assert_kind_of Steadfast::P::ParametersNode, np

    n = Steadfast.make_multi_write(np, Steadfast.make_array([42]))
    assert_kind_of Steadfast::P::LocalVariableWriteNode, n
    
    ast = Steadfast.quote(binding) {
      -> {
        unquote(n)
        [a]
      }
    }
    l = Steadfast.eval_ast(ast)
    assert_equal [42], l.()
  end
end

class MakeMatchRequiredTest < Minitest::Test
  def test_make_match_required
    value = Steadfast.make_hash({ a: 1, b: 2 })
    mapping = { a: :foo, b: :bar }
    n = Steadfast.make_match_required(value, mapping)
    assert_kind_of Steadfast::P::MatchRequiredNode, n

    foo = nil; bar = nil
    Steadfast.eval_ast(n, binding:)
    assert_equal 1, foo
    assert_equal 2, bar
  end
end

class MakeMatchPredicateTest < Minitest::Test
  def test_make_match_predicate
    value = Steadfast.make_hash({ a: 1, b: 2 })
    mapping = { a: :foo, b: :bar }
    n = Steadfast.make_match_predicate(value, mapping)
    assert_kind_of Steadfast::P::MatchPredicateNode, n

    foo = nil; bar = nil
    Steadfast.eval_ast(n, binding:)
    assert_equal 1, foo
    assert_equal 2, bar
  end
end
