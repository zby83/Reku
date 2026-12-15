#!/usr/bin/env raku
# =============================================================================
# reku —— Raku 静态工具集 CLI 总入口（check / fmt / lint / types）。
#
# flag 面对齐 raku-pm 手感：--staged / --baseline / --write-baseline /
# --quiet / --strict / --strict-all / --check（fmt）/ --jobs。
# =============================================================================

use lib $?FILE.IO.parent.parent.add('lib');
use JSON::Fast;
use Reku::Lint;
use Reku::TypesFork;
use Reku::Fmt;
use Reku::Types;
use Reku::Check;
use Reku::SourceFiles;

#| usage 文本。
sub usage(--> Nil) {
    print qq:to/HELP/;
    reku — Raku 静态工具集（解析/检查/格式化/渐进类型）

    用法：
      reku <子命令> [目录] [选项]
      reku --version | -V         打印版本（单一事实源 META6.json）

    子命令：
      check [目录]        轻量门禁：lint 硬错误 + fmt --check（不通过则退出码 1）
      fmt   [目录]        格式化（--check 只验不改；--staged 只处理暂存区；
                         --lenient 时无法 parse 的文件不阻断退出码）
      lint  [目录]        四规则静态检查（--staged / --baseline / --write-baseline）
      types [目录]        渐进类型检查（--no-reveal 关闭揭示；--strict /
                          --strict-all / --baseline / --write-baseline；
                          --no-cache 绕过增量缓存，全量重算）

    常用选项：
      --quiet             静默（只看退出码）
      --jobs=N            波次并行数（默认 8）

    详见 docs/DESIGN.md / docs/ROADMAP.md。
    HELP
}

#| 参数解析：返回 %( subcmd, dir, flags… )。
sub parse-args(@args --> Hash) {
    my %o = :subcmd(''), :dir('.'), :quiet(False), :jobs(8),
            :check(False), :staged(False), :baseline(False),
            :write-baseline(False), :write(False), :strict(False), :strict-all(False),
            :reveal(True), :lenient(False), :version(False), :no-cache(False);
    my @pos;
    for @args -> $a {
        given $a {
            when '--quiet' | '-q'    { %o<quiet> = True }
            when /^ '--jobs=' (\d+)/ { %o<jobs> = max(1, +$0) }
            when '--check'           { %o<check> = True }
            when '--staged'          { %o<staged> = True }
            when '--baseline'        { %o<baseline> = True }
            when '--write-baseline'  { %o<write-baseline> = True }
            when '--write'           { %o<write> = True }
            when '--strict'          { %o<strict> = True }
            when '--strict-all'      { %o<strict-all> = True }
            when '--no-reveal'       { %o<reveal> = False }
            when '--no-cache'        { %o<no-cache> = True }
            when '--lenient'         { %o<lenient> = True }
            when '--version' | '-V'  { %o<version> = True }
            when '--help' | '-h'     { %o<help> = True }
            default {
                if $a.starts-with('-') { say "未知选项：$a"; usage(); exit 2 }
                @pos.push($a);
            }
        }
    }
    %o<subcmd> = shift @pos if @pos.elems;   # 先取子命令，剩下的才是目录
    %o<dir> = @pos[0] if @pos.elems;
    %o
}

#| 静音 $*ERR 跑 &body（types 解析告警不污染 stdout）。
sub silently(&body) {
    my $*ERR = open($*SPEC.devnull, :w);
    temp $PROCESS::ERR;
    body()
}

#| fmt 子命令（raku-pm 语义）：默认单文件 stdout；--check 预览改动；
#| --write 就地落盘。目录 + --check 才有意义。
sub cmd-fmt(%o --> Int) {
    my $fmt = Reku::Fmt.new;
    my $r = $fmt.fmt(%o<dir>.IO, :quiet(%o<quiet>), :jobs(%o<jobs>),
                     :staged(%o<staged>));
    for @($r<results>).grep({ .<error>.defined }) -> $e {
        say "fmt {$e<path>.absolute}: {$e<error>}";
    }
    if %o<check> {
        my @changed = @($r<results>).grep({ .<changed> && !.<error>.defined });
        if @changed {
            say "  会改动 {+@changed} / {$r<files>} 个文件：" unless %o<quiet>;
            for @changed -> $c { say "    ~ {$c<path>.absolute}" unless %o<quiet>; }
        } else {
            say "  已是格式化状态（{$r<files>} 个文件）" unless %o<quiet>;
        }
        # --lenient：无法 parse 的文件不阻断（已知 unit module 二次 parse
        # 局限；真语法错误由 lint --staged 硬把关）——pre-commit 钩子用。
        return (@changed || (!$r<ok> && !%o<lenient>)) ?? 1 !! 0;
    }
    if %o<write> {
        my $n = 0;
        for @($r<results>).grep({ .<changed> && !.<error>.defined }) -> $c {
            $c<path>.spurt($c<formatted>, :enc('utf8'));
            $n++;
        }
        say "已格式化 {$n} / {$r<files>} 个文件" unless %o<quiet>;
        return $r<ok> ?? 0 !! 1;
    }
    # 默认 stdout：仅单文件
    if %o<dir>.IO.d {
        say "目录请用 --check（预览改动）或 --write（就地落盘）";
        return 2;
    }
    my $one = $r<results>[0];
    return 1 if $one<error>.defined;
    print $one<formatted>;
    0
}

#| lint 子命令。
sub cmd-lint(%o --> Int) {
    my $linter = Reku::Lint.new;
    my $r = $linter.lint(
        %o<dir>.IO, :quiet(%o<quiet>), :jobs(%o<jobs>),
        :baseline(%o<baseline>), :write-baseline(%o<write-baseline>),
        :staged(%o<staged>));
    $r<ok> ?? 0 !! 1
}

#| 指纹集基线路径。
my $BL-FILE = '.reku-baseline.json';

#| types 子命令：Reku::Check 全文件跑 + reveal + baseline。
sub cmd-types(%o --> Int) {
    my $level = %o<strict-all> ?? Reku::Check::Level::strict-all
              !! %o<strict>     ?? Reku::Check::Level::strict
              !! Reku::Check::Level::default;
    my $root = %o<dir>.IO.absolute.IO;
    die "目录不存在：$root" unless $root.e && $root.d;
    my @files = Reku::SourceFiles.discover($root);
    my $bl-path = $root.add($BL-FILE);

    # 基线加载（对照模式）
    my %known;    # name => Set(fingerprint)
    if %o<baseline> {
        die "基线文件不存在：$bl-path\n  先跑 reku types --write-baseline"
          unless $bl-path.f;
        my $data;
        try { $data = from-json(slurp($bl-path)); CATCH { default { Nil } } }
        die "基线文件解析失败：$bl-path" unless $data.defined && $data ~~ Hash;
        for $data.kv -> $f, %v {
            %known{$f} = Set.new: |%v<fingerprints>.List;
        }
    }

    my @all-diags;   # write-baseline 用：全局收集（file, fingerprint）
    my Int $count = 0;
    my Bool $all-ok = True;
    # 【架构 v2：每文件一子进程（TypesFork，对齐 lint/fmt）】——进程内
    # 循环对互 use 多文件仓库状态污染卡死（Duckula 实测 18min），fork
    # 是唯一可靠路径。reveal 由子进程一起产（JSON 回传），父进程只做
    # baseline 比对与输出。
    my $scan := Reku::TypesFork::scan(@files.List, $root,
        :level($level.Str), :jobs(%o<jobs>), :reveal(%o<reveal>.Bool),
        :cache(!%o<no-cache>));
    for @($scan<results>) -> %r {
        my $name = %r<file>;
        if %r<skip> {
            next;
        }
        if !%r<ok> {
            say "types {$name}: %r<error>" unless %o<quiet>;
            $all-ok = False;
            next;
        }
        # reveal 输出（子进程已产；quiet 时不打）
        if %o<reveal> && !%o<quiet> {
            .say for @(%r<reveal>);
        }
        # 指纹需要原文行——父进程再读一次文件（子进程已确认可读）
        my $text;
        try { $text = $root.add($name).slurp; CATCH { default { Nil } } };
        for @(%r<diags>) -> $line {
            my $fp-line = '';
            if $text.defined {
                my ($loc, $code, $msg) = $line.split(/\s+/, 3);
                my $line-no = +$loc.split(',')[0].split(':')[*-1];
                my $line-text = ($text.lines[$line-no - 1] // '').trim;
                $fp-line = "$code|$line-text";
                my $known = %o<write-baseline> || %o<baseline>
                  ?? (%known{$name}.defined && (%known{$name}{$fp-line}:exists))
                  !! False;
                next if $known;
            }
            @all-diags.push: %( :file($name), :fp($fp-line) );
            $count++;
            say $line unless %o<quiet>;
            $all-ok = False if $line.contains('E-ASSIGN')
                            || $line.contains('E-RET')
                            || $line.contains('E-ARG')
                            || $line.contains('E-METHOD');
        }
    }

    if %o<write-baseline> {
        my %by-file;
        for @all-diags -> %d {
            # 结构与 baseline-json / 加载方一致：{ file => { fingerprints => [...] } }
            #（此前 G2 假绿让 @all-diags 恒空、写 {}，掩盖了结构不一致）
            %by-file{%d<file>} //= { fingerprints => [] };
            %by-file{%d<file>}<fingerprints>.push: %d<fp>;
        }
        my $json = baseline-json(%by-file);
        $bl-path.spurt($json, :enc('utf8'));
        say "==> 基线已写入：$bl-path（{$count} 条）" unless %o<quiet>;
        return 0;
    }

    unless %o<quiet> {
        say "==> reku types：{$root}（{$scan<parsed>} 重算 / {$scan<cached>} 缓存命中 / "
          ~ "{$scan<failed>} 失败 / {$scan<skipped>} 跳过，$count 条诊断）";
        say $all-ok ?? "  ✓ 通过" !! "  ✗ 有阻断诊断（E-ASSIGN/E-RET/E-ARG/E-METHOD）";
    }
    $all-ok ?? 0 !! 1
}

#| 基线 JSON 序列化（手写，无外部依赖）。坑：%h.kv.sort(*[0]) 会把 kv 平铺项
#| 排序后拆散（Pair 不成对）——必须 .sort({ .key }) 保留 Pair。
sub baseline-json(%by-file --> Str:D) {
    my $parts = %by-file.sort({ .key }).map(-> $pair {
        my $f := $pair.key; my @fps := $pair.value<fingerprints>;
        my $fps-json = @fps.map(-> $fp {
            '"' ~ $fp.subst('\\', '\\\\', :g).subst('"', '\"', :g) ~ '"'
        }).join(',');
        '"' ~ $f ~ '":{"fingerprints":[' ~ $fps-json ~ ']}'
    }).join(',');
    '{' ~ $parts ~ '}'
}

#| check 子命令：lint 硬错误 + fmt --check（轻量门禁）。
sub cmd-check(%o --> Int) {
    my $linter = Reku::Lint.new;
    my $lr = $linter.lint(%o<dir>.IO, :quiet(True), :jobs(%o<jobs>),
                          :staged(%o<staged>));
    my $hard-lint = so @($lr<findings>).grep({ .<rule> eq 'parse-error' }).elems;
    my $fmt = Reku::Fmt.new;
    my $fr = $fmt.fmt(%o<dir>.IO, :quiet(True),
                      :jobs(%o<jobs>), :staged(%o<staged>));
    my @changed = @($fr<results>).grep({ .<changed> && !.<error>.defined }).elems;
    my $ok = !$hard-lint && !$fr<results>.grep({ .<error>.defined }).elems && !@changed;
    unless %o<quiet> {
        say "==> reku check：lint 硬错误=" ~ ($hard-lint ?? '有' !! '无')
          ~ "、fmt=" ~ (@changed ?? "{@changed} 文件待格式化" !! '已格式化')
          ~ ($fr<results>.grep({ .<error>.defined }).elems
              ?? "、fmt 错误 {@($fr<results>).grep({ .<error>.defined }).elems} 个" !! '');
        say $ok ?? "  ✓ 通过" !! "  ✗ 不通过";
    }
    $ok ?? 0 !! 1
}

# ---- 主流程 ----------------------------------------------------------------

# 版本：单一事实源 META6.json；开发态从脚本位置推仓库根，找不到 = unknown
#（发行态布局随候选项 R 一并完善）。
sub reku-version(--> Str) {
    for $*PROGRAM.IO.parent.parent.add('META6.json'),
         $*PROGRAM.IO.parent.add('META6.json') -> $p {
        next unless $p.f;
        my $data;
        try { $data = from-json($p.slurp); CATCH { default { Nil } } };
        return ~$data<version> if $data ~~ Hash && $data<version>.defined;
    }
    'unknown'
}

my %o = parse-args(@*ARGS);
usage() and exit 0 if %o<help>:exists && %o<help>;
if %o<version> {
    say 'reku ', reku-version();
    exit 0;
}
unless %o<subcmd>.chars {
    usage();
    exit 2;
}
my $code = do given %o<subcmd> {
    when 'fmt'   { cmd-fmt(%o) }
    when 'lint'  { cmd-lint(%o) }
    when 'types' { cmd-types(%o) }
    when 'check' { cmd-check(%o) }
    default { say "未知子命令：%o<subcmd>"; usage(); 2 }
};
exit $code;
