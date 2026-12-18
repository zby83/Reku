use Reku::Parse;
use Reku::AST::Serialize;
use Reku::AST::Query;

# =============================================================================
# Reku::AST::Shell —— `reku ast shell` 的交互/管道 REPL 实现。
# 命令：
#   .load <file>              载入/切换源文件
#   query <selector>          执行 AST selector 查询
#   node <id|path>            查看节点字段/range
#   deparse <id|path>         对节点执行 .DEPARSE
#   tree [id|path]            打印整棵或子树
#   .help / .quit / .exit
# 无 TTY 时不打印提示符，适合管道/测试。
# =============================================================================
unit module Reku::AST::Shell;

sub range-str($range --> Str:D) {
    return '-' unless $range.defined;
    "{$range<start>[0]}:{$range<start>[1]}..{$range<end>[0]}:{$range<end>[1]}";
}

sub fields-str($fields --> Str:D) {
    return '' unless $fields ~~ Hash && $fields.elems;
    $fields.sort({ .key }).map(-> $p { $p.key ~ '=' ~ ($p.value // 'null') }).join(' ');
}

sub node-objects(Reku::Parsed $parsed --> Hash:D) {
    my %seen;
    my @objs;
    my sub walk($node) {
        return unless $node.defined;
        my $which := try { $node.WHICH };
        return if $which.defined && (%seen{$which}:exists);
        %seen{$which} = True if $which.defined;
        @objs.push($node);
        try {
            $node.visit-children(-> $child { walk($child) if $child.defined; });
        }
    }
    walk($parsed.ast);
    my %map;
    for @objs.kv -> $i, $o { %map{$i.Int} = $o }
    %map;
}

sub subtree-str($doc, Int:D $id, Int:D $depth = 0 --> Str:D) {
    my @nodes = @($doc<nodes>);
    my %by-id = @nodes.map(-> $n { $n<id> => $n });
    return '' unless %by-id{$id}:exists;
    my $n = %by-id{$id};
    my @lines;
    my sub emit($nid, Int $d) {
        my $x = %by-id{$nid};
        return unless $x.defined;
        my Str $extra = '';
        if $x<fields>.defined && $x<fields>.elems {
            $extra = ' ' ~ fields-str($x<fields>);
        }
        elsif $x<unsupported> {
            $extra = ' (unsupported)';
        }
        @lines.push: ('  ' x $d) ~ "[{$x<id>}] {$x<type>} " ~ range-str($x<range>) ~ $extra;
        for @($x<children> // ()) -> $c { emit($c, $d + 1) }
    }
    emit($id, $depth);
    @lines.join("\n");
}

our sub shell-run(
    $in = $*IN,
    $out = $*OUT,
    $err = $*ERR,
    Str:D :$file = '',
    --> Int:D
) is export {
    my $cur-file = '';
    my $parsed;
    my $doc;
    my %objects;
    my Bool $loaded = False;

    my sub load-file(Str:D $path --> Bool:D) {
        my $p = $path.IO;
        if !$p.e || !$p.f {
            $out.say("error: 文件不存在：$path");
            return False;
        }
        my $text = try { $p.slurp(:enc('utf8')) };
        if !$text.defined {
            $out.say("error: 读取失败：$path");
            return False;
        }
        my $pr = try { Reku::Parse::parse($text, :name($path)) };
        my $perr = $!;
        if !$pr.defined {
            my Str $msg = $perr.defined ?? $perr.message.Str !! '解析失败';
            $out.say("error: 解析失败：$path\n" ~ $msg);
            return False;
        }
        $cur-file = $path;
        $parsed = $pr;
        $doc = Reku::AST::Serialize::serialize($pr, :span(True));
        %objects = node-objects($pr);
        $loaded = True;
        $out.say("loaded {$path} ({@($doc<nodes>).elems} nodes)");
        True;
    }

    my sub need-loaded(--> Bool:D) {
        unless $loaded {
            $out.say('error: 尚未载入文件（先执行 .load <file>）');
            return False;
        }
        True;
    }

    if $file.chars {
        load-file($file);
    }

    my Bool $is-tty = False;
    try { $is-tty = ?$in.t; }
    for $in.lines -> $raw {
        my Str $line = $raw.trim;
        next unless $line.chars;
        if $is-tty {
            # 提示符在交互终端循环开始前更自然；这里简单在输出结果后不重复打印。
        }
        if $line eq '.quit' || $line eq '.exit' {
            last;
        }
        if $line eq '.help' {
            $out.say('commands: .load <file> | query <selector> | node <id|path> | deparse <id|path> | tree [id|path] | .quit');
            next;
        }
        if $line.starts-with('.load') {
            my Str $rest = $line.substr(5).trim;
            $rest = $rest.subst(/^ '=' /, '').trim;
            if !$rest.chars {
                $out.say('usage: .load <file>');
            }
            else {
                load-file($rest);
            }
            next;
        }
        if $line.starts-with('query') {
            my Str $sel = $line.substr(5).trim;
            next unless need-loaded();
            if !$sel.chars {
                $out.say('usage: query <selector>');
                next;
            }
            my $res = try { Reku::AST::Query::query($doc, $sel) };
            my $qerr = $!;
            if $qerr.defined {
                $out.say("error: selector 错误：{$qerr.message}");
                next;
            }
            my @matches = @($res // ());
            for @matches -> $m {
                my Str $fs = fields-str($m<fields>);
                $out.say("{$m<path>} {$m<type>} " ~ range-str($m<range>)
                    ~ ($fs.chars ?? " $fs" !! ''));
            }
            $out.say("count: {@matches.elems}");
            next;
        }
        if $line.starts-with('node') {
            my Str $target = $line.substr(4).trim;
            next unless need-loaded();
            if !$target.chars {
                $out.say('usage: node <id|path>');
                next;
            }
            my $hit = try { Reku::AST::Query::find-node($doc, $target) };
            unless $hit.defined {
                $out.say("error: 找不到节点：{$target}");
                next;
            }
            my $n = $hit<node>;
            $out.say("{$n<path>} {$n<type>} " ~ range-str($n<range>));
            my Str $fs = fields-str($n<fields>);
            $out.say("  fields: {$fs}") if $fs.chars;
            for @($hit<ancestors> // ()) -> $a {
                $out.say("  ^ {$a<path>} {$a<type>} " ~ range-str($a<range>));
            }
            next;
        }
        if $line.starts-with('deparse') {
            my Str $target = $line.substr(7).trim;
            next unless need-loaded();
            if !$target.chars {
                $out.say('usage: deparse <id|path>');
                next;
            }
            my $hit = try { Reku::AST::Query::find-node($doc, $target) };
            unless $hit.defined {
                $out.say("error: 找不到节点：{$target}");
                next;
            }
            my Int $id = $hit<node><id>.Int;
            my $obj = %objects{$id};
            my $dep = try { $obj.DEPARSE };
            my $derr = $!;
            if !$dep.defined {
                my Str $msg = $derr.defined ?? $derr.message.Str !! 'DEPARSE 失败';
                $out.say("error: {$msg}");
            }
            else {
                $out.say($dep.Str);
            }
            next;
        }
        if $line.starts-with('tree') {
            my Str $target = $line.substr(4).trim;
            next unless need-loaded();
            if !$target.chars {
                print $out, Reku::AST::Serialize::dump-tree($parsed);
            }
            else {
                my $hit = try { Reku::AST::Query::find-node($doc, $target) };
                unless $hit.defined {
                    $out.say("error: 找不到节点：{$target}");
                    next;
                }
                $out.say(subtree-str($doc, $hit<node><id>.Int));
            }
            next;
        }
        if $line.starts-with('.') {
            $out.say("error: 未知命令：{$line}（可用 .help）");
            next;
        }
        $out.say("error: 未知命令：{$line}（可用 .help）");
    }
    0;
}
