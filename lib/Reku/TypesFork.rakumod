# =============================================================================
# Reku::TypesFork —— types 检查的 fork 引擎（每文件一子进程）+ 文件级增量缓存。
#
# 【架构：每文件一个子进程（关键设计，别改回进程内循环）】——与 Lint/Fmt
# 同一理由：RakuAST 编译有进程级全局状态（导出注册表、GLOBAL stash），
# 同进程连续 parse 互 use 的多文件会状态污染（Duckula 实测 types CLI
# 18 分钟跑不完，且旧版双 G2 假绿恒 0 条）。子进程天然隔离，波次并行
# 摊薄启动开销。
#
# 【增量缓存（v1.1.0）】——诊断层零缓存的补丁：
#   缓存文件 = $root/.reku-cache.json；条目按文件存 tag + diags + reveal。
#   tag = sha1(文件内容) | 档位 | CACHE-SCHEMA | Reku 版本。
#   命中 → 不 spawn 子进程，直接用上一轮结果（86s → 温启动秒级）。
#   只缓存成功（ok:1）结果：失败/跳过不缓存（环境错误不能钉死）；
#   schema/版本/档位/内容任一变化 → 该文件重新 spawn。
#   ⚠ 键成立的依据：CLI types 的跨文件依赖未接入（子进程不传 stubs），
#   诊断只依赖本文件内容 + 档位 + Reku 版本。将来接入 stubs 必须把依赖
#   文件的哈希也纳入 tag（否则改了 A 却用着 B 的旧诊断）。
#
# 子进程协议（stdout，每行独立 JSON 对象）：
#   {"ok":1,"file":"rel/path","diags":[...字符串行...],"reveal":[...]}
#   {"ok":0,"file":"rel/path","error":"..."}     # parse/子进程失败
#   {"skip":1,"file":"rel/path"}                 # 读不出/空文件
# =============================================================================
unit module Reku::TypesFork;

use nqp;
use JSON::Fast;
use experimental :rakuast;

# 本模块源码所在 lib/ 目录（开发模式给子进程 -I 用；安装模式不需要）。
my $SOURCE-DIR = $?FILE.IO.parent.parent;

# 缓存结构版本：改动 diags/reveal 的语义/格式时手动 +1（旧缓存自动作废）。
my constant CACHE-SCHEMA = 1;
my constant CACHE-FILE = '.reku-cache.json';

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

#| Reku 版本（缓存 key 的失效依据；读 META6.json 单一事实源）。
sub reku-version(--> Str:D) {
    state $v;
    $v //= do {
        my $meta := $SOURCE-DIR.parent.add('META6.json');
        my $d := $meta.f ?? (try { from-json($meta.slurp) }) !! Nil;
        ($d ~~ Hash && $d<version>.defined) ?? $d<version>.Str !! 'unknown'
    };
    $v
}

#| 内容哈希（nqp::sha1：MoarVM 有 sha1 没 sha256；非安全用途，仅作缓存键）。
sub content-hash(Str:D $text --> Str:D) {
    nqp::sha1($text)
}

#| 文件 tag：内容 + 档位 + schema + 版本，任一变化即失效。
sub cache-tag(Str:D $text, Str:D $level --> Str:D) {
    content-hash($text) ~ '|' ~ $level ~ '|' ~ CACHE-SCHEMA ~ '|' ~ reku-version()
}

#| 读缓存文件；不存在/损坏/schema 不符 → 空（当作全冷启动，绝不炸）。
sub load-cache(IO::Path:D $p --> Hash) {
    return %() unless $p.f;
    my $data;
    try { $data = from-json($p.slurp); CATCH { default { Nil } } };
    return %() unless $data ~~ Hash;
    return %() unless ($data<schema> // 0) == CACHE-SCHEMA;
    return %() unless $data<files> ~~ Hash;
    my %e;
    for $data<files>.kv -> $k, $v {
        %e{$k} = $v if $v ~~ Hash && ($v<tag> // '') ~~ Str && $v<tag>.chars;
    }
    %e
}

#| 写缓存文件（sorted-keys：输出稳定，方便 diff；直接 spurt——半截写入
#| 由 load-cache 的损坏兜底消化）。
sub save-cache(IO::Path:D $p, %entries --> Nil) {
    my %files;
    for %entries.kv -> $k, $v {
        %files{$k} = %( tag => $v<tag>,
                        diags => @($v<diags> // ()).List,
                        reveal => @($v<reveal> // ()).List );
    }
    $p.spurt(to-json(%( schema => CACHE-SCHEMA, files => %files ), :sorted-keys),
             :enc('utf8'));
}

#| 计算缓存文件路径：显式 :$cache-dir 时把缓存隔离到该目录
#| （文件名含项目根哈希，多个项目共用同一目录不互撞）；否则默认 $root/.reku-cache.json。
our sub cache-path-for(
    IO::Path:D $root,
    Str:D :$cache-dir = '',
    --> IO::Path:D
) is export {
    return $root.add(CACHE-FILE) unless $cache-dir.chars;
    my $dir = $cache-dir.IO.absolute.IO;
    my $key := content-hash($root.absolute.Str.subst('\\', '/', :g));
    $dir.add('reku-cache-' ~ $key ~ '.json');
}

#| fork 扫描：@files（IO::Path 列表）+ $root（相对路径基准）→ 每文件结果。
#| 返回 %( results => List of %( file, ok, diags?, reveal?, error?, skip? ),
#|         parsed => Int, cached => Int, failed => Int, skipped => Int,
#|         cache_path => Str, cache_dir => Str )
#| :cache 默认开；!cache 时既不读也不写缓存文件（全量重算）。
#| :cache-dir 非空时缓存写到隔离目录（REKU_CACHE_DIR / --cache-dir 由 CLI 传入），
#| 不写项目根的 .reku-cache.json。
our sub scan(
    List:D $files, IO::Path:D $root,
    Str:D :$level = 'default',
    Int:D :$jobs = 8,
    Bool:D :$reveal = True,
    Bool:D :$cache = True,
    Str:D :$cache-dir = '',
    --> Hash
) is export {
    my $cache-path = $cache ?? cache-path-for($root, :$cache-dir) !! $root.add(CACHE-FILE);
    if $cache && $cache-dir.chars {
        my $cdir = $cache-path.parent;
        unless $cdir.d {
            try $cdir.mkdir(:parents);
            die "缓存目录无法创建：$cdir" unless $cdir.d;
        }
    }
    my %entries = $cache ?? load-cache($cache-path) !! ();

    my @results;
    my Int $parsed = 0;
    my Int $failed = 0;
    my Int $skipped = 0;
    my Int $cached = 0;

    # 第一趟：读文件算 tag，命中的直接复用；未命中的进 @todo。
    my @todo;
    for @$files -> $f {
        my $rel = rel-name($f, $root);
        my $text;
        try { $text = $f.slurp; CATCH { default { Nil } } };
        if !$text.defined || !$text.chars {
            @results.push: %( skip => 1, file => $rel );
            %entries{$rel}:delete;
            $skipped++;
            next;
        }
        my $tag := cache-tag($text, $level);
        my $e = %entries{$rel};
        if $cache && $e && (($e<tag> // '') eq $tag) && $e<diags> ~~ Array {
            @results.push: %( ok => 1, file => $rel,
                              diags => @($e<diags>).List,
                              reveal => @($e<reveal> // ()).List );
            $cached++;
            next;
        }
        @todo.push: %( :$f, :$rel, :$tag );
    }

    # 第二趟：未命中的文件走子进程（每文件一个子进程，波次并行）。
    # REKU_LEVEL 由父进程设给子进程（驱动读取）
    %*ENV<REKU_LEVEL> = $level;
    # 子进程 -I：Reku 自己的 lib（开发态）+ 项目 lib（被解析文件的 use X
    # 能静态解析；否则干净 CI 环境里项目模块未安装会 parse-error）。
    my $proj-lib := $root.add('lib');
    my @pre = (|($SOURCE-DIR.add('Reku/Check.rakumod').e
                ?? ('-I' ~ $SOURCE-DIR.Str) !! ()),
               |($proj-lib.d ?? ('-I' ~ $proj-lib.absolute.Str) !! ()));
    my $exec := $*EXECUTABLE.Str;

    for @todo.batch($jobs) -> @wave {
        my @jobs = @wave.map(-> %t {
            my $proc = Proc::Async.new($exec, |@pre, '-e', CHILD-DRIVER,
                                       %t<f>.absolute.Str, %t<rel>);
            my @out; my @err;
            $proc.stdout.tap(-> $c { @out.push: $c });
            $proc.stderr.tap(-> $c { @err.push: $c });
            %( promise => $proc.start, out => @out, err => @err, :%t, :$proc )
        });
        for @jobs -> $j {
            my $proc = try { await $j<promise> };
            my $name := $j<t><rel>;
            my $out := $j<out>.join;
            my $err = $j<err>.join;
            my $got := $out.chars ?? (try { from-json($out) }) !! Nil;
            if $got ~~ Hash && $got<ok> {
                %$got<file> = $name;
                @results.push: $got;
                $parsed++;
                %entries{$name} = %( tag => $j<t><tag>,
                                     diags => @($got<diags> // ()).List,
                                     reveal => @($got<reveal> // ()).List );
            }
            elsif $got ~~ Hash && $got<skip> {
                %$got<file> = $name;
                @results.push: $got;
                %entries{$name}:delete;
                $skipped++;
            }
            elsif $got ~~ Hash && $got<ok> ~~ 0 {
                %$got<file> = $name;
                @results.push: $got;
                %entries{$name}:delete;   # 失败不缓存（环境错误不钉死）
                $failed++;
            }
            else {
                # 子进程崩溃 / 无输出 / JSON 非法：报出来，别静默吞
                my $detail := $err.lines.first(*.chars)
                          // ($out.chars ?? "输出不是合法 JSON：{$out.substr(0, 120)}"
                                        !! '无输出');
                @results.push: %( ok => 0, file => $name,
                                  error => "types 子进程失败：{$detail}" );
                %entries{$name}:delete;
                $failed++;
            }
        }
    }

    @results = @results.sort({ $^a<file> cmp $^b<file> });
    save-cache($cache-path, %entries) if $cache;
    %( results => @results.List, parsed => $parsed, cached => $cached,
       failed => $failed, skipped => $skipped,
       cache_path => ($cache ?? $cache-path.Str !! ''),
       cache_dir  => $cache-dir )
}

# 相对路径展示名（正斜杠归一）。
sub rel-name(IO::Path:D $f, IO::Path:D $root --> Str:D) {
    my $rel = try { $f.relative($root).Str } // $f.basename;
    $rel.subst('\\', '/', :g)
}
