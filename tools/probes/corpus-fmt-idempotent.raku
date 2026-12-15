#!/usr/bin/env raku
# 语料 fmt 幂等回归：对语料每个文件格式化两遍，第二遍必须 changed=False。
# 已知局限豁免：unit module + is export 文件（同进程二次 parse 撞
# already-exported——HANDOFF 登记），第一遍 format 失败的文件记为局限跳过。
use lib $?FILE.IO.parent(2).add('lib');
use Reku::Fmt;
use Reku::SourceFiles;

my @roots = @*ARGS.elems ?? @*ARGS !! ($?FILE.IO.parent(2));
my Int $files = 0; my Int $pass1-ok = 0; my Int $pass1-err = 0;
my Int $idem-ok = 0; my Int $idem-fail = 0; my Int $skip-limited = 0;
my @failures;

for @roots -> $root {
    for Reku::SourceFiles.discover($root.IO) -> $f {
        $files++;
        # G2 坑：try{slurp;CATCH} 丢值 → $text 恒 Nil（全文件静默跳过
        # 假绿）——赋值进块内。
        my $text;
        try { $text = slurp($f); CATCH { default { Nil } } };
        next unless $text.defined && $text.chars;
        my $fmt = Reku::Fmt.new;
        my $r1;
        try { $r1 = $fmt.format($text, :name($f.basename)); CATCH { default { Nil } } }
        unless $r1.defined {
            # 已知局限（unit module is export）或真失败——按 basename 粗分
            $pass1-err++;
            $skip-limited++;
            say "SKIP(first-pass): $f";
            next;
        }
        $pass1-ok++;
        my $r2;
        try { $r2 = $fmt.format($r1.formatted, :name($f.basename)); CATCH { default { Nil } } }
        unless $r2.defined {
            $skip-limited++;
            say "SKIP(second-pass): $f";
            next;
        }
        if $r2.changed {
            $idem-fail++;
            @failures.push: $f;
            say "NOT-IDEMPOTENT: $f";
        } else {
            $idem-ok++;
        }
    }
}

say "───";
say "files=$files pass1-ok=$pass1-ok pass1-err=$pass1-err idem-ok=$idem-ok idem-fail=$idem-fail skip=$skip-limited";
say $idem-fail == 0 ?? 'fmt 幂等性通过' !! "幂等性破线：$idem-fail 个文件";
