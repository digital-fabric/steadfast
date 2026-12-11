# frozen_string_literal: true

module Steadfast

  # The Make module includes methods for synthesizing AST nodes.
  module Make
    # @param src [String]
    # @param location [Steadfast::P::Node, Steadfast::P::Location]
    # @param lvars [Array<Symbol>] optional local var list
    # @param binding [Binding] optional binding
    # @return [Steadfast::P::Node]
    def make_node(src, location: nil, lvars: nil, binding: nil)
      loc = location && __make_get_source_location__(location)
      scopes = [(binding&.local_variables || []), lvars].compact
      opts = {
        raise_error:            true,
        frozen_string_literal:  true,
        filepath:               loc && loc[0],
        line:                   loc && loc[1],
        scopes:                 scopes
      }
      ast = P.parse(src, **opts).value.statements.body[0]
      ast.send(:source).__filename__ = loc[0] if loc
      ast
    end

    IDENTIFIER_RE = /^[^\(\)\;\:\s]+$/

    # Makes a def node.
    #
    # @param name [String, Symbol]
    # @param params [Steadfast::P::Node, nil]
    # @param body [Steadfast::P::StatementsNode]
    # @param location [Steadfast::P::Location]
    # @return [Steadfast::P::Node]
    def make_def(name, params: nil, body:, location: nil)
      raise SyntaxError, 'Invalid method name' if !(IDENTIFIER_RE === name)

      n = make_node("def #{name}(x); 1; end", location:)
      n.copy(body:, parameters: params)
    end

    # Makes a local variable read node.
    #
    # @param name [String, Symbol]
    # @param location [Steadfast::P::Location]
    # @return [Steadfast::P::LocalVariableReadNode]
    def make_lvar_read(name, location: nil)
      raise SyntaxError, 'Invalid identifier name' if !(IDENTIFIER_RE === name)

      make_node(name.to_s, lvars: [name.to_sym], location:)
    end

    # Makes a local variable write node.
    #
    # @param name [String, Symbol, Steadfast::P::RequiredParameterNode]
    # @param value [Steadfast::P::Node]
    # @return [Steadfast::P::LocalVariableWriteNode]
    def make_lvar_write(name, value, location: nil)
      name = name.name if name.is_a?(Steadfast::P::RequiredParameterNode)
      raise SyntaxError, 'Invalid identifier name' if !(IDENTIFIER_RE === name)

      node = make_node("#{name.to_s} = 1", lvars: [name.to_sym], location:)
      node.copy(value: value)
    end

    # Makes a literal array node.
    #
    # @param array [Array]
    # @param location [Steadfast::P::Location]
    # @return [Steadfast::P::Node]
    def make_array(array, location: nil)
      raise ArgumentError, "Not an array" if !array.is_a?(Array)

      n = make_node('[]', location:)
      Steadfast.rewrite(n, n => { elements: array.map {
        it.is_a?(P::Node) ? it : make_literal(it, location:)
      }})
    end

    # Makes a literal hash node.
    #
    # @param hash [Hash, P::KeywordHashNode]
    # @param location [Steadfast::P::Location]
    # @return [Steadfast::P::Node]
    def make_hash(hash, location: nil)
      case hash
      when P::KeywordHashNode
        n = make_node('{ x => 1 }', location: location || hash)
        n.copy(elements: hash.elements)
      when Hash
        n = make_node('{ x => 1 }', location: location)
        assoc_node = n.elements[0]
        elements = hash.map { |k, v|
          Steadfast.rewrite(
            assoc_node,
            assoc_node => {
              key:    k.is_a?(P::Node) ? k : make_literal(k, location:),
              value:  v.is_a?(P::Node) ? v : make_literal(v, location:)
            }
          )
        }
        Steadfast.rewrite(n, n => { elements: })
      else
        raise ArgumentError, "Not a hash or KeyWordHashNode"
      end
    end

    # @param value [Steadfast::P::Node]
    # @param key_mapping [Hash]
    # @param rest_name [String, nil]
    # @return [Steadfast::P::MatchRequiredNode]
    def make_match_required(value, key_mapping, rest_name = nil, location: nil)
      node = Steadfast.make_node('v => { a: a, **rest}', location:)
      assoc_node = node.pattern.elements[0]
      elements = key_mapping.map { |k, v|
        assoc_node.copy(
          key: __make_hash_symbol_key__(k, location:),
          value: __make_target_node__(v, location:)
        )
      }
      # pp node
      # exit!
      Steadfast.rewrite(
        node,
        node.value => value,
        node.pattern => { elements: }
      )
    end

    # @param value [Steadfast::P::Node]
    # @param key_mapping [Hash]
    # @param rest_name [String, nil]
    # @return [Steadfast::P::MatchPredicateNode]
    def make_match_predicate(value, key_mapping, rest_name = nil, location: nil)
      node = Steadfast.make_node("v in { a: a, **#{rest_name || 'r'}}", location:)
      assoc_node = node.pattern.elements[0]
      elements = key_mapping.map { |k, v|
        assoc_node.copy(
          key: __make_hash_symbol_key__(k, location:),
          value: __make_target_node__(v, location:)
        )
      }
      pattern_replacements = { elements: }
      pattern_replacements[:rest] = nil if rest_name.nil?
      Steadfast.rewrite(
        node,
        node.value => value,
        node.pattern => pattern_replacements
      )
    end

    # Makes a literal value node.
    #
    # @param value [any]
    # @param location [Steadfast::P::Location]
    # @return [Steadfast::P::Node]
    def make_literal(value, location: nil)
      case value
      when Integer, Float, String, Symbol, Range, Regexp, nil, true, false, Class, Module
        make_node(value.inspect, location:)
      when Array
        make_array(value, location:)
      when Hash
        make_hash(value, location:)
      else
        raise ArgumentError, "Can't make AST node for #{value.inspect}"
      end
    end

    # Makes a StatementsNode containing the given statements. The statements can
    # be given as a StatementsNode, another type of node, or an array of nodes.
    #
    # @param statements [Array<P::Node>, P::Node]
    # @param location [Steadfast::P::Location]
    # @return [Steadfast::P::Node]
    def make_statements(statements, location: nil)
      case statements
      in P::StatementsNode
        statements
      in P::Node
        n = make_node('(1)', location:)
        Steadfast.rewrite(n.body, n.body => { body: [statements] })
      in Array
        raise ArgumentError, "Invalid array content" if statements.find { !it.is_a?(P::Node) }

        n = make_node('(1)', location:)
        Steadfast.rewrite(n.body, n.body => { body: statements })
      else
        raise ArgumentError, "Invalid statements"
      end
    end

    # Makes a ParensNode Containing the given statements. The statements can be
    # given as a StatementsNode, another type of node, or an array of nodes.
    #
    # @param statements [Array<P::Node>, P::Node]
    # @param location [Steadfast::P::Location]
    # @return [Steadfast::P::Node]
    def make_parens(statements, location: nil)
      case statements
      in P::StatementsNode
        n = make_node('(1)', location:)
        Steadfast.rewrite(n, n.body => statements)
      in P::Node
        n = make_node('(1)', location:)
        Steadfast.rewrite(n, n.body => { body: [statements] })
      in Array
        raise ArgumentError, "Invalid array content" if statements.find { !it.is_a?(P::Node) }

        n = make_node('(1)', location:)
        Steadfast.rewrite(n, n.body => { body: statements })
      else
        raise ArgumentError, "Invalid statements"
      end
    end

    # Makes a constant node.
    #
    # @param name [String, Symbol]
    # @param location [Steadfast::P::Location]
    # @return [Steadfast::P::Node]
    def make_constant(name, location: nil)
      raise SyntaxError, 'Invalid identifier name' if name !~ /^[A-Z][A-Za-z_\d]*$/

      make_node(name.to_s, location:)
    end

    # Makes a multi write node (multi variable assignment), with the given left
    # and right sides. The left argument can be either an array of target names,
    # which can be local variables, instance variables, splat expressions etc;
    # or a ParametersNode.
    #
    # @param targets [Array<String, Symbol>, Steadfast::P::ParametersNode]
    # @param value [Steadfast::P::Node]
    # @param location [Steadfast::P::Node, Steadfast::P::Location]
    # @return [Steadfast::P::Node]
    def make_multi_write(targets, value, location: nil)
      node = Steadfast.make_node("_, _ = [nil]", location:)
      case targets
      when Array
        if targets.size == 1 && targets.first !~ /^\*/
          if value.is_a?(Steadfast::P::ArrayNode) && value.elements.size == 1
            return make_lvar_write(targets.first, value.elements.first, location:)
          end
          targets = targets + ['_']
        end
        Steadfast.rewrite(node, node => {
          lefts: targets.map { __make_target_node__(it, location:) },
          value:
        })
      when Steadfast::P::ParametersNode
        # if value.is_a?(Steadfast::P::Array) && value.elements.size == 1
        #   return make_lvar_write(targets.first, value.elements.first, location:)
        # end

        lefts, rest, rights = __make_multi_write_target_nodes_from_parameters_node__(targets)
        if (lefts.size == 1) && !rest && rights.empty?
          return make_lvar_write(lefts.first, value.elements.first, location:)
        end
        
        Steadfast.rewrite(node, node => { lefts:, rest:, rights:, value: })
      else
        raise ArgumentError, "Bad left given"
      end
    end

    private

    # Makes a multi write target node from the given name.
    #
    # @param name [String, Symbol]
    # @param location [Steadfast::P::Node, Steadfast::P::Location]
    # @return [Steadfast::P::MultiWriteNode]
    def __make_target_node__(name, location:)
      node = Steadfast.make_node("#{name}, _ = [nil]", location:)      
      node.lefts[0] || node.rest
    end

    # Extracts multi write lefts, rest, rights targets from a ParametersNode.
    #
    # @param node [Steadfast::P::ParametersNode]
    # @return [Array<Steadfast::P::Node>]
    def __make_multi_write_target_nodes_from_parameters_node__(node)
      if node.optionals && !node.optionals.empty?
        raise Steadfast::Error, "Can't convert ParametersNode with optionals"
      end
      
      lefts = node.requireds
      rest = node.rest
      rights = node.posts
      [lefts, rest, rights]
    end

    def __make_hash_symbol_key__(name, location:)
      n = Steadfast.make_node("{ #{name.to_s.inspect}: 1 }", location:)
      n.elements[0].key
    end

    # Returns the source location information (filename, line) for the given
    # location.
    #
    # @param location [Steadfast::P::Node, P::Location]
    # @return [Array] [filename, lineno]
    def __make_get_source_location__(location)
      filename = location.send(:source).__filename__ || raise('No filename set')
      lineno = location.start_line
      [filename, lineno]
    end
  end
end
