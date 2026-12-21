## Simple

```ruby
# inline lambda generation
def make_adder(v)
  ->(x) { x + v }
end

# string interpolation
def make_adder(v)
  eval("->(x) { x + #{v.inspect} }")
end

# quote/unquote
def make_adder(v)
  ast = quote { ->(x) { x + unquote(v) } }
  eval(ast.to_source)
end
```

## Validator

An example of how such a mechanism may be used, here's how we may define a
general-purpose argument validator:

```ruby
# inline lambda generation
def create_validator(*conds)
  ->(v) {
    conds.each { raise unless it === v }
    v
  }
end

# string interpolation
def create_validator(*conds)
  code = <<~RUBY
    ->(v) {
      #{conds.map { "raise unless (#{it.inspect}) === v;" }.join}
    }
  RUBY
  eval(code)
end

# quote/unquote
def create_validator(*conds)
  # quote returns an AST
  ast = quote {
    ->(v) {
      unquote conds.map { |c| quote { unquote(c) === v } }
      v
    }
  }
  eval(ast.to_source)
end
```

## Papercraft template compiler

```ruby
# source:
t = ->(foo) {
  div {
    if foo
      h1 'foo'
    else
      h2 'bar'
    end
  }
}

# compiled:
->(__buffer__, foo) {
  __buffer__.<<("<div>")
  if foo
    __buffer__.<<("<h1>foo</h1>")
  else
    __buffer__.<<("<h2>bar</h2>")
  end
  __buffer__.<<("</div>")
  __buffer__
}
```

We need to generate a lambda, which we do with #make_lambda, because we need to
prepend the __buffer__ param to the list of lambda params. The body of the
lambda is compiled from the given template AST with compile_html.

```ruby
# @param template [Proc] original template
# @return [Proc] compiled template
def compile(template)
  ast = Sirop.ast(template)
  compiled = Sirop.make_lambda(
    parameters: [:__buffer__, *ast.parameters],
    body: compile_html(ast)
  }
  eval(Sirop.to_source(compiled))
end
```

This is the hard part - how to "mutate" the original AST into the compiled form.
We could do this using a MutationVisitor, which is similar to the current
implementation of Papercraft, but what would be interesting is to see if we can
do this using some kind of DSL that allows us to visit each node in the AST and
either emit it or emit some specialized code:

```ruby
# @param ast [Prism::Node] template body ast
# @return [Prism::Node] compiled ast
def compile_html(ast)
  html_parts = []
  flusher = -> {
    return nil if html_parts.empty?

    html = html_parts.join; html_parts.clear
    quote(locals: [:__buffer__]) { __buffer__ << unquote(html) }
  }
  quote(locals: [:__buffer__, *ast.parameters]) {
    unquote(
      ast_transform(ast) { |node, transform|
        if html_tag?(node)
          emit_html(node, transform, html_parts, flusher)
        else
          [flusher.(), *transform.(node)]
        end
      }
    )
    unquote(flusher.() || :__nop__)
    __buffer__
  }
end

def html_tag?(node)
  node.is_a?(Prism::CallNode) && node.receiver.nil? && other_conditions(node)
end

def emit_html(node, transform, html_parts, flusher)
  if node.block?
    emit_html_with_block(node, transform, html_parts, flusher)
  else
    html_parts << format_html_tag(node)
  end
end

def emit_html_with_block(node, transform, html_parts, flusher)
  html_parts << format_html_open_tag(node)
  ast = transform.(node.block)
  html_parts << format_html_close_tag(node)
  ast
end
```

How does quote work?

```ruby
def quote(**opts, &block)
  ast = Sirop.ast(block)

  # the quote_transform will mutate the ast such that any call to unquote inside
  # the block will be replaced with the result of the actual unquote call
  ast_transform(ast, **opts) { |node, transform|
    if unquote_call?(node)
      unquote_value_to_ast(node.parameters[0], transform)
    else
      node
    end
  }
end
```

How does unquote work?

```ruby
# @param v [any] value
# @return [Prism::Node] AST node
def unquote(v)
  case v
  when nil, Prism::Node
    v # if nil is returned, nothing is emitted into the quote block
  else
    to_ast(v)
  end
end

def to_ast(v)
  case v
  when nil
    Prism::NilNode.new(...)
  when true
    Prism::TrueNode.new(...)
  when Integer
    Prism::IntegerNode.new(...)
  # etc...
  end
end
```

Additional tools required:

```ruby
def ast_transform(ast, &block)
  transform = ->(node) { block.(node, transform) }
  block.(ast, transform)
end
```

## ERB compiler

Can we implement an ERB compiler with quote/unquote?

```ruby
TEMPLATE = <<~ERB
  <ul>
    <% @items.each do |i| %>
      <li><%= i %></li>
    <% end %>
  </ul>
ERB

# compiled proc looks like:
-> {
  __buffer__ = +'<ul>'
  @items.each do |i|
    __buffer << "<li>#{i}</li>"
  end
  __buffer << '</ul>'
  __buffer__
}

# @param template [String]
# @return [Proc]
def compile_erb(template)
  parts = TEMPLATE.split(/(\<%\=?.+)%\>/).map(&:strip)
  ast = quote {
    __buffer__ = +''
    unquote(
      parts.map do |p|
        case p
        when m = p.match(/\<%\= (.+)/)
          quote { __buffer__ << "#{unquote_verbatim(m[1])}" }
        when m = p.match(/\<% (.+)/)
          quote { unquote_verbatim(m[1]) }
        else
          quote { __buffer__ << unquote(p) }
        end
      end
    )
    __buffer__
  }
  eval(Sirop.to_source(ast))
end
```

This is a very simple compiler, not at all optimized, but it shows how this
could be done. If we want to buffer html parts and then flush them into
`__buffer__ << ...` expressions, we'll need to employ the technique shown above
for the Papercraft compiler, but this is totally doable.

Additional tools:

```ruby
def unquote_verbatim(str)
  # this could be a bit more complicated, if we need to take into account local vars etc.
  magically_convert_string_to_ast(str)
end
```

## Something like has_many

The Rails implementation of `has_many` is amazingly complex! But finally, it
does get down to a bunch of `eval`s, or rather, `class_eval`:

```ruby
# https://github.com/rails/rails/blob/c9e85dbe297e248dd2f217d04f84a94881ac046a/activerecord/lib/active_record/associations/builder/association.rb#L103
def self.define_readers(mixin, name)
  mixin.class_eval <<-CODE, __FILE__, __LINE__ + 1
    def #{name}
      association = association(:#{name})
      deprecated_associations_api_guard(association, __method__)
      association.reader
    end
  CODE
end
```

We need a way to define a method:

```ruby
def define_readers(mixin, name)
  ast = Sirop.make_method(
    name: name,
    parameters: [],
    body: quote {
      association = association(unquote(name))
      deprecated_associations_api_guard(association, __method__)
      association.reader
    }
  )
  mixin.class_eval(Sirop.to_source(ast))
end
```

Actually, Ruby syntax allows us to do the following:

```ruby
def define_readers(mixin, name)
  ast = quote {
    def unquote(name)
      association = association(unquote(name))
      deprecated_associations_api_guard(association, __method__)
      association.reader
    end
  }
  mixin.class_eval(Sirop.to_source(ast))
end
```

While the syntax is a bit confusing, this is exactly how it looks in Elixir:

```elixir
defmacro define_function(name, return_value) do
  # Ensure the name is an atom (e.g., :my_func)
  func_name = String.to_atom("#{name}")

  quote do
    # Unquote `func_name` inside the function header
    def unquote(func_name)() do
      unquote(return_value)
    end
  end
end
```

## Can we do the same for a lambda definition?

Suppose we want to create a lambda with arbitrary parameters (e.g. the
Papercraft compiler):

```ruby
quote {
  ->(__buffer__, unquote(ast.parameters)) { 42 }
}
```

While Prism does parse this, the whole AST looks bizarre and quite distorted,
which may lead to all kinds of problems when trying to transform it back to
source code. We might want to experiment with this, but on the whole, this may
lead to unforseen problems and limitations, and may also significantly
complicate the implementation.

Let's put this aside for the moment, and concentrate on providing simpler tools for defining methods and lambdas:

```ruby
quote {
  def_method(unquote(name), a, b, *, **, &) {
    ...
  }

  def_lambda(__buffer__, unquote(ast.arguments)) {
    ...
  }
}
```

Yeah, that's much clearer, and also simpler to implement.

## Interim summary 1

So, we have the following tools:

- `quote { ... }` (convert given block to ast)
- `unquote(v)` (convert arbitrary value to ast (inside quote))
- `ast_transform(ast) { |node, transformer| ... }` (deep transform ast)

- `unquote_verbatim(str)` (convert given source code to ast)
- `def_method(unquote(name), *params) { ... }` (define method)
- `def_lambda(*params) { ... }` (define lambda)

## What about source locations?

One simple option is to synthesize the AST and also synthesize the location info
of the macro definition:

```ruby
# adder.rb:
def make_adder(v)
  ast = quote {
    ->(x) {
      x + unquote(v)
    }
  }
  eval(ast.to_source, *ast.source_location)
end

adder = make_adder(1)
adder(:a)
#=> BOOM: undefined method '+' ...
# from adder.rb:4:in ...
# from adder.rb:11:in '<main>'
```

At least for a beginning, this should work fine. Eventually, we might want to
cache "rendered" source code with synthetic source locations such as
`(:adder:foo):1', which we might express with:

```ruby
ast = quote(key: 'adder:foo') { ... }
```

## More on the Behaviour of unquote

### unquote(nil)

The above `unquote` implementation behaviour when passed a `nil` is problematic.
We need to be able to inject a nil into the quoted code.

### unquote([...].map { ... })

When calling unquote with an array, we also need to differentiate between an
array of normal values and an array of AST nodes, like in the validator example
above. We can be more explicit about it by providing another tool, e.g.:

```ruby
# implicit (same as validator example above)
def create_validator(*conds)
  # quote returns an AST
  ast = quote {
    ->(v) {
      unquote(
        conds.map { |c| quote { unquote(c) === v } }
      )
      v
    }
  }
  eval(ast.to_source)
end

# explicit
def create_validator(*conds)
  # quote returns an AST
  ast = quote {
    ->(v) {
      unquote_block(
        conds.map { |c| quote { unquote(c) === v } }
      )
      v
    }
  }
  eval(ast.to_source)
end
```

## Interim summary 2

So, we have the following tools:

- `quote { ... }` (convert given block to ast)
- `unquote(v)` (convert arbitrary value to ast (inside quote))
- `ast_transform(ast) { |node, transformer| ... }` (deep transform ast)

- `unquote_verbatim(str)` (convert given source code to ast)
- `unquote_block([...])` (convert given array of nodes to a block node) (???)
- `def_method(unquote(name), *params) { ... }` (define method)
- `def_lambda(*params) { ... }` (define lambda)

## Deep transform of a block (Test example)

Suppose we want to define a test DSL:

```ruby
# taking inspiration from https://zig.guide/getting-started/running-tests/

require 'footest'

test 'always succeeds' {
  expect(true)
}

test 'always fails' {
  expect(false)
}

test 'expression' {
  expect(1  + 1 != 2)
}

# expect an exception
test 'raise' {
  expect_raises(NoMethodError, foo.bar)
}

# regexp
test 'raise' {
  expect 'foobar' =~ /baz/
  expect (m = 'foo'.match(/f(.+)/)) && m[1] == 'oo'
}

# custom expect
```

With this syntax, we can avoid implementing expect with a block. Instead We need
to intercept the calls to `expect` as follows:

```ruby
def test(name, &block)
  ast = Sirop.ast(block)
  transformed = mutate(ast) { |node, transform|
    if node in Prism::CallNode, receiver: nil, name: :expect, arguments:)
      quote { assert { unquote(arguments[0]) } }
    else
      transform.(node)
    end
  }
  test_case = Testing::TestCase.new(name, eval_ast(transformed))
end
```

So here we add an `ast_match` Gtool for matching a node by type and by arbitrary
properties, but we can also use pattern matching, which Prism already supports:

```ruby
ast_transform(ast) { |node, transform|
  case node
  in Prism::CallNode(receiver: nil, name: :expect, arguments: [expr, *])
    quote { test.assert { unquote(node.arguments[0]) } }
  else
    transform.(node)
  end
}
```

So, actually no need to have our own tool, just use regular pattern matching.

## Generating code and saving it

Rails generators use ERB templates, here's an excerpt:

```erb
class <%= migration_class_name %> < ActiveRecord::Migration[<%= ActiveRecord::Migration.current_version %>]
  def change
    create_table :<%= table_name %><%= render_table_with_dom_id %> do |t|
<% attributes.each do |attribute| -%>
<% if attribute.password_digest? -%>
      t.string :password_digest<%= attribute.inject_options %>
<% elsif attribute.token? -%>
      t.string :<%= attribute.name %><%= attribute.inject_options %>
<% else -%>
      t.<%= attribute.type %> :<%= attribute.name %><%= attribute.inject_options %>
<% end -%>
<% end -%>
<% if options[:timestamps] -%>
      t.timestamps
<% end -%>
    end
  end
end
```

How would it look with quote/unquote?

```ruby
version = ActiveRecord::Migration.current_version
ast = quote do
  def_class(unquote(migration_class_name), ActiveRecord::Migration[unquote(version)]) do
    def change
      create table unquote(table_name) do |t|
        unquote attributes.map do |attribute|
          opts = attribute.inject_options
          if attribute.password_digest?
            quote { t.string unquote(:"password_digest#{opts}") }
          elsif attribute.token?
            quote { t.string unquote(:"#{attribute.name}#{opts}") }
          else
            # note use of unquote as method name
            quote { t.send(unquote(attribute.type), unquote(:"#{opts}") }
          end
        end
        unquote(
          options[:timestamps] ? quote { t.timestamps } : :__nop__
        )
      end
    end
  end
end

IO.write(fn, Sirop.to_source(ast))
```

## Class/module definitions

Actually, Prism does accept class definitions in the form:

```ruby
class unquote(c) < A::B::unquote(1)
  def x; 1; end
end
```

But it fucks up syntax highlighting, at least in Zed, so we'll probably want to
have `def_class` and `def_module`.

## The nil problem revisited

In order to allow `unquote` to emit nothing, we introduce the `:__nop__` value,
which lets us conditionally emit code. Quick recap: unquote is evaluated at
compile time, while the surrounding quoted code is evaluated at run time. So
unquote allows us to conditionally generate code. Using `:__nop__` allows us to
treat nil as a normal value.

```ruby
def gen(x, print)
  ast = quote {
    unquote(
      print ? quote { puts "Adding to #{unquote(x)}" } : :__nop__
    )
    x + 1
  }
end
```

## Interim summary 3

So, we have the following tools:

- `quote { ... }` (convert given block to ast)
- `unquote(v)` (convert arbitrary value to ast (inside quote))
- `ast_transform(ast) { |node, transformer| ... }` (deep transform ast)
- `:__nop__` special value for emitting nothing

- `unquote_verbatim(str)` (convert given source code to ast)
- `unquote_block([...])` (convert given array of nodes to a block node) (???)

- `def_class(class_name, base_class = nil) { ... }` (define class)
- `def_module(module_name) { ... }` (define module)
- `def_method(unquote(name), *params) { ... }` (define method)
- `def_lambda(*params) { ... }` (define lambda)

Remarks and observations:

- `unquote` is eavaluated at macro compile time, which lets us generate code
  conditionally.
- `unquote_block` can be used to transform any enumerable into a block of code.
  Here, too, we may use `:__nop__`:

  ```ruby
  quote {
    unquote_block items.map { |i|
      i.show? ? quote { t.send(unquote(i.to_sym), true) } : :__nop__
    }
  }
  ```

## unquoting a method call

In the above last example, we want to generate a method call based on some
unquoted value. We need a tool for doing this:

```ruby
quote {
  # instead of
  t.send(unquote(m), *, **, &)

  # do this
  t.__call__(unquote(m), *, **, &)
}
```

## Interim summary 4

So, we have the following tools:

- `quote { ... }` (convert given block to ast)
- `unquote(v)` (convert arbitrary value to ast (inside quote))
- `ast_transform(ast) { |node, transformer| ... }` (deep transform ast)
- `:__nop__` special value for emitting nothing

- `unquote_verbatim(str)` (convert given source code to ast)
- `unquote_block([...])` (convert given array of nodes to a block node) (???)

- `o.__call__(m, *, **, &)` (method call with arbitrary method name)
- `def_class(class_name, base_class = nil) { ... }` (define class)
- `def_module(module_name) { ... }` (define module)
- `def_method(unquote(name), ...) { ... }` (define method)
- `def_lambda(*params) { ... }` (define lambda)

Remarks and observations:

- `unquote` is eavaluated at macro compile time, which lets us generate code
  conditionally.
- `unquote_block` can be used to transform any enumerable into a block of code.
  Here, too, we may use `:__nop__`:

  ```ruby
  quote {
    unquote_block items.map { |i|
      i.show? ? quote { t.__call__(unquote(i.name), true) } : :__nop__
    }
  }
  ```

## Enhancing methods

Suppose we want to be able to automagically memoize arbitrary methods.

The traditional approach would be something like:

```ruby
# by defining a module (should work, but check it)
module Memoize
  def memoize(*methods)
    mod = Module.new
    methods.each do |m|
      mod.define_method(m) { (@memo ||= {})[m] ||= super }
    end
    prepend(mod)
  end
end
```

With quote/unqoute:

```ruby
module Memoize
  def memoize(*methods)
    methods.each do |m|
      ast = Sirop.to_ast(method(m))
      # in place mutation (can we make this work?)
      # Sirop.mutate(root, node => replacement, ...)
      memoized = Sirop.mutate(
        ast,
        ast.body => quote { (@memo ||= {})[m] = (unqoute(ast.body)) }
      )
      eval(Sirop.to_source(memoized))
    end
  end
end
```

## Mutating an AST

We introduce `#mutate` method which are used to do a deep transform.

```ruby
# mutate with a block
l1 = ->(x) { 42 }
l2 = Sirop.eval self, Sirop.mutate(Sirop.to_ast(l1)) { |n|
  n.is_a?(Prism::IntegerNode) ? quote { 43 } : n
}

# mutate with node replacement hash
ast = Sirop.to_ast(method(:foo))
Sirop.eval self, Sirop.mutate(
  ast, ast.body => quote {
    (@memo ||= {})[m] = (unqoute(ast.body))
  }
)
```

Added tools:

- `Sirop.eval(receiver, ast)` - eval the given ast on the given receiver
- `Sirop.mutate(ast) { ... }` - copy the ast, replacing nodes with the result of
  the block
- `Sirop.mutate(ast, n1 => n2)` - copy the ast, replacing nodes with given
  replacements

## RoutingTree

```ruby
# from routing_tree.rb
def emit_wildcard_childless_root_code(buffer, root_path)
  emit_code_line(buffer, '->(path, params) {')
  if root_path != '/'
    re = /^#{Regexp.escape(root_path)}(\/.*)?$/
    emit_code_line(buffer, "  return if path !~ #{re.inspect}")
  end
  emit_code_line(buffer, "  @dynamic_map[#{root_path.inspect}]")
  emit_code_line(buffer, '}')
end
```

What about:

```ruby
def emit_wildcard_childless_root_code(root_path)
  re = /^#{Regexp.escape(root_path)}(\/.*)?$/
  quote {
    ->(path, params) {
      unquote(
        root_path != '/' ?
          quote { return if path != unquote(re) }) : :__nop__
      )
      dynamic_map[unquote(root_path)]
    }
  }
end
```

Further on:

```ruby
def visit_routing_tree_entry(entry:, segment_idx:)
  # If no targets exist in the entry's subtree, we can return nil
  # immediately.
  if !entry[:target] && !find_target_in_subtree(entry)
    return quote { nil }
  end

  if void_route?(entry)
    parent = entry[:parent]
    parametric_sibling = parent && parent[:children] && parent[:children]['[]']
    if parametric_sibling
      return quote { nil }
    end
  end

  return :__nop__ if !entry[:target] && !entry[:children]

  if entry[:target] && entry[:handle_subtree] && !entry[:children]
    if entry[:static] ?
      quote { return @static_map[unquote(entry[:path])] } :
    else
      quote { return @dynamic_map[unquote(entry[:path])] }
    end
  end

  clauses = []
  if entry[:target]
    return_expr = entry[:static] ?
      quote { return @static_map[unquote(entry[:path])] } :
      quote { return @dynamic_map[unquote(entry[:path])] }
    clauses << quote { when nil; unquote(return_expr) }
  end
  if entry[:children]
    clauses << routing_tree_entry_children_clauses(clauses, entry:, segment_idx:)
  end

  # Get next segment
  if !clauses.empty?
    quote {
      case (s = segments[unquote(segment_idx)])
        unquote()
      end
    }
  end
end
```

There are two problems with this, related to how case is parsed. Prism cannot
parse an isolated "when foo" expression. It also can't parse "case x;
unquote(y); end", so we need a way to express this. Maybe:

```ruby
quote {
  __.case(foo) {
    __.when nil
      return nil
    __.else {
      __.case ...
    }
  }
}
```

OK, this looks OK for what it does. But can we take it further?

```ruby
quote {
  __.case(foo) {
    unquote clauses.map { quote {
      __.when(nil) {
        return nil
      }
    }}
    __.else
      unquote {
        if entry[:is_static]
          quote { __.return @static_map['/foo/bar'] }
        else
          quote { __.return @dynamic_map['/foo/bar'] }
        end
      }
  }
}
```

## The binding problem

We have a big problem:

```ruby
def unroll_loop(range, &block)
  quote {
    unquote {
      range.map { |v|
        quote { block.(unquote(v)) }
      }
    }
  }
end
```

The quoted block is not `eval`ed. The block given to unquote is reified from the
AST and then `eval`ed. The problem here is that when `eval`ing the unquoted
block, we don't have access to the binding of `unroll_loop`, since we're running
in the context of a `quote` call. This is the famous "binding of caller"
problem.

A solution would be to explicitly pass the binding to quote:

```ruby
quote(binding) { ... }
```

This allows us to do this, and the syntax cost is negligible. This is good
enough.

## Interim summary 5

Again, the basic tools:

- `quote(?binding) { }`
- `unquote(v)` / `unquote { }`
- `mutate(v)` / `mutate { }`

Source <-> AST:

- `Sirop.to_ast(o)`
- `Sirop.to_source(ast)`
- `eval_ast(ast)`

Synthetic code:

- `__.case(e) { }`/`__.when(e) { }`/`__.if(e) { }` etc.
- `__.def(m, *args) { }`
- `__.lambda(*args) { }`
- `__.(m, *args)` - a synthetic call
- `receiver.__.(m, *args)` - synthetic call with receiver
- `__.begin { }` / `__.rescue(E => e) { }` / `__.ensure { }` etc.

## Implementing something like `__.case`

```ruby
def synthetic_case(expr_ast, body_ast)
  # using the Prism DSL
  Prism::CaseNode(value: expr_ast, body: body_ast, ...)
end

# some are easier:
def synthetic_begin(body_ast)
  quote(binding) { begin { unquote(body_ast) } }
end
```

## The question of backtraces

Since we're generating a synthetic AST, which may be compose of ASTs originating
in different source locations, how can we reflect the true location of each part
of the generated code?

One solution is to just do what tools like ERB or IRB do, and report the
filename as `(sirop)`.

A second solution is to add a `begin/rescue` and translate the backtrace
accordingly, but this solution may prove to be brittle, and inexact.

## unquote outside of quote

We can use `Sirop.to_ast` to convert arbitrary values to AST:

```ruby
Sirop.to_ast(ast) #=> ast
Sirop.to_ast(1) #=> IntegerNode
Sirop.to_ast([ast1, ast2]) #=> StatementsNode
```

# 2026-10-15

## Solving the binding problem

It turns out `binding_of_caller` still exists. Looking at the code, it actually
uses `debug_inspector` behind the scenes. The forward compatibility story for
this gem is not clear, but it does work with Ruby 4.1:

```ruby
require 'debug_inspector'

def get_caller_binding(idx = 3)
  DebugInspector.open { # frame 2
    it.frame_binding(idx) #frame 1
  }
end
```

## Making it possible to evaluate an AST

This might be an interesting goal if the grant proposal is accepted:

```ruby
ast = quote { 1 + 2 }
eval(ast)
```

So, we make it so eval can accept an AST instead of a string.

Some questions:

- Is `Prism::Node` backed by the `pm_node` c struct, or is it Reified. In other
  words, given a (mutated) AST, is it backed by the corresponding c structs?
- How complicated would it be to follow the execution path through the Ruby
  code? At first look it seems quite convoluted, but needs closer scrutiny.
- Should this kind of contribution

## Some examples of code generation:

These examples code be used to demonstrate the power of quote/unquote by doing a
side-by-side comparison of the original code vs the quote/unquote driven one.

- Sequel - `Dataset.def_sql_method` - gradual construction of source code string

  https://github.com/jeremyevans/sequel/blob/b48f23e9ec3db3d8d5e6b2de925b4bf1c0d91c63/lib/sequel/dataset/sql.rb#L241

  ```ruby
  ...
  lines << 'private' if priv
  lines << "def #{'_' if priv}#{type}_sql"
  lines << 'if sql = opts[:sql]; return static_sql(sql) end' unless priv
  lines << "if sql = cache_get(:_#{type}_sql); return sql end" if cacheable
  lines << 'check_delete_allowed!' << 'check_not_limited!(:delete)' if type == :delete
  lines << 'sql = @opts[:append_sql] || sql_string_origin'
  ...
  ```

- Roda - `AllVerbs::RequestMethods` - simple example

  https://github.com/jeremyevans/roda/blob/22a712bef1e87bd5f8e17341bb21747b59348670/lib/roda/plugins/all_verbs.rb#L38

- ActiveRecord - `...::Builder::Association` - simple example

  https://github.com/rails/rails/blob/c9e85dbe297e248dd2f217d04f84a94881ac046a/activerecord/lib/active_record/associations/builder/association.rb#L103

- Memoist - a bit more complex

  https://github.com/matthewrudy/memoist/blob/master/lib/memoist.rb#L163

- Minitest - a bit more complex

  https://github.com/minitest/minitest/blob/581e7d5386def72040e49b036ba49e36e9cb14df/lib/minitest/spec.rb#L8

- ActiveSupport - very complex example (spaghetti level!)

  https://github.com/rails/rails/blob/85dbd088e8dc7338cb80c4d672d0fd1781e0f410/activesupport/lib/active_support/delegation.rb#L152

# 2026-10-26

## method definition with __.def - where are the limits?

How can we express default values for regular arguments?

```ruby
# https://github.com/lostisland/faraday/blob/670f3a6aef13734841e926f991cbb1c47bc3c5ee/lib/faraday/connection.rb#L198

quote {
  # how can we do this?
  __.def(unquote(method), url = nil, params = nil, headers = nil) do
    ...
  end
}
```

## call syntax with unquote

One possibility is doing a `__.call(meth)` or even `receiver.__.call(method)`.

Another possibility is doing `__.unquote(meth)` (maybe as shorthand)

# 2026-10-29 Alternatives to the double underscore syntax

For expressing stuff like `rescue`, `def` etc.

```ruby
__.def(...) { }
$$.def(...) { }
$_.def(...) { }
§.def(...) { }
```

# 2026-11-02

## Tail call to loop

We have a recursive function:

```ruby
def fact(n, acc = 1)
  return acc if n <= 1
  fact(n - 1, n * acc) # <-- Tail position (last operation)
end
```

We can rewrite this to something like:

```ruby
def fact(n, acc = 1)
  loop do
    return acc if n <= 1
    n, acc = [n - 1, n * acc]
  end
end
```

How do we do this?

```ruby
# @param meth [Method]
def rewrite_with_tail_call(meth)
  ast = meth.syntax_tree

  params = ast.parameters
  *body, tail = ast.body.body

  raise "Not a tail call method!" if !(tail.is_a?(Prism::CallNode) && tail.name == meth.name)

  ast2 = quote {
    __.def(unquote(meth.name), unquote(params)) do
      loop {
        unquote(body)
        unquote(convert_tail_call(tail, params))
      }
    end
  }
  meth.receiver.instance_eval(Sirop.to_source(ast2))
end

# @param tail [Prism::Node]
# @param params [Prism::Node]
def convert_tail_call(tail, params)
  arg_count = 0
  quote {
    # __.assign(left, right), in this case we assign
    __.assign(
      unquote([*params.requireds.map(&:name), *params.optionals.map(&:name)]),
      unquote(tail.arguments.arguments)
    )
  }
end
```

Yeah, doable, but not very pretty, not very readable, not very practical for
less-experienced developers.

## Parametric local vars

```ruby
# from the above example:
__.assign(x, y) #=> x = y
__.var(x) #=> x

# but we can also do:
__.local[x] = y

# and following this pattern:
__.ivar[x] = y
__.cvar[x] = y
```

Yeah, this looks like a better approach.

What if we want to synthesize something like:

```ruby
x.y.z[:foo] = :bar
```

We can do:

```ruby
__.call(:x).__.call(:y).__.call(:z)[:foo] = :bar
```

Also, something we need to take into account is the difference between method
calls and local vars, which may not matter for converting an AST to source code,
but *will* matter when calling `eval`. Here, again, is where the `binding`
becomes crucial.

## Another tail-call method, Fibonnaci:

```ruby
def fib(n, a = 0, b = 1)
  return a if n == 0
  fib(n - 1, b, a + b) # <-- Tail position (last operation)
end
```

Converted:

```ruby
def fib(n, a = 0, b = 1)
  loop {
    return a if n == 0
    n, a, b = [n - 1, b, a + b]
  }
end
```

# 2026-11-04

## Dynamically Generated Keywords

Previously, we looked at how we can generate custom syntax parts using e.g.
`__.def`, `__.rescue` etc. Looking at how this is done in Elixir (`unquote({:do,
do_target})`), we can imagine something similar for our tool:

Original version:

```ruby
quote {
  __.case(foo) {
    unquote clauses.map { quote {
      __.when(nil) {
        return nil
      }
    }}
    __.else
      unquote {
        if entry[:is_static]
          quote { __.return @static_map['/foo/bar'] }
        else
          quote { __.return @dynamic_map['/foo/bar'] }
        end
      }
  }
}
```

New syntax:

```ruby
quote {
  unquote(:case, foo) {
    unquote clauses.map { quote {
      unquote(:when, nil) {
        return nil
      }
    }}
    unquote(:else) {
      unquote {
        if entry[:is_static]
          quote { unquote(:return, @static_map['/foo/bar']) }
        else
          quote { unquote(:return, @dynamic_map['/foo/bar']) }
        end
      }
    }
  }
}
```

I don't like it. What about:

```ruby
quote {
  §case(foo) {
    unquote clauses.map { quote {
      §when(nil) {
        return nil
      }
    }}
    §else
      unquote {
        if entry[:is_static]
          quote { §return @static_map['/foo/bar'] }
        else
          quote { §return @dynamic_map['/foo/bar'] }
        end
      }
  }
}
```

This could work, but the problem is that § is not available on all keyboards.
But finally we can use any number of variations on the basic idea of expressing
those keywords as method calls: `$$.def(...) { ... }`, `!.def(...) { ... }` etc.

# 2026-11-10

## Inlining method / lambda calls

For use in Papercraft, but might be interesting for other uses?

```ruby
layout = ->(**, &) {
  html {
    body {
      header 'Header'
      main(**, &)
    }
  }
}

page = Papercraft.render(layout, bar: 42) { |bar:, **|
  h2 'foo'
  p "bar: #{bar}"
}
```

Which should be expanded to:

```ruby
->(**__kwargs__, &) {
  html {
    body {
      header 'Header'
      main {
        h2 'foo'
        p "bar: #{__kwargs__[:bar]}"
      }
    }
  }
}
```

With mutate, composing the two ASTs is easy. The hard part is coming up with an algorithm to rewrite the argument names:

- Anonymous rest args/kwargs should be rewritten to named rest args/kwargs
- local var assignments in the inlined AST should also be renamed, such that no value gets accidentally overwritten

How would the API for this look?

```ruby
Steadfast.inline_ast(layout_ast) { |n|
  # this block is invoked for each CallNode or a
  # anonymous BlockArgumentNode (where expression is nil)

  # the block is expected to either return an AST, which will be inlined (with
  # arguments and local vars rewritten)
  # If nil is returned, nothing is inlined
}
```

We can also design a separate APIs for getting and rewriting local vars and
args:

```ruby
Steadfast.local_vars(ast) #=> returns a list of var names

Steadfast.rewrite_local_vars(ast, **substitutions) #=> returns a mutated AST with substituted var/arg names
```

## Another example

```ruby
l1 = ->(a, b) {
  div {
    foo(a, b, 42)
  }
}

l2 = ->(x, y, z) {
  p {
    yy = y + 2
    bar(x, yy, z + 3)
  }
}

Steadfast.inline(l1_ast, foo: l2_ast)

# Which should give us:
->(a, b) {
  div {
    # we make up new arg names, declare them as local vars, assign the callsite
    # args to them, then compose the inlined AST with the rewritten arg names.
    __1_x = a
    __1_y = b
    __1_z = 42
    # inlined call - the local var is also renamed
    __1_yy = __1_y + 2
    bar(__1_x, __1_yy, __1_z + 3)
  }
}
```

## Nested inlining

If we want to be able to inline recursively - we need to start from the
innermost level:

```ruby
layout = ->(**, &) {
  html { body(**, &) }
}

content = ->(title:, cards:, **) {
  h2 title
  cards.each { |c|
    card(**c)
  }
}

Papercraft.extension[:card] = ->(heading:, text:) {
  div(class: 'card') {
    h3 heading
    p text
  }
}

Papercraft.html(layout, info, &content)
# Which should give us:

->(**__kwargs__) {
  html {
    body {
      # args assignment
      __1_title = __kwargs__[:title]
      __1_cards = __kwargs__[:cards]
      h2 __1_title
      __1_cards.each { |c|
        # args assignment
        __2_heading = c[:heading]
        __2_text = c[:text]
        div(class: 'card') {
          h3 __2_heading
          p __2_text
        }
      }
    }
  }
}
```

So actually, we should do the inlining from the outside in, since that we can
track the renaming prefixes more easily:

```ruby
CN = Ruby::Prism::CallNode
BAN = Ruby::Prism::BlockArgumentNode

def inline(ast, inline_ctx = {}, &)
  mutate(ast) { |n|
    if n in (CN(receiver: nil) | BAN(expression: nil)) && (n2 = yield(n))
      # recursive inlining:
      n2 = inline(ast, inline_ctx, &)
      # return the rewritten inlined ast to the mutator
      next rewrite_inlined_ast(n2, ctx, &)
    end
    n
  }
end
```

## Synthesizing nodes

I already wrote about coming up with a special DSL for expressing keyword
syntax, e.g. `__.rescue` etc. In order to synthesize those nodes, we can employ
`quote` for creating nodes, then mutating them as we need:

```ruby
# call spec: __.rescue(MyError, :e)
def __.rescue(klass, ref)
  rescue_node = quote { begin; rescue; end }.rescue_node
  # naive impl?
  rescue_node.copy(exception: klass, reference: ref)
end
```

To create a local var read node:

```ruby
def __.local_get(name)
  quote { v = 1; v }.body[1].copy(name:)
end

def __.local_set(name, value)
  quote { v = 1 }.body[0].copy(name:, value:)
end
```

## Unquote that returns multiple statements

A common use for unquote (from the examples above) is e.g.:

```ruby
quote { unquote foo.map { quote { unquote(it) + 42 } } }
```

In that case, unquote returns an array of AST nodes. To integrate this into the
surrounding quote is not a problem. We just need to wrap the array in a `begin`
block:

```ruby
def wrap_statements(statements)
  ast = quote { begin; 1; end }
  mutate(ast, ast.statements: statements)
end
```

We can even simplify this to not use quote (since quote involves a bit of overhead):

```ruby
def gen_ast(str)
  Ruby::Prism.parse(str).value.statements.body[0]
end

def wrap_statements(statements)
  ast = gen_ast('begin; 1; end')
  mutate(ast, ast.statements: statements)
end
```

# 2026-11-11

## Improving sourcemaps when inlining synthetic ASTs

When we compose synthetic ASTs, we want to conserve the original location.
Example:

```ruby
def __.local_get(name)
  gen_ast('begin; v = 1; v; end').body[1].copy(name:)
end

# somewhere inside the bowels of *quote*:
mutate(ast) { |n|
  case n
  in __.match("local[]" => name) # pattern detection is a whole other subject
    next __.gen.local_get(name).copy(location: n.location)
  end
}
```

We can also make the synthetic node API take the form of e.g.:

```ruby
module Synthetizer
  module_function

  # The first param is always the original node, which permits us to copy the
  # original node's location
  def local_get(orig)
    replace(orig, gen_ast('begin; v = 1; v; end').body[1], name: n.name)
  end
end

# This allows us to do:
mutate(ast) { |n|
  case n
  in __.match("local[]" => name) # pattern detection is a whole other subject
    next Synthesizer.local_get(n, name)
  end
}
```

## Pattern matching nodes

We may want to have a shorthand for `Ruby::Prism`, and maybe also for common
node types:

```ruby
P = Ruby::Prism
CN = P::CallNode
AN = P::ArgumentsNode
```

We can then match like this:

```ruby
def match_local_get(n)
  n in CN(
    name: :[],
    arguments: AN(
      arguments: [v]
    ),
    receiver: CN(
      name: :local,
      receiver: CN(
        name: :__,
        receiver: nil
      )
    )
  )
end
```

We might imagine a shorter, more convenient way to do this with a DSL?

```ruby
# our pattern is something like:
__.local[xxx]

# So we maybe we can do:
n in Matcher.new.call(:__, ).call(:local).call(:[]).arguments(v)
```

The problem is that we need to match from the outside inwards, and the above
syntax matchees calls from the inside out (because in the AST the inside-most
call node is `__`).

A different way would be maybe:

```ruby
# Following the tree structure, but with shorter syntax
n in M.call(:[], arguments: [v], receiver: M.call(:local, receiver: M.call(:__, receiver: nil)))
```

Somewhat shorter, but still reads quite horribly. Going back to the inside-out
syntax from above:

```ruby
n in Matcher.new.call(:__, receiver: nil).call(:local).call(:[], arguments: v)
```

Better, but what about?

```ruby
Matcher.pattern { __.local[__?] }.match(ast)

# or
n in
```

A PoC implementation can be found in `test/match.rb`

# 2026-11-12

## Finding nodes

Another way we can dig and match against an AST is by providing a navigation
path. Think CSS selectors, but for AST:

```ruby
Steadfast.find(ast) { CallNode(name: :foo, receiver: nil) } #=> returns found node, or nil
Steadfast.find_all(ast) { SymbolNode }
```

So, this kind of DSL is somewhat similar to the Prism DSL for synthesizing, and the
pattern matching DSL, except that this uses `instance_eval { ... }`. So,
revisiting the pattern matching syntax:

```ruby
CN = Ruby::Prism::CallNode
AN = Ruby::Prism::ArgumentsNode

# matching __.local[__?]
n in CN(name: :[], arguments: AN(arguments: [v]), receiver: CN(name: :local, receiver: CN(name: :__, receiver: nil)))
```

## Conclusion

- For internal use, we might have to make do with pattern matching, because it
  lets us capture properties into variables that we can then use for processing.
- We can eventually implement `Steadfast.find` and `Steadfast.find_all`.
- We can provide a `Steadfast.walk` that, like `Steadfast.mutate` walks the tree.

- More generally, in terms of general API design, I like the idea of having a
  single entrypoint to the steadfast functionality in the form of a set of
  methods on the `Steadfast` module:

  ```ruby
  # already implemented
  Steadfast.ast(obj, **)
  Steadfast.source(obj, **)
  Steadfast.translate_backtrace(bt)

  #
  Steadfast.quote(*) { * }
  Steadfast.mutate(ast, *) { * }
  Steadfast.walk(ast) { * }
  Steadfast.find(ast) { * }
  Steadfast.find_all(ast) { * }

  ```

## More uses of eval in the wild

Those projects are vibe-coded, but still the idea in itself is interesting:

- https://github.com/julik/protostar - pure-Ruby protobufs compiler - takes a
  `.proto` spec file and compiles it into a decoder/encoder. Interestingly, the
  compiled code is not a low-level builder of classes and decoder/encoder, but
  instead emits a DSL, which raises the question, why?

- https://github.com/yosiat/panko_serializer - a pure-ruby JSON serializer -
  compiles serializers for fixed-shape objects, so it seems. This is also
  vibe-coded, so it seems,

# 2026-11-13

## Macros

Some possible uses:

- DSL
- Loop unrolling
- Method decoration

How would the API look?

```ruby
macro(:add_getter) { |k, v|
  __.def(unquote(k)) { unquote(v) }
}

add_getter(:foo, 42)
```

Another way to do this would be:

```ruby
def add_getter(k, v)
  ast = Steadfast.quote { __.def(unquote(k)) { unquote(v) } }
  Steadfast.eval_ast(ast, self)
end
```

# 2026-11-18

## Tool for determining if an AST is "static"

When compiling a template, Papercraft needs to know if an attribute, or an
"innerText" of a tag is static, meaning the value can be determined at compile
time. If yes, we can safely emit a string containing the escaped value, instead of emitting a call to `ERB.escape_html` with the dynamic value.

Hence, it would *behoove* us to have a utility for that:

```ruby
Steadfast.static?(ast)
```

We can check if an AST is totally static by checking for the absence of:

- method calls
- local var read / write
- instance var read / write
- class var read / write
- logic: if, case, while, rescue, etc.

```ruby
# @param ast [Prism::Node]
# @return [bool]
def static?(ast)
  !find(ast) do
    case it
    when P::CallNode, P::LocalVariableWriteNode, P::LocalVariableReadNode, ...
      true
    end
    false
  end
end
```

Easy!

## More on inlining

One major hurdle we might have with inlining is that we can't always inline
things. We can inline only values that are known at the moment of inlining. Take
the following exmaple:

```ruby
layout = ->(**, &) {
  html {
    body {
      render(**, &)
    }
  }
}

template = Papercraft.apply(layout, :foo) { |foo:, **| h1 foo }
Papercraft.html(template) #=> HTML
```

The call to `#apply` should already perform the inline! In this case, there's no
problem to do the inlining, since apply gets the inner template as a block and
can inline it. But let's look at a different case:

```ruby
layout = ->(**, &) {
  html {
    body {
      render &, **
    }
  }
}

# ad-hoc usage of the layout
Papercraft.html(layout) { h1 'foo' } #=> HTML

# if we want a reusable template, we'll do like the above, using apply:
template = Papercraft.apply(layout, :foo) { |foo:, **| h1 foo }
```

So, first of all there's the realisation that we need to do the inling when
doing the apply, otherwise there's no point, since it's a one-off thing.

We can also provide a template as a normal argument:

```ruby
layout = ->(header:, content:, **) {
  html {
    body {
      header { render header, ** }
      content { render content, ** }
    }
  }
}

template = Papercraft.apply(layout, header: ->(**) { h1 'Header' })

Papercraft.html(template, content: ->(**) { p 'Content' })
```

So, when we call `Papercraft.apply` we only know what `header` is, but `content`
is still not bound to a value that we know of. So, here's how this can be done:

```ruby
# we put aside for the moment the application of values other than sub-templates
def apply(template, **kwargs, &block)
  Steadfast.inline(template) { |n| # visited node
    # when we call inline, we need to provide a block that visits each node, and
    # if that node needs to be replaced with an inlined AST, it returns the AST
    # of the inlined node, so for example, we inline calls to `render` as
    # follows:
    case n
    when P::CallNode(receiver: nil, name: :render)
      arg0 = n.arguments.arguments[0]
      if arg0 in P::CallNode(receiver: nil)
        if (v = kwargs[arg0.name]) && v.is_a?(Proc)
          next Steadfast.to_ast(v) #=> we return the AST to be inlined
          end
      end
    end
    nil
  }
end
```

So basically, inline is an enhanced version of mutate that knows how to inline
ASTs into each other (more specifically, ASTs of Procs) and perform
argument/parameter substitution.

## Inlining things other than Procs

We can inline methods, but is there any meaning for inlining of other stuff?
Well, we can inline values as substitutions for local variables, but we can do
this with `mutate`, so no, `inline` is only for inlining procs or methods, so in
principle the block given to `inline` can return a proc or a method:

```ruby
def apply(template, **kwargs, &block)
  Steadfast.inline(template) { |n| # visited node
    case n
    when P::CallNode(receiver: nil, name: :render)
      arg0 = n.arguments.arguments[0]
      if arg0 in P::CallNode(receiver: nil)
        v = kwargs[arg0.name]
        next v if v.is_a?(Proc)
      end
    end
    nil
  }
end
```

## Alternative syntax to `render` for rendering sub-templates

I don't like the current `render_children` syntax. Some alternatives:

```ruby
# using yield for rendering the given block
layout = ->(**) {
  html {
    body {
      yield **
    }
  }
}

# using render
layout = ->(foo:, bar:, **) {
  html {
    body {
      render(foo, **)
      render(bar, **)
    }
  }
}
```

## More inlining

So, we established that with Papercraft, we inline at the moment of apply. But
there are also other things that we can inline, if they are available in the
binding, or if they are defined as extensions, that we can inline when compiling
the template:

```ruby
header ->(title) {
  h2(title)
}

card = ->(title:, text:) {
  tag.card {
    render header, title
    p(text)
  }
}

template = ->() {
  div {
    render card, title: 'Foo', text: 'foofoo'
    render card, title: 'Bar', text: 'barbar'
  }
}

# inlined it will be:
->() {
  div {
    tag.card {
      h2('Foo')
      p('foofoo')
    }
    tag.card {
      h2('Bar')
      p('barbar')
    }
  }
}
```

So inlining needs to be recursive:

```ruby
def inline_template(template, **kwargs)
  ast = Steadfast.to_ast(template)
  ast2 = Steadfast.inline(ast) do |n|
    if n in P::CallNode(receiver: nil, name: :render)
      v = inline_render_call(n, kwargs, template.binding)
      next v if v
    end
    nil
  end
  Steadfast.eval_ast(ast2, template.binding)
end

# @param node [Prism::Node]
# @param kwargs [Hash] template kwargs
# @param binding [Binding] template binding
# @return [Proc, nil]
def inline_render_call(node, kwargs, binding)
  arg0 = node.arguments.arguments[0]
  if arg0 in P::CallNode(receiver: nil)
    v = find_inlined_value(arg[0].name, kwargs, binding)
    return inline_template(v) if v.is_a?(Proc)
  end
  nil
end

# Finds a inline value in the given kwargs or binding
#
# @param name [Symbol] call name
# @param kwargs [Hash] template kwargs
# @param binding []
def find_inline_value(name, kwargs, binding)
  v = kwargs[name]
  return v if v

  if binding.local_variable_defined?(name)
    return binding.local_variable_get(name)
  end

  nil
end
```

## Derivative ASTs and source maps

When doing an `eval_ast` or converting synthesized / modified ASTs to code and
then to actual proc or method, we keep a source map, which we can then use to
translate error backtrace entries to the original source locations.

But what happens when we create a 2nd-order derivation? If we further derive an
AST from the derived proc/method, we'll get (with the current
`translate_backtrace` implementation) incorrect source locations. Keeping track
of the original locations will be impossible, because any part of the derived
proc's code might come from any arbitrary location.

So what we need to do is:

A. Make the backtrace translation recursive, so if a backtrace entry translates
to a synthetic source location, we need to further search for it. This should be
quite simple.

B. Automatically give each piece of synthesized code a unique fake source
filename, so it can be used for referencing source locations. Right now, this is
done by calling `to_source` with the `source_location:` option, but should be
done automatically.

## Interesting article: The Magic of Partial Evaluation

Touches on some of the things I'm doing:

https://jimmyhmiller.com/magic-of-partial-evaluation

# 2026-11-20

## Pipelines

Can we do pipelines with AST transformation?

```ruby
'zip, br,zstd'.pipe {
  _.split(',').map(&:strip) >>
  select_compression(prefer: 'br') >>
  setup_compression()
}

# which might be expanded into:
_ = `zip, br,zstd`
_ = _.split(',').map(&:strip)
_ = select_compression(_, prefer: 'br')
setup_compression(_)

# Or, if we want to convert to a single expression without local variable
# assignment:
setup_compression(select_compression(`zip, br,zstd`.split(',').map(&:strip), prefer: 'br'))
```

This is where we can use a macro:

```ruby
module Pipeline
  include Steadfast::Macro

  macro def pipe(ast)
    mutate(ast) do |n, &|
      next nil if !(n in P::CallNode(name: :>>, receiver: P::CallNode))

      call_node = n.arguments.arguments[0]
      arguments = Steadfast::Compose.arguments(mutate(n.receiver, &), call_node.arguments)
      call_node.copy(arguments:)
    }
  end
end

class ServerConnection
  include Pipeline

  def auto_compress!(accept_encoding, preferred)
    pipe {
      accept_encoding.split(',').strip(&:) >>
      select_compression_algorithm(preferred:) >>
      setup_compression()
    }
  end

  # This is automatically "expanded" to:
  def auto_compress!(accept_encoding, preferred)
    setup_compression(
      select_compression_algorithm(
        accept_encoding.split(',').strip(&:),
        preferred:
      )
    )
  end
end
```

## An assert macro

```ruby
module Testing
  include Steadfast::Macro

  macro def assert(ast)
    quote {
      if Testing.test_mode?
        raise "Assertion failed" if !(unquote(ast))
      end
    }
  end
end

class MyTest
  include Testing

  def test_this
    assert 1 == 1 #=> nil
    assert 1 == 2 #=> BOOM!
  end
end
```

# 2026-11-23

## Partial evaluation and specialization

https://phoenix.labri.fr/software/tempo/
https://jimmyhmiller.com/magic-of-partial-evaluation

For example, when doing `Papercraft.apply`, we can "specialize" the template by
analyzing and identifying all parts of it that are static (e.g. value is known
at compile time). Those parts can be computed at runtime, and replaced by the
computation result.

So, maybe we can have a `Steadfast.specialize` method, such that:

```ruby
template = ->(foo) {
  if foo
    div foo
  else
    div "bar"
  end
}
```

So, if we had a `Steadfast.specialize` tool, we could do:

```ruby
specialized_template = Steadfast.specialize(template, foo: true)

# Which would give us
specialized_template = ->() {
  div "foo"
}
```

This means we need to somehow be able to tell if a statement is all static
(given the specialization parameters, in this case the value of `foo`), or are
there any method calls (apart from HTML tag method calls). So we might be able
to do this with a `walk` tool:

```ruby
# @param l [Proc]
# @param values [Hash]
# @block [Proc, nil]
# @return [P::Node]
def Steadfast.specialize(l, values, &block)
  Steadfast.rewrite(ast) { |n, &b|
    # we return n (no rewrite) if dynamic
    case n
    in  P::CallNode
      next n if !block || !block.(n)

    in  P::LocalVariableWriteNode,
        P::InstanceVariableReadNode, P::InstanceVariableWriteNode

    in P::LocalVariableReadNode
      next n if !(l.binding.local_variable_defined?(n.name) || values.key?(n.name))

      # rewrite with actual value
      Steadfast.unquote(
        values.key?(n.name) ? values[n.name] : l.binding.local_variable_get(n.name)
      )
    in P::StatementsNode
      n2 = Steadfast.rewrite(ast, &b)
      next n if n2 == n

      # compile time evaluation
      value = eval(Steadfast.to_source(n2), l.binding)
      Steadfast.unquote(value)
    else
      n
    end
  }
end
```

# 2026-11-24

## Synthesizing AST Nodes

Writing the rewrite tests has been a learning experience. Especially evolving
from using `eval` to invoking `Prism.parse`:

```ruby
def make_loop(body_node, statements)
  loc = source_location(body_node)
  loop_node = Ruby::Prism.parse(
    'loop do; 1; end', filepath: loc[0], line: loc[1]
  ).value.statements.body[0]
  loop_node.send(:source).__filename__ = loc[0]

  loop_block_body = loop_node.block.body
  Steadfast.rewrite(loop_node, loop_block_body => { body: statements })
end
```

What we can extract from here is that when synthesizing a node, we can take an
original node which provides the source location, and feed that into the call to
`Prism.parse`. We can also provide additional options to improve parsing, e.g.
frozen_string_literal:

https://docs.ruby-lang.org/en/master/Ruby/Prism.html#method-c-parse

```ruby
# @param obj [P::Node, P::Location]
# @return [Array] [filename, lineno]
def get_source_location(obj)
  filename = obj.send(:source).__filename__ || raise('No filename set')
  lineno = obj.start_line
  [filename, lineno]
end

# @param src [String]
# @param loc [P::Node, P::Location]
# @param lvars [Array<Symbol>] optional local var list
# @param binding [Binding] optional binding
# @return [P::Node]
def make_node(src, loc: nil, lvars: nil, binding: nil)
  loc = orig_node && get_source_location(orig_node)
  scopes = [(binding&.local_variables || []), lvars].compact
  opts = {
    raise_error:            true,
    freeze:                 true,
    frozen_string_literal:  true,
    filepath:               loc && loc[0],
    line:                   loc && loc[1],
    scopes:                 scopes
  }
  Prism.parse(src, **opts).value.statements.body[0]
end
```

## Testing make_node

1. 100% synthetic AST, building the following:

  ```ruby
  ->(x) {
    loop {
      if x
        break 42
      else
        raise 'foo'
      end
    }
  }
  ```

2. Test lvars, binding

3. Test source location - in conjunction with Steadfast.rewrite

  ```ruby
  # take this
  ->(x) {
    case x
    when 1
      foo
    when 2
      bar
    end
  }
  ```

  - Replace foo with synthetic `rescue 'foo'`, bar with `rescue 'bar'`
  - Use `eval_ast` to do source mapping
  - Check backtrace translation

## The node making API

Some possibilities:

```ruby
# a make class
Steadfast::Make.lvar_read(:foo)
Steadfast::Make.loop(statements)
Steadfast::Make.raise(FooError, 'foo')

# a make module
include Steadfast::Nodes
make_lvar_read(:foo)
make_loop(statements)
make_raise(FooError, 'foo')

# a __ accessor
Steadfast.__.lvar_read(:foo)
Steadfast.__.loop(statements)
Steadfast.__.raise(FooError, 'foo')

# a maker accessor
Steadfast.maker.lvar_read(:foo)
Steadfast.maker.loop(statements)
Steadfast.maker.raise(FooError, 'foo')

# Direct singleton methods on Steadfast
Steadfast.make_lvar_read(:foo)
Steadfast.make_loop(statements)
Steadfast.make_raise(FooError, 'foo')
```

We also need to take into account the fact that we also need to provide a
similar API for generating nodes inside `quote`:

```ruby
Steadfast.quote {
  __.lvar_read(unquote(:foo))
  __.call(unquote(:loop), &unquote(statements)) # which we may also express as:
  __.loop(&unquote(statements))
  __.raise(FooError, unquote(msg)) # this is also a helper function actually
}
```

Those synthetic nodes inside a quote block carry their own location, which we
can pass to the normal node making API, as follows:

```ruby
Steadfast.make_lvar_read(name, location: node)
```

So, all node making methods take an optional `location:` kwarg.

For the time being, we'll implement the node making API on a `Make` module (can
be included anywhere), *and* included in the `Steadfast` singleton class.

## Query Selector Syntax for Finding a Node in an AST

```ruby
Steadfast.query(ast) { call(name: :loop) }
```

## unquote with non-literal values

How do we treat stuff like `unquote(Time.now)`? Big question...

# 2026-11-25

## More on partial evaluation and specialization

We can think of code templates, that we can then specialize. Take the first case
from the "in-the-wild" doc. Original code:

```ruby
def infect_an_assertion meth, new_name, dont_flip = false # :nodoc:
  block = dont_flip == :block
  dont_flip = false if block

  self.class_eval <<-EOM, __FILE__, __LINE__ + 1
    def #{new_name}(*args, **kws)
      raise "Calling ##{new_name} outside of test." unless ctx
      case
      when #{!!dont_flip} then
        ctx.#{meth}(target, *args, **kws)
      when #{block} && Proc === target then
        ctx.#{meth}(*args, **kws, &target)
      else
        ctx.#{meth}(args.first, target, *args[1..-1], **kws)
      end
    end
  EOM
end

# usage:
infect_an_assertion :assert_empty, :must_be_empty, :unary
```

So this works is that we're calling `infect_an_assertion` in order to generate a
method definition, according to the given arguments. We can think more in terms
of a template, that can be specialized by applying arguments:

```ruby
def infect_an_assertion(meth, new_name, dont_flip = false)
  block = dont_flip == :block
  dont_flip = false if block

  ast = Steadfast.quote(binding) {
    __.def(unquote(new_name), *args, **kws) do
      raise unquote("Calling #{unquote(new_name)} outside of test.") unless ctx
      case
      when unquote(!!dont_flip) then
        __.call(ctx, unquote(meth), target, *args, **kws)
      when unquote(block) && Proc === target then
        __.call(ctx, unquote(meth), *args, **kws, &target)
      else
        __.call(ctx, unquote(meth), args.first, target, *args[1..-1], **kws)
      end
    end
  }
  Steadfast.eval_ast(ast, self.class, specialize: true)
end
```

When applied with a call to:

```ruby
infect_an_assertion :assert_empty, :must_be_empty, :unary
```

We get:

```ruby
meth = :assert_empty
new_name = :must_be_empty
dont_flip = :unary
block = false

def must_be_empty(*args, **kws)
  raise unquote("Calling #{'must_be_empty'} outside of test.") unless ctx

  case
  when true then
    ctx.assert_empty(target, *args, **kws)
  when false && Proc === target then
    ctx.assert_empty(*args, **kws, &target)
  else
    ctx.assert_empty(args.first, target, *args[1..-1], **kws)
  end
end
```

We can further specialize this by doing partial evaluation and pre computing
everything that is static (doesn't include a method call, or instance var, or
Constant lookup):

```ruby
def must_be_empty(*args, **kws)
  # The interpolated string can be specialized
  raise "Calling must_be_empty outside of test." unless ctx

  # The case statement can also be specialized: if we can find a when condition
  # that is static and *truthy*, we can remove all other when clauses and the
  # else as well.
  #
  # Conversly, if all when conditions are static and *not truthy*, we either
  # remove all but the else clause, and if not else clause is present, just
  # remove the entire case statement.
  ctx.assert_empty(target, *args, **kws)
end
```

Another invocation:

```ruby
infect_an_assertion :assert_kind_of, :must_be_kind_of

#=>

meth = :assert_kind_of
new_name = :must_be_kind_of
dont_flip = false
block = false

def must_be_empty(*args, **kws)
  raise "Calling #{'must_be_kind_of'} outside of test." unless ctx

  case
    # dont_flip = false
  when false then
    ctx.assert_empty(target, *args, **kws)
    # a call to && can be specialized if left and/or right side is static and not truthy
  when false && Proc === target then
    ctx.assert_empty(*args, **kws, &target)
  else
    ctx.assert_empty(args.first, target, *args[1..-1], **kws)
  end
end

# specialized version:
def must_be_kind_of(*args, **kws)
  raise "Calling must_be_kind_of outside of test." unless ctx

  ctx.assert_kind_of(args.first, target, *args[1..-1], **kws)
end
```

So, there are actually different kinds of specializations:

- static expressions (static subtrees)
- if/unless statements
- case statements
- logic operator: ! (not), && (and), ||(or), ^ (xor)

Partial evaluation: evaluating static expressions (continuing work from above):

```ruby
# @param ast [P::Node]
# @return [P::Node]
def specialize(ast)
  Steadfast.rewrite(ast) { |n, &b|
    case
    when is_static_node?(n)
      # look for any non static node in the subtree
      next n in Steadfast.find(n) { !is_static_node?(it) }

      # still here, so everything is static, we can evaluate
      value = Steadfast.eval_ast(n)
      next Steadfast.unquote(value)
    when n in P::CallNode(name: :&&)
      next specialize_and(n)
    when n in P::CallNode(name: :||)
      next specialize_or(n)
    when n in P::IfNode
      next specialize_if(n)
    # etc...
    else
      n
    end
  }
end

def specialize_and(n)
  left = n.receiver
  right = n.arguments.arguments[0]
  if (is_static_node?(left) && !is_truthy_value?(left)) ||
      (is_static_node?(right) && !is_truthy_value?(right))
    return Steadfast.unquote(false)
  elsif (is_static_node?(left) && is_truthy_value?(left)) &&
      (is_static_node?(right) && is_truthy_value?(right))
    return Steadfast.unquote(true)
  else
    n
  end
end

def specialize_if(n)
  predicate = n.predicate
  return n if !is_static_node?(predicate)

  if is_truthy_value?(predicate)
    return n.statements
  elsif !is_truthy_value?(predicate)
    subsequent = n.subsequent
    case subsequent
    when nil
      return nil
    when P::ElseNode
      return subsequent.statements
    when P::IfNode
      return specialize_if(n)
    else
      n
    end
  end
end
```

## Specialization - Determining which nodes are static

Some performance considerations. We want to be able to

```ruby
def specialize(ast)
  Steadfast.rewrite(ast) { |n, &b|
    next if !is_static_node?(n)
    ...
  }
end
```

To determine if the node is static, we must look at all its subnodes. If any
subnode is not static, the root node (the node being checked) cannot be static.
Since when visiting the tree we start at the top, and then go into the branches,
we risk recomputing whether a subnode that was already visited is static or not.
We can use a cache for that.

```ruby
def specialize(ast)
  ast = __specialize_eval_static_nodes__(ast)
  __specialize_branches__(ast)
end

def __specialize_eval_static_nodes__(ast)
  static_cache = {}
  Steadfast.rewrite(ast) { |n, &b|
    next if !__specialize_is_static_node__?(n, static_cache)

    __specialize_evaluate__(n)
  }
end

OP_REGEXP = /^={2,3}|\|{1,2}|\&{1,2}|\+|\-|\*{1,2}|\/|\^|\>|\<|\>/

def __specialize_is_static_node__?(node, cache)
  return cache[node] if cache.key?(node)

  dynamic = Steadfast.find { |n, &b|
    case n
    in P::Callnode(name: OP_REGEXP)
      false
    in P::CallNode,
       P::LocalVariableReadNode, P::LocalVariableWriteNode,
       P::InstanceVariableReadNode, P::InstanceVariableWriteNode,
       *more_like_that
      true
    end
    else
      next (cache[n] = false)
    end
  }
  cache[node] = !dynamic
end

def __specialize_evaluate__(node)
  value = Steadfast.eval_ast(node)
  Steadfast.make_literal(value)
end

def __specialize_branches__(ast)
  Steadfast.rewrite(ast) do |n, &b|
    case n
    in P::IfNode
      __specialize_if__(n, &b)
    in P::CaseNode
      __specialize_case__(n, &b)
    else
      n
    end
  end
end
```

# 2026-11-26

Interesting RubyKaigi talk:

https://www.youtube.com/watch?v=zqA0vfKXYsk

Rewrite example 1:

```ruby
# from this:
errors[:base] = "author not present"

# to:
errors.add(:base, "author not present")
```

Rewrite example 2:

```ruby
class Post < ActiveRecord::Base
end

# into:
class Post < ApplicationRecord
end
```

Example 3:

```ruby
open('https://blah.com')

# into:
URI.open('https://blah.com')
```

Example 4:

```ruby
def setup
  do_something
end

def setup
  super
  do_something
end
```

Example 5:

```ruby
FactoryBot.create[:user]

# into:
create[:user]
```

Example 6µ:

```ruby
after_commit :add_to_index_later, on: :create

# into:
after_create_commit :add_to_index_later

Steadfast.rewrite(ast) { |n|
  next n if !(n in Ruby::Prism::CallNode(receiver: nil, name: :after_commit))

  kwargs = Steadfast.find(n) { it in Ruby::Prism::KeywordHashNode }
  next n if !kwargs

  on = Steadfast.find(kwargs) { it in AssocNode(key: SymbolNode(unescaped: 'on')) }
  next n if !on

  name = :"after_#{on.value.unescaped}_commit"

  quote {
    __.call(name: unquote(name), arguments: unquote(n.arguments.arguments[0]))
  }
}
```

What we can see is that in fact with the quote API it's easy to create nodes.
The harder part is *finding nodes*. How can we make this better. Taking the last example, how can we find the different parts easily?

Is there a DSL hiding in there?

```ruby
Steadfast.select(ast) {
  call(name: :after_commit, receiver: nil, kwargs: :on)
} #=> Returns some Steadfast::SelectionResult object
.map { |node|
  args = node.arguments
  kwarg = Steadfast.select(node) { kwargs(key: :on) }.first
  quote { ... }
}
```

# 2026-11-26

So one possibility is with a DSL in a block. Another possibility is with some
kind of chained method API:

```ruby
# Steadfast.elect wraps the AST with a selector object/
selector = Steadfast.select(ast)

# The selector can reference more than one node:
selector.selection #=> [ast]

# dig into subnodes, filter
selector.find(Ruby::Prism::CallNode).filter(receiver: nil, kwargs: :on)

selector.map { |s| # yields a selector for each node
  s_args = s.call_arguments
  on_kwarg = s.kwarg(:on)
  s.call_kwargs
  name = :"after_#{on.value.unescaped}_commit"

  quote {
    __.call(name: unquote(name), arguments: unquote(n.arguments.arguments[0]))
  }
}
```

No, doesn't feel right. In this case we want to be able to destructure a
CallNode. Maybe we should concentrate on that:

```ruby
# suppose we have a node that represents a call node, and we have some kind of
# query interface that can tell us things about this node and its entire
# subtree:

q = Steadfast.query(node)
q.receiver #=> nil
q.arguments #=> [ positional: [value_node...], keyword: { on: value_node }]
q.name #=> method name
q.args #=> [value_node...]
q.kwargs #=> { on: value_node }
```

So we'll have something like:

```ruby
Steadfast.rewrite(ast) { |n|
  next n if !(n in Ruby::Prism::CallNode(receiver: nil, name: :after_commit))

  q = Steadfast.query(n)
  pargs = q.arguments[:pargs]
  kwargs = q.arguments[:kwargs]
  next n if !kwargs[:on]

  quote {
    __.call(name: :"after_#{kwargs[:on]}_commit", arguments: unquote(pargs))
  }
}
```

This is much better, and we can create multiple kinds of query objects
specialized in specific node types. Let's take another example:

```ruby
def convert_tail_call(tail, params)

  lvars = [*params.requireds.map(&:name), *params.optionals.map(&:name)]
  values = tail.arguments.arguments

  l = eval("-> { #{lvars.join(', ')} = [nil] }")
  multi_write_node = Steadfast.to_ast(l).body.body[0]
  Steadfast.rewrite(multi_write_node, multi_write_node.value => { elements: values })
end

def rewrite_with_tail_call(meth)
  ast = Steadfast.to_ast(meth)
  params = ast.parameters
  *stmts, tail = ast.body.body

  raise "Not a tail call method!" if !(tail.is_a?(Ruby::Prism::CallNode) && tail.name == meth.name)

  body2 = Steadfast.make_loop(*stmts, convert_tail_call(tail, params))
  ast2 = Steadfast.rewrite(ast, ast.body => { body: [body2] })
  eval(Steadfast.to_source(ast2))
end
```

On second thought, maybe we implement this as extensions to the different Prism
node classes. The problem with that is how to name the methods.

Another possibility is to have some something like `Steadfast.info(node)`, which
provides information, or maybe a dedicated method like
`Steadfast.call_info(node)`:

```ruby
Steadfast.rewrite(ast) { |n|
  next n if !(n in Ruby::Prism::CallNode(receiver: nil, name: :after_commit))

  info = Steadfast.call_info(n)
  pargs = info.positional_arguments
  kwargs = info.keyword_arguments
  next n if !kwargs[:on]

  quote {
    __.call(name: :"after_#{kwargs[:on]}_commit", arguments: unquote(pargs))
  }
}
```

This is pretty good. We make everything explicit, we can verify that the given
node is a CallNode. We can also namespace the methods like we did for `quote`
and `make`. So maybe something like `Steadfast.info(node)`, and then
`Steadfast.call_info(node)` for specialized method.

# 2026-11-27

## Automatic backtrace translation

The API for this is through `eval_ast`. Setting the option `translate_backtrace:
true` will cause the returned eval_ast to contain a `begin... rescue...` block
that calls `Steadfast::SourceMapping.translate_backtrace` for any exception that
escapes from the code:

- For each `DefNode`, wrap its body
- For each lambda outside of a method definition, wrap its body
- If a StatementsNode is returned, wrap it

Some examples:

```ruby
# multiple statements
ast = Steadfast.quote { foo; bar }

# wrapped:
begin
  foo
  bar
rescue Exception => e
  e.set_backtrace(Steadfast::SourceMapping.translate_backtrace(e.backtrace))
  raise e
end

# lambda definition
ast = Steadfast.quote { ->() { foo; bar } }

# wrapped:
->() {
  begin
    foo
    bar
  rescue Exception => e
    e.set_backtrace(Steadfast::SourceMapping.translate_backtrace(e.backtrace))
    raise e
  end
}

# method definition
ast = Steadfast.quote { def foo; ->() { 42 }; end }

# wrapped:
def foo
  ->() { 42 }
rescue Exception => e
  e.set_backtrace(Steadfast::SourceMapping.translate_backtrace(e.backtrace))
  raise e
end
```

# 2026-11-29

A general-purpose inline tool:

```ruby
# high-level
Steadfast.inline(ast, { foo: foo_ast, bar: bar_ast, ** })

# low-level
inline_call_node(node, inlined_body, **opts)

def inline_call_node(node, target, lvar_prefix:)
  args_map = inline_args_map(node, target, lvar_prefix)
  Steadfast.quote {
    (
      unquote(inline_args_setup_code(args_map))
      unquote(inline_rewrite_target(target, args_map, lvar_prefix))
    )
  }
end

def inline_args_map(call_node, target, lvar_prefix)
  # pull parameters from call node:
  # - requireds([RequiredParameterNode]) name(Symbol)
  # - optionals([OptionalParameterNode]) name(Symbol), value(Node)
  # - rest(restParameterNode) name
  # - posts([RequiredParameterNode]) name
  # - keywords([RequiredKeywordParameterNode, OptionalKeywordParameterNode]) name, value(Node) (for OptionalKeywordParameterNode)
  # - keyword_rest(KeywordRestParameterNode) name
  # - block(BlockParameterNode)

  map = { pargs: {}, kwargs: {} }
  params = case target
  when Ruby::Prism::DefNode
    target.parameters
  when Ruby::Prism::LambdaNode
    target.parameters&.parameters
  else
    raise Steadfast::Error, "Invalid inline target"
  end
  return map if !params

  add_arg = ->(submap, node) {
    name = node.name
    submap[name] = {
      inlined_name: :"__#{lvar_prefix}_#{name}__"
      node:,
      value: node.respond_to?(:value) ? node.value : nil
    }
  }

  args = call_node.arguments.arguments.dup

  params.requireds.each { |a|

  }

  params.requireds.each { add_arg.(map[:pargs], it) }
  params.optionals.each { add_arg.(map[:pargs], it) }
  params.rest && add_arg.(map[:pargs], params.rest)
  params.posts.each { add_arg.(map[:pargs], it) }
  params.keywords.each { add_arg.(map[:kwargs], it) }
  params.keyword_rest && add_arg.(map[:kwargs], params.keyword_rest)
  map
end
```

Rewriting params with arg values:

- Separate pargs, kwargs
- For pargs
  - optionally (strict mode):
    - count minimum number of expected pargs: requireds + oposts
    - raise if number of pargs less than that
  - do a multi lvar assignment: `__a, __b, *__c, __d = [...]`, where the left
    side is composed of the positional parameters, the right side scomposed of
    the given positional args.
- for kwargs
  - optionally (strict mode):
    - check required kwargs
    - raise if missing kwargs
  - do a pattern match: `{...} in { x: __x, y: __y }`, where the left side is
    composed of the given kwargs, the right side of the keyword parameters.

So, first of all we need to be able to separate positional and keyword
args/params:

```ruby
# parameters
params = {
  positional: [*params.requireds, *params.optionals, params.rest, *params.posts].compact,
  keyword:    [*params.keywords, params.keyword_rest].compact
}

# args
args = arguments.arguments.each_with_object({ positional: [], keyword: []}) do |a, h|
  case a
  when Ruby::Prism::KeywordHashNode
    a.elements.each { |e| h[:keyword] << e }
  else
    h[:positional] << a
  end
end
```

# 2026-12-01

## Function call inlining API

Low-level API: quote a method/proc body inline, replacing a call node:

```ruby
node2 = Steadfast.inline_call_node(node, target_ast, lvar_prefix:)
```

And a high-level API: replace call nodes in a given AST, with hash mapping
method names to method/proc bodies, or a block:

```ruby
# with a hash
ast2 = Steadfast.inline(ast, foo: lambda_foo_ast, bar: lambda_bar_ast)

# with a block
ast2 = Steadfast.inline(ast) { lambda_foo_ast }
```

The high-level API is based on the low-level API:

```ruby
def inline(ast, ctx = nil, **replacements, &block)
  ctx ||= { inline_idx: 0 }
  Steadfast.rewrite(ast) do |n|
    next n if !(n in Ruby::Prism::CallNode)

    # simplified argument checking
    target = replacements[n.name] || block.(n, ctx)
    next n if !target || target == n

    Steadfast.inline_call_node(n, target, lvar_prefix: "__#{ctx[:inline_idx] += 1}_")
  end
end
```

## Inlining - Options and features

Some of the features we want:

- Automatic rewriting of local variable names
- Support for rescue, ensure etc blocks (BeginNode)
- Support for passing a block (?)
- Optional arity check

# 2026-12-04

## Automatic rewriting and caching of blocks

We can imagine passing a block to some method that needs to rewrite the given
block. Since each time the actual given block will be a different Proc instance,
we can cache according to `block.source_range` (available in Ruby >= 4.1). We'll
need to extract the source range info from it - path, start line/col, end
line/col in order to have a unique cache key.

We can provide some general caching API, where the given key is a Proc/Method,
from which we extract the source range, and from which we build a key:

```ruby
sr = proc.source_range
key = [sr.absolute_path, sr.start_line, sr.start_column]
```

The API:

```ruby
def Steadfast.cache_by_location(obj, cache_map)
  raise if !block_given?

  cache_map[cache_key_from_obj(obj)] ||= yield
end

def cache_key_from_obj(obj)
  case obj
  when Proc, Method
    sr = obj.source_range
    "#{sr.absolute_path}:#{sr.start_line}:#{sr.start_column}"
  else
    obj
  end
end
```

Usage example:

```ruby
OPTIMIZE_CACHE = {}

def optimize(&block)
  Steadfast.cache_by_location(block, OPTIMIZE_CACHE) { optimize_proc(block) }
end

def optimize_proc(proc)
  ast = Steadfast.to_ast(proc)
  ast2 = Steadfast.rewrite(ast) { |n| optimize_it(n) }
  Steadfast.eval_ast(ast2)
end
```

# 2026-12-05

## Node Selector

A DSL on top of `Steadfast.find`:

```ruby
Steadfast.select(ast) { call(receiver: nil) >> :block >> [] >> statements }
```

`call(receiver: nil)` - select a call node with receiver set to null
`:block` - select its `block` attribute
`[]` - traverse any number of nodes, any depth
`statements` - select a statements node

The block code has the following AST shape:

```
>>(
  >>(
    >>(
      call(receiver: nil),
      :block
    ),
    []
  ),
  statements
)
```

# 2026-12-06

Interesting video on Clojure macros:

https://www.youtube.com/watch?v=HXfDK1OYpco

`defmacro` - defines a macro
`macroexpand` - returns the expanded AST

Example usage (after the video):

```ruby
# the macro defines a method
defmacro(:only_ints?) { |*args| args.all? { it.is_a?(Integer) } }
only_ints?(1, 2, 3, 4) #=> true

defmacro(:my_when) { |test, __block_node__:|
  if unquote(test)
    unquote(__block_node__.body)
  end
  nil
}

my_when(true) { 42 }

macroextend(:my_when) do
```

# 2026-12-07

## Syntropy router

```ruby
def make_routing_level_select_expr(segment_index, entry)
  if entry[:handler] && !entry[:children]
    if entry[:wildcard]
      Steadfast.quote(binding) {
        rest = segments.size > unquote(segment_index + 1) ?
          segments[unquote(segment_index)..-1].join('/') : nil
        params[:__rel_path__] = rest
        @dynamic_map[unquote(entry[:url])]
      }
    else
      Steadfast.quote(binding) {
        segments.size > unquote(segment_index + 1) ?
          nil : @dynamic_map[unquote(entry[:url])]
      }
    end
  elsif entry[:children]
    Steadfast.quote {
      __.case((s = segments[unquote(segment_index)])) {
        unquote entry[:children].map { |e|
          __.when(unquote(e[:name])) {
            unquote {
              if e[:handler]
                quote { @dynamic_map[unquote[e[:url]]] }
              else
                make_routing_level_select_expr(segment_index + 1, e)
              end
            }
          }
          __.else { nil }
        }
      }
    }
  else
    Steadfast.quote { nil }
  end
end
```

## Papercraft Template compiler

We need to only treat the children of a StatementsNode

```ruby
def rewrite_template_ast(ast)
  html_buffer = +''
  Steadfast.rewrite(ast) do |n, &b|
    if n in Ruby::Prism::StatementsNode
      rewrite_template_statements(html_buffer, n, flush_at_end: n == ast.body)
    else
      n
    end
  end
end

def rewrite_template_statements(html_buffer, node, flush_at_end:)
  statements = []
  node.body.each { |n|
    if n in Ruby::Prism::CallNode(receiver: nil)
      html_buffer << "<#{n.name}>"
      if n.block
        statements << rewrite_template_statements(html_buffer, n)
      elsif n.arguments && n.arguments.arguments.size == 1
        arg = n.arguments.arguments[0]
        if is_literal_value?(arg)
          html_buffer << ERB::Escape.html_escape(Steadfast.eval_ast(arg))
        else
          flush_html_buffer(statements, html_buffer)
          statements << Steadfast.quote(binding) { __buffer__ << ERB::Escape.html_escape(unquote(arg)) }
        end
      end
      html_buffer << "</#{n.name}>"
    else
      flush_html_buffer(statements, html_buffer)
      statements << n
    end
  }
  flush_html_buffer(statements, html_buffer) if flush_at_end

  Steadfast.make_statements(statements)
end

def flush_html_buffer(statements, html_buffer)
  return if html_buffer.empty?

  statements << Steadfast.quote { __buffer__ << unquote(html_buffer) }
  html_buffer.clear
end
```

# 2026-12-08

## A tool for replacing local variables with values

```ruby
ast = Steadfast.to_ast(->(x) { x + 3 })
ast2 = Steadfast.rewrite_local_vars(ast, x: 4)
Steadfast.eval_ast(ast2) #=> 7
```

## What about partial evaluation?

Two tools:

- `Steadfast::Evaluate.static_node?(node)`
- `Steadfast::Evaluate.partial_eval(node)`

```ruby
def static_node?(node)
  case node
  when P::IntegerNode, P::FloatNode, P::StringNode, P::SymbolNode
    true
  when P::ArrayNode
    node.elements.all? { static_node?(it) }
  when P::HashNode
    node.elements.all? {
      it.is_a?(P::AssocNode) && static_node?(it.key) && static_node?(it.value)
    }
  else
    false
  end
end
```

```ruby
def partial_eval(ast)
  Steadfast.rewrite(ast) do |n, &b|
    case node
    when P::CallNode
      return node if !static_call_node?(node)

      value = Steadfast.eval_ast(node)
      Steadfast.make_literal(value)
    when P::IfNode
      return node if !(static_node?(node.predicate))

      value = Steadfast.eval_ast(node.predicate)
      if !!value
        Steadfast.rewrite(node.statements, &b)
      elsif node.subsequent.is_a?(P::ElseNode)
        Steadfast.rewrite(node.subsequent.statements, &b)
      elsif node.subsequent.is_a?(P::IfNode)
        subsequent2 = Steadfast.rewrite(node.subsequent, &b)
        if subsequent2.is_a?(P::IfNode)
          # change elsif to if
          if_node = Steadfast.make_node("if 1\na\nelse\nend", location: node.subsequent)
          if_node.copy(
            predicate: subsequent2.predicate,
            statements: subsequent2.statements,
            subsequent: subsequent2.subsequent
          )
        else
          subsequent2
        end
      end
    end
  end
end

def static_call_node?(node)
  return false if !static_node?(node.receiver)
  return false if node.arguments&.arguments.any? { !static_node?(it) }
  true
end
```

## Revisiting the M*initest eval example

Minitest has this bit of code:

```ruby


def infect_an_assertion meth, new_name, dont_flip = false # :nodoc:
  block = dont_flip == :block
  dont_flip = false if block

  self.class_eval <<-EOM, __FILE__, __LINE__ + 1
    def #{new_name}(*args, **kws)
      raise "Calling ##{new_name} outside of test." unless ctx
      case
      when #{!!dont_flip} then
        ctx.#{meth}(target, *args, **kws)
      when #{block} && Proc === target then
        ctx.#{meth}(*args, **kws, &target)
      else
        ctx.#{meth}(args.first, target, *args[1..-1], **kws)
      end
    end
  EOM
end
```

The whole logic could be expressed using nested quote/unquote:

```ruby
def infect_an_assertion meth, new_name, dont_flip = false # :nodoc:
  block = dont_flip == :block
  dont_flip = false if block

  ast = Steadfast.quote {
    __.def(unquote(new_name)) { |*args, **kws|
      raise unquote("Calling ##{new_name} outside of test.") unless ctx

      unquote {
        case
        when !!dont_flip then
          Steadfast.quote { ctx.__.call(unquote(meth), target, *args, **kws) }
        when block
          Steadfast.quote {
            if Proc === target
              ctx.__.call(unquote(meth), *args, **kws, &target)
            else
              ctx.__.call(unquote(meth), args.first, target, *args[1..-1], **kws)
            end
          }
        else
          Steadfast.quote {
            ctx.__.call(unquote(meth), args.first, target, *args[1..-1], **kws)
          }
        end
      }
    }
  }
end
```

# 2026-12-09

## A Fractal Code Generator

This is a design for a router-like function that explores the routing tree by
generating code. So, for example, we start with code like this:

```ruby
->(path) {
  segments = path.split
  branch(segments.shift)
  raise NotFoundError
}
```

Calling `branch` would cause the lambda to be rewritten as follows:

```ruby
->(path) {
  segments = path.split
  case segments.shift
  when 'foo'
    return 'foobar'
  when 'bar'
    branch(segments.shift, 'bar')
  end
  raise NotFoundError
}
```

The new `branch` call would be expanded recursively into:

```ruby
->(path, map) {
  segments = path.split
  case segments.shift
  when 'foo'
    return 'foobar'
  when 'bar'
    case segments.shift
    when nil
      return 'barbar'
    when 'baz'
      return 'barbaz'
    end
  end
  raise NotFoundError
}
```

What possible uses are there for this, except as a thunk-like algorithm that's
exploring a problem space.

# 2026-12-10

## Inlining method calls with blocks

```ruby
card = ->(title:, &content) {
  div(class: 'card') {
    h2 title
    div {
      render content.(title:)
    }
  }
}

card_sections = -> {
  div {
    1..10.each { |i|
      card(title: "Card #{i}") { |title:|
        p "Hello from #{title}"
      }
    }
  }
}

inlined = -> {
  div {
    1..10.each do |i|
      __1_title = "Card #{__1_i}"
       { |title:|
        p "Hello from #{title}"
      }
    end
  }
}
```

That's pretty neat! What about a block parameter?

```ruby
card = ->(title:, &content) {
  div(class: 'card') {
    h2 title
    div(&content)
  }
}

card_sections = -> {
  div {
    1..10.each { |i|
      card(title: "Card #{i}") {
        p "Hello #{i}"
      }
    }
  }
}

inlined = -> {
  div {
    1..10.each do |i|
      __1_title = "Card #{i}"
      div(class: 'card') {
        h2 __1_title
        div {
          p "Hello #{i}" # keeps the same lvar as the outer (div) scope
        }
      }
    end
  }
}
```

In order to support calling with blocks, we'll need to change a bit the approach
to lvar aliasing. Right now, for inlineable call site, we increment a counter,
and rename all lvars in order to make them unique. However, if we need to
support passing blocks to inlined method calls, those blocks should have access
to any variable in their surrounding scope, which means no aliasing is needed?

```ruby
foo = ->(name) {
  div {
    bar {
      p "Hello, #{name}!"
    }
  }
}

bar = ->(&b) {
  article {
    render b
  }
}

body = -> {
  body {
    foo('world')
  }
}

inlined = -> {
  body {
    __1_name = 'world'
    div {
      article {
        p "Hello, #{__1_name}"
      }
    }
  }
}
```

Well, the LocalVariableReadNode inside the block should automatically be
aliased, so I don't see any problem in there. Getting back to the block argument
scenario:

```ruby
foo = ->(name, &inner) {
  div {
    render bar, &inner
  }
}

bar = ->(&inner) {
  article {
    render &inner
  }
}

body = -> {
  body {
    foo('world') { p "Hello, #{__1_name}" }
  }
}

# intermediate inlining
inlined_step1 = -> {
  body {
    __1_name = 'world'
    div {
      bar { p "Hello, #{__1_name}" }
    }
  }
}

inlined_step2 = -> {
  body {
    __1_name = 'world'
    div {
      article {
        render { p "Hello, #{__1_name}" }
      }
    }
  }
}

inlined_step3 = -> {
  body {
    __1_name = 'world'
    div {
      article {
        p "Hello, #{__1_name}"
      }
    }
  }
}
```

OK, so when a block argument is passed to a call that is inlined, the block node is stored, and inlined wherever it is used as a block argument. If used as a regular argument, it is converted to a proc.

# 2026-12-11

Transducers work is interesting, both in terms of using it as an actual DSL/API
for doing functional programming, and also in terms of what Steadfast can do
with such high-level usage of functional constructs. The examples/transducers.rb
file shows how successive applications of lambdas can be used to *automatically*
"compile" a DSL into optimized code.

```ruby
filtering(long_word).(mapping(upper_case).(conj))
```

When applying the filtering, mapping and conj methods/procs, we get:

```ruby
->(step) { # filtering(long_word) inlined
  ->(result, element) {
    long_word.(element) ? (step.(result, element)) : result
  }
}.(
  ->(step) { #mpping(upper_case) inlined
    ->(result, element) {
      step.(result, upper_case.(element))
    }
  }.(
    ->(a, i) { a << i } #conj
  )
)
```

And by successively applying the anonymous lambdas, as well as long_word and
upper_case, we finally get:

```ruby
->(result, element) {
  element.size > 3 ? (result << element.upcase) : result
}
```

# 2026-12-12

## Improvements to inlining

For many inlined functions, there's no need to alias their lvar names, because
they don't have any lvars, or don't ssign to lvars. For example:

```ruby
long_word = ->(s) { s.size > 3 }

# We have the expression
long_word.(element) ? 1 : 0

# Right now we do:
(
  __1_s = element
  __1_s.size > 3
) ? 1 : 0

# But in fact we can just do
(
  element.size > 3
) ? 1 : 0
```

So actually, if there are no `LocalVariableWriteNode`s, we just need to
substitute the arg for the param. Wht about mixed cases?

```ruby
long_word = ->(s) { len = get_max_short_len; s.size > len }

# In this case too, still no need to alias s, just need to substitute it:
(
  __1_len = get_max_short_len
  element.size > __1_len
) ? 1 : 0
```

The problem may arise when we use the param multiple times, which may have
unintended consequences, namely if the argument is a method call or an
expression with side effects:

```ruby
calculate = ->(x, y) { (x + y) * x }

# inline the following expression:
foo(
  calculate(idx += 1, 3)
)

# Which will inline to:
foo(
  ((idx += 1) + 3) * (idx += 1)
)

# In that case we do want to alias the params:
foo(
  (
    __1_x, __1_y = [idx += 1, 3]
    (__1_x + __1_y) * __1_x
  )
)
```

So, at least for the time being, we keep inline param aliasing as it is.
Eventually, we might want to add an optimization for cases where no aliasing is
needed.

## The difference between inline and apply

- Inline means we inline the body of a function at the callsite, aliasing
  parameters.
- Apply means we substitute an lvar (or more generally, any node) with a
  substitute node. It's basically a rewrite.

```ruby
->(result, element) {
  long_word.(element) ? result << upper_case.(element) : result
}

# applied:

->(result, element) {
  (->(s) { s.size > 3 }).(element) ? result << (->(s) { s.upcase }).(element) : result
}
```

## Apply and variable aliasing

Are there situations where we need to alias variables / params?

```ruby
outer = ->(x) { ->(y) { x + y} }

# we want to apply the following:
y = 100
outer.(y)

# if we do it naively, we'll get:
(->(x) { ->(y) { x + y } }).(y)

# if we do a beta-reduce, we get:
->(y) { y + y } # which is incorrect

# there's aliasing going on, and the answer is to reach inside and alias params
# in nested lambdas:
(->(x) { ->(y) { x + y } }).(y)
#=> aliased:
(->(__1_x) { ->(__2_y) { __1_x + __2_y } }).(y)

#=>
->(y) { y + y } # which is incorrect
```

So, when we rename (alias) lvars in a given lambda, we also rename lvars for any
nested lambdas.

# 2026-12-13

## Rethinking the Steadfast API

Another possibility for the Steadfast API is by extending `Prism::Node`. Taking
a random example (from examples/pipe.rb):


```ruby
def convert_pipe_expression(ast)
  ast.rewrite { |n, &b|
    next n if !(n in Steadfast::P::CallNode(name: :>>))

    call_node = n.arguments.arguments[0]
    next n if !n in Steadfast::P::CallNode

    arguments = [n.receiver.rewrite(&b), call_node.arguments]
    call_node.rewrite(call_node.arguments => { arguments: })
  }
end
```

Same for all other APIs that transform ASTs:

```ruby
def __inline_rewrite_target_body__(target, lvar_prefix:)
  body = target.body
  if body.is_a?(P::BeginNode) && body.begin_keyword_loc.nil?
    # fix missing begin loc
    n2 = Steadfast.make_node('begin; end', location: body)
    body = body.copy(begin_keyword_loc: n2.begin_keyword_loc)
  end

  body.rewrite { |n, &b|
    case n
    in P::LocalVariableWriteNode
      name = :"#{lvar_prefix}#{n.name}"
      n2 = Steadfast.make_node("#{name} = 1", lvars: [name], location: n)
      n2.rewrite(n2 => { value: Steadfast.rewrite(n.value, &b) })
    in P::LocalVariableReadNode
      name = :"#{lvar_prefix}#{n.name}"
      Steadfast.make_node(name.to_s, lvars: [name], location: n)
    in P::LocalVariableTargetNode
      name = :"#{lvar_prefix}#{n.name}"
      n2 = Steadfast.make_node("#{name}, _ = 1", location: n)
      n2.lefts[0]
    else
      n
    end
  }
end
```

# 2026-12-14

## Papercraft Annotations

Papercraft has the nifty feature for debugging templates, where it inserts
custom attributes into HTML elements such that with some CSS we can show for
each element of the template where it comes from, and follow a link to the exact
place in the source code that corresponds to that element.

Under the planned Steadfast-based Papercraft compiler, how do we do this? And
how do we deal with other transformations we might want to perform, such as
inlining sub-templates, applying argument values and maybe other optimizations
such as partial evaluation and beta reduction.

The naive approach would be to do all those transformations in multiple steps:

- Apply argument values
- Inline sub-templates and calls to extensions
- Add annotations
- Optimize (partial evaluation, beta reduction, etc...)

So, supposing we have a template where all HTML generation has already been
inlined, we can safely annotate all receiver-less method calls. We'll need
access to the source mapping, and we'll also need this to be pluggable, like it
is currently in Papercraft. In Syntropy, we set the following:

```ruby
Papercraft::Compiler.html_debug_attribute_injector = ->(level, fn, line, col) {
  {
    'data-syntropy-level' => level,
    'data-syntropy-fn'    => fn,
    'data-syntropy-loc'   => "zed://file/#{fn}:#{line}:#{col}"
  }
}
```

We'll need something similar, but maybe it would be better just to make the
compiler workflow *programmable*, so each step can be executed separately (also
good for tests):

```ruby
ast2 = Papercraft::Compiler.apply(ast, arguments: **)
ast3 = Papercraft::Compiler.inline(ast2) { |sym| ... }
ast4 = Papercraft::Compiler.annotate_tags(ast3) { |call_node| ... }
ast5 = Papercraft::Compiler.optimize(ast4)
```

And this could eventually be wrapped in something like:

```ruby
Papercraft::Compiler.compile(ast,
  extensions: ...,
  sub_templates: ...,
  annotation_block: ->(node) { ... },
  **
)
```

## Caching templates in Papercraft

We need a way to cache the generated source code for compiled template lambdas,
and we also need a way to invalidate the cache. A cached compiled lambda might
be invalidated if the external context changes, e.g. the addition/removal of
extensions, which might happen in development mode, so we need a way to
invalidate all cache entries when extensions are changed.

Under development mode, the template itself might change, without its location
changing (actually that's the most probable case, because normally the first
line of the template doesn't change location).

How do we determine the cache key for a template? The simplest solution would be
to just cache by the template proc, which is also a good solution for reloading
in development mode.

The only case where this is problematic is when someone does an incorrect usage
of Papercraft, e.g.:

```ruby
->(req) {
  # different Proc instance on each invocation
  html = Papercraft.render(-> { h1 "Foo" })
  req.respond_html(html)
}

->(req) {
  # different block instance on each invocation
  html = Papercraft.render(template) { h1 "Foo" }
  req.respond_html(html)
}

# The correct way to do this is:
templ = -> { h1 "Foo" }
->(req) {
  html = Papercraft.render(templ)
  req.respond_html(html)
}

# Or:
templ2 = template.apply { h1 "Foo" }
->(req) {
  html = Papercraft.render(templ2)
  req.respond_html(html)
}
```

OK, so we cache by lambda, we let the developer do the smart thing and make
their templates be multi-use and parametric and therefore cacheable.

# 2026-12-16

## Chained methods in Papercraft

One possibility:

```ruby
# old syntax
div(id: 'main') {
  p('Hi!', class: 'soft')
}

# new syntax
div.id('main') {
  p.class('soft') { 'Hi!' }
  # also accepts:
  p(class: 'soft') { 'Hi!' }
}
```

But is there any way to not have to say id, or class. For example, for id's we
could do:

```ruby
div['main'] {
  p.soft { 'Hi' }
}
```

# 2026-12-17

## Papercraft Datastar Expressions

https://github.com/dynamic-alpha/hyper#expressions

Hyper has this idea of expressions, where expressions are compiled to datastar-expressions:

```clojure
(let [open?*  (h/local-signal :open false)
      query*  (h/signal :query "")]
  [:div
   ;; signals use atom vocabulary — exactly like in actions
   [:button {:data-on:click (h/expr (swap! open?* not))} "Toggle"]
   ;; → data-on:click="return (($_open = hyper_sc.not($_open)))"

   [:input {:data-on:keydown
            (h/expr (when (= evt.key "Enter")
                      (reset! query* evt.target.value)
                      (@post "/search")))}]
   ;; → guard + assignment + Datastar action, in one expression

   [:div {:data-show (h/expr (not= @query* ""))} "Searching…"]])
```

Another example:

```clojure
[:input {:data-on:keydown (h/expr (when (= $key "Enter")
                                    (h/action (search! $value))))}]
```

We could do something similar in Papercraft, where:

```ruby
div {
  input('data-on:keydown' => ds_expr {
    action.search(value) if $key == 'Enter'
  })
}
```

Another example:

(https://github.com/outskirtslabs/datastar-expressions)

```ruby
button('data-on-click' => js {
  set '$person-id' => person.id
  post '/update-person'
})
```

