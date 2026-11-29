# 2026-11-28 Idea

Working with LLMs by giving them models of things and telling them to apply
those models to specific use cases. Workflow

1. Prepare a model piece of code, maybe with some comment annotations, for
   example:

  ```ruby
  # Benchmark model: lorep ipsum... specific model prompt
  # 
  # How to use this model blah blah blah. Explanation of the different
  # placeholders in the benchmark.

  require 'bundler/inline'
  gemfile do
    ...
  end
  require 'benchmark/ips'

  # @setup
  # 
  # here goes all the setup code, state and method definitions. The interface
  # for each benchmark case should be a method, which may take any number of
  # arguments.
  def foo
  end

  def bar
  end

  Benchmark.ips do |x|
    ...s
  end
  ```

# Immediate

- Sourcifier:
  - Add support for , PreExecutionNode/PostExecutionNode

- Refactor test utility methods:
  - capture_exception
  - bt_entry_location
- Add support for :__nop__ return value of unquote block

# Next

- More quote scenarios in test/test_quote.rb
  - [ ] Memoize (sketches)
  - [ ] Loop unrolling (sketches)
  - [ ] Tail call optimization using quote (sketches)
  - [ ] Examples from the "unrolled code" article
  - [ ] Minitest's infect_an_assertion (see in in-the-wild)
  - [ ] Test DSL: `test 'foo' { assert(1  + 1 != 2) }` (see in sketches)
  - [ ] ERB template compiler (sketches)
  - [ ] Papercraft compiler (base capabilities) (sketches)
  - [ ] Syntropy router proc generation (sketches)

- More tools
  - [ ] partial_eval
  - [ ] inlinining
