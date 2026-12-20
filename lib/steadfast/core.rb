# frozen_string_literal: true

module Steadfast

  # Core Steadfast capabilities. This module includes the basic tools used by
  # Steadfast to retrieve and evaluate ASTs. It also includes some utilities for
  # traversing and finding nodes in ASTs.
  module Core
    # Returns an AST for the given object.
    #
    # @param obj [Proc, Method, UnboundedMethod, P::Node]
    # @return [Steadfast::P::Node]
    def to_ast(obj)
      case obj
      when Proc, Method, UnboundMethod
        ast = syntax_tree(obj)
        raise Steadfast::Error, "AST not found for given object" if !ast

        set_source_filename(ast, obj)
        ast
      when P::Node
        obj
      else
        raise ArgumentError, "Invalid object type"
      end
    end

    # Returns the source code to the given object by sourcifying its AST.
    #
    # @param obj [Proc, Method, UnboundedMethod, P::Node]
    # @return [String]
    def to_source(obj, **opts)
      ast = to_ast(obj)
      Sourcifier.new(**opts).to_source(ast)
    end

    # Rewrites the given AST with a either a hash of node replacements, or a
    # block which is invoked for each node in the AST.
    #
    # @param ast [Steadfast::P::Node] AST
    # @replacements [Hash] replacements
    # @return [Steadfast::P::Node]
    def rewrite(ast, **replacements, &rewrite_block)
      raise ArgumentError, "Not an AST" if !ast.is_a?(P::Node)

      rewrite_block ||= ->(n) do
        if (v = replacements[n]) && v.is_a?(Hash)
          n.copy(**v)
        else
          replacements.key?(n) ? replacements[n] : n
        end
      end
      ast.accept(Rewriter.new(&rewrite_block))
    end

    # # Rewrites the given AST using the given hash of node replacements or a
    # # rewrite block. Returns either the original AST, or a copy with changes.
    # #
    # # @param ast [Steadfast::P::Node]
    # # @param replacements [Hash]
    # # @return [Steadfast::P::Node]
    # def rewrite(ast, **replacements, &block)
    #   Rewriter.rewrite(ast, **replacements, &block)
    # end

    # Evaluates the given AST in the context of the given receiver, class or
    # binding. If the receiver: option is given, an instance_eval is performed.
    # If the class: option is given, a class_eval is performed. Otherwise, the
    # given binding: is used for a normal eval. If no binding is given, no
    # binding is passed to eval.
    #
    # @param ast [Steadfast::P::Node]
    # @param source_location [Symbol, Array]
    # @param receiver: [any, nil] instance_eval receiver
    # @param class: [Class, nil] class_eval receiver
    # @param binding: [Binding, nil] binding
    # @param translate_backtrace [true, false, :top_level] auto translate exception backtraces
    # @return [any]
    def eval_ast(ast, source_location: nil, **opts)
      raise ArgumentError, "Not an AST" if !ast.is_a?(P::Node)

      source_location = compute_eval_source_location(source_location)
      if opts[:translate_backtrace]
        ast = eval_ast_translate_backtrace(ast, opts[:translate_backtrace])
      end
      src = to_source(ast, source_location:, sourcemap: true, frozen_string_literal: true)
      save_source(source_location[0], src) if source_location[0] =~ /^\(steadfast-/

      if (receiver = opts[:receiver])
        receiver.instance_eval(src, *source_location)
      elsif (receiver = opts[:class])
        receiver.class_eval(src, *source_location)
      else
        eval(src, opts[:binding], *source_location)
      end
    end

    # Visits the given AST, passing each node in the AST to the given block.
    #
    # @param ast [Steadfast::P::Node]
    # @return [void]
    def walk(ast, &)
      ast.accept(Visitor.new(&))
      ast
    end

    # Visits the given AST, passing each node in the AST to the given block.
    # Returns the first node for which the block returns true.
    #
    # @param ast [Steadfast::P::Node]
    # @return [Steadfast::P::Node, nil]
    def find(ast, &block)
      ast.accept(Visitor.new { return it if block.(it) })
      nil
    end

    # Visits the given AST, passing each node in the AST to the given block.
    # Returns all nodes for which the block returns true.
    #
    # @param ast [Steadfast::P::Node]
    # @return [Array<P::Node>]
    def find_all(ast, &block)
      nodes = []
      ast.accept(Visitor.new { nodes << it if block.(it) })
      nodes
    end

    private

    # Sets the source filename for the given ast to the source location of the
    # given proc or method.
    #
    # @param ast [Steadfast::P::Node]
    # @param obj [Proc, Method]
    # @return [void]
    def set_source_filename(ast, obj)
      source = ast.send(:source)
      source.__filename__ ||= obj.source_location.first
    end

    # Computes the source location (filename and line no) for the given
    # source_location spec. If source_location is nil, computes a random
    # filename. If source_location is caller, returns the location of the
    # callsite to eval_ast. Otherwise returns the given source location, with
    # the lineno decremented (in order to compensate for the
    # frozen_string_literal comment emitted before the code.
    #
    # @param source_location [Array, nil, :caller]
    # @return [Array] [filename, lineno]
    def compute_eval_source_location(source_location)
      case source_location
      in nil
        # Important: ideally we'd set the source location line no to 0 (to
        # compensate for the #frozen_string_literal comment at the top).
        # However, while `eval` respects a starting lineno set to 0, Prism does
        # not, which can lead to off-by-one lineno in exception backtraces for
        # synthetic ASTs.
        [generate_steadfast_filename, 1]
      in :caller
        # Wwhen source_location is not nil, we do decrement the start lineno.
        # Hopefully some day this wart will be removed from Ruby.G
        l = caller_locations[1]
        [l.path, l.lineno - 1]
      in [String => filename, Integer => lineno]
        [filename, lineno - 1]
      else
        raise ArgumentError, "Invalid source_location given"
      end
    end

    # Rewrites the given AST, wrapping it with a rescue block that translates
    # the exception backtrace. All method and lambda definitions will be
    # rewritten to include backtrace translation, as well as the top-level node.
    #
    # @param ast [Steadfast::P::Node]
    # @param translate [true, :top_level]
    # @return [Steadfast::P::Node]
    def eval_ast_translate_backtrace(ast, action)
      return eval_ast_wrapper_ast(ast) if action == :top_level

      ast = Steadfast.rewrite(ast) do |n|
        case n
        when P::DefNode, P::LambdaNode
          Steadfast.rewrite(n, n.body => eval_ast_wrapper_ast(n.body))
        else
          n
        end
      end

      case ast
      when P::DefNode, P::LambdaNode
        ast
      else
        eval_ast_wrapper_ast(ast)
      end
    end

    # Returns an AST wrapping the given node with a rescue block that
    # translates an unhandled exception's backtrace for source mapping purposes.
    # If the given node is anything other than a StatementsNode, it is wrapped
    # in a StatementsNode.
    #
    # @param node [Steadfast::P::Node]
    # @return [Steadfast::P::Node]
    def eval_ast_wrapper_ast(node)
      Steadfast.quote(binding) {
        begin
          unquote(node)
        rescue Exception => e
          e.set_backtrace(Steadfast::SourceMapping.translate_backtrace(e.backtrace))
          raise
        end
      }
    end

    # Generates a unique fake filename for code generated by Steadfast.
    #
    # @return [String]
    def generate_steadfast_filename
      @last_filename_id ||= 0
      @last_filename_id += 1
      "(steadfast-#{@last_filename_id.to_s(16)})"
    end

    # Returns the AST for the given proc or method.
    #
    # @param obj [Proc, Method, UnboundMethod]
    # @return [Steadfast::P::Node]
    def syntax_tree(obj)
      if obj.respond_to?(:syntax_tree)
        ast = obj.syntax_tree
        return ast if ast
      end
      raise Steadfast::Error, "AST not available" if obj.source_location.nil?

      case obj
      when Proc
        proc_ast(obj)
      when Method, UnboundMethod
        method_ast(obj)
      end
    end

    # Finds the AST for the given proc. This method is currently not in use, but
    # we may eventually use this code in order to provide backward compatibility
    # for Ruby < 4.1.
    #
    # @param proc [Proc]
    # @return [Steadfast::P::Node]
    def proc_ast(proc)
      fn, lineno = proc.source_location
      pr = P.parse(get_source(fn), filepath: fn)
      program = pr.value


      Steadfast.find(program) { |n|
        case n
        when P::LambdaNode, P::BlockNode
          n.location.start_line == lineno
        when P::CallNode
          n.block && n.block.location.start_line == lineno
        else
          false
        end
      } || (raise Steadfast::Error, "Not found")
    rescue Errno::ENOENT
      raise Steadfast::Error, "Could not get source for proc"
    end

    # Finds the AST for the given method. This method is currently not in use,
    # but we may eventually use this code in order to provide backward
    # compatibility for Ruby < 4.1.
    #
    # @param method [Method, UnboundMethod]
    # @return [Steadfast::P::Node]
    def method_ast(method)
      fn, lineno = method.source_location
      pr = P.parse(get_source(fn), filepath: fn)
      program = pr.value

      Steadfast.find(program) { |n|
        case n
        when P::DefNode
          n.name == method.name && n.location.start_line == lineno
        else
          false
        end
      } || (raise Steadfast::Error, "Not found")
    end

    # Returns the content of the given filename. Returns the IRB line buffer if
    # '(irb)' is given. This method is not currently used.
    #
    # @param fn [String]
    # @return [String] source code
    def get_source(fn)
      return get_irb_source if fn == '(irb)'
      return @sources[fn] if fn =~ /^\(steadfast-/ && @sources

      IO.read(fn)
    end

    # Saves the source code for the given filename.
    #
    # @param fn [String]
    # @param src [String]
    # @return [void]
    def save_source(fn, src)
      (@sources ||= {})[fn] = src
    end

    # Returns the IRB line buffer (the source code for the current IRB session.)
    # This method is currently not used.
    #
    # @return [String] IRB line buffer
    def get_irb_source
      io = IRB.CurrentContext.io
      last_line = io.instance_variable_get(:@line_no)
      (1..last_line).map { io.line(it) }.join
    end

    # Clears the sources hash.
    #
    # @return [void]
    def clear
      @sources&.clear
    end
  end
end
