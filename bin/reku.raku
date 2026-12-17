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
use Reku::Suppress;
use Reku::SourceFiles;
use Reku::Reach;

#| usage 文本。
sub usage(--> Nil) {
    print qq:to/HELP/;
    reku — Raku 静态工具集（解析/检查/格式化/渐进类型）

    用法：
      reku <子命令> [目录] [选项]
      reku version | --version | -V         打印版本（单一事实源 META6.json）

    子命令：
      check [目录]        轻量门禁：lint 硬错误 + fmt --check（不通过则退出码 1）
      fmt   [目录]        格式化（--check 只验不改；--staged 只处理暂存区；
                         --lenient 时无法 parse 的文件不阻断退出码）
      lint  [目录]        四规则静态检查（--staged / --baseline / --write-baseline）
      types [目录]        渐进类型检查（--no-reveal 关闭揭示；--strict /
                          --strict-all / --baseline / --write-baseline；
                          --no-cache 绕过增量缓存，全量重算）
      reach <入口文件> [目录]  静态可达集清单（入口 → use/require 闭包；
                          --mode=eval / --json / --out=FILE；Precache M6 用）
      files [目录]        列出源文件（与 lint/fmt 同一发现口径；--json 机器可读）

    常用选项：
      --json              机器可读 JSON 输出（lint / fmt / check / files / reach）
      --quiet             静默（只看退出码）
      --jobs=N            波次并行数（默认 8）
      --severity=LEVEL    最低显示级别：error / warning / info（默认 info）
      --indent=N          缩进宽度（fmt，默认 4）
      --width=N           行宽（fmt，默认 80）

    配置文件：项目根 `.reku.json`（键：severity / types.level /
      types.cache / lint.baseline / fmt.indent / fmt.width）；CLI 旗标覆盖。

    抑制注释：行尾或独占一行写 `# reku: ignore`（可选 `[E-ASSIGN, prefer-bind]`
      只抑制指定错误码/规则名；独占一行时抑制下一行）。

    详见 docs/DESIGN.md / docs/ROADMAP.md。
    HELP
}

#| 参数解析：返回 %( subcmd, dir, flags… )。
sub parse-args(@args --> Hash) {
    my %o = :subcmd(''), :dir('.'), :quiet(False), :jobs(8),
            :check(False), :staged(False), :baseline(False),
            :write-baseline(False), :write(False), :strict(False), :strict-all(False),
            :reveal(True), :lenient(False), :version(False), :no-cache(False),
            :severity('info'), :indent(4), :width(80),
            :json(False), :mode('eval'), :out(''), :entry('');
    my %explicit;    # 显式给过的旗标（配置文件只填没给过的）
    my @pos;
    for @args -> $a {
        given $a {
            when '--quiet' | '-q'    { %o<quiet> = True; %explicit<quiet> = True }
            when /^ '--jobs=' (\d+)/ { %o<jobs> = max(1, +$0); %explicit<jobs> = True }
            when '--check'           { %o<check> = True; %explicit<check> = True }
            when '--staged'          { %o<staged> = True; %explicit<staged> = True }
            when '--baseline'        { %o<baseline> = True; %explicit<baseline> = True }
            when '--write-baseline'  { %o<write-baseline> = True; %explicit<write-baseline> = True }
            when '--write'           { %o<write> = True; %explicit<write> = True }
            when '--strict'          { %o<strict> = True; %explicit<strict> = True }
            when '--strict-all'      { %o<strict-all> = True; %explicit<strict-all> = True }
            when '--no-reveal'       { %o<reveal> = False; %explicit<no-reveal> = True }
            when '--no-cache'        { %o<no-cache> = True; %explicit<no-cache> = True }
            when '--lenient'         { %o<lenient> = True; %explicit<lenient> = True }
            when /^ '--severity=' (.+) $/ {
                die "未知 --severity：$0（可选 error / warning / info）"
                  unless Reku::Suppress::valid-level(~$0);
                %o<severity> = ~$0;
                %explicit<severity> = True;
            }
            when /^ '--indent=' (\d+) $/ { %o<indent> = +$0; %explicit<indent> = True }
            when /^ '--width=' (\d+) $/  { %o<width> = +$0; %explicit<width> = True }
            when '--json'            { %o<json> = True; %explicit<json> = True }
            when /^ '--mode=' (.+) $/ { %o<mode> = ~$0; %explicit<mode> = True }
            when /^ '--out=' (.+) $/  { %o<out> = ~$0; %explicit<out> = True }
            when /^ '--root=' (.+) $/ { %o<dir> = ~$0; %explicit<root> = True }
            when '--version' | '-V'  { %o<version> = True }
            when '--help' | '-h'     { %o<help> = True }
            default {
                if $a.starts-with('-') { say "未知选项：$a"; usage(); exit 2 }
                @pos.push($a);
            }
        }
    }
    %o<subcmd> = shift @pos if @pos.elems;   # 先取子命令，剩下的才是目录
    # reach 的位置参数是「入口文件 [目录]」；其它子命令是「[目录]」。
    if %o<subcmd> eq 'reach' {
        %o<entry> = @pos.shift if @pos.elems;
        %o<dir> = @pos[0] if @pos.elems;
    }
    else {
        %o<dir> = @pos[0] if @pos.elems;
    }
    %o<explicit> = %explicit;
    %o
}

#| 配置文件 `.reku.json`（项目根）：只填 CLI 没显式给过的旗标。
#| 键：severity / types.level / types.cache / lint.baseline / fmt.indent / fmt.width。
sub apply-config(%o --> Nil) {
    my $path := %o<dir>.IO.add('.reku.json');
    return unless $path.f;
    my $cfg;
    try { $cfg = from-json($path.slurp); CATCH { default { Nil } } };
    die "配置文件解析失败：{$path}" unless $cfg ~~ Hash;
    my %ex := %o<explicit>;
    if !(%ex<severity>:exists) && $cfg<severity> ~~ Str && $cfg<severity>.chars {
        die "配置 severity 非法：{$cfg<severity>}（error / warning / info）"
          unless Reku::Suppress::valid-level($cfg<severity>);
        %o<severity> = $cfg<severity>.lc;
    }
    if $cfg<types> ~~ Hash {
        my $lv := $cfg<types><level>;
        if $lv ~~ Str && $lv.chars && !(%ex<strict>:exists) && !(%ex<strict-all>:exists) {
            given $lv.lc {
                when 'strict'     { %o<strict> = True }
                when 'strict-all' { %o<strict-all> = True }
                when 'default'    { }
                default { die "配置 types.level 非法：$lv（default / strict / strict-all）" }
            }
        }
        if $cfg<types><cache> ~~ Bool && !(%ex<no-cache>:exists) {
            %o<no-cache> = True unless $cfg<types><cache>;
        }
    }
    if $cfg<lint> ~~ Hash && $cfg<lint><baseline> ~~ True
       && !(%ex<baseline>:exists) && !(%ex<write-baseline>:exists)
       && !(%ex<staged>:exists) {
        %o<baseline> = True;
    }
    if $cfg<fmt> ~~ Hash {
        %o<indent> = +$cfg<fmt><indent>
          if $cfg<fmt><indent> ~~ Int && !(%ex<indent>:exists);
        %o<width>  = +$cfg<fmt><width>
          if $cfg<fmt><width> ~~ Int && !(%ex<width>:exists);
    }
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
    my Bool $as-json = ?%o<json>;
    my $r = $fmt.fmt(%o<dir>.IO, :quiet(%o<quiet> || $as-json), :jobs(%o<jobs>),
                     :staged(%o<staged>), :indent(%o<indent>), :width(%o<width>));
    my &emit = -> Int $code {
        if $as-json {
            my %out = %(
                ok      => ?$r<ok>,
                files   => $r<files>.Int,
                changed => $r<changed>.Int,
                results => @($r<results>).map(-> $x {
                    %( path      => $x<path>.absolute.Str,
                       formatted => ($x<formatted> // '').Str,
                       changed   => ?$x<changed>,
                       error     => $x<error>.defined ?? $x<error>.Str !! Nil )
                }).List,
            );
            say to-json(%out, :sorted-keys);
        }
        $code
    };
    unless $as-json {
        for @($r<results>).grep({ .<error>.defined }) -> $e {
            say "fmt {$e<path>.absolute}: {$e<error>}";
        }
    }
    if %o<check> {
        my @changed = @($r<results>).grep({ .<changed> && !.<error>.defined });
        if !$as-json {
            if @changed {
                say "  会改动 {+@changed} / {$r<files>} 个文件：" unless %o<quiet>;
                for @changed -> $c { say "    ~ {$c<path>.absolute}" unless %o<quiet>; }
            } else {
                say "  已是格式化状态（{$r<files>} 个文件）" unless %o<quiet>;
            }
        }
        # --lenient：无法 parse 的文件不阻断（已知 unit module 二次 parse
        # 局限；真语法错误由 lint --staged 硬把关）——pre-commit 钩子用。
        return emit((@changed || (!$r<ok> && !%o<lenient>)) ?? 1 !! 0);
    }
    if %o<write> {
        my $n = 0;
        for @($r<results>).grep({ .<changed> && !.<error>.defined }) -> $c {
            $c<path>.spurt($c<formatted>, :enc('utf8'));
            $n++;
        }
        say "已格式化 {$n} / {$r<files>} 个文件" unless %o<quiet> || $as-json;
        return emit($r<ok> ?? 0 !! 1);
    }
    # 默认 stdout：仅单文件
    if %o<dir>.IO.d {
        if $as-json {
            my %out = %( ok => False, error => '目录请用 --check（预览改动）或 --write（就地落盘）', files => 0, changed => 0, results => [] );
            say to-json(%out, :sorted-keys);
            return 2;
        }
        say "目录请用 --check（预览改动）或 --write（就地落盘）";
        return 2;
    }
    my $one = $r<results>[0];
    return emit(1) if $one<error>.defined;
    unless $as-json { print $one<formatted>; }
    emit(0)
}

#| lint 子命令。
sub cmd-lint(%o --> Int) {
    my $linter = Reku::Lint.new;
    my Bool $as-json = ?%o<json>;
    my $r = $linter.lint(
        %o<dir>.IO, :quiet(%o<quiet> || $as-json), :jobs(%o<jobs>),
        :baseline(%o<baseline>), :write-baseline(%o<write-baseline>),
        :staged(%o<staged>), :severity(%o<severity>));
    say to-json($r, :sorted-keys) if $as-json;
    $r<ok> ?? 0 !! 1
}

#| files 子命令：源文件枚举（与 lint/fmt 的 Reku::SourceFiles 同一口径）。
sub cmd-files(%o --> Int) {
    my $root = %o<dir>.IO.absolute.IO;
    unless $root.e && $root.d {
        if %o<json> {
            say to-json(%( ok => False, error => "目录不存在：$root", files => [] ), :sorted-keys);
        }
        else {
            say "目录不存在：$root";
        }
        return 2;
    }
    my @files = Reku::SourceFiles.new.discover($root);
    my @rel = @files.map(-> $f { $f.relative($root).Str.subst('\\', '/', :g) }).sort.List;
    if %o<json> {
        say to-json(%( ok => True, root => $root.Str, count => +@rel, files => @rel ), :sorted-keys);
    }
    else {
        .say for @rel;
    }
    0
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
            # --severity 过滤（error/warning/info）：只看达到阈值的问题；
            # 过滤掉的不计数、不阻断（口径与展示一致）。
            my $dcode := ($line.split(/\s+/, 3)[1] // '');
            next unless Reku::Suppress::wanted($dcode, %o<severity>);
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
                          :staged(%o<staged>), :severity(%o<severity>));
    my $hard-lint = so @($lr<findings>).grep({ .<rule> eq 'parse-error' }).elems;
    my $fmt = Reku::Fmt.new;
    my $fr = $fmt.fmt(%o<dir>.IO, :quiet(True),
                      :jobs(%o<jobs>), :staged(%o<staged>));
    my Int $changed = @($fr<results>).grep({ .<changed> && !.<error>.defined }).elems;
    my @fmt-errors = @($fr<results>).grep({ .<error>.defined });
    my $ok = !$hard-lint && !@fmt-errors.elems && !$changed;
    if %o<json> {
        my %out = %(
            ok         => ?$ok,
            hard_lint  => $hard-lint.Int,
            fmt_changed => $changed,
            fmt_errors => @fmt-errors.elems,
            lint       => $lr,
            fmt        => %( ok => ?$fr<ok>, files => $fr<files>.Int, changed => $fr<changed>.Int,
                             errors => @fmt-errors.map(-> $e {
                                 %( path => $e<path>.absolute.Str, error => $e<error>.Str )
                             }).List ),
        );
        say to-json(%out, :sorted-keys);
    }
    elsif !%o<quiet> {
        say "==> reku check：lint 硬错误=" ~ ($hard-lint ?? '有' !! '无')
          ~ "、fmt=" ~ ($changed ?? "{$changed} 文件待格式化" !! '已格式化')
          ~ (@fmt-errors.elems ?? "、fmt 错误 {@fmt-errors.elems} 个" !! '');
        say $ok ?? "  ✓ 通过" !! "  ✗ 不通过";
    }
    $ok ?? 0 !! 1
}

#| reach 子命令：静态可达集清单（Precache M6 消费的 JSON）。
sub cmd-reach(%o --> Int) {
    my $root = %o<dir>.IO.absolute.IO;
    die "目录不存在：$root" unless $root.e && $root.d;
    unless %o<entry>.chars {
        say 'reach 需要入口文件：reku reach <入口> [目录] [--mode=eval] [--json] [--out=FILE]';
        return 2;
    }
    my %r = Reku::Reach::reach($root, :entry(%o<entry>), :mode(%o<mode>),
                               :jobs(%o<jobs>));
    my $json := to-json(%r, :sorted-keys);
    %o<out>.IO.spurt($json ~ "\n", :enc('utf8')) if %o<out>.chars;
    if %o<json> {
        say $json;
    }
    elsif !%o<quiet> {
        my $reach-n := @(%r<reachable_modules>).elems;
        my $unreach-n := @(%r<unreachable_modules>).elems;
        my $unres-n := @(%r<unresolved>).elems;
        say "==> reku reach：{%r<entrypoint>}（mode={%r<mode>}）";
        say "  可达 {$reach-n} / 不可达 {$unreach-n} 模块，置信度 {%r<confidence>}"
          ~ ($unres-n ?? "（{$unres-n} 条动态 require 未解析）" !! '');
        for @(%r<compile_time_effects>) -> %e {
            say "  compile_time_effects: {%e<module>} {%e<kind>}@" ~ %e<line>;
        }
        say "  content_digest: {%r<content_digest>}";
    }
    return 0;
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
    # Installed form (site/bin copy; code in the zef/raku-pm store): there is no
    # META6.json next to the script, so fall back to the distribution metadata.
    my $dist = try {
        $*REPO.resolve(
            CompUnit::DependencySpecification.new(:short-name<Reku>)
        ).distribution;
    };
    my $v := $dist.defined && $dist.meta ~~ Hash ?? $dist.meta<version> !! Nil;
    return ~$v if $v.defined;
    'unknown'
}

my %o = parse-args(@*ARGS);
if %o<help>:exists && %o<help> {
    usage();
    exit 0;
}
if %o<version> || %o<subcmd> eq 'version' {
    say 'reku ', reku-version();
    exit 0;
}
unless %o<subcmd>.chars {
    usage();
    exit 2;
}
apply-config(%o);
my $code = do given %o<subcmd> {
    when 'fmt'   { cmd-fmt(%o) }
    when 'lint'  { cmd-lint(%o) }
    when 'types' { cmd-types(%o) }
    when 'check' { cmd-check(%o) }
    when 'reach' { cmd-reach(%o) }
    when 'files' { cmd-files(%o) }
    default { say "未知子命令：%o<subcmd>"; usage(); 2 }
};
exit $code;
