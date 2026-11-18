<p align="center">
  <img src="assets/birman.png" alt="Birman logo: a Birman cat's face" width="200">
</p>

# Birman

[![Gem Version](https://img.shields.io/gem/v/birman)](https://rubygems.org/gems/birman)
[![CI](https://github.com/phaedryx/birman/actions/workflows/main.yml/badge.svg)](https://github.com/phaedryx/birman/actions/workflows/main.yml)

A small PEG parser library for Ruby 3.2+: module-based grammars,
immutable `Data` matchers and AST nodes with source spans, packrat
memoization, commit points, labels, and `Success`/`Failure` results.

## Installation

```sh
bundle add birman
```

or in your Gemfile:

```ruby
gem "birman", "~> 0.3.0"
```

```ruby
require "birman"

module Lang
  # A grammar is a class that includes Birman::Grammar. Each rule is a
  # method on it, so rules can call each other by name.
  class Grammar
    include Birman::Grammar

    # Ready-made rules: `spacing` (whitespace), `number` and `identifier`.
    include Birman::Rules::Whitespace
    include Birman::Rules::Numbers
    include Birman::Rules::Identifiers

    # AST nodes: immutable Data classes that also record where in the
    # input they came from (node.span).
    Let = node(:name, :value)
    Num = node(:value)

    # Parsing starts at this rule.
    root :let_statement

    # Match `spacing` after every literal and token, and throw it away,
    # so the rules below never have to mention whitespace.
    ignore :spacing

    # Reserved words: `identifier` won't accept "let" as a name.
    keywords "let"

    # let_statement: "let", a name, "=", a number. Reading left to right:
    #   "let"                  - a literal keyword ("let", not "letter")
    #   commit                 - after "let", this must be a let statement;
    #                            a mistake later is reported right there
    #   identifier.as(:name)   - match a name and save it as :name
    #   "="                    - another literal
    #   number.to(Num)         - match a number and wrap it in a Num node,
    #     .as(:value)            saved as :value
    #   .to(Let)               - build a Let from the saved :name and :value
    rule(:let_statement) do
      seq("let", commit, identifier.as(:name), "=", number.to(Num).as(:value)).to(Let)
    end
  end
end

# parse returns Success or Failure (bad input never raises), so
# pattern-match on the result.
# (parse! returns the value or raises Birman::ParseError instead.)
case Lang::Grammar.parse("let x = 42")
in Birman::Success(ast)   then p ast        # => (Let "x" (Num 42))
in Birman::Failure => f   then warn f.message
end
```

See `examples/calc.rb` for a complete small language with an
interpreter, `examples/leftcalc.rb` for its arithmetic written as left
recursion instead of `infix`, `examples/json.rb` for a full JSON parser (tested against
`JSON.parse`), `examples/toml.rb` for TOML 1.0 (tested against the
official toml-test suite), `examples/query.rb` for a GitHub-style
search query (lookahead, implicit AND, a custom error formatter) with
an evaluator that filters records and a compiler to SQL for
ActiveRecord's `where`, `Grammar.to_ebnf` to print any grammar, and
`examples/railroad.rb` to draw them all (see
[Railroad diagrams](#railroad-diagrams)).

## Why not a regex?

A Ruby regex can match nested input with `\g<name>`, but it can't
build the structure (a capture keeps only its last match), and it
can't say what's wrong when the match fails.

```ruby
re = /\A(?<l>\[\s*(?:(?:\d+|\g<l>)(?:\s*,\s*(?:\d+|\g<l>))*)?\s*\])\z/
re.match?("[1, [2, 3], []]")      # => true
re.match("[1, [2, 3], []]")[:l]   # => "[1, [2, 3], []]"  (just the string back)
re.match?("[1, [2, 3]")           # => false              (no hint why)

class Lists
  include Birman::Grammar
  include Birman::Rules::Whitespace
  ignore :spacing
  root :list
  rule(:list) { seq("[", commit, only(sep_by(item, ",")), "]") }
  rule(:item) { either(match(/\d+/).map(&:to_i), list) }
end

Lists.parse("[1, [2, 3], []]")   # => Success([1, [2, 3], []])
puts Lists.parse("[1, [2, x], []]").message
# line 1, column 9: expected /\d+/ or "[", found "x"
#   [1, [2, x], []]
#           ^
```

## Building blocks

| Form                          | Meaning                                              |
|-------------------------------|------------------------------------------------------|
| `seq(a, b, c)`                | sequence                                             |
| `seq(a, commit, b, c)`        | after `a`, the rest must match or parsing stops here |
| `seq("[", only(x), "]")`      | value is just `x`; the rest must match but is dropped |
| `either(a, b, c)`             | ordered choice                                       |
| `one_of("true" => true, ...)` | one of these literals, producing its value (tried in order) |
| `nocase("select")`            | a literal in any case (`SELECT`, `Select`); value `"select"` |
| `x.as(:key)`                  | name a part; the sequence's value becomes a hash     |
| `x.to(Node)`                  | build a node from that hash (or from a single value) |
| `x.text`                      | the source text `x` consumed, as a String            |
| `x.spanned`                   | `Spanned(value:, span:)`: `x`'s value with its span   |
| `upto("*/")`                  | the text before the first `"*/"`, which it leaves for what comes next (see [Up to a terminator](#up-to-a-terminator)) |
| `infix(operand, "+", "-", node: BinOp)` | left-associative binary operators; `BinOp` needs `op`, `left`, `right` fields |
| `operators(atom, { prefix: "-", node: Neg }, { left: ["*", "/"], node: BinOp }, ...)` | a precedence table: prefix, postfix, left and right levels, tightest first |
| `parens(x)`, `between(o, c, x)` | wrapped                                            |
| `sep_by(x, ",")`, `sep_by1`   | separated lists                                      |
| `sep_by(x, ",", trailing: true)` | and one more `","` may end the list (not an empty one) |
| `match(re).captures`          | a hash of `re`'s named groups (`{date: "1979-05-27", time: nil}`; `nil` for a group that didn't match) |
| `.rep(min, max)`, `.maybe`    | repetition, optional                                 |
| `.absent`, `.present`         | negative / positive lookahead                        |
| `.map(:to_i)`                 | call that method on the value                        |
| `.action(:name)`              | pass the value to the grammar's method `name`        |
| `.check(:name, "label")`      | fail as "expected label" unless the grammar's method `name` accepts the value |
| `.means(v)`                   | the value is `v` (`lit("null").means(nil)`)          |
| `.map { }`                    | transform the value with a block (prefer the above)  |
| `.label("name")`              | "expected name" in errors                            |
| `.recover(to: ";")`           | on failure, record the error and carry on from the next `;` (see [Recovering from errors](#recovering-from-errors)) |
| `.quiet`                      | never mention in errors                              |
| `push(:tag, x)`, `pop(:tag)`  | push `x`'s value on a stack; match its top and pop it (see [Matching what came before](#matching-what-came-before)) |
| `peek(:tag)`, `drop(:tag)`    | match the top and keep it; pop it without matching   |
| `.check(:name, "label", against: :tag)` | a check that also gets the stack            |
| `.scoped`                     | the stacks are as they were once it has matched      |

Rules can be left-recursive, written the way a textbook grammar writes
left-associative operators (see [Left recursion](#left-recursion)):

```ruby
rule(:expr) { either(seq(expr.as(:left), either("+", "-").as(:op), term.as(:right)).to(BinOp), term) }
```

`1 - 2 - 3` parses as `(1 - 2) - 3`, the same tree
`infix(term, "+", "-", node: BinOp)` builds.

A name used twice in one `seq` raises `ArgumentError`, and so does a
`seq` of named parts (or `match(re).captures`) inside another whose
value would drop it, even through `maybe`, `rep`, `label`, `either` and
the like: list the parts in the outer `seq`, or name the inner one,
`seq(...).as(:pair)`. A name every alternative of an `either` shares
passes outward; alternatives named differently pass on none. A rule
keeps its names to itself, so using one inside a `seq` is always fine.

The operator forms still work for short rules: `a >> b` (sequence),
`a | b` (choice), `a & b` (guard), `a > b` (commit). Precedence, tightest
first: `>>`, `&`, `|`, `>`. A chain of `>>` is one sequence:
`a.as(:x) >> b.as(:y) >> c.as(:z)` is `seq(a.as(:x), b.as(:y), c.as(:z))`,
however it's grouped, and `a > b >> c` is `seq(a, commit, b, c)`. A seq
built any other way (by `seq(...)`, or with a commit or `only`) stays
one part, as it would in `seq`: `pair >> c` is `seq(pair, c)`.

## Literals, spacing, and lexemes

Declare `ignore :spacing` and whitespace (and comments, with
`Rules::Comments`) takes care of itself:

- Bare strings are **literals** wherever a matcher goes: in `seq`,
  `either`, `parens` and friends, as a rule body (`rule(:semi) { ";" }`),
  or after `>>`, `|`, `&` and `>`. They skip trailing spacing, and
  word-like ones (`"let"`) are keywords, so `"let"` won't match the
  start of `letter`. One exception: the String in `upto("*/")` is exact
  text (see [Up to a terminator](#up-to-a-terminator)).
- `nocase("select")` is a literal matched in any case: `SELECT`,
  `Select` and `select` all match, and its value is `"select"` as
  written in the grammar, so the rest of the grammar compares against
  one spelling (to keep the text as typed, use the raw
  `match(/select/i)`, which skips no spacing and has no boundary). It
  skips trailing spacing like any literal, and word-like ones (ASCII
  letters, digits and `_`) get the keyword boundary, so `nocase("is")`
  doesn't match the start of `island`. It shows as `"select"i` in
  errors and EBNF. Folding is Ruby's (`/i`): `nocase("école")` matches
  `ÉCOLE`, and the match is as long as the input, not the literal
  (`nocase("straße")` matches the seven bytes of `STRASSE`; a Spinel
  binary folds one character to one, see
  [Generating a parser](#generating-a-parser)). `keywords` and
  `Rules::Identifiers` are case-sensitive: a grammar whose keywords are
  `nocase` needs its own reserved-word check in its identifier rule.
- `str("...")` and `match(/.../)` are **raw**: exactly those characters,
  no skipping. `match(/.../).captures` is raw too, its value a hash of
  the named groups with Symbol keys, every name always present. Each
  name must be used once (`(?<n>a)|(?<n>b)` raises `ArgumentError`), and
  unnamed groups aren't included: Ruby stops capturing them once a group
  is named. `.to(Node)` builds a node from it like any hash.
- Rules for tokens (numbers, names, strings) should be declared with
  **`lexeme`** instead of `rule`, so they skip trailing spacing too. The
  built-in `Birman::Rules` already do this.

## Commit

`seq("let", commit, name, "=", expr)` says: once `"let"` has matched,
this is definitely a let statement. If anything after `commit` fails,
the whole parse fails right there, with that error. No enclosing
`either`, `rep` or `maybe` gets to backtrack and try something else.
That reach is what keeps errors pointing at the real problem instead
of at whatever a looser alternative accepted.

- `rep` and `maybe` don't stop a commit. `seq("else", commit, expr).maybe`
  rejects `else` followed by garbage rather than quietly treating it as
  "no else clause".
- Neither does a trailing separator. `sep_by(x, ",", trailing: true)`
  ends the list at a last `","` only when the `x` after it fails
  without committing.
- Lookaheads do. `x.absent`, `x.present` and the guard in `a & b` only
  ask whether `x` would match, so a commit failure inside them is just
  "no".
- `commit` can't come first in a `seq`. Nothing has matched yet, so
  there's nothing to be sure about.

This is Parsec-style commitment, not the choice-local "cut" from the
PEG literature.

## Recovering from errors

A parse stops at its first error. To report every error in a document
and still get a tree, mark where the parse may pick up again:
`m.recover(to: t)` turns a failure of `m` into a recorded error, skips
ahead to where `t` matches, and carries on from there.

```ruby
class Script
  include Birman::Grammar
  include Birman::Rules::Whitespace
  include Birman::Rules::Numbers
  include Birman::Rules::Identifiers

  Let = node(:name, :value)
  Print = node(:name)

  ignore :spacing
  root :program

  rule(:program)   { seq(only(statement.recover(to: ";")), ";").rep }
  rule(:statement) { either(let, print, junk) }
  rule(:let)       { seq("let", commit, identifier.as(:name), "=", number.as(:value)).to(Let) }
  rule(:print)     { seq("print", commit, identifier.as(:name)).to(Print) }
  # Anything else that's there is an error too (see below).
  rule(:junk)      { seq(any.present, commit, never.label("a statement")) }
end

result = Script.parse("let x = 1; let = 2; print x; oops; let y 3;")
result.errors.each { |e| puts "#{e.line}:#{e.column}: expected #{e.expected.join(" or ")}" }
result.value.each do |node|
  puts node.is_a?(Birman::ErrorNode) ? "skipped #{node.span.text.inspect}" : node.inspect
end
```

```
1:16: expected identifier
1:30: expected a statement
1:42: expected "="
(Let "x" 1)
skipped "let = 2"
(Print "x")
skipped "oops"
skipped "let y 3"
```

- **When it recovers.** When `m` fails after a commit, or fails
  plainly after getting past where it started (a `seq` without a commit
  that fails at its second part). A failure right where `m` started is
  an ordinary failure, so a list of recovering items ends where the
  items do, at a block's `}` or the end of the input, and valid input
  is still a `Success`.
- **Where it picks up.** `to:` is taken as `upto` takes its terminator
  (see [Up to a terminator](#up-to-a-terminator)): a String is exact
  text, with no spacing skipped, and a Regexp or any matcher works too.
  It's searched for from where `m` failed, not from where `m` started,
  so it can't be found inside what `m` already matched. It isn't
  consumed: the grammar matches it next (the `";"` after the recover
  above). Where it never matches, the parse picks up at the end of the
  input.
- **The error node.** In the tree, a `Birman::ErrorNode` stands where
  `m`'s value would have been. Its `span` runs from where `m` started to
  where the parse picked up (before any spacing there), and its
  `failure` is the error.
- **Where to put it.** On statements, list items, block bodies:
  places where nothing else should be tried instead. A recover that
  recovered has matched, so an enclosing `either` doesn't try the
  alternatives after it. A recover inside another one keeps its errors
  when the outer one recovers from a committed failure; a plain failure
  backtracks over them first, leaving only the outer one's. Nested
  recovers that fail at the same place each record an error, so the
  same message can be reported twice.
- **Input nothing starts on.** Without `junk`, the `oops` above would
  fail where it starts, an ordinary failure: the list would end there
  and the whole parse fail at it. To report it and go on, add a last
  alternative that commits on anything, a junk line,
  `either(stmt, junk_line)`. It needs something to look at: at the end
  of the input `any.present` fails, so the list ends there as before. In a
  block, keep it off the closing brace, `match(/[^}]/).present`, or it
  takes the `}` as junk and skips to the next `;`, past the block's
  end.

A parse that recovered is a `Failure`, never a `Success`, so `in
Birman::Success(value)` can't accept broken input. `errors` lists every
error it found, in input order, each a `Failure` with its own `pos`,
`expected` and `committed`; the `Failure` itself reads as the first of
them, so `message` and `parse!` (which raises with it, and has the rest
on `error.failure.errors`) say where the first one was. `value` is the
tree, with an `ErrorNode` wherever it recovered, or `nil` when the
parse itself failed in the end. Neither is a member, so `==`,
`inspect` and pattern matching are unchanged. Marshal keeps `errors`,
but not a `value` holding nodes with spans (an `ErrorNode` among
them): loading one raises, as it does for a `Success`'s. Without
recovery, `errors` is `[self]` and `value` is `nil`; a `Success` never
has errors.

- **Actions above an error don't run.** `.map`, `.action` and `.means`
  over a match that recovered pass its value on unchanged, so your code
  never gets an `ErrorNode` where it expects a value of its own, and the
  error node stays in the tree. `.check` passes it without asking.
  `.to(Node)` still builds the node, with the error node in whatever
  field it landed in; when the value doesn't fit the node (a skipped
  `.means` left a Hash with other keys), it passes the value on as it
  is. On a `Success`, every action ran, as always.
- **Backtracking takes errors with it.** An error recorded inside
  something that then fails, and is backtracked over, is dropped with
  it, and one in a memoized rule is reported once however often the
  rule is reached. That includes the root: `seq("{", items, "}")` on
  `{ let = 1;` fails plainly at the end, wanting `}`, and reports only
  that. Put a commit in it, `seq("{", commit, items, "}")`, and the
  failure doesn't backtrack, so the `let = 1` error is kept beside it
  (and `value` is `nil`). A commit inside a recover no longer ends the
  parse, even once what holds the recover is backtracked over:
  `either(seq(let.recover(to: ";"), ";", "!"), seq("let", /[^;]*/, ";"))`
  on `let 1;` tries the second alternative and is a `Success`, where
  without the recover the commit makes it a `Failure`.

`parse(input, trace: true)` labels a recover that recovered with where
it picked up (see [Tracing a parse](#tracing-a-parse)), and generated
parsers recover as `parse` does (see
[Generating a parser](#generating-a-parser)).

## Left recursion

A rule can call itself before consuming anything, as grammars usually
write left-associative operators:

```ruby
rule(:expr) { either(seq(expr, "-", term).map { |l, _, r| l - r }, term) }
rule(:term) { either(seq(term, "*", integer).map { |l, _, r| l * r }, integer) }

parse!("5*4*2-5*9*2") # => -50, as ((5*4)*2) - ((5*9)*2)
```

`expr op term` is the left-associative form, the same shape `infix`
builds. Birman grows the match from a seed (Warth et al., 2008): it
tries the rule with its own call failing, then again with that call
returning the last match, for as long as the match gets further. So
each level is a value or node of its own, `((3-4)-5)`, and a node's
span covers its whole subexpression. A long chain uses no more stack
than a short one, and errors say what the last attempt needed
(`1-` expects an integer after the `-`). `to_ruby` generates parsers
that do the same.

The recursion can go through other rules too (indirect left
recursion), as when each level of precedence is split in two:

```ruby
rule(:sum)   { terms }
rule(:terms) { either(seq(sum, "-", term).map { |l, _, r| l - r }, term) }
```

Each cycle grows at one rule, its leader, as pegen does: the first rule
(in the order the grammar uses them) that every way round the cycle
passes through, here `sum`. While it grows, the cycle's other rules
are matched afresh each round, since what they match depends on how
far it has got.

- The rule needs an alternative that doesn't start with itself, its
  base case (`term` above), and the alternatives that do start with it
  come first. Tried first, `term` would win every round, so
  `either(term, seq(expr, "-", term))` could never grow past `3`. Either
  mistake in the rule's own `either` (not one nested inside a `seq`)
  raises `ArgumentError` on the first parse, or `to_ruby`, saying which: ``in left-recursive rule :expr, the alternative `term`
  comes before `expr "-" term`, so the rule can never grow past it``.
  In a cycle, any of its rules counts as the rule itself: one of them
  needs a base case, and in each, the alternatives that start with a
  rule of the cycle come first.
- `expr op expr`, with the rule on both sides, comes out
  right-associative: `3-4-5` is `3-(4-5)`. The call on the right grows
  to the end of the input before the left one can. Write `expr op term`.
- A cycle is grown only at its leader. While it grows, each of the
  cycle's other rules keeps its longest match from the rounds, and a
  parse that enters the cycle at one of them gets that: in
  `l ← p ".x" / "x"; p ← p "(n)" / l` (Medeiros et al., 2014), every
  way round passes through `p`, so `p` leads even when the parse starts
  at `l`, and `l` still matches all of `x(n).x`, as the paper's
  semantics give. (The rule's match with the leader's final one would
  be shorter: `p` has grown over the `.x`.) So an assignment target
  can be a member access, `member ← call "." name / atom`, though
  `call ← call "(" args ")" / member` leads. `parse(root:)` doesn't
  change which rule leads, so a generated parser agrees whatever rule
  it starts at. A cycle the grammar's root never reaches, only a
  `root:` rule does, takes the first rule that could lead by name.
- Where the paper grows whichever rule a call reaches, Birman grows
  only the leader, so what a cycle's rules match follows its growth,
  wherever the parse starts. Most grammars can't tell; three kinds can.
  With two rules that each have a base case of their own,
  `b ← c "<" / "<"; c ← b "<" / "<"` (`c` leads), a parse of `<<` at `b`
  matches `<`, which fits `c` matching both; the paper gives `b` both,
  which needs `c` to match only `<`. A rule whose match shrinks as the
  leader grows keeps its longer one from an earlier round: in
  `a ← b "<" / "<"; b ← a ">" / b "<" / "<"` (`b` leads), `a` matches
  all of `<<`, with `b` matching `<`, where the paper gives `<`, since
  `b` has grown over the second one. And a cycle a rule can go round
  without matching anything (`a ← b / "<"; b ← a / "<<"`, or one past
  only lookaheads or rules that can match nothing) has no single
  meaning: there `b` matches all of `<<`, and the paper `<`.
- Cycles with no rule in common (`a` and `b` each call themselves and
  each other) have nowhere to grow both from, so they raise
  `ArgumentError` on the first parse, or `to_ruby`, naming them:
  `left recursion through cycles with no rule in common isn't
  supported: :a -> :a; :b -> :b`.
- Left recursion through a custom matcher, which Birman can't see into,
  is caught only when the parse gets there.

## Operator precedence

`operators` takes an operand and a table of levels, tightest first.
Each level is a Hash with one of `prefix:`, `postfix:`, `left:` or
`right:` (an operator or an Array of them, anything `lit` takes) and a
`node:` class. It's how calc writes its arithmetic:

```ruby
rule(:sum) do
  operators(atom, { right: "**", node: BinOp }, { prefix: "-", node: Neg },
            { left: ["*", "/"], node: BinOp }, { left: ["+", "-"], node: BinOp })
end
```

It climbs by precedence (Pratt's method), so there's no rule per level
and `1 + 2 * 3` is `1 + (2 * 3)`. A prefix operator takes an operand
at its own level or tighter, so `-2 ** 2` is `-(2 ** 2)`, because `**`
is tighter than the `-`, while `2 ** -3` still parses: `**` takes a
prefix on its right. `left:` levels group to the left (`1 - 2 - 3` is
`(1 - 2) - 3`) and `right:` levels to the right (`2 ** 3 ** 2` is
`2 ** (3 ** 2)`). A postfix level (`{ postfix: "!", node: Fact }`)
wraps what's before it: `3! * 2` is `(3!) * 2`.

Binary levels build nodes with exactly the fields `op`, `left` and
`right`; prefix and postfix levels, `op` and `operand`. A node's span
covers its whole subexpression, `-2 ** 2` included. The operators in
one table are matched by maximal munch: a String operator that is a
prefix of another is tried after it, so `["|", "||"]` reads `||` as
one operator, not two `|`.

A prefix operator is quiet: when it doesn't match, errors don't say
"expected `-`", only what the operand needs (`expected expression`). A
place where a binary or postfix operator could go is "operator"
instead: `(1 + 2` expects "operator or `)`". A prefix operator that
matches nothing counts as no match, and a binary or postfix operator
that consumes nothing ends the loop, as does a right-associative
operator that matches nothing where its climb began, so an empty
operator can't loop forever.

A table is checked when `operators` is called, and a bad one raises
`ArgumentError`: no levels, a level that isn't a Hash, one with an
unknown key or not exactly one of `prefix:`, `postfix:`, `left:` and
`right:`, one with no operators or no `node:`, or a node whose fields
aren't the ones above.

`to_ast` and `to_ebnf` show which tokens may appear, not their
precedence: `PRE* operand (POST / IN PRE* operand)*`, built from the
existing node types (`calc`'s `sum` above is
`"-"* atom (("**" / "*" / "/" / "+" / "-") "-"* atom)*`). A table with no
postfix level groups the binary choice, `(IN) PRE* operand` (`(IN) operand`
with no prefix level, as `infix` always did). For contrived tables the EBNF is approximate: a postfix and
a binary operator that share text (`!` and `!=`), or an operand that can
itself start with a prefix token.

`infix(operand, "+", "-", node: BinOp)` is the one-level shorthand for
`operators(operand, { left: ["+", "-"], node: BinOp })`.

## Parameterized rules

A rule whose block takes parameters is a template, like Ohm's
`ListOf<elem, sep>`. Each call passes it matchers:

```ruby
rule(:block)   { either(wrapped("(", ")"), wrapped("[", "]")) }
rule(:wrapped) { |open, close| seq(open, commit, either(wrapped(open, close), "x"), close) }
rule(:list)    { |item| either(seq(list(item), ",", item), item) }
```

Each distinct list of arguments is an instance, a rule of its own named
after the call: `wrapped<"(", ")">`. That name is what errors, traces
and EBNF show. An instance is memoized, left-recursive growth works on
it (as for `list` above), and it's built only when something needs it.
That's why a rule can call itself with its own parameters. A private
helper method doing the same would recurse until the stack ran out.

- Arguments are anything a matcher can be made from: a String (a
  literal), a Regexp, a rule, another instance, or any matcher. They're
  coerced, so `wrapped("(", ")")` and `wrapped(lit("("), lit(")"))` are
  one instance. A parameter is a matcher too, so pass `str("'")` to get
  raw text rather than a literal.
- The block's parameters must be plain ones, `|open, close|`. Optional,
  rest, keyword and block parameters raise `ArgumentError` when the rule
  is defined. A call with the wrong number of arguments raises
  `ArgumentError` when the rule that makes it is built: `rule :wrapped
  takes 2 arguments (open, close), not 1`.
- An instance that makes a new instance with bigger arguments,
  `rule(:nest) { |x| either(x, nest(seq("(", x, ")"))) }`, would never
  end. A chain of 64 such instances raises `ArgumentError` on the first
  parse: `rule :nest calls itself with ever-larger arguments, so its
  instances never end`.
- `lexeme` takes parameters too, and an override can pass its arguments
  on with `super(open, close)`.
- A parameterized rule has no matcher of its own. `rule(:wrapped)` with
  no block, `parse(root: :wrapped)` and `to_ruby(roots: [:wrapped])`
  raise `ArgumentError` saying so.
- `rules` and `rule?` know the rule (`:wrapped`), not its instances.
  `to_ast`, `to_ebnf`, the railroad diagrams and `lint` show the rule
  once, with its parameters in place of arguments. A parameter is
  `[:param, :open]` in the AST, and a dashed box in a diagram:

  ```
  block                = wrapped<"(", ")"> / wrapped<"[", "]"> ;
  wrapped<open, close> = open ~ (wrapped<open, close> / "x") close ;
  ```

  A call's box links to its rule's diagram. The rule counts as reached
  (for the order of `to_ast` and for `lint`) when one of its instances
  is. `lint` checks the rule's own alternatives, and reports a wrong
  number of arguments as `:invalid_rule` on the rule that makes the call.
- `to_ruby` generates each instance as a rule of its own (`ref_wrapped_i1`,
  `ref_wrapped_i2`), so a generated parser gives what `parse` gives.

## Checks

An action can only return a value, and raising escapes `parse`, so an
action can't turn a match down. `.check` can:

```ruby
rule(:date) { match(/\d{4}-\d\d-\d\d/).check(:real_date?, "a real date") }

private

def real_date?(text) = Date.valid_date?(*text.split("-").map(&:to_i))
```

The method (it may be private) gets the value and returns truthy to
accept it; the value passes through unchanged. A falsy result is an
ordinary failure, "expected a real date", where the match began, and
whatever the inner match recorded (a `rep`'s stopping point, say) is
dropped. (This example uses `Date` and `to_i`, so it won't go into a
generated parser; see below.)

- It backtracks like any failure. The furthest failure still wins, so
  if a later alternative gets further (`1979` matching a number before
  `-02-30` trips it up), that alternative owns the error.
- Inside `rep` it ends the loop, and inside `maybe` it gives `nil`.
- It commits only when an enclosing `seq` already has:
  `seq("on", commit, date)` stops at the rejected date. To commit to the
  check itself, look first: `pattern.present > pattern.check(...)`.
- An outer `.label` at the same position replaces its label.
- Like actions, the method must depend only on the value: it also runs
  inside lookaheads, and its result is memoized with the rule.

Some checks need more than one value: a name defined twice, a `break`
outside a loop. Make those in a second pass over the AST, and report
one at the node it's about with `Birman::Failure.at(node.span, reason)`.
It's a `Failure` like `parse` returns, committed, with `reason` as
its message:

```ruby
def self.check(program)
  seen = {}
  program.each do |let|
    return Birman::Failure.at(let.span, "#{let.name} is already defined") if seen[let.name]

    seen[let.name] = true
  end
  Birman::Success.new(program)
end

case Grammar.parse(source)
in Birman::Success(program) then check(program)
in failure then failure
end
# line 2, column 1: x is already defined
#   let x = 2
#   ^
```

## Linting a grammar

`Grammar.lint` checks a grammar without parsing anything and returns
what it finds, as `Birman::Lint::Problem`s (`kind`, `rule`, `message`;
`to_s` is the message). Nothing runs it for you, so call it from a
test:

```ruby
class Cmp
  include Birman::Grammar
  root :cmp
  rule(:cmp) { seq(match(/\d+/), either("<", "<="), match(/\d+/)) }
  rule(:old) { "x" }
end

puts Cmp.lint
# rule :cmp: "<=" (alternative 2) never matches, since "<" (alternative 1) matches first; put the longer one first
# rule :old isn't reached from root :cmp

assert_empty MyGrammar.lint   # in your test suite
```

Its kinds:

- `:undefined_rule`: a rule names one that doesn't exist, or `root`,
  `ignore` or a `trivia` setting's name isn't a rule. (Parsing raises `ArgumentError` for this
  too, `rule :cmp refers to undefined rule :num`, when it gets there.)
- `:invalid_rule`: a rule whose matcher can't be built (`operators`
  with no levels, say), with the `ArgumentError`'s message.
- `:unreachable_rule`: a rule the grammar's own classes define that
  the root and the ignore rule never reach. Rules from included
  modules, such as `Birman::Rules::Numbers`, aren't reported, since
  you pick from those. A rule you only parse with `root:` counts.
- `:shadowed_alternative`: an alternative of an `either`, `one_of` or
  `|` that never gets tried. That's either because an earlier one never
  fails (`x.maybe`), or because an earlier literal matches wherever it
  would: `"<"` before `"<="`, or `"x"` twice. A word-like literal ends at
  a word boundary, so `"in"` before `"int"` is fine.

- `:unpushed_stack`: a `pop`, `peek`, `drop` or `check(against:)` of a
  stack no rule pushes onto (see
  [Matching what came before](#matching-what-came-before)), which
  always fails or sees `[]`. Not reported when a rule is a custom
  matcher, which might push.

It reports only what it can show from the rules' ASTs, so every problem
is real but not every mistake is found: a regexp, a lookahead, a
custom matcher or a `.check` before an alternative isn't compared.

## Tracing a parse

A `Failure` says where the input went wrong and what would have fit
there. When the question is why the *grammar* went the way it did
(which alternative was tried, which won, what a memo hit replayed, how
a left-recursive rule grew), parse with `trace: true` and print the
result's `trace`:

```ruby
result = Lists.parse("[1, [2, x], []]", trace: true)
puts result.trace
```

```
list 1:1 ✗ committed at 1:9: expected /\d+/ or "[", found "x"
├─ "[" 1:1 ✓ → 1:2
└─ sep_by(item, ",") 1:2 ✗ unwound by commit
   ├─ item 1:2 ✓ → 1:3
   ├─ "," 1:3 ✓ → 1:5
   └─ item 1:5 ✗ unwound by commit
      ├─ /\d+/ 1:5 ✗ found "["
      └─ list 1:5 ✗ unwound by commit
         ├─ "[" 1:5 ✓ → 1:6
         ├─ sep_by(item, ",") 1:6 ✓ → 1:7
         │  ├─ item 1:6 ✓ → 1:7
         │  ├─ "," 1:7 ✓ → 1:9
         │  └─ item 1:9 ✗
         │     ├─ /\d+/ 1:9 ✗ found "x"
         │     └─ list 1:9 ✗
         │        └─ "[" 1:9 ✗ found "x"
         └─ "]" 1:7 ✗ committed: expected /\d+/ or "[" at 1:9
```

Each line is one attempt: a rule call, an `either` alternative, a
`seq` part, a repetition's item or separator, or a literal, with where
it began and, if it matched, where it ended (`→`, after any spacing the
ignore rule skipped). A rule whose body is a `seq` or `either` has its
parts or alternatives as its children; wrappers that only change the
value (`.as`, `.map`, `.action`, `.means`, `.to`, `.text`, `.spanned`)
get no line of their own. A literal is one line, its spacing included.
The top line is the root rule's, with the parse's result.

The result is the one `parse` gives without `trace:` (`==`, `inspect`
and pattern matching ignore the trace, as they ignore `Success#pos`),
and `parse!`, `Grammar#parse` and `Birman.parse` take `trace:` too;
`parse!` puts the trace on `error.failure.trace`. `trace` is `nil` on
an untraced result, and Marshal drops it. `trace.root` is the tree
itself, `Birman::Trace::Node`s (`kind`, `rule`, `description`, `from`,
`to`, `furthest`, `expected`, `notes`, `children`, `origin`), with
character offsets.

What the labels mean:

- **found "x"**: a literal or pattern that didn't match; its line
  already says what it wanted.
- **expected …**: what a label, check or memo hit reports.
- **committed: expected … at L:C**: the part after a commit (`>`) whose
  failure stopped the parse, with what it carried: here `"]"` failed at
  1:7, but the `sep_by` before it had already failed further on, at 1:9.
- **unwound by commit**: an attempt the commit failure ended on its way
  out.
- **rejected by :method**: a `.check` that turned its match down.
- **(memo)**: a rule already tried at that position, answered from the
  memo; it has no children, since the first try is drawn elsewhere.
  When that first try isn't drawn (it was inside a lookahead, say),
  it's drawn under the hit, headed "first tried here, under &word".
- **recover (recovered to ";")**: a `.recover(to: ";")` that failed,
  recorded the error and skipped to the sync point (see
  [Recovering from errors](#recovering-from-errors)). The attempt it
  recovered from is its child. A call answered from the memo replays the
  errors without the label: it's on the first try.
- **(lookahead)**: an attempt made inside `absent`, `present` or the
  guard of `&`. Its failures don't count as getting anywhere.
  **(caught a commit)**: a lookahead whose inside failed after a
  commit, which a lookahead treats as an ordinary failure.
- **round n (seed fails)**, **round n (seed ends at L:C)**: the rounds
  of a left-recursive rule's growth (see
  [Left recursion](#left-recursion)), each matched with the rule's call
  to itself returning the last round's match, the seed. The last round
  says **no further: stops (keeps round n - 1)**.
- **(seed)**, **(seed fails)**: such a call to itself, answered with
  the seed.
- **(this round)**: in indirect left recursion, a rule of the cycle
  already tried in the current round, answered from the round's table.
- **(took the longest from :leader's rounds)**: a rule of a cycle
  entered from outside, which took the longest match the leader's
  rounds gave it because that ended elsewhere than its own; its line
  shows that match, and the attempt it made itself is below.
- **stack ran out**: an attempt open when the input nested too deeply.

`to_s` takes filters, so the tree stays readable on a real grammar:

- `at:` a character offset. Every attempt that reached it (began at or
  before it and matched to it or failed at or past it, lookaheads not
  counting) is expanded, and the other attempts beside it are one line
  each, so the alternatives tried before the one that got there stay
  visible. A run of more than five such lines keeps its first two and
  last two, with `… (n more)` between, so a list of a thousand items
  with an error at the end is a few lines. The default for a `Failure`
  is its `pos`.
- `all: true` expands everything. For a `Success` the default is
  everything to `depth: 4`, which is usually enough to see why the
  wrong alternative won.
- `depth:` how many levels are expanded; below that, `… (n nodes)`.
- `hide:` rules whose calls aren't drawn at all. The default is the
  grammar's ignore rule; `hide: []` shows the spacing too.

Input nested too deeply shows its outermost 5 and innermost 20 levels,
with `… (n levels)` between, unless you pass `all:` or `depth:`.
`inspect` is short: `#<Birman::Trace 35 nodes, failed at 1:9>`.

A traced parse is slower and keeps every attempt in memory, so it's
for finding out why, not for production. It also uses more stack per
level of nesting: the JSON example nests about 220 levels traced, on
the main thread, against about 400 untraced. Untraced parses are
unaffected: `trace: true` picks a different context class once per
parse, and nothing in the untraced path checks for it.

## Without a grammar

For a one-off pattern, skip the class: the combinators are on `Birman`
too, and `Birman.parse` runs a matcher as a whole grammar.

```ruby
B = Birman
date = B.seq(B.match(/\d{4}/), "-", B.match(/\d\d/)).map { _1.join }

B.parse(date, "2026-10")    # => Success("2026-10")
B.parse!(date, "26-10")     # raises Birman::ParseError

B.parse(B.seq("let", B.match(/\w+/)), "let  x", ignore: /\s*/)
# => Success(["let", "x"])
```

`parse` returns `Success`/`Failure` and never raises on bad input, as
`Grammar.parse` does; `parse!` takes `formatter:` too. `ignore:` is a
matcher (a regexp, a string or any matcher) rather than a rule name,
since there's no grammar for a name to refer to; literals skip it, as
in a grammar with `ignore`, but `str` and `match` stay raw, so skip
spacing after them yourself if you need to. Matchers are values, so the grammar built
for one is cached and reused for an equal one.

A matcher works in `case` too: `===` parses the input as `parse` does
with no `ignore:`, true when all of it matches, false for a `Failure`
or anything that isn't a `String`. Another matcher compares equal, as
before, rather than being parsed.

```ruby
case "2026-10"
when date then :date
when B.match(/[a-z]+/) then :word
end                         # => :date
```

The cached grammar is reused here, so a `case` in a loop doesn't
rebuild it.

To drop the `Birman.` prefix, mix `Birman::Combinators` into a class
of your own: `extend` it for matchers held in constants, `include` it
for matchers built by instance methods.

```ruby
class Dates
  extend Birman::Combinators
  DATE = seq(match(/\d{4}/), "-", match(/\d\d/))
  def self.parse(s) = Birman.parse(DATE, s)
end
Dates.parse("2026-10")  # => Success(["2026", "-", "10"])

class Inst
  include Birman::Combinators
  def date = seq(match(/\d{4}/).as(:y), "-", match(/\d\d/).as(:m))
end
Birman.parse(Inst.new.date, "2026-10")  # => Success({y: "2026", m: "10"})
```

The class is just a namespace, not a grammar: matchers have no `parse`
of their own, so run them with `Birman.parse`, and bare strings skip
spacing only when you pass `ignore:`.

`rule` and `lexeme` aren't in `Combinators`, so anything named or
recursive, and `Birman::Rules` (`number`, `identifier`, ...), still
needs `include Birman::Grammar`; so do `keywords` and `.action`/`.check`
with methods of your own (`large_integer` works). A rule reference,
or an action or check naming a method of your own, raises
`ArgumentError` before parsing starts.

## Nodes

`node(:a, :b)` (in any grammar class, from `extend Birman::Nodes`, or
as `Birman.node`) is `Data.define` plus:

- a `span` the parser fills in (`node.span.line`, `.column`, `.text`),
  which equality and pattern matching ignore
- s-expression `inspect`: `(BinOp "+" (Num 1) (Num 2))`

A node can define its own `initialize`, for example to give a field a
default: `node(:name, :args) { def initialize(name:, args: []) = super }`.
The parser and `with` set the span without going through it. (Passing
`span:` to `new` by hand only works for nodes without their own
`initialize`.) `span` can't be a field name, since every node already
has one.

## Text and spans

A span isn't only for nodes. `.text` keeps the source text a matcher
consumed instead of its value, and `.spanned` keeps the value and its
span together:

```ruby
rule(:version) { seq(integer, ".", integer).text }   # "3.14", not [3, ".", 14]
rule(:name)    { identifier.spanned }                 # Spanned("x", span)

case grammar.parse!("x")
in Birman::Spanned(value:, span:) then puts "#{span}: #{value}"   # line 1, column 1: x
end
```

Both end where a node's span would, before the spacing ignored after
the last token: `seq("let", identifier).text` on `let  x   =` is
`"let  x"`. `nocase("select").text` is the input as typed. A `rep`
spans every repetition. A `maybe` that matched nothing gives `""`, or
`Spanned(nil, span)` with an empty span where it looked; put `.spanned`
inside `.maybe` to get `nil` instead. Actions inside still run.

`Spanned` is a `Data`, so `in Spanned(value:, span:)` and
`in Spanned[value, span]` both match it, and `==` compares the span
too (a node's `==` ignores its span). `.text` and `.spanned` keep a
`.as` name from inside and take one from outside, are left out of
`to_ebnf`, and generated parsers give the same values.

## Keeping the trivia

The tree leaves out what the ignore rule skipped: whitespace, and
comments with `Rules::Comments`. A formatter, a refactoring tool or a
doc tool needs that text back, so parse with `trivia: true` and the
result's `trivia` lists it:

```ruby
source = "# header\nlet x = 1 # one\n\n# about y\nlet y = 2\n"
result = Lets.parse(source, trivia: true)   # ignore :spacing, from Rules::Comments
x, y = result.value

result.trivia.before(y).text   # => " # one\n\n# about y\n"
result.trivia.after(y).text    # => "\n"
result.trivia.first            # => #<Birman::Span 1:1 "# header\n">
```

`trivia` is a `Birman::Trivia`, an Enumerable of `Span`s in input
order, one for each stretch of skipped text: the ignore rule's matches
(after literals and lexemes, at the start of the parse, or where a rule
calls it by name), with runs that touch made one. Nothing in between is
lost, so the input is the text outside the runs with the runs put back.

- **Comments around a node.** `before(x)` is the run that ends where
  `x` starts, and `after(x)` the one that starts where it ends (past
  any whitespace `x`'s span left off), or `nil`. `x` is a node, a
  `Spanned` or a `Span`. They're found by position, so nested nodes
  that start at the same token have the same run before them, and one
  run sits between two statements: the comment that ends a line and
  the one about the next line are both in it. Split it at a newline
  where that matters.
- **Spacing taken by another rule.** TOML's ignore rule stops at a
  newline, but inside an array newlines and comments are spacing too,
  which the grammar skips with a `gap` rule of its own. Name rules like
  that with the `trivia` setting, `trivia :gap`, and their matches are
  listed as well. Spacing taken any other way, by a regexp in a token
  or by `Rules::Whitespace`'s `token` helper in a grammar without
  `ignore` (unless `trivia :spacing`), is text like any other.
- **What the parse kept.** A run is listed only if the match that
  skipped it is part of the result: one made by an alternative that
  failed, or inside a lookahead, is dropped with it, a memoized rule's
  come with each use of it, and a left-recursive rule keeps those of the
  match it grew.
- **Errors.** A parse that recovered (see
  [Recovering from errors](#recovering-from-errors)) has its runs on the
  `Failure`, but not those inside an `ErrorNode`'s span, which is the
  error's text; the spacing between the end of that span and where the
  parse picked up is a run. A `Failure` with no value has no trivia.
- **Other options.** With `offset:`, the first run is the spacing at
  the offset. With `consume: false`, the last run can reach past
  `Success#pos`: it's the spacing the parse skipped after its last
  token. `trace: true` works alongside, as do captured stacks.
  `trivia` is `nil` when you don't ask for it, and like `trace` isn't a
  member: `==`, `inspect`, pattern matching and the nodes themselves are
  unchanged, and Marshal drops it.

`parse!`, `Grammar#parse` and `Birman.parse` (whose `ignore:` matcher's
matches are the runs) take `trivia:` too; generated parsers don't (see
[Generating a parser](#generating-a-parser)). It's chosen once per
parse, as tracing is, so a parse without it does no extra work. With
it, the JSON example parses its benchmark about 10% slower, or 40% on
the same JSON pretty-printed, which has a run after nearly every token.

## Up to a terminator

`upto(t)` matches everything before the first place `t` matches, for
block comments, raw blocks and heredoc bodies. Its value is that text,
and `t` is left for what comes next:

```ruby
rule(:comment) { seq(str("/*"), commit, upto("*/"), "*/") }   # ["/*", " a * b ", "*/"]
rule(:heredoc) { seq(str("<<EOS\n"), upto(/^EOS$/), "EOS") }
```

It's `seq(t.absent, any).rep` (as Citrus's `~"*/"` is), without trying
`t` as a matcher at every character:

- A String is the exact text, as `str` takes it, not a literal: no
  keyword boundary, no spacing. A String or a Regexp is found with one
  search (about a thousand times faster on a long comment). A regexp
  sees the whole input, so `^` and lookbehind work.
- Any other matcher (`keyword("end")`, a rule, an `either`) is tried
  at each character, as a lookahead: a commit inside it only means
  "not here".
- It's raw, like `str` and `match`, skipping no spacing. Whatever comes
  next decides: the literal `"*/"` skips spacing after it, `str("*/")`
  doesn't (inside a `spacing` rule's comment, use `str`).
- It matches nothing when `t` is right there (`/**/`), where Citrus's
  fails.
- Where `t` never matches, it fails at the end of the input, as `t`
  would there: `expected "*/", found end of input`. (Citrus's
  succeeds, taking the rest of the input.) A `commit` before it makes
  that the parse's error. For a line comment that may end the input,
  write `upto(/\n|\z/)`.

`to_ebnf` shows it as what it means: `(!"*/" /./m)* &"*/"`. It finds
the first `t`, so nested comments (`/* /* */ */`) need a rule of their
own.

## Matching what came before

A heredoc ends with the word it started with, an XML close tag repeats
its open tag's name, and a raw string `r##"..."##` closes with as many
`#` as it opened with. A regexp can't say that, and nor can a rule on
its own: what it should match depends on what was matched before.
Push what matters onto a named stack, and match against it later:

```ruby
rule(:element) { seq("<", push(:tag, name), ">", content, "</", pop(:tag), ">") }
rule(:raw)     { seq(str("r"), push(:hashes, match(/#*/)), str('"'), upto(close), close) }
rule(:close)   { seq(str('"'), pop(:hashes)) }
rule(:heredoc) { seq(str("<<"), push(:hd, match(/[A-Z]+/)), str("\n"), upto(terminator), terminator) }
rule(:terminator) { seq(str("\n"), pop(:hd), match(/(?=\n|\z)/)) }
```

`<a><b>x</c></a>` fails at the `c`, expecting `"b"`. The heredoc's
terminator checks for the end of the line because `pop` matches its
text and no more: without it, a line reading `FOOBAR` would end
`<<FOO`. The close tag needs no such check, since a `">"` has to
follow.

`pop` and `peek` skip no spacing, so with an `ignore` rule `</a >`
fails at the space. Make the pop a `lexeme` to allow it:

```ruby
rule(:element)     { seq("<", push(:tag, name), ">", content, "</", close_tag, ">") }
lexeme(:close_tag) { pop(:tag) }
```

- `push(:tag, x)` matches `x` and pushes its value onto the stack
  `:tag`, so `x.text` pushes the text it matched. Its value (and `.as`
  name) is `x`'s.
- `pop(:tag)` matches the text on top of the stack, exactly, as `str`
  does (no spacing skipped), and pops it; its value is that text. Where
  the input differs, the error expects the text (`expected "b"`).
  `peek(:tag)` matches it without popping. A top that isn't a String
  raises `ArgumentError` when it's reached.
- `drop(:tag)` pops the top without matching anything.
- All three fail on an empty stack, expecting nothing of their own.
- Stacks are named, so a heredoc inside a tag doesn't disturb the tag,
  and they start empty.

When the match isn't equality (a closing fence of at least as many
backticks as the opening one, a line indented deeper than the last),
give `.check` the stack too, with `against:`. Its method gets the value
and the stack, a frozen Array, bottom first (`[]` when it's empty):

```ruby
rule(:fence)   { seq(push(:fence, match(/`{3,}/)), upto(closing), closing) }
rule(:closing) { seq(str("\n"), ticks.check(:closes?, "a closing fence", against: :fence), drop(:fence)) }
rule(:ticks)   { match(/`{3,}(?=\n|\z)/) }   # alone on the line: "```ruby" closes nothing

def closes?(fence, stack) = fence.size >= stack.last.size
```

Captures follow the parse, not the order things were tried in:

- **Backtracking takes them back.** A push or pop inside an alternative
  that fails, a `rep` pass that's dropped, a `.check` that rejects, or
  anything a commit unwinds through is undone, as if it never matched.
- **Lookaheads only read.** `.absent`, `.present`, `&` and `upto`'s
  terminator see the stacks as they are and leave them so, which is
  what lets `upto(seq(str('"'), peek(:hashes)))` find the end. (So a
  push inside one is gone when it ends: push what you consume.)
- **`recover`** carries on with the stacks as they were where it
  started, when it recovers.
- **`.scoped`** puts the stacks back as they were once its matcher has
  matched, so nothing it pushes leaks into what follows:
  `seq(push(:ind, level), body).scoped`.
- **Memoization.** A rule's match can depend on the stacks, so a rule is
  memoized per state of them: one tried again at the same position with
  the same stacks is answered from the memo (and leaves them as its first
  match did), and with different ones is tried afresh.
- **Left recursion.** A left-recursive rule can use captures anywhere
  but before its call to itself: `seq(push(:x, str("")), expr, "+", term)`
  raises `ArgumentError` on the first parse that gets there, since its
  growth would start from a different state every round. Captures in
  what follows the call (a heredoc inside a `term`) are fine.

A grammar whose rules (and ignore rule) use none of these parses
exactly as it would without them, at the same speed: the stacks are
part of the parse only when the rules use them. A custom matcher that
uses them must say so in its `to_ast` (with one of these nodes), or it
raises `ArgumentError` when it runs. `to_ebnf` shows them as
`push(tag, name)`, `pop(tag)`, `peek(tag)` and `drop(tag)`, and leaves
out `scoped` and the check, as it does any check. A trace (see
[Tracing a parse](#tracing-a-parse)) gives a push and a `scoped` lines
of their own, `push :tag` and `scoped`, over what they matched. Generated parsers
don't support them yet (see [Generating a parser](#generating-a-parser)).

`push`, `pop`, `peek` and `drop` are combinators, so, like `match` and
`upto`, they can't be rule names.

## Pieces

- `Birman::Rules`: `Whitespace`, `Comments`, `Numbers`, `Strings`,
  `Identifiers`
- Grammar settings: `root`, `ignore`, `keywords`, `trivia`. Subclasses
  inherit them; pass `nil` to clear one (`ignore nil`, `keywords nil`)
- `Grammar.parse` returns `Success`/`Failure`; `parse!` raises `ParseError`
  (`parse!(input, formatter: f)` words it your way).
  Input nested too deeply for Ruby's stack is a `Failure` too, with
  `reason` set (see Limits), and so is invalid UTF-8: `reason` is
  "invalid UTF-8", at the first bad byte. Besides a String, `parse`
  takes anything with `to_path` that isn't an IO (a Pathname), whose
  file is read whole as UTF-8 whatever the locale, or anything with
  `read` (an IO, a StringIO, a File), read once from where it is and
  left open; `Failure#input` and the positions are in terms of the
  String read.
  Anything else raises `ArgumentError`.
- `parse(input, root: :rule)` starts at any rule instead of the root,
  which is handy for testing one rule on its own. The rule needn't be
  reachable from the root; its left recursion is checked and grown as
  the root's is, whichever rule of a cycle it is (see
  [Left recursion](#left-recursion)). A name that isn't a rule (even
  `:send`, which is a method) raises `ArgumentError`, `undefined rule
  :send`.

  ```ruby
  Calc::Grammar.parse!("1 + 2 * 3", root: :sum)  # => (BinOp "+" (Num 1) ...)
  ```

- `parse(input, consume: false)` succeeds when a prefix of the input
  matches, rather than all of it, and fails only if the root does (the
  Failure never expects "end of input"). `Success#pos` says where the
  match ended, in characters: where its last token ended, before any
  spacing the grammar ignored after it, so the rest of the input is
  `input[result.pos..]`. Read a header, then stop (with a grammar of
  your own whose `:headers` rule reads them):

  ```ruby
  result = MailGrammar.parse(email, root: :headers, consume: false)
  body = email[result.pos..].sub(/\A\r?\n/, "")
  ```

  `pos` isn't a field of `Success` (it's left out of `==` and
  `inspect`, as a node's span is), so `in Birman::Success(value)` still
  matches.
- `parse(input, offset: n)` starts the parse at character `n` of the
  input instead of the first (Citrus's `offset:`), skipping ignored
  spacing there as it would at the start. Positions still count from
  the start of the input, so `Success#pos`, a `Failure`'s position and
  node spans point into the whole string. Read a header, then parse
  the body from where it ended:

  ```ruby
  header = MailGrammar.parse(email, root: :headers, consume: false)
  body = MailGrammar.parse(email, root: :body, offset: header.pos)
  ```

  The regexps see the whole input: `\A` matches only at 0, not at the
  offset, and a lookbehind can see what's before the offset, as if the
  whole document were being parsed. "End of input" is the real end. An
  offset that's negative or past the end raises `ArgumentError`. Invalid
  UTF-8 anywhere in the input is a `Failure`, before the offset too,
  since a regexp would refuse the whole string.
- `parse(input, trace: true)` attaches a trace of every attempt to the
  result (see [Tracing a parse](#tracing-a-parse)).
- `parse(input, trivia: true)` lists the text the parse skipped (see
  [Keeping the trivia](#keeping-the-trivia)).
- `parse!`, the instance methods, `Birman.parse` (which takes
  `consume:`, `offset:`, `trace:` and `trivia:` but not `root:`, since
  its matcher is the only rule) and generated parsers take the same
  options, except that generated parsers don't take `trace:` or
  `trivia:`.
- `Failure#message(formatter)` takes anything with `#call(failure)`
- `Failure#errors` lists every error a parse that recovered found, and
  `Failure#value` is the tree it built around them (see
  [Recovering from errors](#recovering-from-errors)); without recovery
  they're `[self]` and `nil`
- `rules` lists a grammar's rule names, as Symbols, in declaration
  order: an included module's rules first, in the order the modules
  were included, then the class's own, then a subclass's, which is the
  order Ruby reads them in. Overriding a rule keeps its place, and
  `lexeme`s are rules. `rule?(:name)` says whether a rule is defined.
  Both work on the class and on an instance (`rules` on a rule module
  too).
- `rule(:name)` with no block is the rule's matcher, built once: run it
  with `Birman.parse(matcher, input)`, or compose it with others. A
  name that isn't a rule raises `ArgumentError`, `undefined rule
  :name`, and so does a rule whose matcher can't be built or that takes
  arguments (see [Parameterized rules](#parameterized-rules)).
- `Grammar.to_ast` and `Grammar.to_ebnf` (on an instance too) cover
  every rule: the root, the ignore rule and what they reach, as each is
  first used, then the rest in declaration order. A parameterized rule
  is listed once, with its parameters. `to_ebnf` lists the
  rest after a blank line, so the rules nothing reaches are easy to
  spot. A grammar with no root lists everything in declaration order.
- `Grammar.to_svg(:rule)` and `Grammar.to_html` draw railroad diagrams
  (see [Railroad diagrams](#railroad-diagrams)).
- Rules are methods, so they compose and override through `include`.
  Write your own rule module with `extend Birman::RuleSet`, or
  `include Birman::Grammar` in a module to share rules, nodes and
  combinators; any class that includes it is a grammar. Settings
  (`root`, `ignore`, `keywords`) still go on the class. A rule that
  overrides an included one can call it with `super()`, as in
  `rule(:number) { seq(super(), "..", super()) }`. It must be the
  parenthesised form: a bare `super` raises `ArgumentError` saying so,
  since Ruby can't pass arguments on implicitly from a `define_method`
  method.
- A rule can't be named after a method the grammar relies on (`send`,
  `class`, `match`, `token`, `rules`, or a private helper in one of
  Birman's modules, like `Rules::Strings`'s `decode_escape`), nor after
  a public method of your own. Defining one raises `ArgumentError`
  saying whose method it would replace, instead of silently breaking
  the grammar. Redefining a rule is fine, and so is replacing your
  grammar's own private helpers.

## Railroad diagrams

`Grammar.to_html` draws every rule as a railroad (syntax) diagram on
one self-contained page, and `Grammar.to_svg(:rule)` draws one rule
(the root by default) as a standalone SVG, for a README or docs: an
image with its own styles and background, whose rule boxes don't link
anywhere, having no other diagrams to link to. Both are plain Ruby (no
JavaScript, no dependencies) and work on an instance too.

```ruby
File.write("calc.html", Calc::Grammar.to_html)   # to_html(title: "Calc") to name the page
File.write("sum.svg", Calc::Grammar.to_svg(:sum))
```

Literals (`"let"`, `"select"i`) and regexps are rounded boxes, with
their spaces kept, and rules are square boxes that, on the page, link
to their own diagrams. A commit point is an orange `~` on the track.
Alternatives stack in order, the first on the main line. A repeat
loops back under what it repeats, an optional item has a way over it,
and a bounded repeat notes its count ("2 to 3 times"); `rep(1, 1)` is
just its item, and `rep(0, 0)` draws nothing. Lookaheads ("not
followed by", "followed by"), checks (`check "a real date"`, the
phrase the check's errors use) and labels inside a rule are dashed
boxes captioned with what they are. `upto("*/")` is a dashed "text up
to" box around `"*/"`, drawn as a lookahead because it finds the
terminator without taking it, so `seq("/*", upto("*/"), "*/")` shows
`"*/"` twice. `pop(:tag)`, `peek(:tag)` and `drop(:tag)` are boxes
saying so, `push(:tag, x)` a box captioned "push tag" around `x`, and
`.check(..., against: :tag)` a check captioned with its stack. A node type the renderer doesn't know, such as one a
newer matcher adds, is a box naming the type rather than an error, and
`either()` with no alternatives is a box saying it never matches. A
rule's own label is its name in errors, so the page shows it beside
the rule's name instead of boxing the whole diagram. Actions, `text`, `spanned`, `lexeme` and `quiet` don't change
what's accepted, so only what they wrap is drawn, as in `to_ebnf`, and a
`recover` is drawn as the matcher it wraps. The
page lists the rules in `to_ast` order, with those the root doesn't
reach under a heading of their own.

Colors are CSS custom properties (`--rr-lit`, `--rr-ref`, `--rr-line`
and the rest), with a dark scheme under `prefers-color-scheme`; a page
that embeds a diagram can set its own in `:root { ... }`. Widths come
from character counts in a monospace font, not from font metrics, so a
grammar gives byte-for-byte the same output on any machine, fit to
check in or snapshot. A wide character (CJK, most emoji) still counts
as one, so a literal made of them gets a box that's too narrow.

## Generating a parser

`Grammar.to_ruby` writes a standalone parser: Ruby source with no
dependency on Birman that gives exactly the results `parse` gives
(values, spans, error positions, expected lists and messages).

```ruby
File.write("calc_parser.rb", Calc::Grammar.to_ruby(namespace: "CalcParser"))
require_relative "calc_parser"
CalcParser::Parser.new("print 1 + 2").parse   # => Success or Failure
```

The output is written in the Ruby subset that
[Spinel](https://github.com/matz/spinel) compiles to a native binary.
Add an entry point and compile it:

```ruby
source = Calc::Grammar.to_ruby(namespace: "CalcParser") + <<~RUBY
  result = CalcParser::Parser.new($stdin).parse
  puts result.success? ? result.value.inspect : result.message
RUBY
File.write("calc_parser.rb", source)  # then: spinel calc_parser.rb -o calc
```

Its `parse` takes `consume:` and `offset:` as `Grammar#parse` does, and
`root:` for the rules you name when generating it (besides the grammar's
root, the only other rules kept whole in it):

```ruby
source = Calc::Grammar.to_ruby(namespace: "CalcParser", roots: [:sum])
CalcParser::Parser.new("1 + 2").parse(root: :sum)   # => Success
CalcParser::Parser.new("1 + 2").parse(root: :atom)  # ArgumentError
```

It doesn't take `trace:` (`parse(trace: true)` raises `ArgumentError`,
as any unknown option does). Its results are `Grammar.parse`'s, so trace
a failure it reports with `Grammar.parse(input, trace: true)` on the
grammar it came from. Tracing in the generated code would mean an
instrumented copy of every rule, or a check in every one, costing the
size and speed a generated parser is for. Nor does it take `trivia:`,
for the same reason: get the trivia from `Grammar.parse(input,
trivia: true)`, whose tree is the generated parser's. A grammar's
`trivia` setting is left out of it.

Nodes come out as plain classes under `<namespace>::BirmanRT::Node`,
with the same fields, `span`, `==` and `inspect`. A grammar that
recovers gets the same `errors`, `value` and `ErrorNode`s
(`<namespace>::BirmanRT::ErrorNode`) as `parse` (see
[Recovering from errors](#recovering-from-errors)). Values transformed
with `.map(:sym)`, `.action(:name)` and `.means(v)` compile, as does
`.check(:name, "label")`: an action's (or check's) method is copied from
its source, with the grammar methods it calls
and the constants it reads (`Float::INFINITY` and `Float::NAN` too), so
copying needs the `prism` gem (bundled from Ruby 3.3). So is a node's
`initialize` that only gives fields defaults (see Nodes): each node the
generated parser builds gets the default for a field its value leaves
out, a new one each time, as in Ruby. The generator raises `Birman::Compiler::Error`, naming
the rule, for what it can't translate faithfully:

- `.map { }` blocks (their source is lost) and custom matcher classes
- captured stacks (`push`, `pop`, `peek`, `drop`, `.scoped` and
  `.check` with `against:`, see
  [Matching what came before](#matching-what-came-before)), not yet:
  the error names the first rule that uses one
- regexps using `\A`, `^`, lookbehind, or `\b`/`\B` at their start:
  the generated parser scans from the current position, where those
  would see less of the input than the interpreter's do (not `upto`'s,
  which both search the whole input for)
- regexps with a wide `{m,n}` (more than 16 apart) alongside a
  lookaround, atomic group, backreference or lazy interval: Spinel's
  regexp engine tries every length on those, exponentially. Making the
  repeat atomic on its own, `(?>[a-z]{1,63})`, is allowed
- `.to(Node)` that may leave out a field with no default: named parts
  that miss one, or one value (or a value that may or may not be a Hash
  of fields) for a node with a field past its first that has none
- node classes with methods of their own (a `node(...) { }` body),
  except an `initialize` that takes exactly the fields as keywords,
  gives some literal defaults (nil, true, false, numbers, strings,
  symbols, and arrays and hashes of them) and only calls `super`, as
  `def initialize(name:, args: []) = super` does; and
  names that would clash in the generated code (a node called `Success`,
  a copied constant called `FAIL`, two copied constants of one name,
  rules `:a?` and `:a_3f`, which are both `a_3f` there)
- actions that call `super`, Birman's own API (`keywords`, rules), or
  classes the generated parser won't have, or that read a constant path
  other than `Float::INFINITY` and `Float::NAN` (`Math::PI`; copy it
  into a constant of the grammar)
- actions that call `Integer(...)`, `.hex`, `.oct` or `.to_i` (on
  anything but an Integer literal, since a receiver's type can't be
  told), or name them (`map(&:to_i)`): past 63 bits, in a Spinel
  binary they raise or, where Spinel can't tell the receiver is a
  String, silently give 2**63 - 1. Use `large_integer(text)` or
  `large_integer(text, base)` (`16` for `hex`, `8` for `oct`), which
  Birman gives every grammar: it is `Integer(text, base)` in Ruby, and
  in the generated parser it returns Bignums under Spinel too (from
  Floats as well: exactly, as Ruby's `Integer` does). `.map(:to_i)` is
  fine on a String, an optional String (`.maybe`; nil is 0) or an
  Integer; `.map(:hex)`, `.map(:oct)`, and `.map(:to_i)` on anything
  else (a `recover`'s value too, which may be an `ErrorNode`) are
  refused, as are `send` and `method` with a name that isn't a literal
  symbol. This is a net for the common forms, not a proof:
  `Float(text).round`, `text.to_f.to_int` and whatever else slips past
  it may raise, or give a wrong number without a word. `large_integer`
  takes Integer bases and Floats (truncated) as Ruby does; Rational and
  NaN bases differ (`TypeError`, `FloatDomainError`), a base that isn't
  a number raises `TypeError` as in Ruby 3.3+ (3.2's `Integer` ignores
  it), and in a binary negative bases (Ruby's "prefix or this base")
  raise

```ruby
def json_number(text) = text.match?(/[.eE]/) ? Float(text) : large_integer(text)
```

Actions and `.map(:name)` always run, as in the interpreter, even when
nothing reads their value. The generated parser takes what `parse` takes (a
String, anything with `read`, or a Pathname), in UTF-8 or binary (other
encodings raise `ArgumentError`). It also nests deeper before reporting
"input is nested too deeply": its methods use less stack than the
interpreter's matchers, and a Spinel binary has a 64 MB stack (JSON
arrays nest about 55,000 deep), so input that fails with the interpreter
can parse when compiled. One limit runs the other way: Spinel allows 64
`begin` blocks active at once (and exits the process past that), and
each lookahead (`absent`, `present`, `&`) holds one while its inner
matcher runs, and so does each `recover`. So lookaheads and recovers
nested more than 56 deep, together, are a Failure, "input is nested
too deeply". To allow more, build with a bigger stack
and say so when generating:

```ruby
File.write("p.rb", G.to_ruby(namespace: "P", lookahead_depth: 4000))
# spinel p.rb -o p --cc="cc -DSP_EXC_STACK_MAX=4096"
```

Copied actions are exactly what you wrote, plus a `# @rbs name: untyped`
comment for each parameter, so Spinel takes a seq's mixed parts
(`[3, "*", 4]`) as they come. A method with optional, rest, keyword or
block parameters gets none: give an action that indexes mixed parts
plain parameters. Under Spinel, a string that
isn't valid UTF-8 (JSON's lone `\ud83d`) has the same bytes but
`inspect`s differently, and an `ErrorNode`'s or a `Failure`'s
`inspect` is only checked against the interpreter's under CRuby. Spinel's regexps fold case one character to
one: `nocase("école")` matches `ÉCOLE` in a binary as in Ruby, but
`nocase("straße")` matches `STRASSE` only in Ruby (whose `/i` folds ß
to ss), and the same goes for `match(/straße/i)`.

## Limits

- **Deep nesting.** Each level of nesting in the input uses Ruby
  stack. With default settings a simple nested grammar handles about
  750 levels on the main thread, but only about 250 on other threads
  (Puma, Sidekiq, `Thread.new`). Past that, `parse` returns a `Failure`
  whose `reason` is "input is nested too deeply". To allow more, raise
  Ruby's thread stack sizes when starting the process:

  ```sh
  RUBY_THREAD_VM_STACK_SIZE=16777216 RUBY_THREAD_MACHINE_STACK_SIZE=67108864 ruby app.rb
  ```

  That took the same grammar to about 12,000 levels on a thread. The
  main thread gets less (about 2,000), because its machine stack comes
  from the operating system (`ulimit -s`). A traced parse (see
  [Tracing a parse](#tracing-a-parse)) nests less deeply: the JSON
  example about 220 levels on the main thread, against about 400.
- **Left recursion on both sides.** `expr op expr` groups to the right
  (see [Left recursion](#left-recursion)); write `expr op term` for
  left-associative operators.
- **Changing rules after parsing.** `Grammar.parse` reuses one
  instance per class, so each rule is built once. Defining a rule or
  changing a setting on a class resets that class's instance, but a
  subclass that has already parsed keeps its own: it won't see a rule
  redefined later on its parent. Define rules before parsing, or call
  `Subclass.new.parse(input)` to get a fresh instance.

## Not yet

- Left recursion through cycles with no rule in common (see
  [Left recursion](#left-recursion)); give them a rule in common, or
  use `infix` or `operators`.

## Development

```sh
bin/setup           # install dependencies
bundle exec rake    # tests + rubocop
bundle exec rake spinel   # generated parsers compiled by Spinel vs the interpreter
                          # (SPINEL=/path/to/spinel; skipped if not found)
ruby examples/calc.rb
ruby examples/leftcalc.rb
ruby examples/json.rb
ruby examples/email.rb
ruby examples/toml.rb
ruby examples/query.rb
ruby examples/railroad.rb  # diagrams of every example grammar, in tmp/railroad/
ruby bench/json.rb  # vs JSON.parse, Parslet, Treetop, Citrus (installs them);
                    # also to_ruby, and its Spinel binary if Spinel is found
```

## License

MIT. See [LICENSE.txt](LICENSE.txt).

## The name

Birman is named for Alexander Birman, whose 1970 Ph.D. thesis, *The
TMG Recognition Schema*, was the origin of packrat parsing and parsing
expression grammars.

The cat in the logo is a Birman too.
