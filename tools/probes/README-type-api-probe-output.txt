
═══ 0. 关键类方法面普查 ═══

RakuAST::Parameter:
  WHY apply-traits array-shape clear-optionality clear-worries compile-time-value cut-WHY declarator-docs default default-raw default-rw ensure-begin-performed ensure-parse-performed get-implicit-lookups has-check-time-problems has-compile-time-value has-meta-object implicit-lookups-to-begin-time invocant is-declared-optional is-declared-required is-optional is-positional maybe-compile-time-value meta-object multi-invocant named names new optional outer-type owner podifiable promote-worries-to-sorries signature-constraint slurpy sorries stubbed-meta-object sub-signature target traits type type-captures value visit-children visit-traits where worries

RakuAST::Signature:
  arity compile-time-value count ensure-begin-performed ensure-parse-performed get-implicit-lookups has-compile-time-value has-meta-object implicit-invocant implicit-lookups-to-begin-time is-array maybe-compile-time-value meta-object new parameters parameters-initialized provides-return-value returns stubbed-meta-object visit-children

RakuAST::VarDeclaration::Simple:
  WHY allowed-scopes already-declared apply-traits attribute-package bind-constraint can-be-bound-to check-scope claim-implicit compile-time-value container-base-type container-descriptor container-type cut-WHY declaration-kind declaration-name declarator-docs default-scope desigilname dump-markers ensure-begin-performed ensure-parse-performed forced-dynamic generate-lookup get-implicit-declarations get-implicit-lookups has-compile-time-value has-meta-object hoisted-to implicit-lookups-to-begin-time initializer initializer-method is-attribute is-hoisted-to-outer is-lexical is-ro is-simple-lexical-declaration lexical-name maybe-compile-time-value meta-object name needs-sink-call new original-type podifiable replace-scope report-redeclaration return-type scope shape shares-implicit sigil stubbed-meta-object traits twigil type visit-children visit-traits where

RakuAST::Type::Simple:
  build-bind-exception compile-time-value ensure-parse-performed from-identifier from-identifier-list from-identifier-parts has-compile-time-value has-meta-object is-coercive is-native is-resolved maybe-compile-time-value meta-object name needs-resolution new resolution return-type stubbed-meta-object undeclared-symbol-details visit-children

RakuAST::Type::Definedness:
  compile-time-value definite has-compile-time-value has-meta-object is-simple-lexical-declaration maybe-compile-time-value meta-object name new stubbed-meta-object through-pragma visit-children

RakuAST::Type::Subset:
  WHY allowed-scopes apply-traits check-scope claim-implicit compile-time-value cut-WHY dba declaration-kind declaration-name declarator-docs default-scope defuse-stub ensure-begin-performed generate-lookup has-compile-time-value has-meta-object has-stubbed-meta-object hoisted-to is-coercive is-hoisted-to-outer is-lexical is-resolved is-simple-lexical-declaration is-stub lexical-name maybe-compile-time-value meta-object name needs-resolution new of podifiable replace-scope report-redeclaration resolution scope shares-implicit stubbed-meta-object traits undeclared-symbol-details visit-children visit-traits where

RakuAST::Sub:
  allowed-scopes body calculate-sink declarator default-scope get-boundary-sink-propagator is-boundary-sunk is-stub new replace-body sink-calculated

RakuAST::ApplyInfix:
  args colonpairs ensure-begin-performed infix left needs-sink-call new operands operator propagate-sink return-type right visit-children

RakuAST::Call::Method:
  can-be-used-with-hyper clear-worries default-operator-properties ensure-begin-performed get-implicit-lookups has-check-time-problems implicit-lookups-to-begin-time macroish name new promote-worries-to-sorries sorries visit-children worries

RakuAST::Initializer::Assign:
  is-binding

═══ 1. RakuAST::Parameter 类型提取 ═══
--- 节点类型普查 ---
  RakuAST::ApplyInfix × 2
  RakuAST::ArgList × 2
  RakuAST::Block × 1
  RakuAST::Blockoid × 2
  RakuAST::CompUnit × 1
  RakuAST::Infix × 2
  RakuAST::IntLiteral × 2
  RakuAST::Name × 9
  RakuAST::Parameter × 6
  RakuAST::ParameterTarget::Var × 6
  RakuAST::QuotedString × 1
  RakuAST::Signature × 1
  RakuAST::Statement::Expression × 2
  RakuAST::StatementList × 3
  RakuAST::StrLiteral × 1
  RakuAST::Sub × 1
  RakuAST::Trait::Of × 1
  RakuAST::Type::Definedness × 1
  RakuAST::Type::Simple × 7
  RakuAST::Type::Subset × 1
  RakuAST::VarDeclaration::Implicit::Doc::Data × 1
  RakuAST::VarDeclaration::Implicit::Doc::Finish × 1
  RakuAST::VarDeclaration::Implicit::Doc::Pod × 1
  RakuAST::VarDeclaration::Implicit::Doc::Rakudoc × 1
  RakuAST::VarDeclaration::Simple × 6
  RakuAST::WhateverCode::Argument × 2

参数(行 2): Int:D $a
  .type = AST<RakuAST::Type::Definedness(deparse 失败)>
  .default = Nil
  .where = Nil
  .names = List()
  .target = AST<RakuAST::ParameterTarget::Var(deparse 失败)>
  .slurpy = Nil
  .named = Bool::False
  .optional = Bool::False
  .traits = List()
  .signature-constraint = Nil
  ✗ 无此方法: coercion-type, post-constraint, default-value, name, kind, scope
  .type 本体: RakuAST::Type::Definedness / raku=RakuAST::Type::Definedness.new(
  base-type => RakuAST::Type::Simple.from-identifier("Int"),
  definite  => True
)
  .name = AST<RakuAST::Name(deparse 失败)>
  .compile-time-value = Nil
  .base-type = AST<RakuAST::Type::Simple(deparse 失败)>
  .definite = Bool::True
  ✗ 无此方法: definedness, kind
  .where = Nil

参数(行 2): Positional @d
  .type = AST<RakuAST::Type::Simple(deparse 失败)>
  .default = Nil
  .where = Nil
  .names = List()
  .target = AST<RakuAST::ParameterTarget::Var(deparse 失败)>
  .slurpy = Nil
  .named = Bool::False
  .optional = Bool::False
  .traits = List()
  .signature-constraint = Nil
  ✗ 无此方法: coercion-type, post-constraint, default-value, name, kind, scope
  .type 本体: RakuAST::Type::Simple / raku=RakuAST::Type::Simple.from-identifier("Positional")
  .name = AST<RakuAST::Name(deparse 失败)>
  .compile-time-value = Nil
  ✗ 无此方法: definedness, kind, base-type, definite
  .where = Nil

参数(行 2): Pos $p
  .type = AST<RakuAST::Type::Simple(deparse 失败)>
  .default = Nil
  .where = Nil
  .names = List()
  .target = AST<RakuAST::ParameterTarget::Var(deparse 失败)>
  .slurpy = Nil
  .named = Bool::False
  .optional = Bool::False
  .traits = List()
  .signature-constraint = Nil
  ✗ 无此方法: coercion-type, post-constraint, default-value, name, kind, scope
  .type 本体: RakuAST::Type::Simple / raku=RakuAST::Type::Simple.from-identifier("Pos")
  .name = AST<RakuAST::Name(deparse 失败)>
  .compile-time-value = Nil
  ✗ 无此方法: definedness, kind, base-type, definite
  .where = Nil

参数(行 3): Rat $b where * > 0
  .type = AST<RakuAST::Type::Simple(deparse 失败)>
  .default = Nil
  .where = AST<RakuAST::ApplyInfix(deparse 失败)>
  .names = List()
  .target = AST<RakuAST::ParameterTarget::Var(deparse 失败)>
  .slurpy = Nil
  .named = Bool::False
  .optional = Bool::False
  .traits = List()
  .signature-constraint = Nil
  ✗ 无此方法: coercion-type, post-constraint, default-value, name, kind, scope
  .type 本体: RakuAST::Type::Simple / raku=RakuAST::Type::Simple.from-identifier("Rat")
  .name = AST<RakuAST::Name(deparse 失败)>
  .compile-time-value = Nil
  ✗ 无此方法: definedness, kind, base-type, definite
  .where = AST<RakuAST::ApplyInfix(deparse 失败)>

参数(行 3): Str $c = 'x'
  .type = AST<RakuAST::Type::Simple(deparse 失败)>
  .default = AST<RakuAST::QuotedString(deparse 失败)>
  .where = Nil
  .names = List()
  .target = AST<RakuAST::ParameterTarget::Var(deparse 失败)>
  .slurpy = Nil
  .named = Bool::False
  .optional = Nil
  .traits = List()
  .signature-constraint = Nil
  ✗ 无此方法: coercion-type, post-constraint, default-value, name, kind, scope
  .type 本体: RakuAST::Type::Simple / raku=RakuAST::Type::Simple.from-identifier("Str")
  .name = AST<RakuAST::Name(deparse 失败)>
  .compile-time-value = Nil
  ✗ 无此方法: definedness, kind, base-type, definite
  .where = Nil

参数(行 3): Int :$e!
  .type = AST<RakuAST::Type::Simple(deparse 失败)>
  .default = Nil
  .where = Nil
  .names = List("e")
  .target = AST<RakuAST::ParameterTarget::Var(deparse 失败)>
  .slurpy = Nil
  .named = Bool::True
  .optional = Bool::False
  .traits = List()
  .signature-constraint = Nil
  ✗ 无此方法: coercion-type, post-constraint, default-value, name, kind, scope
  .type 本体: RakuAST::Type::Simple / raku=RakuAST::Type::Simple.from-identifier("Int")
  .name = AST<RakuAST::Name(deparse 失败)>
  .compile-time-value = Nil
  ✗ 无此方法: definedness, kind, base-type, definite
  .where = Nil

--- subset 声明节点（Type::Subset / Trait::Of）---
原文(行 1, Type::Subset): subset Pos of Int where * > 0
  .name = AST<RakuAST::Name(deparse 失败)>
  .where = AST<RakuAST::ApplyInfix(deparse 失败)>
  ✗ 无此方法: base-type, definite, of-kind, constraint
原文(行 1, Trait::Of): of Int
  .type = AST<RakuAST::Type::Simple(deparse 失败)>
  ✗ 无此方法: kind, trait

═══ 2. VarDeclaration 形态 ═══
--- 节点类型普查 ---
  RakuAST::ApplyInfix × 1
  RakuAST::ArgList × 1
  RakuAST::Block × 2
  RakuAST::Blockoid × 2
  RakuAST::CompUnit × 1
  RakuAST::Infix × 1
  RakuAST::Initializer::Assign × 3
  RakuAST::IntLiteral × 3
  RakuAST::Name × 5
  RakuAST::RatLiteral × 1
  RakuAST::Statement::Expression × 7
  RakuAST::StatementList × 3
  RakuAST::Type::Definedness × 1
  RakuAST::Type::Simple × 4
  RakuAST::Type::Subset × 1
  RakuAST::Var::Lexical × 1
  RakuAST::VarDeclaration::Constant × 1
  RakuAST::VarDeclaration::Implicit::Doc::Data × 1
  RakuAST::VarDeclaration::Implicit::Doc::Finish × 1
  RakuAST::VarDeclaration::Implicit::Doc::Pod × 1
  RakuAST::VarDeclaration::Implicit::Doc::Rakudoc × 1
  RakuAST::VarDeclaration::Simple × 5

声明(行 1, RakuAST::VarDeclaration::Simple): my Int $a
  .scope = "my"
  .sigil = "\$"
  .twigil = ""
  .name = "\$a"
  .desigilname = AST<RakuAST::Name(deparse 失败)>
  .type = AST<RakuAST::Type::Simple(deparse 失败)>
  .initializer = Nil
  .where = Nil
  .container-type = Nil
  .original-type = AST<RakuAST::Type::Simple(deparse 失败)>
  .traits = List()
  .declaration-kind = "symbol"
  ✗ 无此方法: coercion-type, constraint, post-constraints, default-value, is-implicit, is-assignment

声明(行 2, RakuAST::VarDeclaration::Simple): my $b = 42
  .scope = "my"
  .sigil = "\$"
  .twigil = ""
  .name = "\$b"
  .desigilname = AST<RakuAST::Name(deparse 失败)>
  .type = Nil
  .initializer = AST<RakuAST::Initializer::Assign(deparse 失败)>
  .where = Nil
  .container-type = Nil
  .original-type = Nil
  .traits = List()
  .declaration-kind = "symbol"
  ✗ 无此方法: coercion-type, constraint, post-constraints, default-value, is-implicit, is-assignment

声明(行 3, RakuAST::VarDeclaration::Simple): my Rat $c where { $_ > 0 } = 0.5
  .scope = "my"
  .sigil = "\$"
  .twigil = ""
  .name = "\$c"
  .desigilname = AST<RakuAST::Name(deparse 失败)>
  .type = AST<RakuAST::Type::Subset(deparse 失败)>
  .initializer = AST<RakuAST::Initializer::Assign(deparse 失败)>
  .where = AST<RakuAST::Block(deparse 失败)>
  .container-type = Nil
  .original-type = AST<RakuAST::Type::Simple(deparse 失败)>
  .traits = List()
  .declaration-kind = "symbol"
  ✗ 无此方法: coercion-type, constraint, post-constraints, default-value, is-implicit, is-assignment

声明(行 4, RakuAST::VarDeclaration::Simple): my Str:D @d
  .scope = "my"
  .sigil = "\@"
  .twigil = ""
  .name = "\@d"
  .desigilname = AST<RakuAST::Name(deparse 失败)>
  .type = AST<RakuAST::Type::Definedness(deparse 失败)>
  .initializer = Nil
  .where = Nil
  .container-type = Nil
  .original-type = AST<RakuAST::Type::Definedness(deparse 失败)>
  .traits = List()
  .declaration-kind = "symbol"
  ✗ 无此方法: coercion-type, constraint, post-constraints, default-value, is-implicit, is-assignment

声明(行 5, RakuAST::VarDeclaration::Simple): our Int $e
  .scope = "our"
  .sigil = "\$"
  .twigil = ""
  .name = "\$e"
  .desigilname = AST<RakuAST::Name(deparse 失败)>
  .type = AST<RakuAST::Type::Simple(deparse 失败)>
  .initializer = Nil
  .where = Nil
  .container-type = Nil
  .original-type = AST<RakuAST::Type::Simple(deparse 失败)>
  .traits = List()
  .declaration-kind = "symbol"
  ✗ 无此方法: coercion-type, constraint, post-constraints, default-value, is-implicit, is-assignment

声明(行 6, RakuAST::VarDeclaration::Constant): constant F = 7
  .scope = "our"
  .sigil = "F"
  .name = "F"
  .type = Nil
  .initializer = AST<RakuAST::Initializer::Assign(deparse 失败)>
  .traits = List()
  .declaration-kind = "symbol"
  ✗ 无此方法: twigil, desigilname, coercion-type, constraint, post-constraints, default-value, is-implicit, is-assignment, where, container-type, original-type

声明(行 0, RakuAST::VarDeclaration::Implicit::Doc::Pod): (无 origin，原文不可取)
  .scope = "my"
  .name = "\$=pod"
  .declaration-kind = "symbol"
  ✗ 无此方法: sigil, twigil, desigilname, type, coercion-type, constraint, post-constraints, initializer, default-value, is-implicit, is-assignment, where, container-type, original-type, traits

声明(行 0, RakuAST::VarDeclaration::Implicit::Doc::Data): (无 origin，原文不可取)
  .scope = "my"
  .name = "\$=data"
  .declaration-kind = "symbol"
  ✗ 无此方法: sigil, twigil, desigilname, type, coercion-type, constraint, post-constraints, initializer, default-value, is-implicit, is-assignment, where, container-type, original-type, traits

声明(行 0, RakuAST::VarDeclaration::Implicit::Doc::Finish): (无 origin，原文不可取)
  .scope = "my"
  .name = "\$=finish"
  .declaration-kind = "symbol"
  ✗ 无此方法: sigil, twigil, desigilname, type, coercion-type, constraint, post-constraints, initializer, default-value, is-implicit, is-assignment, where, container-type, original-type, traits

声明(行 0, RakuAST::VarDeclaration::Implicit::Doc::Rakudoc): (无 origin，原文不可取)
  .scope = "my"
  .name = "\$=rakudoc"
  .declaration-kind = "symbol"
  ✗ 无此方法: sigil, twigil, desigilname, type, coercion-type, constraint, post-constraints, initializer, default-value, is-implicit, is-assignment, where, container-type, original-type, traits

═══ 3. ApplyInfix 赋值 + Call::Method 接收者链 ═══
--- 节点类型普查 ---
  RakuAST::ApplyInfix × 2
  RakuAST::ApplyPostfix × 3
  RakuAST::ArgList × 4
  RakuAST::Assignment × 1
  RakuAST::Block × 1
  RakuAST::Blockoid × 1
  RakuAST::Call::Method × 2
  RakuAST::CompUnit × 1
  RakuAST::FatArrow × 1
  RakuAST::Infix × 1
  RakuAST::Initializer::Assign × 3
  RakuAST::IntLiteral × 6
  RakuAST::Name × 2
  RakuAST::Postcircumfix::LiteralHashIndex × 1
  RakuAST::QuotedString × 1
  RakuAST::Statement::Expression × 6
  RakuAST::StatementList × 2
  RakuAST::StrLiteral × 1
  RakuAST::Var::Lexical × 4
  RakuAST::VarDeclaration::Implicit::Doc::Data × 1
  RakuAST::VarDeclaration::Implicit::Doc::Finish × 1
  RakuAST::VarDeclaration::Implicit::Doc::Pod × 1
  RakuAST::VarDeclaration::Implicit::Doc::Rakudoc × 1
  RakuAST::VarDeclaration::Simple × 3

--- ApplyInfix ---
原文(行 2): $x = $x + 1
  .infix = AST<RakuAST::Assignment(deparse 失败)>
  .left = AST<RakuAST::Var::Lexical(deparse 失败)>
  .right = AST<RakuAST::ApplyInfix(deparse 失败)>
  ✗ 无此方法: op
  赋值判断: op=Nil → 非赋值
原文(行 2): $x + 1
  .infix = AST<RakuAST::Infix(deparse 失败)>
  .left = AST<RakuAST::Var::Lexical(deparse 失败)>
  .right = AST<RakuAST::IntLiteral(deparse 失败)>
  ✗ 无此方法: op
  赋值判断: op=Nil → 非赋值

--- Call::Method ---
原文(行 6): bar(4)
  .name = AST<RakuAST::Name(deparse 失败)>
  .args = AST<RakuAST::ArgList(deparse 失败)>
  ✗ 无此方法: invocant, args-required, quotable-name
  子节点: RakuAST::Name, RakuAST::ArgList
原文(行 6): baz
  .name = AST<RakuAST::Name(deparse 失败)>
  .args = AST<RakuAST::ArgList(deparse 失败)>
  ✗ 无此方法: invocant, args-required, quotable-name
  子节点: RakuAST::Name, RakuAST::ArgList

--- ApplyPostfix（方法调用外壳）---
原文(行 4): %h<key> = 2
  .operand = AST<RakuAST::Var::Lexical(deparse 失败)>
  .postfix = AST<RakuAST::Postcircumfix::LiteralHashIndex(deparse 失败)>
  ✗ 无此方法: receiver
  .operand = AST<RakuAST::Var::Lexical(deparse 失败)>
  子节点: RakuAST::Var::Lexical, RakuAST::Postcircumfix::LiteralHashIndex
原文(行 6): $o.bar(4).baz
  .operand = AST<RakuAST::ApplyPostfix(deparse 失败)>
  .postfix = AST<RakuAST::Call::Method(deparse 失败)>
  ✗ 无此方法: receiver
  .operand = AST<RakuAST::ApplyPostfix(deparse 失败)>
  子节点: RakuAST::ApplyPostfix, RakuAST::Call::Method
原文(行 6): $o.bar(4)
  .operand = AST<RakuAST::Var::Lexical(deparse 失败)>
  .postfix = AST<RakuAST::Call::Method(deparse 失败)>
  ✗ 无此方法: receiver
  .operand = AST<RakuAST::Var::Lexical(deparse 失败)>
  子节点: RakuAST::Var::Lexical, RakuAST::Call::Method

═══ 4. only / proto / multi 形态 ═══
--- 节点类型普查 ---
  RakuAST::Block × 1
  RakuAST::Blockoid × 5
  RakuAST::CompUnit × 1
  RakuAST::IntLiteral × 4
  RakuAST::Name × 10
  RakuAST::OnlyStar × 1
  RakuAST::Parameter × 5
  RakuAST::ParameterTarget::Var × 4
  RakuAST::Signature × 5
  RakuAST::Statement::Expression × 9
  RakuAST::StatementList × 7
  RakuAST::Sub × 5
  RakuAST::Type::Setting × 1
  RakuAST::Type::Simple × 4
  RakuAST::VarDeclaration::Implicit::Doc::Data × 1
  RakuAST::VarDeclaration::Implicit::Doc::Finish × 1
  RakuAST::VarDeclaration::Implicit::Doc::Pod × 1
  RakuAST::VarDeclaration::Implicit::Doc::Rakudoc × 1
  RakuAST::VarDeclaration::Simple × 4

--- 例程声明节点 ---
原文(行 1): proto g(|) { * }
  .name = AST<RakuAST::Name(deparse 失败)>
  .scope = "my"
  .signature = AST<RakuAST::Signature(deparse 失败)>
  .declarator = "sub"
  .is-stub = Bool::False
  ✗ 无此方法: multi, category, prelude
原文(行 2): multi g(Int $x) { 1 }
  .name = AST<RakuAST::Name(deparse 失败)>
  .scope = "my"
  .signature = AST<RakuAST::Signature(deparse 失败)>
  .declarator = "sub"
  .is-stub = Bool::False
  ✗ 无此方法: multi, category, prelude
原文(行 3): multi g(Str $x) { 2 }
  .name = AST<RakuAST::Name(deparse 失败)>
  .scope = "my"
  .signature = AST<RakuAST::Signature(deparse 失败)>
  .declarator = "sub"
  .is-stub = Bool::False
  ✗ 无此方法: multi, category, prelude
原文(行 4): only h(Int $x) { 3 }
  .name = AST<RakuAST::Name(deparse 失败)>
  .scope = "my"
  .signature = AST<RakuAST::Signature(deparse 失败)>
  .declarator = "sub"
  .is-stub = Bool::False
  ✗ 无此方法: multi, category, prelude
原文(行 5): sub m(Int $x) { 4 }
  .name = AST<RakuAST::Name(deparse 失败)>
  .scope = "my"
  .signature = AST<RakuAST::Signature(deparse 失败)>
  .declarator = "sub"
  .is-stub = Bool::False
  ✗ 无此方法: multi, category, prelude

RakuAST::Multi 类存在? 否

═══ 5. 类型格：静态 ~~ 可比性 ═══
  类型对象本体: Int:D 是 Int:D，Int:U 是 Int:U
  方向：$a ~~ $b（= $b.ACCEPTS($a)，即「$a 满足 $b 吗」）
  Int          ~~ Mu           => Bool::True
  Mu           ~~ Int          => Bool::False
  Int          ~~ Int          => Bool::True
  Int:D        ~~ Int          => Bool::True
  Int          ~~ Int:D        => Bool::False
  Int:U        ~~ Int          => Bool::True
  Int          ~~ Any          => Bool::True
  Any:D        ~~ Int:D        => Bool::False
  Pos          ~~ Int          => Bool::True
  Int          ~~ Pos          => "X::X::Numeric::Uninitialized"
  Pos          ~~ Pos          => Bool::True
  Rat          ~~ Int          => Bool::False
  Int(Str)     ~~ Int          => Bool::True
  Int(Str)     ~~ Str          => Bool::False
  Int          ~~ Int(Str)     => Bool::True

═══ 6. 失败点登记 ═══
  RakuAST::Macro 类存在: ✅ 存在
  RakuAST::Multi 类存在: ✅ 存在
  RakuAST::Subset 类存在: ✅ 存在
  CompUnit.statements 方法: ✅ 存在
  RakuAST::Grammar.parse 方法: ✅ 存在
  Parameter.type 方法: ✅ 存在
  VarDecl::Simple.type 方法: ✅ 存在
  ApplyInfix.op 方法: ✅ 存在
  Call::Method.invocant 方法: ✅ 存在
  ⚠ 上表是类级 .can（有 ≠ 实调有效）；实例级实调见各段探针结果：
    CompUnit.statements 实调 = Nil（无效）；Call::Method.invocant 实调
    = 无此方法；ApplyInfix.op 实调 = 无此方法（赋值判断要走 .infix）。
  CompUnit 实调 .statements: 无此方法/返回 Nil（取证走 visit-children）
