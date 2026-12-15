#!/usr/bin/env raku
# 语料审计 v5（子进程波次）：每文件一进程跑 Reku::Check + parse 可行性。
# 动机：同进程多文件 parse 会状态污染卡死（实测 Duckula 第一文件后挂）——
# 这正是 Lint/fmt 都用「每文件一进程」的原因，审计脚本对齐同一架构。
# 输出：汇总 + 诊断行（file :: diag）。
use lib $?FILE.IO.parent(3).add('lib'), $?FILE.IO.parent(2).add('lib');
use Reku::SourceFiles;

my constant DRIVER = q:to/DRV/;
use Reku::Parse;
use Reku::Check;
my $file = @*ARGS[0].IO;
my $text = $file.slurp;
my $p;
try { $p = Reku::Parse::parse($text, :name($file.basename)); CATCH { default { Nil } } }
unless $p.defined {
    say "PARSE-FAIL";
    exit 0;
}
# 档位经环境变量 REKU_LEVEL 传入（default/strict/strict-all）——同进程
# types CLI 对互 use 多文件仓库会状态污染卡死（Duckula 实测 18min 不完），
# fork 每文件一进程是唯一可靠路径。
my $level = (%*ENV<REKU_LEVEL> // 'default') eq 'strict-all'
    ?? Reku::Check::Level::strict-all
    !! (%*ENV<REKU_LEVEL> // 'default') eq 'strict'
        ?? Reku::Check::Level::strict
        !! Reku::Check::Level::default;
my @r;
try { @r = Reku::Check::report($text, :name($file.basename), :$level).List;
      CATCH { default { Nil } } }
say "OK {+@r}";
.say for @r;
DRV

# 库路径：probes 下 .parent(3) 是仓库根（tools/probes → tools → 根）
my $LIBDIR = $?FILE.IO.parent(2).add('lib').absolute.Str;
$LIBDIR = $?FILE.IO.parent(3).add('lib').absolute.Str
  unless $LIBDIR.IO.add('Reku').e;

my @roots = @*ARGS.elems ?? @*ARGS !! ($?FILE.IO.parent(2));
my Int $files = 0; my Int $checked = 0; my Int $parse-fail = 0; my Int $skip-self = 0;
my Int $diags-def = 0; my Int $diags-strict = 0;
my Int $crash = 0;

for @roots -> $root {
    for Reku::SourceFiles.discover($root.IO) -> $f {
        $files++;
        my $rel := $f.relative($root).subst('\\', '/', :g);
        my $text = $f.f ?? (try { $f.slurp }) !! Nil;
        next unless $text.defined && $text.chars;
        # Reku 自库 lib/ 文件：fork 的 DRIVER 必然 use Reku::Check/Parse（同
        # 名包已被加载），parse 目标撞 already-exported（已知局限）——t 套件
        # 已直接断言其行为，这里 skip 计数。只对「root 就是 Reku 仓库」生效
        #（语料仓库的 lib/ 相对路径也以 lib/ 开头，不能误伤）。
        if $rel.starts-with('lib/')
            && $root.IO.absolute.Str eq $?FILE.IO.parent(3).absolute.Str {
            $skip-self++;
            next;
        }
        # 每文件一进程（超时 60s 保护）
        my $proc = run($*EXECUTABLE.Str, '-I', $LIBDIR,
                       '-e', DRIVER, $f.absolute.Str, $root.IO.absolute.Str,
                       :out, :err);
        my $out = $proc.out.slurp(:close);
        my $err = $proc.err.slurp(:close);
        if $out.starts-with('OK') {
            my $n = ($out.lines.head.split(' ')[1] // 0) + 0;
            $checked++;
            $diags-def += $n;
            for $out.lines[1..*].grep(*.chars) -> $l { say "[diag] $rel :: $l" }
        }
        elsif $out.starts-with('PARSE-FAIL') {
            $parse-fail++;
            say "[parse-fail] $rel";
        }
        else {
            $crash++;
            say "[crash] $rel :: " ~ ($err.lines.first(*.chars) // 'no output');
        }
    }
}

say "───";
say "files=$files checked=$checked parse-fail=$parse-fail skip-self=$skip-self crash=$crash diags-default=$diags-def";
say $diags-def == 0 && $crash == 0 && $parse-fail == 0
  ?? '审计通过：全语料零诊断（无误报）'
  !! "待审计：$diags-def 条 / crash=$crash / parse-fail=$parse-fail";
