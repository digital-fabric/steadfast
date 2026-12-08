# frozen_string_literal

require 'bundler/inline'

gemfile do
  source 'https://gem.coop'
  gem 'steadfast', path: '..'
  gem 'erb'
end

require 'steadfast'
require 'erb'

template = <<~EOF
  <%
    x = 42
    y = 3
  %>
  (a)(<%= x + y %>)(b)
EOF

scanner = ERB::Compiler::TrimScanner.new(template, true, '%')

statements = []
emit_buffer = +''
state = nil
scanner.scan do |token|
  p token
  case token
  when '<%'
    if !emit_buffer.empty?
      statements << Steadfast.quote {
        _erbout << unquote(emit_buffer)
      }
      emit_buffer.clear
    end
    state = :eval
  when '<%='
    if !emit_buffer.empty?
      statements << Steadfast.quote {
        _erbout << unquote(emit_buffer)
      }
      emit_buffer.clear
    end
    state = :expr
  when ERB::Compiler::PercentLine, '%>'
    state = nil
  else
    case state
    when nil
      emit_buffer << token
    when :eval
      
  end
end 
