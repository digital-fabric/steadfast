# 0.11.0 2026-12-21

- Add support for `translate_backtrace: :top_level` in `eval_ast`
- Improve make_multi_write to generate a `LocalVariableWriteNode` for single var
- Don't emit any code for unquoted `:__nop__`

# 0.10.0 2026-12-10

- Fix inlining of methods/procs with rescue block
- Add `Steadfast.inline_call_node`
- Use empty parens `()` for unquoting `:__nop__`
- Add `Steadfast.make_multi_write`

# 0.9.0 2026-12-09

- Improve documentation
- Add support for Ruby 3.4

# 0.8.0 2026-12-08

- Add support for Ruby 4.0
- More examples
- Accept nodes in `Steadfast.make_array`, `Steadfast.make_hash`
- Improve sourcifying of lambdas
- Rename `Steadfast::AST` to `Steadfast::Core`
- Allow calling `Steadfast.quote` with zero arity
- Add `Steadfast.make_parens`

# 0.7.0 2026-11-28

- Add support for automatic backtrace translation in `eval_ast`
- Streamline `eval_ast` options, add support for class_eval
- Move core methods to `Steadfast::AST` module
- Add support for `PreExecutionNode`, `PostExecutionNode`

# 0.6.0 2026-11-27

- Add support for emit-nothing with `unquote(:__nop__)`
- Refactor unquote code, fix rewriting of nested quote expressions
- Sourcifier: Add support for missing node types (thanks @joeldrapper !)
- Sourcifier: fix `HashPatternNode` with rest

# 0.5.0 2026-11-26

- Add examples
- Sourcifier: fix source formatting for `ForwardingSuperNode`, `ImaginaryNode`, `ProgramNode`
- Add support for AlternationPatternNode
- Add `Steadfast.quote` - Include `Steadfast::Quote` methods in `Steadfast`
- `Steadfast.rewrite` - raise on invalid AST

# 0.4.0 2026-11-25

- Improve sourcifier output
- Implement `quote` and `unquote`
- Implement additional `make_xxx` methods
- Implement `make_statements`
- Implement `make_literal`
- Implement `make_node`

# 0.3.0 2026-11-24

- Implement `Steadfast.find_all`
- Implement `Steadfast.find`
- Implement `Steadfast.walk`
- Add `Visitor` base class, base `Rewriter` off it

# 0.2.0 2026-11-24

- Use frozen string literals in `eval_ast`
- Refactor source mapping into separate module

# 0.1.0 2026-11-23

- Improve source mapping, make it work for derivative synthetic ASTs
- Add automatic source location info in `Steadfast.eval_ast`

# 0.0.3 2026-11-23

- Implement `Steadfast.eval_ast`
- Implement `Steadfast.rewrite`
- Improve sourcemap calculation when doing inlining

# 0.0.2 2026-11-09

- Emit newline upon detecting a source change while sourcifying an AST
- Implement source mapping
- Implement `Steadfast.translate_backtrace`

# 0.0.1 2026-11-06

- Implement `Steadfast.to_source`
