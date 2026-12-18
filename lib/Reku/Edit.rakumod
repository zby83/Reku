# =============================================================================
# Reku::Edit —— 统一文本编辑模型（TextEdit / 应用 / 冲突检测 / unified diff）。
#
# 约定：
#   - from/to 是 Raku Str 字符偏移，区间 [from, to)，to 为排他；
#   - 不做任何格式化/行尾归一化：未修改区间逐字符保持（CRLF/BOM 原样保留）；
#   - 同文件多个 edits：按 from 降序应用；重叠/越界 edit 跳过并记入 skipped，
#     不静默吞掉；
#   - 这是 Reku::Fix / Migrate / Rename 与未来 LSP code action 的共同出口。
# =============================================================================
unit module Reku::Edit;

class TextEdit {
    has Str $.file = '';
    has Int $.from is required;
    has Int $.to is required;
    has Str $.replacement is required;
    has Str $.rule = '';
    has Str $.safety = 'safe';     # safe | review | unsafe
    has Str $.message = '';
    has Str $.doc-url = '';
}

class ApplyResult {
    has Str $.path = '';
    has Str $.before = '';
    has Str $.after = '';
    has @.applied;
    has @.skipped;
}

#| 便捷构造 TextEdit。
our sub text-edit(
    Int:D $from,
    Int:D $to,
    Str:D $replacement,
    Str:D :$file = '',
    Str:D :$rule = '',
    Str:D :$safety = 'safe',
    Str:D :$message = '',
    Str:D :$doc-url = '',
    --> TextEdit:D
) is export {
    TextEdit.new(
        :$file, :$from, :$to, :$replacement, :$rule, :$safety, :$message, :$doc-url
    );
}

sub e-from($e) { $e.WHAT === TextEdit ?? $e.from !! $e<from> }
sub e-to($e)   { $e.WHAT === TextEdit ?? $e.to   !! $e<to> }
sub e-repl($e) { $e.WHAT === TextEdit ?? $e.replacement !! $e<replacement> }
sub e-file($e) { $e.WHAT === TextEdit ?? $e.file !! ($e<file> // '') }

#| 区间是否重叠/冲突（同位置的两个零长插入也算冲突）。
sub conflict-pair($a, $b --> Bool:D) {
    my Int $af = e-from($a); my Int $at = e-to($a);
    my Int $bf = e-from($b); my Int $bt = e-to($b);
    return True if $af < $bt && $bf < $at;
    return True if $af == $bf && $at == $bt;   # 含相同位置双插入
    False;
}

#| 返回冲突的 edit 对：List of {a-index, b-index, a, b}（按输入索引）。
our sub detect-conflicts(@edits --> List:D) is export {
    my @out;
    for 0 ..^ @edits.elems -> $i {
        for $i + 1 ..^ @edits.elems -> $j {
            if conflict-pair(@edits[$i], @edits[$j]) {
                @out.push: %( a-index => $i, b-index => $j, a => @edits[$i], b => @edits[$j] );
            }
        }
    }
    @out.List;
}

#| 应用一组 edit 到文本；冲突/越界/非法 edit 跳过，不改变其余字符。
our sub apply-edits(
    Str:D $text,
    @edits,
    Str:D :$path = '',
    --> ApplyResult:D
) is export {
    my Int $len = $text.chars;

    # 过滤并标注非法/越界/重叠后的接受集
    my @accepted;
    my @skipped;

    # 先按输入顺序校验范围，再排序（保证同一 edit 不会应用两次）
    for @edits -> $e {
        my Int $f = e-from($e);
        my Int $t = e-to($e);
        my $r = e-repl($e);
        if !$r.defined {
            @skipped.push: %( edit => $e, reason => 'replacement 未定义' );
            next;
        }
        if $f < 0 || $t < $f || $t > $len {
            @skipped.push: %( edit => $e, reason => "范围越界：[$f,$t) 文本长度 $len" );
            next;
        }
        @accepted.push: $e;
    }

    # 按 from 降序、to 降序处理；若与已接受编辑重叠则跳过
    my @ordered = @accepted.sort(-> $x, $y {
        my $c = e-from($y) <=> e-from($x);
        $c != 0 ?? $c !! (e-to($y) <=> e-to($x));
    }).List;

    my @to-apply;
    my @applied;
    for @ordered -> $e {
        my $conflict = False;
        for @to-apply -> $a {
            if conflict-pair($e, $a) {
                $conflict = True;
                last;
            }
        }
        if $conflict {
            @skipped.push: %( edit => $e, reason => '与更高优先级 edit 冲突' );
        }
        else {
            @to-apply.push($e);
            @applied.push($e);
        }
    }

    # 降序应用（@to-apply 已按 from 降序）
    my Str $out = $text;
    for @to-apply -> $e {
        my Int $f = e-from($e);
        my Int $t = e-to($e);
        $out = $out.substr(0, $f) ~ e-repl($e) ~ $out.substr($t);
    }

    ApplyResult.new(
        path    => $path,
        before  => $text,
        after   => $out,
        applied => @applied.reverse.List,   # 返回按原文顺序（升序）便于阅读
        skipped => @skipped.List,
    );
}

#| 生成简单 unified diff（行级 LCS；大文件退化为整体替换 hunk）。
our sub unified-diff(
    Str:D $path,
    Str:D $before,
    Str:D $after,
    Int:D :$context = 3,
    --> Str:D
) is export {
    return '' if $before eq $after;

    my @a = $before.lines.List;
    my @b = $after.lines.List;
    my Int $n = @a.elems;
    my Int $m = @b.elems;

    # 行级操作：equal / delete / insert
    my @ops;
    if $n * $m > 4_000_000 {
        @ops.push: %( op => 'delete', text => $_) for @a;
        @ops.push: %( op => 'insert', text => $_) for @b;
    }
    else {
        my @dp = (0 .. $n).map({ [0 xx ($m + 1)] }).List;
        if $n > 0 && $m > 0 {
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
        }
        my Int $i = 0; my Int $j = 0;
        while $i < $n && $j < $m {
            if @a[$i] eq @b[$j] {
                @ops.push: %( op => 'equal', text => @a[$i] );
                $i++; $j++;
            }
            elsif @dp[$i + 1][$j] >= @dp[$i][$j + 1] {
                @ops.push: %( op => 'delete', text => @a[$i] );
                $i++;
            }
            else {
                @ops.push: %( op => 'insert', text => @b[$j] );
                $j++;
            }
        }
        while $i < $n { @ops.push: %( op => 'delete', text => @a[$i] ); $i++ }
        while $j < $m { @ops.push: %( op => 'insert', text => @b[$j] ); $j++ }
    }

    # 计算每条 op 的旧/新行号（1 基）
    my Int $old-no = 1; my Int $new-no = 1;
    for @ops -> $o {
        $o<old> = ($o<op> eq 'insert') ?? 0 !! $old-no;
        $o<new> = ($o<op> eq 'delete') ?? 0 !! $new-no;
        $old-no++ if $o<op> eq 'equal' || $o<op> eq 'delete';
        $new-no++ if $o<op> eq 'equal' || $o<op> eq 'insert';
    }

    # 收集变更 op 的索引，按 context 合并成 hunk
    my @change-idx;
    for @ops.kv -> $idx, $o {
        @change-idx.push($idx) if $o<op> ne 'equal';
    }
    my @hunks;
    my $k = 0;
    while $k < @change-idx.elems {
        my Int $start = max(0, @change-idx[$k] - $context);
        my Int $end = min(@ops.end, @change-idx[$k] + $context);
        $k++;
        while $k < @change-idx.elems && @change-idx[$k] - $context <= $end + 1 {
            $end = min(@ops.end, @change-idx[$k] + $context);
            $k++;
        }
        @hunks.push: ($start .. $end).List;
    }

    my @lines;
    @lines.push: "--- a/$path";
    @lines.push: "+++ b/$path";
    for @hunks -> @range {
        my @slice = @ops[@range];
        my Int $old-start = (@slice.first({ .<op> ne 'insert' }) // @slice[0])<old> // 0;
        my Int $new-start = (@slice.first({ .<op> ne 'delete' }) // @slice[0])<new> // 0;
        my Int $old-count = @slice.grep({ .<op> ne 'insert' }).elems;
        my Int $new-count = @slice.grep({ .<op> ne 'delete' }).elems;
        $old-start = 0 if $old-start == 0;
        $new-start = 0 if $new-start == 0;
        @lines.push: "@@ -$old-start,$old-count +$new-start,$new-count @@";
        for @slice -> $o {
            given $o<op> {
                when 'equal'  { @lines.push: ' ' ~ $o<text> }
                when 'delete' { @lines.push: '-' ~ $o<text> }
                when 'insert' { @lines.push: '+' ~ $o<text> }
            }
        }
    }
    @lines.join("\n") ~ "\n";
}
