use JSON::Fast;
use Reku::Parse;
use Reku::AST::Serialize;
use Reku::AST::Query;

# =============================================================================
# Reku::AST::Diff —— 结构化 AST 对比（忽略 range/空白）与 .AST → .DEPARSE → .AST 往返检查。
#
# v1 口径：
#   - 同类型节点字段不一致 → changed(change=fields)；
#   - 子节点序列按 (type + fields) 的 LCS 对齐；匹配对递归比较；
#   - 同父级下未匹配子树若完整签名相同 → moved；否则 removed / added（记录子树根）；
#   - 不比较 range（空白/注释/位置变化不产生 diff）；
#   - 当前 AST JSON 不含注释节点，--ignore-comments 为兼容保留。
# =============================================================================
unit module Reku::AST::Diff;

sub fields-json($node --> Str:D) {
    to-json(($node<fields> // %()), :sorted-keys, :!pretty);
}

sub node-key($node --> Str:D) {
    $node<type> ~ '|' ~ fields-json($node);
}

sub subtree-sigs(@nodes --> Hash:D) {
    my %sig;
    for @nodes.reverse -> $n {
        my @kids = @($n<children>).map({ %sig{$_} // '' });
        %sig{$n<id>} = $n<type> ~ '|' ~ fields-json($n) ~ '[' ~ @kids.join(',') ~ ']';
    }
    %sig;
}

sub lcs-pairs(@a, @b --> List:D) {
    my Int $n = @a.elems;
    my Int $m = @b.elems;
    my @pairs;
    return @pairs.List if $n == 0 || $m == 0;
    my @dp = (0 .. $n).map({ [0 xx ($m + 1)] }).List;
    for $n - 1 ... 0 -> $i {
        for $m - 1 ... 0 -> $j {
            if @a[$i] eq @b[$j] {
                @dp[$i][$j] = @dp[$i + 1][$j + 1] + 1;
            }
            else {
                my $x = @dp[$i + 1][$j];
                my $y = @dp[$i][$j + 1];
                @dp[$i][$j] = $x >= $y ?? $x !! $y;
            }
        }
    }
    my Int $i = 0; my Int $j = 0;
    while $i < $n && $j < $m {
        if @a[$i] eq @b[$j] {
            @pairs.push: [$i, $j];
            $i++; $j++;
        }
        elsif @dp[$i + 1][$j] >= @dp[$i][$j + 1] {
            $i++;
        }
        else {
            $j++;
        }
    }
    @pairs.List;
}

#| 两个 rakuast-json 文档的结构 diff。
our sub diff-docs($a, $b --> Hash:D) is export {
    my %ia = index-doc($a);
    my %ib = index-doc($b);
    my %A = %ia<by-id>;
    my %B = %ib<by-id>;
    my %pa = %ia<path>;
    my %pb = %ib<path>;
    my @nodes-a = @(%ia<nodes>);
    my @nodes-b = @(%ib<nodes>);
    my %sa = subtree-sigs(@nodes-a);
    my %sb = subtree-sigs(@nodes-b);

    my $root-a = ($a<root> // @nodes-a[0]<id> // 0);
    my $root-b = ($b<root> // @nodes-b[0]<id> // 0);

    my @added; my @removed; my @changed; my @moved;

    my sub walk($ida, $idb --> Nil) {
        my $na = %A{$ida};
        my $nb = %B{$idb};
        return unless $na.defined && $nb.defined;
        return if (%sa{$ida} // '') eq (%sb{$idb} // '');

        my Str $pta = %pa{$ida} // $ida.Str;
        my Str $ptb = %pb{$idb} // $idb.Str;

        if $na<type> ne $nb<type> {
            @changed.push: %(
                kind       => 'changed',
                change     => 'type',
                old_type   => $na<type>,
                new_type   => $nb<type>,
                old_path   => $pta,
                new_path   => $ptb,
                old_range  => $na<range>,
                new_range  => $nb<range>,
            );
            return;
        }

        if fields-json($na) ne fields-json($nb) {
            @changed.push: %(
                kind       => 'changed',
                change     => 'fields',
                type       => $na<type>,
                old_path   => $pta,
                new_path   => $ptb,
                old_range  => $na<range>,
                new_range  => $nb<range>,
                old_fields => $na<fields> // %(),
                new_fields => $nb<fields> // %(),
            );
        }

        my @ca = @($na<children>);
        my @cb = @($nb<children>);
        my @ka = @ca.map({ node-key(%A{$_}) });
        my @kb = @cb.map({ node-key(%B{$_}) });
        my @pairs = lcs-pairs(@ka, @kb);

        my %matched-a; my %matched-b;
        for @pairs -> $p {
            %matched-a{$p[0]} = True;
            %matched-b{$p[1]} = True;
            walk(@ca[$p[0]], @cb[$p[1]]);
        }

        my @ua = (^@ca.elems).grep({ !(%matched-a{$_}:exists) }).map({ @ca[$_] }).List;
        my @ub = (^@cb.elems).grep({ !(%matched-b{$_}:exists) }).map({ @cb[$_] }).List;

        my %by-sig-a;
        for @ua -> $id {
            %by-sig-a{%sa{$id}} //= [];
            %by-sig-a{%sa{$id}}.push($id);
        }

        # 1) 完整子树相同但位置变化 → moved
        my %consumed-a;
        my %consumed-b;
        for @ub -> $bid {
            my Str $s = %sb{$bid};
            if (%by-sig-a{$s}:exists) && @(%by-sig-a{$s}).elems > 0 {
                my $aid = %by-sig-a{$s}.shift;
                %consumed-a{$aid} = True;
                %consumed-b{$bid} = True;
                @moved.push: %(
                    kind      => 'moved',
                    type      => %B{$bid}<type>,
                    old_path  => %pa{$aid},
                    new_path  => %pb{$bid},
                    old_range => %A{$aid}<range>,
                    new_range => %B{$bid}<range>,
                );
            }
        }

        # 2) 剩余未匹配节点按同类型配对 → 递归报告 changed（如字面量 2→3）
        my @rem-a = @ua.grep({ !(%consumed-a{$_}:exists) }).List;
        my @rem-b = @ub.grep({ !(%consumed-b{$_}:exists) }).List;
        for @rem-a -> $aid {
            my Str $ta = %A{$aid}<type>;
            my $match-b;
            for @rem-b -> $bid {
                next if %consumed-b{$bid}:exists;
                if %B{$bid}<type> eq $ta {
                    $match-b = $bid;
                    last;
                }
            }
            if $match-b.defined {
                %consumed-a{$aid} = True;
                %consumed-b{$match-b} = True;
                walk($aid, $match-b);
            }
        }

        # 3) 仍剩余的 → removed / added（记录子树根）
        for @ua -> $aid {
            next if %consumed-a{$aid}:exists;
            @removed.push: %(
                kind     => 'removed',
                type     => %A{$aid}<type>,
                old_path => %pa{$aid},
                old_range => %A{$aid}<range>,
            );
        }
        for @ub -> $bid {
            next if %consumed-b{$bid}:exists;
            @added.push: %(
                kind     => 'added',
                type     => %B{$bid}<type>,
                new_path => %pb{$bid},
                new_range => %B{$bid}<range>,
            );
        }
    }

    walk($root-a, $root-b) if %A{$root-a}.defined && %B{$root-b}.defined;

    my Bool $equal = @added.elems == 0 && @removed.elems == 0
                  && @changed.elems == 0 && @moved.elems == 0;
    %(
        schema  => 'rakuast-json-1',
        kind    => 'diff',
        equal   => $equal,
        added   => @added.List,
        removed => @removed.List,
        changed => @changed.List,
        moved   => @moved.List,
        counts  => %(
            added   => @added.elems,
            removed => @removed.elems,
            changed => @changed.elems,
            moved   => @moved.elems,
        ),
    );
}

#| 两个文档结构是否等价（忽略 range）。
our sub equal-docs($a, $b --> Bool:D) is export {
    diff-docs($a, $b)<equal>;
}

#| `.AST → .DEPARSE → .AST → 结构比较` 往返检查。
our sub roundtrip-source(Reku::Parsed $parsed --> Hash:D) is export {
    my $deparsed;
    {
        my $res = try { $parsed.ast.DEPARSE };
        my $err = $!;
        if $err.defined {
            return %(
                schema  => 'rakuast-json-1',
                kind    => 'roundtrip',
                ok      => False,
                stage   => 'deparse',
                error   => $err.message.Str,
                source  => $parsed.name,
            );
        }
        $deparsed = $res;
        unless $deparsed.defined {
            return %(
                schema  => 'rakuast-json-1',
                kind    => 'roundtrip',
                ok      => False,
                stage   => 'deparse',
                error   => 'DEPARSE 返回未定义值',
                source  => $parsed.name,
            );
        }
    }

    my $reparsed;
    {
        my $res = try { Reku::Parse::parse($deparsed.Str, :name($parsed.name ~ ' (deparsed)')) };
        my $err = $!;
        if $err.defined {
            return %(
                schema    => 'rakuast-json-1',
                kind      => 'roundtrip',
                ok        => False,
                stage     => 'reparse',
                error     => $err.message.Str,
                source    => $parsed.name,
                deparsed  => $deparsed.Str,
            );
        }
        $reparsed = $res;
    }

    my $doc1 = Reku::AST::Serialize::serialize($parsed);
    my $doc2 = Reku::AST::Serialize::serialize($reparsed);
    my $diff = diff-docs($doc1, $doc2);
    %(
        schema   => 'rakuast-json-1',
        kind     => 'roundtrip',
        ok       => $diff<equal>,
        stage    => $diff<equal> ?? 'ok' !! 'diff',
        source   => $parsed.name,
        deparsed => $deparsed.Str,
        counts   => $diff<counts>,
        diff     => $diff,
    );
}
