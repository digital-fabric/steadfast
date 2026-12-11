# frozen_string_literal: true

module Steadfast
  module Inline
    # Returns the inlined body of the given target, with all its local variables
    # renamed with the given prefix, and assigned the values in the given call
    # site.
    # 
    # @param call_site [Steadfast::P::CallNode]
    # @param target [Steadfast::P::LambdaNode, Steadfast::P::DefNode]
    # @param lvar_prefix [String, Symbol]
    # @return [Steadfast::P::Node]
    def inline_call_node(call_site, target, lvar_prefix:)
      target = __inline_rewrite_block_argument__(call_site, target, lvar_prefix:)

      Steadfast.quote(binding) {
        (
          unquote(__inline_assign_target_args__(call_site, target, lvar_prefix:))
          unquote(__inline_rewrite_target_body__(target, lvar_prefix:))
        )
      }
    end

    private

    # Generates local variable assignments for both positional and keyword arguments.
    #
    # @param call_site [Steadfast::P::CallNode]
    # @param target [Steadfast::P::LambdaNode, Steadfast::P::DefNode]
    # @param lvar_prefix [String, Symbol]
    # @return [Steadfast::P::Node]
    def __inline_assign_target_args__(call_site, target, lvar_prefix:)
      args_pos, args_kw = __inline_extract_args__(call_site)
      params_pos, params_kw = __inline_extract_params__(target)

      Steadfast.quote(binding) {
        unquote(__inline_rewrite_args_pos__(call_site, args_pos, params_pos, lvar_prefix:))
        unquote(__inline_rewrite_args_kw__(call_site, args_kw, params_kw, lvar_prefix:))
      }
    end

    # Extracts the arguments from the call site, separating them into positional
    # arguments and the keyword arguments.
    #
    # @param call_site [Steadfast::P::CallNode]
    # @return [Array<Array<Steadfast::P::Node>>]
    def __inline_extract_args__(call_site)
      pargs = []
      kwargs = []

      call_site.arguments&.arguments&.each { |n|
        case n
        in P::SplatNode
          pargs << n
        in P::KeywordHashNode
          kwargs << n
        else
          pargs << n
        end
      }
      [pargs, kwargs]
    end

    # Extracts the parameters from the target node, separating them into positional
    # parameters and the keyword parameters.
    #
    # @param call_site [Steadfast::P::LambdaNode, Steadfast::P::DefNode]
    # @return [Array<Array<Steadfast::P::Node>>]
    def __inline_extract_params__(target)
      params = target.find { it in Steadfast::P::ParametersNode }
      return [[], []] if !params

      pparams = []
      kwparams = []
      pparams.concat(params.requireds)
      pparams.concat(params.optionals)
      pparams << params.rest if params.rest
      pparams.concat(params.posts)

      kwparams.concat(params.keywords)
      kwparams << params.keyword_rest if params.keyword_rest

      [pparams, kwparams]
    end

    # Returns a multi write node for positional arguments.
    #
    # @param call_site [Steadfast::P::CallNode]
    # @param args_pos [Array<Steadfast::P::Node>]
    # @param params_pos [Array<Steadfast::P::Node>]
    # @param lvar_prefix [String, Symbol]
    # @return [Steadfast::P::Node]
    def __inline_rewrite_args_pos__(call_site, args_pos, params_pos, lvar_prefix:)
      return :__nop__ if args_pos.empty? && params_pos.empty?

      Steadfast.make_multi_write(
        params_pos.map { __inline_rename_param__(it, lvar_prefix:) },
        Steadfast.make_array(args_pos, location: call_site),
        location: call_site
      )
    end

    # Returns a renamed parameter name.
    #
    # @param node [Steadfast::P::Node>]
    # @param lvar_prefix [String, Symbol]
    # @return [String]
    def __inline_rename_param__(node, lvar_prefix:)
      case node
      when Steadfast::P::RequiredParameterNode, Steadfast::P::RequiredKeywordParameterNode
        "#{lvar_prefix}#{node.name}"
      when Steadfast::P::RestParameterNode
        "*#{lvar_prefix}#{node.name}"
      when Steadfast::P::OptionalParameterNode
        raise Steadfast::Error, "Can't inline a method call whose target has optional parameters"
      else
        raise NotImplementedError
      end
    end

    # Returns a match predicate for assigning keyword arguments to renamed
    # parameters.
    #
    # @param call_site [Steadfast::P::CallNode]
    # @param args_kw [Array<Steadfast::P::Node>]
    # @param params_kw [Array<Steadfast::P::Node>]
    # @param lvar_prefix [String]
    # @return [Steadfast::P::Node]
    def __inline_rewrite_args_kw__(call_site, args_kw, params_kw, lvar_prefix:)
      return :__nop__ if args_kw.empty? && params_kw.empty?

      value = Steadfast.make_hash(args_kw.first, location: call_site)
      rest = params_kw.last.is_a?(Steadfast::P::KeywordRestParameterNode) ?
        "#{lvar_prefix}#{params_kw.last.name}" : nil
      mapping = params_kw.each_with_object({}) { |n, h|
        next if n.is_a?(Steadfast::P::KeywordRestParameterNode)
      
        h[n.name] = __inline_rename_param__(n, lvar_prefix:)
      }
      Steadfast.make_match_predicate(value, mapping, rest, location: call_site)
    end

    # Rewrites the inline target AST, renaming local variable reads and
    # writes by prefixing them with the given prefix.
    #
    # @param target [Steadfast::P::Node]
    # @param lvar_prefix [String]
    # @return [Steadfast::P::Node]
    def __inline_rewrite_target_body__(target, lvar_prefix:)
      body = target.body
      if body.is_a?(Steadfast::P::BeginNode) && body.begin_keyword_loc.nil?
        # fix missing begin loc
        n2 = Steadfast.make_node('begin; end', location: body)
        body = body.copy(begin_keyword_loc: n2.begin_keyword_loc)
      end

      Steadfast.rewrite(body) { |n, &b|
        case n
        in P::LocalVariableWriteNode
          name = :"#{lvar_prefix}#{n.name}"
          n2 = Steadfast.make_node("#{name} = 1", lvars: [name], location: n)
          Steadfast.rewrite(n2, n2 => { value: Steadfast.rewrite(n.value, &b) })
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

    # Rewrites the call site block by inlining it into the inline target.
    #
    # @param call_site [Steadfast::P::CallNode]
    # @param target [Steadfast::P::Node]
    # @param lvar_prefix [String]
    # @return [Steadfast::P::Node]
    def __inline_rewrite_block_argument__(call_site, target, lvar_prefix:)
      block = call_site.block
      return target if !block

      block_parameter_node = target.find { it in Steadfast::P::BlockParameterNode }
      return target if !block_parameter_node

      # pp target
      block_param = block_parameter_node.name

      Steadfast.rewrite(target) { |n|
        case n
        in Steadfast::P::CallNode(
          receiver: Steadfast::P::LocalVariableReadNode(name: block_param),
          name: :call
        )
          lvar_prefix = "#{lvar_prefix}b_"
          Steadfast.quote(binding) {
            unquote(__inline_assign_target_args__(n, block, lvar_prefix: ''))
            unquote(__inline_rewrite_target_body__(block, lvar_prefix: ''))
          }
        else
          n
        end
      }
    end
  end
end
