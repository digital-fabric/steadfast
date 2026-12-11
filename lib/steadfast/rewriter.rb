# frozen_string_literal: true

require 'steadfast/visitor'

module Steadfast

  # The Rewriter class is used for rewriting ASTs.
  class Rewriter < Visitor
    # Visits the given node, and subsequently its subnodes, invoking the rewrite
    # block, and returning either the original node or its replacement.
    #
    # @param n [Steadfast::P::Node]
    # @return [Steadfast::P::Node]
    def visit(n)
      n2 = @block.(n, &@block)
      return n2 if n2 != n

      changes = {}
      n.deconstruct_keys(nil).each do |k, v|
        if v.is_a?(P::Node)
          v2 = visit(v)
          changes[k] = v2 if v2 != v
        elsif v in [P::Node, *]
          v2 = v.map { visit(it) }
          changes[k] = v2 if v2 != v
        end
      end
      changes.empty? ? n : n.copy(**changes)
    end
  end
end
