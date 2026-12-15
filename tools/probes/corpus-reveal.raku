# Reku 自库 + Duckula 全语料 reveal 抽查驱动。
# 用法：C:/rakudo/bin/raku.exe tools/probes/corpus-reveal.raku [root1 root2 …]
# 每文件一进程（子进程隔离惯例，Proc::Async 波次）——这里先串行 v1。
# 渐进契约验收：无 ⚠ 警告 = 通过（reveal 信息行不计）。

use lib $?FILE.IO.parent(2).add('lib');
use Reku::Parse;
use Reku::Types;
use Reku::SourceFiles;

my @roots = @*ARGS.elems ?? @*ARGS !! ($?FILE.IO.parent(2));
my Int $files = 0; my Int $warns = 0; my Int $reveals = 0; my Int $parse-err = 0;

for @roots -> $root {
    for Reku::SourceFiles.discover($root.IO) -> $f {
        $files++;
        # G2 坑：try{slurp;CATCH} 丢值 → 恒 Nil 假绿——赋值进块内。
        my $text;
        try { $text = slurp($f); CATCH { default { Nil } } };
        next unless $text.defined && $text.chars;
        my $inf;
        {
            my $*ERR = open($*SPEC.devnull, :w);
            temp $PROCESS::ERR;
            # G2 坑：try{infer;CATCH} 丢值 → $inf 恒 Nil（每文件跳过假绿）
            try { $inf = Reku::Types::infer($text, :name($f.basename));
                CATCH { default { Nil } } };
        }
        unless $inf.defined {
            $parse-err++;
            say "PARSE-FAIL: $f";
            next;
        }
        my @lines = $inf.reveal-lines;
        $reveals += @lines.elems;
        for @lines -> $l {
            if $l.contains('⚠') {
                $warns++;
                say "WARN: {$f.IO.relative($root)} :: $l";
            }
        }
    }
}

say "───";
say "files=$files parse-fail=$parse-err reveals=$reveals warns=$warns";
say $warns == 0 ?? '渐进契约通过：零不兼容警告' !! "渐进契约破线：$warns 条警告";
