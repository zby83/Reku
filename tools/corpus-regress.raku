#!/usr/bin/env raku
# =============================================================================
# corpus-regress —— 全语料零误报回归（1.0.0 门禁证据，可复跑）。
#
# 对 Reku / raku-pm / Duckula 三个语料：
#   types 默认档 + strict 档：要求零诊断（E-ASSIGN/E-RET/E-ARG）
#   lint：要求零 parse-error（硬错误）；其余建议只统计、不阻断
# 任一语料出现 E-* / parse-error / 崩溃 → 退出码 1。
#
# types 每文件一个子进程（波次并行）：RakuAST 的 parse 会真编译，同进程先解析
# 模块文件再解析 `use` 它的文件会撞符号表（Could not find symbol '&report'）——
# 这正是 lint/fmt 用子进程隔离的第 N 个理由。
#
# 用法：
#   raku tools/corpus-regress.raku                       # 全跑
#   raku tools/corpus-regress.raku --corpus=raku-pm      # 只跑一个
#   raku tools/corpus-regress.raku --modes=types         # 跳过 lint（快）
#   raku tools/corpus-regress.raku --json=tools/corpus-regress/latest.json
#
# 语料根默认取本仓库的父目录（Reku 与 raku-pm/duckula 是兄弟目录），
# 可用 --home 覆盖。
# =============================================================================
use lib $?FILE.IO.parent.parent.add('lib');
use Reku::Lint;
use Reku::SourceFiles;

# 子进程驱动：解析一个文件 → 输出 "OK\t<default 诊断数>\t<strict 诊断数>"
# 或 "ERR\t<原因>"。stdout 只给这一行（解析告警在 stderr，被父进程忽略）。
my $DRIVER = q:to/DRIVER/;
use Reku::Check;
my $f = @*ARGS[0].IO;
my $lv = @*ARGS[1];
my $*PROGRAM = $f;      # 很多文件用 `use lib $*PROGRAM.parent…` 找本地模块
my $text;
try {
    $text = $f.slurp(:enc('utf8'));
    CATCH { default { say "ERR\t读取失败: {$_.message.lines[0]}"; exit 0 } }
}
my $level = $lv eq 'strict' ?? Reku::Check::Level::strict
                            !! Reku::Check::Level::default;
my @d;
try {
    @d = Reku::Check::report($text, :name($f.basename), :$level).List;
    CATCH { default { say "ERR\t{$_.message.lines[0]}"; exit 0 } }
}
say "OK\t" ~ @d.elems ~ "\t" ~ @d.join(' || ');
DRIVER

my $repo = $?FILE.IO.parent.parent;
my @pre = '-I' ~ $repo.add('lib').Str;

#| 跑一批 (文件, 档位) 任务（波次并行），返回 List of %(file, level, n, diags, err)。
sub run-types(@tasks, Int $jobs --> List) {
    my $exec := $*EXECUTABLE.Str;
    my @all;
    for @tasks.batch($jobs) -> @wave {
        my @procs;
        for @wave -> $t {
            my $proc = Proc::Async.new($exec, |@pre, '-e', $DRIVER,
                                       $t<file>.absolute.Str, $t<level>, :enc<utf8-c8>);
            my @out; my @err;
            $proc.stdout.tap(-> $c { @out.push: $c });
            $proc.stderr.tap(-> $c { @err.push: $c });
            @procs.push: %( promise => $proc.start, out => @out, err => @err, :$t, :$proc );
        }
        for @procs -> $j {
            my $p = try { await $j<promise> };
            my $out = $j<out>.join.trim;
            my ($tag, $a, $b) = $out.split("\t", 3);
            if $tag eq 'OK' {
                @all.push: %( file => $j<t><file>, level => $j<t><level>,
                              n => +$a, diags => ($b // ''), err => Nil );
            }
            elsif $tag eq 'ERR' {
                @all.push: %( file => $j<t><file>, level => $j<t><level>,
                              n => 0, diags => '', err => ($a // '未知错误') );
            }
            else {
                my $detail = $j<err>.join.lines.grep(*.chars).head(3).join(' | ');
                @all.push: %( file => $j<t><file>, level => $j<t><level>, n => 0, diags => '',
                              err => ($detail.chars ?? "子进程崩溃：$detail"
                                                      !! "子进程无输出（{($p.defined ?? $p.exitcode !! '?')}）") );
            }
        }
    }
    @all.sort(-> $x { $x<file>.absolute.Str ~ '|' ~ $x<level> }).List
}

sub MAIN(Str :$corpus = 'raku-pm,duckula',
         Str :$modes  = 'types,lint',
         Int :$jobs   = 8,
         Str :$home   = '',
         Str :$json   = '') {
    my $base = $home.chars ?? $home.IO !! $repo.parent;
    my %all = (
        'reku'    => $repo,
        'raku-pm' => $base.add('raku-pm'),
        'duckula' => $base.add('duckula'),
    );
    my @names = $corpus.split(',').map(*.trim).grep(*.chars);
    my @modes = $modes.split(',').map(*.trim).grep(*.chars);

    my %report;          # name => %( files, types => %(default, strict), lint => %(…), crashes )
    my Bool $ok = True;

    for @names -> $name {
        my $dir := %all{$name} // die "未知语料：$name（可选 reku/raku-pm/duckula）";
        die "语料目录不存在：$dir" unless $dir.e && $dir.d;
        my @files = Reku::SourceFiles.discover($dir);
        my %c = :files(@files.elems), :crashes([]);
        say "==> $name（{$dir}，{@files.elems} 文件）";

        if 'types' ∈ @modes {
            my @tasks = @files.map(-> $f { %( file => $f, level => 'default' ) });
            @tasks.append: @files.map(-> $f { %( file => $f, level => 'strict' ) });
            my @res = run-types(@tasks, $jobs);
            my Int $d = 0; my Int $s = 0;
            for @res -> %r {
                if %r<err>.defined {
                    %c<crashes>.push: "%r<file>［%r<level>］: %r<err>";
                    next;
                }
                if %r<level> eq 'strict' { $s += %r<n> } else { $d += %r<n> }
                if %r<n> {
                    say "    [%r<level>] %r<file>";
                    for %r<diags>.split(' || ') -> $ln { say "        $ln" }
                }
            }
            %c<types> = %( default => $d, strict => $s );
            $ok = False if $d + $s > 0;
            say "    types/default：$d 条诊断；types/strict：$s 条诊断";
        }

        if 'lint' ∈ @modes {
            # lint 串行跑：每个子进程都会注册目标项目的 lib/ 仓库，多进程并发
            # 读写同一 lib/.precomp/*.repo-id 在 Windows 上会撞 Permission denied
            # （实测 jobs=12 时 4 个文件假 parse-error；串行 0 个）。
            my $lr = Reku::Lint.new.lint($dir, :quiet(True), :jobs(1));
            my @findings = @($lr<findings>);
            my $hard = @findings.grep({ .<rule> eq 'parse-error' }).elems;
            %c<lint> = %( findings => @findings.elems, parse_errors => $hard );
            $ok = False if $hard > 0;
            say "    lint：{@findings.elems} 条（parse-error {$hard}）";
            for @findings.grep({ .<rule> eq 'parse-error' }) -> $f {
                say "      [parse-error] {$f<file>}:{$f<line>} {$f<msg>}";
            }
        }

        $ok = False if %c<crashes>.elems;
        for %c<crashes>.List -> $m { say "    !! 崩溃：$m" }
        %report{$name} = %c;
    }

    my $commit = (try { run('git', '-C', $repo.Str, 'rev-parse', '--short', 'HEAD',
                           :out).out.slurp(:close).trim } // 'unknown');
    my $stamp = DateTime.now.Str;
    say '';
    say "==> 结论：{$ok ?? '✓ 通过（types 诊断 0 / lint parse-error 0 / 无崩溃）'
                              !! '✗ 有阻断项'}（HEAD $commit）";

    if $json.chars {
        sub jstr(Str:D $s --> Str) {
            '"' ~ $s.subst('\\', '\\\\', :g).subst('"', '\\"', :g)
                  .subst("\n", '\\n', :g) ~ '"'
        }
        my @cparts;
        for %report.keys.sort -> $k {
            my %r := %report{$k};
            my @parts = '"files":' ~ %r<files>;
            if %r<types>:exists {
                my @tp = %r<types>.keys.sort.map(
                    -> $lv { jstr($lv) ~ ':' ~ (%r<types>{$lv} // 0) });
                @parts.push: '"types":{' ~ @tp.join(',') ~ '}';
            }
            if %r<lint>:exists {
                @parts.push: '"lint":{"findings":' ~ %r<lint><findings>
                           ~ ',"parse_errors":' ~ %r<lint><parse_errors> ~ '}';
            }
            @parts.push: '"crashes":[' ~ %r<crashes>.map(&jstr).join(',') ~ ']';
            @cparts.push: jstr($k) ~ ':{' ~ @parts.join(',') ~ '}';
        }
        my $out = '{"commit":' ~ jstr($commit) ~ ',"generated":' ~ jstr($stamp)
                ~ ',"ok":' ~ ($ok ?? 'true' !! 'false')
                ~ ',"corpora":{' ~ @cparts.join(',') ~ '}}';
        my $path = $json.IO;
        $path.parent.mkdir(:parents) unless $path.parent.e;
        $path.spurt($out ~ "\n", :enc('utf8'));
        say "==> 报告已写入：$path";
    }

    exit $ok ?? 0 !! 1;
}
