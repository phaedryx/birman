# frozen_string_literal: true

module Birman
  # What a parse made with trivia: true skipped: every run of input the
  # grammar's ignore rule matched (after literals and lexemes, at the
  # start, or wherever a rule calls it), and every match of a rule named
  # with the grammar's `trivia` setting. Spans, in input order; runs that
  # touch are one, and a recovered parse's ErrorNodes keep the runs
  # inside them (that text is the error's).
  # [class.Trivia]
  # purpose = "The runs of input a parse skipped, with spans"
  # methods = [
  #   "each, to_a, size and the rest of Enumerable: Birman::Span runs, in input order",
  #   "before(x) -> Span | nil: the run ending where x (a node, Spanned or Span) starts",
  #   "after(x) -> Span | nil: the run starting where x ends"
  # ]
  class Trivia
    include Enumerable

    def initialize(runs)
      @runs = runs.freeze
    end

    def each(&) = block_given? ? (@runs.each(&) && self) : @runs.each
    def to_a = @runs.dup
    def size = @runs.size

    # The run that ends where x starts, with nothing but whitespace
    # between, or nil.
    def before(x)
      span = span_of(x)
      i = @runs.bsearch_index { _1.byte_to > span.byte_from }
      run = i ? (@runs[i - 1] if i.positive?) : @runs.last
      run if run && blank?(span.input, run.byte_to, span.byte_from)
    end

    # The run that starts where x ends, past any whitespace x's span
    # left out (a span ends at its last token's last non-space).
    def after(x)
      span = span_of(x)
      run = @runs.bsearch { _1.byte_from >= span.byte_to }
      run if run && blank?(span.input, span.byte_to, run.byte_from)
    end

    def inspect = "#<Birman::Trivia [#{map { "#{_1.line}:#{_1.column} #{_1.text.inspect}" }.join(", ")}]>"

    private

    def span_of(x) = x.is_a?(Span) ? x : x.span

    def blank?(input, from, to) = input.byteslice(from, to - from).strip.empty?
  end

  # The Context of a parse made with trivia: true (see TriviaContext).
  # Each non-empty match of a trivia rule (the ignore rule and those the
  # grammar's `trivia` setting names) is logged as a Span. The log is the
  # one recovered errors go in (see Context#record), so a run is dropped
  # with the match that made it when that's backtracked over, carried in
  # memo entries and replayed with them, and kept from a left-recursive
  # rule's best round only, exactly as errors are. What reads the log as
  # errors sees only the ErrorNodes.
  module TriviaLog
    # trivia_rules: the names whose matches are trivia.
    def initialize(input, grammar, ignore_rule, left_recursion, from, trivia_rules) # rubocop:disable Metrics/ParameterLists
      super(input, grammar, ignore_rule, left_recursion, from)
      @trivia_rules = trivia_rules
      @error_marks = [] # where each ErrorNode is in the log
    end

    def memoize(name, pos, &)
      entry = super
      if (r = entry[0]) && r.pos > pos && @trivia_rules.include?(grammar.__rule_of(name))
        (@recovered ||= []) << Span.new(input, pos, r.pos)
        @log_mark += 1
      end
      entry
    end

    # The spacing between the end of the node's span and where the parse
    # picked up (a span ends before trailing whitespace) is a run: the
    # recover skipped it, and nothing else lists it.
    def record(node, to = nil)
      @error_marks << @log_mark
      super
      from = node.span.byte_to
      return unless to && to > from

      @recovered << Span.new(input, from, to)
      @log_mark += 1
    end

    def replay(errors)
      errors.each_with_index { |e, i| @error_marks << (@log_mark + i) unless e.is_a?(Span) }
      super
    end

    def rollback(mark)
      @error_marks.pop while (last = @error_marks.last) && last >= mark
      super
    end

    def recovered_since?(mark) = (last = @error_marks.last) ? last >= mark : false

    def recovered = @recovered&.grep_v(Span)

    # Call once, after the parse: the log's runs, in order, cut where
    # they overlap an ErrorNode's span, and merged where they touch.
    def trivia
      log = @recovered || []
      errors = log.grep_v(Span).map(&:span)
      runs = log.grep(Span).filter_map { |run| errors.reduce(run) { |r, e| r && outside(r, e) } }
      Trivia.new(merged(runs.sort_by(&:byte_from)))
    end

    private

    # Context#with_errors, taking the entries out of the log rather than
    # slicing them: a slice shares the log's buffer, so the next push or
    # pop copies all of it, and with a run logged after every token that
    # made a parse quadratic.
    def with_errors(entry, mark)
      entry << @recovered.slice!(mark..).freeze
      rollback(mark)
      entry
    end

    # The part of run after error (or before it), or nil if error covers
    # it. A run reaching into an error's span from both sides can't
    # happen: the span starts where the recover did, past any run before.
    def outside(run, error)
      return run if run.byte_to <= error.byte_from || run.byte_from >= error.byte_to
      return if run.byte_to <= error.byte_to

      Span.new(input, [run.byte_from, error.byte_to].max, run.byte_to)
    end

    def merged(runs)
      runs.each_with_object([]) do |run, out|
        last = out.last
        if last && run.byte_from <= last.byte_to
          out[-1] = Span.new(input, last.byte_from, [last.byte_to, run.byte_to].max)
        else
          out << run
        end
      end
    end
  end

  # A parse with trivia: true, chosen once per parse as TracingContext
  # is, so a parse without it runs Context's methods unchanged.
  class TriviaContext < Context
    include TriviaLog
  end

  # trivia: true and trace: true together.
  class TracingTriviaContext < TracingContext
    include TriviaLog
  end

  # trivia: true with captured stacks, and with trace: true as well.
  # Capturing goes outside TriviaLog: its marks carry the stacks' state,
  # and it hands TriviaLog the log's part of them.
  class CapturingTriviaContext < TriviaContext
    include Capturing
  end

  # See CapturingTriviaContext.
  class CapturingTracingTriviaContext < TracingTriviaContext
    include Capturing
  end
end
