# frozen_string_literal

require 'bundler/inline'

gemfile do
  source 'https://gem.coop'
  gem 'steadfast', path: '..'
end

require 'steadfast'

# Ideas borrowed from https://www.youtube.com/watch?v=TaazvSJvBaw

def filtering(pred)
  ->(step) {
    ->(result, element) {
      pred.(element) ? step.(result, element) : result
    }
  }
end

def reduce(f, o, v)
  v.each { o = f.(o, it) }
  o
end

def mapping(f)
  ->(step) {
    ->(result, element) {
      step.(result, f.(element))
    }
  }
end

story = %w{the quick brown fox jumps over the lazy dog}
long_word = ->(w) { w.size > 3 }
conj = ->(a, i) { a << i }
upper_case = ->(w) { w.upcase }
comp = ->(a, b) { ->(*args) { a.(b.(*args)) } }
join = ->(s, w) { (s.empty? ? s : (s << ' ')) << w }

puts "\nfiltering(long_word)"
p reduce(filtering(long_word).(conj), [], story)

puts "\nmapping(upper_case)"
p reduce(mapping(upper_case).(conj), [], story)

puts "\nfiltering(long_word), mapping(upper_case)"
p reduce(comp.(filtering(long_word), mapping(upper_case)).(conj), [], story)

puts "\nfiltering(long_word), mapping(upper_case) - join"
p reduce(comp.(filtering(long_word), mapping(upper_case)).(join), +'', story)

puts "\nexplicit transducer composition"
t = ->(*args) { filtering(long_word).(mapping(upper_case).(*args)) }
ts = filtering(long_word).(mapping(upper_case).(conj))
# p reduce(t.(conj), [], story)
p reduce(ts, [], story)

# So in order for transudcer composition to work we need to supply a reduce
# function (conj) to the last transducer function (mapping(upper_case). To
# recap:
# 
# transducer.(tf) -> tf
# transducer.(tf).(rf) -> rf
#
# So the transduccer takes a transducer function and returns a transducer
# function. A transducer function takes a reduce function and returns a reduce
# function. Taking the following:
filtering(long_word).(mapping(upper_case).(conj))

# apply filtering(long_word), mapping(upper_case), conj
ast = Steadfast.quote { filtering(long_word).(mapping(upper_case).(conj)) }
ast1 = Steadfast.apply(
  filtering: Steadfast.to_ast(method(:filtering)),
  mapping: Steadfast.to_ast(method(:mapping)),
  conj:
)

->(step) { # filtering(long_word)
  ->(result, element) {
    long_word.(element) ? step.(result, element) : result
  }
}.(
  ->(step) { #mpping(upper_case)
    ->(result, element) {
      step.(result, upper_case.(element))
    }
  }.(
    ->(a, i) { a << i } #conj
  )
)

# beta-reduce IIFE (Immediately Invoked Function Expression)
(
  n = Steadfast.find(ast1) { n in CallNode(receiver: LambdaNode, name: :call)}
  ast2 = Steadfast.reduce(ast1) # reduce all
  ast2 = Steadfast.reduce(ast1, n) # reduce a single node
)
->(result, element) {
  long_word.(element) ?
    ->(step) { #mpping(upper_case) inlined
      ->(result, element) {
        step.(result, upper_case.(element))
      }
    }.(
      ->(a, i) { a << i } #conj
    ).(result, element)
    :
    result
}

# beta-reduce
(
  n = Steadfast.find(ast2) { n in CallNode(receiver: LambdaNode, name: :call)}
  ast3 = Steadfast.reduce(ast2, n)
)

->(result, element) {
  long_word.(element) ?
    ->(result, element) {
      (->(a, i) { a << i }).(result, upper_case.(element))
    }.(result, element)
    :
    result
}

# beta-reduce
(
  n = Steadfast.find(ast3) { n in CallNode(receiver: LambdaNode, name: :call)}
  ast4 = Steadfast.reduce(ast3, n)
)

->(result, element) {
  long_word.(element) ?
    (->(a, i) { a << i }).(result, upper_case.(element))
    :
    result
}

# beta-reduce
(
  n = Steadfast.find(ast4) { n in CallNode(receiver: LambdaNode, name: :call)}
  ast5 = Steadfast.reduce(ast5, n)
)

->(result, element) {
  long_word.(element) ? result << upper_case.(element) : result
}

# apply long_word, upper_case
(
  ast6 = Steadfast.apply(
    ast5,
    long_word: ->(s) { s.size > 3 },
    upper_case: ->(s) { s.upper_case }
  )
)

->(result, element) {
  element.size > 3 ? result << element.upcase : result
}

# So finally we get a reduce function. Let's use it:
reduce(->(result, element) {
  element.size > 3 ? result << element.upcase : result
}, [], story)

# inlined:
o = [] # reduce(...)
story.each {
  o = ->(result, element) {
    element.size > 3 ? result << element.upcase : result
  }.(o, it)
}
o

# apply
o = [] # reduce(...)
story.each {
  o = it.size > 3 ? o << it.upcase : o
}
o

