# =============================================================================
# Reku::Suppress —— `# reku: ignore` 抑制注释 + severity 分级（平台功能）。
#
# 抑制注释语法（mypy 的 `# type: ignore` 同款）：
#     my Int $x = 0; $x = "s";   # reku: ignore
#     # reku: ignore[E-ASSIGN]
#     # reku: ignore[E-ASSIGN, prefer-bind]
# 位置语义：
#     - 行尾注释 → 抑制该行；
#     - 独占一行（`#` 前只有空白）→ 抑制下一行。
# 不带 [...] → 该行全部诊断；带 [...] → 只抑制列出的错误码/规则名。
#
# 实现口径：逐行文本扫描 + 引号状态机（单/双引号内的 `#` 不算注释起。
# 已知局限：Raku 的 q//、heredoc、`#`(...)` 嵌入注释不覆盖——那些形态里
# 出现的 `# reku: ignore` 文本可能被误当注释（宁漏勿误的反方向，文档明示）。
# =============================================================================
unit module Reku::Suppress;

#| 该行里第一个注释 `#` 的下标（引号内的 `#` 不算）；无注释 → Nil。
sub comment-start(Str:D $line --> Int) {
    my int $i = 0;
    my int $n = $line.chars;
    my Bool $single = False;
    my Bool $double = False;
    while $i < $n {
        my $c := $line.substr($i, 1);
        if $double {
            if $c eq '\\' { $i += 2; next }
            if $c eq '"' { $double = False }
            $i++; next;
        }
        if $single {
            if $c eq '\\' { $i += 2; next }
            if $c eq "'" { $single = False }
            $i++; next;
        }
        if $c eq '"' { $double = True }
        elsif $c eq "'" { $single = True }
        elsif $c eq '#' { return $i }
        $i++;
    }
    Nil
}

#| 解析抑制注释 → Hash：1 基行号 => Set（含 '*' = 全抑制，否则为代码/规则名）。
our sub ignore-map(Str:D $text --> Hash) {
    my %map;
    for $text.lines.kv -> $i, $line {
        my $at := comment-start($line);
        next unless $at.defined;
        my $head := $line.substr(0, $at);
        my $comment := $line.substr($at);
        next unless $comment ~~ /^ '#' \s* 'reku' ':' \s* 'ignore'
                                 [ \s* '[' \s* $<codes> = [ <-[ \] ] >+ ] \s* ']' ]? /;
        my $target := ($head.trim eq '') ?? $i + 2 !! $i + 1;   # 独占一行→下一行
        my $codes := $<codes>.defined
          ?? set($<codes>.Str.split(',').map(*.trim).grep(*.chars))
          !! set('*');
        %map{$target} = %map{$target}.defined ?? (%map{$target} ⊎ $codes) !! $codes;
    }
    %map
}

#| $line（1 基）/ $code 是否被抑制映射命中。
our sub ignored(Hash:D $map, Int:D $line, Str:D $code --> Bool) {
    my $s := $map{$line};
    return False unless $s.defined;
    ($s{'*'}:exists) || ($s{$code}:exists)
}

# -----------------------------------------------------------------------------
# severity 分级：error（阻断）> warning（建议）> info（提示）
#   E-*（E-ASSIGN/E-RET/E-ARG/E-METHOD）/ parse-error → error
#   W-STRICT / unused-use / missing-type / bind-then-write → warning
#   prefer-bind → info（纯风格提示）
# -----------------------------------------------------------------------------

#| severity → 秩（数值越大越严重；未知等级 0）。
our sub severity-rank(Str:D $level --> Int) {
    given $level.lc {
        when 'error' | 'err' | 'e'     { 3 }
        when 'warning' | 'warn' | 'w'  { 2 }
        when 'info' | 'i'              { 1 }
        default                        { 0 }
    }
}

#| 错误码/规则名 → severity。
our sub severity-of(Str:D $code --> Str:D) {
    return 'error'   if $code eq 'parse-error' || $code.starts-with('E-');
    return 'info'    if $code eq 'prefer-bind';
    'warning'
}

#| $code 是否达到 $min 级别（用于 CLI `--severity` 过滤）。
our sub wanted(Str:D $code, Str:D $min --> Bool) {
    severity-rank(severity-of($code)) >= severity-rank($min)
}

#| 校验 CLI `--severity` 取值（未知等级报错，别静默放行）。
our sub valid-level(Str:D $level --> Bool) {
    $level.lc (elem) <error err e warning warn w info i>
}
