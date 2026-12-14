# 语料审计驱动 v2：跑 Reku::Check（三检查点），统计诊断。
# 验收线：317 文件（Reku/duckula/raku-pm）默认档 + strict 档零误报。
use lib $?FILE.IO.parent(2).add('lib');
use Reku::Parse;
use Reku::Check;
use Reku::SourceFiles;

my @roots = @*ARGS.elems ?? @*ARGS !! ($?FILE.IO.parent(2));
my Int $files = 0; my Int $parse-err = 0;
my Int $diags-def = 0; my Int $diags-strict = 0;

for @roots -> $root {
    for Reku::SourceFiles.discover($root.IO) -> $f {
        $files++;
        my $text = try { slurp($f); CATCH { default { '' } } };
        next unless $text.defined && $text.chars;
        for <default strict> -> $lvl {
            my $level = $lvl eq 'strict'
              ?? Reku::Check::Level::strict !! Reku::Check::Level::default;
            my $report;
            {
                my $*ERR = open($*SPEC.devnull, :w);
                temp $PROCESS::ERR;
                $report = try { Reku::Check::report($text,
                  :name($f.basename), :$level); CATCH { default { Nil } } };
            }
            unless $report.defined {
                $parse-err++ if $lvl eq 'default';
                next;
            }
            my $n = $report.elems;
            if $lvl eq 'default' { $diags-def += $n } else { $diags-strict += $n }
            if $n > 0 {
                say "[$lvl] {$f.IO.absolute} → $n 条：";
                for $report -> $l { say "    $l" }
            }
        }
    }
}

say "───";
say "files=$files parse-fail=$parse-err diags-default=$diags-def diags-strict=$diags-strict";
say $diags-def == 0 ?? '默认档零误报通过' !! "默认档 $diags-def 条待审计";
say $diags-strict == 0 ?? 'strict 档零误报通过' !! "strict 档 $diags-strict 条待审计";
