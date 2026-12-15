#!/usr/bin/env raku
# =============================================================================
# Phase 0 探针：RakuAST 类型节点 API 实测（ROADMAP Phase 0）
#
# 六个探测段（docs/ROADMAP.md §Phase 0 清单）：
#   1. Parameter.type —— 参数类型标注提取（:D/:U 后缀、where、默认值、subset）
#   2. VarDeclaration —— 变量声明的 type / 约束 / 初始化器形态
#   3. ApplyInfix / Call::Method —— 赋值左右侧 + 方法接收者链
#   4. multi —— only / proto / multi 在 AST 的形态
#   5. 类型格 —— 静态 ~~ 可比性矩阵
#   6. 失败点登记 —— 已知缺失 API 逐一验证
#
# 原则：不猜 API。每类节点先普查（census），再对候选方法名逐个
# can + try 实调，存在与否、返回什么都如实记录。
#
# 运行（仓库根）：C:/rakudo/bin/raku.exe -Ilib tools/probes/type-api-probe.raku
# 依赖：lib/Reku/Parse（解析口径统一走 Reku::Parse，探针只用 .ast / text-of）
# =============================================================================

use lib $?FILE.IO.parent.parent.add('lib');
use Reku::Parse;

my $deparser = RakuAST::Deparse.new;

# --- 通用工具 ----------------------------------------------------------------

# 全树遍历（CompUnit 没有 .statements，走 visit-children；%seen 防 shared 节点重入）
sub walk-all(RakuAST::Node:D $node, %seen, &f --> Nil) {
    return if %seen{$node.WHICH}++;
    f($node);
    $node.visit-children(-> $c {
        walk-all($c, %seen, &f) if $c.defined && $c ~~ RakuAST::Node
    }) if $node.^find_method('visit-children');
}

sub nodes-of-type(RakuAST::Node:D $root, Mu $type --> List) {
    my @out; my %seen;
    walk-all($root, %seen, -> $n { @out.push($n) if $n ~~ $type });
    @out
}

# 节点类型普查：这篇源码里都出现了哪些 RakuAST 类
sub census(RakuAST::Node:D $root --> Nil) {
    my %h; my %seen;
    walk-all($root, %seen, -> $n { %h{$n.^name}++ });
    say "--- 节点类型普查 ---";
    for %h.sort(*.key) -> $kv {
        say "  {$kv.key} × {$kv.value}";
    }
}

sub deparse-frag($node --> Str) {
    # G2 坑：try{expr;CATCH} 丢值 → $t 恒 Nil（deparse 恒走 fallback）
    my $t;
    try { $t = $deparser.deparse($node); CATCH { default { Nil } } };
    return $t.subst(/\s+/, ' ', :g).substr(0, 90) if $t.defined;
    $node.^name ~ '(deparse 失败)'
}

sub fmt-val($v --> Str) {
    if !$v.defined { 'Nil' }
    elsif $v ~~ RakuAST::Node { 'AST<' ~ deparse-frag($v) ~ '>' }
    elsif $v ~~ Str | Int | Bool | Num { $v.raku }
    elsif $v.WHAT =:= $v { $v.raku }   # 类型对象本体
    elsif $v ~~ Positional {
        'List(' ~ $v.head(4).map({ fmt-val($_) }).join(', ')
              ~ ($v.elems > 4 ?? ', …' !! '') ~ ')'
    }
    else { $v.^name ~ '(' ~ ($v.gist // '').substr(0, 60) ~ ')' }
}

# 对一个节点逐个试方法名：can 过滤存在性，try 实调记录返回值
sub probe-methods($obj, @names --> Nil) {
    my @missing = @names.grep({ !$obj.can($_) });
    for @names.grep(* ∉ @missing) -> $m {
        my $v = try $obj."$m"();
        say "  .$m = " ~ fmt-val($v);
    }
    say "  ✗ 无此方法: " ~ @missing.join(', ') if @missing;
}

# 动态类存在性（::() 对 RakuAST 失效——实测返回 Any，走裸名表）
my %bare-class = (
    'RakuAST::Parameter'            => RakuAST::Parameter,
    'RakuAST::Signature'            => RakuAST::Signature,
    'RakuAST::VarDeclaration::Simple' => RakuAST::VarDeclaration::Simple,
    'RakuAST::Type::Simple'         => RakuAST::Type::Simple,
    'RakuAST::Type::Definedness'    => RakuAST::Type::Definedness,
    'RakuAST::Type::Subset'         => RakuAST::Type::Subset,
    'RakuAST::Sub'                  => RakuAST::Sub,
    'RakuAST::ApplyInfix'           => RakuAST::ApplyInfix,
    'RakuAST::Call::Method'         => RakuAST::Call::Method,
    'RakuAST::Initializer::Assign'  => RakuAST::Initializer::Assign,
);

sub class-exists(Str:D $cn --> Bool:D) { %bare-class{$cn}:exists }

sub line-of-pos(Reku::Parsed:D $p, RakuAST::Node:D $n --> Int:D) {
    my $o = $n.origin;
    ($o.defined && $o.from.defined) ?? $p.line-of($o.from) + 1 !! 0
}

# 无 origin 的节点（如 VarDeclaration::Implicit::Doc::*）取不到原文，如实标注
sub safe-text(Reku::Parsed:D $p, RakuAST::Node:D $n --> Str) {
    my $o = try $n.origin;
    ($o.defined && $o.from.defined) ?? $p.text-of($n) !! '(无 origin，原文不可取)'
}

# 关键类的方法面全量普查（authoritative API 面，不猜名字）
sub dump-method-surface(--> Nil) {
    say "\n═══ 0. 关键类方法面普查 ═══";
    for <RakuAST::Parameter RakuAST::Signature RakuAST::VarDeclaration::Simple
         RakuAST::Type::Simple RakuAST::Type::Definedness RakuAST::Type::Subset
         RakuAST::Sub RakuAST::ApplyInfix RakuAST::Call::Method
         RakuAST::Initializer::Assign> -> $cn {
        next unless class-exists($cn);
        my $c = %bare-class{$cn};
        say "\n$cn:";
        say '  ' ~ $c.^methods(:local).grep({ .name !~~ /^ 'IMPL-' | 'PERFORM-' | 'PRODUCE-' | 'set-' | 'add-' / })
              .map(*.name).sort.join(' ');
    }
}

# --- 1. Parameter 类型提取 ---------------------------------------------------

sub section-parameter(--> Nil) {
    say "\n═══ 1. RakuAST::Parameter 类型提取 ═══";
    my $src = q:to/END/;
        subset Pos of Int where * > 0;
        sub f(Int:D $a, Positional @d, Pos $p,
              Rat $b where * > 0, Str $c = 'x', Int :$e!) { }
        END
    my $p = parse($src, :name<probe1>);
    census($p.ast);
    for nodes-of-type($p.ast, RakuAST::Parameter) -> $param {
        say "\n参数(行 " ~ line-of-pos($p, $param) ~ "): " ~ safe-text($p, $param);
        probe-methods($param, <type coercion-type post-constraint default-value
                              default name kind scope where names target
                              slurpy named optional traits signature-constraint>);
        my $t = try $param.type();
        if $t.defined {
            say "  .type 本体: {$t.^name} / raku=" ~ (try $t.raku);
            probe-methods($t, <name definedness kind compile-time-value base-type definite>);
        }
        # where 子句落点（方法面普查见 .where / .signature-constraint）
        my $w = try $param.where();
        say "  .where = " ~ fmt-val($w);
    }
    # subset 声明节点形态（census 实测：RakuAST::Type::Subset + Trait::Of）
    say "\n--- subset 声明节点（Type::Subset / Trait::Of）---";
    for nodes-of-type($p.ast, RakuAST::Type::Subset) -> $n {
        say "原文(行 " ~ line-of-pos($p, $n) ~ ", Type::Subset): " ~ safe-text($p, $n);
        probe-methods($n, <name base-type definite of-kind constraint where>);
    }
    for nodes-of-type($p.ast, RakuAST::Trait::Of) -> $n {
        say "原文(行 " ~ line-of-pos($p, $n) ~ ", Trait::Of): " ~ safe-text($p, $n);
        probe-methods($n, <type kind trait>);
    }
}

# --- 2. VarDeclaration 形态 ---------------------------------------------------

sub section-vardecl(--> Nil) {
    say "\n═══ 2. VarDeclaration 形态 ═══";
    my $src = q:to/END/;
        my Int $a;
        my $b = 42;
        my Rat $c where { $_ > 0 } = 0.5;
        my Str:D @d;
        our Int $e;
        constant F = 7;
        END
    my $p = parse($src, :name<probe2>);
    census($p.ast);
    my @decls; my %seen;
    walk-all($p.ast, %seen, -> $n {
        @decls.push($n)
          if $n.^name.starts-with('RakuAST::VarDeclaration')
          || $n.^name.starts-with('RakuAST::Constant');
    });
    for @decls -> $d {
        say "\n声明(行 " ~ line-of-pos($p, $d) ~ ", {$d.^name}): "
          ~ safe-text($p, $d);
        probe-methods($d, <scope sigil twigil name desigilname type
                          coercion-type constraint post-constraints initializer
                          default-value is-implicit is-assignment where
                          container-type original-type traits declaration-kind>);
    }
}

# --- 3. ApplyInfix 赋值 + Call::Method 接收者链 -------------------------------

sub section-infix-call(--> Nil) {
    say "\n═══ 3. ApplyInfix 赋值 + Call::Method 接收者链 ═══";
    my $src = q:to/END/;
        my $x = 1;
        $x = $x + 1;
        my %h = a => 1;
        %h<key> = 2;
        my $o = 3;
        $o.bar(4).baz;
        END
    my $p = parse($src, :name<probe3>);
    census($p.ast);
    say "\n--- ApplyInfix ---";
    for nodes-of-type($p.ast, RakuAST::ApplyInfix) -> $n {
        say "原文(行 " ~ line-of-pos($p, $n) ~ "): " ~ $p.text-of($n);
        probe-methods($n, <op infix left right>);
        my $op = try $n.op();
        say "  赋值判断: op=" ~ ($op.defined ?? $op.raku !! 'Nil')
          ~ " → " ~ (($op // '') eq '=' ?? '是赋值' !! '非赋值');
    }
    say "\n--- Call::Method ---";
    for nodes-of-type($p.ast, RakuAST::Call::Method) -> $n {
        say "原文(行 " ~ line-of-pos($p, $n) ~ "): " ~ $p.text-of($n);
        probe-methods($n, <invocant name args args-required quotable-name>);
        # 接收者不在 .invocant（无此方法）——直接看子节点构成
        my @kids;
        $n.visit-children(-> $c { @kids.push($c.^name) if $c ~~ RakuAST::Node });
        say "  子节点: " ~ @kids.join(', ');
    }
    say "\n--- ApplyPostfix（方法调用外壳）---";
    for nodes-of-type($p.ast, RakuAST::ApplyPostfix) -> $n {
        say "原文(行 " ~ line-of-pos($p, $n) ~ "): " ~ $p.text-of($n);
        probe-methods($n, <operand postfix receiver>);
        my $op = try $n.operand();
        say "  .operand = " ~ fmt-val($op);
        my @kids;
        $n.visit-children(-> $c { @kids.push($c.^name) if $c ~~ RakuAST::Node });
        say "  子节点: " ~ @kids.join(', ');
    }
}

# --- 4. only / proto / multi 形态 ---------------------------------------------

sub section-multi(--> Nil) {
    say "\n═══ 4. only / proto / multi 形态 ═══";
    my $src = q:to/END/;
        proto g(|) { * }
        multi g(Int $x) { 1 }
        multi g(Str $x) { 2 }
        only h(Int $x) { 3 }
        sub m(Int $x) { 4 }
        END
    my $p = parse($src, :name<probe4>);
    census($p.ast);
    say "\n--- 例程声明节点 ---";
    for nodes-of-type($p.ast, RakuAST::Sub) -> $s {
        say "原文(行 " ~ line-of-pos($p, $s) ~ "): " ~ $p.text-of($s);
        # .declarator 是 proto/multi/only 的区分点（方法面普查在案）
        probe-methods($s, <name scope multi category prelude signature
                          declarator is-stub>);
    }
    say "\nRakuAST::Multi 类存在? " ~ (class-exists('RakuAST::Multi') ?? '是' !! '否');
}

# --- 5. 类型格：静态 ~~ 可比性 ------------------------------------------------

sub section-lattice(--> Nil) {
    say "\n═══ 5. 类型格：静态 ~~ 可比性 ═══";
    my subset Pos of Int where * > 0;
    say "  类型对象本体: Int:D 是 {(Int:D).^name}，Int:U 是 {(Int:U).^name}";
    say "  方向：\$a ~~ \$b（= \$b.ACCEPTS(\$a)，即「\$a 满足 \$b 吗」）";
    my @pairs =
        [Int, Mu], [Mu, Int], [Int, Int], [Int:D, Int], [Int, Int:D],
        [Int:U, Int], [Int, Any], [Any:D, Int:D], [Pos, Int], [Int, Pos],
        [Pos, Pos], [Rat, Int], [Int(Str), Int], [Int(Str), Str],
        [Int, Int(Str)];
    my $err;
    for @pairs -> $pair {
        my ($a, $b) = $pair.list;
        my $r;
        # 赋值写进 try 内部：表达式在 try 块里处于 sink 上下文会丢值（实测坑）
        try { $r = $a ~~ $b; CATCH { default { $r = 'X::' ~ .^name } } }
        printf "  %-12s ~~ %-12s => %s\n", $a.raku, $b.raku, $r.raku;
    }
}

# --- 6. 失败点登记 ------------------------------------------------------------

sub section-failures(--> Nil) {
    say "\n═══ 6. 失败点登记 ═══";
    my @checks =
        'RakuAST::Macro 类存在'        => { class-exists('RakuAST::Macro') },
        'RakuAST::Multi 类存在'        => { class-exists('RakuAST::Multi') },
        'RakuAST::Subset 类存在'       => { class-exists('RakuAST::Subset') },
        'CompUnit.statements 方法'     => { RakuAST::CompUnit.^can('statements') ?? True !! False },
        'RakuAST::Grammar.parse 方法'  => { RakuAST::Grammar.^can('parse') ?? True !! False },
        'Parameter.type 方法'          => { RakuAST::Parameter.^can('type') ?? True !! False },
        'VarDecl::Simple.type 方法'    => { RakuAST::VarDeclaration::Simple.^can('type') ?? True !! False },
        'ApplyInfix.op 方法'           => { RakuAST::ApplyInfix.^can('op') ?? True !! False },
        'Call::Method.invocant 方法'   => { RakuAST::Call::Method.^can('invocant') ?? True !! False };
    for @checks -> Pair $chk {
        my $ok = False;
        try { $ok = $chk.value(); CATCH { default { $ok = False } } }
        say "  {$chk.key}: " ~ ($ok ?? '✅ 存在' !! '❌ 缺失');
    }
    say "  ⚠ 上表是类级 .can（有 ≠ 实调有效）；实例级实调见各段探针结果：";
    say "    CompUnit.statements 实调 = Nil（无效）；Call::Method.invocant 实调";
    say "    = 无此方法；ApplyInfix.op 实调 = 无此方法（赋值判断要走 .infix）。";
    # 实调佐证：CompUnit 上 .statements 到底什么表现
    my $ast = parse('sub q1(Int $v) { 2 }', :name<probe6>).ast;
    # G2 坑：try{expr;CATCH} 丢值 → $v 恒 Nil（"无此方法"结论可能是假象）
    my $v;
    try { $v = $ast.statements(); CATCH { default { Nil } } };
    say "  CompUnit 实调 .statements: "
      ~ ($v.defined ?? "有值，elems={$v.elems}"
                  !! '无此方法/返回 Nil（取证走 visit-children）');
}

# --- 主流程 -------------------------------------------------------------------

dump-method-surface();
section-parameter();
section-vardecl();
section-infix-call();
section-multi();
section-lattice();
section-failures();
