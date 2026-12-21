# frozen_string_literal: true

# Seed the RNG so the example produces the same result on every run.
srand(54)

TARGETS    = (-2..2).to_a.map { |x| [x, 2 * x * x + 3 * x - 5] }.to_h
ATOMS      = %w[x 1 2 3 5].freeze
OPS        = %w[+ - *].freeze
MAX_TOKENS = 11 # The target needs 11 tokens: 2 * x * x + 3 * x - 5

def eval_expr(expr, x)
  return nil if expr.empty? || OPS.include?(expr.split.last)

  sandbox = Object.new
  sandbox.instance_variable_set(:@x, x)
  sandbox.instance_eval(expr.gsub("x", "(@x)"))
rescue StandardError
  nil
end

def score_expr(expr)
  val = eval_expr(expr, 0)
  return 0.0 if val.nil? || !val.is_a?(Numeric) || !val.finite?

  total_err = TARGETS.sum do |x, expected|
    actual = eval_expr(expr, x)
    return 0.0 if actual.nil? || !actual.is_a?(Numeric) || !actual.finite?

    (actual - expected).abs.to_f
  end

  1.0 / (1.0 + total_err)
end

class ExprNode
  attr_accessor :tokens, :parent, :children, :untried, :reward, :visits

  def initialize(tokens, parent: nil)
    @tokens = tokens
    p tokens
    @parent = parent
    @children = []
    @untried = next_tokens(tokens).shuffle
    @reward = 0.0
    @visits = 0
  end

  def expr = @tokens.join(" ")

  def terminal? = @tokens.length >= MAX_TOKENS

  def best_child(c = 1.2)
    @children.max_by do |child|
      (child.reward / child.visits) + c * Math.sqrt(Math.log(@visits) / child.visits)
    end
  end

  private

  def next_tokens(tokens)
    return ATOMS if tokens.empty? || OPS.include?(tokens.last)

    OPS
  end
end

def search_expressions(iterations: 2500)
  root = ExprNode.new([])
  best_expr = nil
  best_score = -1.0

  iterations.times do
    node = root

    # Selection: descend through fully expanded nodes until we find a node
    # that is terminal or still has untried moves.
    until node.terminal? || !node.untried.empty?
      node = node.best_child
    end

    # Expansion: add one child for an untried move.
    unless node.terminal?
      tok = node.untried.pop
      child = ExprNode.new(node.tokens + [tok], parent: node)
      node.children << child
      node = child
    end

    # Simulation: play out to the maximum length using legal moves only.
    rollout_tokens = node.tokens.dup
    while rollout_tokens.length < MAX_TOKENS
      pool = rollout_tokens.empty? || OPS.include?(rollout_tokens.last) ? ATOMS : OPS
      rollout_tokens << pool.sample
    end

    expr = rollout_tokens.join(" ")
    reward = score_expr(expr)
    if reward > best_score
      best_score = reward
      best_expr = expr
    end

    while node
      node.visits += 1
      node.reward += reward
      node = node.parent
    end
  end

  [best_expr, best_score]
end

expr, score = search_expressions(iterations: 4000)
puts "Best expression: #{expr} (score: #{score.round(4)})"
TARGETS.each { |x, y| puts "  x=#{x}: got=#{eval_expr(expr, x)} expected=#{y}" }
