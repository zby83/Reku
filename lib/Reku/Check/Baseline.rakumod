use Reku::Parse;
use Reku::Check;

# =============================================================================
# Reku::Check::Baseline —— 基线棘轮（DESIGN §4.5 / raku-pm lint 同款纪律）。
#
# 存量豁免：基线里的指纹（错误码|行内容）不再报；只拦**新增**。
# 指纹口径 = code + 行内容（不含行号——行号随编辑漂移，行内容才是身份）。
#
# 快照格式（.reku-baseline.json，一行一条 JSON 数组元素）：
#   [ { "fingerprint": "E-ASSIGN|$x = \"s\";", "file": "lib/Foo.rakumod" } ]
# =============================================================================

unit module Reku::Check::Baseline;

#| 生成当前源码的全量指纹快照（--write-baseline 用）。
our sub snapshot(Str:D $text, Str:D :$name = '<input>' --> List) is export {
    my $report = Reku::Check::report($text, :$name);
    $report.map(-> $line {
        my ($loc, $code, $msg) = $line.split(/\s+/, 3);
        my $line-no = $loc.split(',')[0].split(':')[*-1];
        my $line-text = $text.lines[$line-no - 1 // 0] // '';
        $line-text = $line-text.trim;
        %( :fingerprint("$code|$line-text"), :file($name) )
    }).List
}

#| 应用基线：@diags-report 行里命中基线指纹的豁免，返回剩余（=新增）。
#| @baseline-elements：snapshot() 形态的元素列表（或从 JSON 文件加载）。
our sub filter(Str:D $text, List:D $baseline-elements,
               Str:D :$name = '<input>' --> List) is export {
    my $report = Reku::Check::report($text, :$name);
    my %known = $baseline-elements.grep({ .<file> eq $name })
        .map({ .<fingerprint> }).Set;
    return () unless $report.elems;
    $report.grep(-> $line {
        my ($loc, $code, $msg) = $line.split(/\s+/, 3);
        my $line-no = $loc.split(',')[0].split(':')[*-1];
        my $line-text = ($text.lines[$line-no - 1 // 0] // '').trim;
        my $hit = %known{"$code|$line-text"}:exists;
        !$hit
    }).List
}

#| 快照序列化（JSON 单行数组）。
our sub to-json(List:D $elements --> Str:D) is export {
    '[' ~ $elements.map(-> %e {
        '\\{"fingerprint":"' ~ %e<fingerprint>.subst('\\', '\\\\', :g)
          .subst('"', '\\"', :g) ~ '","file":"' ~ %e<file> ~ '"}'
    }).join(",\n") ~ ']'
}
