#!/usr/bin/env raku
# Phase 2 前置探针 v2：编译器不拦、检查器才有价值的形态
use experimental :rakuast;
use Reku::Parse;

my $p = Reku::Parse::parse(q[
    sub f() returns Int { return "s"; }
    sub g() { return 1; }
    sub h() returns Int { "s" }
    sub k(Int $x) { return $x; }
    multi m(Int $x) { 1 }
    multi m(Str $x) { 2 }
    m(3);
    m("s");
    my $bad = "x";      # 无标注 → 编译器不管
    k($bad);            # 变量间接传参：编译器不拦（$bad 无类型）
    my Int $v = f();
    ], :name<probe>);

for $p.nodes -> $n {
    my $o = $n.origin;
    my $has = $o.defined && ($o.from.defined.Bool // False);
    if $n.^name ~~ /'Return' | 'Call' | 'Multi' | 'OnlyStar'/ {
        say $n.^name, "  =>  ", ($has ?? $p.text-of($n) !! '(no origin)');
    }
}
say "\n--- return 类节点方法面 ---";
for $p.nodes -> $n {
    if $n.^name.starts-with('RakuAST::Return') {
        print $n.^name, ": ";
        for <value args> -> $m {
            next unless $n.can($m);
            my $v;
            try { $v = $n."$m"(); CATCH { default { Nil } } };
            print ".$m=", ($v // Nil).^name, " ";
        }
        say "";
    }
}
say "\n--- 函数调用节点 ---";
for $p.nodes -> $n {
    if $n ~~ RakuAST::Call::Name {
        my $name;
        try { $name = $n.name.canonicalize; CATCH { default { Nil } } };
        print "Call::Name: ", ($name // '?'), " | ";
        for <args> -> $m {
            my $v;
            try { $v = $n."$m"(); CATCH { default { Nil } } };
            say ".$m=", ($v // Nil).^name;
        }
    }
}
