# frozen_string_literal: true

require "test_helper"
require_relative "support/examples"
require_relative "support/compiler_helpers"

# Rules that take arguments: rule(:wrapped) { |open, close| ... },
# called as wrapped("(", ")"). Each distinct argument list is an
# instance, a rule of its own named after the call.
class ParameterizedRulesTest < Minitest::Test
  include CompilerTestHelpers

  def grammar(root = :top, &rules)
    Class.new do
      include Birman::Grammar

      self.root(root)
      class_eval(&rules)
    end
  end

  def wrapped_grammar
    grammar do
      rule(:top)     { either(wrapped("(", ")"), wrapped("[", "]")) }
      rule(:wrapped) { |open, close| seq(open, either(wrapped(open, close), match(/x/)), close) }
    end
  end

  # --- Parsing ---

  def test_a_recursive_parameterized_rule_parses
    g = wrapped_grammar

    assert_equal Birman::Success.new(["(", ["(", "x", ")"], ")"]), g.parse("((x))")
    assert_equal Birman::Success.new(["[", "x", "]"]), g.parse("[x]")
    assert_equal 3, g.parse("((x]").pos
  end

  def test_each_argument_list_is_memoized_as_a_rule_of_its_own
    g = grammar do
      rule(:top)  { either(seq(pair("-"), "!"), seq(pair("-"), "?"), pair("+")) }
      rule(:pair) { |x| seq(x, x).action(:count) }
      define_method(:count) do |v|
        (@calls ||= Hash.new(0))[v] += 1
        v
      end
      attr_reader :calls
    end
    grammar = g.new

    assert_equal Birman::Success.new([%w[- -], "?"]), grammar.parse("--?")
    assert_equal({ %w[- -] => 1 }, grammar.calls, "pair(\"-\") ran once, though two alternatives call it")
  end

  def test_arguments_are_coerced_so_equal_matchers_share_an_instance
    g = grammar do
      rule(:top) { seq(twice("-"), twice(Birman::Lit.new("-")), twice(/b/)) }
      rule(:twice) { |x| seq(x, x) }
    end

    assert_equal 2, g.to_ast.fetch(:top)[2].map(&:last).uniq.size
    assert g.parse("----bb").success?
  end

  # EBNF leaves actions out, so these two argument lists read alike.
  def test_different_arguments_that_read_alike_are_numbered
    g = grammar do
      rule(:top)   { seq(twice("-"), twice(lit("-").means(1))) }
      rule(:twice) { |x| seq(x, x) }
    end

    assert_equal %i[twice<"-"> twice<"-">#2], Birman::AST.refs(g.to_ast[:top])
    assert_equal Birman::Success.new([%w[- -], [1, 1]]), g.parse("----")
    assert_same_results g, ["----", "---"]
  end

  def test_parameters_can_take_rules_and_other_parameterized_calls
    g = grammar do
      rule(:top)     { list_of(list_of(item, ","), ";") }
      rule(:item)    { match(/\d+/) }
      rule(:list_of) { |x, sep| sep_by(x, sep) }
    end

    assert_equal Birman::Success.new([%w[1 2], %w[3]]), g.parse("1,2;3")
  end

  def test_a_lexeme_takes_parameters_too
    g = grammar do
      include Birman::Rules::Whitespace

      ignore :spacing
      rule(:top)      { seq(quoted(str("'")), quoted(str('"'))) }
      lexeme(:quoted) { |q| seq(q, match(/[a-z]*/), q).text }
    end

    assert_equal Birman::Success.new(["'a'", '"b"']), g.parse("'a'  \"b\" ")
  end

  def test_a_parameterized_rule_can_be_left_recursive
    g = grammar do
      rule(:top)  { list(match(/\d/)) }
      rule(:list) { |x| either(seq(list(x), ",", x), x) }
    end

    assert_equal Birman::Success.new([["1", ",", "2"], ",", "3"]), g.parse("1,2,3")
  end

  def test_an_override_can_call_super_with_its_arguments
    parent = grammar do
      rule(:top)  { pair("-") }
      rule(:pair) { |x| seq(x, x) }
    end
    child = Class.new(parent) { rule(:pair) { |x| seq(super(x), "!") } }

    assert_equal Birman::Success.new([%w[- -], "!"]), child.parse("--!")
  end

  # --- What it refuses ---

  # Each instance building a new one with bigger arguments would never
  # end; this used to be a SystemStackError from a helper method.
  def test_arguments_that_grow_forever_raise_naming_the_rule
    g = grammar do
      rule(:top)  { nest("x") }
      rule(:nest) { |x| either(x, nest(seq("(", x, ")"))) }
    end

    error = assert_raises(ArgumentError) { g.parse("x") }
    assert_match(/rule :nest calls itself with ever-larger arguments/, error.message)
  end

  def test_a_wrong_number_of_arguments_raises_naming_the_rule
    g = grammar do
      rule(:top)     { wrapped("(") }
      rule(:wrapped) { |open, close| seq(open, close) }
    end

    error = assert_raises(ArgumentError) { g.parse("()") }
    assert_equal "rule :wrapped takes 2 arguments (open, close), not 1", error.message
  end

  def test_a_rule_without_parameters_takes_no_arguments
    g = grammar do
      rule(:top) { item("x") }
      rule(:item) { "x" }
    end

    error = assert_raises(ArgumentError) { g.parse("x") }
    assert_equal "rule :item takes no arguments, not 1", error.message
  end

  def test_optional_rest_and_keyword_parameters_are_refused
    [proc { |_a, _b = 1| }, proc { |*_a| }, proc { |a:| a }, proc { |&_b| }].each do |body|
      error = assert_raises(ArgumentError, body.parameters.inspect) { grammar { rule(:top, &body) } }
      assert_match(/rule :top's parameters must all be plain ones/, error.message)
    end
  end

  def test_arguments_that_arent_matchers_are_refused
    g = grammar do
      rule(:top)   { times(3) }
      rule(:times) { |n| n }
    end

    error = assert_raises(ArgumentError) { g.parse("x") }
    assert_match(/can't make a matcher from 3/, error.message)
  end

  def test_a_parameterized_rule_has_no_matcher_of_its_own
    g = wrapped_grammar
    message = "rule :wrapped takes arguments (open, close), so it has no matcher of its own; call it from another rule"

    assert_equal message, assert_raises(ArgumentError) { g.rule(:wrapped) }.message
    assert_equal message, assert_raises(ArgumentError) { g.parse("(x)", root: :wrapped) }.message
    assert_equal message, assert_raises(ArgumentError) { g.to_ruby(namespace: "X", roots: [:wrapped]) }.message
  end

  # --- Introspection ---

  def test_rules_and_rule_predicate_know_the_rule_not_its_instances
    g = wrapped_grammar

    assert_equal %i[top wrapped], g.rules
    assert g.rule?(:wrapped)
    refute g.rule?(:'wrapped<"(", ")">')
  end

  def test_to_ast_and_to_ebnf_show_the_rule_once_with_its_parameters
    g = wrapped_grammar

    assert_equal [:seq, nil, [%i[param open], [:choice, [[:ref, :"wrapped<open, close>"], [:pat, "/x/"]]],
                              %i[param close]]], g.to_ast[:wrapped]
    assert_equal <<~EBNF.chomp, g.to_ebnf
      top                  = wrapped<"(", ")"> / wrapped<"[", "]"> ;
      wrapped<open, close> = open (wrapped<open, close> / /x/) close ;
    EBNF
  end

  def test_an_unused_parameterized_rule_is_listed_after_the_reachable_ones
    g = grammar do
      rule(:top)   { "x" }
      rule(:twice) { |x| seq(x, x) }
    end

    assert_equal "top = \"x\" ;\n\ntwice<x> = x x ;", g.to_ebnf
  end

  def test_lint_reaches_a_parameterized_rule_through_its_instances
    g = grammar do
      rule(:top) { wrapped("(", ")") }
      rule(:wrapped) { |open, close| seq(open, either("<", "<=", inner), close) }
      rule(:inner)  { "x" }
      rule(:unused) { |x| x }
    end

    assert_equal([
                   %i[shadowed_alternative wrapped],
                   %i[unreachable_rule unused]
                 ], g.lint.map { [_1.kind, _1.rule] })
  end

  def test_lint_reports_an_instance_naming_an_undefined_rule
    g = grammar do
      rule(:top)     { wrapped(nope) }
      rule(:wrapped) { |x| x }
    end

    assert_equal([[:undefined_rule, :top, "rule :top refers to undefined rule :nope"]],
                 g.lint.map { [_1.kind, _1.rule, _1.message] })
  end

  def test_lint_reports_a_wrong_number_of_arguments_as_an_invalid_rule
    g = grammar do
      rule(:top)     { wrapped("(") }
      rule(:wrapped) { |open, close| seq(open, close) }
    end

    assert_equal([%i[invalid_rule top]], g.lint.map { [_1.kind, _1.rule] })
  end

  # The push is only in the argument: no rule's own AST shows it.
  def test_lint_counts_a_push_passed_as_an_argument
    g = grammar do
      rule(:top)  { seq(only(wrap(push(:mark, match(/#+/)))), pop(:mark)) }
      rule(:wrap) { |x| seq("<", only(x), ">") }
    end

    assert_empty g.lint
    assert_equal Birman::Success.new("##"), g.parse("<##>##")
    assert_equal 4, g.parse("<##>#").pos
  end

  def test_lint_doesnt_judge_stacks_when_an_argument_is_a_custom_matcher
    custom = Class.new do
      include Birman::Matcher

      def match(_ctx, _pos) = nil
    end
    g = grammar do
      rule(:top)  { seq(wrap(custom.new), pop(:mark)) }
      rule(:wrap) { |x| x }
    end

    assert_empty(g.lint.select { _1.kind == :unpushed_stack })
  end

  def test_an_instance_is_memoized_per_state_of_the_captured_stacks
    g = grammar do
      rule(:top)   { either(seq(fence("-"), "!"), fence("=")) }
      rule(:fence) { |mark| seq(push(:mark, match(/[a-z]/)), mark, either(fence(mark), "."), pop(:mark)) }
    end

    assert_equal Birman::Success.new(["a", "=", ["b", "=", ".", "b"], "a"]), g.parse("a=b=.ba")
    assert_equal 6, g.parse("a=b=.bb").pos
  end

  def test_railroad_draws_the_template_and_links_instances_to_it
    g = wrapped_grammar
    html = g.to_html

    assert_includes html, %(href="#rule-wrapped")
    assert_includes html, %(<section id="rule-wrapped">)
    assert_match(/class="param".*>open</m, g.to_svg(:wrapped))
  end

  def test_a_trace_names_each_instance
    trace = wrapped_grammar.parse("(x)", trace: true).trace.to_s

    assert_includes trace, %(wrapped<"(", ")"> 1:1 ✓ → 1:4)
  end

  # --- Generated parsers ---

  def test_a_generated_parser_has_one_rule_per_instance
    g = wrapped_grammar

    assert_same_results g, ["(x)", "((x))", "[[x]]", "([x])", "((x)", ""]
    source = g.to_ruby(namespace: "X")
    assert_includes source, "def ref_wrapped_i1("
    assert_includes source, "def ref_wrapped_i2("
  end

  def test_a_generated_parser_grows_a_left_recursive_instance
    g = grammar do
      rule(:top)  { list(match(/\d/)) }
      rule(:list) { |x| either(seq(list(x), ",", x), x) }
    end

    assert_same_results g, ["1", "1,2,3", "1,", ""]
  end
end
