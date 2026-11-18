# frozen_string_literal: true

# [file]
# purpose = "Makes a class (or a module of shared rules) a grammar"
# responsibility = "Settings, parse entry points, rule lookup and introspection"
# dependencies = ["Birman::Combinators", "Birman::RuleSet", "Birman::Nodes", "Birman::Context"]
# pattern = "Mixin with class-level DSL"
module Birman
  # Include this to make a class a grammar. The class body also gets
  # `node` (see Nodes), so AST nodes can live beside their rules.
  #
  # Including it in a module makes a module of shared rules: whatever
  # includes that module (a class, or another such module) becomes a
  # grammar too.
  # [module.Grammar]
  # purpose = "include this in a class to make it a grammar"
  # provides = ["rule / lexeme (RuleSet)", "node (Nodes)", "combinators", "settings and parse"]
  # collaborators = ["Context", "Success", "Failure", "ErrorFormatter"]
  module Grammar
    include Combinators

    def self.included(base)
      base.extend(RuleSet)
      base.extend(Nodes)
      base.extend(base.is_a?(Class) ? ClassMethods : Shared)
    end

    # Extended onto a module that includes Grammar.
    module Shared
      def included(base)
        super
        base.include(Grammar)
      end
    end

    # Settings are inherited by subclasses. Passing nil clears an
    # inherited one: `ignore nil`, `keywords nil`.
    # [module.Grammar.ClassMethods]
    # purpose = "Settings and parse entry points on a grammar class"
    # notes = "Settings are inherited by subclasses; pass nil to clear one"
    module ClassMethods
      UNSET = Object.new.freeze

      # The rule a parse starts from.
      # [method.root]
      # params = ["name: Symbol | nil (omit to read)"]
      # returns = "The start rule's name"
      def root(name = UNSET) = setting(:root, name)

      # A rule the parser matches and discards after every literal and
      # lexeme, and at the start of input. Usually :spacing (from
      # Birman::Rules::Whitespace or Comments).
      # [method.ignore]
      # params = ["name: Symbol | nil (omit to read)"]
      # returns = "The ignore rule's name (matched and discarded after literals and lexemes)"
      def ignore(name = UNSET) = setting(:ignore, name)

      # Reserved words, which Birman::Rules::Identifiers won't accept.
      # [method.keywords]
      # params = ["*words: String (none to read; nil to clear)"]
      # returns = "Array of reserved words (Rules::Identifiers rejects them as names)"
      def keywords(*words)
        return setting(:keywords) || [] if words.empty?

        setting(:keywords, words == [nil] ? [] : words.map(&:to_s))
      end

      # Rules whose matches, besides the ignore rule's, a parse with
      # trivia: true lists as trivia: spacing a rule takes by name where
      # the ignore rule doesn't reach (inside brackets, say).
      # [method.trivia]
      # params = ["*names: Symbol (none to read; nil to clear)"]
      # returns = "Array of rule names whose matches are trivia, besides the ignore rule's"
      def trivia(*names)
        return setting(:trivia) || [] if names.empty?

        setting(:trivia, names == [nil] ? [] : names.map(&:to_sym))
      end

      # With a block, defines a rule (see RuleSet#rule). Without one,
      # returns the rule's matcher, built once by the cached instance:
      # run it with Birman.parse, or compose it with other matchers.
      # [method."Grammar.rule"]
      # params = ["name: Symbol", "block: the rule's body (omit to read the rule's matcher)"]
      # returns = "nil when defining; the rule's Matcher when reading"
      # raises = [
      #   "ArgumentError for an undefined rule, one naming one, or one whose matcher can't be built, when reading",
      #   "ArgumentError for a rule that takes arguments, when reading (see Grammar#__instance)"
      # ]
      def rule(name, &) = block_given? ? super : instance.matcher_for(name)

      # These share one instance, so each rule's matcher is built once
      # rather than on every parse. Defining a rule or changing a
      # setting starts a fresh one.
      # [method."Grammar.parse"]
      # params = ["input: String | #read | #to_path, as Grammar#parse", "root:, consume:, offset: as Grammar#parse"]
      # returns = "Success(value) or Failure; see Grammar#parse"
      # notes = "Uses one cached instance; defining a rule or changing a setting resets it"
      def parse(input, **) = instance.parse(input, **)

      # [method."Grammar.parse!"]
      # params = [
      #   "input: String | #read | #to_path, as parse", "root:, consume:, offset: as parse",
      #   "formatter: #call(failure) = ErrorFormatter.new"
      # ]
      # returns = "The parsed value"
      # raises = ["Birman::ParseError", "ArgumentError, as parse"]
      def parse!(input, **) = instance.parse!(input, **)

      # [method."Grammar.to_ast"]
      # returns = "Hash of rule name => AST, for every rule: those reachable from root and ignore first, then the rest"
      # raises = ["ArgumentError for a rule whose matcher can't be built"]
      def to_ast = instance.to_ast

      # [method."Grammar.to_ebnf"]
      # returns = "String: the grammar in PEG-flavored EBNF; rules the root doesn't reach follow a blank line"
      def to_ebnf = instance.to_ebnf

      # [method."Grammar.lint"]
      # returns = "Array of Lint::Problem (kind, rule, message), empty when it finds nothing; see Grammar#lint"
      # notes = "Parses nothing, and raises nothing for a mistake in the grammar: it reports it"
      def lint = instance.lint

      # [method."Grammar.to_svg"]
      # params = ["rule: Symbol = root"]
      # returns = "String: the rule's railroad diagram, a standalone SVG document"
      # raises = ["ArgumentError for an undefined rule, or none given without a root"]
      def to_svg(rule = nil) = instance.to_svg(rule)

      # [method."Grammar.to_html"]
      # params = ["title: String = the grammar's class name"]
      # returns = "String: an HTML page of every rule's railroad diagram, rule references linked"
      def to_html(title: nil) = instance.to_html(title:)

      # A standalone parser for this grammar, as Ruby source: the same
      # results as parse, from code Spinel can compile to a native binary.
      # Its parse takes consume: and offset: as parse does, and root: for
      # the grammar's root or one of roots: (other rules aren't in it).
      # [method."Grammar.to_ruby"]
      # params = [
      #   "namespace: String, the module the parser is defined in (\"CalcParser\")",
      #   "roots: Array of Symbol = [], rules its parse may start at (root:) besides the grammar's root",
      #   "lookahead_depth: Integer = 56, how deeply lookaheads may nest (see Compiler)"
      # ]
      # returns = "String: Ruby source defining <namespace>::Parser (new(input).parse => Success or Failure)"
      # raises = [
      #   "ArgumentError naming a root that isn't a rule",
      #   "ArgumentError for left-recursive cycles with no rule in common, or a cycle that can't grow, as parse",
      #   "Birman::Compiler::Error for what can't be compiled (.map blocks, custom matchers...)",
      #   "Birman::Compiler::Error for actions calling Integer() or to_i: use large_integer"
      # ]
      def to_ruby(namespace:, **) = Compiler.new(self, namespace:, **).to_ruby

      private

      def instance = @instance ||= new

      def setting(key, value = UNSET)
        ivar = :"@#{key}"
        unless value.equal?(UNSET)
          @instance = nil
          return instance_variable_set(ivar, value)
        end
        return instance_variable_get(ivar) if instance_variable_defined?(ivar)

        superclass.public_send(key) if superclass.respond_to?(key)
      end
    end

    def keywords = self.class.keywords

    # [method.rules]
    # returns = "Array of Symbol: every rule's name, in declaration order (see RuleSet#rules)"
    def rules = self.class.rules

    # [method."rule?"]
    # params = ["name: Symbol"]
    # returns = "true if the grammar has a rule of that name"
    def rule?(name) = self.class.rule?(name)

    # [method.rule]
    # params = ["name: Symbol"]
    # returns = "The rule's Matcher, built once (as matcher_for)"
    # raises = ["ArgumentError for an undefined rule, one naming one, or one whose matcher can't be built"]
    def rule(name) = matcher_for(name)

    # Returns Success(value) or Failure(...). Never raises on bad input.
    #
    # input is a String, or anything with read (an IO, a StringIO, a
    # File), read once from where it is and left open, or anything with
    # to_path (a Pathname), whose file is read as UTF-8; see
    # Birman.read_input. The result is in terms of the String read.
    #
    # root: starts the parse at that rule instead of the grammar's root;
    # the rule needn't be reachable from it. Its left recursion is
    # checked, and grown, as the root's is (see left_recursion).
    #
    # consume: false succeeds when a prefix of input matches, rather than
    # all of it, and fails only if the root rule does: the Failure never
    # expects "end of input". Success#pos says where the match ended.
    #
    # offset: starts the parse at that character of input instead of the
    # first, past whatever the ignore rule matches there. Positions
    # (Success#pos, a Failure's, spans) still count from the start of
    # input, and the regexps see all of it: \A matches only at 0, and a
    # lookbehind can see what's before the offset. "End of input" is the
    # real end. Invalid bytes anywhere in input, before the offset too,
    # are a Failure, since a regexp would refuse the whole string.
    #
    # trivia: true lists the runs of input the ignore rule (and the
    # grammar's trivia rules) skipped, on the result (see Trivia).
    # [method.parse]
    # params = [
    #   "input: String | #read | #to_path (see Birman.read_input)",
    #   "root: Symbol | nil = nil (the rule to start at; nil: the grammar's root)",
    #   "consume: Boolean = true (false: a prefix of input may match)",
    #   "offset: Integer = 0 (the character offset to start at; positions still count from 0)",
    #   "trace: Boolean = false (attach a Trace of every attempt)",
    #   "trivia: Boolean = false (attach the skipped runs as a Birman::Trivia)"
    # ]
    # returns = "Birman::Success(value) when all of input parses (or a prefix, with consume: false), else Birman::Failure"
    # raises = [
    #   "ArgumentError for an input that isn't a String and has neither read nor to_path, naming it",
    #   "ArgumentError on the first parse, whatever the input, for no root rule (and no root:)",
    #   "ArgumentError with trivia: true for a trivia setting naming an undefined rule",
    #   "ArgumentError for a root: that isn't a rule of the grammar, naming it",
    #   "ArgumentError for an offset: that isn't an Integer, or is outside the input (checked after the encoding)",
    #   "ArgumentError on the first parse for left-recursive cycles with no rule in common",
    #   "ArgumentError on the first parse for a left-recursive cycle with no base case, or a base case first",
    #   "ArgumentError on the first parse for a reachable rule whose matcher can't be built (unnamed captures...)",
    #   "ArgumentError for a reachable rule naming an undefined rule (\"rule :a refers to undefined rule :b\")",
    #   "ArgumentError for an undefined rule, or left recursion through a custom matcher, when the parse reaches it"
    # ]
    # notes = [
    #   "Bad input never raises: invalid UTF-8 and too-deep nesting are Failures with reason set",
    #   "\"The first parse\" is per root: a root: is checked on its first parse, for what it reaches"
    # ]
    def parse(input, root: nil, consume: true, offset: 0, trace: false, trivia: false) # rubocop:disable Metrics/ParameterLists
      input = Birman.read_input(input)
      analysis = left_recursion(root)
      if (bad = Birman.invalid_byte(input))
        traced = Trace.invalid_input(input, Birman.char_offset(input, bad), ignore_rule) if trace
        return build_failure(input, bad, [], reason: "invalid #{input.encoding}", trace: traced)
      end

      ctx = __context(input, analysis, Birman.byte_offset(input, offset), trace, trivia)
      __match_all(ctx, input, root || root_rule, consume)
    end

    # Returns the value or raises ParseError, worded by formatter.
    # [method."parse!"]
    # params = [
    #   "input: String | #read | #to_path, as parse", "root:, consume:, offset: as parse",
    #   "formatter: #call(failure) = ErrorFormatter.new"
    # ]
    # returns = "The parsed value"
    # raises = ["Birman::ParseError (message from formatter)", "ArgumentError, as parse"]
    def parse!(input, formatter: ErrorFormatter.new, **) = parse(input, **).value!(formatter)

    def matcher_for(name)
      (@matchers ||= {})[name] ||= __build(name) do
        rule = __rule_of(name)
        args = rule == name ? [] : @__instances[name].args
        body = :"__rule_#{rule}"
        raise ArgumentError, "undefined rule :#{name}" unless respond_to?(body, true)
        raise ArgumentError, __no_matcher(rule) if args.empty? && !self.class.rule_params(rule).empty?

        Birman.coerce(send(body, *args))
      end
    end

    # Instances made from one another (each built by the one before)
    # deeper than this are taken to never end: a rule calling itself
    # with ever-larger arguments.
    INSTANCE_DEPTH = 64

    # A parameterized rule's instance: the rule, its arguments, the rule
    # or instance whose matcher was being built when it was made (or
    # nil), its name before any #2, and its number among the rule's.
    Instance = Data.define(:rule, :args, :maker, :title, :number)

    # Internal: what a call of a rule with arguments returns, a Ref to
    # the rule's instance for them (see RuleSet#rule). The instance is a
    # rule of its own, named after the call (wrapped<"(", ")">), so it's
    # memoized, grown when left-recursive, traced and compiled as one;
    # its matcher is built only when something needs it, so a rule can
    # call itself with the same arguments. Arguments are coerced, so
    # "(" and lit("(") give the same instance.
    def __instance(rule, params, args)
      unless args.size == params.size
        raise ArgumentError, "rule :#{rule} takes no arguments, not #{args.size}" if params.empty?

        raise ArgumentError, "rule :#{rule} takes #{params.size} argument#{"s" unless params.size == 1} " \
                             "(#{params.join(", ")}), not #{args.size}"
      end
      args = args.map { Birman.coerce(_1) }
      Ref.new((@__instance_names ||= {})[[rule, args]] ||= __new_instance(rule, args))
    end

    # Internal: the rule an instance was made from, or name itself.
    def __rule_of(name) = @__instances&.[](name)&.rule || name

    # Internal: the instance's number among its rule's, from 1, or nil
    # for a name that isn't an instance. The compiler names it by this.
    def __instance_number(name) = @__instances&.[](name)&.number

    # Internal: the AST of every argument the calls made so far pass.
    def __argument_asts = (@__instances || {}).values.flat_map(&:args).map(&:to_ast)

    # Internal: a parameterized rule's body with a Param standing in for
    # each argument, for showing it once rather than once per instance.
    # Its calls of itself make an instance too (wrapped<open, close>).
    def __template(name)
      (@__templates ||= {})[name] ||= __build(name) do
        Birman.coerce(send(:"__rule_#{name}", *self.class.rule_params(name).map { Param.new(_1) }))
      end
    end

    # Internal: a rule's AST as introspection shows it: a parameterized
    # rule's template's (see __template), any other's matcher's.
    def __rule_ast(name)
      self.class.rule_params(name).empty? ? matcher_for(name).to_ast : __template(name).to_ast
    end

    # Internal: a rule's name as to_ebnf shows it: with its parameters,
    # wrapped<open, close>, when it has some.
    def __rule_title(name)
      params = self.class.rule_params(name)
      params.empty? ? name : :"#{name}<#{params.join(", ")}>"
    end

    # Internal: the rule's matcher with Trace::Probes in it, for a traced
    # parse (see TracingContext). Built once, apart from matcher_for's.
    def __traced_matcher_for(name)
      (@traced_matchers ||= {})[name] ||= Trace::Instrument.call(matcher_for(name), fold: true)
    end

    # { rule_name => ast } for every rule: those reachable from the root
    # (and the ignore rule) first, in first-use order, then the rest in
    # declaration order (see rules).
    # A parameterized rule is there once, as its template (see
    # __template), placed where its first instance is first used.
    def to_ast = __asts.reduce(:merge)

    # The grammar in PEG-flavored EBNF: the reachable rules, then, after
    # a blank line, any the root doesn't reach.
    # [method.to_ebnf]
    # returns = "String: one rule per line, the unreachable ones in a second block"
    def to_ebnf
      __asts.reject(&:empty?).map { |asts| EBNF.call(asts.transform_keys { __rule_title(_1) }) }.join("\n\n")
    end

    # What's wrong with the grammar, found without parsing anything (see
    # Lint): rules naming undefined rules, rules that can't be built,
    # rules of its own the root doesn't reach, and choices with an
    # alternative that can never match. Empty when it finds nothing.
    # [method.lint]
    # returns = "Array of Lint::Problem (kind, rule, message)"
    def lint = Lint.call(self)

    # A rule's railroad diagram (see Railroad), the root's by default.
    # [method.to_svg]
    # params = ["rule: Symbol = root"]
    # returns = "String: a standalone SVG document"
    # raises = ["ArgumentError for an undefined rule, or none given without a root"]
    def to_svg(rule = nil)
      rule ||= self.class.root or raise ArgumentError, "no rule given, and the grammar has no root"
      raise ArgumentError, "undefined rule #{rule.inspect}" unless rule?(rule)

      Railroad.svg(rule, __linked(__rule_ast(rule)))
    end

    # Every rule's railroad diagram on one page, in to_ast order, with
    # the rules the root doesn't reach under a heading of their own.
    # [method.to_html]
    # params = ["title: String = the grammar's class name"]
    # returns = "String: an HTML document"
    def to_html(title: nil)
      asts = __asts.map { |rules| rules.transform_values { __linked(_1) } }
      Railroad.html(*asts, title: title || self.class.name || "Grammar")
    end

    # The grammar's left-call analysis (see LeftRecursion), built on the
    # first parse or to_ruby. It raises then, and every time after, if
    # the grammar has left-recursive cycles with no rule in common, or a
    # cycle that can't grow (see LeftRecursion#check!); later parses only
    # read the ivar. Context reads its leaders, to grow them.
    #
    # entry: a rule parse's root: starts at (or, for to_ruby's roots:,
    # an Array of them). Its analysis is of the rules reachable from the
    # grammar's root and ignore rule, in first-use order as without one,
    # then of the rest the entry reaches, by name: built (and checked)
    # once per entry, and read from a Hash after that. Leaders are
    # chosen in that order, which no entry changes, so every cycle has
    # the same leader whatever the entry, and a generated parser's one
    # set of leaders agrees with every parse's.
    # [method.left_recursion]
    # params = ["entry: Symbol | Array of Symbol | nil = nil (rules a parse may start at, besides the root)"]
    # returns = "LeftRecursion, checked"
    # raises = ["ArgumentError naming an entry that isn't a rule", "ArgumentError, as LeftRecursion#check!"]
    def left_recursion(entry = nil)
      return @left_recursion ||= __left_recursion(nil) unless entry

      (@left_recursions ||= {})[entry] ||= __left_recursion(Array(entry))
    end

    private

    # A rule is a method returning a Ref, so a misspelt or missing rule
    # is a NameError for a method this grammar doesn't have.
    def __missing_rule?(error)
      error.name && !respond_to?(error.name, true) && error.receiver.equal?(self)
    rescue ArgumentError # a NameError raised by hand may have no receiver
      false
    end

    # [reachable, rest]: the rules reachable from the root and the ignore
    # rule, as __reachable_asts orders them (none without a root), and
    # the others in declaration order.
    def __asts
      reachable = self.class.root ? __reachable_asts { matcher_for(_1).to_ast } : {}
      reachable = reachable.keys.map { __rule_of(_1) }.uniq.to_h { [_1, reachable[_1] || __rule_ast(_1)] }
      [reachable, (rules - reachable.keys).to_h { [_1, __rule_ast(_1)] }]
    end

    # An argument as an instance's name shows it: its EBNF, or its class
    # for a custom matcher with no AST.
    def __argument_text(arg)
      EBNF.expr(arg.to_ast, EBNF::CHOICE)
    rescue NoMethodError => e
      raise unless e.name == :to_ast && e.receiver.is_a?(Matcher)

      arg.class.name || arg.class.inspect
    end

    # yield, building rule name's matcher, with what goes wrong worded
    # for the grammar's author. Instances made meanwhile were made by
    # it (see __new_instance).
    def __build(name)
      (@__building ||= []).push(name)
      yield
    rescue NameError => e
      raise unless __missing_rule?(e)

      raise ArgumentError, "rule :#{name} refers to undefined rule :#{e.name}"
    rescue RuntimeError => e
      raise unless e.message.start_with?("implicit argument passing of super")

      # A rule is a method made with define_method, so a bare super
      # (no parentheses) can't pass the arguments on; Ruby refuses it.
      raise ArgumentError, "rule :#{name} calls super without parentheses, which a rule can't, since rules " \
                           "are methods made with define_method; write super() to call the rule it overrides"
    ensure
      @__building.pop
    end

    def __no_matcher(rule)
      "rule :#{rule} takes arguments (#{self.class.rule_params(rule).join(", ")}), so it has no matcher of its own; " \
        "call it from another rule"
    end

    # ast with each reference to an instance as [:ref, name, rule], for
    # Railroad to link to the rule's diagram.
    def __linked(ast)
      case ast
      in [:ref, name] if @__instances&.key?(name) then [:ref, name, __rule_of(name)]
      in Array then ast.map { __linked(_1) }
      else ast
      end
    end

    # Is name a rule, or an instance of one?
    def __rule_defined?(name) = @__instances&.key?(name) || respond_to?(:"__rule_#{name}", true)

    # A new instance of rule for args, named after the call. Two
    # argument lists that read alike (actions don't show) get #2, #3...
    # An instance made while building another records it, so a chain of
    # them past INSTANCE_DEPTH, which would never end, raises instead.
    def __new_instance(rule, args)
      instances = @__instances ||= {}
      title = "#{rule}<#{args.map { __argument_text(_1) }.join(", ")}>"
      maker = @__building&.last
      if __instance_depth(maker) >= INSTANCE_DEPTH
        raise ArgumentError, "rule :#{rule} calls itself with ever-larger arguments, so its instances never end " \
                             "(#{maker} makes #{title}); pass it its own parameters, or other fixed ones"
      end

      name = title.to_sym
      name = :"#{title}##{instances.count { _2.title == title } + 1}" if instances.key?(name)
      instances[name] = Instance.new(rule:, args:, maker:, title:, number: instances.count { _2.rule == rule } + 1)
      name
    end

    # How many instances name is at the end of a chain of, each made
    # while building the one before: 0 for a rule or nil.
    def __instance_depth(name)
      depth = 0
      while (instance = @__instances[name])
        depth += 1
        name = instance.maker
      end
      depth
    end

    def __left_recursion(entries)
      entries&.each do |name|
        next if name.is_a?(Symbol) && respond_to?(:"__rule_#{name}", true)

        raise ArgumentError, "undefined rule #{name.inspect}"
      end
      LeftRecursion.new(__analyzable_asts(entries), ignore: ignore_rule).check!
    end

    # The parse's Context. trivia: true takes the trivia rules' names too.
    def __context(input, analysis, from, trace, trivia)
      rules = [__trivia_rules] if trivia
      __context_class(analysis, trace, trivia).new(input, self, ignore_rule, analysis, from, *rules)
    end

    # trace: true runs a TracingContext, trivia: true a TriviaContext, and
    # rules that use captured stacks a capturing one (or the class that
    # combines them), chosen here once so that a parse without them has
    # no check for them anywhere.
    def __context_class(analysis, trace, trivia = false) # rubocop:disable Style/OptionalBooleanParameter
      return __trivia_context_class(analysis, trace) if trivia

      if analysis.captures?
        trace ? CapturingTracingContext : CapturingContext
      else
        trace ? TracingContext : Context
      end
    end

    def __trivia_context_class(analysis, trace)
      if analysis.captures?
        trace ? CapturingTracingTriviaContext : CapturingTriviaContext
      else
        trace ? TracingTriviaContext : TriviaContext
      end
    end

    # The rules whose matches are trivia: the ignore rule, and those the
    # trivia setting names.
    def __trivia_rules
      names = self.class.trivia.each do |name|
        raise ArgumentError, "undefined trivia rule #{name.inspect}" unless respond_to?(:"__rule_#{name}", true)
      end
      [ignore_rule, *names].compact
    end

    def __match_all(ctx, input, root, consume) # rubocop:disable Metrics
      result = Ref.new(root).match(ctx, ctx.start)
      if result && (!consume || result.pos == input.bytesize)
        if (errors = ctx.recovered) && !errors.empty?
          return Failure.recovered(errors.map(&:failure), value: result.value, trace: ctx.trace, trivia: ctx.trivia)
        end

        return Success.new(value: result.value, input:, byte_pos: ctx.token_end(result.pos), trace: ctx.trace,
                           trivia: ctx.trivia)
      end

      ctx.end_of_input(result.pos) if result
      __failed(ctx, input, ctx.furthest, ctx.expected)
    rescue Committed => e
      __failed(ctx, input, e.pos, e.expected, committed: true)
    rescue SystemStackError
      __failed(ctx, input, ctx.position, [], reason: "input is nested too deeply")
    end

    # The parse's Failure; after recoveries (see Matcher#recover), one
    # listing their errors as well as this last one, with no value.
    def __failed(ctx, input, byte_pos, expected, **)
      errors = ctx.recovered
      return build_failure(input, byte_pos, expected, **, trace: ctx.trace) if errors.nil? || errors.empty?

      Failure.recovered([*errors.map(&:failure), build_failure(input, byte_pos, expected, **)], value: nil,
                                                                                                trace: ctx.trace)
    end

    # As to_ast, leaving out what it can't describe: undefined rules
    # (the parse reports them if it gets there) and rules using a
    # matcher with no to_ast. The analysis takes those to consume input
    # and to call nothing, so a cycle through one is left to
    # Context#memoize, and rules only it refers to aren't analyzed.
    def __analyzable_asts(entries = nil)
      __reachable_asts(entries) do |name|
        next unless __rule_defined?(name)

        matcher_for(name).to_ast
      rescue NoMethodError => e
        raise unless e.name == :to_ast && e.receiver.is_a?(Matcher)
      end
    end

    # { rule_name => yield(rule_name) } for every rule reachable from the
    # root and the ignore rule, in first-use order, then the others
    # reachable from entries (when given, the root may be unset), by
    # name, skipping nil results. The order of a rule never depends on
    # the entries, so neither does a cycle's leader (see left_recursion).
    def __reachable_asts(entries = nil, &)
      rules = __closure([entries ? self.class.root : root_rule, ignore_rule].compact, {}, &)
      if entries
        more = __closure(entries.dup, rules.dup, &).except(*rules.keys)
        rules.merge!(more.sort_by { |name, _| name.to_s }.to_h)
      end
      rules.compact
    end

    # rules, with yield(name) for every rule reachable from queue that it
    # doesn't have yet, in first-use order.
    def __closure(queue, rules)
      while (name = queue.shift)
        next if rules.key?(name)

        rules[name] = yield(name)
        queue.concat(AST.refs(rules[name]))
      end
      rules
    end

    # Kernel#Integer(value, base), for actions: use it instead of Integer
    # or String#to_i in a grammar you'll generate a parser from (see
    # to_ruby). Past 63 bits, a Spinel binary's Integer and to_i raise or
    # give 2**63 - 1; the generated parser's large_integer gives Bignums,
    # as Ruby's does. Bases: Integers, or Floats truncated (Rational and
    # NaN bases differ from Kernel#Integer in a generated parser). A base
    # that isn't a number raises TypeError, as in Ruby 3.3+; Ruby 3.2's
    # Integer ignores it.
    # [method.large_integer]
    # params = ["value: String or Numeric", "base: Integer = 0 (from the prefix, as Integer's)"]
    # notes = "In a Spinel binary too, Floats past 63 bits convert exactly; negative bases raise there"
    # returns = "Integer(value, base)"
    # raises = ["ArgumentError or TypeError, as Kernel#Integer in Ruby 3.3+"]
    def large_integer(value, base = 0)
      raise TypeError, "no implicit conversion from nil to integer" if base.nil?
      unless base.respond_to?(:to_int)
        raise TypeError, "no implicit conversion of #{[true, false].include?(base) ? base : base.class} into Integer"
      end

      Integer(value, base)
    end

    def build_failure(input, byte_pos, expected, committed: false, reason: nil, trace: nil) # rubocop:disable Metrics/ParameterLists
      Failure.new(input:, pos: Birman.char_offset(input, byte_pos), expected: expected.uniq, committed:, reason:,
                  trace:)
    end

    def root_rule = self.class.root || raise(ArgumentError, "#{self.class} has no root rule")
  end
end
