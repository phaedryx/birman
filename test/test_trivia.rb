# frozen_string_literal: true

require "test_helper"
require "json"
require_relative "support/differential"
require_relative "../examples/json"
require_relative "../examples/leftcalc"
require_relative "../examples/toml"

# parse(input, trivia: true): the runs of input the ignore rule (and the
# grammar's trivia rules) skipped, on the result, beside the tree.
class TestTrivia < Minitest::Test
  include Differential

  # let x = 1   # with comments
  class Lets
    include Birman::Grammar
    include Birman::Rules::Comments
    include Birman::Rules::Numbers
    include Birman::Rules::Identifiers

    Let = node(:name, :value)

    root :program
    ignore :spacing
    keywords "let"

    rule(:program) { let.rep }
    rule(:let)     { seq("let", commit, identifier.as(:name), "=", integer.as(:value)).to(Let) }
  end

  SOURCE = "# header\nlet x = 1 # one\n\n# about y\nlet y = 2\n"

  def texts(result) = result.trivia.map(&:text)

  # Input with the runs taken out, and the runs put back into it.
  def strip(input, trivia)
    out = +""
    at = 0
    trivia.each do |run|
      out << input[at...run.from]
      at = run.to
    end
    out << input[at..]
  end

  def weave(stripped, trivia)
    out = +""
    taken = 0 # characters of stripped used
    at = 0    # where that leaves us in the original
    trivia.each do |run|
      out << stripped[taken, run.from - at] << run.text
      taken += run.from - at
      at = run.to
    end
    out << stripped[taken..]
  end

  # --- what's collected ---

  def test_without_trivia_there_is_none
    assert_nil Lets.parse(SOURCE).trivia
  end

  def test_the_runs_the_ignore_rule_skipped_in_input_order
    result = Lets.parse(SOURCE, trivia: true)
    assert_equal ["# header\n", " ", " ", " ", " # one\n\n# about y\n", " ", " ", " ", "\n"], texts(result)
    assert(result.trivia.all?(Birman::Span))
    assert_equal [0, 9], [result.trivia.first.from, result.trivia.first.to]
  end

  def test_the_result_is_otherwise_unchanged
    plain = Lets.parse(SOURCE)
    with = Lets.parse(SOURCE, trivia: true)
    assert_equal plain, with
    assert_equal plain.inspect, with.inspect
    assert_equal plain.pos, with.pos
    assert_equal plain.value.map(&:span), with.value.map(&:span)
    case with
    in Birman::Success([Lets::Let("x", 1), _]) then pass
    end
    strings = Birman.parse(Birman.seq("a", "b"), "a b", ignore: /\s*/, trivia: true)
    assert_nil Marshal.load(Marshal.dump(strings)).trivia
  end

  def test_parse_bang_and_the_instance_take_it_too
    assert_equal [Lets::Let.new("x", 1), Lets::Let.new("y", 2)], Lets.parse!(SOURCE, trivia: true)
    assert_equal 9, Lets.new.parse(SOURCE, trivia: true).trivia.count
  end

  def test_no_run_for_spacing_that_matched_nothing
    assert_equal [" "], texts(Lets.parse("let x=1", trivia: true))
  end

  def test_inspect_lists_the_runs
    assert_equal '#<Birman::Trivia [1:4 " ", 1:7 " "]>', Lets.parse("let x= 1", trivia: true).trivia.inspect
  end

  # --- finding the comments around a node ---

  def test_before_and_after_a_node
    result = Lets.parse(SOURCE, trivia: true)
    x, y = result.value
    assert_equal "# header\n", result.trivia.before(x).text
    assert_equal " # one\n\n# about y\n", result.trivia.after(x).text
    assert_equal " # one\n\n# about y\n", result.trivia.before(y).text
    assert_equal "\n", result.trivia.after(y).text
  end

  def test_before_and_after_take_a_span_or_spanned_and_may_find_nothing
    g = Class.new(Lets) { rule(:program) { identifier.spanned } }
    result = g.parse("x", trivia: true)
    assert_nil result.trivia.before(result.value)
    assert_nil result.trivia.after(result.value.span)
  end

  # A token taken with raw whitespace on its end: its span is trimmed of
  # it, and the run after it is still found.
  def test_after_looks_past_whitespace_a_span_was_trimmed_of
    g = Class.new(Lets) do
      word = node(:text)
      rule(:program) { seq(word_tok.as(:text)).to(word) }
      lexeme(:word_tok) { match(/\w+ +/) }
    end
    result = g.parse("ab  # c", trivia: true)
    assert_equal "ab", result.value.span.text
    assert_equal "# c", result.trivia.after(result.value).text
  end

  # --- backtracking ---

  # The first alternative's "a" skips the spaces, then fails at "c"; the
  # second takes them as text. They're not trivia.
  def test_a_run_from_an_alternative_that_failed_is_dropped
    g = Class.new(Lets) { rule(:program) { either(seq("a", "b"), seq(str("a"), str("  "), "c")) } }
    result = g.parse("a  c", trivia: true)
    assert_equal ["a", "  ", "c"], result.value
    assert_empty result.trivia.to_a
  end

  def test_a_run_inside_a_lookahead_is_dropped
    g = Class.new(Lets) { rule(:program) { seq(seq("a", "b").present, str("a "), "b") } }
    result = g.parse("a b", trivia: true)
    assert_empty result.trivia.to_a
  end

  # The second alternative gets item from the memo; its run comes too.
  def test_a_memoized_rule_brings_its_runs
    g = Class.new(Lets) do
      rule(:program) { either(seq(item, "!"), seq(item, "?")) }
      rule(:item)    { seq("a", "b") }
    end
    result = g.parse("a b ?", trivia: true)
    assert_equal [" ", " "], texts(result)
  end

  def test_actions_still_run_over_runs
    g = Class.new(Lets) do
      rule(:program) do
        seq(seq("a", "b").map(:size).as(:name), lit("c").means(:c).as(:value)).check(:ok?, "ok").to(Lets::Let)
      end

      private

      def ok?(value) = value == { name: 2, value: :c }
    end
    assert_equal Lets::Let.new(2, :c), g.parse!("a b c", trivia: true)
  end

  def test_left_recursion_keeps_the_runs_of_the_match_it_grew
    result = LeftCalc::Grammar.parse("1 - 2 - 3", root: :sum, trivia: true)
    assert_equal LeftCalc::Grammar.parse("1 - 2 - 3", root: :sum), result
    assert_equal([[1, 2], [3, 4], [5, 6], [7, 8]], result.trivia.map { [_1.from, _1.to] })
  end

  # Comments between the operands of a rule grown over several rounds,
  # through a second left-recursive level: each kept once, in order.
  def test_left_recursion_with_comments_across_rounds
    g = Class.new(Lets) do
      rule(:program) { sum }
      rule(:sum)     { either(seq(sum, "-", product), product) }
      rule(:product) { either(seq(product, "*", integer), integer) }
    end
    input = "1 # a\n- 2 * # b\n3 - 4 # c\n* 5 # d\n"
    result = g.parse(input, trivia: true)
    assert_equal g.parse(input), result
    assert_equal [" # a\n", " ", " ", " # b\n", " ", " ", " # c\n", " ", " # d\n"], texts(result)
    assert_equal input, weave(strip(input, result.trivia), result.trivia)
  end

  # --- the trivia setting ---

  def test_a_trivia_rule_s_matches_count
    g = Class.new(Lets) do
      trivia :gap
      rule(:program) { seq(str("["), gap, "a", "]") }
      rule(:gap)     { match(/\s*/) }
    end
    assert_equal ["\n  ", "\n"], texts(g.parse("[\n  a\n]", trivia: true))
  end

  # The ignore rule's run and a trivia rule's next to it are one run.
  def test_adjacent_runs_are_one
    g = Class.new(Lets) do
      trivia :gap
      rule(:program) { seq("[", gap, "a") }
      rule(:gap)     { match(/\s*/) }
    end
    assert_equal [" \n "], texts(g.parse("[ \n a", trivia: true))
  end

  def test_the_setting_is_inherited_and_cleared_with_nil
    parent = Class.new(Lets) { trivia :gap, :gap2 }
    assert_equal %i[gap gap2], parent.trivia
    assert_equal %i[gap gap2], Class.new(parent).trivia
    assert_empty Class.new(parent) { trivia nil }.trivia
    assert_empty Lets.trivia
  end

  # Each call of a parameterized rule is a rule of its own, named after
  # the call; the setting names the rule, so takes in all of them.
  def test_a_parameterized_trivia_rule_counts_for_every_call
    g = Class.new do
      include Birman::Grammar

      root :list
      trivia :pad
      rule(:list) { seq(/[a-z]+/, pad("-"), /[a-z]+/, pad("*"), /[a-z]+/) }
      rule(:pad) { |by| lit(by).rep(1) }
    end
    result = g.parse("a--b***c", trivia: true)
    assert_predicate result, :success?
    assert_equal ["--", "***"], texts(result)
  end

  def test_runs_inside_a_parameterized_rule
    g = Class.new(Lets) do
      root :pair
      rule(:pair) { seq(wrapped("(", ")"), wrapped("[", "]")) }
      rule(:wrapped) { |open, close| seq(open, integer, close) }
    end
    assert_equal [" ", " # x\n", " "], texts(g.parse("(1 ) # x\n[ 2]", trivia: true))
  end

  def test_an_undefined_trivia_rule_raises_when_collecting
    g = Class.new(Lets) { trivia :nope }
    assert Lets.parse("let x = 1").success?
    error = assert_raises(ArgumentError) { g.parse("let x = 1", trivia: true) }
    assert_equal "undefined trivia rule :nope", error.message
  end

  # --- other options ---

  def test_offset_and_consume_false
    result = Lets.parse("junk  let x = 1  ;", offset: 4, consume: false, trivia: true)
    assert_equal [Lets::Let.new("x", 1)], result.value
    assert_equal 15, result.pos
    assert_equal([[4, 6], [9, 10], [11, 12], [13, 14], [15, 17]], result.trivia.map { [_1.from, _1.to] })
  end

  def test_with_trace
    result = Lets.parse(SOURCE, trivia: true, trace: true)
    assert_equal texts(Lets.parse(SOURCE, trivia: true)), texts(result)
    assert_kind_of Birman::Trace, result.trace
  end

  # Close tags match the open tag's name, kept on a captured stack.
  class Tags
    include Birman::Grammar
    include Birman::Rules::Comments

    root :element
    ignore :spacing

    rule(:element) { either(empty, full) }
    # Pushes and skips as full does, then fails unless "/>" comes next.
    rule(:empty)   { seq("<", push(:tag, name), "/>", drop(:tag)) }
    rule(:full)    { seq("<", push(:tag, name), ">", element.rep, "</", pop(:tag), spacing, ">") }
    lexeme(:name)  { match(/\w+/) }
  end

  def test_with_captured_stacks
    input = "# top\n<a > # in a\n<b /> <c></c > </a >\n"
    [false, true].each do |trace|
      result = Tags.parse(input, trivia: true, trace:)
      assert result.success?, -> { result.message }
      assert_equal Tags.parse(input), result
      assert_equal ["# top\n", " ", " # in a\n", " ", " ", " ", " ", " ", "\n"], texts(result)
      assert_equal input, weave(strip(input, result.trivia), result.trivia)
    end
    assert_equal Tags.parse("<a ></b>"), Tags.parse("<a ></b>", trivia: true)
  end

  # Runs and pushes backtrack together, and recovery keeps its errors.
  def test_with_captured_stacks_backtracking_and_recovering
    g = Class.new(Lets) do
      rule(:program) { seq(only(line.recover(to: ";")), ";").rep }
      rule(:line) do
        either(seq(push(:s, word), "!"), seq(push(:s, str("a")), str("  "), str("b"), pop(:s)),
               seq("let", commit, push(:s, word), "=", pop(:s)))
      end
      lexeme(:word) { match(/\w+/) }
    end
    input = "a  ba; let x = x; let y = z ; a !;"
    result = g.parse(input, trivia: true)
    assert_equal g.parse(input), result
    assert_equal g.parse(input).value, result.value
    assert_equal 1, result.errors.size
    assert_equal([[6, 7], [10, 11], [12, 13], [14, 15], [17, 18], [27, 28], [29, 30], [31, 32]],
                 result.trivia.map { [_1.from, _1.to] })
  end

  def test_birman_parse
    result = Birman.parse(Birman.seq("let", Birman.match(/\w+/)), " let  x", ignore: /\s*/, trivia: true)
    assert_equal [" ", "  "], texts(result)
    assert_equal %w[let x], Birman.parse!(Birman.seq("let", "x"), " let  x", ignore: /\s*/, trivia: true)
  end

  # --- failures and recovery ---

  def test_a_failure_has_none
    assert_nil Lets.parse("let x = ", trivia: true).trivia
  end

  class Script
    include Birman::Grammar
    include Birman::Rules::Comments
    include Birman::Rules::Numbers
    include Birman::Rules::Identifiers

    Let = node(:name, :value)

    ignore :spacing
    root :program
    rule(:program)   { seq(only(statement.recover(to: ";")), ";").rep }
    rule(:statement) { seq("let", commit, identifier.as(:name), "=", integer.as(:value)).to(Let) }
  end

  # What the recover skipped is the error node's, so the runs inside it
  # aren't listed; the spacing its span leaves out before the sync point
  # is. Errors and value are as without trivia.
  def test_a_recovered_failure_has_the_runs_outside_its_error_nodes
    input = "let x = 1; let # c\n = 2 ; let z = 3;"
    plain = Script.parse(input)
    result = Script.parse(input, trivia: true)
    assert_equal plain, result
    assert_equal plain.errors, result.errors
    assert_equal plain.value, result.value
    assert_equal "let # c\n = 2", result.value[1].span.text
    assert_equal [" ", " ", " ", " ", " ", " ", " ", " ", " "], texts(result)
    assert_equal " ", result.trivia.after(result.value[1]).text
    assert(result.trivia.none? { |run| run.from >= 11 && run.to <= 22 })
  end

  # --- generated parsers ---

  def test_generated_parsers_refuse_it
    parser = load(Lets, "TriviaTestLets")
    assert parser.new("let x = 1").parse.success?
    assert_raises(ArgumentError) { parser.new("let x = 1").parse(trivia: true) }
  end

  def test_the_setting_compiles_away
    g = Class.new(Lets) do
      trivia :gap
      rule(:program) { seq(str("["), gap, "a") }
      rule(:gap)     { match(/\s*/) }
    end
    parser = load(g, "TriviaTestGap")
    assert_equal g.parse("[ \n a").value, parser.new("[ \n a").parse.value
  end

  # --- round trips ---

  # JSON.generate writes the tokens of JSON.pretty_generate's output
  # without the whitespace, so the stripped input is the value written
  # back out, and weaving the runs into that gives the input.
  def test_json_round_trip
    data = { "name" => "a b", "list" => [1, 2.5, true, nil, { "k" => [] }], "empty" => {}, "s" => "x\ny" }
    input = "  #{JSON.pretty_generate(data)}\n"
    result = JSONExample::Grammar.parse(input, trivia: true)
    assert_equal data, result.value
    assert_equal JSON.generate(result.value), strip(input, result.trivia)
    assert_equal input, weave(JSON.generate(result.value), result.trivia)
  end

  # Every valid document in the corpus: taking the runs out leaves a
  # document with the same tree, and putting them back gives the input.
  def test_toml_round_trip
    corpus = File.expand_path("toml-test", __dir__)
    Dir.glob("valid/**/*.toml", base: corpus).each do |name|
      input = File.binread(File.join(corpus, name)).force_encoding(Encoding::UTF_8)
      result = TOMLExample::Grammar.parse(input, trivia: true)
      stripped = strip(input, result.trivia)
      assert_equal input, weave(stripped, result.trivia), name
      assert_equal result, TOMLExample::Grammar.parse(stripped), name
    end
  end

  def test_toml_comments_inside_arrays_are_trivia
    input = "a = [ # first\n  1, # one\n  2,\n] # done\n"
    result = TOMLExample::Grammar.parse(input, trivia: true)
    assert_equal [" ", " ", " # first\n  ", " # one\n  ", "\n", " # done"], texts(result)
  end
end
