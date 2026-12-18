# frozen_string_literal: true

# [file]
# purpose = "What a parse returns"
# responsibility = "Success and Failure values, and the ParseError that parse! raises"
# pattern = "Result objects (Data), pattern-matchable"
module Birman
  # Internal: one matcher succeeded, ending at `pos` with `value`. A
  # plain class rather than Data: one is made for every successful
  # match, and Data.new allocates a keyword Hash each time.
  class Match
    attr_reader :pos, :value

    def initialize(pos, value)
      @pos = pos
      @value = value
    end
  end

  # Returned by Grammar#parse when the input parsed: all of it, or with
  # consume: false, a prefix of it.
  #
  # pos is where the match ended, as a character offset: where its last
  # token ended, before any spacing the grammar ignored after it (where
  # the root node's span ends). Like a node's span, it isn't a member,
  # so equality, inspect and `in Success(value)` leave it out. A Success
  # built by hand has none.
  # [class.Success]
  # purpose = "The input parsed (all of it, or a prefix with consume: false)"
  # fields = ["value: whatever the root rule produced"]
  # methods = ["pos -> Integer | nil (character offset where the match ended, before trailing ignored spacing)"]
  # usage = "case grammar.parse(input) in Birman::Success(value) then ..."
  Success = Data.define(:value) do
    # input and byte_pos: where the match ended, for pos, which converts
    # to characters only when asked. Set before super, which freezes it.
    def initialize(value:, input: nil, byte_pos: nil, trace: nil, trivia: nil)
      @input = input
      @byte_pos = byte_pos
      @trace = trace
      @trivia = trivia
      super(value:)
      trace&.__finish(self)
    end

    def pos = @input && Birman.char_offset(@input, @byte_pos)

    # The Trace of a parse made with trace: true, else nil. Not a member,
    # so == and inspect leave it out, and Marshal drops it.
    attr_reader :trace

    # The Trivia of a parse made with trivia: true, else nil. Like
    # trace, not a member, and Marshal drops it.
    attr_reader :trivia

    # Data's own Marshal support would set the ivars after freezing.
    def marshal_dump = [value, @input, @byte_pos]
    def marshal_load(fields) = initialize(value: fields[0], input: fields[1], byte_pos: fields[2])

    def success? = true
    def failure? = false
    def value!(_formatter = nil) = value
  end

  # Returned by Grammar#parse when it didn't. Pure data: rendering it
  # as text is the ErrorFormatter's job.
  #
  # committed: true when a match after a commit (>) failed, meaning the
  # parser knew exactly which construct it was in and stopped there.
  #
  # reason: set when the failure isn't about what was expected, such as
  # input nested too deeply for Ruby's stack.
  #
  # Failure.at(span, reason) is one for a check made after parsing, on
  # the AST: it points at a node's span, committed, with no expected
  # list, so the message reads "line L, column C: reason".
  #
  # A parse made with recover can fail yet carry on: errors lists every
  # Failure it recovered from, in input order, and value is what the
  # grammar built around them. The Failure itself then reads as the
  # first of those errors. Neither is a member, so equality, inspect and
  # pattern matching leave them out. Without recovery, errors is just
  # [self] and value is nil.
  # [class.Failure]
  # purpose = "The input didn't parse"
  # fields = [
  # "input: String",
  # "pos: Integer (character offset of the furthest failure)",
  # "expected: Array of String (what would have matched there)",
  # "committed: Boolean (failed after a commit)",
  # "reason: String | nil (set when it isn't about expectations, e.g. nesting too deep)"
  # ]
  # methods = [
  # "Failure.at(span, reason) -> Failure at span's start (for checks after parsing)",
  # "Failure.recovered(errors, value:) -> Failure reading as the first error, listing all of them",
  # "errors -> Array of Failure (every error found; [self] without recovery)",
  # "value -> what the grammar built around the errors, or nil",
  # "line", "column", "found", "message(formatter)", "value!(formatter) -> raises ParseError"
  # ]
  Failure = Data.define(:input, :pos, :expected, :committed, :reason) do
    def self.at(span, reason) = new(input: span.input, pos: span.from, expected: [], committed: true, reason:)

    # errors: sorted by pos (stable), the first one's fields as the
    # Failure's own.
    def self.recovered(errors, value:, trace: nil, trivia: nil)
      sorted = errors.each_with_index.sort_by { |error, i| [error.pos, i] }.map(&:first)
      first = sorted.first
      new(input: first.input, pos: first.pos, expected: first.expected, committed: first.committed,
          reason: first.reason, errors: sorted, value:, trace:, trivia:)
    end

    def initialize(input:, pos:, expected:, committed:, reason: nil, trace: nil, errors: nil, value: nil, trivia: nil) # rubocop:disable Metrics/ParameterLists
      @trace = trace
      @trivia = trivia
      @errors = errors
      @value = value
      super(input:, pos:, expected:, committed:, reason:)
      trace&.__finish(self)
    end

    # As Success#trace.
    attr_reader :trace

    # As Success#trivia, for a parse that recovered and built a value;
    # nil on a Failure without one.
    attr_reader :trivia

    # Every error a recovering parse found; just this one otherwise.
    def errors = @errors || [self]

    # What a recovering parse built around its errors, else nil.
    # (Data#with builds from the members alone, dropping errors and
    # value; nothing in Birman calls it.)
    attr_reader :value

    # Data's own Marshal support would set @trace after freezing.
    # errors and value are kept (trace isn't), only when set.
    def marshal_dump
      dump = to_h
      dump[:errors] = @errors if @errors
      dump[:value] = @value unless @value.nil?
      dump
    end

    def marshal_load(fields) = initialize(**fields)

    def success? = false
    def failure? = true
    def value!(formatter = ErrorFormatter.new) = raise ParseError.new(self, formatter)

    def line   = input[0, pos].count("\n") + 1
    def column = pos - (input[0, pos].rindex("\n") || -1)
    def found  = input[pos]&.inspect || "end of input"

    def message(formatter = ErrorFormatter.new) = formatter.call(self)

    # The input can be any size, so only its start is shown.
    def inspect
      shown = input.size > 40 ? "#{input[0, 40]}..." : input
      fields = ["pos=#{pos}", "expected=#{expected.inspect}", "committed=#{committed}"]
      fields << "reason=#{reason.inspect}" if reason
      "#<data Birman::Failure #{fields.join(" ")} input=#{shown.inspect}>"
    end
  end

  # Raised by parse! (and Failure#value!) with the formatted message.
  # [class.ParseError]
  # purpose = "Raised by parse! and Failure#value!"
  # fields = ["failure: Birman::Failure", "message: formatted by the formatter given"]
  class ParseError < StandardError
    attr_reader :failure

    def initialize(failure, formatter = ErrorFormatter.new)
      @failure = failure
      super(formatter.call(failure))
    end
  end

  # Internal: raised when a match after a commit fails. Carries the diagnostics from
  # the moment of failure. Grammar#parse turns it into a Failure.
  class Committed < StandardError
    attr_reader :pos, :expected

    def initialize(pos, expected)
      @pos = pos
      @expected = expected
      super("committed failure at #{pos}")
    end
  end
end
