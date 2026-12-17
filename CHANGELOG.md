## [Unreleased]

### Added

- Captured stacks, for matching against text matched earlier: heredoc
  terminators, XML close tags, raw strings' hashes, fences, indentation.
  `push(:s, m)` pushes `m`'s value onto the stack `:s`; `pop(:s)` and
  `peek(:s)` match its top as exact text, popping it or not; `drop(:s)`
  pops it without matching; `.check(:name, "label", against: :s)` gives
  the check's method the stack too; `.scoped` puts the stacks back once
  its matcher has matched. Backtracking, rejected checks, lookaheads and
  recovery take pushes and pops back, and a rule is memoized per state
  of the stacks. Changing them before a left-recursive rule's call to
  itself raises `ArgumentError`. `Grammar.lint` reports a stack nothing
  pushes onto (`:unpushed_stack`). `to_ruby` doesn't support them yet,
  and raises `Birman::Compiler::Error` naming the rule. `push`, `pop`,
  `peek` and `drop` are combinators now, so they can't be rule names.

- `m.recover(to: t)`, error recovery (Megaparsec's `withRecovery`):
  when `m` fails after a commit, or fails plainly after getting past
  where it started, the failure is recorded as an error, the parse skips
  ahead to where `t` matches and carries on, and a `Birman::ErrorNode`
  (`failure`, and a `span` from `m`'s start to there) stands in the tree
  for `m`'s value. A failure where `m` started is an ordinary one, so a
  list of recovering items still ends at `}` or the end of the input,
  and valid input parses as before. `t` is taken as `upto`'s terminator
  is (a String is exact text), searched for from where `m` failed, not
  consumed, with no spacing skipped; with none, the parse picks up at
  the end of the input. A parse that recovered is a `Failure`, never a
  `Success`: its fields are the first error's, in input order, so
  `message` and `parse!` report that one, and two new readers (not
  members, so `==`, `inspect` and pattern matching are unchanged;
  Marshal keeps `errors`, and `value` only when it holds no node with a
  span) give `errors`, every error sorted by position,
  and `value`, the tree, or `nil` when the parse failed in the end.
  Without recovery `errors` is `[self]` and `value` is `nil`;
  `error.failure.errors` has them all after `parse!`. Errors recorded
  inside something that's backtracked over go with it, so a root that
  fails plainly after recovering reports only its final failure (a
  commit keeps them); a memoized rule's are reported once, and a
  left-recursive rule keeps only those of the match it returns. Over a
  match that recovered, `.map`, `.action` and `.means` don't run and
  pass its value on, and `.check` passes it; `.to(Node)` still builds,
  unless the value doesn't fit the node, which it then passes on as it
  is. An enclosing `either` doesn't try alternatives after a recover
  that recovered, so it belongs on statements and list items, and input
  no alternative starts on needs one of its own that commits
  (`either(stmt, junk_line)`). `to_ast` has a new `[:recover, inner,
  sync]` node, `to_ebnf` and railroad diagrams show the inner matcher,
  the left-recursion analysis and `Grammar.lint` look through it, and a
  trace labels a recovery `(recovered to ";")`. `to_ruby` generates it,
  with the interpreter's results; each active recover holds one of
  Spinel's `begin` blocks, sharing `lookahead_depth:` with lookaheads,
  `.map(:to_i)` over one is refused (its value may be an `ErrorNode`),
  and `inspect` of an `ErrorNode` or `Failure` is checked against the
  interpreter's only under CRuby. Generated parsers for grammars without
  `recover` are byte-for-byte unchanged. Only in grammars that use
  `recover`, eight more runtime method names (`record_error`,
  `replay_errors`, `rollback_to`, `take_errors`, `parse_result`,
  `parse_failure`, `recovered_failures`, `known_keys?`) are refused as
  names of copied actions, and `ErrorNode` as the name of a node class
  or copied constant. Interpreted parses of grammars without `recover`
  are a few percent slower (TOML example about 3%, JSON within noise),
  from tracking the error log.
- `Grammar.lint` (on an instance too) checks a grammar without parsing
  anything, returning `Birman::Lint::Problem`s (`kind`, `rule`,
  `message`): rules naming undefined rules, and a `root` or `ignore`
  that isn't a rule (`:undefined_rule`); rules whose matcher can't be
  built (`:invalid_rule`); rules the grammar's own classes define that
  the root and ignore rule don't reach, leaving included modules' rules
  out (`:unreachable_rule`); and choice alternatives that are never
  tried, after one that never fails or a literal that's a prefix of
  theirs, `"<"` before `"<="` (`:shadowed_alternative`). A word-like
  literal's keyword boundary is taken into account, so `"in"` before
  `"int"` isn't reported. It reports only what it can show, so a
  regexp, lookahead, custom matcher or check isn't compared. Every
  example grammar lints clean.
- `parse(input, trace: true)` (on `Grammar.parse`, `Grammar#parse`,
  `parse!`, `Birman.parse` and `Birman.parse!`) attaches a
  `Birman::Trace` of the parse's attempts to the result, as
  `result.trace`: every rule call, `either` alternative, `seq` part,
  repetition item and literal tried, with where each began and ended, in
  the detail Parslet's `error_tree` gives. Memo hits are labeled
  `(memo)` and point at the first call (`Node#origin`); a left-recursive
  rule's growth shows each round, its seed and the round that stopped,
  and indirect cycles' `(this round)` and `(took the longest from
  :leader's rounds)` answers are labeled too. `puts result.trace` draws
  it as a tree, filtered so it stays readable: `to_s(at:, all:, depth:,
  hide:)` expands the attempts that reached `at:` (a `Failure`'s `pos`
  by default) and shows the others beside them on one line each (a run
  of more than five keeps its first and last two, with `… (n more)`
  between), a `Success` is drawn to `depth: 4`, and the ignore rule is
  hidden unless `hide: []`. The result is exactly the untraced one:
  `trace` isn't a member, so `==`, `inspect` and pattern matching are
  unchanged; Marshal drops it (`Failure` gains its own
  `marshal_dump`/`marshal_load` for that); `parse!` puts it on
  `error.failure.trace`; it's `nil` untraced and on results built by
  hand. Invalid UTF-8 gets a one-node trace. A traced parse is slower,
  keeps every attempt, and nests less deeply (the JSON example about 220
  levels on the main thread, against about 400), still returning a
  `Failure` with `reason` past that, its trace drawn as the outermost 5
  and innermost 20 levels. Untraced parses don't change, in results or
  speed: the context class is picked once per parse. Generated parsers
  don't trace (`parse(trace: true)` raises `ArgumentError`; trace with
  `Grammar.parse`, whose results they share), and neither does
  `Matcher#===`.
- `operators(operand, *levels)`, a precedence table (Citrus has none;
  Pratt's method): each level is a Hash with exactly one of `prefix:`,
  `postfix:`, `left:` or `right:` (an operator or an Array of them,
  anything `lit` takes) and a `node:` class, tightest level first.
  `operators(atom, { right: "**", node: BinOp }, { prefix: "-", node: Neg }, { left: ["*", "/"], node: BinOp })`
  parses `-2 ** 2` as `-(2 ** 2)` and `2 ** -3` as `2 ** (-3)`, since
  a prefix operator takes an operand at its own level or tighter, and
  `2 ** 3 ** 2` as `2 ** (3 ** 2)`. Binary nodes have exactly the
  fields `op`, `left` and `right`, prefix and postfix ones `op` and
  `operand`, and each node's span covers its whole subexpression. The
  operators of one table are tried by maximal munch (a String operator
  after every longer one it is a prefix of, so `["|", "||"]` reads
  `||` whole). A prefix operator is quiet in errors, and where a
  binary or postfix operator could go the error says "operator"
  (`(1 + 2` expects "operator or `)`"). A prefix operator that
  matches nothing counts as no match, and a postfix or binary step
  that consumes nothing ends the loop, and so does a right-associative
  one that matches nothing where its climb began. A table with no levels, a level
  that isn't a Hash, has an unknown key, has none or more than one of
  the four fixities, no operators or no `node:`, or a node whose
  fields aren't the ones above, raises `ArgumentError` when `operators`
  is called. `to_ast` shows which tokens may appear, not precedence,
  as `PRE* operand (POST / IN PRE* operand)*` with no new node types
  (a table without postfix levels groups the binary choice, as
  `infix`'s did), and `to_ebnf` shows the same. It's approximate for a
  contrived table: a postfix and a binary operator sharing text (`!`
  and `!=`), or an operand that can itself start with a prefix token.
  `to_ruby` generates it.
- `examples/calc.rb` has unary minus and right-associative `**`,
  written with `operators`: `-2 ** 2` is `-(2 ** 2)`, a `Neg` node.
- `Matcher#===`, so a matcher works in `case` (Citrus's `Rule#===`):
  `case input when date then ...` parses the input with the matcher as
  the whole grammar, as `Birman.parse` does with no `ignore:`, true
  when all of it matches. A `Failure` is false, and so is anything that
  isn't a `String`, so a `case` never raises on an input the matcher
  can't take. Another matcher compares equal, as before, rather than
  being parsed. The grammar built for the matcher is cached, so a
  `case` in a loop doesn't rebuild it.
- `nocase("select")`, a literal matched in any case (Citrus's backtick
  strings): `SELECT`, `Select` and `select` all match. It's a literal
  otherwise, skipping trailing spacing, with the keyword boundary when
  word-like in ASCII (`nocase("is")` doesn't match the start of
  `island`), and usable wherever one goes
  (`one_of(nocase("asc") => :up)`). Its value is the text as written
  in the grammar, `"select"`, whatever case the input used. It folds
  as Ruby's `/i` does, and the match is as long as the input
  (`nocase("straße")` matches the seven bytes of `STRASSE`; a Spinel
  binary folds one character to one, so there it doesn't). Errors and
  `to_ebnf` show it as `"select"i`; `to_ast` has a new `[:istr, text]`
  node for it (`[:lexeme, [:istr, ""]]` when empty), nullable only
  when empty, and `to_ruby` generates it. Anything but a String raises
  `ArgumentError`.
- `parse(input, root: :rule)` starts at any rule instead of the
  grammar's root, reachable from it or not (Citrus's `root:`). That
  rule's left recursion is checked on its first parse and grown, and
  no cycle's leader depends on where the parse starts. A name that
  isn't a rule raises `ArgumentError`, `undefined rule :name`.
- `parse(input, consume: false)` succeeds when a prefix of the input
  matches (Citrus's `consume:`), and fails only if the root rule does,
  never expecting "end of input". `Birman.parse` and `Birman.parse!`
  take it too, but not `root:`.
- `Success#pos`, where the match ended, in characters, before any
  spacing ignored after its last token. It isn't a `Data` member, so
  `in Birman::Success(value)` and `==` are unchanged; a `Success` built
  by hand has none (`nil`).
- `parse(input, offset: n)` starts the parse at character `n` of the
  input (Citrus's `offset:`), past the ignored spacing there. Positions
  still count from the start of the input, `\A` matches only at 0, a
  lookbehind sees what's before the offset, and "end of input" is the
  real end. An offset outside the input raises `ArgumentError`
  (invalid input is still a `Failure` first). `parse!`, the instance
  methods, `Birman.parse` and `Birman.parse!` take it too.
- `to_ruby(roots: [...])` generates a parser whose `parse` takes
  `root:` (the grammar's root or one of `roots:`; anything else raises
  `ArgumentError`), `consume:` and `offset:`, giving the interpreter's
  results, `Success#pos` included.
- `parse` takes an IO-like input besides a String (as Citrus does):
  anything with `read` (an IO, a StringIO, a File) is read once, from
  where it is, and left open, and a Pathname's file is read as UTF-8,
  so invalid bytes in it are a `Failure` as in a String. `parse!`,
  `Birman.parse`, `Birman.parse!` and a generated parser's `new` take
  the same, and `Failure#input`, `Success#pos` and the positions are in
  terms of the String read. Anything else raises `ArgumentError` naming
  it, where a StringIO raised `NoMethodError` before.
- `rules`, every rule's name as a Symbol, in declaration order
  (Citrus's `rule_names`): an included module's rules first, in the
  order the modules were included, then the class's own, then a
  subclass's. That's the order Ruby reads them in, and the reverse of
  its method lookup, so a rule that overrides another comes after it;
  the override keeps the rule's place rather than moving it. `lexeme`s
  count. `rule?(:name)` says whether a rule is defined (Citrus's
  `has_rule?`). Both work on the class and on an instance, and `rules`
  on a module of rules too.
- `rule(:name)` with no block returns the rule's matcher (Citrus's
  `rule(:name)`), built once as `matcher_for` builds it, to run with
  `Birman.parse` or compose with other matchers. An undefined rule, or
  one whose matcher can't be built, raises `ArgumentError` as the
  first parse would. On a module of rules, which has no grammar to
  build one in, it raises `ArgumentError`, `no block given for rule
  :name`, in place of Ruby's "tried to create Proc object without a
  block". `rules`, `rule` and `rule?` are now methods the grammar
  relies on, so a rule can't take those names.
- `to_ast` and `to_ebnf` cover every rule, not only the ones the root
  and ignore rule reach: those first, in first-use order as before,
  then the rest in declaration order. `to_ebnf` lists the rest after a
  blank line, aligned among themselves, so the reachable rules read
  exactly as they did. A rule whose matcher can't be built raises
  `ArgumentError` from `to_ast`, as `rule(:name)` does. A grammar with
  no root lists everything in declaration order instead of raising.
  Both work on an instance (`to_ebnf` didn't). Generated parsers are
  unchanged: `to_ruby` still compiles only what its roots reach.
- `x.text` and `x.spanned`, the source text or the span of any
  sub-match, without a node. `x.text`'s value is the text `x` consumed,
  as a String, ending where a node's span would: before the spacing
  ignored after its last token (`seq("let", name).text` on `let  x   =`
  is `"let  x"`), trailing whitespace trimmed as a span's is.
  `x.spanned`'s is `Birman::Spanned(value:, span:)`, a `Data` pairing
  `x`'s value with the `Birman::Span` a node would get, matchable as
  `in Spanned(value:, span:)` or `in Spanned[value, span]`; its `==`
  compares the span too. Each keeps `x`'s `.as` name and takes one after
  it. A `rep` spans every repetition; a `maybe` that matched nothing
  gives `""`, or `Spanned(nil, span)` with an empty span where it looked
  (`x.spanned.maybe` gives `nil` instead). Actions inside still run,
  read or not. `to_ast` has `[:text, inner]` and `[:spanned, inner]`
  nodes, `to_ebnf` shows neither, `Birman.parse` runs them, and
  `to_ruby` generates them, with a `Spanned` class in the runtime (so a
  node class can't be named `Spanned`, as it couldn't be `Span`). The
  internal `Birman::Lit` and `Birman::Nocase` now name their member
  `str`, as `Str` does: a member named `text` hid `.text` on literals.
- `upto(t)`, the text before the first place `t` matches (Citrus's
  `~"end"`), for block comments, raw blocks and heredoc bodies:
  `seq(str("/*"), upto("*/"), "*/")`. It leaves `t` for what comes
  next and skips no spacing, as `str` and `match` don't. A String is
  exact text, as `str` takes it (no keyword boundary), and a String or
  Regexp is found with one `byteindex`, so on a long comment it's about
  a thousand times faster than `seq(t.absent, any).rep`; a regexp sees
  the whole input, so `^` and lookbehind work. Any other matcher is
  tried at each character as a lookahead, where a commit only means
  "not here". Unlike Citrus's, it matches nothing when `t` is right
  there (`/**/`), and where `t` never matches it fails at the end of
  the input, as `t` would there (`expected "*/", found end of input`),
  rather than taking the rest. `to_ast` has a new `[:upto, t]` node,
  nullable, calling what `t` calls where it starts; `to_ebnf` shows
  `(!"*/" /./m)* &"*/"`; `Birman.upto` works without a grammar; and
  `to_ruby` generates it, allowing in its regexp the `\A`, `^`,
  lookbehind and leading `\b` it refuses in `match`, since both search
  the whole input. `upto` is now a method the grammar relies on, so a
  rule can't take that name.
- Railroad diagrams, drawn from `to_ast` in plain Ruby (no JavaScript,
  no new dependencies). `Grammar.to_svg(:rule)` is one rule's diagram
  as a standalone SVG document, the root's when no rule is given: an
  image (`role="img"`) with its own styles and a background in the
  diagram's colors, so its dark-scheme lines stay legible on a light
  page, and with rule boxes that aren't links, there being no other
  diagrams to go to. A name that isn't a rule raises `ArgumentError`,
  `undefined rule :name`, as `parse(root:)` does, and so does a missing
  argument on a grammar with no root (`no rule given, and the grammar
  has no root`). `Grammar.to_html(title:)` is a page of every rule's
  diagram, in `to_ast` order, under the grammar's class name (or
  "Grammar" for an anonymous class) unless titled. The rules the root
  doesn't reach follow a "Not reachable from the root" heading, which a
  grammar with no root leaves out. Each rule is a `#rule-name` anchor,
  and every rule reference in a diagram links to it; the page's
  diagrams aren't `role="img"`, which would hide those links from
  screen readers. Literals (`"select"i` for `nocase`) and regexps are
  rounded boxes, rules square ones, and a commit point is an orange `~`
  on the track. Runs of spaces in a box are kept (`xml:space` and
  `white-space: pre`), not collapsed, since its width counts them, so
  `"a   b"` and an `/x` regexp's indentation draw as written (a newline
  as a space). A choice stacks its alternatives in order, the first on
  the main line, and `either()` with none is a box saying it never
  matches. `*`, `+` and `?` are the usual loop and bypass, and other
  bounds note their count under the loop ("2 to 3 times", "up to 4
  times", "exactly 3 times"), but `rep(1, 1)` is just its item and
  `rep(0, 0)` draws nothing. Lookaheads, guards (`x.absent & y` draws
  "not followed by" x, then y, and `x.present & y` one "followed by"
  x, then y), checks and labels inside a rule are dashed boxes
  captioned with what they are: a check by the phrase its errors use
  (`check "a real date"`, from `.check(:real_date?, "a real date")`),
  as `to_ast` has no method name, and a label by its name, a Symbol
  one (`label(:op)`) as if a String. `upto(t)` is a "text up to" box
  around `t`, dotted as a lookahead is, since `t` is found and not
  taken: `seq("/*", upto("*/"), "*/")` draws `"*/"` twice, once in the
  box and once after it. A rule's own label, under any
  wrappers, isn't boxed, since it names the whole rule; the page shows
  it beside the rule's name. Actions, `text`, `spanned`, `lexeme` and
  `quiet` are drawn as what they wrap, as `to_ebnf` prints them. An AST
  node type the renderer doesn't know is a box naming the type, without
  its parts, so matchers added later draw without raising. Colors are
  CSS custom properties set through `:where(:root)`, so a page's own
  `:root` rule overrides them wherever it comes, with a
  `prefers-color-scheme: dark` palette, and every `var()` also names
  its light color for renderers without custom properties (librsvg).
  Box widths come from character counts in a monospace font, so the
  output is deterministic and in whole pixels; a wide character still
  counts as one. Literals and labels are quoted as `inspect` would, but
  with printable characters as themselves whatever
  `Encoding.default_external` is (`"école"`, not `"\u00E9cole"` under
  `LANG=C`). Both work on an instance too, and `to_svg` and
  `to_html` are now methods the grammar relies on, so a rule can't take
  those names. `examples/railroad.rb` draws every example grammar.

### Changed

- `infix` is now a one-level `operators` table, so the two agree.
  Values, spans, errors, `to_ast` and `to_ebnf` are as they were, but
  `infix` with no operators now raises `ArgumentError` when the rule is
  built, and so does a node without `op`, `left` and `right` fields (or
  `nil`), with a new message (`a left: node needs exactly the fields
  op, left and right`, or `an operators level needs a node` for
  `nil`); `to_ruby` raises that `ArgumentError` where it raised an
  error of its own.

### Fixed

- A rule naming an undefined rule (`seq("x", item)` with no rule
  `item`) raised a bare `NameError` from inside Birman on the first
  parse. It's now `ArgumentError`, `rule :top refers to undefined rule
  :item`.

- A Pathname was read in `Encoding.default_external`, not as UTF-8:
  `read_input` checked `read` before `to_path`, and `Pathname#read` is
  `File.read`. Under a UTF-8 locale that happened to work; under
  `LANG=C` the file came back US-ASCII, so a valid non-ASCII file was a
  `Failure` with `reason` "invalid US-ASCII", and so was an invalid
  one, instead of "invalid UTF-8". Anything with `to_path` that isn't
  an IO is now read whole as UTF-8, before `read` is considered, in
  `Birman.read_input` and the generated parser's `BirmanRT.read_input`
  alike. A File has both and is still read from its current position,
  neither rewound nor closed, and a StringIO is read as before.
- `to_ebnf` quoted literals with `inspect`, which escapes non-ASCII
  when `Encoding.default_external` isn't Unicode, so the same grammar
  printed `"école"` under a UTF-8 locale and `"\u00E9cole"` under
  `LANG=C`. Literals (and `nocase`'s `"..."i`) now keep every printable
  character as itself, escaping only quotes, backslashes and
  unprintable characters as `inspect` does (`"\"\\\t"`), whatever the
  locale. Railroad diagrams share the quoting.
- `infix` with an operator and an operand that both match nothing
  looped forever; the step that consumes nothing now ends the loop.
- A rule that overrides an included one and calls it with a bare
  `super` now raises `ArgumentError`, `rule :number calls super
  without parentheses, ... write super() to call the rule it
  overrides`, instead of Ruby's `RuntimeError` about implicit argument
  passing from `define_method`. `super()` works as before, in the
  interpreter and in a generated parser, and the README now says to
  write it that way.
- A node built from a match that consumed nothing just after a lexeme's
  spacing (`seq(num, seq.to(Empty))` on `1 `) raised `NoMethodError` in
  the interpreter, and had a span ending before it began in a generated
  parser. Its span is now empty, where the match was made.

- A generated parser's Spinel binary no longer raises `TypeError`
  ("cannot store Integer into an Array[String]") when an action, check,
  or a method they call indexes a seq's value whose parts have different
  types: `seq(int, "*", int).action(:multiply)` with
  `def multiply(parts) = parts[0] * parts[2]`. Spinel typed the
  parameter by the parts it could see and converted the Array on the
  call. Copied methods now say their parameters are untyped, in an
  inline RBS comment (`# @rbs parts: untyped`), so CRuby runs them as
  before. Methods with optional, rest, keyword or block parameters
  are left as written (Spinel ignores a signature with the first two).
- A `seq` of named parts inside a `rep` (or `sep_by`) inside another
  `seq` whose value would drop it now raises `ArgumentError` naming the
  lost names, as it already did through `maybe`, `label` and `either`:
  `seq(n.as(:n), seq(",", n.as(:n)).rep)` silently gave `{n: "1"}`,
  with every later `:n` gone. Name the repetition
  (`seq(",", n.as(:n)).rep.as(:rest)`), keep one part of it
  (`seq(",", only(n.as(:rest))).rep`), or use `sep_by(n.as(:n), ",")`.
  `to_ruby` raises the same way.

- A parse that enters a left-recursive cycle at a rule other than its
  leader (`parse(root:)` at one, or a grammar whose own path into the
  cycle starts at one, as an assignment target that's a member access)
  got a shorter match than the paper's semantics give, since the leader
  had grown over what that rule needed: `sum = terms; terms = sum op
  product / product` entered at `terms` couldn't parse `1 + 2`. Now
  each of a cycle's other rules keeps its longest match from the
  leader's rounds, and a parse entering there gets that (or the rule's
  own match with the others' kept ones, if it gets further: so a
  `commit` in it can now fail where it used to fail plainly). Generated
  parsers do the same.
  Where Birman still differs from the paper (two rules of a cycle with
  base cases of their own, a rule whose match shrinks as the leader
  grows, a cycle that can go round matching nothing), the README's
  Left recursion section says how.

## [0.3.0] - 2026-10-23

### Breaking

- **A chain of `>>` is one seq**, however it's grouped:
  `a.as(:x) >> (b.as(:y) >> c.as(:z))` gives `{x:, y:, z:}`, like
  `(a.as(:x) >> b.as(:y)) >> c.as(:z)`, and `a >> (b >> c)` gives
  `[a, b, c]`, not `[a, [b, c]]`. A seq built any other way
  (`seq(...)`, or with a `commit` or `only`) is one part on either side
  of `>>` or `>`, as in `seq(x, y)`: `seq(a, b) >> c` is `[[a, b], c]`
  rather than `[a, b, c]`, `(seq(a, commit, b) >> c) | d` backtracks
  when `c` fails instead of committing to it,
  `seq("[", only(x), "]") >> y` keeps `y`, and a stored
  `pair = seq(k.as(:k), v.as(:v))` gives `pair >> z` as `[{k:, v:}, z]`.
  Where a value changed, write the seq you mean: `seq(a, b, c)` for the
  flat one, `seq(a, commit, b, c)` to commit to `c`, or `a >> seq(b, c)`
  for `[a, [b, c]]`.
- **The first parse builds every rule reachable from the root and the
  ignore rule**, so a rule whose matcher can't be built (`.captures` on
  a pattern with no named groups, say) raises `ArgumentError` then, even
  if the input never reaches it. Fix or remove such rules. An undefined
  rule still raises only when reached.
- **`to_ast` has a `[:lexeme, inner]` node**: inner, then the ignore
  rule. Lexeme rules show as one (`lexeme(:num) { match(/\d+/) }` was
  `[:pat, "/\\d+/"]`), and so does an empty literal
  (`[:lexeme, [:str, ""]]`). Literals with text are still
  `[:str, text]`. Code that walks `to_ast` needs to handle the new node.
  `to_ebnf` is unchanged.
- **`left_recursion` can't be a rule name**: it's a method of every
  grammar now, and defining the rule raises `ArgumentError`. Rename it.

### Added

- Direct left recursion. A rule that calls itself before consuming
  input, `rule(:expr) { either(seq(expr, "-", term), term) }`, is grown
  from a seed (Warth et al., 2008), so `3-4-5` parses as `(3-4)-5`, with
  a node per level whose span covers it. Errors say what the last
  attempt needed (`1-` expects a term after the `-`), and `to_ruby`
  generates parsers that do the same. `expr op expr` groups to the
  right (`3-(4-5)`): see the README's Left recursion section. A
  left-recursive rule with no alternative that doesn't start with
  itself (it could never match), or with one before an alternative that
  does (it would never grow), raises `ArgumentError` on the first parse
  and in `to_ruby`, saying how to fix it.
- Indirect left recursion, through a cycle of rules
  (`sum -> terms -> sum`). Each cycle grows from a seed at its leader,
  as pegen does: the first rule that every way round it passes through.
  The checks above cover the whole cycle. A parse that enters a cycle
  at another rule gets a shorter match than growing from there would:
  see the README's Left recursion section.
- `examples/leftcalc.rb`: `examples/calc.rb` with its arithmetic written
  as left recursion instead of `infix`, giving the same trees.
- `Grammar.to_ruby(namespace:)` generates a standalone parser, as Ruby
  source Spinel can compile to a native binary, that agrees with
  `parse` on values, spans and errors. Differential tests check the
  README grammar, `examples/calc.rb` and `examples/json.rb` against the
  interpreter (`rake test`, and `rake spinel` for the compiled
  binaries). Actions and `.map(:name)` run even when nothing reads
  their value, as in the interpreter.
- Generated parsers support nodes whose `initialize` gives fields
  defaults, `node(:name, :args) { def initialize(name:, args: []) = super }`,
  as the README shows. Each node is built with the default for any
  field its value leaves out (named parts, captures, a single value, or
  a Hash known only at parse time), written where it's built so a `[]`
  default is a new Array for every node. The `initialize` must take
  exactly the fields as keywords, with literal defaults, and only call
  `super`; `to_ruby` refuses anything more, naming the node and what it
  does.
- Copied actions may read `Float::INFINITY` and `Float::NAN` (and
  `-Float::INFINITY`). Other constant paths are still refused.
- Matchers without a grammar class. The combinators are available on
  `Birman` (`Birman.seq`, `Birman.str`, `Birman.match`...), and
  `Birman.parse(matcher, input, ignore: nil)` and `Birman.parse!` run
  one as a whole grammar, returning `Success`/`Failure` as
  `Grammar.parse` does. `ignore:` takes a matcher, not a rule name. A
  matcher that refers to a rule, or whose `.action`/`.check` names a
  method only a grammar of your own would have, raises `ArgumentError`
  before parsing.
- `either` passes on a name all its alternatives share:
  `seq(either(a.as(:x), b.as(:x)), c.as(:y))` gives `{x:, y:}`.
  Generated parsers agree.
- `match(re).captures`: the value is a Hash of `re`'s named groups,
  `{date: "1979-05-27", time: nil}`, with Symbol keys, in order, and
  `nil` for a group that didn't match, so
  `match(MOMENT).captures.to(Moment)` needs no action re-matching the
  text. A regexp with no named groups, or a name used twice, raises
  `ArgumentError`. Generated parsers support it (reading the groups by
  number, as Spinel's scanner needs), building nodes from it directly.
- `sep_by(x, sep, trailing: true)` (and `sep_by1`) allows one separator
  after the last item, as in TOML's `[1, 2,]`. A list of none still
  can't be just a separator. After a trailing separator the item is
  still expected, so `[1, x` reports `expected value or "]"`; without
  `trailing`, `[1,]` still reports `expected value`. Generated parsers
  support it.
- `.check(:name, "label")`, a semantic predicate: the grammar's method
  `name` gets the value and returns truthy to accept it. A falsy result
  is an ordinary failure, "expected label", where the match began, so
  it backtracks (the furthest failure still wins) and commits only
  inside a committed `seq`. Generated parsers support it too.
- Ways to transform a value without a block, so a grammar can be plain
  data (groundwork for compiling grammars later):
  - `.map(:to_i)` calls that method on the value. The Symbol is kept,
    not turned into a Proc; from `.map(&:to_i)`, just delete the `&`.
  - `.action(:json_number)` passes the value to a grammar method, which
    may be private and which subclasses can override.
  - `.means(v)` replaces the value with `v`: `lit("null").means(nil)`.

  `.map { }` blocks still work.
- `Birman::Failure.at(span, reason)`, for checks made in a second pass
  over the AST: a committed `Failure` at the start of a node's span,
  whose message is the reason. The README's Checks section shows one.
- `large_integer(value, base = 0)`, for actions: `Integer`, but a
  generated parser's gives Bignums in a Spinel binary too, where
  `Integer`, `String#to_i`, `#hex` and `#oct` raise past 63 bits, or
  silently give 2**63 - 1 when Spinel can't tell the receiver's type.
  `to_ruby` refuses actions that call any of those (or `send` them by a
  computed name), and `.map(:hex)`, `.map(:oct)`, and `.map(:to_i)` on
  values that may not be Strings. `examples/json.rb` uses it for
  integers and `\u` escapes.
- `examples/email.rb`, RFC 5322 email addresses (addr-spec, with UTF-8
  and nested comments): a grammar with no ignore rule. It's checked
  against the generated parsers too.
- `examples/toml.rb`, TOML 1.0, parsing to Hashes, Times, Dates and the
  rest in two passes: the grammar reads a flat list of statements, and
  a second pass builds the Hash and rejects tables or keys defined
  twice, additions to inline tables and arrays, and dates that don't
  exist, reporting each at its node's span. It's tested against a slice
  of the official toml-test suite (`test/toml-test`), and its generated
  parser against the interpreter, Spinel binary too.
- `examples/query.rb`, a GitHub-style search query (lookahead, implicit
  AND, a custom error formatter), with an evaluator that filters
  records and a compiler to a SQL condition for ActiveRecord's `where`.

### Changed

- Left recursion is found from the grammar, not the input. A grammar
  with cycles that have no rule in common raises `ArgumentError` on its
  first parse, whatever the input, and so does `to_ruby`, naming them:
  `left recursion through cycles with no rule in common isn't
  supported: :a -> :a; :b -> :b (each rule can call the next without
  consuming input)`. Before, any left recursion raised, and only when
  some input reached it, naming one rule. Through a custom matcher with
  no `to_ast` it's still found only then, with the old message.
- Names can't be dropped silently. The same `.as` name twice in one
  `seq`, or a `seq` of named parts or a `.captures` (seen through
  `maybe`, `label`, `quiet`, `check`, `&`, `either`, `between` and
  `only`, but not `rep`, `sep_by` or a transform) inside a `seq` whose
  value would drop it, raises `ArgumentError` when the matcher is
  built. Name the inner seq with `.as`, or list its parts in the outer
  one. A rule reference still keeps its names to itself.
- `examples/toml.rb` reads `inf` and `nan` as `Float::INFINITY` and
  `Float::NAN`, and builds a local time as a `Moment` with no date (its
  `initialize` defaults `date` and `offset` to nil) rather than a
  separate `Clock` node.
- The library's own rules (`maybe`, `keyword`, `one_of`, `sep_by`,
  `Rules::Numbers`, `Rules::Strings`) and both examples no longer use
  blocks. EBNF output is unchanged; about 4% fewer allocations per JSON
  parse.
- Internal: the block matcher `Birman::Action` is now `Birman::Map`;
  `Birman::Action` is the `.action(:name)` matcher.

### Fixed

- A commit failure inside a rule, caught by `present` or a guard where
  the lookahead began, said only that the rule was expected
  (`expected r1 or "b"`), where the same failure without the commit,
  and the generated parser, said what the rule expected there
  (`expected "a", "c" or "b"`). Now it says that too.
- A lexeme (and a literal) skips the ignore rule of the grammar running
  it, as a bare string always has. Before, it kept the ignore rule of
  wherever it was built: none when built outside a grammar, another
  grammar's when reused, and a parent's old one in a subclass that had
  already parsed when the parent's `ignore` changed.
- `parse` raised `ArgumentError` on invalid UTF-8 (from the regexps).
  It's now a `Failure` at the first invalid byte, with `reason` "invalid
  UTF-8" (or "invalid US-ASCII", and so on, for input in other
  encodings), so `parse!` raises `ParseError`. The bytes before it are
  valid, so line and column point at it as usual. Generated parsers do
  the same.
- A rule reached from several alternatives at one position repeated its
  expectations on every memo hit, growing the list as 3^n (a 16-deep
  grammar took 7 seconds). Merging one in now skips expectations
  already recorded, in the interpreter and in generated parsers;
  `Failure#expected` and error messages are unchanged.
- A rule named after a private helper of one of Birman's rule modules
  (`Rules::Strings`'s `decode_escape`) silently replaced it; it now
  raises `ArgumentError`, as Grammar's and Combinators' private methods
  already did, and a test lists every private method Birman gives a
  grammar, so a new one can't slip through. The error now says why the
  name is taken: a method Birman relies on, one every Ruby object has,
  or one of the grammar's own.
- Generated parsers called the wrong method when a rule named `ref` or
  `skip` had a part named like another rule's method (rule `:ref`'s
  choice was `ref_pat`, as was rule `:pat`'s entry), and kept a rule's
  value in the same variable as a part of another rule (`:a_pat`'s and
  `:a`'s `a_pat`). Rules whose names meet in the generated parser (`:a?`
  and `:a_3f`) are refused, and copied action methods can no longer
  replace the runtime's `input` or `invalid_input`.
- A node with no fields, `Empty = node`, built with `.to` drops the
  value: `seq("(", ")").to(Empty)` gives `(Empty)` with its span.
  Before, `parse` raised `TypeError` when the value wasn't a Hash, and
  `to_ruby` refused it or, for `.means({})`, generated
  `Empty.new(, span(p, q))`, a syntax error.

## [0.2.2] - 2026-10-17

- **Faster:** about 1.75x on the JSON benchmark (159 KB: 0.37s to 0.21s),
  from allocating 60% fewer objects per parse: no temporary arrays in
  failure tracking, a per-rule memo table instead of `[rule, pos]` keys,
  a plain `Match` class instead of `Data`, and literals checked in place
  instead of sliced out. No API changes.
- API documentation as TOML comment blocks in `lib/`, and a Limits
  section in the README.

## [0.2.1] - 2026-10-17

- **Fixed:** `rep` and `maybe` over something that can match empty.
  An empty first match now counts, so `match(/a*/).rep(1)` accepts `""`
  and `match(/a*/).maybe` gives `""` instead of `nil`. After real
  matches, an empty one still just ends the repetition. (A plain
  `.rep` over such a matcher now gives `[""]` on empty input, not `[]`.)
- **Fixed:** a `label` now replaces the low-level expectations when its
  matcher succeeds without consuming anything, as it already did when
  the matcher failed: `str("a").maybe.label("prefix") >> str("b")` on
  `"x"` reports `expected prefix or "b"`.

## [0.2.0] - 2026-10-17

- **Added:** `one_of` takes a hash mapping literals to the values they
  produce: `one_of("true" => true, "false" => false, "null" => nil)`.
- **Added:** `only(x)` inside `seq` makes that part the sequence's
  whole value; the other parts must still match but are dropped:
  `seq("[", commit, only(sep_by(value, ",")), "]")`. Its `.as` name, if
  any, passes outward. Using it twice, mixing it with other `.as`
  names, or using it outside `seq` raises `ArgumentError`.
- **Changed:** a bare string is a literal everywhere a matcher goes, not
  just inside `seq`, `either` and the other helpers. A string used as a
  rule body (`rule(:semi) { ";" }`) or after `>>`, `|`, `&` or `>` now
  skips trailing spacing and, if word-like, is a keyword. Before, it
  matched exactly those characters, so `seq(semi, "x")` failed on
  `"; x"`. Use `str("...")` for the old exact match.

## [0.1.0] - 2026-10-17

First release: a small PEG parser library for Ruby 3.2+.

- **Grammars** are classes that `include Birman::Grammar`. Rules are
  methods (`rule(:name) { ... }`), so they compose and override through
  `include`, and a module that includes `Birman::Grammar` can share
  rules between grammars. Settings: `root`, `ignore` (a rule matched and
  discarded between tokens, usually `:spacing`) and `keywords`, all
  inherited and clearable with `nil`.
- **Combinators**: `seq`, `either`, `one_of`, `maybe`, `rep`,
  `absent`/`present`, `&` guards, `sep_by`, `between`, `parens`,
  left-associative `infix`, `label`, `quiet`, `map`, plus operator forms
  (`>>`, `|`, `&`, `>`). Bare strings in `seq`/`either` are literals that
  skip trailing spacing; word-like ones are keywords.
- **Captures and nodes**: `.as(:key)` names parts of a sequence and
  `.to(Node)` builds a node from them. `node(:a, :b)` defines immutable
  `Data` AST nodes with a source `span` (line, column, text), which
  equality ignores; nodes may define their own `initialize`.
- **Commit points**: `seq("let", commit, ...)` (or `a > b`) makes a
  failure after the commit end the parse with an error at that spot.
  Lookaheads contain commits; `rep` and `maybe` don't.
- **Packrat memoization**, with failure diagnostics replayed from the
  memo so cached results report errors correctly. Linear-time matching
  on non-ASCII input (byte offsets internally, character offsets in the
  API).
- **Results**: `parse` returns `Success`/`Failure` and doesn't raise on
  bad input, including input nested too deeply for Ruby's stack;
  `parse!` raises `ParseError`. Failures carry position, expectations
  and a pluggable formatter (`Failure#message(formatter)`,
  `parse!(input, formatter:)`).
- **Grammar mistakes fail loudly**: left recursion raises naming the
  rule, as do rule names that would replace a method the grammar relies
  on (`send`, `match`, `token`, ...) and a `commit` at the start of a
  `seq`.
- **Built-in rules**: `Birman::Rules::Whitespace`, `Comments`,
  `Numbers`, `Strings` and `Identifiers`.
- **Introspection**: `Grammar.to_ast` and `Grammar.to_ebnf`.
- `examples/calc.rb`: a small language with an interpreter, as a
  complete worked example.
