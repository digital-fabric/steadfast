# frozen_string_literal

require 'bundler/inline'

gemfile do
  source 'https://gem.coop'
  gem 'steadfast', path: '..'
  gem 'erb'
  gem 'prism'
end

require 'steadfast'
require 'erb'

P = Steadfast::P

def rewrite_template_ast(ast)
  html_buffer = +''
  ast2 = Steadfast.rewrite(ast) do |n, &b|
    if n in P::StatementsNode
      rewrite_template_statements(html_buffer, n, b, outer_body: n == ast.body)
    else
      n
    end
  end
  rewrite_template_params(ast2)
end

def rewrite_template_statements(html_buffer, node, rewrite_block, outer_body:)
  statements = []
  node.body.each { |n|
    if n in P::CallNode(receiver: nil)
      emit_html_tag(html_buffer, statements, n, rewrite_block)
    else
      flush_html_buffer(statements, html_buffer)
      n2 = Steadfast.rewrite(n, &rewrite_block)
      statements << n2
    end
  }
  flush_html_buffer(statements, html_buffer)
  statements << Steadfast.quote { __buffer__ } if outer_body
  
  Steadfast.make_statements(statements)
end

def emit_html_tag(html_buffer, statements, node, rewrite_block)
  tag = node.name
  html_buffer << "<#{tag}>"
  if node.block
    statements << rewrite_template_statements(html_buffer, node.block.body, rewrite_block, outer_body: false)
  elsif node.arguments && node.arguments.arguments.size == 1
    arg = node.arguments.arguments[0]
    if is_literal_value?(arg)
      html_buffer << ERB::Escape.html_escape(Steadfast.eval_ast(arg))
    else
      flush_html_buffer(statements, html_buffer)
      statements << Steadfast.quote(binding) {
        __buffer__ << ERB::Escape.html_escape(unquote(arg))
      }
    end
  end
  html_buffer << "</#{tag}>"
end

def flush_html_buffer(statements, html_buffer)
  return if html_buffer.empty?

  statements << Steadfast.quote(binding) {
    __buffer__ << unquote(html_buffer)
  }
  html_buffer.clear
end

def is_literal_value?(node)
  case node
  when P::StringNode, P::SymbolNode, P::IntegerNode, P::FloatNode
    true
  else
    false
  end
end

def rewrite_template_params(ast)
  lambda_ast = Steadfast.make_node('->(__buffer__) {}', location: ast)
  lambda_params = lambda_ast.parameters.parameters
  if ast.parameters
    buffer_param = lambda_params.requireds[0]
    Steadfast.rewrite(ast, ast.parameters.parameters => { requireds: [buffer_param, *ast.parameters.parameters.requireds] })
  else
    ast.copy(parameters: lambda_ast.parameters)
  end
end

template = ->(x) {
  div {
    p 'Hi'
    p {
      if x.is_a?(Integer)
        span "x: "
        span x
      else
        span "x: "
        span x.inspect
      end
    }
    p 'Bye'
  }
}

ast = Steadfast.to_ast(template)
ast2 = rewrite_template_ast(ast)
puts '*' * 40
puts Steadfast.to_source(ast2)
puts
compiled = Steadfast.eval_ast(ast2, translate_backtrace: true)

puts '*' * 40
puts compiled.(+'', 42)
puts
puts compiled.(+'', "abc")
