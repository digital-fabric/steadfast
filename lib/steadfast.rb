# frozen_string_literal: true

module Steadfast
  PRE_RUBY_4_1 = RUBY_VERSION !~ /^4\.1\./
  
  if PRE_RUBY_4_1
    require 'prism'
    P = Prism
  else
    p Object.const_defined?(:Prism)
    # Tell Ruby to keep script lines in memory, so calling Proc#syntax_tree or
    # Method#syntax_tree will work.
    RubyVM.keep_script_lines
    P = Object.const_defined?(:Prism) ? Prism : Ruby::Prism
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
