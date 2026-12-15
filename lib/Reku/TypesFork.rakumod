# =============================================================================
# Reku::TypesFork —— types 检查的 fork 引擎（每文件一子进程）。
#
# 【架构：每文件一个子进程（关键设计，别改回进程内循环）】——与 Lint/Fmt
# 同一理由：RakuAST 编译有进程级全局状态（导出注册表、GLOBAL stash），
# 同进程连续 parse 互 use 的多文件会状态污染（Duckula 实测 types CLI
# 18 分钟跑不完，且旧版双 G2 假绿恒 0 条）。子进程天然隔离，波次并行
# 摊薄启动开销。
#
# 子进程协议（stdout，每行独立 JSON 对象）：
#   {"ok":1,"file":"rel/path","diags":[...字符串行...],"reveal":[...]}
#   {"ok":0,"file":"rel/path","error":"..."}     # parse/子进程失败
#   {"skip":1,"file":"rel/path"}                 # 读不出/空文件
# =============================================================================
unit module Reku::TypesFork;

use JSON::Fast;
use experimental :rakuast;

# 本模块源码所在 lib/ 目录（开发模式给子进程 -I 用；安装模式不需要）。
my $SOURCE-DIR = $?FILE.IO.parent.parent;

# 子进程驱动：单文件 → Check::report + reveal → 两行 JSON。
# reveal 与 report 各跑一次 parse（check 内部自己 parse），开销可接受；
# $*PROGRAM 不用绑（types 不做 use lib 探测，宁漏勿误）。
my constant CHILD-DRIVER = q:to/DRIVER/;
use Reku::Check;
use Reku::Types;
use JSON::Fast;
my $file = @*ARGS[0].IO;
my $text;
try { $text = $file.slurp; CATCH { default { Nil } } };
unless $text.defined && $text.chars {
    say to-json(%( skip => 1, file => @*ARGS[1] ));
    exit 0;
}
my $level = (%*ENV<REKU_LEVEL> // 'default') eq 'strict-all'
    ?? Reku::Check::Level::strict-all
    !! (%*ENV<REKU_LEVEL> // 'default') eq 'strict'
        ?? Reku::Check::Level::strict
        !! Reku::Check::Level::default;
my $name = @*ARGS[1];
my $err = '';
my @diags;
try {
    @diags = Reku::Check::report($text, :$name, :$level).List;
    CATCH { default { $err = .message.lines.first(*.chars) // '?' } }
}
if $err.chars && !@diags.elems {
    say to-json(%( ok => 0, file => $name, error => $err ));
    exit 0;
}
my @reveal;
try {
    @reveal = Reku::Types::reveal($text, :name($name)).List;
    CATCH { default { Nil } }
}
say to-json(%( ok => 1, file => $name, diags => @diags.List,
               reveal => @reveal.List ));
DRIVER

#| fork 扫描：@files（IO::Path 列表）+ $root（相对路径基准）→ 每文件结果。
#| 返回 %( results => List of %( file, ok, diags?, reveal?, error?, skip? ),
#|         parsed => Int, failed => Int, skipped => Int )
our sub scan(
    List:D $files, IO::Path:D $root,
    Str:D :$level = 'default',
    Int:D :$jobs = 8,
    Bool:D :$reveal = True,
    --> Hash
) is export {
    # REKU_LEVEL 由父进程设给子进程（驱动读取）
    %*ENV<REKU_LEVEL> = $level;
    my @pre = $SOURCE-DIR.add('Reku/Check.rakumod').e
        ?? ('-I' ~ $SOURCE-DIR.Str) !! ();
    my $exec := $*EXECUTABLE.Str;

    my @results;
    my Int $parsed = 0;
    my Int $failed = 0;
    my Int $skipped = 0;
    # 波次并行：一波 $jobs 个子进程，await 完再起下一波
    for $files.batch($jobs) -> @wave {
        my @jobs = @wave.map(-> IO::Path $f {
            my $proc = Proc::Async.new($exec, |@pre, '-e', CHILD-DRIVER,
                                       $f.absolute.Str, $root.add($f).defined
                                         ?? rel-name($f, $root) !! '');
            my @out; my @err;
            $proc.stdout.tap(-> $c { @out.push: $c });
            $proc.stderr.tap(-> $c { @err.push: $c });
            %( promise => $proc.start, out => @out, err => @err, :$f, :$proc )
        });
        for @jobs -> $j {
            my $proc = try { await $j<promise> };
            my $name := rel-name($j<f>, $root);
            my $out := $j<out>.join;
            my $err = $j<err>.join;
            my $got := $out.chars ?? (try { from-json($out) }) !! Nil;
            if $got ~~ Hash && $got<ok> {
                %$got<file> = $name;
                @results.push: $got;
                $parsed++;
            }
            elsif $got ~~ Hash && $got<skip> {
                %$got<file> = $name;
                @results.push: $got;
                $skipped++;
            }
            elsif $got ~~ Hash && $got<ok> ~~ 0 {
                %$got<file> = $name;
                @results.push: $got;
                $failed++;
            }
            else {
                # 子进程崩溃 / 无输出 / JSON 非法：报出来，别静默吞
                my $detail := $err.lines.first(*.chars)
                          // ($out.chars ?? "输出不是合法 JSON：{$out.substr(0, 120)}"
                                        !! '无输出');
                @results.push: %( ok => 0, file => $name,
                                  error => "types 子进程失败：{$detail}" );
                $failed++;
            }
        }
    }
    @results = @results.sort({ $^a<file> cmp $^b<file> });
    %( results => @results.List, parsed => $parsed,
       failed => $failed, skipped => $skipped )
}

# 相对路径展示名（正斜杠归一）。
sub rel-name(IO::Path:D $f, IO::Path:D $root --> Str:D) {
    my $rel = try { $f.relative($root).Str } // $f.basename;
    $rel.subst('\\', '/', :g)
}
