# frozen_string_literal: true

require "test_helper"

# Named stacks of captured values: push(:s, m), pop(:s), peek(:s),
# drop(:s), m.check(..., against: :s) and m.scoped. For what a grammar
# must match against text it matched earlier: heredoc terminators, XML
# tag names, raw-string hash counts, fence lengths, indentation.
class CapturesTest < Minitest::Test
  def grammar(root = :top, &rules)
    Class.new do
      include Birman::Grammar
      include Birman::Rules::Whitespace

      self.root(root)
      class_eval(&rules)
    end
  end

  def raw_strings
    grammar do
      rule(:top) { seq(str("r"), push(:h, match(/#*/)), str('"'), upto(seq(str('"'), peek(:h))), str('"'), pop(:h)) }
    end
  end

  def xml
    grammar(:element) do
      rule(:element) do
        seq(str("<"), push(:tag, name), str(">"), content.as(:children), str("</"), pop(:tag), str(">"))
      end
      rule(:content) { either(element, match(/[^<]+/)).rep }
      rule(:name)    { match(/\w+/) }
    end
  end

  # --- What each op matches ---

  def test_raw_strings_close_with_as_many_hashes_as_they_opened_with
    g = raw_strings
    assert_equal ["r", "##", '"', 'a "# b', '"', "##"], g.parse!('r##"a "# b"##')
    assert_equal ["r", "", '"', "x", '"', ""], g.parse!('r"x"')
    refute g.parse('r##"a"#').success?
  end

  def test_xml_close_tags_must_match_their_open_tags
    g = xml
    assert g.parse("<a><b>x</b><c></c></a>").success?
    failure = g.parse("<a><b>x</c></a>")
    refute failure.success?
    assert_equal 9, failure.pos # the "c" after "<a><b>x</"
    assert_equal ['"b"'], failure.expected
  end

  def test_heredoc_with_a_chosen_terminator
    g = grammar do
      rule(:top) { seq(str("<<"), push(:hd, match(/\w+/)), str("\n"), upto(terminator), str("\n"), pop(:hd)) }
      rule(:terminator) { seq(str("\n"), peek(:hd)) }
    end
    assert_equal ["<<", "EOS", "\n", "a\nEO\nb", "\n", "EOS"], g.parse!("<<EOS\na\nEO\nb\nEOS")
  end

  # pop matches its text and no more, so the terminator checks that the
  # line ends there (the README's heredoc).
  def test_a_heredoc_line_that_only_starts_with_the_terminator_doesnt_end_it
    g = grammar do
      rule(:top)        { seq(heredoc, match(/\n?/)) }
      rule(:heredoc)    { seq(str("<<"), push(:hd, match(/[A-Z]+/)), str("\n"), only(upto(terminator)), terminator) }
      rule(:terminator) { seq(str("\n"), pop(:hd), match(/(?=\n|\z)/)) }
    end
    assert_equal ["a\nFOOBAR\nb", ""], g.parse!("<<FOO\na\nFOOBAR\nb\nFOO")
    assert_equal %W[a\nFOOBAR\nb \n], g.parse!("<<FOO\na\nFOOBAR\nb\nFOO\n")
    refute g.parse("<<FOO\na\nFOOBAR").success?
  end

  # The README's fence: long enough, and alone on its line.
  def test_a_fence_closes_only_at_a_long_enough_line_of_backticks_alone
    g = grammar do
      rule(:top)     { seq(push(:fence, match(/`{3,}/)), only(upto(closing)), closing) }
      rule(:closing) { seq(str("\n"), ticks.check(:closes?, "a closing fence", against: :fence), drop(:fence)) }
      rule(:ticks)   { match(/`{3,}(?=\n|\z)/) }
      define_method(:closes?) { |fence, stack| fence.size >= stack.last.size }
    end
    assert_equal "\nx\n```\n````ruby\ny", g.parse!("````\nx\n```\n````ruby\ny\n`````")
  end

  def test_pop_skips_no_spacing_unless_its_a_lexeme
    tags = lambda do |close|
      grammar(:element) do
        ignore :spacing
        rule(:element)     { seq("<", push(:tag, match(/\w+/)), ">", "</", close == :raw ? pop(:tag) : close_tag, ">") }
        lexeme(:close_tag) { pop(:tag) }
      end
    end
    assert_equal 6, tags[:raw].parse("<a></a >").pos
    assert_equal ["<", "a", ">", "</", "a", ">"], tags[:lexeme].parse!("<a></a >")
    refute tags[:lexeme].parse("<a></b >").success?
  end

  def test_push_passes_its_value_and_name_through
    g = grammar { rule(:top) { seq(push(:n, match(/\d+/)).as(:n), str("-"), pop(:n).as(:again)) } }
    assert_equal({ n: "12", again: "12" }, g.parse!("12-12"))
  end

  def test_pop_and_peek_match_a_string_top
    g = grammar { rule(:top) { seq(push(:n, match(/\d+/).map(:to_i)), peek(:n)) } }
    error = assert_raises(ArgumentError) { g.parse("1") }
    assert_match(/peek\(:n\).*String.*1/, error.message)
  end

  def test_pop_and_peek_fail_on_an_empty_stack
    assert_raises(Birman::ParseError) { grammar { rule(:top) { pop(:s) } }.parse!("") }
    assert_raises(Birman::ParseError) { grammar { rule(:top) { peek(:s) } }.parse!("") }
    assert_raises(Birman::ParseError) { grammar { rule(:top) { drop(:s) } }.parse!("") }
  end

  def test_drop_pops_without_matching
    g = grammar { rule(:top) { seq(push(:s, match(/a/)), drop(:s), pop(:s).maybe, str("b")) } }
    assert_equal ["a", nil, nil, "b"], g.parse!("ab")
  end

  def test_check_against_sees_the_value_and_the_whole_stack
    g = grammar do
      rule(:top)   { seq(open, str("\n"), str("x\n"), close) }
      rule(:open)  { push(:fence, match(/`{3,}/)) }
      rule(:close) { seq(match(/`{3,}/).check(:closes?, "a closing fence", against: :fence), drop(:fence)) }

      define_method(:closes?) { |fence, stack| fence.size >= stack.last.size }
    end
    assert g.parse("```\nx\n`````").success?
    failure = g.parse("````\nx\n```")
    assert_equal ["a closing fence"], failure.expected
  end

  def test_check_against_an_empty_stack_gets_an_empty_array
    seen = []
    g = grammar do
      rule(:top) { match(/a/).check(:look, "a", against: :s) }
      define_method(:look) { |value, stack| seen << [value, stack] }
    end
    g.parse("a")
    assert_equal [["a", []]], seen
    assert seen.first.last.frozen?
  end

  def test_stacks_are_independent
    g = grammar do
      rule(:top) { seq(push(:a, match(/x/)), push(:b, match(/y/)), pop(:a), pop(:b)) }
    end
    assert_equal %w[x y x y], g.parse!("xyxy")
  end

  # --- Backtracking undoes captures ---

  def test_a_failed_alternative_takes_its_push_with_it
    g = grammar do
      rule(:top) { seq(either(seq(push(:s, match(/a/)), str("!")), push(:s, match(/a/))), pop(:s)) }
    end
    assert_equal %w[a a], g.parse!("aa")
  end

  def test_a_failed_alternative_takes_its_pop_with_it
    g = grammar do
      rule(:top) { seq(push(:s, match(/a/)), either(seq(pop(:s), str("!")), str("a")), pop(:s)) }
    end
    assert_equal %w[a a a], g.parse!("aaa")
  end

  def test_lookaheads_read_but_never_write
    g = grammar do
      rule(:top) { seq(push(:s, match(/a/)), seq(pop(:s), str("!")).absent, pop(:s).present, pop(:s)) }
    end
    assert_equal ["a", nil, nil, "a"], g.parse!("aa")
  end

  def test_a_rejected_check_undoes_its_pushes
    g = grammar do
      rule(:top) { seq(push(:s, match(/a/)).check(:no?, "x").maybe, pop(:s).maybe, str("a")) }

      define_method(:no?) { |_| false }
    end
    assert_equal [nil, nil, "a"], g.parse!("a")
  end

  def test_rep_stops_with_the_stack_as_its_last_pass_left_it
    g = grammar { rule(:top) { seq(seq(push(:s, match(/\w/)), str(",")).rep, str(";"), pop(:s), pop(:s)) } }
    assert_equal "ba", g.parse!("a,b,;ba").last(2).join
  end

  def test_a_commit_inside_a_lookahead_leaves_no_push_behind
    g = grammar do
      rule(:top) { seq(seq(push(:s, match(/a/)), commit, str("!")).absent, pop(:s).maybe, match(/a/)) }
    end
    assert_equal [nil, nil, "a"], g.parse!("a")
  end

  def test_scoped_restores_the_stacks_after_it_matches
    g = grammar do
      rule(:top) { seq(push(:s, match(/b/)).scoped, either(pop(:s), match(/b/).means(:other))) }
    end
    assert_equal ["b", :other], g.parse!("bb")
  end

  def test_recover_inside_scoped_and_scoped_inside_recover
    g = grammar(:list) do
      rule(:list) { seq(item.recover(to: ";"), str(";")).rep }
      rule(:item) { seq(push(:s, match(/\w+/)), str("="), commit, pop(:s)).scoped }
    end
    result = g.parse("a=a;b=c;d=d;")
    assert_equal 1, result.errors.size
    assert_equal ['"b"'], result.errors.first.expected

    h = grammar(:top) do
      rule(:top) { seq(seq(push(:s, match(/\w/)), commit, str("!")).recover(to: ";"), str(";"), after) }
      rule(:after) { either(pop(:s), match(/\w/).means(:other)) }
    end
    result = h.parse("a?;a")
    assert_equal 1, result.errors.size
    assert_equal :other, result.value[2], "the push inside the recovered match is undone"
  end

  def test_a_failed_scoped_or_push_in_a_bare_choice_leaves_the_stacks_alone
    g = grammar do
      rule(:top) do
        seq(either(seq(push(:s, match(/a/)), str("!")).scoped, push(:s, match(/a/)).check(:no?, "x"), str("a")),
            pop(:s).maybe)
      end
      define_method(:no?) { |_| false }
    end
    assert_equal ["a", nil], g.parse!("a")
  end

  # Python-style blocks: a block pushes its indentation, and a line that
  # closes several blocks at once is one dedent (a drop) per block.
  def test_a_dedent_through_several_levels_drops_each
    g = grammar(:file) do
      rule(:file)     { seq(push(:ind, str("")), only(lines), eof) }
      rule(:lines)    { seq(stmt, seq(samedent, only(stmt)).rep).action(:join) }
      rule(:stmt)     { either(block, line) }
      rule(:line)     { seq(match(/\w+/), str("\n")).map(:first) }
      rule(:block)    { seq(match(/\w+/).as(:name), str(":\n"), indent, lines.as(:body), dedent) }
      rule(:samedent) { peek(:ind) }
      rule(:indent)   { push(:ind, match(/ */).check(:deeper?, "an indented block", against: :ind)) }
      rule(:dedent)   { either(seq(shallower.present, drop(:ind)), eof) }
      rule(:shallower) { match(/ */).check(:shallower?, "a dedent", against: :ind) }
      define_method(:deeper?) { |spaces, stack| spaces.size > stack.last.size }
      define_method(:shallower?) { |spaces, stack| spaces.size < stack.last.size }
      define_method(:join) { |(first, rest)| [first, *rest] }
    end
    source = "a:\n    b:\n        c\n        d\ne\n"
    assert_equal [{ name: "a", body: [{ name: "b", body: %w[c d] }] }, "e"], g.parse!(source)
    refute g.parse("a:\n    b\n  c\n").success?, "a dedent to a level no block opened"
  end

  # --- The state ---

  def test_states_are_interned
    root = Birman::Captured.new
    a = root.push(:s, "x")
    assert_same a, root.push(:s, +"x")
    assert_same root, a.pop(:s)
    assert_same root.push(:t, 2), root.push(:s, 1).push(:t, 2).pop(:s), "a pop below the top rebuilds the same state"
    assert_nil root.pop(:s)
    assert_equal %w[x y], a.push(:t, 1).push(:s, "y").stack(:s)
    assert_equal 1, a.push(:t, 1).push(:s, "y").top(:t)
  end

  def test_a_custom_matcher_can_set_the_state_back
    restoring = Data.define(:inner) do
      include Birman::Matcher

      def match(ctx, pos)
        saved = ctx.captured(self)
        inner.match(ctx, pos)
      ensure
        ctx.state = saved
      end

      def to_ast = [:scoped, inner.to_ast]
    end
    g = grammar do
      rule(:top) { seq(restoring.new(push(:s, match(/a/))), either(pop(:s), match(/a/).means(:none))) }
    end
    assert_equal ["a", :none], g.parse!("aa")
  end

  def test_a_capture_only_in_the_ignore_rule_gets_a_capturing_parse
    g = grammar do
      ignore :gap
      rule(:top) { seq("a", "b") }
      rule(:gap) { match(/ */).check(:any?, "gap", against: :s) }
      define_method(:any?) { |_, stack| stack.empty? }
    end
    assert_equal %w[a b], g.parse!("a  b")
  end

  # --- Memo ---

  def test_the_same_rule_at_the_same_position_under_two_states_gives_two_results
    g = grammar do
      rule(:top) do
        either(seq(push(:s, match(/a/)), close, str("!")), seq(match(/a/), push(:s, str("").means("b")), close))
      end
      rule(:close) { either(pop(:s).means(:popped), match(/./)) }
    end
    # Both alternatives call close at 1, under stacks [a] and [b].
    assert_equal ["a", "b", :popped], g.parse!("ab")
    assert_equal ["a", "x", "!"], g.parse!("ax!")
  end

  def test_a_memo_hit_restores_the_state_the_rule_ended_in
    g = grammar do
      rule(:top) { either(seq(opener, str("!")), seq(opener, pop(:s))) }
      rule(:opener) { push(:s, match(/\w/)) }
    end
    assert_equal %w[q q], g.parse!("qq")
  end

  def test_deep_nesting_is_linear
    g = xml
    time = lambda do |n|
      input = ("<a>" * n) + ("</a>" * n)
      t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      assert g.parse(input).success?
      Process.clock_gettime(Process::CLOCK_MONOTONIC) - t
    end
    time.call(30)
    small = time.call(50)
    large = time.call(200)
    assert_operator large, :<, small * 12, "4x the nesting took #{(large / small).round(1)}x the time"
  end

  # --- Left recursion ---

  def test_captures_off_the_left_edge_of_a_left_recursive_rule
    g = grammar(:expr) do
      rule(:expr) { either(seq(expr, str("+"), term), term) }
      rule(:term) { either(seq(str("["), push(:s, match(/\w+/)), str("]"), pop(:s)), match(/\d/)) }
    end
    assert_equal [[["1", "+", ["[", "ab", "]", "ab"]], "+", "2"]].first, g.parse!("1+[ab]ab+2")
  end

  def test_a_capture_on_the_left_edge_of_a_cycle_raises
    g = grammar(:expr) do
      rule(:expr) { either(seq(push(:s, str("")), expr, str("+")), str("1")) }
    end
    error = assert_raises(ArgumentError) { g.parse("1+") }
    assert_match(/:expr.*captured/, error.message)
  end

  # --- Tracing gives the same results ---

  def test_a_traced_parse_gives_the_same_results
    [[xml, "<a><b>x</b></a>"], [xml, "<a><b>x</c></a>"], [raw_strings, 'r#"x"#']].each do |g, input|
      assert_equal g.parse(input), g.parse(input, trace: true)
    end
    trace = xml.parse("<a><b>x</c></a>", trace: true).trace.to_s(all: true)
    assert_match(/push :tag 1:2 ✓ → 1:3\n.*name 1:2 ✓ → 1:3/, trace)
    assert_includes trace, "pop(tag) 1:10 ✗"
  end

  # --- Grammars, EBNF, railroad, lint, to_ruby ---

  def test_ebnf
    assert_equal 'element = "<" push(tag, name) ">" content "</" pop(tag) ">" ;',
                 xml.to_ebnf.lines.first.chomp
    g = grammar do
      rule(:top) { seq(push(:s, match(/a/)).scoped, peek(:s), drop(:s), match(/a/).check(:x, "x", against: :s)) }
    end
    assert_equal "top = push(s, /a/) peek(s) drop(s) /a/ ;", g.to_ebnf.lines.first.chomp
  end

  def test_railroad_draws_the_ops
    svg = xml.to_svg
    assert_includes svg, "push tag"
    assert_includes svg, "pop tag"
  end

  def test_lint_reports_a_stack_nothing_pushes
    g = grammar do
      rule(:top) { seq(push(:a, match(/x/)), pop(:b), match(/y/).check(:ok?, "y", against: :c)) }
    end
    problems = g.lint.select { _1.kind == :unpushed_stack }
    assert_equal ["rule :top pops :b, which nothing pushes", "rule :top checks against :c, which nothing pushes"],
                 problems.map(&:message)
  end

  def test_to_ruby_refuses_captures_naming_the_rule
    error = assert_raises(Birman::Compiler::Error) { xml.to_ruby(namespace: "XmlParser") }
    assert_match(/rule :element uses push\(tag, name\).*captured stacks/, error.message)
  end

  def test_grammars_without_captures_run_the_plain_context
    g = grammar { rule(:top) { str("a") } }
    assert_instance_of Birman::Context, g.new.send(:__context_class, g.new.left_recursion, false).allocate
  end

  def test_a_capture_the_analysis_cant_see_raises
    hidden = Data.define(:inner) do
      include Birman::Matcher

      def match(ctx, pos) = inner.match(ctx, pos)
    end
    g = grammar { rule(:top) { hidden.new(seq(push(:s, str("a")))) } }
    error = assert_raises(ArgumentError) { g.parse("a") }
    assert_match(/push\(s, "a"\).*custom matcher/, error.message)
  end

  def test_birman_parse_takes_captures_too
    m = Birman.seq(Birman.push(:s, Birman.match(/\w/)), Birman.pop(:s))
    assert_equal Birman::Success.new(%w[x x]), Birman.parse(m, "xx")
  end
end
