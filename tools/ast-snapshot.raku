#!/usr/bin/env raku
# =============================================================================
# ast-snapshot —— rakuast-json-1 schema 快照检查/更新。
#
# t/snapshots/rakuast-json/ 下每个 <name>.raku 对应一个 <name>.json 快照：
#   serialize → normalize-snapshot（固定 compiler 版本/语言级别/源路径占位）
#   → sorted-keys pretty JSON。快照跨 Rakudo 版本稳定可比，用于捕捉 schema /
#   字段投影的意外变化。
#
# 用法：
#   raku tools/ast-snapshot.raku           # 校验（默认；不一致 exit 1）
#   raku tools/ast-snapshot.raku --write   # 重新生成快照
# =============================================================================
use lib $?FILE.IO.parent.parent.add('lib');
use JSON::Fast;
use Reku::Parse;
use Reku::AST::Serialize;

my $root = $?FILE.IO.parent.parent;
my $dir = $root.add('t/snapshots/rakuast-json');
my Bool $write = so @*ARGS.first({ $_ eq '--write' });

die "快照目录不存在：$dir" unless $dir.d;
my @sources = $dir.dir.grep({ .f && $_.extension eq 'raku' }).sort({ .basename });
die "快照目录没有 .raku 样本：$dir" unless @sources.elems;

my Bool $ok = True;
my Int $checked = 0;
my Int $written = 0;
for @sources -> $src {
    my Str $name = $src.basename;
    my Str $snap-name = $name.subst(/\.raku$/, '.json');
    my $snap = $dir.add($snap-name);
    my $parsed = Reku::Parse::parse($src.slurp(:enc('utf8')), :name($name));
    my $doc = normalize-snapshot(Reku::AST::Serialize::serialize($parsed));
    my Str $json = to-json($doc, :sorted-keys, :pretty(True)) ~ "\n";
    $checked++;
    if $write {
        $snap.spurt($json, :enc('utf8'));
        $written++;
        say "写入快照：{$snap.relative($root)}";
        next;
    }
    unless $snap.f {
        $ok = False;
        say "缺少快照：{$snap.relative($root)}（运行 --write 生成）";
        next;
    }
    my Str $old = $snap.slurp(:enc('utf8'));
    if $old eq $json {
        say "OK   {$snap.relative($root)}";
    }
    else {
        $ok = False;
        say "DIFF {$snap.relative($root)}（schema/字段投影变化，人工评审后 --write 更新）";
    }
}
say $write ?? "已写入 {$written} 个快照（共 {$checked} 个样本）"
           !! "快照检查：{$checked} 个样本，{$ok ?? '全部一致' !! '存在差异'}";
exit $ok ?? 0 !! 1;
