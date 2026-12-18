# =============================================================================
# Reku::AST::Query —— 在 rakuast-json 文档上做查询与位置定位。
#
# selector v1（小语法，够用且可预测）：
#   Type                    # 短名 RakuAST::Type 或 RakuAST::Type::*；* 匹配任意
#   Type[field=value]       # 字段相等（多个过滤可用 [,] 分隔：Type[a=1,b=x]）
#   A > B                   # B 是 A 的直接子节点
#   A .. B                  # B 是 A 的后代
# 例：`Call[name=say] > Var::Lexical`、`VarDeclaration::Simple[name=$x]`、`Call .. IntLiteral`
# =============================================================================
unit module Reku::AST::Query;

#| 节点类型匹配：`*` 任意；`RakuAST::X` 精确或其子类；短名自动补 `RakuAST::` 前缀/子类。
our sub type-matches(Str:D $type, Str:D $part --> Bool:D) is export {
    return True if $part eq '*';
    my Str $p = $part.starts-with('RakuAST::') ?? $part !! 'RakuAST::' ~ $part;
    $type eq $p || $type.starts-with($p ~ '::');
}

sub field-matches($node, Str:D $field, Str:D $value --> Bool:D) {
    return False unless $node<fields> ~~ Hash;
    return False unless $node<fields>{$field}:exists;
    my $v = $node<fields>{$field};
    return False unless $v.defined;
    given $v {
        when Bool { return ($value.lc eq 'true') == $v }
        default { return $value eq $v.Str }
    }
}

#| 解析单个 step：`Type[field=val,field2=val2]` → %( type => ..., attrs => [...] )。
sub parse-step(Str:D $text --> Hash:D) {
    my Str $s = $text.trim;
    my %step = %( type => '*', attrs => [] );
    my $lb = $s.index('[');
    if $s.ends-with(']') && $lb.defined && $lb > 0 {
        %step<type> = $s.substr(0, $lb).trim;
        my Str $attrs = $s.substr($lb + 1, $s.chars - $lb - 2);
        for $attrs.split(',') -> $a {
            next unless $a.trim.chars;
            my ($k, $v) = $a.split('=', 2);
            die "selector 属性格式错误：$a（应为 field=value）" unless $v.defined;
            my Str $val = $v.trim;
            $val = $val.substr(1, $val.chars - 2)
              if $val.chars >= 2
              && (($val.starts-with('"') && $val.ends-with('"')) || ($val.starts-with("'") && $val.ends-with("'")));
            %step<attrs>.push: %( field => $k.trim, value => $val );
        }
    }
    else {
        %step<type> = $s;
    }
    %step;
}

sub node-matches-step($node, %step --> Bool:D) {
    return False unless type-matches($node<type>, %step<type>);
    for @(%step<attrs>) -> $a {
        return False unless field-matches($node, $a<field>, $a<value>);
    }
    True;
}

#| 解析 selector 为步骤列表：每步含 comb（root/child/descendant）、type、attrs。
our sub parse-selector(Str:D $selector --> List:D) is export {
    my @steps;
    my Str $cur = '';
    my Str $pending-comb = 'root';
    my Int $depth = 0;
    my @chars = $selector.comb;
    my Int $i = 0;
    while $i < @chars.elems {
        my Str $ch = @chars[$i];
        if $ch eq '[' { $depth++; $cur ~= $ch; $i++; next }
        if $ch eq ']' { $depth--; $cur ~= $ch; $i++; next }
        if $depth == 0 && $i + 1 < @chars.elems && $ch eq '.' && @chars[$i + 1] eq '.' {
            @steps.push: %( comb => $pending-comb, |parse-step($cur) );
            $cur = '';
            $pending-comb = 'descendant';
            $i += 2;
            next;
        }
        if $depth == 0 && $ch eq '>' {
            @steps.push: %( comb => $pending-comb, |parse-step($cur) );
            $cur = '';
            $pending-comb = 'child';
            $i++;
            next;
        }
        $cur ~= $ch;
        $i++;
    }
    die "selector 为空" unless $cur.trim.chars || @steps.elems;
    @steps.push: %( comb => $pending-comb, |parse-step($cur) ) if $cur.trim.chars;
    @steps.List;
}

#| 构建节点索引：id → node、id → path、id → parent chain。
our sub index-doc($doc --> Hash:D) is export {
    my @nodes = @($doc<nodes>);
    my %by-id; my %path; my @chain;
    for @nodes -> $n {
        %by-id{$n<id>} = $n;
    }
    sub path-of($id) {
        return %path{$id} if %path{$id}:exists;
        my $p = %by-id{$id}<parent>;
        my $str = ($p.defined ?? path-of($p) ~ '.' ~ $id !! $id.Str);
        %path{$id} = $str;
        $str;
    }
    for @nodes -> $n { path-of($n<id>) }
    %( by-id => %by-id, path => %path, nodes => @nodes );
}

#| 在文档上执行 selector，返回匹配节点（带 path），按先序 id 排序。
our sub query($doc, Str:D $selector --> List:D) is export {
    my @steps = parse-selector($selector);
    my %idx = index-doc($doc);
    my @nodes = @(%idx<nodes>);
    my %by-id = %idx<by-id>;
    my %path = %idx<path>;

    my @matched-ids;
    for @nodes -> $n {
        my Bool $ok = True;
        my Int $step-idx = @steps.elems - 1;
        # 从最后一步向上回溯：祖先链需满足前面步骤及组合子
        my $cur-id = $n<id>;
        for $step-idx ... 0 -> $si {
            my %step = @steps[$si];
            # 当前节点找满足 step 的最近祖先（child 必须直接父，descendant 沿链，root 需是当前节点本身）
            if $si == $step-idx {
                $ok = False unless node-matches-step($n, %step);
                last unless $ok;
            }
            else {
                my Str $comb = @steps[$si + 1]<comb>;
                my $cand-id = %by-id{$cur-id}<parent>;
                my $found = False;
                while $cand-id.defined {
                    if node-matches-step(%by-id{$cand-id}, %step) {
                        $found = True;
                        $cur-id = $cand-id;
                        last;
                    }
                    last if $comb eq 'child';
                    $cand-id = %by-id{$cand-id}<parent>;
                }
                unless $found { $ok = False; last }
                if $si == 0 {
                    last;
                }
                # 继续向上：当前节点变为匹配到的祖先
            }
        }
        @matched-ids.push($n<id>) if $ok;
    }

    my @out;
    for @matched-ids -> $id {
        my $n = %by-id{$id};
        my %m = %(
            id     => $n<id>,
            type   => $n<type>,
            path   => %path{$id},
            range  => $n<range>,
            fields => $n<fields> // %(),
            file   => $doc<source><path> // '',
        );
        %m<span> = $n<span> if ($n<span> // Any).defined;
        @out.push(%m);
    }
    @out.List;
}

#| 位置（0 基行列）→ 最内层包含节点 + 祖先链；未命中返回 Nil。
our sub find-at($doc, Int:D $line, Int:D $col --> Hash) is export {
    my %idx = index-doc($doc);
    my @nodes = @(%idx<nodes>);
    my %by-id = %idx<by-id>;
    my %path = %idx<path>;

    my sub leq($a-l, $a-c, $b-l, $b-c --> Bool:D) {
        $a-l < $b-l || ($a-l == $b-l && $a-c <= $b-c);
    }
    my sub lt($a-l, $a-c, $b-l, $b-c --> Bool:D) {
        $a-l < $b-l || ($a-l == $b-l && $a-c < $b-c);
    }

    my $best;
    for @nodes -> $n {
        my $r = $n<range>;
        next unless $r.defined;
        my $sl = $r<start>[0]; my $sc = $r<start>[1];
        my $el = $r<end>[0];   my $ec = $r<end>[1];
        next unless leq($sl, $sc, $line, $col) && lt($line, $col, $el, $ec);
        if !$best.defined {
            $best = $n;
        }
        else {
            my $br = $best<range>;
            my $b-span = $br<to> - $br<from>;
            my $n-span = $r<to> - $r<from>;
            if $n-span < $b-span || ($n-span == $b-span && $n<id> > $best<id>) {
                $best = $n;
            }
        }
    }
    return Nil unless $best.defined;

    my @ancestors;
    my $p = $best<parent>;
    while $p.defined {
        my $pn = %by-id{$p};
        @ancestors.push: %(
            id => $pn<id>, type => $pn<type>, path => %path{$p},
            range => $pn<range>, fields => $pn<fields> // %(),
        );
        $p = $pn<parent>;
    }
    %(
        node => %(
            id => $best<id>, type => $best<type>, path => %path{$best<id>},
            range => $best<range>, fields => $best<fields> // %(),
        ),
        ancestors => @ancestors.List,
    );
}

#| 按 id 或点分路径找节点，返回 node + ancestors；未命中返回 Nil。
our sub find-node($doc, Str:D $target --> Hash) is export {
    my %idx = index-doc($doc);
    my %by-id = %idx<by-id>;
    my %path = %idx<path>;
    my $id;
    if $target ~~ /^\d+$/ {
        $id = $target.Int if %by-id{$target.Int}:exists;
    }
    else {
        for %path.kv -> $k, $v {
            if $v eq $target { $id = $k; last }
        }
    }
    return Nil unless $id.defined;
    my $n = %by-id{$id};
    my @ancestors;
    my $p = $n<parent>;
    while $p.defined {
        my $pn = %by-id{$p};
        @ancestors.push: %(
            id => $pn<id>, type => $pn<type>, path => %path{$p},
            range => $pn<range>, fields => $pn<fields> // %(),
        );
        $p = $pn<parent>;
    }
    %(
        node => %(
            id => $n<id>, type => $n<type>, path => %path{$id},
            range => $n<range>, fields => $n<fields> // %(),
            span => $n<span>,
        ),
        ancestors => @ancestors.List,
    );
}
