# frozen_string_literal: true

# [file]
# purpose = "Named stacks of captured values: push, pop, peek, drop, scoped"
# responsibility = "The stacks' state, the matchers that read and change it, and the Context that carries it"
# dependencies = ["Birman::Context", "Birman::Match"]
# pattern = "A persistent, interned chain of pushes; one packrat memo per state"
module Birman
  # The captured stacks at one point of a parse: a chain of pushes, each
  # naming its stack. Immutable, and interned per parse: pushing the
  # same value onto the same state gives the same object, and popping
  # the top gives back the state it was pushed onto. So a state is its
  # own identity, and carries the packrat memo for rules run in it (see
  # Capturing#memoize).
  # [class.Captured]
  # purpose = "The stacks of a capturing parse at one point (see Combinators#push)"
  # methods = ["stack(name) -> frozen Array, bottom first", "top(name)", "push(name, value) -> Captured",
  #            "pop(name) -> Captured | nil"]
  class Captured
    EMPTY = [].freeze

    attr_reader :memo

    def initialize(below = nil, name = nil, value = nil)
      @below = below
      @name = name
      @value = value
      @memo = {}
      @pushed = {}
      @stacks = {}
      @tops = {}
    end

    # The state with value on top of stack name. Values are frozen (a
    # copy if they aren't), as they're shared by every state above.
    def push(name, value)
      value = value.dup.freeze unless value.frozen?
      @pushed[[name, value]] ||= Captured.new(self, name, value)
    end

    # The state without stack name's top, or nil when it's empty. Popping
    # the latest push gives back the state it was made from.
    def pop(name)
      return unless @below
      return @below if @name == name

      @below.pop(name)&.push(@name, @value)
    end

    # The top of stack name, or nil when it's empty. Cached: an ignore
    # rule may ask after every token.
    def top(name)
      return @tops[name] if @tops.key?(name)

      state = self
      state = state.below while state.below && !state.name.equal?(name)
      @tops[name] = state.below && state.value
    end

    # Stack name, bottom first, frozen: [] when empty.
    def stack(name)
      @stacks[name] ||= begin
        values = []
        state = self
        while state.below
          values << state.value if state.name.equal?(name)
          state = state.below
        end
        values.empty? ? EMPTY : values.reverse!.freeze
      end
    end

    protected

    attr_reader :below, :name, :value
  end

  # A rule's match in a capturing parse, with the state it ended in, so a
  # memo hit can restore it.
  class Carried < Match
    attr_reader :state

    def initialize(pos, value, state)
      super(pos, value)
      @state = state
    end
  end

  # What a capturing Context adds to Context (and to TracingContext):
  # the current state, kept per position the way the error log is.
  #
  # - A mark (log_mark) carries the state too, so every matcher that
  #   backtracks over a part also takes back the part's pushes and pops,
  #   and a lookahead leaves none behind.
  # - The memo is the state's own: a rule at a position is computed once
  #   per state, since what it matches can depend on it, and its entry
  #   carries the state it ended in, which a memo hit restores.
  # - A left-recursive rule grows from the state it was called in. A
  #   rule of its cycle called again at that position in another state
  #   changed the stacks before its left-recursive call, which can't
  #   grow, so it raises.
  # - A recover that recovers takes back what the failed match did.
  module Capturing
    Mark = Data.define(:log, :state)

    def initialize(...)
      super
      @growth = {}
      self.state = Captured.new
    end

    attr_reader :state

    def state=(state)
      @state = state
      @memo = state.memo
    end

    # The state, for a matcher that reads or changes it.
    def captured(_matcher) = @state

    def log_mark = Mark.new(@log_mark, @state)

    def rollback(mark)
      return super unless mark.is_a?(Mark)

      self.state = mark.state
      super(mark.log)
    end

    def recovered_since?(mark) = super(mark.is_a?(Mark) ? mark.log : mark)

    def memoize(name, pos, &)
      if (leader = @growing&.[](name)) && (start = @growth[leader]&.[](pos)) && !start.equal?(@state)
        raise ArgumentError, "rule :#{name} changes captured stacks before reaching left-recursive rule " \
                             ":#{leader}, which can't grow from a different state; move the push, pop or drop " \
                             "after the left-recursive call"
      end

      entry = super
      self.state = entry[0].state if entry[0]
      entry
    end

    def recover_failure(pos)
      start = @state
      super.tap { self.state = start unless _1[0] }
    end

    private

    def compute(table, key)
      start = @state
      super { carried(yield, start) }
    end

    def grow(name, table, pos)
      start = @state
      (@growth[name] ||= {})[pos] = start
      super { carried(yield, start) }
    ensure
      @growth[name]&.delete(pos)
    end

    # The rule's entry with the state its match ended in, and the state
    # back to where the rule started, for whatever writes the entry
    # (compute, grow, publish) to write it in that state's memo.
    def carried(entry, start)
      result = entry[0]
      entry[0] = Carried.new(result.pos, result.value, @state) if result
      self.state = start
      entry
    end
  end

  # A Context with captured stacks (see Capturing), chosen per parse when
  # the grammar's rules use them.
  class CapturingContext < Context
    include Capturing
  end

  # See Combinators#push.
  Push = Data.define(:stack, :inner) do
    include Matcher

    def match(ctx, pos)
      state = ctx.captured(self)
      r = inner.match(ctx, pos) or return nil
      ctx.state = state.push(stack, r.value) # state: a lookahead can't have changed it
      r
    end

    def to_ast = [:push, stack, inner.to_ast]
    def capture_key = inner.capture_key
  end

  # pop and peek: the top of the stack as exact text, popped or not.
  module MatchTop
    include Matcher

    def match(ctx, pos)
      state = ctx.captured(self)
      top = state.top(stack) or return nil
      unless top.is_a?(String)
        raise ArgumentError, "#{EBNF.expr(to_ast, EBNF::CHOICE).sub("(", "(:")} matches the text on top of " \
                             ":#{stack}, which must be a String, not #{top.inspect}"
      end

      scanner = ctx.scanner
      scanner.pos = pos
      return ctx.fail_at(pos, top.inspect) unless scanner.match?(top)

      ctx.state = state.pop(stack) if pops?
      Match.new(pos + top.bytesize, top)
    end

    def to_ast = [pops? ? :pop : :peek, stack]
  end

  # See Combinators#pop.
  Pop = Data.define(:stack) do
    include MatchTop

    def pops? = true
  end

  # See Combinators#peek.
  Peek = Data.define(:stack) do
    include MatchTop

    def pops? = false
  end

  # See Combinators#drop.
  Drop = Data.define(:stack) do
    include Matcher

    def match(ctx, pos)
      state = ctx.captured(self).pop(stack) or return nil
      ctx.state = state
      Match.new(pos, nil)
    end

    def to_ast = [:drop, stack]
  end

  # See Matcher#scoped.
  Scoped = Data.define(:inner) do
    include Matcher

    def match(ctx, pos)
      state = ctx.captured(self)
      r = inner.match(ctx, pos) or return nil
      ctx.state = state
      r
    end

    def to_ast = [:scoped, inner.to_ast]
    def capture_key = inner.capture_key
  end
end
