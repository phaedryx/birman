# frozen_string_literal: true

module Birman
  class Trace
    # Wraps a matcher of a traced parse so the TracingContext records a
    # frame for it. Only TracingContext runs these: Grammar#__traced_matcher_for
    # builds them, apart from the matchers an untraced parse runs.
    # description is worked out once, when the tree is instrumented.
    Probe = Data.define(:inner, :kind, :description) do
      include Matcher

      def match(ctx, pos) = ctx.probe(self, pos) { inner.match(ctx, pos) }
      def to_ast = inner.to_ast
      def capture_key = inner.capture_key
    end

    # Rebuilds a rule's matcher tree with a Probe around every node a
    # trace shows.
    module Instrument
      module_function

      # Wrappers that only change the value: their inner matcher takes
      # their place in the trace.
      TRANSPARENT = [Named, Const, Map, Send, Action, To, Text, SpannedMatcher, Lexeme].freeze

      # Matchers with parts, and the kind of node each is. Anything not
      # here or in TRANSPARENT is a leaf, its insides not instrumented:
      # Captures reads its Pat when built, Upto finds a bare Str or Pat
      # its own faster way, and a custom matcher's insides are its own.
      KINDS = { Choice => :choice, Seq => :seq, Pick => :seq, Rep => :rep, SepBy => :sep_by,
                Operators => :operators, Maybe => :maybe, Label => :label, Check => :check,
                Quiet => :quiet, Not => :not, And => :and, Both => :both, Recover => :recover,
                Push => :push, Scoped => :scoped }.freeze

      # With fold, a rule's body that is a seq or a choice (seen through
      # transparent wrappers) gets no node: its parts or alternatives are
      # the rule's own children.
      def call(matcher, fold: false)
        return matcher if matcher.is_a?(Ref) # recorded by TracingContext#memoize
        return rebuild(matcher, fold) if TRANSPARENT.include?(matcher.class)

        kind = KINDS[matcher.class]
        return Probe.new(matcher, :leaf, describe(matcher)) unless kind

        inner = kind == :recover ? recovering(matcher) : rebuild(matcher, false)
        return inner if fold && %i[choice seq].include?(kind)

        Probe.new(inner, kind, kind == :recover ? "recover" : describe(matcher))
      end

      # A recover with only what it recovers from instrumented: its sync
      # point is searched for as upto does, with no attempts shown.
      def recovering(matcher) = matcher.with(inner: call(matcher.inner))

      # matcher with every matcher among its members instrumented.
      def rebuild(matcher, fold)
        changes = matcher.to_h.filter_map do |key, value|
          case value
          when Matcher then [key, call(value, fold:)]
          when Array then [key, value.map { member(_1) }]
          end
        end
        matcher.with(**changes.to_h)
      end

      def member(value)
        case value
        when Matcher then call(value)
        when Operators::Entry then value.with(matcher: entry(value))
        else value
        end
      end

      # Operators drops what a prefix operator expected, as if it were
      # quiet (see Operators#prefix_at), so its trace is under a quiet node.
      def entry(entry)
        matcher = call(entry.matcher)
        entry.fixity == :prefix ? Probe.new(matcher, :quiet, "quiet") : matcher
      end

      # The text a node is shown as: its EBNF, but sep_by and operators
      # as written, since their EBNF is long, and label, check and quiet
      # as themselves, and push as its stack.
      def describe(matcher) # rubocop:disable Metrics
        case matcher
        when SepBy
          args = [matcher.item, matcher.sep].map { ebnf(_1) }
          args << "trailing: true" if matcher.trailing
          "#{matcher.min.zero? ? "sep_by" : "sep_by1"}(#{args.join(", ")})"
        when Operators then "operators(#{ebnf(matcher.operand)})"
        # These get a node of their own over their inner matcher's,
        # so they're shown as what they add to it.
        when Label then "label #{matcher.name.inspect}"
        when Check then "check :#{matcher.method_name}"
        when Quiet then "quiet"
        when Push then "push :#{matcher.stack}"
        when Scoped then "scoped"
        else ebnf(matcher)
        end
      end

      # A custom matcher may have no to_ast, or one EBNF can't read; it's
      # shown by its class then. to_ast's own errors still raise, as they
      # do untraced (the left-recursion analysis calls it); only EBNF's,
      # which run just for the trace, are caught.
      def ebnf(matcher)
        return matcher.class.name || matcher.class.inspect unless matcher.respond_to?(:to_ast)

        ast = matcher.to_ast
        begin
          EBNF.expr(ast, EBNF::CHOICE)
        rescue NoMatchingPatternError, NoMethodError, TypeError
          matcher.class.name || matcher.class.inspect
        end
      end
    end
  end
end
