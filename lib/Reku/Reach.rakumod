# =============================================================================
# Reku::Reach —— 静态可达集清单（Precache M6 接入的「分区清单」产出方）。
#
# 从入口文件出发，沿 use / require 的本地模块边做闭包，输出：
#   reachable_modules / unreachable_modules / confidence / compile_time_effects
#
# 口径（宁漏勿误，置信度自报）：
#   · 边 = RakuAST Statement::Use ∪ Statement::Require；只保留本地 provides
#     （lib/ 下扫出来的模块名，Reku::Distribution）。
#   · require 的模块名可静态拼出（含 ::("Literal") 形式）→ 算边；
#     动态名（变量/表达式）→ unresolved + confidence = static-incomplete。
#   · compile_time_effects：可达文件里的 BEGIN / CHECK / INIT phaser。
#   · 每文件一子进程（RakuAST 编译有进程级全局状态，同进程连 parse 互 use
#     的多文件会污染 —— 与 Lint / TypesFork 同一理由）。
#   · mode 仅回显（v1 不做分支敏感分析；静态闭包对什么 mode 都一样）。
#   · content_digest 口径（消费方复算用）：对 lib/ 下全部 provides 文件按
#     rel 排序，各行 "<rel>:<sha1(原文)>" 以 \n 连接后再 sha1。
#
# 子进程协议（stdout 单行 JSON）：
#   {"ok":1,"file":"rel","deps":[...],"unresolved":[{"form","line"}],
#    "effects":[{"kind","line"}]}
#   {"ok":0,"file":"rel","error":"..."}
# =============================================================================
unit module Reku::Reach;

use nqp;
use JSON::Fast;
use Reku::Distribution;

# 本模块源码所在 lib/ 目录（开发模式给子进程 -I 用；安装模式不需要）。
my $SOURCE-DIR = $?FILE.IO.parent.parent;

# 子进程驱动：单文件 → deps / unresolved / effects 一行 JSON。
# $*PROGRAM 绑成被查文件（很多文件用 `use lib $*PROGRAM.parent...` 找本地模块）。
my constant CHILD-DRIVER = q:to/DRIVER/;
use experimental :rakuast;
use Reku::Parse;
use JSON::Fast;
my $file = @*ARGS[0].IO;
my $rel = @*ARGS[1];
my $*PROGRAM = $file;
my $text;
try { $text = $file.slurp; CATCH { default { Nil } } };
unless $text.defined {
    say to-json(%( ok => 0, file => $rel, error => 'unreadable' ));
    exit 0;
}
my $p;
my $err = '';
try { $p = Reku::Parse::parse($text, :name($rel)); CATCH { default { $err = .message.lines.first(*.chars) // '?' } } };
unless $p.defined {
    say to-json(%( ok => 0, file => $rel, error => $err ));
    exit 0;
}
# 标注 require 是否位于运行期上下文（Routine / Block / Blockoid）；BEGIN/CHECK/INIT
# 内的 require 仍按 eager 处理（编译/启动期执行）。
my %lazy-require;
{
    my sub walk-ctx($node, @anc, @rt, %seen) {
        return unless $node.defined;
        return if %seen{$node.WHICH}++;
        my Str $t = $node.^name;
        if $t eq 'RakuAST::Statement::Require' {
            my Bool $in-rt = ?@anc.first({ $_ eq any(
                <RakuAST::Sub RakuAST::Method RakuAST::Submethod
                 RakuAST::Block RakuAST::Blockoid>) });
            my Bool $in-phase = ?@anc.first({ $_ eq any(
                <RakuAST::StatementPrefix::Phaser::Begin
                 RakuAST::StatementPrefix::Phaser::Check
                 RakuAST::StatementPrefix::Phaser::Init>) });
            my Bool $lazy = $in-rt && !$in-phase;
            my Str $rt = @rt.elems ?? @rt.tail.Str !! '';
            %lazy-require{$node.WHICH} = %( lazy => $lazy, routine => $rt );
        }
        my Str $rname = '';
        if $t eq any(<RakuAST::Sub RakuAST::Method RakuAST::Submethod>) {
            $rname = try { $node.name.canonicalize } // '';
        }
        my @next = @anc;
        @next.push($t) if $t eq any(
            <RakuAST::Sub RakuAST::Method RakuAST::Submethod
             RakuAST::Block RakuAST::Blockoid
             RakuAST::StatementPrefix::Phaser::Begin
             RakuAST::StatementPrefix::Phaser::Check
             RakuAST::StatementPrefix::Phaser::Init>);
        my @nrt = @rt;
        @nrt.push($rname) if $rname.chars;
        $node.visit-children(-> $child { walk-ctx($child, @next, @nrt, %seen) });
    }
    walk-ctx($p.ast, (), (), %());
}
my @deps;
my @eager-deps;
my @lazy-deps;
my @lazy-requires;
my @unresolved;
my @effects;
for $p.nodes -> $n {
    given $n {
        when RakuAST::Statement::Use {
            my $name = $n.module-name.defined ?? $n.module-name.canonicalize !! '';
            if $name.chars {
                @deps.push($name);
                @eager-deps.push($name);
            }
        }
        when RakuAST::Statement::Require {
            my $name = $n.module-name.defined ?? $n.module-name.canonicalize !! '';
            if $name ~~ /^ <[A..Z a..z _]> <[A..Z a..z 0..9 _ -]>* [ '::' <[A..Z a..z _]> <[A..Z a..z 0..9 _ -]>* ]* $/ {
                @deps.push($name);
                my $o = $n.origin;
                my Int $line = $o.defined ?? $p.line-of($o.from) + 1 !! 0;
                my %meta = %(%lazy-require{$n.WHICH} // %( lazy => False, routine => '' ));
                if %meta<lazy> {
                    @lazy-deps.push($name);
                    @lazy-requires.push: %(
                        module => $name, line => $line,
                        routine => (%meta<routine> // '').Str,
                    );
                }
                else {
                    @eager-deps.push($name);
                }
            }
            else {
                my $o = $n.origin;
                my $line = $o.defined ?? $p.line-of($o.from) + 1 !! 0;
                my $form = $o.defined
                    ?? $p.text.substr($o.from, $o.to - $o.from).subst(/\s+/, ' ', :g).trim
                    !! '?';
                @unresolved.push: %( form => $form, line => $line );
            }
        }
        when RakuAST::StatementPrefix::Phaser::Begin
          | RakuAST::StatementPrefix::Phaser::Check
          | RakuAST::StatementPrefix::Phaser::Init {
            my $o = $n.origin;
            my $kind = $n.^name.subst('RakuAST::StatementPrefix::Phaser::', '');
            @effects.push: %( kind => $kind.uc,
                              line => ($o.defined ?? $p.line-of($o.from) + 1 !! 0) );
        }
    }
}
say to-json(%( ok => 1, file => $rel,
               deps => @deps.unique.sort.List,
               eager_deps => @eager-deps.unique.sort.List,
               lazy_deps => @lazy-deps.unique.sort.List,
               lazy_requires => @lazy-requires.sort({ $^a<line> <=> $^b<line>
                   || $^a<module> cmp $^b<module> || $^a<routine> cmp $^b<routine> }).List,
               unresolved => @unresolved.List, effects => @effects.List ));
DRIVER

#| 静态可达闭包。
#| 返回 Hash：schema / entrypoint / mode / reachable_modules /
#| unreachable_modules / confidence / unresolved / compile_time_effects /
#| content_digest / raku_version / generated_at。
our sub reach(
    IO::Path:D $root,
    Str:D :$entry!,
    Str:D :$mode = 'eval',
    Int:D :$jobs = 8,
    --> Hash
) is export {
    my Int $n-jobs := $jobs > 0 ?? $jobs !! 8;
    my $dist = Reku::Distribution.new;
    my @provides = $dist.scan-provides($root).List;
    my %path-of = $dist.provides-with-paths($root, @provides);
    my %mod-of = %path-of.invert;

    my Str $entry-rel;
    if $entry.IO.is-absolute {
        my $eio = $entry.IO.absolute.IO;
        my $rio = $root.absolute.IO;
        my $rel = try { $eio.relative($rio) };
        if $rel.defined && !$rel.Str.starts-with('..') {
            $entry-rel = $rel.Str.subst('\\', '/', :g);
        }
        else {
            $entry-rel = $eio.Str.subst('\\', '/', :g);
        }
    }
    else {
        $entry-rel = $entry.subst('\\', '/', :g).subst(/^ '.' \//, '');
    }
    my $entry-io := $entry.IO.is-absolute ?? $entry.IO !! $root.add($entry-rel);
    die "reku reach：入口文件不存在：{$entry}\n" unless $entry-io.f;

    # 子进程 -I：Reku 自己的 lib（开发态）+ 项目 lib（被解析文件的 use X 能静态解析）。
    my $proj-lib = $root.add('lib');
    my @pre = (|($SOURCE-DIR.add('Reku/Parse.rakumod').e
                 ?? ('-I' ~ $SOURCE-DIR.Str) !! ()),
               |($proj-lib.d ?? ('-I' ~ $proj-lib.absolute.Str) !! ()));
    my $exec := $*EXECUTABLE.Str;

    my %parsed;                 # rel => 子进程结果
    my @queue = ($entry-rel,);
    my %queued = $entry-rel => True;
    my %reachable;    # 模块名 => True（完整闭包，含 lazy require）
    my %eager-reach;  # 仅 eager 边（use / 顶层/相位 require）
    my %eager-files;
    my @lazy-raw;
    my @unresolved;
    my @effects;
    my Int $failed = 0;

    # 入口若本身在 lib/ 下（就是个模块）→ 它自己算可达。
    with %mod-of{$entry-rel} -> $m { %reachable{$m} = True }

    # BFS：每波 ≤ jobs 个子进程；一个文件解析完就把它的本地依赖排进下一波。
    while @queue {
        my @batch = @queue.splice(0, $n-jobs);
        my @wave = @batch.map(-> $rel {
            my $proc = Proc::Async.new($exec, |@pre, '-e', CHILD-DRIVER,
                                       $root.add($rel).absolute.Str, $rel);
            my @out; my @err;
            $proc.stdout.tap(-> $c { @out.push: $c });
            $proc.stderr.tap(-> $c { @err.push: $c });
            %( promise => $proc.start, out => @out, err => @err, :$rel, :$proc )
        });
        for @wave -> $j {
            my $proc = try { await $j<promise> };
            my $rel = $j<rel>;
            my $out := $j<out>.join;
            my $err = $j<err>.join;
            my $got := $out.chars ?? (try { from-json($out) }) !! Nil;
            if $got ~~ Hash && $got<ok> {
                %parsed{$rel} = $got;
            }
            else {
                my $detail := $err.lines.first(*.chars)
                    // ($out.chars
                          ?? "子进程输出不是合法 JSON：{$out.substr(0, 120)}"
                          !! '无输出');
                %parsed{$rel} = %( ok => 0, file => $rel, error => $detail );
            }
        }
        for @batch -> $rel {
            my %r = %parsed{$rel};
            unless %r<ok> {
                $failed++;
                # 可达文件解析失败 = 置信度不足的证据（不静默吞）
                @unresolved.push: %( file => $rel, line => 0,
                                     form => "parse-error: {%r<error>}" );
                next;
            }
            for @(%r<unresolved>) -> %u {
                @unresolved.push: %( file => $rel, line => %u<line>,
                                     form => %u<form> );
            }
            for @(%r<effects>) -> %e {
                @effects.push: %( module => (%mod-of{$rel} // $rel),
                                  kind => %e<kind>, line => %e<line> );
            }
            for @(%r<lazy_requires> // ()) -> %lr {
                @lazy-raw.push: %( file => $rel, module => (%lr<module> // '').Str,
                                   line => (%lr<line> // 0).Int,
                                   routine => (%lr<routine> // '').Str );
            }
            for @(%r<deps>) -> $d {
                next unless %path-of{$d}:exists;
                %reachable{$d} = True;
                my $p = %path-of{$d};
                unless %queued{$p}++ { @queue.push($p) }
            }
        }
    }

    # Eager 子闭包：只沿 use / 顶层或相位 require 的边遍历（不含 routine/block 内 require）。
    my @equeue = ($entry-rel,);
    %eager-files{$entry-rel} = True;
    with %mod-of{$entry-rel} -> $m { %eager-reach{$m} = True }
    while @equeue {
        my $rel = @equeue.shift;
        my %r = %parsed{$rel} // %();
        next unless %r<ok>;
        for @(%r<eager_deps> // @(%r<deps> // ())) -> $d {
            next unless %path-of{$d}:exists;
            %eager-reach{$d} = True;
            my $p = %path-of{$d};
            unless %eager-files{$p}++ { @equeue.push($p) }
        }
    }
    my @lazy-requires = @lazy-raw.map(-> %lr {
        %( file => %lr<file>, module => %lr<module>, line => %lr<line>,
           routine => %lr<routine>, eager_file => ?%eager-files{%lr<file>} );
    }).sort({ $^a<file> cmp $^b<file> || $^a<line> <=> $^b<line>
              || $^a<module> cmp $^b<module> || $^a<routine> cmp $^b<routine> }).List;

    @effects = @effects.sort({ $^a<module> cmp $^b<module>
                               || $^a<line> <=> $^b<line> });

    %(
        schema               => 1,
        entrypoint           => $entry-rel,
        mode                 => $mode,
        reachable_modules    => @provides.grep({ %reachable{$_} }).sort.List,
        eager_reachable_modules => @provides.grep({ %eager-reach{$_} }).sort.List,
        lazy_reachable_modules  => @provides.grep({ %reachable{$_} && !%eager-reach{$_} }).sort.List,
        lazy_requires        => @lazy-requires.List,
        unreachable_modules  => @provides.grep({ !%reachable{$_} }).sort.List,
        confidence           => (@unresolved.elems == 0 && $failed == 0)
                                  ?? 'certain' !! 'static-incomplete',
        unresolved           => @unresolved.List,
        compile_time_effects => @effects.List,
        content_digest       => content-digest($root, %path-of),
        raku_version         => $*RAKU.compiler.version.Str,
        generated_at         => DateTime.now.Str,
    );
}

#| 基于 reach + 本地模块体积给出 Precache profile/preload 建议（只读草稿，不写 META6）。
#| 输出 schema=reku-profile-suggest-1：preload、profiles_draft、heavy_modules、warnings。
our sub profile-suggest(
    IO::Path:D $root,
    Str:D :$entry!,
    Str:D :$mode = 'eval',
    Int:D :$jobs = 8,
    Int:D :$top = 10,
    --> Hash
) is export {
    my %r = reach($root, :$entry, :$mode, :$jobs);
    my $dist = Reku::Distribution.new;
    my @provides = $dist.scan-provides($root).List;
    my %path-of = $dist.provides-with-paths($root, @provides);
    my %reach = @(%r<reachable_modules>).map({ $_ => True });
    my %eager = @(%r<eager_reachable_modules> // @(%r<reachable_modules>)).map({ $_ => True });
    my @heavy;
    my Int $reachable-bytes = 0;
    for %path-of.kv -> $mod, $rel {
        my $f = $root.add($rel);
        my Int $bytes = $f.e ?? $f.s !! 0;
        my Int $lines = 0;
        if $f.f {
            my $t = try { $f.slurp(:enc('utf8')) };
            $lines = $t.defined ?? $t.lines.elems !! 0;
        }
        my Bool $is-reach = ?(%reach{$mod} // False);
        $reachable-bytes += $bytes if $is-reach;
        @heavy.push: %(
            module => $mod, file => $rel,
            bytes => $bytes, lines => $lines,
            reachable => $is-reach,
            eager => ?%eager{$mod},
        );
    }
    @heavy = @heavy.sort({ $^b<bytes> <=> $^a<bytes> || $^a<module> cmp $^b<module> }).List;
    my Int $lim = $top > 0 ?? $top !! 0;
    my @top-heavy = ($lim > 0 && @heavy.elems > $lim)
        ?? @heavy[0 ..^ $lim].List !! @heavy.List;

    my @warnings;
    unless (%r<confidence> // '') eq 'certain' {
        @warnings.push: '静态可达性 confidence=static-incomplete（存在动态 require/解析失败），建议仅作参考，落盘前请人工确认';
    }
    if @(%r<compile_time_effects>).elems {
        @warnings.push: '存在编译期副作用（BEGIN/CHECK/INIT），preload 顺序与副作用需人工确认';
    }
    if @(%r<lazy_requires> // ()).elems {
        @warnings.push: '存在运行期 lazy require：preload 仅包含 eager 闭包；lazy 边界见 lazy_reachable_modules/lazy_requires，可按 argv/子命令拆分 profile';
    }
    @warnings.push: 'profiles_draft 仅为 preload/isolation/warm 草稿；adapter/handler/match/argv 规则需作者按包补齐后写入 META6';

    my @preload = @(%r<eager_reachable_modules> // @(%r<reachable_modules>)).List;
    %(
        schema               => 'reku-profile-suggest-1',
        ok                   => True,
        kind                 => 'profile-suggest',
        entrypoint           => %r<entrypoint>,
        root                 => $root.Str,
        mode                 => %r<mode>,
        confidence           => %r<confidence>,
        preload              => @preload,
        profiles_draft       => %(
            preload   => @preload,
            isolation => 'auto',
            warm      => True,
            note      => 'draft only; fill adapter/handler/match/argv before writing to META6',
        ),
        reachable_modules    => %r<reachable_modules>,
        eager_reachable_modules => @(%r<eager_reachable_modules> // @(%r<reachable_modules>)).List,
        lazy_reachable_modules => @(%r<lazy_reachable_modules> // ()).List,
        lazy_requires        => @(%r<lazy_requires> // ()).List,
        unreachable_modules  => %r<unreachable_modules>,
        compile_time_effects => %r<compile_time_effects>,
        unresolved           => %r<unresolved>,
        heavy_modules        => @top-heavy,
        module_summary       => %(
            total           => @provides.elems,
            reachable       => @(%r<reachable_modules>).elems,
            eager_reachable => @(%r<eager_reachable_modules> // @(%r<reachable_modules>)).elems,
            lazy_reachable  => @(%r<lazy_reachable_modules> // ()).elems,
            unreachable     => @(%r<unreachable_modules>).elems,
            reachable_bytes => $reachable-bytes,
        ),
        warnings => @warnings.List,
    );
}

#| lib/ 下全部 provides 文件的内容摘要（口径见文件头；消费方复算用）。
#| 整个项目 lib/ 的模块依赖图（不要求入口；供 Precache P3 等消费）。
our sub deps-graph(
    IO::Path:D $root,
    Int:D :$jobs = 8,
    --> Hash
) is export {
    my Int $n-jobs := $jobs > 0 ?? $jobs !! 8;
    my $dist = Reku::Distribution.new;
    my @provides = $dist.scan-provides($root).List;
    my %path-of = $dist.provides-with-paths($root, @provides);
    my %mod-of = %path-of.invert;
    my @rels = %path-of.values.sort.List;

    my $proj-lib = $root.add('lib');
    my @pre = (|($SOURCE-DIR.add('Reku/Parse.rakumod').e
                 ?? ('-I' ~ $SOURCE-DIR.Str) !! ()),
               |($proj-lib.d ?? ('-I' ~ $proj-lib.absolute.Str) !! ()));
    my $exec := $*EXECUTABLE.Str;

    my %parsed;
    my @queue = @rels;
    while @queue {
        my @batch = @queue.splice(0, $n-jobs);
        my @wave = @batch.map(-> $rel {
            my $proc = Proc::Async.new($exec, |@pre, '-e', CHILD-DRIVER,
                                       $root.add($rel).absolute.Str, $rel);
            my @out; my @err;
            $proc.stdout.tap(-> $c { @out.push: $c });
            $proc.stderr.tap(-> $c { @err.push: $c });
            %( promise => $proc.start, out => @out, err => @err, :$rel, :$proc );
        });
        for @wave -> $j {
            my $proc = try { await $j<promise> };
            my $rel = $j<rel>;
            my $out := $j<out>.join;
            my $err = $j<err>.join;
            my $got := $out.chars ?? (try { from-json($out) }) !! Nil;
            if $got ~~ Hash && $got<ok> {
                %parsed{$rel} = $got;
            }
            else {
                my $detail := $err.lines.first(*.chars)
                    // ($out.chars ?? "子进程输出非 JSON：{$out.substr(0, 120)}" !! '无输出');
                %parsed{$rel} = %( ok => 0, file => $rel, error => $detail );
            }
        }
    }

    my %modules;
    my %reverse;
    my @unresolved;
    my Int $failed = 0;
    for @rels -> $rel {
        my Str $mod = (%mod-of{$rel} // $rel).Str;
        my %r = %parsed{$rel} // %( ok => 0, error => 'missing' );
        if %r<ok> {
            my @deps = @(%r<deps> // ()).List;
            %modules{$mod} = %( file => $rel, deps => @deps );
            for @deps -> $d {
                %reverse{$d} //= [];
                %reverse{$d}.push($mod);
            }
        }
        else {
            $failed++;
            %modules{$mod} = %( file => $rel, deps => [], error => (%r<error> // 'parse-error').Str );
            @unresolved.push: %( file => $rel, line => 0,
                                 form => "parse-error: {%r<error> // '?'}" );
        }
    }
    for %reverse.keys -> $k { %reverse{$k} = %reverse{$k}.unique.sort.List }

    %(
        schema                 => 'reku-deps-1',
        root                   => $root.Str,
        modules                => %modules,
        reverse_dependencies   => %reverse,
        confidence             => $failed == 0 ?? 'certain' !! 'static-incomplete',
        unresolved             => @unresolved.List,
        raku_version           => $*RAKU.compiler.version.Str,
        generated_at           => DateTime.now.Str,
    );
}

sub content-digest(IO::Path:D $root, %path-of --> Str:D) {
    my @lines;
    for %path-of.values.sort -> $rel {
        my $text = '';
        try { $text = $root.add($rel).slurp; CATCH { default { Nil } } };
        $text = '' unless $text.defined;
        @lines.push: $rel ~ ':' ~ nqp::sha1($text);
    }
    nqp::sha1(@lines.join("\n"));
}
