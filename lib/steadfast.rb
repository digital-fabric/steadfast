# frozen_string_literal: true

module Steadfast
  PRE_RUBY_4_1 = RUBY_VERSION !~ /^4\.1\./

  if PRE_RUBY_4_1
    require 'prism'
    P = Prism
  else
    # In Ruby 4.1, we normally rely on Proc#syntax_tree and Method#syntax_tree
    # to retrieve the AST of procs and methods, respectively. Since those
    # methods use the Ruby::Prism namespace, which is vendored into the Ruby
    # runtime, we use this rather than requiring the Prism gem.
    RubyVM.keep_script_lines
    P = Ruby::Prism
  end
end

require 'steadfast/core'
require 'steadfast/source_mapping'
require 'steadfast/sourcifier'
require 'steadfast/visitor'
require 'steadfast/rewriter'
require 'steadfast/make'
require 'steadfast/quote'
# require 'steadfast/inline's


# Steadfast is a metaprogramming gem for Ruby. Steadfast provides a
# general-purpose mecehanism for generating and rewriting Ruby code at runtime.
module Steadfast

  # Extensions to P::Source
  module PrismSourceExtensions
    # The __filename__ attribute lets us track the source location for a given
    # AST.
    attr_accessor :__filename__
  end
  P::Source.include(PrismSourceExtensions)

  # A base error class for Steadfast errors
  class Error < StandardError
  end

  class << self
    include Steadfast::Core
    include Steadfast::Make
    include Steadfast::Quote
    # include Steadfast::Inline
  end
end
