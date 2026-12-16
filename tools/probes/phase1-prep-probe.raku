#!/usr/bin/env raku
# =============================================================================
# Phase 1 前置探针：Types 落地直接要用的 API 细节（phase0-notes §7 的补充）
#
# 探什么：
#   1. RakuAST::Name 的字符串化口径（.name / .canonicalize / .str？）
#   2. Parameter 的参数名取法（.names vs .target）
#   3. returns / has-return-value 的形态
#   4. 字面量节点类 → 推断类型（IntLiteral/RatLiteral/StrLiteral/…）
#   5. 常见表达式推断：Var::Lexical 的 name、coerce 上下文、my-with-init 推断
#   6. subset 声明在符号表怎么登记（Type::Subset 的 resolution）
# 运行：C:/rakudo/bin/raku.exe -Ilib tools/probes/phase1-prep-probe.raku
# =============================================================================

use lib $?FILE.IO.parent(2).add('lib');
use Reku::Parse;

my $deparser = RakuAST::Deparse.new;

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

sub line-of-pos(Reku::Parsed:D $p, RakuAST::Node:D $n --> Int:D) {
    my $o = $n.origin;
    ($o.defined && $o.from.defined) ?? $p.line-of($o.from) + 1 !! 0
}

# 1. Name 字符串化
say "═══ 1. RakuAST::Name 字符串化 ═══";
{
    my $p = Reku::Parse::parse('my Int $x; sub f() { }; f;', :name<n1>);
    for nodes-of-type($p.ast, RakuAST::Name) -> $n {
        my @cands = <canonicalize name str desigilname text grow>;
        my @have = @cands.grep({ $n.can($_) });
        my $out;
        for @have -> $m {
            my $v = try $n."$m"();
            $out ~= " .$m=" ~ ($v // 'Nil');
        }
        say "无此方法: " ~ @cands.grep(* ∉ @have).join(',') ~ " | $out";
    }
}

# 2. 参数名：names vs target
say "\n═══ 2. 参数名取法 ═══";
{
    my $p = Reku::Parse::parse('sub f(Int $a, Bool $c?, Str :$b!) { }', :name<n2>);
    for nodes-of-type($p.ast, RakuAST::Parameter) -> $param {
        my $target = $param.target;
        my $tn = try $target.name;
        say "names=" ~ $param.names.raku ~ " | target.name=" ~ ($tn // 'Nil')
          ~ " | target=" ~ $target.^name;
    }
}

# 3. returns 形态
say "\n═══ 3. returns / 返回值声明 ═══";
{
    my $src = "sub f() returns Int \{ 1 }\nsub g() \{ 2 }\nsub h() returns Str:D \{ 'x' }\n";
    my $p = Reku::Parse::parse($src, :name<n3>);
    for nodes-of-type($p.ast, RakuAST::Sub) -> $s {
        my $sig = $s.signature;
        my $rv = try $sig.provides-return-value;
        my $ret = try $sig.returns;
        say $p.text-of($s);
        say "  provides-return-value=" ~ ($rv // 'Nil').raku
          ~ " | returns=" ~ ($ret.defined ?? $ret.^name !! 'Nil');
        if $ret.defined && $ret.can('name') {
            my $rn = try $ret.name;
            say "  returns.name = " ~ ($rn // 'Nil') ~ " (" ~ $ret.^name ~ ")";
        }
    }
}

# 4. 字面量节点 → 推断
say "\n═══ 4. 字面量节点类 ═══";
{
    my $src = q:to/END/;
        my $a = 42;
        my $b = 3.14;
        my $c = "hi";
        my $d = True;
        my $e = Nil;
        my $f = [1, 2];
        my $g = 'x' x 3;
        my $h = 5 + 6;
        END
    my $p = Reku::Parse::parse($src, :name<n4>);
    for nodes-of-type($p.ast, RakuAST::Initializer::Assign) -> $init {
        my @kids; my %seen;
        $init.visit-children(-> $c { walk-all($c, %seen, -> $k { @kids.push($k) }) });
        my $lits = @kids.grep({ .^name.ends-with('Literal') }).map(*.^name).unique;
        say "init 子树字面量类: " ~ ($lits.elems ?? $lits.join(', ') !! '(无)') ~
            " | 分支类: " ~ @kids.grep({ .^name ~~ /'Infix'|'Assignment'/ }).map(*.^name).unique.join(', ');
    }
}

# 5. Var 引用形态
say "\n═══ 5. Var::Lexical / 名称节点 ═══";
{
    my $p = Reku::Parse::parse('my $x = 1; say $x;', :name<n5>);
    for nodes-of-type($p.ast, RakuAST::Var::Lexical) -> $v {
        my $n = try $v.name;
        say "Var::Lexical .name=" ~ ($n // 'Nil') ~ " raku=" ~ (try $v.raku // 'nil');
    }
    my $nm = nodes-of-type($p.ast, RakuAST::Name).first;
    if $nm {
        my $pn = try $nm.plain-name;
        my $cn = try $nm.canonicalize;
        say "Name plain-name=" ~ ($pn // 'Nil') ~ " canonicalize=" ~ ($cn // 'Nil');
    }
}

# 6. Type::Subset resolution（subset 登记后的静态解析）
say "\n═══ 6. Type::Subset resolution ═══";
{
    my $src = "subset Pos of Int where * > 0;\nsub f(Pos \$p) \{ }\n";
    my $p = Reku::Parse::parse($src, :name<n6>);
    for nodes-of-type($p.ast, RakuAST::Parameter) -> $param {
        my $t = $param.type;
        say "param.type = " ~ $t.^name ~ " | is-resolved=" ~
          (try $t.can('is-resolved') ?? ($t.is-resolved // 'Nil') !! 'n/a');
        if $t.can('resolution') {
            my $r = try $t.resolution;
            say "  .resolution = " ~ ($r.defined ?? $r.^name !! 'Nil');
            if $r.defined && $r ~~ RakuAST::Type::Subset {
                my $of := try $r.of;
                my $ot = try $of.type;
                say "  subset.of.type = " ~ ($ot // Nil).^name
                  ~ " name=" ~ (try $ot.name // 'Nil');
            }
        }
    }
}
