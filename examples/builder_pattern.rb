# frozen_string_literal

require 'bundler/inline'

gemfile do
  source 'https://gem.coop'
  gem 'steadfast', path: '..'
  gem 'syntax_tree'
end

class RequestBuilder
  def initialize
    @method = :get
    @path = "/"
    @headers = {}
    @query = {}
    @body = nil
  end

  def method(verb = nil)
    verb ? @method = verb.to_sym : @method
  end

  def path(value = nil)
    value ? @path = value : @path
  end

  def headers(hash = nil)
    hash ? @headers.merge!(hash) : @headers
  end

  def query(hash = nil)
    hash ? @query.merge!(hash) : @query
  end

  def body(content = nil, &block)
    return @body if content.nil? && !block

    if block
      payload = PayloadBuilder.new
      payload.instance_eval(&block)
      @body = payload.build
    else
      @body = content
    end
  end

  def build
    {
      method: @method,
      path: @path,
      headers: @headers,
      query: @query,
      body: @body
    }
  end
end

class PayloadBuilder
  def initialize
    @data = {}
  end

  def field(key, value)
    @data[key.to_sym] = value
  end

  def build
    @data
  end
end

def http_request(&block)
  builder = RequestBuilder.new
  builder.instance_eval(&block)
  builder.build
end

# Usage example
token = "sec_live_98765"

req = http_request do
  method :post
  path "/v1/orders"
  headers "Authorization" => "Bearer #{token}", "Content-Type" => "application/json"
  query locale: "fr-FR"

  body do
    field :sku, "BOOK-42"
    field :quantity, 2
  end
end
puts "Classic builder pattern:"
p req

def steadfast_http_request(&block)
  body = Steadfast.to_ast(block).block.body
  commands = Steadfast.find_all(body) { it in Steadfast::P::CallNode(receiver: nil) }
  kvs = commands.each_with_object({}) { |n, h|
    args = n.arguments&.arguments
    case n.name
    when :method, :path, :headers, :query
      arg = n.arguments.arguments[0]
      arg = Steadfast.make_hash(arg) if arg.is_a?(Steadfast::P::KeywordHashNode)
      h[n.name] = arg
    when :body
      h[:body] = steadfast_body_expr(n.block)
    end
  }
  ast = Steadfast.make_hash(kvs)
  Steadfast.eval_ast(ast, binding: block.binding, translate_backtrace: true)
end

def steadfast_body_expr(block_node)
  statements = Steadfast.find(block_node) { it in Steadfast::P::StatementsNode }
  field_calls = Steadfast.find_all(statements) { it in Steadfast::P::CallNode(receiver: nil, name: :field) }
  kvs = field_calls.each_with_object({}) { |n, h|
    args = n.arguments.arguments
    h[args[0]] = args[1]
  }
  Steadfast.make_hash(kvs, location: block_node)
end

req = steadfast_http_request do
  method :post
  path "/v1/orders"
  headers "Authorization" => "Bearer #{token}", "Content-Type" => "application/json"
  query locale: "fr-FR"

  body do
    field :sku, "BOOK-42"
    field :quantity, 2
  end
end
puts "AST Rewriting:"
p req
