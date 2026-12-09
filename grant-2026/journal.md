# Preface

This document tracks the development work on the 2026 Ruby association grant.
Some preliminary design and research work has been done in other files in this
directory. Going forward, this document should record all work done as part of
the grant work.

# 2026-11-03

## The Debut

I'm not sure I want to do this as part of the Sirop gem. If I keep the same gem
as the "home" for this work, this means:

- A total rewrite for a version 2.0
- Getting rid of the whole `Sirop.to_ast(lambda/meth)` API.

Not a bad choice in and of itself, but is there a better name we can come up
with, and start from a clean slate? We can defer this decision for later, and
right now just use the Sirop repo as a starting point.

## Preliminary Work Plan

### November 2026

0. The baseline

- Ruby >=4.1 only (we need `#syntax_tree`)
- Use the built-in Prism, i.e. `Ruby::Prism`

1. Rewrite `Sirop.to_source(ast)` from scratch

Don't try to maintain the original whitespaces. Instead, put each statement on a
separate line.

2. Add support for sourcemaps

The generated source should be stored somewhere, each chunk of generated code
with a made-up filename. In IRB, it looks like `(irb):1`, so we might want to
have something like `(sirop-26c9bfb3):1`, which we can do with e.g.
`"sirop-#{SecureRandom.hex(4)}"`.

The mapping is generated automatically. The wrapping with a `rescue` that
translates backtraces is optional. The translation could be done manually using
e.g. `Sirop.translate_backtrace(bt)`, or by telling Sirop to add backtrace
translation to the code, e.g. `Sirop.to_source(ast, wrap: true)`, which will
inject the following into the method/lambda definition:

```ruby
def foo
  ...
rescue Exception => e
  raise Sirop.translate_exception_backtrace(e)
end
```

3. Test the hell out of it

- Source code generation: pass both original and generated code through a tool
  like rubyfmt or something in order to be able to compare them
- Source maps

4. Documentation

5. Blog posts

### December 2026

1. AST mutation

2. Basic quote/unquote functionality

3. Additional tools for generating code: `__.def`, `__.if` etc.

4. Lots of tests

5. Documentation

6. Blog posts

### January 2027

1. Compatibility with Different parts of Ruby API:

- For generated code: `Method#syntax_tree`, `Proc#syntax_tree`,
  `caller_locations[x].syntax_tree`
- Source maps
- The same but for code derived from code derived from code
- Interaction with `error_highlight` (https://github.com/ruby/error_highlight)

2. Examples + benchmarks

- Based on researched `eval` usages found "in the wild".
- Possible use cases as researched in the sketch document.

3. **Rewrite ERB compiler** using this.

3. Rewrite Papercraft compiler using this.

4. Rewrite Syntropy router compiler using this.

5. More tests, more docs

6. Blog posts

7. Interim report

# 2026-11-09

## Work done

- [v] Set up the Steadfast repo
- [v] Implement `Steadfast::Sourcifier` (based on code from Sirop, cleaned up
  and refactored.)
- [v] Import all Sourcifier tests from Sirop and make them pass
- [v] Implement source mapping
  - [v] Keep track of the Proc/Method source location

    We extend `Ruby::Prism::Source` to have a `__filename__` attribute, and set
    it in `Steadfast.to_ast`.

  - [v] Implement `Steadfast.translate_backtrace` using source mapping.
  - [v] Emit newline whenever detecting a change of source file when sourcifying
    an AST.

## Remarks

- I decided early on to avoid nicely formatting the generated source code.
  Instead, the `Sourcifier` implementation inserts a new line basically before
  each statement, and also before/after keywords such `begin`, `while`, `if`,
  `rescue` etc. For the tests, I'm using the `syntax_tree` gem to be able to
  uniformly format the generated code.

- The source generation tests were basically copied over from the Sirop repo.
  They work by loading the code from the fixture files, `eval` it, acquiring the
  AST for the code, then sourcifying it, and then comparing it to the original
  code.

- The source mapping feature is meant to be used for translating exception
  backtraces. This is just the beginning, so it's not yet clear to me how
  foolproof this can be. But the tests I wrote show the potential for this.

- In order to test `translate_backtrace`, I implemented a basic `mutate`
  functionality for composing ASTs into one another (the implementation is in
  `test/test_sourcifier.rb`). This code will eventually serve as the basis for
  `Steadfast.mutate`.

## Next steps

- [v] Blog post by the weekend
- [v] Implement `Steadfast.eval_ast(ast, receiver, binding, source_location: nil)`
- [v] Implement `Steadfast.mutate` with lots of tests

# 2026-11-22

- [v] Use the term "rewrite" instead of "mutate". mutation in CS in general is a
  term used for changing a variable or a data structure in place. Here what we
  do is to create a copy with changes, so I think to avoid confusion we better
  use the term "rewrite", as in, "rewrite this AST".
- [v] I've implemented `Steadfast.rewrite`, and wrote some tests, including
  three different use cases: inlining, tail call rewrite, and pipeline syntax
  rewrite.

## On the design of Steadfast.rewrite

The `Steadfast.rewrite` method can be called in two forms:

1. Providing node replacements as key-value pairs:

```ruby
Steadfast.rewrite(l1_ast, n1 => n2, **)

# In order to be able to replace array contents for different fields in nodes
# such as StatementsNode etc, replacement values can also be expresed as hashes
# with fieldname as keys and replacement arrays as values
Steadfast.rewrite(
  l1_ast,
  l1_ast.body => { body: [*l1_ast.body.body, tail_statement] }
)
```

2. Providing a bloc that visits each node and returns either the original node,
   or a replacement node (or nil):

```ruby
# inline the foo implementation
Steadfast.rewrite(l1_ast) do |n|
  if (n in Ruby::Prism::CallNode(receiver: nil, name: :foo))
    inlined_foo
  else
    n
  end
end
```

## Other work done

I've also implemented `Steadfast.eval_ast`, which is a helper method for
evaluating an AST without having to pass first by `Steadfast.to_source` before
calling `eval`. In the future this API may need to be modified according to the
usage patterns that will be established as this is developed.

I've also published a blog post describing the work done.

## The Next Steps

- [v] Add tests to verify that source mapping works correctly for synthetic ASTs.
- [v] Work on tools for generating arbitrary AST nodes.

# 2026-11-24

- [v] Use frozen string literals in generated code
- [v] Implement `Visitor` class for visiting ASTs with a block
- [v] Implement `walk`, `find`, `find_all` tools

# 2026-11-25

- [v] Implement make_literal for literal values
- [v] Various improvements to make_xxx tools
- [v] Minor improvements to sourcifier
- [v] Implement basic quote / unquote capability

# 2026-11-27

- [v] Add support for various Prism node types (thanks Joel!)
- [v] Fix rewriting of nested quote in unquote block
- [v] Add support for :__nop__ unquote return value
- [v] Worked on README
- [v] Added some example scripts

## Next on the plate

- [v] Add inline test using quote / unquote
- [v] Add more tests for emitting different node types / expression types
- [v] In eval_ast, add translate_backtrace option for wrapping the code in
      rescue block with automatic backtrace translation
- [v] Change eval_ast to accept kwargs for options:
  - [v] receiver: receiver object
  - [v] class: for doing class_eval
  - [v] binding: binding
  - [v] source_location:
  - [v] translate_backtrace:
- [v] Refactor core methods under `module Steadfast::AST`

# 2026-12-09

- [v] Rename `Steadfast::AST` to `Steadfast::Core`
- [v] Add `Steadfast.make_parens`
- [v] Allow calling quote without a binding
- [v] Improve sourcifying of LambdaNode
- [v] Accept nodes in `Steadfast.make_array`, `Steadfast.make_hash`
- [v] Add support for Ruby 4.0

## Next on the plate

- [ ] Add missing documentation
- [ ] Finish work on inlining
- [ ] 