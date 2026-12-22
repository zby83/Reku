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
use Reku::AST::Serialize;
use Reku::AST::Query;
use Reku::AST::Diff;
use Reku::AST::Render;
use Reku::AST::Errors;
use Reku::AST::Reduce;
use Reku::AST::Stats;
use Reku::AST::Shell;
use Reku::Fix;
use Reku::Migrate;
use Reku::Rename;
use Reku::Lazy;

#| 统一 legacy JSON 契约附加字段（不改已有 schema 名）：schema_version/tool/ok。
sub contract-json(%h --> Hash:D) {
    my %out = %h;
    %out<schema_version> //= 1;
    %out<tool> //= %( name => 'Reku', version => reku-version() );
    %out<ok> = True unless %out<ok>:exists;
    %out;
}

#| migrate 目录模式：每个文件一个干净子进程（避免 RakuAST/包声明同进程污染），
#| 子进程注册项目 lib/ 后跑 Reku::Migrate::migrate-source 并把结果 JSON 写回 stdout。
my constant MIGRATE-CHILD-DRIVER = q:to/DRIVER/;
use Reku::Migrate;
use JSON::Fast;
my @args = @*ARGS;
my Str $root = @args.shift;
my Str $rel = @args.shift;
my Str $target = @args.shift;
my Str $rules = @args.shift;
my Bool $safe-only = @args.shift eq '1';
my Bool $unsafe = @args.shift eq '1';
my IO::Path $root-io = $root.IO;
my IO::Path $file = $root-io.add($rel);
my $*PROGRAM = $file;   # 让文件内 `use lib $*PROGRAM.parent...` 正确解析本地 tools/lib
# 项目 lib/ 由父进程以 `-I` 传入（编译期生效）：若目标 `use` 的模块与运行
# 时自带的模块同名（例如 Rakudo Star 自带 JSON::Fast，而项目也提供
# JSON::Fast），编译期先装项目 lib 只会装载项目那一份，避免同进程装载两份
# 不同 compunit 后导出符号撞 GLOBAL（Merging GLOBAL symbols failed）。
chdir($root);
my $text = try { $file.slurp(:enc('utf8')) };
my $res;
if !$text.defined {
    $res = %(
        schema => 'rakuast-json-1', ok => False, kind => 'migrate',
        target => $target, source => $rel, stage => 'read',
        error => "读取失败：{$file}",
        findings => ().List, count => 0, applied => 0, skipped => ().List,
        suggested => ().List, report_only => ().List,
        changed => False, diff => '', syntax_ok => False,
    );
}
else {
    $res = try {
        Reku::Migrate::migrate-source($text, :name($rel), :$target, :rules($rules),
            :$safe-only, :$unsafe);
    };
    my $err = $!;
    if !$res.defined {
        $res = %(
            schema => 'rakuast-json-1', ok => False, kind => 'migrate',
            target => $target, source => $rel, stage => 'internal',
            error => "migrate 失败：" ~ ($err.defined ?? $err.message.Str !! '未知错误'),
            findings => ().List, count => 0, applied => 0, skipped => ().List,
            suggested => ().List, report_only => ().List,
            changed => False, diff => '', syntax_ok => False,
        );
    }
}
say to-json($res, :sorted-keys);
DRIVER

#| usage 文本。
sub usage(--> Nil) {
    print qq:to/HELP/;
    reku — Raku 静态工具集（解析/检查/格式化/渐进类型）

    用法：
      reku <子命令> [目录] [选项]
      reku version | --version | -V | -v    打印版本（单一事实源 META6.json）

    子命令：
      check [目录]        轻量门禁：lint 硬错误 + fmt --check（不通过则退出码 1）
      fmt   [目录]        格式化（--check 只验不改；--staged 只处理暂存区；
                         --lenient 时无法 parse 的文件不阻断退出码）
      lint  [目录]        六规则静态检查（--staged / --baseline / --write-baseline）
      fix   [目录]        自动修复 lint 诊断（默认 --dry-run；--write 落盘；
                          --rules=a,b / --safe-only / --unsafe / --diff / --json /
                          --staged；应用后自动重解析 + 重跑 lint + 幂等复检）
      types [目录]        渐进类型检查（--no-reveal 关闭揭示；--strict /
                          --strict-all / --baseline / --write-baseline；
                          --no-cache 绕过增量缓存，全量重算；
                          --cache-dir=DIR 隔离增量缓存目录，或设 REKU_CACHE_DIR）
      reach <入口文件> [目录]  静态可达集清单（入口 → use/require 闭包；
                          --mode=eval / --json / --out=FILE；--profile-suggest
                          生成 Precache profile/preload 草稿 + 重模块诊断；Precache M6 用）
      files [目录]        列出源文件（与 lint/fmt 同一发现口径；--json 机器可读）
      deps [目录]         项目模块依赖图（modules.deps + reverse_dependencies；--json）
      ast dump <文件|目录> RakuAST 结构视图导出（rakuast-json-1；--format=json /
                          jsonl / tree / dot / mermaid / html；--out=FILE；--compact；--span；
                          --stable-only 只保留全 stable 祖先链；--stats 节点统计）
      ast query <选择器> <文件|目录>  查询 AST 节点（--json；--limit=N；--with-span）
      ast shell [文件]    交互/管道 AST REPL（.load/query/node/deparse/tree/.quit）
      ast stats <文件|目录> [--top=N] [--json]  AST 节点类型/稳定性/缺失 range 统计
      ast at <文件:行:列>        定位最内层节点（行列 1 基，输出带祖先链）
      ast show <文件> <id|路径>  按 id 或点分路径查看节点
      ast compare <a> <b>        结构化对比两文件（忽略 range/空白；有差异退出码 1；
                                  --context=N 或 --context 附源码上下文，默认前后 3 行）
      ast roundtrip <文件|目录>   .AST → .DEPARSE → .AST 结构往返检查（--forgiving=FILE）
      ast explain-error <文件>    解析错误上下文诊断（不改变 Rakudo 报错行为；
                                  --with-rakupp 附带 Raku++ 结构化诊断，可选不依赖）
      ast reduce <文件>           最小复现 reducer（--kind=parse-error|deparse-fail|roundtrip-fail；
                                  --predicate-cmd='命令 \{file\}' 外部谓词，退出码非 0 视为复现；
                                  --max-seconds=N / --out=FILE）
      migrate <文件|目录>         6.e 迁移配方（--target=6.e；--check 只检查；--write 落盘；
                                  --safe-only / --unsafe / --rules=a,b / --diff / --json；
                                  安全自动改写 + report-only 报告，支持目录批量）
      rename <旧名> <新名> [目录] 保守重命名（Reku::Workspace 索引；词法变量 / 属性
                                  （\$.x/\$!x）/ 跨文件导出 sub / class / role / method /
                                  submethod；Package::name 限定；--at=<文件:行:列> <新名>
                                  按声明位置重命名；--write 落盘，默认 dry-run；
                                  --diff 显示 unified diff（文本模式默认已带）；--json）
      lazy <文件|目录>            延迟加载 codemod（保守：顶层独立 use、无导出/无编译期
                                  副作用/仅 routine body 限定调用时移入 require；其余只
                                  review；--check 有候选 exit 1；--write 落盘；--diff；--json）

    常用选项：
      --json              机器可读 JSON 输出（lint / fmt / check / fix / files / reach）
      --quiet             静默（只看退出码）
      --rules=a,b         fix 只启用指定规则（默认全部可修复规则）
      --safe-only         fix 只考虑 safe 规则（排除 review 建议）
      --unsafe            fix --write 时同时应用 review 级修复
      --dry-run           fix 只预览不落盘（默认；与 --write 互斥）
      --diff              fix 文本输出附带 unified diff
      --jobs=N            波次并行数（默认 8）
      --paths=a,b         限定路径/文件集（相对项目目录，逗号分隔；支持 files/lint/fmt/types/check/fix）
      --severity=LEVEL    最低显示级别：error / warning / info（默认 info）
      --indent=N          缩进宽度（fmt，默认 4）
      --width=N           行宽（fmt，默认 80）

    配置文件：项目根 `.reku.json`（键：severity / types.level /
      types.cache / types.cache_dir / lint.baseline / fmt.indent / fmt.width）；
      CLI 旗标覆盖。缓存目录优先级：--cache-dir > REKU_CACHE_DIR > types.cache_dir。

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
            :cache-dir(''), :paths(''),
            :severity('info'), :indent(4), :width(80),
            :json(False), :mode('eval'), :out(''), :entry(''),
            :format('json'), :compact(False), :span(False),
            :stats(False), :stable-only(False), :with-span(False),
            :limit(0), :top(20), :forgiving(''), :profile-suggest(False),
            :kind('parse-error'), :max-seconds(30), :predicate-cmd(''),
            :with-rakupp(False), :context(0), :target('6.e'),
            :rules(''), :safe-only(False), :unsafe(False),
            :dry-run(False), :diff(False), :at(''),
            :ast-sub(''), :ast-args([]);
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
            when '--dry-run'         { %o<dry-run> = True; %explicit<dry-run> = True }
            when '--diff'            { %o<diff> = True; %explicit<diff> = True }
            when '--safe-only'       { %o<safe-only> = True; %explicit<safe-only> = True }
            when '--unsafe'          { %o<unsafe> = True; %explicit<unsafe> = True }
            when /^ '--rules=' (.+) $/ { %o<rules> = ~$0; %explicit<rules> = True }
            when '--strict'          { %o<strict> = True; %explicit<strict> = True }
            when '--strict-all'      { %o<strict-all> = True; %explicit<strict-all> = True }
            when '--no-reveal'       { %o<reveal> = False; %explicit<no-reveal> = True }
            when '--no-cache'        { %o<no-cache> = True; %explicit<no-cache> = True }
            when /^ '--cache-dir=' (.+) $/ { %o<cache-dir> = ~$0; %explicit<cache-dir> = True }
            when /^ '--paths=' (.+) $/ { %o<paths> = ~$0; %explicit<paths> = True }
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
            when /^ '--format=' (.+) $/ { %o<format> = ~$0; %explicit<format> = True }
            when '--compact'         { %o<compact> = True; %explicit<compact> = True }
            when '--span'            { %o<span> = True; %explicit<span> = True }
            when '--stats'           { %o<stats> = True; %explicit<stats> = True }
            when '--stable-only'     { %o<stable-only> = True; %explicit<stable-only> = True }
            when '--with-span'       { %o<with-span> = True; %explicit<with-span> = True }
            when '--profile-suggest' { %o<profile-suggest> = True; %explicit<profile-suggest> = True }
            when /^ '--limit=' (\d+) $/ { %o<limit> = +$0; %explicit<limit> = True }
            when /^ '--top=' (\d+) $/   { %o<top> = +$0; %explicit<top> = True }
            when '--context' { %o<context> = 3; %explicit<context> = True }
            when /^ '--context=' (\d+) $/ { %o<context> = +$0; %explicit<context> = True }
            when /^ '--forgiving=' (.+) $/ { %o<forgiving> = ~$0; %explicit<forgiving> = True }
            when '--ignore-comments' { %o<ignore-comments> = True; %explicit<ignore-comments> = True }
            when /^ '--kind=' (.+) $/ { %o<kind> = ~$0; %explicit<kind> = True }
            when /^ '--max-seconds=' (\d+) $/ { %o<max-seconds> = +$0; %explicit<max-seconds> = True }
            when /^ '--predicate-cmd=' (.*) $/ { %o<predicate-cmd> = ~$0; %explicit<predicate-cmd> = True }
            when '--with-rakupp' { %o<with-rakupp> = True; %explicit<with-rakupp> = True }
            when /^ '--target=' (.+) $/ { %o<target> = ~$0; %explicit<target> = True }
            when /^ '--at=' (.+) $/ { %o<at> = ~$0; %explicit<at> = True }
            when /^ '--root=' (.+) $/ { %o<dir> = ~$0; %explicit<root> = True }
            when '--version' | '-V' | '-v'  { %o<version> = True }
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
    elsif %o<subcmd> eq 'ast' {
        %o<ast-sub> = @pos.shift if @pos.elems;
        %o<ast-args> = @pos.List;
    }
    elsif %o<subcmd> eq 'rename' {
        if (%o<at> // '').chars {
            %o<rename-new> = @pos.shift if @pos.elems;
            if @pos.elems { %o<dir> = @pos[0]; %o<dir-set> = True }
        }
        else {
            %o<rename-old> = @pos.shift if @pos.elems;
            %o<rename-new> = @pos.shift if @pos.elems;
            if @pos.elems { %o<dir> = @pos[0]; %o<dir-set> = True }
        }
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
        if $cfg<types><cache_dir> ~~ Str && $cfg<types><cache_dir>.chars
           && !(%ex<cache-dir>:exists)
           && !(%*ENV<REKU_CACHE_DIR> // '').chars {
            %o<cache-dir> = $cfg<types><cache_dir>.Str;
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

#| 路径比较用归一化：反斜杠→正斜杠、去尾斜杠；Windows 大小写不敏感。
sub norm-fs-path(Str $s --> Str) {
    my Str $t := $s.subst('\\', '/', :g).subst(/ '/'+ $/, '');
    $*DISTRO.is-win ?? $t.lc !! $t;
}

#| 解析 --paths=a,b 为项目根内的绝对文件/目录列表（不存在/越界/非源文件直接报错，
#| 避免拼错路径时静默 0 文件造成假绿）。
sub resolve-include-paths(%o, IO::Path:D $root --> List) {
    my Str $raw = (%o<paths> // '').Str.trim;
    return () unless $raw.chars;
    my $root-abs = $root.absolute.IO;
    my Str $root-n := norm-fs-path($root-abs.Str);
    my @out;
    for $raw.split(',').map(*.trim).grep(*.chars) -> $entry {
        my $io = $entry.IO;
        my $raw-abs = ($io.is-absolute ?? $io.absolute.IO !! $root-abs.add($io).absolute.IO);
        die "路径不存在：{$entry}" unless $raw-abs.e;
        my $abs = try { $raw-abs.resolve } // $raw-abs;
        my Str $n = norm-fs-path($abs.Str);
        die "路径不在项目目录内：{$entry}" unless $n eq $root-n || $n.starts-with($root-n ~ '/');
        if $abs.f && !Reku::SourceFiles.source-file($abs) {
            die "不是 Reku 源文件：{$entry}";
        }
        @out.push: $abs;
    }
    @out.unique.sort(*.Str).List;
}

sub include-path-labels(@include-paths, IO::Path $root --> List) {
    return () unless @include-paths.elems;
    @include-paths.map(-> $p { $p.relative($root.absolute.IO).Str.subst('\\', '/', :g) }).List;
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
    my $root-abs = %o<dir>.IO.absolute.IO;
    my @inc = resolve-include-paths(%o, $root-abs);
    my @path-labels = include-path-labels(@inc, $root-abs);
    my $r = $fmt.fmt(%o<dir>.IO, :quiet(%o<quiet> || $as-json), :jobs(%o<jobs>),
                     :staged(%o<staged>), :indent(%o<indent>), :width(%o<width>),
                     :include-paths(@inc));
    my &emit = -> Int $code {
        if $as-json {
            my %out = %(
                schema  => 'reku-fmt-1',
                kind    => 'fmt',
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
            %out<paths> = @path-labels.List if @path-labels.elems;
            say to-json(contract-json(%out), :sorted-keys);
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
            my %out = %( schema => 'reku-fmt-1', kind => 'fmt', ok => False,
                error => '目录请用 --check（预览改动）或 --write（就地落盘）',
                files => 0, changed => 0, results => [] );
            say to-json(contract-json(%out), :sorted-keys);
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
    my $root-abs = %o<dir>.IO.absolute.IO;
    my @inc = resolve-include-paths(%o, $root-abs);
    my @path-labels = include-path-labels(@inc, $root-abs);
    my $r = $linter.lint(
        %o<dir>.IO, :quiet(%o<quiet> || $as-json), :jobs(%o<jobs>),
        :baseline(%o<baseline>), :write-baseline(%o<write-baseline>),
        :staged(%o<staged>), :severity(%o<severity>),
        :include-paths(@inc));
    if $as-json {
        my %out = $r.Hash;
        %out<schema> = 'reku-lint-1';
        %out<kind> = 'lint';
        %out<paths> = @path-labels.List if @path-labels.elems;
        say to-json(contract-json(%out), :sorted-keys);
    }
    $r<ok> ?? 0 !! 1
}

#| fix --staged：git 仓库顶层。
sub fix-git-toplevel(IO::Path:D $dir --> IO::Path) {
    my $p = try { run('git', '-C', $dir.Str, 'rev-parse', '--show-toplevel',
                      :out, :err) };
    die "git 不可用或 {$dir} 不在 git 仓库里（--staged 需要 git）"
      unless $p.defined && $p ~~ Proc;
    my $top = $p.out.slurp(:close).trim;
    die "git rev-parse --show-toplevel 失败：{$p.err.slurp(:close).lines.head // '未知错误'}"
      unless $p.exitcode == 0 && $top.chars;
    $top.IO;
}

#| fix --staged：暂存区里仍存在且属于源文件扩展名的相对路径（相对仓库顶层）。
sub fix-staged-files(IO::Path:D $dir --> List) {
    my $p = try { run('git', '-C', $dir.Str, '-c', 'core.quotepath=false',
                      'diff', '--cached', '--name-only', :out, :err) };
    die "git 不可用（--staged 需要 git）" unless $p.defined && $p ~~ Proc;
    die "git diff --cached 失败：{$p.err.slurp(:close).lines.head // '未知错误'}"
      unless $p.exitcode == 0;
    my @out;
    for $p.out.slurp(:close).lines -> $rel {
        next unless $rel.chars;
        my $f = $dir.add($rel);
        @out.push: $rel.subst('\\', '/', :g) if $f.f && Reku::SourceFiles.source-file($f);
    }
    @out.sort.List;
}

#| fix 子命令：诊断（lint）→ 规划 TextEdit → 应用 → 闭环验证（重解析 + 重跑 lint
#| 对比 + 幂等复检）→ 按 --write 落盘。默认 dry-run；review 规则需 --unsafe。
sub cmd-fix(%o --> Int) {
    my Bool $as-json = ?%o<json>;
    my sub emit-fail(Str:D $msg, Int:D $code --> Int) {
        if $as-json {
            say to-json(contract-json(%( schema => 'rakuast-json-1', ok => False, kind => 'fix',
                           error => $msg )), :sorted-keys);
        }
        else { say $msg; }
        $code;
    }
    my Bool $write = ?%o<write>;
    return emit-fail('不能同时使用 --write 与 --dry-run', 2) if $write && %o<dry-run>;
    return emit-fail('不能同时使用 --safe-only 与 --unsafe', 2)
      if %o<safe-only> && %o<unsafe>;

    my $path = %o<dir>.IO.absolute.IO;
    return emit-fail("路径不存在：{$path}", 2) unless $path.e;
    return emit-fail("路径既不是文件也不是目录：{$path}", 2)
      unless $path.f || $path.d;

    my @inc;
    if (%o<paths> // '').Str.trim.chars {
        return emit-fail('fix --paths 需要目录目标（单文件模式直接传文件路径即可）', 2) if $path.f;
        return emit-fail('fix --paths 不支持与 --staged 同用', 2) if %o<staged>;
        my $inc-res := try { resolve-include-paths(%o, $path) };
        my $inc-err = $!;
        return emit-fail($inc-err.message.Str, 2) if $inc-err.defined;
        @inc = @($inc-res);
    }

    my @fixable = Reku::Fix::fix-rules().map(*<id>).List;
    my @rules = @fixable;
    if %o<rules>.chars {
        my @pick = %o<rules>.split(',').map(*.trim).grep(*.chars).unique.List;
        return emit-fail('--rules 不能为空', 2) unless @pick.elems;
        for @pick -> $r {
            unless $r (elem) @fixable {
                return emit-fail("未知或不可自动修复的规则：$r（可修复：{@fixable.join(', ')}）", 2);
            }
        }
        @rules = @pick;
    }

    my Bool $staged = ?%o<staged>;
    my $fix-root;
    my @findings;
    my %abs-of;
    my Int $files-count = 0;
    my Str $prep-err = '';

    if $path.f {
        # 单文件：以所在项目的 lib 上一级为 root（若位于 lib/ 下），否则父目录。
        $fix-root = ($path.parent.basename eq 'lib' && $path.parent.parent.d)
            ?? $path.parent.parent !! $path.parent;
        my $rel-obj = try { $path.relative($fix-root.absolute) };
        my Str $rel = $rel-obj.defined
            ?? $rel-obj.Str.subst('\\', '/', :g) !! $path.basename;
        my $text = try { $path.slurp(:enc<utf8>) };
        if !$text.defined {
            $prep-err = "读取失败：{$path}";
        }
        else {
            my $fs = try { Reku::Lint.new.lint-text($text, $rel, :root($fix-root)) };
            my $ferr = $!;
            if !$fs.defined {
                $prep-err = "lint 失败：" ~ ($ferr.defined ?? $ferr.message.Str !! '未知错误');
            }
            else {
                @findings = @($fs);
                %abs-of{$rel} = $path;
                $files-count = 1;
            }
        }
    }
    elsif $staged {
        my $top = try { fix-git-toplevel($path) };
        my $gerr = $!;
        if !$top.defined {
            $prep-err = $gerr.defined ?? $gerr.message.Str !! 'git 不可用或不支持 --staged';
        }
        else {
            $fix-root = $top;
            my $lr = try {
                Reku::Lint.new.lint($path, :quiet(True), :jobs(%o<jobs>),
                    :staged(True), :severity('info'));
            };
            my $lerr = $!;
            if !$lr.defined {
                $prep-err = "lint 失败：" ~ ($lerr.defined ?? $lerr.message.Str !! '未知错误');
            }
            else {
                @findings = @($lr<findings>);
                my @st = try { fix-staged-files($top) } // ();
                $files-count = @st.elems;
            }
        }
    }
    else {
        $fix-root = $path;
        my $lr = try {
            Reku::Lint.new.lint($path, :quiet(True), :jobs(%o<jobs>),
                :severity('info'), :include-paths(@inc));
        };
        my $lerr = $!;
        if !$lr.defined {
            $prep-err = "lint 失败：" ~ ($lerr.defined ?? $lerr.message.Str !! '未知错误');
        }
        else {
            @findings = @($lr<findings>);
            $files-count = @($lr<files> // 0).Int;
        }
    }
    return emit-fail($prep-err, 2) if $prep-err.chars;

    my Str $root-str = $fix-root.Str;
    my %by-file;
    for @findings -> $f {
        my Str $rel = ($f<file> // '').Str;
        next unless $rel.chars;
        %by-file{$rel}.push($f);
    }
    my %selected = @rules.map({ $_.Str => True });
    my @cands = %by-file.keys.sort.List.grep(-> $rel {
        so @(%by-file{$rel}).grep(-> $f {
            my Str $r = ($f<rule> // '').Str;
            ($r eq 'parse-error') || ?(%selected{$r} // False)
        }).elems;
    }).List;

    my @results;
    my Int $changed-files = 0;
    my Int $edits-count = 0;
    my Int $suggested-count = 0;
    my Int $written = 0;
    my Bool $all-ok = True;

    for @cands -> $rel {
        my $abs = %abs-of{$rel} // $fix-root.add($rel);
        my $text = try { $abs.slurp(:enc<utf8>) };
        if !$text.defined {
            my Str $msg = "读取失败：{$abs}";
            @results.push: %(
                schema => 'rakuast-json-1', ok => False, kind => 'fix',
                path => $rel, changed => False, after => '',
                edits => ().List, suggested => ().List, skipped => ().List,
                diff => '', syntax_ok => False, error => $msg, notes => ().List,
                verification => %( ok => False, error => $msg ),
            );
            $all-ok = False;
            next;
        }
        my $fr = try {
            Reku::Fix::fix-file($text, @(%by-file{$rel}), :name($rel),
                :root($root-str), :rules(@rules),
                :safe-only(%o<safe-only>), :unsafe(%o<unsafe>));
        };
        my $ferr = $!;
        if !$fr.defined {
            my Str $msg = "fix 失败：" ~ ($ferr.defined ?? $ferr.message.Str !! '未知错误');
            @results.push: %(
                schema => 'rakuast-json-1', ok => False, kind => 'fix',
                path => $rel, changed => False, after => '',
                edits => ().List, suggested => ().List, skipped => ().List,
                diff => '', syntax_ok => False, error => $msg, notes => ().List,
                verification => %( ok => False, error => $msg ),
            );
            $all-ok = False;
            next;
        }

        my %res = %$fr;
        my Str $after = %res<after>;
        my Bool $r-ok = ?%res<ok>;
        my Bool $r-changed = ?%res<changed>;
        $changed-files++ if $r-changed;
        $edits-count += @(%res<edits> // ()).elems;
        $suggested-count += @(%res<suggested> // ()).elems;

        if $write && $r-changed && $r-ok && %res<syntax_ok> {
            my $werr;
            try {
                $abs.spurt($after, :enc('utf8'));
                CATCH { default { $werr = .message.Str } }
            }
            if $werr.defined {
                %res<error> = "写入失败：{$werr}";
                %res<ok> = False;
                $r-ok = False;
            }
            else {
                $written++;
            }
        }
        $all-ok = False unless $r-ok;
        %res<after>:delete;
        @results.push: %res;
    }

    my Bool $pending = $changed-files > 0;
    my Int $code = !$all-ok ?? 1 !! $write ?? 0 !! ($pending ?? 1 !! 0);

    if $as-json {
        my %out = %(
            schema      => 'rakuast-json-1',
            ok          => ?$all-ok,
            kind        => 'fix',
            dry_run     => ?(!$write),
            write       => ?$write,
            unsafe      => ?%o<unsafe>,
            safe_only   => ?%o<safe-only>,
            rules       => @rules.List,
            files       => $files-count,
            candidates  => @results.elems,
            changed     => $changed-files,
            edits       => $edits-count,
            suggested   => $suggested-count,
            written     => $written,
            results     => @results.List,
        );
        say to-json(contract-json(%out), :sorted-keys);
    }
    else {
        if !%o<quiet> {
            my Str $mode = $write ?? 'write' !! 'dry-run';
            say "==> reku fix（{$mode}）：扫描 {$files-count} 文件，命中 {@results.elems} 文件；"
              ~ "可应用 {$edits-count} 处，review 建议 {$suggested-count} 处"
              ~ ($write ?? "，已写入 {$written} 文件" !! '');
            for @results -> %r {
                my Bool $ok = ?(%r<ok> // False);
                my Int $ne = @(%r<edits> // ()).elems;
                my Int $ns = @(%r<suggested> // ()).elems;
                my Str $line = "  " ~ ($ok ?? '✓' !! '✗') ~ " " ~ (%r<path> // '')
                  ~ ($write ?? " applied={$ne}" !! " edits={$ne}")
                  ~ " suggested={$ns}";
                $line ~= " error=" ~ %r<error> if (%r<error> // '').chars;
                say $line;
                for @(%r<edits> // ()) -> $e {
                    my Int $ln = ($e<range><start><line> // 0) + 1;
                    my Int $ch = ($e<range><start><character> // 0) + 1;
                    say "    [" ~ ($e<safety> // '') ~ "] " ~ ($e<rule> // '')
                      ~ " @ $ln:$ch -> `" ~ ($e<replacement> // '') ~ "`";
                }
                for @(%r<suggested> // ()) -> $e {
                    my Int $ln = ($e<range><start><line> // 0) + 1;
                    my Int $ch = ($e<range><start><character> // 0) + 1;
                    say "    (suggested/--unsafe) [" ~ ($e<safety> // '') ~ "] "
                      ~ ($e<rule> // '') ~ " @ $ln:$ch";
                }
                if %o<diff> && (%r<diff> // '').chars {
                    print %r<diff>;
                }
            }
        }
        elsif %o<diff> {
            for @results -> %r {
                print %r<diff> if (%r<diff> // '').chars;
            }
        }
    }
    $code;
}

#| files 子命令：源文件枚举（与 lint/fmt 的 Reku::SourceFiles 同一口径）。
sub cmd-files(%o --> Int) {
    my $root = %o<dir>.IO.absolute.IO;
    unless $root.e && $root.d {
        if %o<json> {
            say to-json(contract-json(%( schema => 'reku-files-1', kind => 'files',
                ok => False, error => "目录不存在：$root", files => [] )), :sorted-keys);
        }
        else {
            say "目录不存在：$root";
        }
        return 2;
    }
    my @inc = resolve-include-paths(%o, $root);
    my @path-labels = include-path-labels(@inc, $root);
    my @files = Reku::SourceFiles.new.discover($root);
    @files = Reku::SourceFiles.new.filter-paths(@files.List, @inc) if @inc.elems;
    my @rel = @files.map(-> $f { $f.relative($root).Str.subst('\\', '/', :g) }).sort.List;
    if %o<json> {
        my %out = %( schema => 'reku-files-1', kind => 'files',
            ok => True, root => $root.Str, count => +@rel, files => @rel );
        %out<paths> = @path-labels.List if @path-labels.elems;
        say to-json(contract-json(%out), :sorted-keys);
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
    my Bool $as-json = ?%o<json>;
    my Bool $silent := ?%o<quiet> || $as-json;
    my $level = %o<strict-all> ?? Reku::Check::Level::strict-all
              !! %o<strict>     ?? Reku::Check::Level::strict
              !! Reku::Check::Level::default;
    my $root = %o<dir>.IO.absolute.IO;
    unless $root.e && $root.d {
        if $as-json {
            say to-json(contract-json(%( schema => 'reku-types-1', kind => 'types',
                ok => False, error => "目录不存在：$root" )), :sorted-keys);
            return 2;
        }
        die "目录不存在：$root";
    }
    my @inc = resolve-include-paths(%o, $root);
    my @path-labels = include-path-labels(@inc, $root);
    if @inc.elems && %o<write-baseline> {
        my Str $msg := '--paths 与 --write-baseline 不能同用：只按子集写基线会丢掉其余文件。';
        if $as-json {
            say to-json(contract-json(%( schema => 'reku-types-1', kind => 'types',
                ok => False, error => $msg )), :sorted-keys);
            return 2;
        }
        die $msg;
    }
    my @files = Reku::SourceFiles.discover($root);
    @files = Reku::SourceFiles.new.filter-paths(@files.List, @inc) if @inc.elems;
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

    my @all-diags;  # write-baseline 用：全局收集（file, fingerprint）
    my @diag-rows;  # --json 用：结构化诊断（file/code/line/message）
    my Int $count = 0;
    my Bool $all-ok = True;
    # 【架构 v2：每文件一子进程（TypesFork，对齐 lint/fmt）】——进程内
    # 循环对互 use 多文件仓库状态污染卡死（Duckula 实测 18min），fork
    # 是唯一可靠路径。reveal 由子进程一起产（JSON 回传），父进程只做
    # baseline 比对与输出。
    # 缓存隔离目录优先级：--cache-dir > REKU_CACHE_DIR > .reku.json types.cache_dir
    # （apply-config 只在环境变量为空时把 types.cache_dir 写入 %o<cache-dir>）。
    my Str $cache-dir = (%o<cache-dir> // '').Str;
    $cache-dir = (%*ENV<REKU_CACHE_DIR> // '').Str unless $cache-dir.chars;
    my $scan := Reku::TypesFork::scan(@files.List, $root,
        :level($level.Str), :jobs(%o<jobs>), :reveal(%o<reveal>.Bool),
        :cache(!%o<no-cache>), :$cache-dir);
    for @($scan<results>) -> %r {
        my $name = %r<file>;
        if %r<skip> {
            next;
        }
        if !%r<ok> {
            say "types {$name}: %r<error>" unless $silent;
            $all-ok = False;
            next;
        }
        # reveal 输出（子进程已产；quiet/json 时不打）
        if %o<reveal> && !$silent {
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
            my @parts = $line.split(/\s+/, 3);
            my Str $loc0 = (@parts[0] // '').Str;
            my Str $msg0 := (@parts[2] // '').Str;
            my Int $ln0 := +($loc0.split(',')[0].split(':')[*-1] // 0);
            @diag-rows.push: %( file => $name, code => $dcode.Str, line => $ln0, message => $msg0 );
            $count++;
            say $line unless $silent;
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
        if $as-json {
            say to-json(contract-json(%(
                schema => 'reku-types-1', kind => 'types', ok => True,
                root => $root.Str, level => $level.Str, files => @files.elems,
                baseline_written => $bl-path.Str, count => $count,
                cache_path => ($scan<cache_path> // ''),
                diagnostics => @diag-rows.List,
            )), :sorted-keys);
        }
        elsif !%o<quiet> {
            say "==> 基线已写入：$bl-path（{$count} 条）";
        }
        return 0;
    }

    if $as-json {
        my %out = %(
            schema => 'reku-types-1', kind => 'types', ok => ?$all-ok,
            root => $root.Str, level => $level.Str, files => @files.elems,
            parsed => ($scan<parsed> // 0).Int, cached => ($scan<cached> // 0).Int,
            failed => ($scan<failed> // 0).Int, skipped => ($scan<skipped> // 0).Int,
            cache_path => ($scan<cache_path> // ''),
            count => $count, diagnostics => @diag-rows.List,
        );
        %out<paths> = @path-labels.List if @path-labels.elems;
        say to-json(contract-json(%out), :sorted-keys);
    }
    elsif !%o<quiet> {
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
    my $root-abs = %o<dir>.IO.absolute.IO;
    my @inc = resolve-include-paths(%o, $root-abs);
    my @path-labels = include-path-labels(@inc, $root-abs);
    my $linter = Reku::Lint.new;
    my $lr = $linter.lint(%o<dir>.IO, :quiet(True), :jobs(%o<jobs>),
                          :staged(%o<staged>), :severity(%o<severity>),
                          :include-paths(@inc));
    my $hard-lint = so @($lr<findings>).grep({ .<rule> eq 'parse-error' }).elems;
    my $fmt = Reku::Fmt.new;
    my $fr = $fmt.fmt(%o<dir>.IO, :quiet(True),
                      :jobs(%o<jobs>), :staged(%o<staged>),
                      :include-paths(@inc));
    my Int $changed = @($fr<results>).grep({ .<changed> && !.<error>.defined }).elems;
    my @fmt-errors = @($fr<results>).grep({ .<error>.defined });
    my $ok = !$hard-lint && !@fmt-errors.elems && !$changed;
    if %o<json> {
        my %out = %(
            schema     => 'reku-check-1',
            kind       => 'check',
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
        %out<paths> = @path-labels.List if @path-labels.elems;
        say to-json(contract-json(%out), :sorted-keys);
    }
    elsif !%o<quiet> {
        say "==> reku check：lint 硬错误=" ~ ($hard-lint ?? '有' !! '无')
          ~ "、fmt=" ~ ($changed ?? "{$changed} 文件待格式化" !! '已格式化')
          ~ (@fmt-errors.elems ?? "、fmt 错误 {@fmt-errors.elems} 个" !! '');
        say $ok ?? "  ✓ 通过" !! "  ✗ 不通过";
    }
    $ok ?? 0 !! 1
}

#| ast 子命令：RakuAST 结构视图导出/查询/定位/查看（docs/AST-TOOLING-ROADMAP.md）。
sub cmd-ast(%o --> Int) {
    my Str $sub = %o<ast-sub>;
    my @args = @(%o<ast-args> // []);
    my Bool $as-json = ?%o<json>;

    my sub fail(Str:D $msg, Int:D $code, Bool $force-json = False --> Int) {
        if $as-json || $force-json {
            say to-json(contract-json(%( schema => 'rakuast-json-1', ok => False, error => $msg )), :sorted-keys);
        }
        else {
            say $msg;
        }
        $code;
    }

    my sub load-parsed(Str:D $file --> Any) {
        my $path = $file.IO;
        die "文件不存在：$file" unless $path.e && $path.f;
        my $text = try { $path.slurp(:enc<utf8>) };
        die "读取失败：$file" unless $text.defined;
        my $parsed = try { Reku::Parse::parse($text, :name($file)) };
        die "解析失败：$file\n" ~ ($!.defined ?? $!.message.Str !! '解析失败') unless $parsed.defined;
        $parsed;
    }

    my sub range-str($range --> Str:D) {
        return '-' unless $range.defined;
        "{$range<start>[0]}:{$range<start>[1]}..{$range<end>[0]}:{$range<end>[1]}";
    }

    my sub fields-str($fields --> Str:D) {
        return '' unless $fields ~~ Hash && $fields.elems;
        $fields.sort({ .key }).map(-> $p { $p.key ~ '=' ~ ($p.value // 'null') }).join(' ');
    }

    my sub node-brief($n --> Hash:D) {
        %(
            id       => $n<id>,
            type     => $n<type>,
            path     => $n<path>,
            range    => $n<range>,
            fields   => $n<fields> // %(),
            span     => $n<span>,
        );
    }

    my sub say-context(Str:D $label, $items --> Nil) {
        return unless $items.defined && @($items).elems;
        say "  {$label} context:";
        for @($items) -> $c {
            my Str $mark = $c<current> ?? '>' !! ' ';
            say sprintf('    %s %4d | %s', $mark, $c<line>, $c<text>);
        }
    }

    my sub say-rakupp($res --> Nil) {
        return unless ($res<rakupp> // Any).defined;
        my $rk = $res<rakupp>;
        if $rk<available> {
            my @findings = @($rk<findings> // ());
            my Str $ver = ($rk<version> // '').Str;
            my Str $vlabel = $ver.chars ?? $ver !! 'available';
            say "  rakupp: {$vlabel} exit={$rk<exitcode>} findings={@findings.elems}";
            for @findings -> $f {
                my Str $ln = ($f<line> // '?').Str;
                my Str $msg = ($f<message> // $f.raku).Str;
                say "    rakupp line {$ln}: {$msg}";
            }
        }
        else {
            my Str $reason = ($rk<reason> // 'not found').Str;
            say "  rakupp: unavailable ({$reason})";
        }
    }

    unless $sub.chars {
        return fail('ast 需要子命令：dump / query / at / show', 2);
    }

    given $sub {
        when 'dump' {
            my Str $target = @args[0] // '';
            return fail('ast dump 需要源文件或目录：reku ast dump <文件|目录> [--format=json|jsonl|tree]', 2)
              unless $target.chars;
            my Str $fmt = %o<format>.lc;
            my Bool $json-err = $fmt eq 'json';
            unless $fmt eq any <json jsonl tree dot mermaid html> {
                return fail("不支持的 --format：$fmt（可选 json / jsonl / tree / dot / mermaid / html）", 2);
            }
            my $tio = $target.IO;
            return fail("路径不存在：$target", 2, $json-err) unless $tio.e;

            if %o<stats> {
                my $st = try { Reku::AST::Stats::ast-stats($target, :top(%o<top>)) };
                my $serr = $!;
                return fail("stats 失败：{$serr.message}", 2) if $serr.defined;
                if %o<json> {
                    say to-json($st, :sorted-keys);
                }
                else {
                    say "stats {$st<target>}: files={$st<files>} parsed={$st<parsed_files>} failed={$st<failed_files>} nodes={$st<nodes>} chars={$st<chars>}";
                    say "  stability: stable={$st<by_stability><stable>} provisional={$st<by_stability><provisional>} unsupported={$st<by_stability><unsupported>} no_range={$st<no_range>}";
                    for @($st<top>) -> $t { say "  {$t<count>}  {$t<type>}" }
                    for @($st<parse_errors>) -> $e { say "  FAIL {$e<file>}: {$e<error>}" }
                }
                return $st<ok> ?? 0 !! 1;
            }

            if $tio.d {
                unless $fmt eq any <json jsonl tree> {
                    return fail("目录 dump 只支持 --format=json|jsonl|tree（当前：$fmt）", 2, $json-err);
                }
                my @files = Reku::SourceFiles.new.discover($tio.absolute.IO).List;
                my Bool $all-ok = True;
                my Str $batch-out = '';
                if $fmt eq 'json' {
                    my @results;
                    for @files -> $f {
                        my Str $rel = (($f.relative($tio.absolute) // $f.basename).Str.subst('\\', '/', :g));
                        my $parsed = try { load-parsed($f.Str) };
                        my $perr = $!;
                        if !$parsed.defined {
                            $all-ok = False;
                            @results.push: %( file => $rel, ok => False,
                                error => ($perr.defined ?? $perr.message.Str !! '解析失败') );
                            next;
                        }
                        my $d = Reku::AST::Serialize::serialize($parsed, :span(%o<span>));
                        $d = Reku::AST::Serialize::stable-only($d) if %o<stable-only>;
                        @results.push: %( file => $rel, ok => True, doc => $d );
                    }
                    my %doc = %(
                        schema => 'rakuast-json-1', ok => ?$all-ok, kind => 'dump-batch',
                        target => $tio.absolute.Str, files => @results.List,
                    );
                    $batch-out = to-json(%doc, :sorted-keys, :pretty(!%o<compact>));
                }
                else {
                    my @parts;
                    for @files -> $f {
                        my Str $rel = (($f.relative($tio.absolute) // $f.basename).Str.subst('\\', '/', :g));
                        my $parsed = try { load-parsed($f.Str) };
                        my $perr = $!;
                        if !$parsed.defined {
                            $all-ok = False;
                            my Str $msg = $perr.defined ?? $perr.message.Str !! '解析失败';
                            if $fmt eq 'jsonl' {
                                @parts.push: to-json(%( record => 'error', file => $rel, error => $msg ),
                                    :sorted-keys, :!pretty) ~ "\n";
                            }
                            else {
                                @parts.push: "==> {$rel}: ERROR {$msg}\n";
                            }
                            next;
                        }
                        my $d = Reku::AST::Serialize::serialize($parsed, :span(%o<span>));
                        $d = Reku::AST::Serialize::stable-only($d) if %o<stable-only>;
                        if $fmt eq 'jsonl' {
                            @parts.push: Reku::AST::Serialize::dump-doc-jsonl($d);
                        }
                        else {
                            @parts.push: "==> {$rel}\n" ~ Reku::AST::Render::render-tree($d) ~ "\n";
                        }
                    }
                    $batch-out = @parts.join('');
                }
                if %o<out>.chars {
                    %o<out>.IO.spurt($batch-out, :enc('utf8'));
                }
                else {
                    print $batch-out;
                    print "\n" if $fmt eq any <json tree>;
                }
                return $all-ok ?? 0 !! 1;
            }

            my $parsed = try { load-parsed($target) };
            my $err = $!;
            unless $parsed.defined {
                return fail($err.defined ?? $err.message.Str !! '解析失败', 1, $json-err);
            }
            my Str $out;
            if %o<stable-only> {
                my $d = Reku::AST::Serialize::serialize($parsed, :span(%o<span>));
                $d = Reku::AST::Serialize::stable-only($d);
                $out = do given $fmt {
                    when 'json'    { Reku::AST::Serialize::dump-doc-json($d, :pretty(!%o<compact>)) }
                    when 'jsonl'   { Reku::AST::Serialize::dump-doc-jsonl($d) }
                    when 'tree'    { Reku::AST::Render::render-tree($d) }
                    when 'dot'     { Reku::AST::Render::render-dot($d) }
                    when 'mermaid' { Reku::AST::Render::render-mermaid($d) }
                    when 'html'    { Reku::AST::Render::render-html($d, :title($target), :source($parsed.text)) }
                };
            }
            else {
                $out = do given $fmt {
                    when 'json'    { Reku::AST::Serialize::dump-json($parsed, :span(%o<span>), :pretty(!%o<compact>)) }
                    when 'jsonl'   { Reku::AST::Serialize::dump-jsonl($parsed, :span(%o<span>)) }
                    when 'tree'    { Reku::AST::Serialize::dump-tree($parsed, :span(%o<span>)) }
                    when 'dot'     { Reku::AST::Render::render-dot(Reku::AST::Serialize::serialize($parsed)) }
                    when 'mermaid' { Reku::AST::Render::render-mermaid(Reku::AST::Serialize::serialize($parsed)) }
                    when 'html'    { Reku::AST::Render::render-html(Reku::AST::Serialize::serialize($parsed), :title($target), :source($parsed.text)) }
                };
            }
            if %o<out>.chars {
                %o<out>.IO.spurt($out, :enc('utf8'));
            }
            else {
                print $out;
                print "\n" if $fmt eq any <json tree jsonl dot mermaid>;
            }
            return 0;
        }
        when 'query' {
            my Str $selector = @args[0] // '';
            my Str $target = @args[1] // '';
            return fail('ast query 需要选择器与文件/目录：reku ast query <选择器> <文件|目录>', 2)
              unless $selector.chars && $target.chars;
            my $tio = $target.IO;
            return fail("路径不存在：$target", 2) unless $tio.e;
            my $qpre = try { Reku::AST::Query::parse-selector($selector) };
            my $qerr = $!;
            return fail("selector 错误：{$qerr.message}", 2) if $qerr.defined;

            my Bool $is-dir = $tio.d;
            my @files = $is-dir
                ?? Reku::SourceFiles.new.discover($tio.absolute.IO).List
                !! ($tio,);
            my @matches;
            my @errors;
            my Int $total = 0;
            for @files -> $f {
                my Str $fname = $is-dir
                    ?? (($f.relative($tio.absolute) // $f.basename).Str.subst('\\', '/', :g))
                    !! $target;
                my $parsed = try { load-parsed($f.Str) };
                my $perr = $!;
                if !$parsed.defined {
                    @errors.push: %( file => $fname,
                        error => ($perr.defined ?? $perr.message.Str !! '解析失败') );
                    next;
                }
                my $doc = Reku::AST::Serialize::serialize($parsed, :span(?%o<with-span>));
                my $res = try { Reku::AST::Query::query($doc, $selector) };
                for @($res // ()) -> $m {
                    my %mm = %$m;
                    %mm<file> = $fname;
                    @matches.push(%mm);
                    $total++;
                }
            }
            my Int $lim = %o<limit>.Int;
            my @limited = ($lim > 0 && @matches.elems > $lim)
                ?? @matches[0 ..^ $lim].List
                !! @matches.List;
            my Bool $ok = @errors.elems == 0;
            if $as-json {
                my %out = %(
                    schema   => 'rakuast-json-1',
                    ok       => ?$ok,
                    kind     => 'query',
                    source   => $target,
                    selector => $selector,
                    total    => $total,
                    count    => @limited.elems,
                    matches  => @limited.List,
                    errors   => @errors.List,
                );
                %out<files> = @files.elems if $is-dir;
                %out<limit> = $lim if $lim > 0;
                say to-json(%out, :sorted-keys);
            }
            else {
                for @limited -> $m {
                    my Str $fs = fields-str($m<fields>);
                    my Str $prefix = $is-dir ?? "{$m<file>}:" !! '';
                    say $prefix ~ "{$m<path>} {$m<type>} " ~ range-str($m<range>)
                        ~ ($fs.chars ?? " $fs" !! '');
                }
                say "count: {@limited.elems}";
            }
            return $ok ?? 0 !! 1;
        }
        when 'stats' {
            my Str $target = @args[0] // '';
            return fail('ast stats 需要文件或目录：reku ast stats <文件|目录> [--top=N] [--json]', 2)
              unless $target.chars;
            return fail("路径不存在：$target", 2) unless $target.IO.e;
            my $st = try { Reku::AST::Stats::ast-stats($target, :top(%o<top>)) };
            my $serr = $!;
            return fail("stats 失败：{$serr.message}", 2) if $serr.defined;
            if $as-json {
                say to-json($st, :sorted-keys);
            }
            else {
                say "stats {$st<target>}: files={$st<files>} parsed={$st<parsed_files>} failed={$st<failed_files>} nodes={$st<nodes>} chars={$st<chars>}";
                say "  stability: stable={$st<by_stability><stable>} provisional={$st<by_stability><provisional>} unsupported={$st<by_stability><unsupported>} no_range={$st<no_range>}";
                for @($st<top>) -> $t { say "  {$t<count>}  {$t<type>}" }
                for @($st<parse_errors>) -> $e { say "  FAIL {$e<file>}: {$e<error>}" }
            }
            return $st<ok> ?? 0 !! 1;
        }
        when 'shell' {
            my Str $file = @args[0] // '';
            return Reku::AST::Shell::shell-run(:$file);
        }
        when 'at' {
            my Str $loc = @args[0] // '';
            unless $loc ~~ /^ (.*) ':' (\d+) ':' (\d+) $/ {
                return fail('ast at 需要 <文件:行:列>（行列从 1 开始）：reku ast at file.raku:1:1', 2);
            }
            my Str $file = ~$0;
            my Int $line = +$1;
            my Int $col  = +$2;
            return fail("文件不存在：$file", 2) unless $file.IO.e && $file.IO.f;
            my $parsed = try { load-parsed($file) };
            my $perr = $!;
            return fail($perr.defined ?? $perr.message.Str !! '解析失败', 1) unless $parsed.defined;
            my $doc = Reku::AST::Serialize::serialize($parsed, :span(True));
            my $hit = try { Reku::AST::Query::find-at($doc, $line - 1, $col - 1) };
            my $aterr = $!;
            return fail("at 查询错误：{$aterr.message}", 2) if $aterr.defined;
            unless $hit.defined {
                return fail("位置未命中：$loc（无覆盖该 0 基范围的节点）", 1);
            }
            if $as-json {
                say to-json(%(
                    schema    => 'rakuast-json-1',
                    ok        => True,
                    kind      => 'at',
                    source    => $file,
                    line      => $line,
                    column    => $col,
                    node      => node-brief($hit<node>),
                    ancestors => @($hit<ancestors>),
                ), :sorted-keys);
            }
            else {
                my $n = $hit<node>;
                say "{$n<path>} {$n<type>} " ~ range-str($n<range>) ~
                    (fields-str($n<fields>).chars ?? ' ' ~ fields-str($n<fields>) !! '');
                if ($n<span> // Any).defined {
                    my $txt = $n<span><text>;
                    $txt = $txt.subst("\n", '\\n', :g);
                    say "  text: " ~ $txt;
                }
                for @($hit<ancestors>) -> $a {
                    say "  ^ {$a<path>} {$a<type>} " ~ range-str($a<range>);
                }
            }
            return 0;
        }
        when 'show' {
            my Str $file = @args[0] // '';
            my Str $target = @args[1] // '';
            return fail('ast show 需要 <文件> <id|路径>：reku ast show file.raku 12', 2)
              unless $file.chars && $target.chars;
            return fail("文件不存在：$file", 2) unless $file.IO.e && $file.IO.f;
            my $parsed = try { load-parsed($file) };
            my $perr = $!;
            return fail($perr.defined ?? $perr.message.Str !! '解析失败', 1) unless $parsed.defined;
            my $doc = Reku::AST::Serialize::serialize($parsed, :span(True));
            my $hit = try { Reku::AST::Query::find-node($doc, $target) };
            my $serr = $!;
            return fail("show 查询错误：{$serr.message}", 2) if $serr.defined;
            unless $hit.defined {
                return fail("找不到节点：$target（用 id 或点分路径如 0.4.5）", 1);
            }
            if $as-json {
                say to-json(%(
                    schema    => 'rakuast-json-1',
                    ok        => True,
                    kind      => 'show',
                    source    => $file,
                    node      => node-brief($hit<node>),
                    ancestors => @($hit<ancestors>),
                ), :sorted-keys);
            }
            else {
                my $n = $hit<node>;
                say "{$n<path>} {$n<type>} " ~ range-str($n<range>);
                my Str $fs = fields-str($n<fields>);
                say "  fields: $fs" if $fs.chars;
                if ($n<span> // Any).defined {
                    my $txt = $n<span><text>;
                    $txt = $txt.subst("\n", '\\n', :g);
                    say "  text: " ~ $txt;
                }
                for @($hit<ancestors>) -> $a {
                    say "  ^ {$a<path>} {$a<type>} " ~ range-str($a<range>);
                }
            }
            return 0;
        }
        when 'explain-error' {
            my Str $file = @args[0] // '';
            return fail('ast explain-error 需要源文件：reku ast explain-error <文件>', 2) unless $file.chars;
            return fail("文件不存在：$file", 2) unless $file.IO.e && $file.IO.f;
            my $text = try { $file.IO.slurp(:enc<utf8>) };
            return fail("读取失败：$file", 2) unless $text.defined;
            my $res = try { Reku::AST::Errors::explain-error($file, $text, :with-rakupp(?%o<with-rakupp>)) };
            my $eerr = $!;
            return fail("explain-error 失败：{$eerr.message}", 2) if $eerr.defined;
            if $as-json {
                say to-json($res, :sorted-keys);
            }
            elsif $res<parseable> {
                say "parseable: $file（解析成功，无语法错误）";
                say-rakupp($res);
            }
            else {
                say "source: $file";
                say "error: {$res<error>}";
                say "line: {$res<line>} column: {$res<column>}";
                for @($res<context>) -> $c {
                    my Str $mark = $c<current> ?? '>' !! ' ';
                    say sprintf('  %s %4d | %s', $mark, $c<line>, $c<text>);
                }
                if ($res<last_parseable_line> // 0) > 0 {
                    say "  last parseable prefix: lines 1..{$res<last_parseable_line>}";
                }
                say-rakupp($res);
            }
            return 0;
        }
        when 'reduce' {
            my Str $file = @args[0] // '';
            return fail('ast reduce 需要源文件：reku ast reduce <文件> [--kind=parse-error|deparse-fail|roundtrip-fail]', 2)
              unless $file.chars;
            return fail("文件不存在：$file", 2) unless $file.IO.e && $file.IO.f;
            my Str $kind = %o<kind>;
            unless $kind eq any <parse-error deparse-fail roundtrip-fail> {
                return fail("未知 --kind：$kind（可选 parse-error / deparse-fail / roundtrip-fail）", 2);
            }
            my Str $pcmd = (%o<predicate-cmd> // '').Str;
            my $text = try { $file.IO.slurp(:enc<utf8>) };
            return fail("读取失败：$file", 2) unless $text.defined;
            my $res = try { Reku::AST::Reduce::reduce-source($text, :name($file), :kind($kind),
                :max-seconds(%o<max-seconds>), :predicate-cmd($pcmd)) };
            my $rerr = $!;
            return fail("reduce 失败：{$rerr.message}", 2) if $rerr.defined;
            if $as-json {
                my %out = $res.Hash;
                %out<schema> = 'rakuast-json-1';
                %out<kind> = 'reduce';
                say to-json(%out, :sorted-keys);
            }
            elsif $res<ok> {
                say "reduced: {$res<original_lines>} -> {$res<reduced_lines>} lines, "
                    ~ "{$res<original_chars>} -> {$res<reduced_chars>} chars, attempts={$res<attempts>}"
                    ~ ($res<timed_out> ?? ' (timed out)' !! '');
                print $res<reduced_source>;
            }
            else {
                say $res<error>;
            }
            if $res<ok> && %o<out>.chars {
                %o<out>.IO.spurt($res<reduced_source>, :enc('utf8'));
            }
            return $res<ok> ?? 0 !! 1;
        }
        when 'compare' {
            my Str $fa = @args[0] // '';
            my Str $fb = @args[1] // '';
            return fail('ast compare 需要两个文件：reku ast compare <a> <b>', 2)
              unless $fa.chars && $fb.chars;
            return fail("文件不存在：$fa", 2) unless $fa.IO.e && $fa.IO.f;
            return fail("文件不存在：$fb", 2) unless $fb.IO.e && $fb.IO.f;
            my $pa = try { load-parsed($fa) };
            my $ea = $!;
            return fail($ea.defined ?? $ea.message.Str !! '解析失败', 1) unless $pa.defined;
            my $pb = try { load-parsed($fb) };
            my $eb = $!;
            return fail($eb.defined ?? $eb.message.Str !! '解析失败', 1) unless $pb.defined;
            my $da = Reku::AST::Serialize::serialize($pa);
            my $db = Reku::AST::Serialize::serialize($pb);
            my $diff = Reku::AST::Diff::diff-docs($da, $db);
            my Int $ctx = (%o<context> // 0).Int;
            $ctx = 50 if $ctx > 50;
            if $ctx > 0 {
                $diff = Reku::AST::Diff::attach-context($diff,
                    :old-text($pa.text), :new-text($pb.text), :context($ctx));
            }
            if $as-json {
                my %out = $diff.Hash;
                %out<schema> = 'rakuast-json-1';
                %out<ok> = True;
                %out<kind> = 'diff';
                %out<a> = $fa;
                %out<b> = $fb;
                %out<context> = $ctx if $ctx > 0;
                say to-json(%out, :sorted-keys);
            }
            else {
                say $diff<equal> ?? 'equal' !! 'different';
                for @($diff<changed>) -> $e {
                    say "  changed {$e<type> // ($e<old_type> // '')} {$e<old_path>} -> {$e<new_path>}"
                      ~ ($e<change> eq 'fields' ?? " fields {$e<old_fields>.raku} => {$e<new_fields>.raku}" !! " type {$e<old_type>} => {$e<new_type>}");
                    if $ctx > 0 {
                        say-context('old', $e<old_context>);
                        say-context('new', $e<new_context>);
                    }
                }
                for @($diff<moved>) -> $e {
                    say "  moved {$e<type>} {$e<old_path>} -> {$e<new_path>}";
                    if $ctx > 0 {
                        say-context('old', $e<old_context>);
                        say-context('new', $e<new_context>);
                    }
                }
                for @($diff<removed>) -> $e {
                    say "  removed {$e<type>} {$e<old_path>}";
                    say-context('old', $e<old_context>) if $ctx > 0;
                }
                for @($diff<added>) -> $e {
                    say "  added {$e<type>} {$e<new_path>}";
                    say-context('new', $e<new_context>) if $ctx > 0;
                }
                say "counts: added={$diff<counts><added>} removed={$diff<counts><removed>} changed={$diff<counts><changed>} moved={$diff<counts><moved>}";
            }
            return $diff<equal> ?? 0 !! 1;
        }
        when 'roundtrip' {
            my Str $target = @args[0] // '';
            return fail('ast roundtrip 需要文件或目录：reku ast roundtrip <文件|目录>', 2)
              unless $target.chars;
            my $tio = $target.IO;
            return fail("路径不存在：$target", 2) unless $tio.e;
            my @forgive;
            if %o<forgiving>.chars {
                my $ff = %o<forgiving>.IO;
                return fail("forgiving 文件不存在：{%o<forgiving>}", 2) unless $ff.e && $ff.f;
                for $ff.lines -> $line {
                    my Str $x = $line.trim;
                    next unless $x.chars && !$x.starts-with('#');
                    @forgive.push($x.subst('\\', '/', :g));
                }
            }
            my sub is-forgiven(Str:D $fname --> Bool:D) {
                return False unless @forgive.elems;
                my Str $n = $fname.subst('\\', '/', :g);
                for @forgive -> $pat {
                    return True if $n eq $pat || $n.ends-with('/' ~ $pat);
                }
                False;
            }
            my @files;
            if $tio.d {
                @files = Reku::SourceFiles.new.discover($tio.absolute.IO);
            }
            else {
                @files = ($tio,);
            }
            my @results;
            my Int $ok-n = 0;
            my Int $known-n = 0;
            for @files -> $f {
                my Str $fname = $f.Str;
                my $parsed = try { load-parsed($fname) };
                my $perr = $!;
                if !$parsed.defined {
                    my Bool $kf = is-forgiven($fname);
                    my %r = %( source => $fname, ok => False, stage => 'parse',
                               error => ($perr.defined ?? $perr.message.Str !! '解析失败') );
                    %r<known_fail> = True if $kf;
                    @results.push: %r;
                    $known-n++ if $kf;
                    next;
                }
                my $rt = Reku::AST::Diff::roundtrip-source($parsed);
                my Bool $kf = $rt<ok> ?? False !! is-forgiven($fname);
                my %r = %(
                    source => $fname,
                    ok     => $rt<ok>,
                    stage  => $rt<stage>,
                    counts => $rt<counts> // %(),
                    error  => $rt<error>,
                );
                %r<known_fail> = True if $kf;
                @results.push: %r;
                if $rt<ok> { $ok-n++ }
                elsif $kf { $known-n++ }
            }
            my Int $failed = @results.elems - $ok-n - $known-n;
            my %out = %(
                schema          => 'rakuast-json-1',
                ok              => $failed == 0,
                kind            => 'roundtrip',
                target          => $target,
                files           => @results.elems,
                ok_count        => $ok-n,
                failed_count    => $failed,
                known_fail_count => $known-n,
                results         => @results.List,
            );
            %out<forgiving> = %o<forgiving> if @forgive.elems;
            if $as-json {
                say to-json(%out, :sorted-keys);
            }
            else {
                say "roundtrip: {%out<ok_count>}/{%out<files>} ok, {$failed} failed"
                  ~ ($known-n ?? ", {$known-n} known-fail" !! '');
                for @results -> $r {
                    unless $r<ok> {
                        my Str $tag = ($r<known_fail> // False) ?? 'KNOWN-FAIL' !! 'FAIL';
                        say "  {$tag} {$r<source>} [{$r<stage>}] {$r<error> // ($r<counts>.raku)}";
                    }
                }
            }
            return %out<ok> ?? 0 !! 1;
        }
        default {
            return fail("ast 子命令暂未实现：$sub（当前支持 dump / query / shell / stats / at / show / compare / roundtrip / explain-error / reduce）", 2);
        }
    }
}

#| migrate 子命令：6.e 迁移配方（文件或目录批量；safe 自动应用 / review 需 --unsafe /
#| report-only 仅报告；--check 只检查 / --write 落盘 / 默认预览）。
sub cmd-migrate(%o --> Int) {
    my Bool $as-json = ?%o<json>;
    my sub emit-fail(Str:D $msg, Int:D $code --> Int) {
        if $as-json {
            say to-json(contract-json(%( schema => 'rakuast-json-1', ok => False, kind => 'migrate',
                           error => $msg )), :sorted-keys);
        }
        else { say $msg; }
        $code;
    }
    my Str $target = (%o<target> // '6.e').Str;
    return emit-fail("不支持的 target：$target（当前支持 6.e）", 2)
      unless $target eq '6.e';
    return emit-fail('不能同时使用 --check 与 --write', 2)
      if %o<check> && %o<write>;
    return emit-fail('不能同时使用 --safe-only 与 --unsafe', 2)
      if %o<safe-only> && %o<unsafe>;

    my @all-ids = Reku::Migrate::recipes().map(*<id>).List;
    my @pick;
    if %o<rules>.chars {
        @pick = %o<rules>.split(',').map(*.trim).grep(*.chars).unique.List;
        return emit-fail('--rules 不能为空', 2) unless @pick.elems;
        for @pick -> $r {
            unless $r (elem) @all-ids {
                return emit-fail("未知 recipe：$r（可用：{@all-ids.join(', ')}）", 2);
            }
        }
    }
    my Str $rules-str = @pick.elems ?? @pick.join(',') !! '';

    my Str $raw-path = %o<dir>;
    my $path = $raw-path.IO.absolute.IO;
    return emit-fail("路径不存在：{$raw-path}", 2) unless $path.e;
    return emit-fail("路径既不是文件也不是目录：{$raw-path}", 2)
      unless $path.f || $path.d;
    my Bool $is-single = $path.f;
    my @files = $is-single
        ?? ($path,)
        !! Reku::SourceFiles.new.discover($path).List;

    # 解析源码里的 use 本地模块需要项目 lib 在 @INC 可见。
    my $project-root = $is-single
        ?? (($path.parent.basename eq 'lib' && $path.parent.parent.d)
            ?? $path.parent.parent !! $path.parent)
        !! $path;
    my $lib = $project-root.add('lib');
    if $lib.d {
        CompUnit::RepositoryRegistry.use-repository(
            CompUnit::Repository::FileSystem.new(:prefix($lib.absolute.Str)));
    }

    my @results;
    my Int $changed-files = 0;
    my Int $written = 0;
    my Int $findings-total = 0;
    my Int $applied-total = 0;
    my Int $suggested-total = 0;
    my Int $report-total = 0;
    my Int $failed-files = 0;
    my Bool $all-ok = True;

    my $handle-result = -> %rr, IO::Path $f {
        my Bool $r-ok = ?(%rr<ok> // False);
        my Bool $changed = ?(%rr<changed> // False);
        $findings-total += @(%rr<findings> // ()).elems;
        $applied-total += (%rr<applied> // 0).Int;
        $suggested-total += @(%rr<suggested> // ()).elems;
        $report-total += @(%rr<report_only> // ()).elems;
        $changed-files++ if $changed;

        if %o<write> && $changed && $r-ok {
            my $werr;
            try {
                $f.spurt(%rr<after> // '', :enc('utf8'));
                CATCH { default { $werr = .message.Str } }
            }
            if $werr.defined {
                %rr<error> = "写入失败：{$werr}";
                %rr<ok> = False;
                $r-ok = False;
            }
            else {
                $written++;
            }
        }
        $failed-files++ unless $r-ok;
        $all-ok = False unless $r-ok;
        %rr<after>:delete;
        @results.push: %rr;
    };

    my $error-result = -> Str:D $rel, Str:D $stage, Str:D $msg, IO::Path $f {
        my %rr = %(
            schema => 'rakuast-json-1', ok => False, kind => 'migrate',
            target => $target, source => $rel, stage => $stage, error => $msg,
            findings => ().List, count => 0, applied => 0, skipped => ().List,
            suggested => ().List, report_only => ().List,
            changed => False, diff => '', syntax_ok => False,
        );
        $handle-result(%rr, $f);
    };

    if $is-single {
        my Str $rel = $raw-path;
        my $text = try { $path.slurp(:enc<utf8>) };
        if !$text.defined {
            $error-result($rel, 'read', "读取失败：{$rel}", $path);
        }
        else {
            # 单文件模式与目录模式对齐：$*PROGRAM 指向被查文件，并按位置注册项目 lib/。
            my $*PROGRAM = $path;
            my Str $abs-str = $path.absolute.Str.subst('\\', '/', :g);
            my $proj-lib;
            my $lib-idx = $abs-str.lc.rindex('/lib/');
            if $lib-idx.defined {
                my $cand = $abs-str.substr(0, $lib-idx + 4).IO;
                $proj-lib = $cand if $cand.d;
            }
            if !$proj-lib.defined {
                my $cwd = $*CWD.absolute.IO;
                my Str $cwd-str = $cwd.Str.subst('\\', '/', :g).lc;
                my $cand = $cwd.add('lib');
                $proj-lib = $cand if $cand.d && $abs-str.lc.starts-with($cwd-str ~ '/');
            }
            if $proj-lib.defined {
                CompUnit::RepositoryRegistry.use-repository(
                    CompUnit::Repository::FileSystem.new(:prefix($proj-lib.absolute.Str)));
            }
            my $res = try {
                Reku::Migrate::migrate-source($text, :name($rel), :$target,
                    :rules($rules-str), :safe-only(%o<safe-only>), :unsafe(%o<unsafe>));
            };
            my $merr = $!;
            if !$res.defined {
                my Str $msg = "migrate 失败：" ~ ($merr.defined ?? $merr.message.Str !! '未知错误');
                $error-result($rel, 'internal', $msg, $path);
            }
            else {
                $handle-result(%$res, $path);
            }
        }
    }
    else {
        # 目录批量：每文件一个干净子进程，波次并行（避免 RakuAST/包声明同进程污染）。
        my @job-list;
        for @files -> $f {
            my Str $rel = (($f.relative($path.absolute) // $f.basename).Str.subst('\\', '/', :g));
            @job-list.push: %( file => $f, rel => $rel );
        }
        my Str $reku-lib = $?FILE.IO.parent.parent.add('lib').Str;
        my $proj-lib-dir = $path.add('lib');
        my @lib-args = "-I$reku-lib";
        @lib-args.push("-I{$proj-lib-dir.absolute.Str}") if $proj-lib-dir.d;
        my Int $jobs = (%o<jobs> // 8).Int > 0 ?? (%o<jobs> // 8).Int !! 8;
        my $is-transient = -> $got {
            ?($got.defined && $got ~~ Hash && !($got<ok> // False)
              && (($got<error> // '').Str ~~ /'Permission denied' | 'repo-id' | 'Failed to open file'/));
        };
        my $spawn-sync = -> %job {
            my $proc = try {
                run $*EXECUTABLE.Str, |@lib-args, '-e', MIGRATE-CHILD-DRIVER,
                    $path.Str, %job<rel>, $target, $rules-str,
                    %o<safe-only> ?? '1' !! '0', %o<unsafe> ?? '1' !! '0', :out, :err,
                    :enc<utf8-c8>;
            };
            return %( got => Nil, out => '', err => 'spawn failed' ) unless $proc.defined;
            my $out = try { $proc.out.slurp(:close) } // '';
            my $err = try { $proc.err.slurp(:close) } // '';
            my $got = $out.chars ?? (try { from-json($out) }) !! Nil;
            %( got => $got, out => $out, err => $err );
        };
        for @job-list.batch($jobs) -> @wave {
            my @procs = @wave.map(-> %job {
                my $proc = Proc::Async.new($*EXECUTABLE.Str, |@lib-args, '-e',
                    MIGRATE-CHILD-DRIVER, $path.Str, %job<rel>, $target, $rules-str,
                    %o<safe-only> ?? '1' !! '0', %o<unsafe> ?? '1' !! '0',
                    :enc<utf8-c8>);
                my @out;
                my @err;
                $proc.stdout.tap(-> $c { @out.push: $c });
                $proc.stderr.tap(-> $c { @err.push: $c });
                %( promise => $proc.start, out => @out, err => @err, |%job );
            });
            my @retry;
            for @procs -> $j {
                my $proc = try { await $j<promise> };
                my $out := $j<out>.join;
                my $err := $j<err>.join;
                my $got = $out.chars ?? (try { from-json($out) }) !! Nil;
                if $got.defined && $got ~~ Hash {
                    if $is-transient($got) {
                        @retry.push: %( file => $j<file>, rel => $j<rel> );
                        next;
                    }
                    $handle-result(%$got, $j<file>);
                }
                else {
                    my Str $detail = $err.lines.first(*.chars)
                        // $out.lines.first(*.chars) // '子进程无输出';
                    $error-result($j<rel>, 'internal', "migrate 子进程失败：{$detail}", $j<file>);
                }
            }
            # Windows 下同项目 `.precomp` 锁竞争导致的 Permission denied：串行重试。
            for 1..2 -> $round {
                last unless @retry.elems;
                my @next-retry;
                for @retry -> %job {
                    my %run = $spawn-sync(%job);
                    my $got = %run<got>;
                    if $got.defined && $got ~~ Hash {
                        if $is-transient($got) && $round < 2 {
                            @next-retry.push: %job;
                            next;
                        }
                        $handle-result(%$got, %job<file>);
                    }
                    else {
                        my Str $detail = (%run<err> // '').lines.first(*.chars)
                            // (%run<out> // '').lines.first(*.chars) // '子进程无输出';
                        $error-result(%job<rel>, 'internal', "migrate 子进程失败：{$detail}", %job<file>);
                    }
                }
                @retry = @next-retry;
            }
        }
    }

    my Int $code = do {
        if %o<check> {
            ($findings-total > 0 || !$all-ok) ?? 1 !! 0;
        }
        elsif %o<write> {
            $all-ok ?? 0 !! 1;
        }
        else {
            $all-ok ?? 0 !! 1;
        }
    };

    if $as-json {
        my @flat;
        for @results -> %r {
            for @(%r<findings> // ()) -> $f {
                my %x = %$f;
                %x<file> //= %r<source>;
                @flat.push(%x);
            }
        }
        my %out = %(
            schema        => 'rakuast-json-1',
            ok            => ?$all-ok,
            kind          => 'migrate',
            target        => $target,
            files         => @results.elems,
            count         => $findings-total,
            changed       => ?($changed-files > 0),
            changed_files => $changed-files,
            written       => $written,
            applied       => $applied-total,
            suggested     => $suggested-total,
            report_only   => $report-total,
            failed_files  => $failed-files,
            rules         => (@pick.elems ?? @pick.List !! @all-ids.List),
            results       => @results.List,
            findings      => @flat.List,
        );
        if $is-single {
            %out<source> = $raw-path;
            if @results.elems == 1 {
                if @results[0]<error>.defined {
                    %out<error> = @results[0]<error>;
                }
                if (@results[0]<stage>:exists) {
                    %out<stage> = @results[0]<stage>;
                }
            }
        }
        say to-json(contract-json(%out), :sorted-keys);
    }
    else {
        if !%o<quiet> {
            my Str $mode = %o<check> ?? 'check' !! %o<write> ?? 'write' !! 'preview';
            say "==> reku migrate ({$target} / {$mode})：扫描 {@results.elems} 文件；"
              ~ "findings {$findings-total}（applied {$applied-total}, suggested {$suggested-total}, "
              ~ "report-only {$report-total}）"
              ~ (%o<write> ?? "；已写入 {$written} 文件" !! '');
            for @results -> %r {
                unless %r<ok> {
                    say "  ✗ " ~ (%r<source> // '') ~ ": " ~ (%r<error> // '失败');
                }
                for @(%r<findings> // ()) -> $f {
                    my Str $loc = (%r<source> // '');
                    $loc ~= ':' ~ $f<line> if ($f<line> // 0).Int > 0;
                    $loc ~= ':' ~ $f<col> if ($f<line> // 0).Int > 0 && ($f<col> // 0).Int > 0;
                    say "  [" ~ ($f<safety> // '') ~ "] " ~ ($f<recipe> // '')
                      ~ " $loc  " ~ ($f<message> // '');
                }
                if (%r<changed> && ((%o<diff> || !%o<check>) && (%r<diff> // '').chars)) {
                    print %r<diff>;
                }
            }
        }
        elsif %o<diff> {
            for @results -> %r {
                print %r<diff> if (%r<diff> // '').chars;
            }
        }
    }
    $code;
}

#| rename 子命令：保守符号重命名（默认 dry-run；--write 落盘）。
sub cmd-rename(%o --> Int) {
    my Str $old = %o<rename-old> // '';
    my Str $new = %o<rename-new> // '';
    my Str $at = %o<at> // '';
    my Str $root = %o<dir> // '.';
    my Bool $as-json = ?%o<json>;
    unless $new.chars && ($old.chars || $at.chars) {
        my $err = 'rename 需要参数：reku rename <旧名> <新名> [目录] 或 reku rename --at=<文件:行:列> <新名> [目录] [--write] [--json]';
        if $as-json { say to-json(contract-json(%( schema => 'rakuast-json-1', ok => False, kind => 'rename', error => $err )), :sorted-keys) }
        else { say $err }
        return 2;
    }
    my $res = try { Reku::Rename::rename-workspace($root, $old, $new, :$at) };
    my $err = $!;
    if $err.defined {
        if $as-json { say to-json(contract-json(%( schema => 'rakuast-json-1', ok => False, kind => 'rename', error => $err.message.Str )), :sorted-keys) }
        else { say "rename 失败：{$err.message}" }
        return 2;
    }
    unless $res<ok> {
        if $as-json { say to-json(contract-json(%$res), :sorted-keys) }
        else { say "rename 失败：{$res<error> // '未知错误'}" }
        return 1;
    }
    my Int $written = 0;
    if %o<write> && $res<changed> {
        for @($res<files>) -> $f {
            next unless $f<syntax_ok>;
            $f<file>.IO.spurt($f<after>, :enc('utf8'));
            $written++;
        }
    }
    if $as-json {
        my %out = $res.Hash;
        %out<written> = $written;
        say to-json(contract-json(%out), :sorted-keys);
    }
    else {
        say "rename {$res<old>} -> {$res<new>} ({$res<symbol_kind>}): {$res<edits>.elems} edits in {$res<files>.elems} files"
            ~ (%o<write> ?? "，已写入 $written 个文件" !! '（dry-run）');
        for @($res<files>) -> $f {
            print $f<diff> if ($f<diff> // '').chars;
        }
    }
    return 0;
}

#| lazy 子命令：P4 延迟加载 codemod（保守 auto + review）。
sub cmd-lazy(%o --> Int) {
    my Str $root = %o<dir> // '.';
    my Bool $as-json := ?%o<json>;
    my $res = try { Reku::Lazy::lazy-workspace($root) };
    my $err = $!;
    if $err.defined {
        my %fail = %(
            schema => 'rakuast-json-1', ok => False, kind => 'lazy',
            error => $err.message.Str,
        );
        if $as-json { say to-json(contract-json(%fail), :sorted-keys) }
        else { say "lazy 失败：{$err.message}" }
        return 2;
    }

    my Int $written = 0;
    my @write-errors;
    if %o<write> && $res<ok> {
        for @($res<results>) -> %f {
            next unless %f<changed>;
            next unless %f<syntax_ok>;
            my Str $abs = (%f<abs> // %f<file>).Str;
            my $werr;
            try {
                $abs.IO.spurt(%f<after>, :enc('utf8'));
                CATCH { default { $werr = .message.Str } }
            }
            if $werr.defined {
                @write-errors.push: %( file => (%f<file> // '').Str, error => $werr );
            }
            else {
                $written++;
            }
        }
    }

    my Int $code = 0;
    if !$res<ok> || @write-errors.elems { $code = 1 }
    elsif %o<check> && (($res<auto_candidates> // 0) > 0 || ($res<review_candidates> // 0) > 0) { $code = 1 }

    if $as-json {
        my %out = $res.Hash;
        %out<written> = $written;
        %out<write_errors> = @write-errors.List;
        say to-json(contract-json(%out), :sorted-keys);
    }
    else {
        say "lazy: files {$res<files> // 0} auto {$res<auto_candidates> // 0} review {$res<review_candidates> // 0}"
          ~ " changed={$res<changed> ?? 'yes' !! 'no'}"
          ~ (%o<write> ?? "，已写入 $written 个文件" !! '（dry-run）');
        for @($res<results> // ()) -> %f {
            for @(%f<candidates> // ()) -> %c {
                if (%c<action> // '') eq 'auto' {
                    say "  AUTO   {%f<file>}: use {%c<module>}; -> " ~ (%c<suggestion> // 'routine 开头 require');
                }
                else {
                    say "  REVIEW {%f<file>}: use {%c<module>}; — " ~ @(%c<reasons> // ()).join('; ');
                }
            }
            if %f<changed> && !%f<syntax_ok> {
                say "  VERIFY FAIL {%f<file>}: {%f<error>}";
            }
            if %o<diff> && (%f<diff> // '').chars {
                print %f<diff>;
            }
        }
        for @write-errors -> %e {
            say "  WRITE FAIL {%e<file>}: {%e<error>}";
        }
    }
    $code;
}

#| deps 子命令：项目模块依赖图（供 Precache P3 等消费）。
sub cmd-deps(%o --> Int) {
    my $root = %o<dir>.IO.absolute.IO;
    if !$root.e || !$root.d {
        if %o<json> {
            say to-json(contract-json(%( schema => 'reku-deps-1', ok => False, error => "目录不存在：$root" )), :sorted-keys);
        }
        else { say "目录不存在：$root"; }
        return 2;
    }
    my $r = try { Reku::Reach::deps-graph($root, :jobs(%o<jobs>)) };
    my $err = $!;
    if $err.defined {
        if %o<json> {
            say to-json(contract-json(%( schema => 'reku-deps-1', ok => False, error => $err.message.Str )), :sorted-keys);
        }
        else { say "deps 失败：{$err.message}"; }
        return 2;
    }
    if %o<json> {
        say to-json(contract-json(%$r), :sorted-keys);
    }
    else {
        my %mods = %(%$r<modules>);
        say "deps: {$r<root>} modules={%mods.elems} confidence={$r<confidence>}";
        for %mods.keys.sort -> $m {
            say "  {$m} -> " ~ @(%mods{$m}<deps> // ()).join(', ');
        }
    }
    0;
}

#| reach 子命令：静态可达集清单（Precache M6 消费的 JSON）。
sub cmd-reach(%o --> Int) {
    my $root = %o<dir>.IO.absolute.IO;
    die "目录不存在：$root" unless $root.e && $root.d;
    unless %o<entry>.chars {
        say 'reach 需要入口文件：reku reach <入口> [目录] [--mode=eval] [--json] [--out=FILE]';
        return 2;
    }
    if %o<profile-suggest> {
        my Int $top = %o<limit>.Int > 0 ?? %o<limit>.Int !! 10;
        my %ps = Reku::Reach::profile-suggest($root, :entry(%o<entry>),
            :mode(%o<mode>), :jobs(%o<jobs>), :$top);
        my $json := to-json(contract-json(%ps), :sorted-keys);
        %o<out>.IO.spurt($json ~ "\n", :enc('utf8')) if %o<out>.chars;
        if %o<json> {
            say $json;
        }
        elsif !%o<quiet> {
            say "==> reku reach --profile-suggest（{%ps<entrypoint>}，mode={%ps<mode>}）";
            say "  preload " ~ @(%ps<preload>).elems ~ " / reachable {%ps<module_summary><reachable>}"
              ~ " / lazy " ~ @(%ps<lazy_reachable_modules> // ()).elems
              ~ " / unreachable {%ps<module_summary><unreachable>}"
              ~ "；confidence {%ps<confidence>}";
            say "  heavy modules (top $top, bytes/lines/reachable):";
            for @(%ps<heavy_modules>) -> %h {
                say "    {%h<bytes>}/{%h<lines>}/{%h<reachable> ?? 'yes' !! 'no'}  {%h<module>}  {%h<file>}";
            }
            for @(%ps<warnings>) -> $w { say "  warning: {$w}" }
        }
        return 0;
    }
    my %r = Reku::Reach::reach($root, :entry(%o<entry>), :mode(%o<mode>),
                               :jobs(%o<jobs>));
    my $json := to-json(contract-json(%r), :sorted-keys);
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
if (%o<paths> // '').Str.trim.chars
   && !(%o<subcmd> (elem) <files lint fmt types check fix>) {
    say "子命令 %o<subcmd> 不支持 --paths（支持 files / lint / fmt / types / check / fix）";
    exit 2;
}
apply-config(%o);
my $code = do given %o<subcmd> {
    when 'fmt'   { cmd-fmt(%o) }
    when 'lint'  { cmd-lint(%o) }
    when 'fix'   { cmd-fix(%o) }
    when 'types' { cmd-types(%o) }
    when 'check' { cmd-check(%o) }
    when 'reach' { cmd-reach(%o) }
    when 'deps'  { cmd-deps(%o) }
    when 'files' { cmd-files(%o) }
    when 'ast'   { cmd-ast(%o) }
    when 'migrate' { cmd-migrate(%o) }
    when 'rename' { cmd-rename(%o) }
    when 'lazy'   { cmd-lazy(%o) }
    default { say "未知子命令：%o<subcmd>"; usage(); 2 }
};
exit $code;
