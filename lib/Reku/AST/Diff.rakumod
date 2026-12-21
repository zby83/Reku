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

my Int $rt-seq = 0;
my constant RT-CHILD = q:to/DRIVER/;
use JSON::Fast;
use Reku::Parse;
use Reku::AST::Serialize;
my Str $text = @*ARGS[0].IO.slurp(:enc('utf8'));
my Str $name = @*ARGS[1];
my Str $orig = @*ARGS[2];
my $*PROGRAM = $orig.IO;
my $parsed = Reku::Parse::parse($text, :name($name));
print to-json(Reku::AST::Serialize::serialize($parsed), :!pretty);
DRIVER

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

#| 取 range 前后 N 行的源码上下文（1 基行号；current=命中范围覆盖的行）。
our sub source-context(
    Str:D $text,
    $range,
    Int:D :$context = 0,
    --> List:D
) is export {
    return ().List unless $range.defined && $context > 0;
    my @lines = $text.lines.List;
    return ().List unless @lines.elems;
    my Int $sl = +($range<start>[0] // 0) + 1;
    my Int $el = +($range<end>[0] // ($range<start>[0] // 0)) + 1;
    my Int $from = max(1, $sl - $context);
    my Int $to = min(@lines.elems, $el + $context);
    my @out;
    for $from .. $to -> $ln {
        @out.push: %(
            line    => $ln,
            text    => @lines[$ln - 1],
            current => ($ln >= $sl && $ln <= $el),
        );
    }
    @out.List;
}

#| 给 diff 的每条差异附上 old_context / new_context 源码上下文。
our sub attach-context(
    $diff,
    Str:D :$old-text = '',
    Str:D :$new-text = '',
    Int:D :$context = 0,
    --> Hash:D
) is export {
    return %$diff unless $context > 0;
    my %out = %$diff;
    for <added removed changed moved> -> $kind {
        my @entries;
        for @($diff{$kind} // ()) -> $entry {
            my %e = %$entry;
            if %e<old_range>.defined && $old-text.chars {
                %e<old_context> = source-context($old-text, %e<old_range>, :$context).List;
            }
            if %e<new_range>.defined && $new-text.chars {
                %e<new_context> = source-context($new-text, %e<new_range>, :$context).List;
            }
            @entries.push(%e);
        }
        %out{$kind} = @entries.List;
    }
    %out<context> = $context;
    %out;
}

#| 往返比较的已知 RakuAST/DEPARSE 等价形态归一化：
#|   - `:$x`（ColonPair::Variable）↔ `:x($x)`（ColonPair::Value + Parentheses 包装链）
#|   - 正则 `/... $/` 与 `/... $ /` 的 WithWhitespace 包装层、`'x'` Quote ↔ Literal
#|   - DEPARSE 丢掉的末尾 `Statement::Empty`
#| 仅用于 roundtrip 结构对比；普通 diff-docs 仍保持严格口径。
our sub canonical-roundtrip-doc($doc --> Hash:D) is export {
    my @nodes = @($doc<nodes> // ());
    return %$doc unless @nodes.elems;
    my %by-id = @nodes.map(-> $n { $n<id> => $n });
    my @out;

    my sub unwrap-parens($id) {
        my $cur = $id;
        for <RakuAST::Circumfix::Parentheses RakuAST::SemiList
             RakuAST::Statement::Expression> -> $want {
            return Nil unless $cur.defined && (%by-id{$cur}:exists);
            my $n = %by-id{$cur};
            return Nil unless ($n<type> // '') eq $want;
            my @ch = @($n<children> // ());
            return Nil unless @ch.elems == 1;
            $cur = @ch[0];
        }
        $cur;
    }

    my sub add-child($new-parent, $nid --> Nil) {
        @out[$new-parent]<children>.push($nid) if $new-parent.defined;
    }

    # 匿名类型/参数名 <anon|N>：子进程重解析后计数器可能变化，归一化为 <anon>。
    my sub normalize-field-value($v) {
        if $v ~~ Str {
            return $v ~~ /^ '<anon|' \d+ '>' $/ ?? '<anon>' !! $v;
        }
        if $v ~~ Hash {
            my %h;
            for $v.kv -> $k, $val { %h{$k} = normalize-field-value($val) }
            return %h;
        }
        if $v ~~ Positional {
            return $v.map({ normalize-field-value($_) }).List;
        }
        $v;
    }

    # 纯字面量字符串（含 q{{...}} 嵌套切出的片段）：拼成单一文本；含插值返回 Nil。
    my sub pure-literal-text($id --> Str) {
        return Nil unless $id.defined && (%by-id{$id}:exists);
        my $node = %by-id{$id};
        my Str $t = ($node<type> // '').Str;
        if $t eq 'RakuAST::StrLiteral' {
            my $v = ($node<fields> // %())<value>;
            return $v.defined ?? $v.Str !! Nil;
        }
        if $t eq 'RakuAST::QuotedString' {
            my Str $acc = '';
            for @($node<children> // ()) -> $c {
                my $part = pure-literal-text($c);
                return Nil unless $part.defined;
                $acc ~= $part;
            }
            return $acc;
        }
        Nil;
    }

    my sub emit-node($id, $new-parent --> Nil) {
        return unless $id.defined && (%by-id{$id}:exists);
        my $n = %by-id{$id};
        my Str $type = ($n<type> // '').Str;

        if $type eq 'RakuAST::Regex::WithWhitespace' {
            for @($n<children> // ()) -> $c { emit-node($c, $new-parent) }
            return;
        }
        if $type eq 'RakuAST::Regex::Sequence' && @($n<children> // ()).elems == 1 {
            emit-node(@($n<children>)[0], $new-parent);
            return;
        }
        if $type eq 'RakuAST::Circumfix::Parentheses' && @($n<children> // ()).elems == 1 {
            emit-node(@($n<children>)[0], $new-parent);
            return;
        }
        if $type eq 'RakuAST::SemiList' && @($n<children> // ()).elems == 1 {
            my $c0 = @($n<children>)[0];
            if (%by-id{$c0}<type> // '') eq 'RakuAST::Statement::Expression'
               && @(%by-id{$c0}<children> // ()).elems == 1 {
                emit-node(@(%by-id{$c0}<children>)[0], $new-parent);
                return;
            }
        }
        if $type eq 'RakuAST::QuotedString' {
            my $text = pure-literal-text($id);
            if $text.defined {
                my Int $qid = +@out;
                @out.push: %(
                    id => $qid, type => 'RakuAST::QuotedString',
                    parent => $new-parent, children => [], stability => 'stable',
                    fields => %( segments => 1 ), range => $n<range> // Nil,
                );
                add-child($new-parent, $qid);
                my Int $sid = +@out;
                @out.push: %(
                    id => $sid, type => 'RakuAST::StrLiteral',
                    parent => $qid, children => [], stability => 'stable',
                    fields => %( value => $text ), range => $n<range> // Nil,
                );
                add-child($qid, $sid);
                return;
            }
        }
        if $type eq 'RakuAST::Statement::Empty' && @($n<children> // ()).elems == 0 {
            return;
        }
        if $type eq 'RakuAST::Regex::Quote' {
            my Int $nid = +@out;
            @out.push: %(
                id => $nid, type => 'RakuAST::Regex::Literal',
                parent => $new-parent, children => [], unsupported => True,
                range => $n<range> // Nil,
            );
            add-child($new-parent, $nid);
            return;
        }
        if $type eq 'RakuAST::Term::TopicCall' {
            # `.Str` 等价于 `$_.Str`：TopicCall 归一化为 ApplyPostfix + Var::Lexical($_)。
            my Int $nid = +@out;
            @out.push: %(
                id => $nid, type => 'RakuAST::ApplyPostfix',
                parent => $new-parent, children => [],
                range => $n<range> // Nil,
            );
            add-child($new-parent, $nid);
            my Int $vid = +@out;
            @out.push: %(
                id => $vid, type => 'RakuAST::Var::Lexical',
                parent => $nid, children => [], stability => 'stable',
                fields => %( name => '$_' ), range => $n<range> // Nil,
            );
            add-child($nid, $vid);
            for @($n<children> // ()) -> $c { emit-node($c, $nid) }
            return;
        }
        if $type eq 'RakuAST::ColonPair::Variable' {
            my Int $nid = +@out;
            @out.push: %(
                id => $nid, type => 'RakuAST::ColonPair::Value',
                parent => $new-parent, children => [], unsupported => True,
                range => $n<range> // Nil,
            );
            add-child($new-parent, $nid);
            for @($n<children> // ()) -> $c { emit-node($c, $nid) }
            return;
        }
        if $type eq 'RakuAST::ColonPair::Value' {
            my @ch = @($n<children> // ());
            my $inner = @ch.elems == 1 ?? unwrap-parens(@ch[0]) !! Nil;
            my Int $nid = +@out;
            @out.push: %(
                id => $nid, type => 'RakuAST::ColonPair::Value',
                parent => $new-parent, children => [], unsupported => True,
                range => $n<range> // Nil,
            );
            add-child($new-parent, $nid);
            my @emit = $inner.defined ?? ($inner,) !! @ch;
            for @emit -> $c { emit-node($c, $nid) }
            return;
        }

        my Int $nid = +@out;
        my %m = %(
            id => $nid, type => $type, parent => $new-parent,
            children => [],
            range => $n<range> // Nil,
        );
        %m<stability> = $n<stability> if $n<stability>:exists;
        %m<fields> = normalize-field-value($n<fields>) if $n<fields>:exists;
        %m<unsupported> = True if $n<unsupported>;
        @out.push(%m);
        add-child($new-parent, $nid);
        for @($n<children> // ()) -> $c { emit-node($c, $nid) }
    }

    my $root-id = $doc<root> // @nodes[0]<id> // 0;
    emit-node($root-id, Nil);
    my %res = %$doc;
    %res<nodes> = @out.List;
    %res<root> = @out[0]<id> // 0;
    %res;
}

#| 干净子进程重解析 DEPARSE 文本（规避同进程 unit module 导出符号碰撞），
#| 返回序列化后的 rakuast-json 文档；失败 die。
sub reparse-in-child(Str:D $deparsed, Str:D $orig-name --> Hash:D) {
    my Str $tmp-path = $*TMPDIR.add(
        "reku-rt-{$*PID}-" ~ (++$rt-seq) ~ '.raku'
    ).Str;
    my $tmp = $tmp-path.IO;
    $tmp.spurt($deparsed, :enc('utf8'));
    LEAVE { try $tmp.unlink }

    my $reku-lib = $?FILE.IO.parent.parent.parent;
    my @pre = '-I' ~ $reku-lib.Str;
    my $dir = $orig-name.IO.parent;
    for 0 .. 4 {
        last unless $dir.defined;
        my $cand = $dir.add('lib');
        if $cand.d {
            @pre.push('-I' ~ $cand.absolute.Str);
            last;
        }
        $dir = $dir.parent;
    }
    my $proc = run $*EXECUTABLE.Str, |@pre, '-e', RT-CHILD,
        $tmp-path, $orig-name ~ ' (deparsed)', $orig-name, :out, :err;
    my Str $out = $proc.out.slurp(:close);
    my Str $stderr = $proc.err.slurp(:close);
    if $proc.exitcode != 0 || !$out.trim.chars {
        my Str $detail = $stderr.trim.lines.grep(*.chars).head(4).join(' | ');
        die $detail.chars ?? $detail !! "reparse 子进程退出码 {$proc.exitcode}";
    }
    my $doc = try { from-json($out) };
    die 'reparse 子进程输出不是 JSON' unless $doc ~~ Hash && ($doc<nodes>:exists);
    %$doc;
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

    my $doc2;
    {
        my $res = try { Reku::Parse::parse($deparsed.Str, :name($parsed.name ~ ' (deparsed)')) };
        my $err = $!;
        if $err.defined {
            my $child = try { reparse-in-child($deparsed.Str, $parsed.name) };
            my $cerr = $!;
            if $child.defined && $child ~~ Hash && ($child<nodes>:exists) {
                $doc2 = $child;
            }
            else {
                my Str $emsg = $cerr.defined ?? $cerr.message.Str !! $err.message.Str;
                return %(
                    schema    => 'rakuast-json-1',
                    kind      => 'roundtrip',
                    ok        => False,
                    stage     => 'reparse',
                    error     => $emsg,
                    source    => $parsed.name,
                    deparsed  => $deparsed.Str,
                );
            }
        }
        else {
            $doc2 = Reku::AST::Serialize::serialize($res);
        }
    }

    my $doc1 = canonical-roundtrip-doc(Reku::AST::Serialize::serialize($parsed));
    $doc2 = canonical-roundtrip-doc($doc2);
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
