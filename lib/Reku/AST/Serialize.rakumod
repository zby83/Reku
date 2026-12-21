use JSON::Fast;
use nqp;
use Reku::Parse;
use Reku::AST::Schema;

# =============================================================================
# Reku::AST::Serialize —— RakuAST → rakuast-json-1 / JSONL / 文本树。
#
# 说明：
#   - 这是“有损结构视图”，不是可执行 AST 缓存；不序列化闭包/运行期对象/MOP。
#   - 节点 id 按先序遍历稳定分配；children 由 parent 关系回填，顺序与遍历一致。
#   - range 为 0 基行列 + 字符偏移（from/to，end 为排他）；节点无 origin → nil。
# =============================================================================
unit module Reku::AST::Serialize;

#| 节点范围：{ start => [line, col], end => [line, col], from, to }；无 origin → Nil。
sub node-range(Reku::Parsed $parsed, $node) {
    my $origin := try { $node.origin };
    return Nil unless $origin.defined;
    my $from := try { $origin.from };
    my $to   := try { $origin.to };
    return Nil unless $from.defined && $to.defined;

    my Int $len = $parsed.text.chars;
    my Int $f = +$from;
    my Int $t = +$to;
    $f = 0 if $f < 0;
    $t = $len if $t > $len;
    $f = $len if $f > $len;
    $t = $f if $t < $f;

    my $sl = $parsed.line-of($f);
    my $sc = $parsed.column-of($f);
    my $el = $parsed.line-of($t);
    my $ec = $parsed.column-of($t);
    %(
        start => [$sl, $sc],
        end   => [$el, $ec],
        from  => $f,
        to    => $t,
    );
}

#| 文本片段（--span）：截断到 200 字符并标记 truncated。
our sub span-info(Reku::Parsed $parsed, $range, Int :$max = 200) is export {
    return Nil unless $range.defined;
    my Int $from = $range<from>;
    my Int $to = $range<to>;
    my $text = $parsed.text.substr($from, $to - $from);
    my Bool $truncated = $text.chars > $max;
    $text = $text.substr(0, $max) ~ '...' if $truncated;
    %( text => $text, truncated => $truncated );
}

#| 构建 rakuast-json-1 文档 Hash。
our sub serialize(
    Reku::Parsed $parsed,
    Bool :$span = False,
    --> Hash:D
) is export {
    my @nodes;
    my %seen;
    my $root = 0;

    sub walk($node, $parent --> Int) {
        return -1 unless $node.defined;
        my $which := try { $node.WHICH };
        if $which.defined && (%seen{$which}:exists) {
            return -1;
        }
        my $id = +@nodes;
        %seen{$which} = $id if $which.defined;

        my Str $type = $node.^name;
        my Str $stability = node-stability($type);
        my $range = node-range($parsed, $node);

        my %n = %(
            id       => $id,
            type     => $type,
            parent   => $parent,
            children => [],
            range    => $range,
        );

        if $stability eq 'stable' {
            %n<stability> = 'stable';
            %n<fields> = fields-for($node);
        }
        elsif $stability eq 'provisional' {
            %n<stability> = 'provisional';
            %n<fields> = fields-for($node);
        }
        else {
            %n<unsupported> = True;
        }

        if $span && $range.defined {
            %n<span> = span-info($parsed, $range);
        }

        @nodes.push(%n);

        try {
            $node.visit-children(-> $child {
                walk($child, $id) if $child.defined;
            });
        }

        $id;
    }

    $root = walk($parsed.ast, Nil);

    # parent → children 回填（先序 id 顺序即遍历顺序）。
    for 1 ..^ @nodes -> $i {
        my $p = @nodes[$i]<parent>;
        next unless $p.defined;
        @nodes[$p]<children>.push($i);
    }

    %(
        schema   => SCHEMA-VERSION,
        compiler => %(
            name           => $*RAKU.compiler.name.Str,
            version        => $*RAKU.compiler.version.Str.subst(/^ 'v'/, ''),
            language_level => $*RAKU.version.Str.subst(/^ 'v'/, ''),
        ),
        source => %(
            path  => $parsed.name,
            chars => $parsed.text.chars,
            sha1  => nqp::sha1($parsed.text).lc,
        ),
        root     => $root,
        nodes    => @nodes,
    );
}

#| 完整 JSON 文本。
our sub dump-json(
    Reku::Parsed $parsed,
    Bool :$span = False,
    Bool :$pretty = True,
    --> Str:D
) is export {
    to-json(serialize($parsed, :$span), :sorted-keys, :pretty($pretty));
}

#| JSONL：第一行 header（含 schema/compiler/source/root），其后每行一个节点。
our sub dump-doc-jsonl($doc --> Str:D) is export {
    my @lines;
    my %header = %(
        schema   => $doc<schema>,
        record   => 'header',
        compiler => $doc<compiler>,
        source   => $doc<source>,
        root     => $doc<root>,
    );
    @lines.push: to-json(%header, :sorted-keys, :!pretty);
    for @($doc<nodes>) -> $n {
        my %rec = $n.Hash;
        %rec<record> = 'node';
        @lines.push: to-json(%rec, :sorted-keys, :!pretty);
    }
    @lines.join("\n") ~ "\n";
}

our sub dump-jsonl(
    Reku::Parsed $parsed,
    Bool :$span = False,
    --> Str:D
) is export {
    dump-doc-jsonl(serialize($parsed, :$span));
}

#| 已序列化文档 → JSON 文本（供 --stable-only / 目录批量复用）。
our sub dump-doc-json($doc, Bool :$pretty = True --> Str:D) is export {
    to-json($doc, :sorted-keys, :pretty($pretty));
}

#| 只保留走“全 stable 祖先链”的节点（provisional/unsupported 子树剪掉），
#| 重新编号 id/parent/children，保证输出仍是一棵合法树。
our sub stable-only($doc --> Hash:D) is export {
    my @nodes = @($doc<nodes> // ());
    return %$doc unless @nodes;
    my %by-id = @nodes.map(-> $n { $n<id> => $n });
    my %keep;
    my sub walk-keep($id) {
        return unless $id.defined && (%by-id{$id}:exists);
        my $n = %by-id{$id};
        return unless (($n<stability> // '') eq 'stable');
        return if %keep{$id}++;
        for @($n<children> // ()) -> $c { walk-keep($c) }
    }
    walk-keep($doc<root> // 0);
    my %new-id;
    my @kept;
    for @nodes -> $n {
        next unless %keep{$n<id>};
        %new-id{$n<id>} = @kept.elems;
        @kept.push($n);
    }
    my @out;
    for @kept -> $n {
        my %m = %$n;
        %m<id> = %new-id{$n<id>};
        if $n<parent>.defined && (%new-id{$n<parent>}:exists) {
            %m<parent> = %new-id{$n<parent>};
        }
        else {
            %m<parent> = Nil;
        }
        %m<children> = @($n<children> // ())
            .map(-> $c { %new-id{$c} })
            .grep(*.defined)
            .List;
        @out.push(%m);
    }
    my %res = %$doc;
    %res<nodes> = @out.List;
    %res<root> = %new-id{$doc<root> // 0} // 0;
    %res<stable_only> = True;
    %res;
}

#| 快照归一化：编译器版本/语言级别/源文件路径是环境相关字段，替换为固定占位，
#| 让 t/snapshots/rakuast-json/ 的 schema 快照跨 Rakudo 版本稳定可比。
our sub normalize-snapshot($doc --> Hash:D) is export {
    my %d = %$doc;
    %d<compiler> = %(
        name           => 'rakudo',
        version        => 'snapshot',
        language_level => 'snapshot',
    );
    my %src = %(%d<source> // %());
    %src<path> = '<sample>';
    %d<source> = %src;
    %d;
}

#| 终端友好的文本树：`[id] Type line:col..line:col key=value ...`。
our sub dump-tree(
    Reku::Parsed $parsed,
    Bool :$span = False,
    --> Str:D
) is export {
    my $doc = serialize($parsed, :$span);
    my @nodes = @($doc<nodes>);
    my %by-id = @nodes.map(-> $n { $n<id> => $n });

    my @lines;
    my sub emit-node($n, Int $depth --> Nil) {
        my $range = $n<range>;
        my $rs = $range.defined
            ?? "{$range<start>[0]}:{$range<start>[1]}..{$range<end>[0]}:{$range<end>[1]}"
            !! '-';
        my $extra = '';
        if $n<fields>.defined && $n<fields>.elems {
            my @kv = $n<fields>.sort({ .key }).map(-> $pair {
                $pair.key ~ '=' ~ ($pair.value // 'null')
            });
            $extra = ' ' ~ @kv.join(' ');
        }
        elsif $n<unsupported> {
            $extra = ' (unsupported)';
        }
        @lines.push: ('  ' x $depth) ~ "[{$n<id>}] {$n<type>} {$rs}{$extra}";
        for @($n<children>) -> $cid {
            emit-node(%by-id{$cid}, $depth + 1) if %by-id{$cid}:exists;
        }
    }

    emit-node(@nodes[0], 0) if @nodes.elems;
    @lines.join("\n") ~ "\n";
}
