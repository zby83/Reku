#!/usr/bin/env raku
# Phase 3 前置探针：Stubs/typecache 直接要用的形态
#   1. multi 分组：proto（OnlyStar）+ 同名 multi 候选签名集
#   2. our sub vs my sub 在符号表里的登记（跨文件可见性 = our）
#   3. 类方法声明（method）的签名提取面
#   4. use 语句 → 依赖模块名（typecache 键）
use experimental :rakuast;
use Reku::Parse;

my $p = Reku::Parse::parse(q[
    unit module Demo;
    proto g(|) { * }
    multi g(Int $x) { 1 }
    multi g(Str $x) { 2 }
    our sub pub(Int $a, Str $b) returns Bool { True }
    sub priv() { 3 }
    class C {
        method m(Int $v) returns Str { "s" }
    }
    ], :name<probe>);

for $p.nodes -> $n {
    my $o = $n.origin;
    my $has = $o.defined && ($o.from.defined.Bool // False);
    given $n {
        when RakuAST::Sub {
            my $name;
            try { $name = $n.name.canonicalize; CATCH { default { Nil } } };
            say "Sub $name scope={$n.scope} ", ($has ?? $p.text-of($n).substr(0, 40) !! '');
            my $sig = $n.signature;
            for $sig.parameters -> $param {
                my $pt = $param.type;
                my $pn = try $param.target.name;
                say "    param $pn type=", $pt.^name,
                  " name=", (try $pt.can('name') ?? ($pt.name.canonicalize // '?') !! '?'),
                  " setting?", ($pt ~~ RakuAST::Type::Setting ?? 'Y' !! 'N');
            }
            for $n.traits -> $tr {
                say "    trait ", $tr.^name,
                  ($tr ~~ RakuAST::Trait::Returns ?? " -> " ~ (try $tr.type.name.canonicalize // '?') !! '');
            }
        }
        when RakuAST::Method {
            say "Method ", ($n.name // '?'), " scope={$n.scope}";
            my $sig = $n.signature;
            for $sig.parameters -> $param {
                my $pn = try $param.target.name;
                say "    param $pn type=", $param.type.^name;
            }
        }
        when RakuAST::OnlyStar {
            say "OnlyStar（proto 体）";
        }
    }
}
# use 语句形态（typecache 依赖键）
say "\n--- use 语句 ---";
my $p2 = Reku::Parse::parse("use JSON::Fast;\nuse lib 't';\n", :name<uses>);
for $p2.nodes -> $n {
    if $n ~~ RakuAST::Statement::Require {
        say "Require: ", $n.^name, " module=", (try $n.module-name // try $n.name // '?');
    }
}
